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
function width(line, text) { text = line; sub(/^.*vector</, "", text); sub(/x.*$/, "", text); return text + 0 }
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
current in body_key && /^[ \t]*%[[:alnum:]_.]+ = / && /vector</ {
    k = body_key[current]
    if (!requested[current]) { fail("plain helper contains vector instructions: " current); next }
    w = width($0)
    native = 128 / bits[k]
    expected = count[k] < native ? count[k] : native
    tail = count[k] > native ? count[k] % native : 0
    if (w != expected && (tail == 0 || w != tail)) { fail("wrong chunk width in " current); next }
    if (op[k] == "select") {
        if ($0 ~ / = arith[.]select /) {
            type = ": vector<" w "xi1>, vector<" w "x" element[k] ">( loc[(]|$)"
            if ($0 !~ type) fail("wrong selection shape in " current)
            selected[current, w]++
        }
        if ($0 ~ / = arith[.]cmpi ne,/ && $0 ~ (": vector<" w "xi8>( loc[(]|$)")) mask[current, w]++
    } else if ($0 ~ / = arith[.]cmp[fi] /) {
        type = ": vector<" w "x" element[k] ">( loc[(]|$)"
        if ($0 !~ (" = arith[.]cmp[fi] " predicate[k] ",") || $0 !~ type) fail("wrong comparison predicate/type in " current)
        compared[current, w]++
    } else if ($0 ~ / = arith[.]extui / && $0 ~ (": vector<" w "xi1> to vector<" w "xi8>( loc[(]|$)")) bytes[current, w]++
}
current in body_key && /^[ \t]*llvm[.]store / && /vector</ {
    k = body_key[current]
    w = width($0)
    storage_element = op[k] == "select" ? element[k] : "i8"
    alignment = op[k] == "select" ? bits[k] / 8 : 1
    if (!requested[current] || $0 !~ (": vector<" w "x" storage_element ">, !llvm[.]ptr") || $0 !~ ("alignment = " alignment " : i64")) fail("wrong vector output storage/alignment in " current)
    stores[current, w]++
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
        native = 128 / bits[k]; first = count[k] < native ? count[k] : native
        tail = count[k] > native ? count[k] % native : 0
        for (part = 0; part < (tail == 0 ? 1 : 2); part++) {
            w = part == 0 ? first : tail
            if (op[k] == "select") {
                if (selected[name, w] != 1 || mask[name, w] != 1) fail("missing vector selection/Bool-byte condition in " name)
            } else if (compared[name, w] != 1 || bytes[name, w] != 1) fail("missing exact comparison/Bool-byte output in " name)
            if (stores[name, w] != 1) fail("missing exact vector output store in " name)
        }
    }
    for (k in wanted) {
        if (vector[k] < 1) fail("no qualified source helper for " k)
        if (ordinary[k] && plain[k] != 1) fail("missing independent ordinary source control for " k)
        rows++
    }
    if (rows < 1) fail("no operation/type/count expectations")
    if (failed) exit 1
    print "numeric mask helper operation/type/count rows checked: " rows
    print "plain source controls and exact native/tail vector predicates retained"
}
