/^  func.func private @"lin[.];update\$/ {
    definitions++
    in_update = 1
    symbol = $0
    sub(/^.*@"/, "", symbol)
    sub(/".*$/, "", symbol)
}
in_update && /^    %l[0-9]+_width = arith.constant [0-9]+ : i64$/ {
    width = $4
}
in_update && /^    scf.if %l[0-9]+_valid \{$/ {
    commits++
    if (mutation == "commit") sub(/_valid /, "_true ")
    print
    print "      func.call @test_checked_commit() : () -> ()"
    next
}
in_update && /^    %l[0-9]+_cleanup = arith.addi %l[0-9]+_processed, %l[0-9]+_first : i64$/ {
    cleanups++
    if (mutation == "resume") {
        width_value = $4
        sub(/_processed,$/, "_width", width_value)
        printf "    %%test_skipped = arith.addi %s %s : i64\n", $4, width_value
        sub(/%l[0-9]+_processed,/, "%test_skipped,")
    }
}
/^  }$/ { in_update = 0 }
/^  func.func @main\(/ { sub(/@main\(/, "@test_unused_main(") }
/^}$/ {
    if (definitions != 1 || width < 2 || commits != 1 || cleanups != 1) {
        print "expected one checked mutable view with a scalar restart" > "/dev/stderr"
        exit 1
    }
    print "  func.func private @test_checked_commit()"
    print "  func.func @test_checked_width() -> i64 {"
    printf "    %%width = arith.constant %d : i64\n", width
    print "    func.return %width : i64"
    print "  }"
    if (record) {
        print "  func.func @test_checked_update(%out: !llvm.ptr, %end: i64) {"
        printf "    %%unit = func.call @\"%s\"(%%out, %%end) : (!llvm.ptr, i64) -> i64\n", symbol
    } else {
        print "  func.func @test_checked_update(%out: !llvm.ptr, %in: !llvm.ptr, %end: i64) {"
        printf "    %%unit = func.call @\"%s\"(%%out, %%in, %%end) : (!llvm.ptr, !llvm.ptr, i64) -> i64\n", symbol
    }
    print "    func.return"
    print "  }"
}
{ print }
