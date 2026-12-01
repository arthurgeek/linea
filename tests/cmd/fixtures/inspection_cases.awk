function fail(message) {
    print "case inspection: " message > "/dev/stderr"
    failed = 1
}
/^  func.func.*[{]$/ {
    current = ""
    if ($0 ~ /visible workload/) benchmark++
    if ($0 ~ /unimported workload/) nested_benchmark++
    if ($0 ~ /source[.]work[.]twice[(]/) { twice++; current = "twice" }
    if ($0 ~ /source[.]unimported[.]nested_work[(]/) { nested++; current = "nested" }
    if ($0 ~ /visible correctness body/) correctness++
    if ($0 ~ /source[.]checked_value[(]/) { checked++; current = "checked" }
    if ($0 ~ /separate correctness body|source[.]work[.]test_only/) unwanted_test++
    if ($0 ~ /source[.]generated[.]|@main[(]/) harness++
}
/func.call @source[.]work[.]twice[(]/ { calls_twice++ }
/func.call @source[.]unimported[.]nested_work[(]/ { calls_nested++ }
/func.call @source[.]checked_value[(]/ { calls_checked++ }
current == "twice" && /llvm[.]intr[.]umul[.]with[.]overflow/ { arithmetic_twice++ }
current == "nested" && /arith[.]addi / { arithmetic_nested++ }
current == "checked" && /arith[.]addi / { arithmetic_checked++ }
/^  }$/ { current = "" }
END {
    if (harness || unwanted_test) fail("generated harness or nonselected test leaked into default projection")
    if (kind == "test") {
        if (!correctness || checked != 1 || !calls_checked || arithmetic_checked < 2)
            fail("authored test and its helper implementation are missing")
        if (benchmark || nested_benchmark) fail("test-only root gained benchmarks")
    } else {
        if (!benchmark || twice != 1 || !calls_twice || !arithmetic_twice)
            fail("authored benchmark and its helper implementation are missing")
        if (kind == "directory" || kind == "file") {
            if (!nested_benchmark || nested != 1 || !calls_nested || arithmetic_nested < 2)
                fail("unimported benchmark module was not discovered")
        }
    }
    if (failed) exit 1
    print kind " inspection contains authored bodies and helpers without the harness"
}
