# Follow public partial-load outputs into the unchanged source consumer.
# This proves qualification and ordinary ABI, not vectorized helper memory loops.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function width(name, text) { text = name; sub(/^.*twice\[/, "", text); sub(/\].*$/, "", text); return text + 0 }
function consumer(name) { return name ~ /^lin[.]array_kernel;twice\[[35]\]([$]21simd\[1\])?$/ }
function load(name) { return name ~ /^lin[.]std[.]simd;load_partial\[Float32,[35]\]$/ }
function store(name) { return name ~ /^lin[.]std[.]simd;store_partial\[Float32,3\]([$]21simd\[010\])?$/ }
function argument(line, ordinal, text, args) {
    text = line; sub(/^.*@"[^"]+"[(]/, "", text); split(text, args, ",")
    text = args[ordinal]; sub(/^[ \t]*/, "", text); sub(/[ \t)].*$/, "", text); return text
}
function fail(message) { print "SIMD partial consumers: " message > "/dev/stderr"; failed = 1 }
/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    if (consumer(current)) {
        definitions[current]++
        header = $0
        if (gsub(/!llvm[.]ptr/, "", header) != 2) fail("consumer lost ordinary array ABI")
    }
    if (load(current)) {
        load_bodies++
        if ($0 !~ /[(]%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: i64, %a2: f32[)]/) fail("partial load changed logical ABI")
    }
    if (store(current)) {
        store_bodies++
        signature = $0; sub(/^.*@"[^"]+"/, "", signature); sub(/ attributes.*/, "", signature)
        if (signature !~ /^[(]%a0: !llvm.ptr, %a1: !llvm.ptr, %a2: i64[)]/) fail("partial store changed logical ABI")
        if (store_signature != "" && store_signature != signature) fail("ordinary and requested stores have different ABI")
        store_signature = signature
    }
}
current == "lin.;main" && /func.call @"/ {
    target = symbol($0)
    if (load(target)) {
        load_calls++
        count = target; sub(/^.*Float32,/, "", count); sub(/\].*$/, "", count)
        loaded[argument($0, 1)] = count + 0
    }
    if (consumer(target)) {
        n = width(target); at = ++calls[n]; targets[n, at] = target
        from_load[n, at] = loaded[argument($0, 2)]
        if ($0 !~ /: \(!llvm.ptr, !llvm.ptr\) -> \(\)/) fail("consumer call lost ordinary array ABI")
    }
}
current == "lin.;main" && /"llvm.intr.memcpy"/ {
    text = $0; sub(/^.*"llvm.intr.memcpy"[(]/, "", text); split(text, copies, ",")
    destination = copies[1]; source = copies[2]; sub(/^[ \t]*/, "", source)
    if (source in loaded) loaded[destination] = loaded[source]
}
/func.call @"/ { if (store(symbol($0))) store_calls++ }
/^  }$/ { current = "" }
END {
 for(f in definitions) {scalar[f]=wf_count(f,"mulf","f32",0);logical[f]=wf_count(f,"mulf","f32",1);wf_require(f,"mulf","f32",width(f),1)}
    if (load_calls != 4 || load_bodies != 2) fail("public load source calls/bodies missing")
    if (store_calls != 4 || store_bodies != 2) fail("ordinary/requested public stores missing")
    for (n = 3; n <= 5; n += 2) {
        plain = "lin.array_kernel;twice[" n "]"; requested = plain "$21simd[1]"
        if (definitions[plain] != 1 || definitions[requested] != 1) fail("expected ordinary/requested consumer bodies at width " n)
        if (scalar[plain] < 1 || logical[plain] != 0) fail("ordinary control was promoted at width " n)
        if (scalar[requested] != 0 || logical[requested]!=1) fail("requested consumer lacks exact logical loop extent")
        if (calls[n] != 5) fail("expected five source consumer calls at width " n)
        for (i = 1; i <= 5; i++) {
            expected = i == 1 || i == 5 ? plain : requested
            if (targets[n, i] != expected) fail("wrong selected consumer at width " n " call " i)
            if ((i == 3 || i == 4) && from_load[n, i] != n) fail("requested consumer is not fed by public partial load")
        }
    }
    if (failed) exit 1
    print "public partial loads feed exact logical width3/width5 requested consumers"
    print "ordinary controls and plain/requested partial-store ABI retained"
}
