function symbol(line) {
    sub(/^.*@"/, "", line)
    sub(/".*$/, "", line)
    return line
}
BEGIN {
    if (mode != "operation" && mode != "target") exit 2
}
/^  func.func .*@".*[{]$/ { current = symbol($0) }
mode == "operation" && wf_source_name(current) ~ /^lin[.];twice_known[$]21simd/ && /arith[.]addf .*vector</ {
    sub(/arith[.]addf/, "arith.subf")
    changed++
}
mode == "target" && current == "lin.;main" && /func.call @"lin[.];apply_known\[/ {
    calls++
    if (calls == 1) ordinary = symbol($0)
    if (calls == 2) {
        start = index($0, "@\"") + 2
        suffix = substr($0, start)
        closing = index(suffix, "\"")
        $0 = substr($0, 1, start - 1) ordinary substr(suffix, closing)
        changed++
    }
}
{ print }
/^  }$/ { current = "" }
END {
    if (changed != 1) exit 1
}
