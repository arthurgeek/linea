# Inspect real source calls and their selected bodies before LLVM optimization.
function family(name) {
    name = simd_source(name)
    if (sub(/^lin[.]flow_kernel;/, "", name) && name in expected) return name
    return ""
}
function fail(message) {
    print "SIMD array flow: " message > "/dev/stderr"
    failed = 1
}
BEGIN {
    expected["joined"] = 1
    expected["overwritten"] = 0
    expected["loop_carried"] = 1
    expected["matched"] = 1
    expected["constructed_field"] = 1
    expected["written_field"] = 1
    expected["deferred_write"] = 1
    expected["early_return"] = 1
}
/^  func.func .*@".*[{]$/ {
    current = simd_symbol($0)
    owner = family(current)
    if (owner != "") definitions[current]++
}
current == "lin.;main" && /func.call @"lin[.]flow_kernel;/ {
    target = simd_symbol($0)
    owner = family(target)
    if (owner != "") targets[owner, ++calls[owner]] = target
}
/^  }$/ { current = "" }
END {
    for (owner in expected) {
        if (calls[owner] != 2) {
            fail(owner ": expected two source calls, found " calls[owner])
            continue
        }
        plain = targets[owner, 1]
        requested = targets[owner, 2]
        if (definitions[plain] != 1 || vector[plain] != 0 || scalar[plain] < 1)
            fail(owner ": ordinary call must use scalar operations")
        if (definitions[requested] != 1 || vector[requested] != expected[owner] ||
            (expected[owner] == 0 && scalar[requested] < 1))
            fail(owner ": requested call lost or over-promoted a SIMD operation")
        if (expected[owner] != 0 && plain == requested)
            fail(owner ": ordinary and requested calls selected one body")
    }
    if (failed) exit 1
    print "ordinary calls retain scalar operations"
    print "requested calls retain independent flow and component modes"
    print "strong overwrite clears the previous request"
}
