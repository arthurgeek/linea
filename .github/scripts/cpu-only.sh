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
identity="$cpu_scratch/linea-identity"
compiler="$cpu_scratch/install/bin/linea"
zig build-exe build/qualification/compiler_identity.zig -O ReleaseSmall -femit-bin="$identity"
probe=build/ci-stale-compiler-probe.txt
(set -C; echo '// provenance fixture A' > "$probe")
trap 'rm -f "$probe"' EXIT
"$identity" build "$compiler" false -j1 --cache-dir "$cpu_scratch/cache" test-cpu-only install

verify() {
  "$identity" verify "$compiler" false
}

reject() {
  if verify > "$cpu_scratch/identity.log" 2>&1 || ! grep -Fq "$1" "$cpu_scratch/identity.log"; then
    cat "$cpu_scratch/identity.log" >&2
    echo "Expected identity rejection for $1" >&2
    exit 1
  fi
}

reject_launch() {
  if "$identity" launch "$compiler" false > "$cpu_scratch/identity.log" 2>&1 ||
     ! grep -Fq 'source_sha256 differs' "$cpu_scratch/identity.log"; then
    cat "$cpu_scratch/identity.log" >&2
    exit 1
  fi
}

verify
# A same-length edit with the original mtime must invalidate the launch
# shortcut. Restoring the bytes must allow launch even with a new ctime.
cp -p "$probe" "$cpu_scratch/probe.saved"
echo '// provenance fixture B' > "$probe"
touch -r "$cpu_scratch/probe.saved" "$probe"
reject 'source_sha256 differs'
reject_launch
cp -p "$cpu_scratch/probe.saved" "$probe"
"$identity" launch "$compiler" false >/dev/null
receipt="$cpu_scratch/install/bin/linea.build.json"
mv "$receipt" "$receipt.saved"
echo '{}' > "$receipt"
reject MissingCompilerDigest
mv "$receipt.saved" "$receipt"

planner="$cpu_scratch/bin/linea-target-plan"
printf '%s\n' '#!/bin/sh' 'exit 1' > "$planner"
chmod 700 "$planner"
reject 'target planner on PATH differs'
rm "$planner"

runtime="$cpu_scratch/install/lib/liblinea_rt_checked.a"
cp "$runtime" "$runtime.saved"
printf stale >> "$runtime"
reject 'build information differs'
mv "$runtime.saved" "$runtime"

# A newly added untracked source must invalidate the installed compiler.
extra=src/ci-new-compiler-probe.zig
(set -C; echo '// provenance fixture' > "$extra")
trap 'rm -f "$probe" "$extra"' EXIT
reject 'source_sha256 differs'
reject_launch
rm "$extra"
"$identity" launch "$compiler" false >/dev/null
ln -s "$cpu_scratch/graph.log" "$extra"
reject SymlinkedSource
rm "$extra"
ln -s "$cpu_scratch" std/ci-stale-compiler-probe
extra=std/ci-stale-compiler-probe
reject SymlinkedSource
rm "$extra"
verify
rm "$probe"
trap - EXIT
if [[ $(uname -s) == Linux ]]; then
  echo 'Checking staged file ownership and publication on Linux'
  LINEA_RUNTIME="$cpu_scratch/install/lib/liblinea_rt_checked.a" \
    "$compiler" test std --deny-skips --filter 'staged'
  echo 'Checking Linea parallelism against the Linux affinity mask and CPU quota'
  LINEA_RUNTIME="$cpu_scratch/install/lib/liblinea_rt_checked.a" \
    "$compiler" test std --deny-skips --filter 'CPU quota'
  parallelism="$cpu_scratch/parallelism"
  LINEA_RUNTIME="$cpu_scratch/install/lib/liblinea_rt_checked.a" \
    "$compiler" build runtime/tests/cpu_only/parallelism.lin -o "$parallelism"
  first_cpu=$(awk '/^Cpus_allowed_list:/ { split($2, ids, /[-,]/); print ids[1] }' /proc/self/status)
  test "$(taskset -c "$first_cpu" "$parallelism")" = 1
  actual=$("$parallelism")
  capacity=$(awk '/^Cpus_allowed_list:/ {
    count = split($2, ranges, ",")
    for (i = 1; i <= count; i++) {
      n = split(ranges[i], bounds, "-")
      total += n == 1 ? 1 : bounds[2] - bounds[1] + 1
    }
    print total
  }' /proc/self/status)
  test "$actual" -ge 1
  test "$actual" -le "$capacity"
  echo "Linux affinity allows $capacity CPUs, pinned CPU $first_cpu returned 1, unrestricted Linea parallelism $actual"
  # Independently check the unified hierarchy on the standard Linux mount.
  # The root itself can lack cpu.max even when a child has a finite quota.
  group=$(sed -n 's/^0:://p' /proc/self/cgroup)
  if [[ $group == /* && $group != *$'\n'* && $group != */../* && $group != */.. ]] &&
      awk '$4 == "/" && $5 == "/sys/fs/cgroup" && / - cgroup2 / { found = 1 } END { exit !found }' /proc/self/mountinfo; then
    checked=0
    while :; do
      control="/sys/fs/cgroup${group%/}/cpu.max"
      if [[ -r $control ]]; then
        read -r quota period < "$control"
        echo "Live cgroup $group quota $quota/$period"
        checked=1
        if [[ $quota != max ]]; then
          bound=$(( (quota + period - 1) / period ))
          if (( bound < capacity )); then capacity=$bound; fi
        fi
      fi
      if [[ $group == / ]]; then break; fi
      group=${group%/*}
      if [[ -z $group ]]; then group=/; fi
    done
    if (( checked )); then
      test "$actual" -eq "$capacity"
      echo "Live cgroup bound $capacity, Linea parallelism $actual"
    else
      echo 'Live cgroup quota check unavailable without a readable cpu.max'
    fi
  else
    echo 'Live cgroup quota check unavailable without a standard unified mount'
  fi
fi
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
echo 'Checking numerical qualification and evidence rejection without GPU tools'
env LINEA_RUNTIME="$cpu_scratch/install/lib/liblinea_rt_checked.a" \
  "$compiler" test --deny-skips -O2 build/qualification/numerical-bench-summary.lin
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
