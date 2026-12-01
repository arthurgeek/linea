# Follow the ordinary source call and the qualified source call to their exact
# bodies. In the qualified body, both vector loads must contribute to the
# multiply, its canonicalized result to a store, and that storage to the ABI.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function multiply(name) {
    sub(/[$]21profiles\[[0-9,]+\]$/, "", name)
    return name == "lin.array_kernel;multiply" || name ~ /^lin[.]array_kernel;multiply[$]2421simd\[10\]$/
}
function fail(message) { print "SIMD source lowering: " message > "/dev/stderr"; failed=1 }
function bare(operand) { sub(/,$/, "", operand); return operand }
/^  func.func .*@".*[{]$/ {
    current=symbol($0); selected=multiply(current)
    qualified=current ~ /[$]2421simd\[/
    if (selected) {
        functions[current]++; definitions++
        header=$0; sub(/^.*@"[^"]+"\(/, "", header); split(header, arguments, ":")
        output=arguments[1]
        if (gsub(/!llvm[.]ptr/, "", header)!=3) fail("multiply changed the ordinary array ABI")
    }
}
current=="lin.;main" && /func.call @"lin[.]array_kernel;multiply/ {
    target=symbol($0)
    if (!multiply(target)) fail("source call selected a different function")
    targets[++calls]=target
    if ($0 !~ /: \(!llvm[.]ptr, !llvm[.]ptr, !llvm[.]ptr\) -> \(\)/) fail("source call changed the ordinary array ABI")
}
selected && !qualified && $3=="arith.mulf" && /: f32( loc\(|$)/ { scalar[current]++ }
selected && !qualified && /vector</ { fail("ordinary multiply contains vector operations") }
selected && qualified && $2=="=" {
    if ($3=="arith.constant" && $4 ~ /^[0-9]+$/) number[$1]=$4+0
    if ($3=="llvm.getelementptr") { split($4,pointer,"["); root[$1]=pointer[1] }
    if ($3=="llvm.load" && match($0,/vector<[0-9]+xf32>/)) {
        storage[$1]=root[bare($4)]
        types[$1]=substr($0,RSTART,RLENGTH)
        if ($0 !~ /alignment = 4 : i64/) fail("input storage alignment changed")
        reads++
    }
    if ($3=="arith.mulf" && match($0,/vector<[0-9]+xf32>/)) {
        type=substr($0,RSTART,RLENGTH); width=substr(type,8)+0
        lhs=bare($4); rhs=$5
        if (lhs==rhs || types[lhs]!=type || types[rhs]!=type || storage[lhs]==storage[rhs])
            fail("vector multiply must read each of the two source arrays")
        product=$1
    }
    if ($3=="arith.cmpf" && $4=="uno," && bare($5)==product && $6==product) unordered[$1]=1
    if ($3=="arith.constant" && $4=="dense<0x7FC00000>" && index($0,type)) quiet[$1]=1
    if ($3=="arith.select" && unordered[bare($4)] && quiet[bare($5)] && $6==product) canonical[$1]=1
}
selected && qualified && $1=="scf.for" { limit=$6 }
selected && qualified && $1=="llvm.store" && /vector</ {
    if (!canonical[bare($2)] || !index($0,type) || $0 !~ /alignment = 4 : i64/) fail("vector store lost the canonical product or scalar alignment")
    result=root[$3]; stores++
}
selected && qualified && /"llvm[.]intr[.]memcpy"\(/ {
    if (index($0,"(" output ", " result ", ")) {
        text=$0; sub(/^.*memcpy"[(]/,"",text); sub(/[)].*$/,"",text); split(text,args,", ")
        if (number[args[3]]==16) snapshots++
    }
}
/^  }$/ {
    if (selected && qualified) {
        if (!product || width<2 || number[limit]*width!=4 || reads!=2 || stores!=1 || snapshots!=1)
            fail("qualified multiply lacks the full explicit computation and result snapshot")
        vector[current]++
    }
    selected=0; current=""
}
END {
    if (definitions!=2 || calls!=2 || functions[targets[1]]!=1 || functions[targets[2]]!=1 || !scalar[targets[1]] || !vector[targets[2]])
        fail("expected distinct ordinary and qualified source call targets")
    if (failed) exit 1
    print "ordinary source call selects scalar multiplication"
    print "qualified source call selects explicit vector multiplication"
}
