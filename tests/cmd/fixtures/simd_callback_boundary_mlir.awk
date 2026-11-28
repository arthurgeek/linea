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
function known_apply(name) { return index(name, "lin.;apply_known[") == 1 }
function known_leaf(name) {
    return name == "lin.;twice_known" || name ~ /^lin[.];twice_known[$]21simd\[[01]+\]$/
}
function fail(message) {
    print "SIMD callback boundary: " message > "/dev/stderr"
    failed = 1
}
/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    headers[current] = $0
    if (known_apply(current)) known_definitions++
    if (known_leaf(current)) known_leaves++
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
current == "lin.;main" && /func.call @"lin[.];apply_known\[/ { known_targets[++known_direct] = symbol($0) }
known_apply(current) && /func.call @/ {
    known_calls[current]++
    known_lambdas[current] = symbol($0)
}
current ~ /^lin[.]lambda[$]/ && /func.call @/ && known_leaf(symbol($0)) {
    lambda_calls[current]++
    lambda_leaves[current] = symbol($0)
}
known_leaf(current) && /arith[.]addf / {
    if ($0 ~ /: vector<4xf32>( loc[(]|$)/) known_vector[current]++
    else if ($0 ~ /: f32( loc[(]|$)/) known_scalar[current]++
    else fail("unexpected known callback arithmetic shape")
}
known_leaf(current) && /arith[.]cmpf uno,.*: vector<4xf32>/ { known_nan[current]++ }
known_leaf(current) && /arith[.]constant dense<0x7FC00000>.*: vector<4xf32>/ { known_quiet[current]++ }
known_leaf(current) && /arith[.]select .*: vector<4xi1>, vector<4xf32>/ { known_select[current]++ }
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
    if (known_definitions != 2 || known_leaves != 2 || known_direct != 3)
        fail("missing plain/requested/plain retained callback chain")
    for (i = 1; i <= known_direct; i++) {
        apply = known_targets[i]
        lambda = known_lambdas[apply]
        leaf = lambda_leaves[lambda]
        if (known_calls[apply] != 1 || lambda !~ /^lin[.]lambda[$]/ || lambda_calls[lambda] != 1 || !known_leaf(leaf))
            fail("known callback did not retain its actual source call chain")
        if (headers[apply] !~ /\(%sret: !llvm[.]ptr, %a0: i64, %a1: !llvm[.]ptr\)/ || headers[lambda] !~ /\(%sret: !llvm[.]ptr, %a0: !llvm[.]ptr\)/ || headers[leaf] !~ /\(%sret: !llvm[.]ptr, %a0: !llvm[.]ptr\)/)
            fail("known callback changed its ordinary array calling convention")
        if (i == 2) {
            if (known_vector[leaf] != 1 || known_scalar[leaf] != 0 || known_nan[leaf] != 1 || known_quiet[leaf] != 1 || known_select[leaf] != 1)
                fail("requested known callback lost packed addition or strict NaN canonicalization")
        } else if (known_scalar[leaf] < 1 || known_vector[leaf] != 0)
            fail("ordinary known callback lost its scalar specialization")
    }
    if (known_direct == 3 && (known_targets[1] != known_targets[3] || known_targets[1] == known_targets[2]))
        fail("known callback plain/requested instance isolation changed")
    if (failed) exit 1
    print "known source calls select scalar/vector bodies with the same ordinary ABI"
    print "opaque call retains its callable and original inout pointer"
    print "fixed C callback retains ordinary body, context pointer and declared u32 ABI"
    print "retained generic lambda preserves plain/requested/plain calls through the ordinary array ABI"
}
