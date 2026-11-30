# Check the two call targets for each source shape. Follow SSA uses backwards
# from vector stores so unrelated arithmetic cannot satisfy a missing result.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function base(name) { sub(/[$].*$/, "", name); return name }
function fail(message) { print "SIMD source arithmetic: " message > "/dev/stderr"; failed = 1 }
function shape(name,    text) { text = name; sub(/^.*(chain_|wide_)/, "", text); return text }
function value(text) { sub(/,$/, "", text); return text }
function reach(fn, id,    key,i) {
    key = fn SUBSEP id
    if (key in live) return
    live[key] = 1
    if (!(key in op)) return
    if (op[key] ~ /^arith[.]/ || op[key] == "llvm.extractvalue" || op[key] ~ /with[.]overflow/) {
        live_op[fn,op[key]]++
        if (op[key] ~ /^arith[.](addf|subf|mulf|divf)$/) live_float[fn,id] = 1
        for (i = 1; i <= edges[key]; ++i) reach(fn,child[key,i])
    }
}
function verify(caller, row,    p,q,i,n,expect) {
    n = calls[caller,row]
    p = targets[caller,row,1]; q = targets[caller,row,2]
    if (n < 2 || n % 2 || bodies[p] != 1 || bodies[q] != 1 || p == q || p ~ /21simd/ || q !~ /21simd/) {
        fail(row " lacks paired source bodies/calls"); return
    }
    for (i = 1; i <= n; ++i)
        if (targets[caller,row,i] != (i % 2 ? p : q)) fail(row " source call cohort changed")
    if (vectors[p] || !plain[p]) fail(row " lacks ordinary scalar arithmetic")
    if (!loads[q] || !stores[q] || snapshot[q] != 1 || !tail[q]) fail(row " lacks vector memory, scalar cleanup or exact result snapshot")
    if (!packet_loops[q]) fail(row " lacks expected packet computations")
    if (!(row in chain) && (loads[q] != arity[row]-1 || stores[q] != 1)) fail(row " changes array argument or result accesses")
    expect = operation[row]
    if (!(row in chain) && !live_op[q,expect] && !live_op[q,overflow[row]]) fail(row " vector store does not use " expect)
    if ((row in chain) && (!live_op[q,"arith.addf"] || !live_op[q,"arith.mulf"])) fail(row " loses a live vector chain operation")
    if (checked[row] && (unguarded[q] || !reduced[q] || !replay[q])) fail(row " loses checked packet commit or scalar replay")
}
NR == FNR {
    if ($0 ~ /^#/ || !NF) next
    if (NF != 11 || $1 in operation) { fail("invalid or duplicate expectation row"); next }
    order[++rows] = $1
    operation[$1] = "arith." $2; storage[$1] = $4
    count[$1] = $5; checked[$1] = $8 != "none"; arity[$1] = $9
    scalar[$1] = "arith." $11
    if ($8 == "overflow") overflow[$1] = "\"llvm.intr." $10 substr($2,1,3) ".with.overflow\""
    next
}
/^  func.func .*@".*[{]$/ {
    current = symbol($0); row = base(current); prefix = ""; guarding = 0
    if (row ~ /^lin[.]arithmetic;chain_f(32|64)\[[0-9]+\]$/) {
        sizing = shape(row); storage[row] = substr(sizing,1,3); count[row] = substr(sizing,5)+0
        chain[row] = 1; arity[row] = 3
    }
    if (row in arity) {
        bodies[current]++
        header = $0
        if (gsub(/!llvm[.]ptr/, "", header) != arity[row]) fail(row " changed array ABI")
    }
}
/func.call @"lin[.]arithmetic;/ {
    target = symbol($0); callee = base(target)
    if (current == "lin.;main" && callee in operation || row ~ /^lin[.];wide_f(32|64)\[/ && callee ~ /;chain_/) {
        if (row != "lin.;main" && shape(callee) != shape(row)) fail(row " calls wrong chain shape")
        targets[row,callee,++calls[row,callee]] = target
        if (row != "lin.;main") callers[callee] = row
        header = $0
        if (gsub(/!llvm[.]ptr/, "", header) != (callee in arity ? arity[callee] : 3)) fail(callee " changed call ABI")
    }
}
current in bodies {
    bits = substr(storage[row],2)+0; bytes = bits / 8
    if ($0 ~ /tensor<|fastmath|arith[.]fma|llvm[.]intr[.]fma/) fail(row " changes arithmetic representation or semantics")
    if ($0 ~ /vector</) vectors[current]++
    instruction = $3; sub(/[(].*$/, "", instruction)
    if (index($0, "vector<") == 0 && (instruction == scalar[row] || instruction == overflow[row] && overflow[row] != "" || (row in chain && $3 == "arith.mulf"))) plain[current]++
    if ($3 == "arith.constant" && $4 ~ /^[0-9]+$/) constant[current,$1] = $4+0
    if ($1 ~ /_packets$/ && $3 == "arith.constant") {
        prefix = $1; sub(/_packets$/, "", prefix)
        packets = $4+0; packet_loops[current]++
    }
    if (prefix != "" && $1 == prefix "_width" && $3 == "arith.constant") {
        width = $4+0
        if (width < 2 || packets != int(count[row]/width)) fail(row " has invalid packet extent")
        vector = "vector<" width "x" storage[row] ">"
    }
    if ($0 ~ / = arith[.]cmpi ult, / && constant[current,$6] == count[row]) tail[current] = 1
    if ($0 ~ / = vector[.]reduction <or>,/) reduced[current]++
    if ($1 == "scf.if" && prefix != "" && $2 == prefix "_valid") guarding = 1
    if ($1 == "}" && NF == 1) guarding = 0
    if (prefix != "" && $1 == prefix "_processed" && $3 == "arith.muli") replay[current]++
    if (index($0, "vector<") != 0 && ($3 == "llvm.load" || $1 == "llvm.store")) {
        if (!index($0, vector) || !index($0, "alignment = " bytes " : i64")) fail(row " changes vector memory type or scalar alignment")
        if ($3 == "llvm.load") loads[current]++
        else {
            stores[current]++
            if (checked[row] && !guarding) unguarded[current] = 1
            reach(current,value($2))
        }
    }
    if ($2 == "=" && (index($0,"vector<") || $3 == "llvm.extractvalue")) {
        key = current SUBSEP $1
        op[key] = $3; sub(/[(].*$/, "", op[key])
        operands = $0; sub(/^[^=]*= /,"",operands); sub(/ : .*$/, "", operands)
        while (match(operands, /%[[:alnum:]_]+/)) {
            child[key,++edges[key]] = substr(operands,RSTART,RLENGTH)
            operands = substr(operands,RSTART+RLENGTH)
        }
        if ($3 == "arith.cmpf" && $4 == "uno," && value($5) == $6) nan[current,$1] = $6
        if ($3 == "arith.constant" && ($4 == "dense<0x7FC00000>" || $4 == "dense<0x7FF8000000000000>")) quiet[current,$1] = 1
        if ($3 == "arith.select" && nan[current,value($4)] == $6 && quiet[current,value($5)]) canonical[current,$6] = 1
    }
    if ($0 ~ /"llvm[.]intr[.]memcpy"\(%sret,/) {
        argument = $0; sub(/^[^(]*\(/,"",argument); sub(/\).*/,"",argument); split(argument,parts,", ")
        if (constant[current,parts[3]] == count[row]*bytes) snapshot[current]++
    }
}
/^  }$/ { current = ""; row = "" }
END {
    if (rows != 116) fail("expected 116 arithmetic shapes")
    for (i = 1; i <= rows; ++i) verify("lin.;main",order[i])
    chains = 0
    for (name in chain) { ++chains; verify(callers[name],name) }
    if (chains != 8) fail("expected eight source chain shapes")
    for (key in live_float) if (!canonical[key]) fail("live vector arithmetic loses canonical NaN in " key)
    if (failed) exit 1
    print "116 arithmetic shapes and eight float chains select distinct scalar and vector bodies"
    print "packet extents, scalar alignment, strict NaNs, checked commits and result snapshots verified"
}
