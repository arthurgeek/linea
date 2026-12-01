# Observe one divergent helper and the checked packet that publishes its result.
/^    %div_result:[0-9]+ = scf[.]while/ { in_condition = 1 }
in_condition && / = arith[.]andi .* : i1$/ {
    lhs = $4
    sub(/,$/, "", lhs)
    and_left[$1] = lhs
}
in_condition && /scf[.]condition\(/ {
    if (mutation == "budget") {
        predicate = $1
        sub(/^scf[.]condition\(/, "", predicate)
        sub(/\)$/, "", predicate)
        if (!and_left[predicate])
            exit 1
        sub(/scf[.]condition\([^)]*\)/, "scf.condition(" and_left[predicate] ")")
    }
    in_condition = 0
}
/^    %loop_over_budget = arith[.]cmpi ugt, %loop_cost, %lane_budget : i64$/ {
    if (mutation == "reset") {
        print "    %test_full_budget = arith.constant 16384 : i64"
        sub(/, %lane_budget :/, ", %test_full_budget :")
    }
}
/^    %div_remaining = arith[.]subi %div_body3, %div_one : i64$/ {
    steps++
    print
    print "    func.call @test_divergent_step() : () -> ()"
    next
}
/^    scf[.]if %l[0-9]+_valid \{$/ {
    commits++
    if (mutation == "commit") sub(/_valid /, "_true ")
    print
    print "      func.call @test_divergent_commit() : () -> ()"
    next
}
/^    %l[0-9]+_cleanup = arith[.]addi %l[0-9]+_processed, %l[0-9]+_first : i64$/ {
    cleanups++
    if (mutation == "resume") sub(/_processed,/, "_width,")
    print
    width = $1
    sub(/_cleanup$/, "_width", width)
    printf "    func.call @test_divergent_cleanup(%s, %s) : (i64, i64) -> ()\n", $1, width
    next
}
/^}$/ {
    if (steps != 1 || commits != 1 || cleanups != 1)
        exit 1
    print "  func.func private @test_divergent_step()"
    print "  func.func private @test_divergent_commit()"
    print "  func.func private @test_divergent_cleanup(i64, i64)"
}
{ print }
