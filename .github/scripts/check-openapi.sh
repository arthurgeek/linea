#!/usr/bin/env bash
# Check the exporter fixture with independent OpenAPI, YAML and JSON Schema readers.
set -euo pipefail

document=$1
yaml=$2
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

# The OpenAPI reader also accepts YAML. Escape its control and line separator
# characters without turning supplementary code points into surrogate pairs.
jq -c . "$document" | jq -Rr '
    gsub("\u007f"; "\\u007f") | gsub("\u0085"; "\\u0085") |
    gsub("\u2028"; "\\u2028") | gsub("\u2029"; "\\u2029") |
    gsub("\ufffe"; "\\ufffe") | gsub("\uffff"; "\\uffff")
' > "$scratch/openapi.json"
validate "$scratch/openapi.json"

# yq serializes integers through signed 64-bit values. Compare tagged decimal
# text so the full UInt64 maximum survives and quoted numbers fail the check.
yq -o=json '(.. | select(tag == "!!int")) |= {"integer": (. tag = "!!str")}' "$yaml" > "$scratch/yaml.json"
jq -es 'length == 2 and (.[0] | walk(if type == "number" then {integer: tostring} else . end)) == .[1]' \
    "$document" "$scratch/yaml.json" >/dev/null

jq -e '
    .paths["/items/{id}"] as $item |
    $item.patch as $update |
    $update.summary == "Update\u007f\u0085\u2028\u2029\ufffe\uffff\n📦" and
    $update.security == [{"bearerAuth": []}] and
    .components.securitySchemes.bearerAuth.scheme == "bearer" and
    ($update.responses["200"].headers | has("Location")) and
    ($item.delete.responses["204"] | has("content") | not) and
    ($update.responses["409"].content["application/vnd.linea.domain-error+json"].schema.oneOf | length) == 2
' "$document" >/dev/null

# Require a validator verdict. A missing file or an invalid schema also exits
# unsuccessfully, but neither produces a negative verdict for the instance.
reject() {
    if jv -d 2020 -o flag "$1" "$2" > "$scratch/result"; then
        echo "Unexpectedly accepted $2 against $1" >&2
        exit 1
    fi
    grep -Eq '^[[:space:]]*"valid": false$' "$scratch/result" || {
        cat "$scratch/result" >&2
        exit 1
    }
}

printf '%s\n' '{"quantity":1,"discount":2}' > "$scratch/product.json"
printf '%s\n' '{"quantity":1,"discount":null}' > "$scratch/nullable.json"
printf '%s\n' '{"quantity":-1}' > "$scratch/negative.json"
printf '%s\n' '{"quantity":1,"discount":"invalid"}' > "$scratch/wrong-type.json"
printf '%s\n' '{"discount":2}' > "$scratch/missing-quantity.json"
printf '%s\n' '{"quantity":1}' > "$scratch/missing-discount.json"

for role in request response; do
    schema="$scratch/$role.json"
    jq -e --arg role "$role" '
        .paths["/items/{id}"].patch |
        (if $role == "request" then .requestBody else .responses["200"] end) |
        .content["application/json"].schema["$ref"] |
        select(startswith("#/components/schemas/")) |
        ltrimstr("#/components/schemas/")
    ' "$document" > "$scratch/name.json"
    jq -e --slurpfile name "$scratch/name.json" '.components.schemas[$name[0]]' "$document" > "$schema"
    jv -d 2020 "$schema" "$scratch/product.json" "$scratch/nullable.json"
    reject "$schema" "$scratch/negative.json"
    reject "$schema" "$scratch/wrong-type.json"
    reject "$schema" "$scratch/missing-quantity.json"
done

jv -d 2020 "$scratch/request.json" "$scratch/missing-discount.json"
reject "$scratch/response.json" "$scratch/missing-discount.json"
