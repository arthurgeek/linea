Resident axis scans build callable images for both prefix modes. The
hardware language target runs the same fixture with required device discovery.

  $ source="$LINEA_ROOT/runtime/tests/gpu_runtime/resident_exclusive_scan.lin"
  $ linea build -O0 "$source" -o scan-debug
  $ linea build -O3 "$source" -o scan-release
