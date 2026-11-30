# Expose the actual vectorized stdlib bodies to the native memory oracle.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function bridge(name, target, arguments, types) {
    printf "  func.func @test_%s(%%out: !llvm.ptr, %%left: !llvm.ptr, %%right: !llvm.ptr, %%mask: !llvm.ptr) {\n", name
    if (name == "select") {
        arguments = "%out, %mask, %left, %right"
        types = "!llvm.ptr, !llvm.ptr, !llvm.ptr, !llvm.ptr"
    } else {
        arguments = "%out, %left, %right"
        types = "!llvm.ptr, !llvm.ptr, !llvm.ptr"
    }
    printf "    func.call @\"%s\"(%s) : (%s) -> ()\n", target, arguments, types
    print "    func.return\n  }"
}
/^  func.func .*@"/ {
    current = symbol($0)
    if (current !~ ("^lin[.]std[.]simd;.*\\[Float" bits ",9\\]\\$[0-9]+simd\\[")) current = ""
    operation = current
    sub(/^.*;/, "", operation)
    sub(/\[.*$/, "", operation)
}
current != "" && /arith.cmpf (oeq|olt|ole), .* : vector</ { packed[operation] = current }
current != "" && /llvm.intr.masked.store / && operation == "select" { packed[operation] = current }
/^  }$/ { current = "" }
/^}$/ {
    if (!packed["equal"] || !packed["less"] || !packed["less_equal"] || !packed["select"]) {
        print "missing a packed mask body for Float" bits > "/dev/stderr"
        exit 1
    }
    bridge("eq", packed["equal"])
    bridge("lt", packed["less"])
    bridge("le", packed["less_equal"])
    bridge("select", packed["select"])
}
{ print }
