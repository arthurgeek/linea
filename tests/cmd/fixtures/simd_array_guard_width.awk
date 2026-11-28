# The source main reads heap objects ending immediately before a guard page.
# Check the actual vector operations as well as their native execution.
function fail(message) {
    print "SIMD guarded arrays: " message > "/dev/stderr"
    failed = 1
}
/^  func.func .*@"lin[.];main".*[{]$/ { inside = 1 }
inside && /^[ \t]*%[[:alnum:]_.]+ = arith[.]addf / {
    if ($0 ~ /: vector<3xf32>$/) arithmetic["3xf32"]++
    else if ($0 ~ /: vector<2xf64>$/) arithmetic["2xf64"]++
    else if ($0 ~ /: vector<1xf64>$/) arithmetic["1xf64"]++
    else fail("addition widened or scalarized a guarded object")
}
inside && / = llvm[.]load .* -> vector</ {
    if ($0 ~ /alignment = 4 : i64.* -> vector<3xf32>$/) reads["3xf32"]++
    else if ($0 ~ /alignment = 8 : i64.* -> vector<2xf64>$/) reads["2xf64"]++
    else if ($0 ~ /alignment = 8 : i64.* -> vector<1xf64>$/) reads["1xf64"]++
    else fail("vector read changed an object's extent or scalar alignment")
}
/^  }$/ { inside = 0 }
END {
    if (arithmetic["3xf32"] != 1 || reads["3xf32"] != 2)
        fail("expected one exact three-element Float32 operation")
    if (arithmetic["2xf64"] != 1 || arithmetic["1xf64"] != 1 || reads["2xf64"] != 2 || reads["1xf64"] != 2)
        fail("expected exact two-plus-one Float64 operations")
    if (failed) exit 1
    print "Float32 uses exactly three elements with scalar alignment"
    print "Float64 uses exactly two plus one elements with scalar alignment"
}
