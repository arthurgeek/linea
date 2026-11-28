# Input1 is the closed eight-domain table; input2 is actual source MLIR.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function plain(name) { sub(/[$]21simd\[10\]$/, "", name); return name }
function fail(message) { print "SIMD integer failure gate: " message > "/dev/stderr"; failed=1 }
NR==FNR {
    if ($0 ~ /^#/ || NF==0) next
    if (NF!=7 || $1 in keys) { fail("bad domain table"); next }
    keys[$1]=1; domains++
    for (j=0;j<2;j++) {
        name="lin.arithmetic;" (j ? "divide_" : "add_") $1
        bits[name]=$3; lanes[name]=$4; chunk[name]=128/$3; signed_[name]=$5
        opcode[name]=j ? ($5 ? "divsi" : "divui") : "addi"
        scalar_opcode[name]=j && !$5 && $3<64 ? "divsi" : opcode[name]
    }
    next
}
/^  func.func .*@".*[{]$/ {
    current=symbol($0); base=plain(current)
    if (base in opcode) {
        definitions[current]++
        if ($0 !~ /[(]%sret: !llvm[.]ptr, %a0: !llvm[.]ptr, %a1: !llvm[.]ptr[)] attributes/) fail(base " changed ordinary array ABI")
    }
}
/func.call @"lin[.]arithmetic;/ {
    target=symbol($0); called=plain(target)
    if (!(called in opcode)) fail("unexpected arithmetic target")
    else { calls[target]++; if ($0 !~ /: [(]!llvm[.]ptr, !llvm[.]ptr, !llvm[.]ptr[)] -> [(][)]/) fail("changed source call ABI") }
}
base in opcode && current ~ /[$]21simd\[10\]$/ {
    expected="arith." opcode[base]
    if ($3==expected && $0 ~ /: vector</) {
        shape="vector<" chunk[base] "xi" (2*bits[base]) ">"
        tail="vector<1xi" (2*bits[base]) ">"
        if (index($0,shape)) full[current]++
        else if (index($0,tail)) tails[current]++
        else fail(base " wrong integer compute extent")
        if (opcode[base]!="addi" && !traps[current]) fail(base " division precedes its failure guards")
    }
    if ($0 ~ /func.call @linea_trap/) traps[current]++
    if ($0 ~ /llvm.store/ && $0 ~ /: vector</ && !traps[current]) fail(base " destination store precedes failure guards")
    if ($0 ~ /vector.reduction <minui>/) first_bad[current]++
    if ($0 ~ /tensor<|vector<0x/) fail("invalid integer vector representation")
    if ($0 ~ /llvm.load/ && $0 ~ /-> vector</) {
        if (!index($0,"alignment = " bits[base]/8 " : i64")) fail(base " overstated scalar alignment")
    }
}
base in opcode && current==base && $3=="arith." scalar_opcode[base] {
    if ($0 ~ /vector</) fail(base " ordinary control became vectorized before LLVM")
    scalar[current]++
}
/^  }$/ { current=""; base="" }
END {
    if (domains!=8) fail("expected all eight integer domains")
    for (name in opcode) {
        q=name "$21simd[10]"
        if (definitions[name]!=1 || definitions[q]!=1 || calls[name]!=1 || calls[q]!=1) fail(name " missing actual paired source targets")
        if (!scalar[name] || full[q]!=1 || tails[q]!=1 || traps[q]<2) fail(name " missing scalar/vector arithmetic or exact tail guards")
        if (opcode[name]=="divsi" && first_bad[q]<2) fail(name " missing ordered invalid-lane reduction")
    }
    if (failed) exit 1
    print "all eight integer domains retain paired scalar/qualified targets, guarded vector arithmetic and exact tails"
}
