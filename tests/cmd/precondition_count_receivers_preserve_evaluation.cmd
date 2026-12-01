A fixed array's known extent does not erase evaluation of the array that
supplies it. Direct, function-value and dynamic calls preserve the first
checked division failure before the Boolean entry check at O0 and O3.

  $ source="$LINEA_ROOT/tests/preconditions/count_receiver_evaluation.lin"
  $ linea check "$source"
  $ cc -std=c99 -Wall -Wextra -Werror -pedantic "$LINEA_ROOT/tests/cmd/fixtures/precondition_count_receivers.c" -o inspect-receivers
  $ linea build --check-storage -O0 "$source" -o native-O0
  $ ./inspect-receivers "$PWD/native-O0" "$source"
  8 runtime inputs preserve count receiver evaluation before entry checks
  $ linea build --check-storage -O3 "$source" -o native-O3
  $ ./inspect-receivers "$PWD/native-O3" "$source"
  8 runtime inputs preserve count receiver evaluation before entry checks

A safe, evaluated receiver still allows the known-false call diagnostic.

  $ sed 's/if bounded(0)/if bounded(1)/' "$source" > known-false.lin
  $ set +e; linea check known-false.lin > known-false.log 2>&1; result=$?; set -e; test "$result" -eq 1
  $ grep -Fq 'error[T-Precondition]: constant arguments do not satisfy the function' known-false.log

Removing the entry requirement must be caught by the first execution's
missing division failure, independently of any later location checks.

  $ awk '{ clause="where requires(([UInt64(10) / active]).length() == 0)"; at=index($0, clause); if (at) $0=substr($0, 1, at-1) substr($0, at+length(clause)); print }' "$source" > missing-entry.lin
  $ linea build --check-storage -O3 missing-entry.lin -o missing-entry
  $ set +e; ./inspect-receivers "$PWD/missing-entry" "$PWD/missing-entry.lin" > missing-entry.log 2>&1; result=$?; set -e; test "$result" -eq 1
  $ grep -Fq 'runtime input 1: wrong status or receiver evaluation site (status=0):' missing-entry.log
