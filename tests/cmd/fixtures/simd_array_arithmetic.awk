# Input1 is the finite expected source body/type table; input2 is emitted MLIR.
# Calls are plain/Q pairs in source order, including repeated floating edge cases.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function base(name) { sub(/[$]21simd\[[01]+\]$/, "", name); return name }
function vec(lanes, element) { return "vector<" lanes "x" element ">" }
function fail(message) { print "SIMD source arithmetic: " message > "/dev/stderr"; failed = 1 }
NR == FNR {
    if ($0 ~ /^#/ || NF == 0) next
    if (NF != 11 || $1 in opcode) { fail("invalid or duplicate expectation row"); next }
    order[++rows] = $1
    opcode[$1] = "arith." $2; compute[$1] = $3; storage[$1] = $4
    count[$1] = $5; chunk[$1] = $6; canonical[$1] = $7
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
    if ($0 ~ /^[ \t]*%[[:alnum:]_.]+ = "llvm[.]intr[.][su]mul[.]with[.]overflow"/ && opcode[row] == "arith.muli") scalar[current]++
    if ($0 ~ /tensor</) fail(row " used tensor rather than vector lowering")
    if ($0 ~ /^[ \t]*%[[:alnum:]_.]+ = arith[.]/) {
        operation = $3
        if ($0 ~ /fastmath|reassoc|contract|arith[.]fma/) fail(row " relaxed strict arithmetic")
        if (operation == opcode[row]) {
            if (index($0, ": " vec(chunk[row], compute[row]))) full[current]++
            else if (index($0, ": " vec(count[row] % chunk[row], compute[row]))) tail[current]++
            else if ($0 !~ /vector</ && operation == scalar_opcode[row]) scalar[current]++
            else if ($0 ~ /vector</) fail(row " used wrong computed vector shape")
        }
        if (operation != opcode[row] && operation == scalar_opcode[row] && $0 !~ /vector</) scalar[current]++
        if (operation == "arith.cmpf" && $4 == "uno,") nan[current]++
        if (operation == "arith.select") selected[current]++
        if (operation == "arith.cmpi") compared[current]++
        if (operation == "arith.andi" && $0 ~ /: vector</) ands[current]++
        if (operation == "arith.extsi" || operation == "arith.extui") {
            expected = signedness[row] == "s" ? "arith.extsi" : "arith.extui"
            if (operation != expected) fail(row " used wrong integer extension")
            extended[current]++
        }
        if (operation == "arith.trunci") truncated[current]++
    }
    if ($0 ~ /vector[.]reduction <(or|minui)>/) reduced[current]++
    if ($0 ~ /func.call @linea_trap/) trapped[current]++
    if ($0 ~ /^[ \t]*%[[:alnum:]_.]+ = llvm[.]load/ && index($0, "-> vector<")) {
        if (index($0, "-> " vec(chunk[row], storage[row]))) loaded[current, "full"]++
        else if (index($0, "-> " vec(count[row] % chunk[row], storage[row]))) loaded[current, "tail"]++
        else fail(row " loaded wrong storage vector shape")
        alignment = substr(storage[row], 2) / 8
        if (!index($0, "{alignment = " alignment " : i64}")) fail(row " overstates scalar alignment")
    }
    if ($0 ~ /^[ \t]*llvm[.]store/ && index($0, ": vector<")) {
        if (index($0, ": " vec(chunk[row], storage[row]) ",")) stored[current, "full"]++
        else if (index($0, ": " vec(count[row] % chunk[row], storage[row]) ",")) stored[current, "tail"]++
        else fail(row " stored wrong storage vector shape")
        alignment = substr(storage[row], 2) / 8
        if (!index($0, "{alignment = " alignment " : i64}")) fail(row " overstates scalar alignment")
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
        if (scalar[p] < 1 || full[p] || tail[p]) fail(r " plain body is not scalar")
        parts = count[r] % chunk[r] ? 2 : 1
        if (full[q] != 1 || tail[q] != parts - 1 || scalar[q]) fail(r " lacks exact computed native/tail vectors")
        if (loaded[q, "full"] != arity[r] - 1 || loaded[q, "tail"] != (parts - 1) * (arity[r] - 1) || stored[q, "full"] != 1 || stored[q, "tail"] != parts - 1) fail(r " has incorrect exact-width storage accesses")
        if (canonical[r] && (nan[q] != parts || selected[q] != parts)) fail(r " lacks per-chunk canonical NaN selection")
        if (guards[r] != "none") {
            if (extended[q] != parts * (arity[r] - 1) || truncated[q] != parts) fail(r " lacks checked widening/narrowing")
            if (!compared[q] || !reduced[q] || !trapped[q]) fail(r " lacks scalar-equivalent integer guards")
            if (guards[r] == "division" && signedness[r] == "s" && !ands[q]) fail(r " lacks combined min/-1 guard")
        }
    }
    if (failed) exit 1
    print "116 source arithmetic shapes select scalar/plain and checked vector/qualified bodies"
    print "native chunks, exact tails, scalar alignment, strict NaNs and integer guard IR verified"
}
