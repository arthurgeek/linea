#!/usr/bin/env bash
# Run inside nix develop .#cpu. No GPU SDK or loader belongs to that shell.
set -euo pipefail
if [[ ${LINEA_DEV_GPU-} != false || ${LINEA_RELEASE_PREFIX-} != "$PWD/zig-out/release-cpu" ||
      $PATH != "$PWD/build/bin:$PWD/zig-out/release-cpu/bin:"* || $(command -v linea-update) != "$PWD/build/bin/linea-update" ]]; then
  echo 'CPU shell lost the common checkout PATH setup' >&2
  exit 1
fi
if [[ $(command -v linea) != "$PWD/build/bin/linea" ]]; then
  echo 'CPU shell selected a compiler from outside this checkout' >&2
  exit 1
fi
if LINEA_RELEASE_PREFIX="$PWD/zig-out/release" linea --help >/dev/null 2>&1; then
  echo 'CPU shell accepted a mismatched release prefix' >&2
  exit 1
fi
if LINEA_RELEASE_PREFIX="$PWD/zig-out/release" linea --print-compiler-path >/dev/null 2>&1; then
  echo 'CPU shell reported a compiler from a mismatched prefix' >&2
  exit 1
fi
if test "${1-}" = --check-shell; then
  echo 'CPU shell retains common checkout setup'
  exit 0
fi
cpu_scratch=${1:?usage: cpu-only.sh ABSOLUTE-SCRATCH-DIRECTORY [GPU-CONTROL-COMPILER]}
gpu_control_compiler=${2-}
mkdir -p "$cpu_scratch"
cpu_scratch=$(cd "$cpu_scratch" && pwd)
mkdir -p "$cpu_scratch/bin" "$cpu_scratch/poison/include/vulkan"
printf '%s\n' '#error CPU-only builds must not include Vulkan headers' > "$cpu_scratch/poison/include/vulkan/vulkan.h"
export LINEA_CPU_REAL_MLIR_OPT
export LINEA_CPU_REAL_MLIR_TRANSLATE
LINEA_CPU_REAL_MLIR_OPT=$(command -v mlir-opt)
LINEA_CPU_REAL_MLIR_TRANSLATE=$(command -v mlir-translate)
export LINEA_CPU_POISON_MARKER="$cpu_scratch/gpu-tool-used"
rm -f "$LINEA_CPU_POISON_MARKER"
cat > "$cpu_scratch/bin/mlir-opt" <<'WRAPPER'
#!/usr/bin/env bash
for argument in "$@"; do
  case "$argument" in
    *spirv*|*gpu.module*) printf '%s\n' "$argument" >> "$LINEA_CPU_POISON_MARKER"; exit 97 ;;
  esac
done
exec "$LINEA_CPU_REAL_MLIR_OPT" "$@"
WRAPPER
cat > "$cpu_scratch/bin/mlir-translate" <<'WRAPPER'
#!/usr/bin/env bash
for argument in "$@"; do
  case "$argument" in
    *spirv*) printf '%s\n' "$argument" >> "$LINEA_CPU_POISON_MARKER"; exit 97 ;;
  esac
done
exec "$LINEA_CPU_REAL_MLIR_TRANSLATE" "$@"
WRAPPER
for command in spirv-val spirv-dis; do
  cat > "$cpu_scratch/bin/$command" <<'WRAPPER'
#!/usr/bin/env bash
printf '%s\n' "$0 $*" >> "$LINEA_CPU_POISON_MARKER"
exit 97
WRAPPER
done
chmod +x "$cpu_scratch/bin/"*
export PATH="$cpu_scratch/bin:$PATH"
# Construct the graph with no Vulkan configuration at all first.
env -u LINEA_VULKAN_HEADERS -u LINEA_VULKAN_LOADER \
  zig build -Dgpu=false --help > "$cpu_scratch/graph.log"
