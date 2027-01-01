Only a named GPU test followed immediately by its unavailable-device
diagnostic may be skipped. Use the checked names and the same normalizer
as the library transcript, without compiling the library again.

  $ source="$LINEA_ROOT/tests/cmd/the_library_tests_itself.cmd"
  $ normalize="$LINEA_ROOT/tests/cmd/fixtures/library_gpu_outcomes.awk"
  $ awk '/^  (ok    |GPU   )/ { print substr($0,3) }' "$source" > names
  $ count=$(wc -l < names)
  $ for scenario in pass skip missing wrong consecutive summary unexpected duplicate omitted; do
  >   awk -v kind="$scenario" '
  >     /^GPU   / {
  >       gpu++
  >       if (gpu == 1 && kind == "omitted") next
  >       if (gpu == 1 && kind == "duplicate") { print "ok    " substr($0,7); passed++ }
  >       if (kind == "pass") { print "ok    " substr($0,7); passed++; next }
  >       skipped++
  >       if (gpu == 1 && kind == "summary") { last = "SKIP  " substr($0,7); next }
  >       print "SKIP  " substr($0,7)
  >       if ((gpu == 1 && kind == "missing") || (gpu <= 2 && kind == "consecutive")) next
  >       if (gpu == 1 && kind == "wrong") print "        other reason"
  >       else print "        GPU device unavailable"
  >       next
  >     }
  >     NR == 1 && kind == "unexpected" { print "SKIP  " substr($0,7); print "        GPU device unavailable"; skipped++; next }
  >     { print; passed++ }
  >     END {
  >       if (last) print last
  >       print ""
  >       print passed " passed, 0 failed, " (skipped+0) " skipped"
  >     }
  >   ' names > input || exit 1
  >   status=0
  >   awk -v expected="$count" -f "$normalize" input > actual || status=$?
  >   case "$scenario" in
  >     pass|skip)
  >       test "$status" = 0 || exit 1
  >       sed '/^$/,$d' actual | cmp - names || exit 1
  >       ;;
  >     *) test "$status" = 1 || { echo "accepted $scenario"; exit 1; } ;;
  >   esac
  > done
