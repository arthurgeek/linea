function symbol(line) {
    sub(/^.*@"/, "", line)
    sub(/".*$/, "", line)
    return line
}
function fail(message) {
    print "ordinary structured lowering: " message > "/dev/stderr"
    failed = 1
}
/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    if (current == "lin.ordinary_kernel;scale" || current == "lin.ordinary_kernel;checked_add") bodies[current]++
}
current == "lin.;main" && /func.call @"lin[.]ordinary_kernel;/ { calls[symbol($0)]++ }
current == "lin.ordinary_kernel;scale" {
    if (/^[ \t]*scf[.]for /) loops++
    if (/^[ \t]*%[[:alnum:]_.]+ = arith[.]mulf .* : f32( loc[(]|$)/) scalar++
    if (/^[ \t]*%[[:alnum:]_.]+ = arith[.].* : vector</) vectors++
    if (/^[ \t]*cf[.]cond_br /) branches++
}
current == "lin.ordinary_kernel;checked_add" {
    if (/^[ \t]*scf[.]for /) checked_loops++
    if (/^[ \t]*cf[.]cond_br /) checked_branches++
    if (/^[ \t]*func[.]call @linea_trap/) traps++
}
/^  }$/ { current = "" }
END {
    if (bodies["lin.ordinary_kernel;scale"] != 1 || calls["lin.ordinary_kernel;scale"] != 1) fail("missing selected ordinary scale body")
    if (bodies["lin.ordinary_kernel;checked_add"] != 1 || calls["lin.ordinary_kernel;checked_add"] != 1) fail("missing selected checked body")
    if (loops != 1 || scalar != 2 || vectors || branches) fail("ordinary float loop must be structured and scalar")
    if (checked_loops || checked_branches == 0 || traps == 0) fail("checked integer work must retain its CFG and traps")
    if (failed) exit 1
    print "ordinary array arithmetic uses a scalar SCF loop without SIMD qualification"
    print "checked integer arithmetic retains its original CFG and traps"
}
