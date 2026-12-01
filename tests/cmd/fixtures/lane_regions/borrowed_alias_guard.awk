# Count entries in the compiled packet loop. Clone the preheader through
# the packet-count division to probe unusable addresses without accessing
# any elements.
/^  func.func private @"lin[.];update[$"]/ {
    if (++definitions != 1) bad = 1
    if ($0 !~ /\(%a0: !llvm.ptr, %a1: !llvm.ptr, %a2: i64, %a3: i64\) -> i64 /) bad = 1
    collecting = in_update = 1
    symbol = $0
    sub(/^.*@"/, "", symbol)
    sub(/".*$/, "", symbol)
    prefix = "  func.func @test_borrowed_shifted_packets(%a0: !llvm.ptr, %a1: !llvm.ptr, %a2: i64, %a3: i64) -> i64 {\n"
    print
    next
}
collecting {
    prefix = prefix $0 "\n"
    if (/^    %l[0-9]+_packets = arith.divui /) {
        count = $1
        collecting = 0
    } else if (/^  }$/) bad = 1
}
in_update && /^    scf.for %l[0-9]+_packet = .*_packets step / {
    packet_loops++
    in_packet = 1
    print
    print "      func.call @test_borrowed_packet_entered() : () -> ()"
    next
}
in_packet && /llvm.load .*vector<[0-9]+xf32>/ { loads++ }
in_packet && /arith.mulf .*vector<[0-9]+xf32>/ { multiplies++ }
in_packet && /llvm.store .*vector<[0-9]+xf32>/ { stores++ }
/^    }$/ { in_packet = 0 }
/^  }$/ { in_update = 0 }
/^}$/ {
    if (bad || definitions != 1 || packet_loops != 1 || !count || !loads || !multiplies || !stores) {
        print "expected one borrowed update with a guarded packet count" > "/dev/stderr"
        exit 1
    }
    printf "%s    func.return %s : i64\n  }\n", prefix, count
    print "  func.func private @test_borrowed_packet_entered()"
    print "  func.func @test_borrowed_shifted_update(%out: !llvm.ptr, %in: !llvm.ptr, %active: i64, %first: i64) {"
    printf "    %%unit = func.call @\"%s\"(%%out, %%in, %%active, %%first) : (!llvm.ptr, !llvm.ptr, i64, i64) -> i64\n", symbol
    print "    func.return\n  }"
}
{ print }
