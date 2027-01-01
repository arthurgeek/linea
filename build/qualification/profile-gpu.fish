#!/usr/bin/env fish
# Physical GPU qualification for independent recording capacity and shader IDs.
# Run serially on an idle device inside nix develop.
source build/qualification/compiler.fish; or exit 2
set -l require_calibration 0
if contains -- --require-calibration $argv[2..-1]
    set require_calibration 1
end
set -l expected_credits 64
if set -q LINEA_PROFILE_SUBMISSION_CREDITS
    set expected_credits $LINEA_PROFILE_SUBMISSION_CREDITS
end
set -l destination (mktemp -d); or exit 1
set -l compiler (qualification_compiler "$argv[1]" "$destination"); or exit 2
set -l trace "$destination/calibration.json"
env LINEA_PROFILE_CAPACITY=64 LINEA_PROFILE_LABELS=1 "$compiler" profile -O3 runtime/tests/gpu_runtime/profile_calibration.lin --gpu --trace "$trace"; or exit 1
jq -e --argjson required "$require_calibration" --argjson credits "$expected_credits" '
    [.traceEvents[] | select(.cat == "gpu.dispatch" or .cat == "gpu.metal.command")] as $gpu
    | [.linea.shader_images[].shader_hash] as $images
    | [.traceEvents[] | select(.cat == "gpu.calibration" and .args.valid)] as $clock
    | .linea.schema == 2 and .linea.dropped_host_events > 0
      and .linea.dropped_gpu_events == 0 and ($gpu | length) == 60
      and ([$gpu[].args.submission_id] | unique | length) == 50
      and all($gpu[]; .args as $a | ($images | index($a.shader_hash)) != null
          and $a.device_id > 0 and $a.command_id > 0
          and ($a.queued_ns | tonumber) <= ($a.credit_started_ns | tonumber)
          and ($a.credit_started_ns | tonumber) <= ($a.credit_finished_ns | tonumber)
          and ($a.credit_finished_ns | tonumber) <= ($a.reserved_ns | tonumber)
          and ($a.credit_park_ns | tonumber) <= (($a.credit_finished_ns | tonumber) - ($a.credit_started_ns | tonumber))
          and $a.credit_limit == $credits and $a.credit_initial_count <= $a.credit_limit
          and ($a.queued_ns | tonumber) <= ($a.reserved_ns | tonumber)
          and ($a.reserved_ns | tonumber) <= ($a.recording_started_ns | tonumber)
          and ($a.recording_started_ns | tonumber) <= ($a.recorded_ns | tonumber)
          and ($a.recorded_ns | tonumber) <= ($a.queue_entered_ns | tonumber)
          and ($a.queue_entered_ns | tonumber) <= ($a.queue_locked_ns | tonumber)
          and ($a.queue_locked_ns | tonumber) <= ($a.accepted_ns | tonumber)
          and ($a.accepted_ns | tonumber) <= ($a.fence_wait_started_ns | tonumber)
          and ($a.fence_wait_started_ns | tonumber) <= ($a.completed_ns | tonumber))
      and (.linea.clock_calibration_samples == ($clock | length))
      and all($clock[]; .args as $a | $a.device_id > 0
          and $a.host_before_ns <= $a.host_after_ns
          and $a.timestamp_bits > 0 and $a.timestamp_bits <= 64
          and $a.timestamp_period_ns > 0)
      and (if $required == 1 then ($clock | length) >= 2
          and all($gpu[]; .args.debug_labeled == true and .args.command_named == true) else true end)
' "$trace" > /dev/null; or exit 1
echo "GPU trace capacity and identity verified in $trace"

# A recorded product and both pullbacks execute after the original tape is
# reset. Every dispatch must retain its recording invocation independently
# of the live replay caller.
set -l recorded "$destination/recorded.json"
env LINEA_PROFILE_CAPACITY=4096 "$compiler" profile -O3 runtime/tests/gpu_runtime/profile_recorded_matrix.lin --gpu --trace "$recorded"; or exit 1
set -l provenance '
    [.traceEvents[] | select(.cat == "gpu.dispatch" or .cat == "gpu.metal.command")] as $gpu
    | [.traceEvents[] | select(.cat == "host.call" and .args.call_id > 0) | .args] as $spans
    | ($spans | INDEX(.call_id | tostring)) as $calls
    | [.traceEvents[] | select(.cat == "host.call" and (.args.caller | contains("record_product")) and (.args.callee | contains(".matmul")))] as $origin
    | .linea.runtime_gpu_only == false and .linea.dropped_events == 0
      and .linea.dropped_host_events == 0 and .linea.dropped_gpu_events == 0
      and ($spans | length) == ($calls | length)
      and all($spans[]; .parent_call_id == 0 or
          (.parent_call_id < .call_id and $calls[.parent_call_id | tostring] != null))
      and ($origin | length) == 1 and ($gpu | length) == 5
      and ([$gpu[].args | [.device_id, .submission_id, .stage]] | unique | length) == ($gpu | length)
      and ([$gpu[] | select(.name == "linea_batched_matmul")] | length) == 3
      and ([$gpu[] | select(.name == "linea_broadcast")] | length) == 2
      and all($gpu[]; .args as $a | $calls[$a.call_id | tostring] as $live
          | $a.device_id > 0 and $a.submission_id > 0 and $a.stage >= 0
          and $live != null and $live.parent_call_id == $a.parent_call_id
          and $a.origin_call_id == $origin[0].args.call_id)