# An accidentally selected Vulkan provider now hits a poisoned header even
# on a host that has a Vulkan SDK installed outside this shell.
export LINEA_VULKAN_HEADERS="$cpu_scratch/poison"
export LINEA_VULKAN_LOADER="$cpu_scratch/poison"
# The decoder specializes a large numerical program. Use the release
# compiler for the application and keep the unit cases below in Debug.
echo 'Building and exercising the CPU-only compiler and runtimes'
python3 -B - "$cpu_scratch" <<'PY'
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, "build/qualification")
import compiler_identity as identity

scratch = Path(sys.argv[1])
compiler = scratch / "install/bin/linea"
identity.install(compiler, "false", ["-j1", "--cache-dir", str(scratch / "cache"),
                                     "test-cpu-only", "install"])
command = [sys.executable, str(identity.__file__), "verify", str(compiler), "false"]
subprocess.run(command, check=True)

def reject(expected):
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode == 0 or expected not in result.stderr:
        raise SystemExit(f"expected identity rejection for {expected}: {result.stderr}")

receipt = compiler.with_name("linea.build.json")
original = receipt.read_bytes()
try:
    receipt.write_text("{}")
    reject("compiler digest differs")
finally:
    receipt.write_bytes(original)

planner = scratch / "bin/linea-target-plan"
with planner.open("x") as stream:
    stream.write("#!/bin/sh\nexit 1\n")
try:
    planner.chmod(0o700)
    reject("target planner on PATH differs")
finally:
    planner.unlink()

runtime = compiler.parent.parent / "lib/liblinea_rt_checked.a"
size = runtime.stat().st_size
try:
    with runtime.open("ab") as stream:
        stream.write(b"stale")
    reject("build information differs")
finally:
    with runtime.open("r+b") as stream:
        stream.truncate(size)

# A newly added untracked source must invalidate the installed compiler.
probe = identity.ROOT / "src/ci-stale-compiler-probe.zig"
with probe.open("x") as stream:
    stream.write("// provenance fixture\n")
try:
    reject("source_sha256 differs")
finally:
    probe.unlink()
subprocess.run(command, check=True)
PY
if test -n "$gpu_control_compiler"; then
  echo 'Checking provider selection across compiler and runtime variants'
  for variant in 0 1; do
    fake_archive="$cpu_scratch/install/test-fixtures/liblinea_rt_fake_gpu$variant.a"
    cpu_archive="$cpu_scratch/install/lib/liblinea_rt.a"
    if test "$variant" = 1; then cpu_archive="$cpu_scratch/install/lib/liblinea_rt_checked.a"; fi
    opened=$(env LINEA_RUNTIME="$fake_archive" "$gpu_control_compiler" run runtime/tests/cpu_only/capability_available.lin)
    test "$opened" = 'fake GPU acquisition entered'
    env LINEA_RUNTIME="$cpu_archive" "$gpu_control_compiler" run runtime/tests/cpu_only/capability_unavailable.lin
  done
fi
echo 'Running CPU-only benchmark examples'
env LINEA_RUNTIME="$cpu_scratch/install/lib/liblinea_rt_checked.a" \
  "$cpu_scratch/install/bin/linea" test --deny-skips --filter CPU examples/benchmark_execution
echo 'Checking compiler cache and device admission in Debug'
zig build -Dgpu=false -j1 --cache-dir "$cpu_scratch/cache" \
  --prefix "$cpu_scratch/install" test \
  -Dtest-filter='the cache stamps every tool a build runs'
zig build -Dgpu=false -j1 --cache-dir "$cpu_scratch/cache" \
  --prefix "$cpu_scratch/install" test \
  -Dtest-filter='CPU-only compiler gates only certified device acquisition'
zig build -Dgpu=false -j1 --cache-dir "$cpu_scratch/cache" \
  --prefix "$cpu_scratch/install" test \
  -Dtest-filter='CPU-only preparation bypasses device admission independently of tool arguments'
if test -e "$LINEA_CPU_POISON_MARKER"; then
  cat "$LINEA_CPU_POISON_MARKER" >&2
  echo 'CPU-only execution invoked a GPU tool' >&2
  exit 1
fi
echo 'CPU-only compiler, both runtime archives, capability matrix, tensors and fibers passed without GPU tools'
