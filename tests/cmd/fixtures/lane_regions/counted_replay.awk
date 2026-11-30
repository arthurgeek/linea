# Instrument executable paths in the admitted packet and its counted helper.
/^    %loop_over_budget = arith.cmpi ugt, %loop_cost, %lane_budget : i64$/ {
    reservations++
    if (mutation == "budget") {
        print "    %test_full_budget = arith.constant 16384 : i64"
        sub(/, %lane_budget :/, ", %test_full_budget :")
    }
    print
    print "    %test_exhausted = arith.extui %loop_over_budget : i1 to i64"
    print "    func.call @test_replay_reservation(%lane_budget, %test_exhausted) : (i64, i64) -> ()"
    next
}
/^    \^bb0\(%l[0-9]+_packet: i64, %l[0-9]+_prior: i1\):$/ {
    attempts++
    print
    print "    func.call @test_replay_attempt() : () -> ()"
    next
}
/^    scf.if %l[0-9]+_valid \{$/ {
    commits++
    if (mutation == "commit") sub(/_valid /, "_true ")
    print
    print "      func.call @test_replay_commit() : () -> ()"
    next
}
/^    %l[0-9]+_cleanup = arith.addi %l[0-9]+_processed, %l[0-9]+_first : i64$/ {
    cleanups++
    if (mutation == "resume") sub(/_processed,/, "_width,")
    print
    printf "    func.call @test_replay_cleanup(%s) : (i64) -> ()\n", $1
    next
}
/^}$/ {
    if (reservations != 1 || attempts != 1 || commits != 1 || cleanups != 1) {
        print "expected a counted helper and one checked packet loop" > "/dev/stderr"
        exit 1
    }
    print "  func.func private @test_replay_reservation(i64, i64)"
    print "  func.func private @test_replay_attempt()"
    print "  func.func private @test_replay_commit()"
    print "  func.func private @test_replay_cleanup(i64)"
}
{ print }
