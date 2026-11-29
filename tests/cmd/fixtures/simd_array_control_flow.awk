# Inspect real source calls and their selected bodies before LLVM optimization.
function symbol(line) {
    sub(/^.*@"/, "", line)
    sub(/".*$/, "", line)
    return line
}
function family(name,    base) {
    for (base in expected) {
        if (name == "lin.flow_kernel;" base || name ~ ("^lin[.]flow_kernel;" base "[$]21simd\\[[01]+\\]$")) return base
    }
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
    current = symbol($0)
    owner = family(current)
    if (owner != "") definitions[current]++
}
current == "lin.;main" && /func.call @"lin[.]flow_kernel;/ {
    target = symbol($0)
    owner = family(target)
    if (owner != "") targets[owner, ++calls[owner]] = target
}
/^  }$/ { current = "" }
END {
    for (f in definitions) {
        vectors[f]=wf_count(f,"mulf","f32",1); scalars[f]=wf_count(f,"mulf","f32",0)
        wf_require(f,"mulf","f32",4,1)
    }
    for (owner in expected) {
        if (calls[owner] != 2) {
            fail(owner ": expected two source calls, found " calls[owner])
            continue
        }
        plain = targets[owner, 1]
        requested = targets[owner, 2]
        if (definitions[plain] != 1 || vectors[plain] != 0 || scalars[plain] < 1)
            fail(owner ": ordinary call must use scalar operations")
        keep_scalar = owner == "early_return" || expected[owner] == 0
        if (definitions[requested] != 1 || vectors[requested] != expected[owner] || (keep_scalar ? scalars[requested] < 1 : scalars[requested] != 0))
            fail(owner ": requested call lost or over-promoted a SIMD operation")
        if (expected[owner] != 0 && plain == requested)
            fail(owner ": ordinary and requested calls selected one body")
    }
    if (failed) exit 1
    print "ordinary calls retain scalar operations"
    print "requested calls retain independent flow and component modes"
    print "strong overwrite clears the previous request"
}
