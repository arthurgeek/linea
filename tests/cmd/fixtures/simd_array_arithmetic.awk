# Input1 is the finite expected source body/type table; input2 is emitted MLIR.
# Calls are plain/Q pairs in source order, including repeated floating edge cases.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function base(name) { sub(/[$]21simd\[[01]+\]$/, "", name); return name }
function fail(message) { print "SIMD source arithmetic: " message > "/dev/stderr"; failed = 1 }
NR == FNR {
    if ($0 ~ /^#/ || NF == 0) next
    if (NF != 11 || $1 in opcode) { fail("invalid or duplicate expectation row"); next }
    order[++rows] = $1
    opcode[$1] = "arith." $2; compute[$1] = $3; storage[$1] = $4
    count[$1] = $5; canonical[$1] = $7
    guards[$1] = $8; arity[$1] = $9; signedness[$1] = $10; scalar_opcode[$1] = "arith." $11
    next
}
/^  func.func .*@".*[{]$/ {
    current = symbol($0); row = base(current)
    if (row in opcode) {
        functions[current]++; definitions[row]++
        header = $0
        if (gsub(/!llvm[.]ptr/, "", header) != arity[row]) fail(row " changed array ABI")
    }
}
current == "lin.;main" && /func.call @"lin[.]arithmetic;/ {
    target = symbol($0); called = base(target)
    if (!(called in opcode)) { fail("unexpected arithmetic call " target); next }
    call_header = $0
    if (gsub(/!llvm[.]ptr/, "", call_header) != arity[called]) fail(called " changed call ABI")
    n = ++calls[called]
    targets[called, n] = target
}
current in functions {
    if($0 ~ /tensor<|vector<|fastmath|reassoc|contract|arith[.]fma/) fail(row " changed strict width-free lowering")
    if(current ~ /[$]21simd/) {
        if($0 ~ /scf.for /) phase[current]++
        if($0 ~ /func.call @linea_trap/) {if(phase[current]!=1)fail(row " trap after validation phase");trapped[current]++}
        if($0 ~ /^[ \t]*llvm[.]store / && $0 !~ /: !llvm[.]ptr,/ && guards[row]!="none" && (phase[current]!=2 || !trapped[current])) fail(row " publishes before complete validation")
        if(phase[current]==1 && guards[row]=="overflow" && $3==opcode[row] && !wf_index[current,$1] && wf_type($0)!=compute[row]) fail(row " wrong widened validation arithmetic")
        if($3=="arith.andi") ands[current]++
        if($0 ~ /iter_args[(]/) carried[current]++
        if($3=="arith.minui") reduced[current]++
        if($0 ~ /scf.yield.*: i1/) reduced[current]++
        if($0 ~ /"llvm[.]intr[.]memcpy"[(]%sret,/) {
            text=$0;sub(/^.*"llvm[.]intr[.]memcpy"[(]/,"",text);sub(/[)].*$/,"",text);split(text,args,",");gsub(/^[ \t]+|[ \t]+$/,"",args[3])
            if(wf_constant[current,args[3]]!=count[row]*substr(storage[row],2)/8)fail(row " changes complete result extent")
            if(guards[row]!="none" && (phase[current]!=2 || !trapped[current]))fail(row " copies before guards")
            copies[current]++
        }
    }
}
/^  }$/ { current = ""; row = "" }
END {
    if (rows != 116) fail("expected116 native/tail body rows")
    for (i = 1; i <= rows; ++i) {
        r = order[i]
        if (definitions[r] != 2 || calls[r] < 2 || calls[r] % 2) { fail(r " lacks paired source bodies/calls"); continue }
        p = targets[r, 1]; q = targets[r, 2]
        if (p == q || functions[p] != 1 || functions[q] != 1) fail(r " shares source call targets")
        for (j = 1; j <= calls[r]; ++j)
            if (targets[r, j] != (j % 2 ? p : q)) fail(r " source call cohort changed")
        operation=opcode[r];sub(/^arith[.]/,"",operation)
        plain_operation=scalar_opcode[r];sub(/^arith[.]/,"",plain_operation)
        # Ordinary integer lowering may use overflow intrinsics; its actual
        # selected body must retain ordinary scalar arithmetic or checks.
        if(wf_count(p,plain_operation,storage[r] ~ /^f/ ? storage[r] : "*",0)<1)fail(r " plain body lacks scalar operation")
        if(phase[q]!=(guards[r]=="none"?1:2) || copies[q]!=1)fail(r " lacks exact scalar logical phases/final snapshot")
        if(wf_count(q,operation,storage[r],1)!=1)fail(r " lacks exact narrow logical operation")
        wf_require(q,operation,storage[r],count[r],1)
        expected_reads=(arity[r]-1)*(guards[r]=="none"?1:2)
        if(wf_count(q,"load",storage[r],1)!=expected_reads || wf_count(q,"store",storage[r],1)!=1)fail(r " changes logical storage accesses")
        if(guards[r]!="none") {
            if(!carried[q] || !reduced[q] || !trapped[q] || wf_guards[q]!=trapped[q])fail(r " lacks complete validation reduction/guards")
            if(guards[r]=="division" && signedness[r]=="s" && !ands[q])fail(r " loses combined signed overflow guard")
            if(guards[r]=="division" && reduced[q]!=(signedness[r]=="s"?2:1))fail(r " loses first-invalid-lane ordering")
        }

    }
    if (failed) exit 1
    print "116 source arithmetic shapes select ordinary/plain and width-free requested bodies"
    print "logical extents, scalar alignment, strict NaNs and ordered integer guard IR verified"
}
