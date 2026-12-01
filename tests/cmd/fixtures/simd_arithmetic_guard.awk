# Give the already emitted qualified arithmetic functions external linkage so
# the C harness can place their input and output buffers against guard pages.
BEGIN {
    if (element !~ /^[iuf](8|16|32|64)$/ || extent < 2) exit 1
    print "module {"
    required["add"] = required["sub"] = required["mul"] = required["div"] = 1
    if (element !~ /^f/) required["rem"] = 1
}
/^  llvm[.]mlir[.]global internal constant @linea_file[0-9]+\(/ || /^  func[.]func private @linea_(trap|fiber_restrict_current)\(/ { print }
/^  func[.]func .*@"lin[.]arithmetic;/ {
    line = $0
    name = $0; sub(/^.*@"lin[.]arithmetic;/, "", name); sub(/".*$/, "", name)
    split(name, pieces, "_")
    op = pieces[1]
    prefix = op "_" element "[" extent "]$2421simd["
    if (op in required && index(name, prefix) == 1) {
        if (++seen[op] != 1 || gsub(/!llvm[.]ptr/, "", line) != 3) failed = 1
        active = 1
        sub(/func[.]func private @"[^"]+"/, "func.func @test_" op)
        sub(/llvm[.]linkage = #llvm[.]linkage<internal>, /, "")
    }
}
active { print }
/^  }$/ { active = 0 }
END {
    print "}"
    for (op in required) if (seen[op] != 1) failed = 1
    if (failed) exit 1
}
