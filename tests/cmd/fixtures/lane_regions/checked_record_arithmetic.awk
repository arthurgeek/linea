# Expose the two actual emitted instances to a C observer and count the
# packets that reach their commit block. The replay body is left intact.
/^  func.func private @"lin[.];update\$/ {
    symbol = $0
    sub(/^.*@"/, "", symbol)
    sub(/".*$/, "", symbol)
    layout = index(symbol, "soa[") ? "soa" : "aos"
    definitions[layout]++
    callable[layout] = symbol
}
layout && /^    %l[0-9]+_width = arith.constant [0-9]+ : i64$/ {
    width[layout] = $4
}
layout && /^    scf.if %l[0-9]+_valid \{$/ {
    commits[layout]++
    if (mutation == "commit") sub(/_valid /, "_true ")
    print
    print "      func.call @test_record_commit() : () -> ()"
    next
}
layout && /^    %l[0-9]+_cleanup = arith.addi %l[0-9]+_processed, %l[0-9]+_first : i64$/ {
    cleanups[layout]++
    if (mutation == "resume") {
        width_value = $4
        sub(/_processed,$/, "_width", width_value)
        printf "    %%test_skipped = arith.addi %s %s : i64\n", $4, width_value
        sub(/%l[0-9]+_processed,/, "%test_skipped,")
    }
}
/^  }$/ { layout = "" }
/^  func.func @main\(/ { sub(/@main\(/, "@test_unused_main(") }
/^}$/ {
    print "  func.func private @test_record_commit()"
    for (layout in callable) {
        if (definitions[layout] != 1 || width[layout] < 2 ||
            commits[layout] != 1 || cleanups[layout] != 1) exit 1
        printf "  func.func @test_record_%s_width() -> i64 {\n", layout
        printf "    %%width = arith.constant %d : i64\n", width[layout]
        print "    func.return %width : i64"
        print "  }"
        printf "  func.func @test_record_%s(%%out: !llvm.ptr) {\n", layout
        printf "    %%unit = func.call @\"%s\"(%%out) : (!llvm.ptr) -> i64\n", callable[layout]
        print "    func.return"
        print "  }"
    }
    if (!("aos" in callable) || !("soa" in callable)) exit 1
}
{ print }
