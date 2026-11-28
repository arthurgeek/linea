function symbol(line) {
    sub(/^.*@"/, "", line)
    sub(/".*$/, "", line)
    return line
}
function family(name) {
    return name == "lin.;double_and_identify" || name ~ /^lin[.];double_and_identify[$]21simd\[[01]+\]$/
}
function opaque(name) {
    return name == "lin.;call_through_value" || name ~ /^lin[.];call_through_value[$]21simd\[[01]+\]$/
}
function fail(message) {
    print "SIMD callback boundary: " message > "/dev/stderr"
    failed = 1
}
/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    if (family(current)) {
        bodies[current]++
        definitions++
        if ($0 !~ /\(%a0: !llvm[.]ptr\) -> i64 /)
            fail("source inout function changed its ordinary ABI")
    }
    if (opaque(current) && $0 !~ /\(%a0: !llvm[.]ptr, %a1: !llvm[.]ptr\) -> i64 /)
        fail("opaque callable changed its ordinary pointer ABI")
    if (current == "lcb.;double_and_identify") {
        entries++
        if ($0 !~ /\(%p0: !llvm[.]ptr\) -> i32 /)
            fail("C callback changed its declared pointer/u32 ABI")
    }
}
current == "lin.;main" && /func.call @"lin[.];double_and_identify/ { targets[++direct] = symbol($0) }
current == "lin.;main" && /func.constant @"lcb[.];double_and_identify"/ { callback_addresses++ }
current == "lin.;main" && /func.constant @"lin[.];double_and_identify"/ { ordinary_addresses++ }
current == "lin.;main" && /func.call @boundary_dispatch/ {
    foreign_calls++
    if ($0 !~ /: \(!llvm[.]ptr, !llvm[.]ptr\) -> i32 /)
        fail("foreign call changed the paired-context ABI")
}
family(current) && /arith[.]addf / {
    if ($0 ~ /: vector<4xf32>( loc[(]|$)/) vector[current]++
    else if ($0 ~ /: f32( loc[(]|$)/) scalar[current]++
    else fail("unexpected arithmetic shape")
}
opaque(current) && /llvm.store %a[01], / {
    arg = $2
    sub(/,/, "", arg)
    slots[current, $3] = arg
}
opaque(current) && / = llvm.load .*: !llvm[.]ptr -> !llvm[.]ptr / { aliases[current, $1] = slots[current, $4] }
opaque(current) && / = llvm.call %/ {
    operands = $4
    sub(/[(]/, " ", operands)
    sub(/[)].*$/, "", operands)
    split(operands, parts, " ")
    if (aliases[current, parts[1]] != "%a0" || aliases[current, parts[2]] != "%a1")
        fail("opaque call changed the callable or original inout pointer")
    if ($0 !~ /: !llvm[.]ptr, \(!llvm[.]ptr\) -> i64 /)
        fail("opaque call changed its ordinary result ABI")
    indirect++
}
current == "lcb.;double_and_identify" && /func.call @"lin[.];double_and_identify/ {
    if (symbol($0) != "lin.;double_and_identify" || $0 !~ /"\(%p0\)/)
        fail("C entry does not call the ordinary body with the original context pointer")
    entry_calls++
}
/^  }$/ { current = "" }
END {
    if (definitions != 2 || direct != 2) fail("expected ordinary/requested source bodies and their two direct calls")
    if (direct == 2) {
        if (targets[1] == targets[2]) fail("known ordinary and requested calls select the same body")
        if (bodies[targets[1]] != 1 || scalar[targets[1]] < 1 || vector[targets[1]] != 0)
            fail("ordinary known call does not select scalar arithmetic")
        if (bodies[targets[2]] != 1 || vector[targets[2]] != 1 || scalar[targets[2]] != 0)
            fail("requested known call does not select vector arithmetic")
    }
    if (indirect < 1) fail("missing actual opaque indirect call")
    if (entries != 1 || entry_calls != 1 || callback_addresses != 1 || ordinary_addresses < 1 || foreign_calls != 1)
        fail("missing fixed ordinary function address or foreign callback boundary")
    if (failed) exit 1
    print "known source calls select scalar/vector bodies with the same ordinary ABI"
    print "opaque call retains its callable and original inout pointer"
    print "fixed C callback retains ordinary body, context pointer and declared u32 ABI"
}
