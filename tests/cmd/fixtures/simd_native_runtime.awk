# The LLVM input is the exact module retained by production build --keep.
# Native assembly is the unmodified production dump-asm module. Each check
# follows the source main's selected callee, never unrelated library code.
function fail(message) { print "SIMD native source: " message > "/dev/stderr"; failed = 1 }
function quoted(line) { sub(/^[^"]*"/, "", line); sub(/".*$/, "", line); return line }
function logical_name(name) {
    sub(/[$]21profiles\[[0-9,]+\]$/, "", name)
    sub(/[$]2421simd/, "$21simd", name)
    return name
}
function family(name) { name=logical_name(name); return name == "lin.array_kernel;step" || name ~ /^lin[.]array_kernel;step[$]21simd\[[01]+\]$/ }
function barrier(name) { name=logical_name(name); return name == "lin.std.bench;black_box[[Float32;4]]" || name == "lin.std.bench;black_box[[Float32;4]]$21simd[1]" }
function vector_lanes(line) {
    if (!match(line, /<[0-9]+ x float>/)) return 0
    line = substr(line, RSTART + 1, RLENGTH - 2)
    sub(/ x float$/, "", line)
    return line + 0
}
function pointer_argument(line, ordinal, text, args) {
    text = line
    sub(/^.*@"[^"]+"[(]/, "", text)
    split(text, args, ",")
    text = args[ordinal]
    sub(/^[ \t]*ptr[ \t]+/, "", text)
    sub(/[ \t)].*$/, "", text)
    return text
}
mode == "llvm" && /^define .*@"/ {
    current = quoted($0)
    if (family(current)) bodies[current]++
}
mode == "llvm" && current == "lin.;main" && /call .*@"lin[.]array_kernel;step/ {
    target = quoted($0)
    if (!family(target)) fail("unexpected source call target")
    targets[++calls] = target
    pending_result = pointer_argument($0, 1)
}
mode == "llvm" && current == "lin.;main" && /call .*@"lin[.]std[.]bench;black_box/ {
    target = quoted($0)
    if (barrier(target)) {
        used_barriers[target] = 1
        if (calls == 0) input_barriers++
        if (pending_result != "") {
            if (pointer_argument($0, 2) != pending_result) fail("result barrier observes another object")
            result_barriers++
            pending_result = ""
        }
    }
}
mode == "llvm" && family(current) && /^[ \t]*%[^ ]+ = (fmul|fadd) / {
    if (/fmul /) mul[current]++
    else add[current]++
    lanes = vector_lanes($0)
    if (lanes) {
        # Arithmetic SSA may be wider than the exact memory object. Raw loop
        # extents and protected execution prove access; this proves packing.
        if (lanes < 2) fail("operation is not packed")
        vector[current]++
        widths[current SUBSEP lanes] = 1
        if (/fmul /) vector_mul[current SUBSEP lanes]++
        else vector_add[current SUBSEP lanes]++
    }
    else if (/ (fmul|fadd) float /) scalar[current]++
    else fail("unexpected LLVM floating-point shape")
    if (/ = (fmul|fadd) (fast|contract|reassoc|afn|nsz|nnan|ninf|arcp) /) fail("relaxed floating-point arithmetic")
}
mode == "llvm" && barrier(current) && /call void asm sideeffect "", "r,~[{]memory[}]"/ { clobbers[current]++ }
mode == "llvm" && /^}/ { current = "" }
mode == "native" {
    if (/^[ \t]*[.#;][ \t]*-- End function/ || /^[ \t]*[.]size[ \t]/ || /^[.]Lfunc_end[0-9]+:/) {
        if (active) ended++
        active = 0
    }
    if (/^"_?lin[.][^"]*":/) {
        name = quoted($0)
        sub(/^_/, "", name)
        if (active) ended++
        active = name == callee
        if (active) found++
    }
    if (active) {
        if (target ~ /^(arm64|aarch64)/) {
            if (/^[ \t]*fmul([.][24]s[ \t]|[ \t]+v[0-9]+[.][24]s[, \t])/) packed_mul++
            if (/^[ \t]*fadd([.][24]s[ \t]|[ \t]+v[0-9]+[.][24]s[, \t])/) packed_add++
            if (/^[ \t]*f(mla|mls|madd|msub)([. \t])/) fail("native fused float operation")
        } else if (target ~ /^x86_64/) {
            if (/^[ \t]*v?mulps[ \t]/) packed_mul++
            if (/^[ \t]*v?addps[ \t]/) packed_add++
            if (/^[ \t]*v?f(n?madd|n?msub)[0-9]*ps[ \t]/) fail("native fused float operation")
        }
    }
}
END {
    if (mode == "llvm") {
        plain = targets[1]; requested = targets[2]
        if (input_barriers != 3 || result_barriers != 2 || pending_result != "") fail("inputs and complete results must cross optimizer barriers")
        for (name in used_barriers) if (clobbers[name] != 1) fail("typed result barrier lacks a memory observation")
        if (calls != 2 || plain == requested || logical_name(plain) != "lin.array_kernel;step" || logical_name(requested) !~ /[$]21simd\[10\]$/) fail("plain and requested calls do not select distinct source bodies")
        if (bodies[plain] != 1 || scalar[plain] < 2 || vector[plain] != 0) fail("ordinary O0 callee must retain scalar multiply/add")
        if (bodies[requested] != 1 || mul[requested] < 1 || add[requested] < 1 || vector[requested] < 2) fail("requested O0 callee lacks packed Float32 multiply/add")
        packed_mul_count = 0; packed_add_count = 0
        for (shape in widths) {
            split(shape, components, SUBSEP)
            if (components[1] == requested) { packed_mul_count += vector_mul[shape]; packed_add_count += vector_add[shape] }
        }
        if (packed_mul_count < 1 || packed_add_count < 1) fail("requested callee lacks packed multiply/add")
        if (failed) exit 1
        print requested
    } else if (mode == "native") {
        if (found != 1 || ended != 1) fail("selected native callee scope is absent or unbounded")
        if (target ~ /^(arm64|aarch64|x86_64)/) {
            if (packed_mul < 1 || packed_add < 1) fail("selected O0 callee lacks native packed Float32 arithmetic")
            if (failed) exit 1
            print "selected O0 callee has native packed Float32 multiply/add"
        } else {
            fail("unsupported native qualification target: " target)
            exit 1
        }
    } else { fail("unknown checker mode"); exit 1 }
}
