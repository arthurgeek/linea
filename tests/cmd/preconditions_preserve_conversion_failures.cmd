Requirement arithmetic uses the same checked conversions as ordinary function
bodies. Runtime-dependent negative and upper-bound values retain the exact
failure kind and authored site; positive values complete normally.

  $ source="$LINEA_ROOT/tests/preconditions/conversion_entry_bounds.lin"
  $ cc -std=c99 -Wall -Wextra -Werror -pedantic "$LINEA_ROOT/tests/cmd/fixtures/precondition_conversion_bounds.c" -o inspect-conversions
  $ linea build --check-storage -O0 "$source" -o native-O0
  $ ./inspect-conversions "$PWD/native-O0" "$source"
  7 runtime inputs preserve ordinary checked conversions at entry and body sites
  $ linea build --check-storage -O3 "$source" -o native-O3
  $ ./inspect-conversions "$PWD/native-O3" "$source"
  7 runtime inputs preserve ordinary checked conversions at entry and body sites

Removing the entry guard still leaves both ordinary conversion bodies in the
program, so counting their traps cannot satisfy this oracle.

  $ sed 's/ where requires(UInt8(active) < 3)//' "$source" > missing-guard.lin
  $ linea build --check-storage -O3 missing-guard.lin -o missing-guard
  $ if ./inspect-conversions "$PWD/missing-guard" "$source" > rejected 2>&1; then echo "missing guard passed"; exit 1; fi
  $ grep -F 'runtime input 2: wrong status or conversion site (status=0)' rejected > /dev/null && echo 'missing entry guard rejected'
  missing entry guard rejected
