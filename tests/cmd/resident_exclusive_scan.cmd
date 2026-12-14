Resident axis scans build callable images for both prefix modes. The
hardware language target runs the same fixture with required device discovery.

  $ source="$LINEA_ROOT/runtime/tests/gpu_runtime/resident_exclusive_scan.lin"
  $ for body in add_elements max_elements; do
  >   linea dump-mlir --target=gpu --stage=image --scope=all --function="std.tensor.$body" "$source" > "$body.dis" || exit 1
  >   grep -q 'OpEntryPoint GLCompute .* "linea_axis_scan"' "$body.dis" || exit 1
  > done
  $ linea build -O0 "$source" -o scan-debug
  $ linea build -O3 "$source" -o scan-release
