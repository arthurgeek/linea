# There is one Float32 and one Float64 addition in source main. Each packet
# must stay within its three elements, with cleanup starting after the packet.
function fail(message) { print "SIMD guarded arrays: " message > "/dev/stderr"; failed = 1 }
/^  func.func / { in_main = $0 ~ /@"lin[.];main"\(/ }
in_main && $3 == "arith.constant" && $4 ~ /^[0-9]+$/ { number[$1] = $4+0 }
in_main && $1 == "scf.for" && $6 ~ /_packets$/ {
    prefix = $6; sub(/_packets$/, "", prefix)
    width = number[prefix "_width"]
    elements = number[$6]*width
    if (width < 2 || elements > 3 || elements + width <= 3) fail("packet extent differs from the complete prefix")
    element = ""; reads = 0; writes = 0
}
in_main && prefix != "" && /arith[.]addf .*vector</ {
    if ($0 ~ ("vector<" width "xf32>")) element = "f32"
    else if ($0 ~ ("vector<" width "xf64>")) element = "f64"
    else fail("addition uses a different packet type")
}
in_main && prefix != "" && /llvm[.](load|store).*vector</ {
    if ($0 ~ ("alignment = 4 : i64.*vector<" width "xf32>")) alignment = "f32"
    else if ($0 ~ ("alignment = 8 : i64.*vector<" width "xf64>")) alignment = "f64"
    else fail("vector access changes scalar alignment or packet width")
    if ($3 == "llvm.load") { ++reads; read_type[reads] = alignment }
    else { ++writes; write_type = alignment }
}
in_main && prefix != "" && $1 == prefix "_cleanup" {
    if (element == "" || reads != 2 || writes != 1 || read_type[1] != element || read_type[2] != element || write_type != element)
        fail("packet does not load, add and store the expected element type")
    if (number[$1] != elements) fail("cleanup does not start at the end of the packet prefix")
    ++packets[element]; prefix = ""
}
END {
    if (packets["f32"] != 1 || packets["f64"] != 1) fail("expected both explicit additions in main")
    if (failed) exit 1
    print "Float32 uses exactly three elements with scalar alignment"
    print "Float64 uses exactly three elements with scalar alignment"
}
