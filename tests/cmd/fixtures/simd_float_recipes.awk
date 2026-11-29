# Read pre-LLVM source MLIR. Follow each source caller's two targets; operations
# elsewhere in the module cannot satisfy a missing body or a missing operation.
function symbol(line) {
    sub(/^.*@"/, "", line)
    sub(/".*$/, "", line)
    return line
}
function fail(message) {
    print "float source recipes: " message > "/dev/stderr"
    failed = 1
}
function shape(name, value) {
    value = name
    sub(/^.*chain_/, "", value)
    sub(/[$].*$/, "", value)
    return value
}
/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    if (current ~ /^lin[.]arithmetic;chain_f(32|64)\[[0-9]+\]([$]21simd\[10\])?$/) {
        bodies[current]++
        header = $0
        if (gsub(/!llvm[.]ptr/, "", header) != 3) fail("ordinary array ABI changed")
    }
}
current ~ /^lin[.];wide_f(32|64)\[[0-9]+\]$/ && /func.call @"lin[.]arithmetic;chain_/ {
    target = symbol($0)
    caller = current
    sub(/^lin[.];wide_/, "", caller)
    if (shape(target) != caller) fail("source call selects another shape")
    targets[caller, ++calls[caller]] = target
}
current in bodies {
    if ($0 ~ /^[ \t]*scf[.]for /) loops[current]++
    if ($0 ~ /llvm[.]alloca .* x i8 /) arrays[current]++
    if ($0 ~ /"llvm[.]intr[.]memcpy"\(%sret,/) copies[current]++
    if ($0 ~ /^[ \t]*llvm[.]store / && wf_depth>0) {
        stores[current]++
    }
    if ($0 ~ /arith[.]cmpf uno,/) nan[current]++
    if ($0 ~ /fastmath|llvm[.]intr[.]fma|vector[.]fma/) fail("relaxed float operation")
    if ($0 ~ /^[ \t]*%[^ ]+ = arith[.](mulf|addf) /) {
        if ($0 ~ /arith[.]mulf /) mul[current]++
        else add[current]++
        if ($0 !~ /: f(32|64)( loc[(]|$)/) fail("raw recipe authors a vector width")

    }
}
/^  }$/ { current = "" }
END {
    for (s in calls) {
        count++
        plain = targets[s, 1]
        requested = targets[s, 2]
        if (calls[s] != 2 || plain == requested) fail("expected distinct plain/requested source calls: " s)
        if (bodies[plain] != 1 || bodies[requested] != 1) fail("missing source body: " s)
        if (plain ~ /[$]/ || requested !~ /[$]21simd\[10\]$/) fail("incorrect source call target: " s)
        if (vectors[plain] != 0 || mul[plain] < 1 || add[plain] != mul[plain]) fail("ordinary source arithmetic missing: " s)
        if (loops[requested] != 1 || arrays[requested] != 1 || copies[requested] != 1) fail("recipe must retain only final array snapshot: " s)
        lanes = s
        sub(/^.*\[/, "", lanes)
        sub(/\]$/, "", lanes)
        element=s ~ /^f32/ ? "f32" : "f64"
        wf_require(requested,"mulf",element,lanes,1);wf_require(requested,"addf",element,lanes,1)
        if(wf_count(requested,"mulf",element,1)!=1 || wf_count(requested,"addf",element,1)!=1 || mul[requested]!=1 || add[requested]!=1 || nan[requested]!=2) fail("strict logical SSA chain missing: " s)
        if(stores[requested]!=1) fail("exact logical output store missing: " s)

    }
    if (count != 8) fail("expected eight odd-width source call pairs, found " count)
    if (failed) exit 1
    print "8 source float chains retain strict scalar SSA, logical extents and final snapshots"
}
