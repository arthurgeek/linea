# Export actual emitted source bodies for a native ABI aliasing probe. No
# instructions are synthesized. Only function visibility and linkage change.
function selected(name) {
    sub(/[$]21profiles\[[0-9,]+\]$/, "", name)
    if (name ~ /^lin[.];twice([$]2421simd\[1\])?$/) return "single"
    if (name ~ /^lin[.]arithmetic;chain_f32\[33\]([$]2421simd\[10\])?$/) return "chain32"
    if (name ~ /^lin[.]arithmetic;chain_f64\[17\]([$]2421simd\[10\])?$/) return "chain64"
    return ""
}
function finish(    i, line, fields, slot, rewritten) {
    if (!active) return
    if (stream && exported == "chain64_requested") {
        for (i = 1; i <= length_; i++) {
            if (lines[i] ~ /"llvm[.]intr[.]memcpy"\(%sret,/) {
                split(lines[i], fields, ", ")
                slot = fields[2]
            }
        }
        if (slot !~ /^%s[0-9]+$/) failed = 1
    }
    for (i = 1; i <= length_; i++) {
        line = lines[i]
        if (slot != "" && line ~ /"llvm[.]intr[.]memcpy"\(%sret,/) continue
        if (slot != "") rewritten += gsub("llvm[.]getelementptr " slot "\\[", "llvm.getelementptr %sret[", line)
        print line
    }
    if (slot != "") {
        mutations++
        if (rewritten == 0) failed = 1
    }
    active = 0
}
BEGIN { print "module {" }
/^  func[.]func .*@"/ {
    name = $0
    sub(/^.*@"/, "", name)
    sub(/".*$/, "", name)
    family = selected(name)
    active = family != ""
    if (!active) next
    exported = family (index(name, "$2421simd[") ? "_requested" : "_plain")
    seen[exported]++
    count++
    length_ = 0
    line = $0
    sub(/func[.]func private @"[^"]+"/, "func.func @" exported, line)
    gsub(/llvm[.]linkage = #llvm[.]linkage<internal>, /, "", line)
    lines[++length_] = line
    next
}
active { lines[++length_] = $0 }
/^  }$/ { finish() }
END {
    print "}"
    for (name in seen) if (seen[name] != 1) failed = 1
    if (count != 6 || (stream && mutations != 1)) failed = 1
    if (failed) {
        print "expected six exact source return bodies and a complete optional mutation" > "/dev/stderr"
        exit 1
    }
}
