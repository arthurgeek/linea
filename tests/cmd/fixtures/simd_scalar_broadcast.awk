function symbol(line) {
    sub(/^.*@"/, "", line)
    sub(/".*$/, "", line)
    return line
}
function family(name, base) {
    base = wf_source_name(name)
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
row != "" && $3=="vector.broadcast" { scalar_value[current,$1]=scalar_value[current,$4] }
row != "" && /^[ \t]*%[[:alnum:]_.]+ = arith[.](divf|subf) / {
    expected = row == "divide" ? "arith.divf" : "arith.subf"
    if (index($0, " = " expected " ") == 0) fail(row " has wrong arithmetic operation")
    if(wf_source_name(current) !~ /[$]21simd/) scalar[current]++
    else {
        operands=$0;sub(/^.* = arith[.][a-z]+ /,"",operands);sub(/ : .*$/,"",operands);split(operands,args,/, /)
        left=scalar_value[current,args[1]];right=scalar_value[current,args[2]]
        if(row=="divide" && (!left || right))fail("divide must use its scalar parameter only on the left")
        if(row=="subtract" && (left || !right))fail("subtract must use its scalar parameter only on the right")
    }
}
/^  }$/ { current = ""; row = "" }
END {
 for(f in bodies) {op=family(f)=="divide"?"divf":"subf";full[f]=wf_count(f,op,"f32",1);wf_require(f,op,"f32",5,1)}
    names[1] = "divide"; names[2] = "subtract"
    for (i = 1; i <= 2; i++) {
        name = names[i]
        if (definitions[name] != 2 || calls[name] != 2) fail(name " lacks paired source bodies/calls")
        plain = targets[name, 1]; qualified = targets[name, 2]
        if (plain == qualified || bodies[plain] != 1 || bodies[qualified] != 1) fail(name " selected incorrect source bodies")
        if (scalar[plain] == 0 || full[plain] || tail[plain]) fail(name " ordinary body must remain scalar")
        if (scalar[qualified] || full[qualified] != 1 || tail[qualified] != 0) fail(name " needs one exact logical-five loop")
    }
    if (failed) exit 1
    print "scalar/array division broadcasts the left operand with an exact tail"
    print "array/scalar subtraction broadcasts the right operand with an exact tail"
}