'
jq -e "$provenance" "$recorded" > /dev/null; or exit 1
# Preserve the dispatches and drop counters. A missing source span must fail
# even when the command list alone is complete.
for field in call_id parent_call_id origin_call_id
    set -l missing "$destination/missing-$field.json"
    jq -e --arg field "$field" '
        first(.traceEvents[] | select(.cat == "gpu.dispatch" or .cat == "gpu.metal.command")
            | .args[$field] | select(. > 0)) as $id
        | .traceEvents |= map(select(.cat != "host.call" or .args.call_id != $id))
    ' "$recorded" > "$missing"; or exit 1
    jq -e "$provenance" "$missing" > /dev/null
    if test $status -ne 1
        echo "Expected a missing $field span to fail provenance validation." >&2
        exit 1
    end
end
# Replace a product with a copy of another. Keep the event count, kernel
# counts, host links and drop counters intact.
set -l duplicate "$destination/duplicate-dispatch.json"
jq '
    [.traceEvents | to_entries[] | select(.value.name == "linea_batched_matmul" and
        (.value.cat == "gpu.dispatch" or .value.cat == "gpu.metal.command")) | .key] as $ids
    | .traceEvents[$ids[1]] = .traceEvents[$ids[0]]
' "$recorded" > "$duplicate"; or exit 1
jq -e "$provenance" "$duplicate" > /dev/null
if test $status -ne 1
    echo 'Expected the duplicate GPU dispatch to fail provenance validation.' >&2
    exit 1
end
echo "Recorded GPU provenance verified in $recorded"

# External native tracing can use dispatch identities without perturbing
# command buffers with timestamp counter commands.
set -l identities "$destination/identities.json"
env LINEA_PROFILE_TIMESTAMPS=0 LINEA_PROFILE_CAPACITY=4096 LINEA_PROFILE_LABELS=1 "$compiler" profile -O3 runtime/tests/gpu_runtime/profile_calibration.lin --gpu --trace "$identities"; or exit 1
jq -e --slurpfile baseline "$trace" '
    def dispatch: select(.cat == "gpu.dispatch" or .cat == "gpu.metal.command");
    [.traceEvents[] | dispatch] as $gpu
    | [.traceEvents[] | select(.cat == "gpu.calibration")] as $clock
    | def geometry: [.name, .args.shader_hash, .args.groups_x, .args.groups_y, .args.workgroup_width, .args.push, .args.indirect];
    .linea.gpu_requested and .linea.gpu_timestamps_requested == false
      and $baseline[0].linea.gpu_timestamps_requested == true
      and .linea.dropped_gpu_events == 0 and ($gpu | length) == 60
      and ($clock | length) == 0
      and all($gpu[]; .args.valid_ticks == false and .args.timestamp_bits == 0
          and .args.device_id > 0 and .args.command_id > 0 and .args.submission_id > 0)
      and ([$gpu[] | geometry] | sort) == ([$baseline[0].traceEvents[] | dispatch | geometry] | sort)
' "$identities" > /dev/null; or exit 1
echo "GPU identity-only trace verified in $identities"

set -l invalid "$destination/invalid-timestamps.json"
if env LINEA_PROFILE_TIMESTAMPS=invalid "$compiler" profile -O3 runtime/tests/gpu_runtime/profile_calibration.lin --gpu --trace "$invalid" > "$destination/invalid.stdout" 2> "$destination/invalid.stderr"
    exit 1
end
not test -e "$invalid"; or exit 1
grep -Fq 'invalid LINEA_PROFILE_TIMESTAMPS (0 or 1)' "$destination/invalid.stderr"; or exit 1
shasum -a 256 -c "$destination/compiler.sha256"; or exit 1
