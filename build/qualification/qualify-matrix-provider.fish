#!/usr/bin/env fish
# Require an explicit backend and provider so a fallback cannot satisfy an
# admission check. Run from the checkout root in the Nix development shell.
if test (count $argv) -ne 4
    echo 'usage: qualify-matrix-provider.fish LINEA NEW_RUN_DIRECTORY (metal|vulkan) (mps|generated|auto)' >&2
    exit 2
end
set -l backend "$argv[3]"
set -l request "$argv[4]"
set -l packing
switch "$backend:$request"
    case metal:mps metal:auto
        set expected linea_mps_matrix_product
        set packing packed
    case metal:generated
        set expected linea_metal_matrix_product
        set packing packed
    case vulkan:mps
        set expected linea_mps_matrix_product
    case vulkan:auto
        set expected linea_metal_matrix_product
    case '*'
        echo 'Unsupported backend and matrix provider combination.' >&2
        exit 2
end
source build/qualification/compiler.fish; or exit 2
set -l out "$argv[2]"
mkdir "$out"; or exit 1
set -l compiler (qualification_compiler "$argv[1]" "$out"); or exit 2
set -l fixture tests/tensor/matrix_arithmetic_policy_gpu.lin
set -l verifier build/qualification/numerical-bench-summary.lin
set -l trace "$out/trace.json"
printf '%s\n' "$backend" "$request" "$expected" > "$out/provider.txt"; or exit 1
set -lx LINEA_GPU_BACKEND "$backend"
set -lx LINEA_GPU_MATRIX_PROVIDER "$request"
set -lx LINEA_PROFILE_CAPACITY 16384
# The verifier requires a nonempty Metal command interval for each group.
set -lx LINEA_PROFILE_TIMESTAMPS 1
set -lx LINEA_PROFILE_LABELS 1
"$compiler" profile -O3 "$fixture" --gpu --trace "$trace" -- --require-device --native-fixtures > "$out/fixture.log" 2>&1; or exit 1
"$compiler" build -O3 "$verifier" -o "$out/verifier" > "$out/build.log" 2>&1; or exit 1
shasum -a 256 -c "$out/compiler.sha256"; or exit 1
"$out/verifier" --matrix-provider-fixture "$trace" "$backend" "$expected" $packing > "$out/result.json"; or exit 1
shasum -a 256 "$compiler" "$fixture" "$verifier" build/qualification/{compiler,qualify-matrix-provider}.fish "$out"/compiler.* "$out"/checkout.* "$out"/provider.txt "$out"/verifier "$out"/*.json "$out"/*.log > "$out/checksums"; or exit 1
shasum -a 256 -c "$out/checksums"
