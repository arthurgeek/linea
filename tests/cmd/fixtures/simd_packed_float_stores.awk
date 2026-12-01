# Trace the stored Float32 result back through NaN canonicalization to loaded lanes.
function simd_symbol(line) {
    sub(/^.*@"/, "", line)
    sub(/".*$/, "", line)
    return line
}
function simd_source(symbol) {
    sub(/[$](2421simd|21profiles)\[.*$/, "", symbol)
    return symbol
}
function simd_operand(value) {
    sub(/,$/, "", value)
    return value
}
/^  func.func .*@".*[{]$/ { packed_function = simd_symbol($0) }
/^  }$/ { packed_function = "" }
/loop_annotation.*vectorize/ {
    print "unexpected vectorization hint in explicit SIMD fixture" > "/dev/stderr"
    failed = 1
}
packed_function != "" && $3 == "arith." packed_op && /: f32( loc\(|$)/ {
    scalar[packed_function]++
}
packed_function != "" && /vector<[2-9][0-9]*xf32>|vector<1[0-9]+xf32>/ {
    if ($3 == "llvm.load") packed_load[packed_function, $1] = 1
    if ($3 == "arith." packed_op &&
        (packed_load[packed_function, simd_operand($4)] || packed_load[packed_function, $5]))
        packed_math[packed_function, $1] = 1
    if ($3 == "arith.cmpf" && $4 == "uno," &&
        simd_operand($5) == $6 && packed_math[packed_function, $6])
        packed_unordered[packed_function, $1] = $6
    if ($3 == "arith.constant" && $4 == "dense<0x7FC00000>")
        packed_nan[packed_function, $1] = 1
    if ($3 == "arith.select" && packed_unordered[packed_function, simd_operand($4)] == $6 &&
        packed_nan[packed_function, simd_operand($5)])
        packed_result[packed_function, $1] = 1
    if ($1 == "llvm.store" && packed_result[packed_function, simd_operand($2)])
        vector[packed_function]++
}
