# Compare exact source call chains, not arbitrary vector operations in a module.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function wrapper(name, rest) {
    if (name !~ /^lin[.]mask_kernel;(equal|less|less_equal|select)([$]21simd\[[01]+\])?$/) return ""
    rest = name; sub(/^lin[.]mask_kernel;/, "", rest); sub(/[$].*$/, "", rest); return rest
}
function helper(name, rest) {
    if (name !~ /^lin[.]std[.]simd;(equal|less|less_equal|select)\[Float32,4\]([$]21simd\[[01]+\])?$/) return ""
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
helper(current) != "" && /^[ \t]*%[[:alnum:]_.]+ = arith[.]cmpf / {
    if ($0 ~ /: vector<4xf32>( loc[(]|$)/) {
        condition[current] = $1
        if ($0 ~ /arith[.]cmpf oeq,/) equal[current]++
        else if ($0 ~ /arith[.]cmpf olt,/) less[current]++
        else if ($0 ~ /arith[.]cmpf ole,/) less_equal[current]++
        else fail("unexpected vector float predicate")
    }
}
helper(current) != "" && /^[ \t]*%[[:alnum:]_.]+ = arith[.]extui / && /: vector<4xi1> to vector<4xi8>( loc[(]|$)/ {
    if ($4 != condition[current]) fail("Bool conversion does not consume the predicate")
    bytes[current]++; byte_value[current] = $1
}
helper(current) != "" && /^[ \t]*%[[:alnum:]_.]+ = llvm[.]load / && /-> vector<4xi8>( loc[(]|$)/ { byte_load[current, $1] = 1 }
helper(current) != "" && /^[ \t]*%[[:alnum:]_.]+ = arith[.]constant dense<0>/ && /: vector<4xi8>( loc[(]|$)/ { byte_zero[current, $1] = 1 }
helper(current) != "" && /^[ \t]*%[[:alnum:]_.]+ = arith[.]cmpi ne,/ && /: vector<4xi8>( loc[(]|$)/ {
    loaded = $5; sub(/,$/, "", loaded)
    if (!byte_load[current, loaded] || !byte_zero[current, $6]) fail("mask condition does not read Bool bytes")
    mask[current]++; mask_condition[current] = $1
}
helper(current) != "" && /^[ \t]*%[[:alnum:]_.]+ = arith[.]select / && /: vector<4xi1>, vector<4xf32>( loc[(]|$)/ {
    used = $4; sub(/,$/, "", used)
    if (used != mask_condition[current]) fail("selection does not consume the Bool-byte condition")
    select[current]++; selected_value[current] = $1
}
helper(current) != "" && /^[ \t]*llvm[.]store / {
    stored = $2; sub(/,$/, "", stored)
    if (stored == byte_value[current] && /alignment = 1 : i64/ && /: vector<4xi8>, !llvm.ptr/) byte_store[current]++
    if (stored == selected_value[current] && /alignment = 4 : i64/ && /: vector<4xf32>, !llvm.ptr/) selected_store[current]++
}
helper(current) != "" && /^[ \t]*%[[:alnum:]_.]+ = / && /fastmath/ { fail("floating relaxation in mask helper") }
helper(current) != "" && /^[ \t]*%[[:alnum:]_.]+ = / && /vector</ { vector[current]++ }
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
            if (select[b] != 1 || mask[b] != 1 || selected_store[b] != 1) fail("select: missing vector selection or Bool-byte condition")
        } else {
            found = operation == "equal" ? equal[b] : operation == "less" ? less[b] : less_equal[b]
            if (found != 1 || bytes[b] != 1 || byte_store[b] != 1) fail(operation ": missing vector predicate or Bool-byte result")
        }
    }
    if (failed) exit 1
    print "ordinary mask helpers retain scalar bodies"
    print "qualified mask calls select vector predicates and bit-preserving selection"
}
