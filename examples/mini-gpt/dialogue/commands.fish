#!/usr/bin/env fish
# Run in a new experiment directory. Rerun with the same arguments to resume.
# The generator and analyzer may be different builds.
function fail
    echo "error: $argv" >&2
    exit 1
end

function digest -a path
    shasum -a 256 -- "$path" | string split ' ' | head -n 1
end

set generator (realpath "$argv[1]")
set checkpoint (realpath "$argv[2]")
set corpus (realpath "$argv[3]")
set revision "$argv[4]"
set analyzer "$argv[5]"
set historical "$argv[6]"
set model (digest "$checkpoint")
set data (digest "$corpus")
set executable (digest "$generator")
test "$data" = 86c4e6aa9db7c042ec79f339dcb96d42b0075e16b8fc2e86bf0ca57e2dc565ed; or fail "wrong corpus"
if test (basename "$checkpoint") = step2000.safetensors
    test "$model" = 237a031e0d64f464075ff73c9c02774ee8ad71a8573a23ad5d421d54d7bc8a58; or fail "wrong checkpoint"
end
test -x "$generator"; and test -n "$revision"; or fail "missing executable or revision"
set prompts 'HENRY BOLINGBROKE:' 'LEONTES:' 'KING RICHARD III:' 'MENENIUS:' 'FRIAR LAURENCE:' 'AUTOLYCUS:'
set seeds 42 43 44 45 46
mkdir -p generations events metrics tests; or fail "cannot create output directories"
set stage (mktemp -d .capture.XXXXXXXX); or fail "cannot stage output"
printf '{"schema":1,"generator_commit":"%s","generator_tree":"clean","executable_sha256":"%s","checkpoint_sha256":"%s","corpus_sha256":"%s","device":"metal","numerics":"accelerated","matrix_arithmetic":"accelerated","context":256,"tokens":2048,"temperature":0.8,"top_k":20,"top_p":1.0,"seeds":[42,43,44,45,46]}\n' "$revision" "$executable" "$model" "$data" > "$stage/config"
if test -e configuration.json
    cmp -s configuration.json "$stage/config"; or fail "configuration changed"
else
    mv "$stage/config" configuration.json; or fail "cannot publish configuration"
end
printf '{"schema":1,"checkpoint_sha256":"%s","corpus_sha256":"%s","context":256,"samples":[' "$model" "$data" > "$stage/manifest"
set comma ''
for seed in $seeds
    for prompt in $prompts
        set id (string lower (string replace -a ' ' '-' (string trim -r -c : "$prompt")))
        set file "generations/$id/$seed.txt"
        mkdir -p "generations/$id"; or fail "missing output directory"
        if test -e "$file"
            test -f "$file.sha256"; and shasum -a 256 -c "$file.sha256" >/dev/null; or fail "cannot verify $file"
            set actual (digest "$file")
            test (cat "$file.sha256") = "$actual  $file"; or fail "wrong checksum record"
        else
            "$generator" generate "$checkpoint" "$prompt" --device metal --numerics accelerated --matrix-arithmetic accelerated --tokens 2048 --seed "$seed" --temperature 0.8 --top-k 20 --top-p 1.0 > "$stage/sample" 2> "$stage/stderr"; or fail "generation failed for $prompt $seed"
            test (wc -c < "$stage/sample" | string trim) = 2048; or fail "short generation"
            printf '%s  %s\n' (digest "$stage/sample") "$file" > "$stage/hash"
            mv "$stage/stderr" "$file.stderr"; and mv "$stage/hash" "$file.sha256"; and mv "$stage/sample" "$file"; or fail "cannot publish $file"
        end
        test (wc -c < "$file" | string trim) = 2048; or fail "invalid length"
        if test "$seed" = 42; and test -n "$historical"
            cmp -s "$historical/42-$id.txt" "$file"; or fail "changed seed 42 output for $prompt"
        end
        printf '%s{"prompt":"%s","seed":%s,"path":"%s","sha256":"%s","tokens":2048}' "$comma" "$prompt" "$seed" "$file" (digest "$file") >> "$stage/manifest"
        set comma ','
        echo "$file verified"
    end
end
echo ']}' >> "$stage/manifest"
if test -e manifest.json
    cmp -s manifest.json "$stage/manifest"; or fail "manifest changed"
else
    mv "$stage/manifest" manifest.json; or fail "cannot publish manifest"
end
test (digest "$generator") = "$executable"; and test (digest "$corpus") = "$data"; and test (digest "$checkpoint") = "$model"; or fail "input changed during generation"
if test -n "$analyzer"
    "$analyzer" analyze "$checkpoint" "$corpus" --manifest manifest.json --output .; or fail "analysis failed"
end
