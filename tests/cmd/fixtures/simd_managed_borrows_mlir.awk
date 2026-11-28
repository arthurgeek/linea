function symbol(line) {
    sub(/^.*@"/, "", line)
    sub(/".*$/, "", line)
    return line
}
function family(name) {
    return name == "lin.;double_and_observe" || name ~ /^lin[.];double_and_observe[$]21simd\[[01]+\]$/
}
function fail(message) {
    print "SIMD managed borrow: " message > "/dev/stderr"
    failed = 1
}
/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    if (family(current)) {
        functions[current]++
        definitions++
        if ($0 !~ /\(%a0: !llvm[.]ptr\) -> !llvm[.]ptr /)
            fail("inout/borrow function changed the ordinary pointer ABI")
    }
}
current == "lin.;main" && /func.call @"lin[.];double_and_observe/ {
    targets[++calls] = symbol($0)
    if ($0 !~ /: \(!llvm[.]ptr\) -> !llvm[.]ptr /)
        fail("source call changed the ordinary pointer ABI")
}
family(current) && /arith[.]addf / {
    if ($0 ~ /: vector<4xf32>( loc[(]|$)/) vector[current]++
    else if ($0 ~ /: f32( loc[(]|$)/) scalar[current]++
    else fail("unexpected addition shape")
}
# Follow the ABI pointer's local spill, not an unrelated arithmetic temporary.
family(current) && /llvm.store %a0, / {
    slot = $3
    sub(/,/, "", slot)
    parameter_slot[current, slot] = 1
}
family(current) && / = llvm.load .*: !llvm[.]ptr -> !llvm[.]ptr / {
    if (parameter_slot[current, $4]) aliases[current, $1] = 1
}
family(current) && /func.return / {
    if (!aliases[current, $2]) fail("returned view is not the incoming inout pointer")
    returns[current]++
}
/^  }$/ { current = "" }
END {
    if (definitions != 2) fail("expected separate ordinary/requested bodies, found " definitions)
    if (calls != 2) fail("expected both managed source calls, found " calls)
    if (calls == 2) {
        plain = targets[1]
        requested = targets[2]
        if (plain == requested) fail("managed ordinary and requested inputs selected the same body")
        if (functions[plain] != 1 || scalar[plain] < 1 || vector[plain] != 0)
            fail("ordinary managed input did not select scalar addition")
        if (functions[requested] != 1 || vector[requested] != 1 || scalar[requested] != 0)
            fail("requested managed input did not select vector addition")
        if (returns[plain] != 1 || returns[requested] != 1)
            fail("both returned views must retain their original inout pointer")
    }
    if (failed) exit 1
    print "managed ordinary/requested calls retain one-pointer ABI and select scalar/vector addition"
    print "both returned views are the original inout pointer"
}
