function symbol(line) {
    sub(/^.*@"/, "", line)
    sub(/".*$/, "", line)
    return line
}
function observer(name) {
    return name == "lin.;observe" || name ~ /^lin[.];observe[$]21simd\[[01]+\]$/
}
function exits(name) {
    return name == "lin.;exits" || name ~ /^lin[.];exits[$]21simd\[[01]+\]$/
}
function fail(message) {
    print "SIMD defer placement: " message > "/dev/stderr"
    failed = 1
}
/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    if (observer(current)) {
        functions[current]++
        definitions++
        header = $0
        if (header !~ /\(%sret: !llvm[.]ptr, %a0: !llvm[.]ptr\) attributes /)
            fail("observer changed the ordinary array ABI")
    }
}
exits(current) && /^[ \t]*func.call @"lin[.];observe/ {
    target = symbol($0)
    if (!observer(target)) {
        fail("deferred call names another function sharing a prefix")
        next
    }
    calls++
    targets[calls] = target
    if ($0 !~ /: \(!llvm[.]ptr, !llvm[.]ptr\) -> \(\)/)
        fail("deferred call changed the ordinary array ABI")
}
current in functions && /^[ \t]*%[[:alnum:]_.]+ = arith[.]addf / {
    if ($0 ~ /: vector<4xf32>( loc[(]|$)/) vector[current]++
    else if ($0 ~ /: f32( loc[(]|$)/) scalar[current]++
    else fail("observer has an unexpected arithmetic shape")
}
/^  }$/ { current = "" }
END {
    if (definitions != 2) fail("expected ordinary and requested observer bodies")
    if (calls != 2) fail("expected two executions of the deferred source call")
    for (i = 1; i <= calls; i++) {
        target = targets[i]
        if (functions[target] != 1) fail("selected observer has no unique body")
        if (scalar[target] > 0 && vector[target] == 0) plain_calls++
        else if (vector[target] == 1 && scalar[target] == 0) requested_calls++
        else fail("selected observer has no exact scalar or vector addition")
    }
    # Source lowering emits the early-return placement before the tail.
    if (calls == 2 && (scalar[targets[1]] < 1 || vector[targets[1]] != 0 || vector[targets[2]] != 1 || scalar[targets[2]] != 0))
        fail("early/tail placement modes were swapped")
    if (plain_calls != 1 || requested_calls != 1)
        fail("exits did not select one ordinary and one requested execution")
    if (failed) exit 1
    print "early and tail defer executions select independent scalar/vector bodies"
    print "both calls retain the ordinary array ABI"
}
