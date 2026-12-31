#!/usr/bin/env fish
# Compile once, execute both providers, and require the actual native dispatch
# and fused operation to appear in the runtime-only capture.
if test (count $argv) -ne 2
    echo 'usage: qualify-native-map.fish LINEA NEW_RUN_DIRECTORY' >&2
    exit 2
end
source build/qualification/compiler.fish; or exit 2
set out "$argv[2]"
mkdir "$out"; or exit 1
set compiler (qualification_compiler "$argv[1]" "$out"); or exit 2
set fixture tests/tensor/native_map_gpu.lin
env LINEA_GPU_BACKEND=metal "$compiler" build -O3 --keep "$fixture" -o "$out/fixture" > "$out/build.log" 2>&1; or exit 1
for backend in metal vulkan
    env LINEA_GPU_BACKEND=$backend LINEA_GPU_MATRIX_PROVIDER=vulkan LINEA_PROFILE_CAPACITY=128 LINEA_PROFILE_TIMESTAMPS=0 LINEA_PROFILE_RUNTIME_TRACE="$out/$backend.json" "$out/fixture" --require-device > "$out/$backend.log" 2>&1; or exit 1
    set category gpu.dispatch
    if test "$backend" = metal
        set category gpu.metal.command
    end
    jq -e --arg category "$category" '
        ([.traceEvents[] | select(.cat == "gpu.metal.command" or .cat == "gpu.dispatch")] | sort_by(.args.submission_id)) as $work |
        .linea.runtime_gpu_only and .linea.dropped_events == 0 and
        ($work | length) == 6 and
        ([$work[].args.submission_id] | unique | length) == 6 and
        all($work[]; .cat == $category and .name == "linea_map" and .args.groups_x == 3 and .args.groups_y == 1 and .args.workgroup_width == 64) and
        ([$work[].args.shader_hash] | unique | length) == 3 and
        $work[0].args.shader_hash == $work[1].args.shader_hash and
        $work[0].args.shader_hash == $work[4].args.shader_hash and
        $work[2].args.shader_hash == $work[5].args.shader_hash and
        $work[3].args.shader_hash != $work[0].args.shader_hash and
        $work[3].args.shader_hash != $work[2].args.shader_hash and
        (if $category == "gpu.metal.command" then
            all($work[]; (.args.metal_gpu_start_ns | tonumber) > 0 and
                (.args.metal_gpu_end_ns | tonumber) > (.args.metal_gpu_start_ns | tonumber))
        else true end)
    ' "$out/$backend.json" > "$out/$backend-qualification.json"; or exit 1
end
shasum -a 256 -c "$out/compiler.sha256"; or exit 1
shasum -a 256 "$compiler" "$fixture" "$out"/compiler.* "$out"/checkout.* "$out"/fixture* "$out"/*.json "$out"/*.log > "$out/checksums"; or exit 1
shasum -a 256 -c "$out/checksums"
