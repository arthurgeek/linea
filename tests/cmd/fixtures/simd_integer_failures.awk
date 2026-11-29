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
        bits[name]=$3; lanes[name]=$4; signed_[name]=$5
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
    if ($0 ~ /scf.for /) phases[current]++
    if ($0 ~ /_limit = arith.constant/ && $0 ~ /: index/) {
        if ($4!=lanes[base]) fail(base " wrong semantic loop extent")
        limits[current]++
    }
    if ($0 ~ /loop_annotation.*vectorize = <disable = false>/) requests[current]++
    if ($3==expected) {
        if (phases[current]==1 && opcode[base]=="addi") {
            if ($NF!="i" (2*bits[base])) fail(base " wrong widened validation arithmetic")
            validate[current]++
        } else if (phases[current]==2) {
            if ($NF!="i" bits[base]) fail(base " wrong narrow computation type")
            if (!traps[current]) fail(base " computation precedes failure guards")
            compute[current]++
            if (opcode[base]!="addi" && $0 !~ /_safe :/) fail(base " division uses unsafe denominator")
        } else fail(base " arithmetic outside its guarded phase")
    }
    if ($0 ~ /func.call @linea_trap/) {
        if (phases[current]!=1) fail(base " trap inside computation")
        traps[current]++
    }
    if ($0 ~ /llvm.store .*_result,/) {
        if (phases[current]!=2 || !traps[current]) fail(base " destination store precedes failure guards")
        stores[current]++
    }
    if ($3=="arith.minui") first_bad[current]++
    if ($0 ~ /tensor<|vector</) fail("fixed pretarget integer vector representation")
    if ($0 ~ /_[ab] = llvm.load/) {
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
        if (!scalar[name] || phases[q]!=2 || limits[q]!=2 || requests[q]!=2 || compute[q]!=1 || stores[q]!=1) fail(name " missing scalar/control or two-phase exact extent")
        if (opcode[name]=="addi" && (validate[q]!=1 || traps[q]!=1)) fail(name " missing widened overflow validation")
        if (opcode[name]!="addi" && (first_bad[q]!=(signed_[name]?2:1) || traps[q]!=(signed_[name]?2:1))) fail(name " missing ordered invalid-lane reduction/guards")
    }
    if (failed) exit 1
    print "all eight integer domains retain paired scalar/qualified targets, guarded width-free arithmetic and exact semantic extents"
}
