# A table-driven source-callee gate. LLVM autovectorization cannot satisfy it.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function fail(message) { print "SIMD mask domains: " message > "/dev/stderr"; failed = 1 }
function root_caller(name) { return name == "lin.;floating_bits" || name ~ /^lin[.];exercise\[/ }
function helper(name, text, fields, arity) {
    if (name !~ /^lin[.]std[.]simd;(equal|less|less_equal|select)\[(UInt8|Int8|UInt16|Int16|UInt32|Int32|UInt64|Int64|Float32|Float64),[0-9]+\]([$]21simd\[[01]+\])?$/) return 0
    text = name; sub(/^lin[.]std[.]simd;/, "", text); sub(/[$].*$/, "", text)
    operation = text; sub(/\[.*$/, "", operation)
    sub(/^[^[]*\[/, "", text); sub(/\]$/, "", text); split(text, fields, ",")
    key = operation SUBSEP fields[1] SUBSEP fields[2]
    qualified = name ~ /[$]21simd\[[01]+\]$/
    return 1
}
FNR == NR {
    if ($0 ~ /^#/ || NF == 0) next
    if (NF != 7) { fail("malformed expectation row"); next }
    k = $1 SUBSEP $2 SUBSEP $3
    if (k in wanted) fail("duplicate expectation")
    wanted[k] = 1; op[k] = $1; count[k] = $3; element[k] = $4; bits[k] = $5; predicate[k] = $6; ordinary[k] = $7
    next
}
/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    if (helper(current)) {
        if (!(key in wanted)) { fail("unexpected numeric helper " current); next }
        body_key[current] = key; requested[current] = qualified; bodies[current]++
        header = $0; pointers = gsub(/!llvm[.]ptr/, "", header)
        if (pointers != (operation == "select" ? 4 : 3)) fail("ordinary array ABI changed in " current)
    }
}
/func.call @"/ {
    target = symbol($0)
    if (current == "lin.;main") root_calls[target]++
    if (root_caller(current) && helper(target)) { caller[++edges] = current; called[edges] = target }
}
/^  }$/ { current = "" }
END {
    for (i = 1; i <= edges; i++) if (root_calls[caller[i]] > 0) referenced[called[i]]++
    for (name in bodies) {
        k = body_key[name]
        # Provisional discovery contexts can remain emitted but unreferenced.
        # Only actual source-call targets contribute to this acceptance gate.
        if (referenced[name] < 1) continue
        if (bodies[name] != 1) { fail("helper body is duplicated: " name); continue }
        if (!requested[name]) { plain[k]++; continue }
        vector[k]++
        element_type=element[k]
        if(op[k]=="select") {
            if(wf_count(name,"select",element_type,1)!=1 || wf_count(name,"cmpi:ne","i8",1)!=1 || wf_count(name,"load","i8",1)!=(element_type=="i8"?3:1)) fail("missing logical selection/Bool-byte condition in " name)
            wf_require(name,"select",element_type,count[k],1);wf_require(name,"cmpi","i8",count[k],1)
        } else {
            compare_op=element_type ~ /^f/ ? "cmpf" : "cmpi"
            if(wf_count(name,compare_op ":" predicate[k],element_type,1)!=1 || wf_count(name,"extui","i1 to i8",1)!=1) fail("missing exact comparison/Bool-byte output in " name)
            wf_require(name,compare_op,element_type,count[k],1)
        }
        if(wf_count(name,"store",op[k]=="select"?element_type:"i8",1)!=1) fail("missing exact logical output store in " name)

    }
    for (k in wanted) {
        if (vector[k] < 1) fail("no qualified source helper for " k)
        if (ordinary[k] && plain[k] != 1) fail("missing independent ordinary source control for " k)
        rows++
    }
    if (rows < 1) fail("no operation/type/count expectations")
    if (failed) exit 1
    print "numeric mask helper operation/type/count rows checked: " rows
    print "plain source controls and exact width-free logical predicates retained"
}
