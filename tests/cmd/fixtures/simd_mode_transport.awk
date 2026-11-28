# Inspect calls selected after transport, not the transport function's own body.
function symbol(line) {
    sub(/^.*@"/, "", line)
    sub(/".*$/, "", line)
    return line
}
function family(name, base) {
    base = name
    sub(/^lin[.]transport;/, "", base)
    sub(/[$]21simd\[[01]+\]$/, "", base)
    return base in counts ? base : ""
}
function fail(message) {
    print "SIMD mode transport: " message > "/dev/stderr"
    failed = 1
}
BEGIN {
    counts["alias_consumer"] = 2
    counts["result_consumer"] = 2
    counts["returned_consumer"] = 3
    counts["generic_consumer"] = 4
    counts["capture_consumer"] = 3
    modes["alias_consumer", 1] = 0; modes["alias_consumer", 2] = 1
    modes["result_consumer", 1] = 0; modes["result_consumer", 2] = 1
    modes["returned_consumer", 1] = 0; modes["returned_consumer", 2] = 1; modes["returned_consumer", 3] = 1
    modes["generic_consumer", 1] = 1; modes["generic_consumer", 2] = 0; modes["generic_consumer", 3] = 0; modes["generic_consumer", 4] = 1
    modes["capture_consumer", 1] = 0; modes["capture_consumer", 2] = 1; modes["capture_consumer", 3] = 0
}
/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    owner = family(current)
    if (owner != "") {
        definitions[current]++
        if ($0 !~ /[(]%sret: !llvm[.]ptr, %a0: !llvm[.]ptr[)] attributes/)
            fail(owner " changed its ordinary array ABI")
    }
}
current == "lin.;main" && /func.call @"lin[.]transport;/ {
    target = symbol($0)
    owner = family(target)
    if (owner != "") {
        selected[owner, ++calls[owner]] = target
        if ($0 !~ /: [(]!llvm[.]ptr, !llvm[.]ptr[)] -> [(][)]( loc[(]|$)/)
            fail(owner " call changed its ordinary array ABI")
    }
}
family(current) != "" && /^[ \t]*%[[:alnum:]_.]+ = arith[.](addf|subf|mulf|divf) / {
    if ($0 !~ / = arith[.]addf /) fail("wrong downstream arithmetic operation")
    if ($0 ~ /: vector<4xf32>( loc[(]|$)/) vectors[current]++
    else if ($0 ~ /: f32( loc[(]|$)/) scalars[current]++
    else fail("unexpected downstream arithmetic shape")
}
/^  }$/ { current = "" }
END {
    for (owner in counts) {
        if (calls[owner] != counts[owner]) fail(owner " missing source calls")
        for (i = 1; i <= counts[owner]; i++) {
            target = selected[owner, i]
            if (definitions[target] != 1) fail(owner " selected an undefined or duplicate body")
            if (modes[owner, i]) {
                if (vectors[target] != 1 || scalars[target] != 0)
                    fail(owner " call " i " lost its downstream request")
                requested[owner] = target
            } else {
                if (vectors[target] != 0 || scalars[target] < 1)
                    fail(owner " call " i " promoted ordinary arithmetic")
                ordinary[owner] = target
            }
        }
        if (requested[owner] == ordinary[owner]) fail(owner " merged ordinary/requested bodies")
    }
    if (failed) exit 1
    print "imported alias and explicit result select downstream vector bodies"
    print "return arms and generic positions retain independent requests"
    print "capture writeback promotes and strong overwrite clears the request"
}
