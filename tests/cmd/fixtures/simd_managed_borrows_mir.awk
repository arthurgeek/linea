function fail(message) {
    print "SIMD managed borrow MIR: " message > "/dev/stderr"
    failed = 1
}
/^function / { main = $0 == "function ;main" }
main && / = storage_addr \[Float32; 4\] managed-address / { managed[$1] = 1 }
main && / = call borrow \[Float32; 4\] value computation=ptr / {
    line = $0
    sub(/^.*[(]/, "", line)
    sub(/[)].*$/, "", line)
    if (!managed[line]) fail("inout argument is not the checked original managed address")
    calls++
}
END {
    if (calls != 2) fail("expected two managed-address calls, found " calls)
    if (failed) exit 1
    print "both inout calls borrow checked managed array addresses directly"
}
