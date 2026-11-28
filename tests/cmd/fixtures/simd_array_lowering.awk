# Only the unchanged source library's multiply family and the root main count.
# The first source call is plain; the second has a qualified values argument.
function symbol(line) {
    sub(/^.*@"/, "", line)
    sub(/".*$/, "", line)
    return line
}
# Specialization is the existing terminal !simd bit signature, escaped by
# symbol.zig as $21simd[...]. A different function sharing a prefix is not it.
function multiply(name) {
    return name == "lin.array_kernel;multiply" || name ~ /^lin[.]array_kernel;multiply[$]21simd\[[01]+\]$/
}
function fail(message) {
    print "SIMD source lowering: " message > "/dev/stderr"
    failed = 1
}
/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    if (multiply(current)) {
        functions[current]++
        definitions++
        header = $0
        if (gsub(/!llvm[.]ptr/, "", header) != 3)
            fail("multiply does not retain the ordinary array ABI")
    }
}
current == "lin.;main" && /func.call @"lin[.]array_kernel;multiply/ {
    target = symbol($0)
    if (!multiply(target)) {
        fail("source call names a different function in the multiply family")
        next
    }
    targets[++calls] = target
    if ($0 !~ /: \(!llvm[.]ptr, !llvm[.]ptr, !llvm[.]ptr\) -> \(\)/)
        fail("source call does not use the ordinary array ABI")
}
current in functions && /^[ 	]*%[[:alnum:]_.]+ = arith[.]mulf / {
    if ($0 ~ /: vector<4xf32>( loc[(]|$)/) vector[current]++
    else if ($0 ~ /: f32( loc[(]|$)/) scalar[current]++
    else fail("multiply has an unexpected floating-point shape")
}
/^  }$/ { current = "" }
END {
    if (definitions != 2) fail("expected two source multiply bodies, found " definitions)
    if (calls != 2) fail("expected two direct source calls, found " calls)
    if (calls == 2) {
        plain = targets[1]
        qualified = targets[2]
        if (plain == qualified) fail("plain and qualified source calls select the same body")
        if (functions[plain] != 1 || scalar[plain] < 1 || vector[plain] != 0)
            fail("ordinary source call must select scalar multiplication")
        if (functions[qualified] != 1 || vector[qualified] != 1 || scalar[qualified] != 0)
            fail("qualified source call must select vector<4xf32> multiplication")
    }
    if (failed) exit 1
    print "ordinary source call selects scalar multiplication"
    print "qualified source call selects vector<4xf32> multiplication"
}
