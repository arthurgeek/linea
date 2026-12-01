function fail(message) {
    print "SIMD callback boundary MIR: " message > "/dev/stderr"
    failed = 1
}
/^function / {
    ordinal++
    name = substr($0, 10)
    names[ordinal - 1] = name
    main = name == ";main"
    indirect_name = name; sub(/[$]21profiles\[[0-9,]+\]$/, "", indirect_name); sub(/[$]2421simd/, "$21simd", indirect_name)
    indirect_body = indirect_name ~ /^;call_through_value([$]21simd\[[01]+\])?$/
}
main && / = storage_addr \[Float32; 4\] managed-address / { managed[$1] = 1 }
main && / = foreign_function_addr / {
    foreign_address = $1
    callback = $4
    sub(/^@f/, "", callback)
}
main && / = call UInt32 value computation=i64 / && index($0, "(" foreign_address ", ") {
    argument = $0
    sub(/^.*,[ ]*/, "", argument)
    sub(/[)].*$/, "", argument)
    if (!managed[argument]) fail("foreign context is not the original managed array address")
    foreign_calls++
}
indirect_body && / = load fn\(inout \[Float32; 4\]\) -> UInt32 value computation=ptr \$0$/ { callable[ordinal, $1] = 1 }
indirect_body && / = load \[Float32; 4\] managed-address \$1$/ { context[ordinal, $1] = 1 }
indirect_body && / = call_indirect / {
    operands = $4
    sub(/[(]/, " ", operands)
    sub(/[)].*$/, "", operands)
    split(operands, parts, " ")
    if (!callable[ordinal, parts[1]] || !context[ordinal, parts[2]])
        fail("indirect call did not use its original callable and managed parameter")
    indirect_calls++
}
END {
    if (foreign_calls != 1 || names[callback] != ";double_and_identify")
        fail("foreign callback must use the ordinary fixed function and original managed context")
    if (indirect_calls < 1) fail("missing actual indirect call with managed-address argument")
    if (failed) exit 1
    print "foreign callback and opaque call retain original managed-address roles"
}
