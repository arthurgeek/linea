/^module / {
    print
    if (packed) print "  func.func private @test_borrowed_destination_path(i32)"
    next
}
/^  func.func private @"lin[.];copy_full[$"]/ {
    full = 1
    symbol = $0
    sub(/^.*private /, "", symbol)
    sub(/[(].*$/, "", symbol)
}
full && packed && /^  \^direct_result:/ {
    print
    print "    %observed_direct = arith.constant 1 : i32"
    print "    func.call @test_borrowed_destination_path(%observed_direct) : (i32) -> ()"
    direct = 1
    next
}
full && packed && /^  \^private_result:/ {
    print
    print "    %observed_private = arith.constant 0 : i32"
    print "    func.call @test_borrowed_destination_path(%observed_private) : (i32) -> ()"
    fallback = 1
    next
}
full && /^  }$/ { full = 0 }
/^}$/ {
    print "  func.func @test_borrowed_destination_full(%input: !llvm.ptr, %output: !llvm.ptr) -> i64 {"
    print "    %unit = func.call " symbol "(%input, %output) : (!llvm.ptr, !llvm.ptr) -> i64"
    print "    func.return %unit : i64"
    print "  }"
}
{ print }
END { if (!symbol || (packed && (!direct || !fallback))) exit 1 }
