Resident axis scans build their callable image before execution. The program
checks both prefix modes across workgroups, strict rounding, and empty output.

  $ source="$LINEA_ROOT/runtime/tests/gpu_runtime/resident_exclusive_scan.lin"
  $ linea run -O0 "$source"
  $ linea run -O3 "$source"
