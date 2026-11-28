function symbol(line) {
    sub(/^.*@"/, "", line)
    sub(/".*$/, "", line)
    return line
}
function family(name, base) {
    base = name
    sub(/[$]21simd\[[01]+\]$/, "", base)
    if (base == "lin.broadcast_kernel;divide") return "divide"
    if (base == "lin.broadcast_kernel;subtract") return "subtract"
    return ""
}
function fail(message) {
    print "SIMD scalar broadcast: " message > "/dev/stderr"
    failed = 1
}
/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    row = family(current)
    if (row != "") {
        definitions[row]++
        bodies[current]++
        header = $0
        if (gsub(/!llvm[.]ptr/, "", header) != 2) fail(row " changed array ABI")
        if (row == "divide" && $0 !~ /[(]%sret: !llvm[.]ptr, %a0: f32, %a1: !llvm[.]ptr[)] attributes/)
            fail("divide changed scalar/array parameter order")
        if (row == "subtract" && $0 !~ /[(]%sret: !llvm[.]ptr, %a0: !llvm[.]ptr, %a1: f32[)] attributes/)
            fail("subtract changed array/scalar parameter order")
        scalar_value[current, row == "divide" ? "%a0" : "%a1"] = 1
    }
}
current == "lin.;main" && /func.call @"lin[.]broadcast_kernel;/ {
    target = symbol($0)
    called = family(target)
    if (called == "") fail("unexpected source target")
    else {
        targets[called, ++calls[called]] = target
        if (called == "divide" && $0 !~ /: [(]!llvm[.]ptr, f32, !llvm[.]ptr[)] -> [(][)]( loc[(]|$)/)
            fail("divide call changed its ordinary ABI")
        if (called == "subtract" && $0 !~ /: [(]!llvm[.]ptr, !llvm[.]ptr, f32[)] -> [(][)]( loc[(]|$)/)
            fail("subtract call changed its ordinary ABI")
    }
}
row != "" && /^[ \t]*llvm[.]store / {
    operands = $0
    sub(/^[ \t]*llvm[.]store /, "", operands)
    sub(/ : .*$/, "", operands)
    split(operands, args, /, /)
    scalar_slot[current, args[2]] = scalar_value[current, args[1]]
}
row != "" && /^[ \t]*%[[:alnum:]_.]+ = llvm[.]load .* -> f32/ {
    split($0, words, /[ \t]+/)
    scalar_value[current, words[2]] = scalar_slot[current, words[5]]
}
row != "" && /^[ \t]*%[[:alnum:]_.]+ = vector[.]broadcast / {
    split($0, words, /[ \t]+/)
    broadcast[current, words[2]] = scalar_value[current, words[5]]
    if (!broadcast[current, words[2]]) fail(row " broadcast lost its scalar parameter")
}
row != "" && /^[ \t]*%[[:alnum:]_.]+ = arith[.](divf|subf) / {
    expected = row == "divide" ? "arith.divf" : "arith.subf"
    if (index($0, " = " expected " ") == 0) fail(row " has wrong arithmetic operation")
    if ($0 ~ /: f32( loc[(]|$)/) scalar[current]++
    else {
        operands = $0
        sub(/^.* = arith[.][a-z]+ /, "", operands)
        sub(/ : .*$/, "", operands)
        split(operands, args, /, /)
        left = broadcast[current, args[1]]
        right = broadcast[current, args[2]]
        if (row == "divide" && (!left || right)) fail("divide must broadcast only its left operand")
        if (row == "subtract" && (left || !right)) fail("subtract must broadcast only its right operand")
        if ($0 ~ /: vector<4xf32>( loc[(]|$)/) full[current]++
        else if ($0 ~ /: vector<1xf32>( loc[(]|$)/) tail[current]++
        else fail(row " has unexpected arithmetic shape")
    }
}
/^  }$/ { current = ""; row = "" }
END {
    names[1] = "divide"; names[2] = "subtract"
    for (i = 1; i <= 2; i++) {
        name = names[i]
        if (definitions[name] != 2 || calls[name] != 2) fail(name " lacks paired source bodies/calls")
        plain = targets[name, 1]; qualified = targets[name, 2]
        if (plain == qualified || bodies[plain] != 1 || bodies[qualified] != 1) fail(name " selected incorrect source bodies")
        if (scalar[plain] == 0 || full[plain] || tail[plain]) fail(name " ordinary body must remain scalar")
        if (scalar[qualified] || full[qualified] != 1 || tail[qualified] != 1) fail(name " needs one four-lane chunk and one exact tail")
    }
    if (failed) exit 1
    print "scalar/array division broadcasts the left operand with an exact tail"
    print "array/scalar subtraction broadcasts the right operand with an exact tail"
}
