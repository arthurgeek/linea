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

function publish_analysis -a analyzer checkpoint corpus revision
    test -x "$analyzer"; or fail "missing analyzer"
    string match -qr '^(unknown|[a-fA-F0-9]{7,64})$' -- "$revision"; or fail "invalid analyzer revision"
    set -l executable (digest "$analyzer")
    set -l reference (digest "$corpus")
    set -l model (digest "$checkpoint")
    set -l inputs (digest manifest.json)
    set -l runner (digest (status filename))
    set -l staging (mktemp -d .analysis.XXXXXXXX); or fail "cannot stage analysis"
    mkdir "$staging/metrics" "$staging/events"; or fail "cannot create analysis directories"
    printf '{"metric_schema":2,"analyzer_sha256":"%s","declared_analyzer_revision":"%s","analyzer_tree":"unknown","runner_sha256":"%s","manifest_sha256":"%s","checkpoint_sha256":"%s","corpus_sha256":"%s","buckets":[256,512,1024],"threshold":2,"trials":512}\n' "$executable" "$revision" "$runner" "$inputs" "$model" "$reference" > "$staging/identity.json"; or fail "cannot record analysis inputs"
    set -l files identity.json report.md corpus-reference.json events/trace.csv
    for name in per-generation per-prompt per-seed per-play aggregate play-consistency speaker-repetition per-speaker scene-drift context-buckets speaker-transitions drift-destinations baselines generation-quality co-occurrence training-repeats
        set -a files "metrics/$name.csv"
    end
    if test -e analysis
        cmp -s analysis/identity.json "$staging/identity.json"; or fail "analysis identity changed"
        cd analysis; or fail "invalid analysis"
        shasum -a 256 $files | cmp -s - checksums.sha256; or fail "corrupt or incomplete analysis"
        cd ..; or fail "cannot return to experiment"
        rm "$staging/identity.json"; and rmdir "$staging/metrics" "$staging/events" "$staging"; or fail "cannot release staging"
        echo "verified existing analysis"
        return 0
    end
    "$analyzer" "$checkpoint" "$corpus" --manifest manifest.json --output "$staging"; or fail "analysis failed"
    test (digest "$analyzer") = "$executable"; and test (digest "$corpus") = "$reference"; and test (digest "$checkpoint") = "$model"; and test (digest manifest.json) = "$inputs"; or fail "analysis input changed"
    cd "$staging"; or fail "cannot verify analysis"
    for path in $files
        test -s "$path"; or fail "missing analysis file $path"
    end
    shasum -a 256 $files > checksums.sha256; or fail "cannot record checksums"
    shasum -a 256 -c checksums.sha256 >/dev/null; or fail "cannot verify analysis"
    cd ..; or fail "cannot return to experiment"
    test ! -e analysis; or fail "analysis already exists"
    mv -n "$staging" analysis; or fail "cannot publish analysis"
end

if test "$argv[1]" = --reanalyze
    publish_analysis "$argv[2]" "$argv[3]" "$argv[4]" "$argv[5]"
    exit $status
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
test -x "$generator"; or fail "missing generator"
string match -qr '^(unknown|[a-fA-F0-9]{7,64})$' -- "$revision"; or fail "invalid generator revision"
set prompts 'HENRY BOLINGBROKE:' 'LEONTES:' 'KING RICHARD III:' 'MENENIUS:' 'FRIAR LAURENCE:' 'AUTOLYCUS:'
set seeds 42 43 44 45 46
mkdir -p generations tests; or fail "cannot create output directories"
set stage (mktemp -d .capture.XXXXXXXX); or fail "cannot stage output"
printf '{"schema":2,"declared_generator_revision":"%s","generator_tree":"unknown","executable_sha256":"%s","checkpoint_sha256":"%s","corpus_sha256":"%s","device":"metal","numerics":"accelerated","matrix_arithmetic":"accelerated","context":256,"tokens":2048,"temperature":0.8,"top_k":20,"top_p":1.0,"seeds":[42,43,44,45,46]}\n' "$revision" "$executable" "$model" "$data" > "$stage/config"
if test -e configuration.json
    cmp -s configuration.json "$stage/config"; or fail "configuration changed"
else
    mv "$stage/config" configuration.json; or fail "cannot publish configuration"
end
set config_hash (digest configuration.json)
printf '{"schema":1,"checkpoint_sha256":"%s","corpus_sha256":"%s","context":256,"samples":[' "$model" "$data" > "$stage/manifest"
set comma ''
for seed in $seeds
    for prompt in $prompts
        set id (string lower (string replace -a ' ' '-' (string trim -r -c : "$prompt")))
        set file "generations/$id/$seed.txt"
        mkdir -p "generations/$id"; or fail "missing output directory"
        if test -e "$file"
            test -s "$file.stderr"; and test -s "$file.receipt"; or fail "missing execution receipt"
            test -f "$file.sha256"; and shasum -a 256 -c "$file.sha256" >/dev/null; or fail "cannot verify $file"
            set actual (digest "$file")
            test (cat "$file.sha256") = "$actual  $file"; or fail "wrong checksum record"
        else
            "$generator" generate "$checkpoint" "$prompt" --device metal --numerics accelerated --matrix-arithmetic accelerated --execution-receipt --tokens 2048 --seed "$seed" --temperature 0.8 --top-k 20 --top-p 1.0 > "$stage/sample" 2> "$stage/stderr"; or fail "generation failed for $prompt $seed"
            test (wc -c < "$stage/sample" | string trim) = 2048; or fail "short generation"
            printf '%s  %s\n' (digest "$stage/sample") "$file" > "$stage/hash"
            string match -q "*executable_sha256=$executable*" -- (cat "$stage/stderr"); or fail "wrong generator identity"
            printf '%s %s %s %s %s\n' "$config_hash" "$prompt" "$seed" (digest "$stage/sample") (digest "$stage/stderr") > "$stage/receipt"; or fail "cannot bind sample"
            mv "$stage/stderr" "$file.stderr"; and mv "$stage/hash" "$file.sha256"; and mv "$stage/receipt" "$file.receipt"; and mv "$stage/sample" "$file"; or fail "cannot publish $file"
        end
        printf '%s %s %s %s %s\n' "$config_hash" "$prompt" "$seed" (digest "$file") (digest "$file.stderr") | cmp -s - "$file.receipt"; or fail "sample configuration mismatch"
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
    set -l analysis_revision unknown
    if test -n "$argv[7]"
        set analysis_revision "$argv[7]"
    end
    publish_analysis "$analyzer" "$checkpoint" "$corpus" "$analysis_revision"
end
