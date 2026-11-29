#!/usr/bin/env bash
set -euo pipefail
# Run in the pinned Nix shell, or supply absolute pinned tools directly.
if [[ $# != 3 ]]; then
  echo 'usage: check.sh OUTPUT-DIR ATTEMPT-NAME LLVM-CONFIG' >&2
  exit 2
fi
src=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd)
name=$2
trap 'status=$?; printf "exit_code=%s\n" "$status" > "$out/$name-status.txt"' EXIT
config=$3
cxx=$(command -v "${CXX:-clang++}")
cc=$(command -v "${CC:-cc}")
[[ $("$config" --version) == 21.1.8 ]] || { echo 'LLVM21.1.8 required' >&2; exit 2; }
for suffix in '' '-protocol-test' '-cost-test'; do
  [[ ! -e "$out/$name$suffix" ]] || { echo 'preserve existing executable: choose a new attempt name' >&2; exit 2; }
done
read -r -a flags <<< "$("$config" --cxxflags)"
read -r -a libraries <<< "$("$config" --link-shared --libfiles)"
read -r -a system <<< "$("$config" --link-shared --system-libs)"
rpaths=()
for library in "${libraries[@]}"; do rpaths+=("-Wl,-rpath,$(dirname "$library")"); done
shasum -a 256 "$src/main.cpp" "$src/test_protocol.cpp" "$src/cost_test.cpp" "$src/check.sh" "$cxx" "$cc" "$config" "${libraries[@]}" > "$out/$name-inputs.sha256"
build_id=$(shasum -a 256 "$out/$name-inputs.sha256" | cut -d ' ' -f1)
for unit in main test_protocol cost_test; do
  suffix=''
  [[ $unit != test_protocol ]] || suffix='-protocol-test'
  [[ $unit != cost_test ]] || suffix='-cost-test'
  args=("$cxx" "${flags[@]}" -std=c++17 -O0 -g0 -Wall -Wextra -Wno-unused-parameter "-DLINEA_TARGET_PLAN_BUILD_ID=\"$build_id\"" "$src/$unit.cpp" "${libraries[@]}" "${system[@]}" "${rpaths[@]}" -o "$out/$name$suffix")
  printf '%q ' "${args[@]}" >> "$out/$name-build-argv.txt"
  printf '\n' >> "$out/$name-build-argv.txt"
  "${args[@]}" > "$out/$name-$unit-build.log" 2>&1
 done
"$out/$name-protocol-test" "$out/$name" "$cc" "$out/$name-evidence" > "$out/$name-protocol.log" 2>&1
"$out/$name-cost-test" > "$out/$name-cost.log" 2>&1
shasum -a 256 "$out/$name" "$out/$name-protocol-test" "$out/$name-cost-test" > "$out/$name-executables.sha256"
printf 'helper=%s build_id=%s\n' "$out/$name" "$build_id"
