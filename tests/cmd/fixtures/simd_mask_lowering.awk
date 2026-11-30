# Compare exact source call chains, not arbitrary vector operations in a module.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function wrapper(name, rest) {
    if (name !~ /^lin[.]mask_kernel;(equal|less|less_equal|select)([$][^ ]*)?$/) return ""
    rest = name; sub(/^lin[.]mask_kernel;/, "", rest); sub(/[$].*$/, "", rest); return rest
}
function helper(name, rest) {
    if (name !~ /^lin[.]std[.]simd;(equal|less|less_equal|select)\[Float32,4\]([$][^ ]*)?$/) return ""
    rest = name; sub(/^lin[.]std[.]simd;/, "", rest); sub(/\[.*$/, "", rest); return rest
}
function fail(message) { print "SIMD mask source lowering: " message > "/dev/stderr"; failed = 1 }
/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    operation = wrapper(current)
    if (operation == "") operation = helper(current)
    if (operation != "") {
        bodies[current]++
        header = $0
        if (gsub(/!llvm[.]ptr/, "", header) != (operation == "select" ? 4 : 3))
            fail("helper/wrapper changed its ordinary array ABI")
    }
}
current == "lin.;main" && /func.call @"lin[.]mask_kernel;/ {
    target = symbol($0); operation = wrapper(target)
    if (operation == "") fail("unexpected source wrapper target")
    else targets[operation, ++calls[operation]] = target
}
wrapper(current) != "" && /func.call @"lin[.]std[.]simd;/ {
    target = symbol($0)
    if (helper(target) != wrapper(current)) fail("wrapper selects a different helper")
    else { links[current]++; callee[current] = target }
}
helper(current) != "" && current ~ /[$][0-9]+simd\[/ && /^[ \t]*%[[:alnum:]_.]+ = / && /fastmath/ { fail("floating relaxation in mask helper") }
helper(current) != "" && /vector</ { vector[current]++ }
/^  }$/ { current = "" }
END {
    count = split("equal less less_equal select", operations, " ")
    for (i = 1; i <= count; i++) {
        operation = operations[i]
        if (calls[operation] != 2) { fail(operation ": expected two source wrapper calls"); continue }
        plain = targets[operation, 1]; requested = targets[operation, 2]
        if (plain == requested || links[plain] != 1 || links[requested] != 1)
            fail(operation ": source calls must select distinct wrapper bodies and direct helper calls")
        a = callee[plain]; b = callee[requested]
        if (a == b || bodies[a] != 1 || bodies[b] != 1)
            fail(operation ": wrappers must select distinct defined helper bodies")
        if (vector[a] != 0) fail(operation ": plain helper unexpectedly contains vector operations")
        if (operation == "select") {
            mp_require_selection(b, "f32", 4)
        } else {
            predicate = operation == "equal" ? "oeq" : operation == "less" ? "olt" : "ole"
            mp_require(b, predicate, "f32", 4)
        }
    }
    if (failed) exit 1
    print "ordinary mask helpers retain scalar bodies"
    print "qualified mask calls select vector predicates and bit-preserving selection"
}
