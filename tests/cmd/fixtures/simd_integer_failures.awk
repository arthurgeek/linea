# Resolve the actual plain and qualified call targets in each integer domain.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function plain(name) { sub(/[$].*$/, "", name); return name }
function fail(message) { print "SIMD integer failure gate: " message > "/dev/stderr"; failed=1 }
NR == FNR {
    if (/^#/ || !NF) next
    if (NF!=7 || $1 in keys) { fail("bad domain table"); next }
    keys[$1]=1; domains++
    for (j=0;j<2;j++) {
        name="lin.arithmetic;" (j ? "divide_" : "add_") $1
        bits[name]=$3; lanes[name]=$4
        opcode[name]=j ? ($5 ? "arith.divsi" : "arith.divui") : "arith.addi"
        if (!j && $3==64) overflow[name]="\"llvm.intr." ($5 ? "s" : "u") "add.with.overflow\""
    }
    next
}
/^  func.func .*@".*[{]$/ {
    current=symbol($0); base=plain(current); qualified=current ~ /[$]2421simd\[/
    prefix=""; width_id=""; width=0; shape=""; committing=0
    if (base in opcode) {
        definitions[current]++
        if ($0 !~ /[(]%sret: !llvm[.]ptr, %a0: !llvm[.]ptr, %a1: !llvm[.]ptr[)] attributes/) fail(base " changed ordinary array ABI")
    }
}
/func.call @"lin[.]arithmetic;/ {
    target=symbol($0); called=plain(target)
    if (!(called in opcode)) fail("unexpected arithmetic target")
    else {
        mode=target ~ /[$]2421simd\[/
        calls[called,mode]++; selected[called,mode]=target
        if ($0 !~ /: [(]!llvm[.]ptr, !llvm[.]ptr, !llvm[.]ptr[)] -> [(][)]/) fail("changed source call ABI")
    }
}
base in opcode && !qualified && /vector</ { fail(base " ordinary control is vectorized before LLVM") }
base in opcode && qualified {
    if ($1 ~ /_width$/ && $3=="arith.constant") {
        width_id=$1; width=$4+0
    }
    if ($1 ~ /_packets$/ && $3=="arith.constant") {
        prefix=$1; sub(/_packets$/, "", prefix); packets=$4+0
        shape="vector<" width "xi" bits[base] ">"
        if (width_id!=prefix "_width" || width<2 || packets!=int(lanes[base]/width))
            fail(base " wrong packet extent")
    }
    if ($2=="=" && /vector</) {
        operation=$3; sub(/[(].*$/, "", operation)
        if (operation==opcode[base] || operation==overflow[base]) compute[current]++
        if (operation ~ /^arith[.]div/ && !safe[$5]) fail(base " divides by an unsanitized divisor")
        if (operation=="arith.select") safe[$1]=1
    }
    if (prefix!="" && $1==prefix "_failed" && $3=="vector.reduction" && $4=="<or>,") reduced[current]++
    if (prefix!="" && $1==prefix "_valid" && $3=="arith.xori" && $4==(prefix "_failed,")) inverted[current]++
    if (prefix!="" && $1=="scf.if" && $2==(prefix "_valid")) committing=1
    if ($1=="}" && NF==1) committing=0
    if ($1=="llvm.store" && /vector</) {
        if (!committing || !index($0,shape) || !index($0,"alignment = " bits[base]/8 " : i64")) fail(base " unguarded or misaligned vector store")
        stores[current]++
    }
    if (prefix!="" && $1==prefix "_processed" && $3=="arith.muli" && $4==(prefix "_resume#0,") && $5==(prefix "_width") && $NF=="i64") replay[current]++
    if ($0 ~ /func.call @linea_trap/) traps[current]++
}
/^  }$/ { current=""; base=""; for (id in safe) delete safe[id] }
END {
    if (domains!=8) fail("expected all eight integer domains")
    for (name in opcode) {
        p=selected[name,0]; q=selected[name,1]
        if (definitions[p]!=1 || definitions[q]!=1 || calls[name,0]!=1 || calls[name,1]!=1) fail(name " missing actual paired source targets")
        if (compute[q]!=1 || reduced[q]!=1 || inverted[q]!=1 || stores[q]!=1 || replay[q]!=1 || !traps[q]) fail(name " missing checked packet and scalar replay")
    }
    if (failed) exit 1
    print "eight integer domains retain paired scalar and checked vector bodies with exact extents and replay"
}
