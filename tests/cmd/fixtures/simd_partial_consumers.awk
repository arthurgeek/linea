# Follow public partial loads into their selected ordinary array API.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function extent(name) { sub(/^.*(twice\[|load_partial\[Float32,)/, "", name); return name + 0 }
function requested(name) { return name ~ /[$]2421simd\[/ ? 1 : 0 }
function consumer(name) { return name ~ /^lin[.]array_kernel;twice\[[35]\]([$]|$)/ }
function load(name) { return name ~ /^lin[.]std[.]simd;load_partial\[Float32,[35]\]([$]|$)/ }
function store(name) { return name ~ /^lin[.]std[.]simd;store_partial\[Float32,3\]([$]|$)/ }
function clean(text) { gsub(/^[ \t]+|[ \t,]+$/, "", text); return text }
function fail(message) { print "SIMD partial consumers: " message > "/dev/stderr"; failed = 1 }

/^  func.func .*@".*[{]$/ {
    current = symbol($0)
    prefix = ""
    in_packet = 0
    if (consumer(current)) {
        key = extent(current) SUBSEP requested(current)
        if (key in defined_consumer) fail("duplicate consumer context: " current)
        defined_consumer[key] = current
        if ($0 !~ /[(]%sret: !llvm[.]ptr, %a0: !llvm[.]ptr[)] attributes/) fail("consumer lost ordinary array ABI")
    }
    if (load(current)) {
        load_definition[current]++
        if ($0 !~ /[(]%sret: !llvm[.]ptr, %a0: !llvm[.]ptr, %a1: i64, %a2: f32[)] attributes/) fail("partial load changed logical ABI")
    }
    if (store(current)) {
        store_definition[current]++
        if ($0 !~ /[(]%a0: !llvm[.]ptr, %a1: !llvm[.]ptr, %a2: i64[)] -> i64 attributes/) fail("partial store changed logical ABI")
    }
}

/func.call @"/ {
    target = symbol($0)
    operands = $0
    sub(/^.*@"[^"]+"[(]/, "", operands)
    sub(/[)].*$/, "", operands)
    split(operands, args, ",")
    if (current == "lin.;main" && load(target)) {
        n = extent(target)
        load_mode = requested(target)
        called_load[target]++
        load_contexts[n, load_mode]++
        loaded[clean(args[1])] = target
        if ($0 !~ /: \(!llvm[.]ptr, !llvm[.]ptr, i64, f32\) -> \(\)/) fail("partial load call changed logical ABI")
    }
    if (current == "lin.;main" && consumer(target)) {
        n = extent(target)
        at = ++calls[n]
        targets[n, at] = target
        from_load[n, at] = loaded[clean(args[2])]
        if ($0 !~ /: \(!llvm[.]ptr, !llvm[.]ptr\) -> \(\)/) fail("consumer call lost ordinary array ABI")
    }
    if (store(target)) {
        called_store[target]++
        store_contexts[requested(target)]++
        if ($0 !~ /: \(!llvm[.]ptr, !llvm[.]ptr, i64\) -> i64/) fail("partial store call changed logical ABI")
    }
}

$3 == "arith.constant" && $4 ~ /^[0-9]+$/ && $6 == "i64" { constant[current, $1] = $4 + 0 }
/"llvm.intr.memcpy"/ {
    text = $0
    sub(/^.*"llvm.intr.memcpy"[(]/, "", text)
    sub(/[)].*$/, "", text)
    split(text, copies, ",")
    destination = clean(copies[1])
    source = clean(copies[2])
    bytes = constant[current, clean(copies[3])]
    if (current == "lin.;main") {
        delete loaded[destination]
        if (source in loaded && bytes == 4 * extent(loaded[source])) loaded[destination] = loaded[source]
    }
    if (consumer(current) && destination == "%sret") published[current, source] = bytes
}

consumer(current) {
    n = extent(current)
    if (!requested(current) && /vector</) fail("ordinary control has packed work: " current)
    if ($3 == "arith.mulf" && /: f32( |$)/ && !/vector</) scalar[current]++

    if ($1 == "scf.for" && $6 ~ /_packets$/) {
        packets[current]++
        prefix = $6
        sub(/_packets$/, "", prefix)
        width = constant[current, prefix "_width"]
        count = constant[current, $6]
        shape = "vector<" width "xf32>"
        packet_end[current] = width * count
        if (width < 2 || count < 1 || count != int(n / width) || !((current SUBSEP $4) in constant) ||
            constant[current, $4] != 0 || constant[current, $8] != 1)
            fail("packet loop does not cover the exact full prefix of " current)
        in_packet = 1
    }
    if (in_packet && $1 == "scf.yield") in_packet = 0
    if (in_packet && $3 == "llvm.load" && $NF == shape) packed_load[current, $1] = 1
    if (in_packet && $3 == "arith.mulf" && $NF == shape && packed_load[current, clean($4)]) {
        if (/fastmath/) fail("packed multiply relaxes floating-point semantics in " current)
        packed_product[current, $1] = 1
    }
    if (in_packet && $3 == "arith.cmpf" && $4 == "uno," && clean($5) == $6 && packed_product[current, $6])
        nan_test[current, $1] = $6
    if (in_packet && $3 == "arith.constant" && $4 == "dense<0x7FC00000>" && $NF == shape)
        canonical_nan[current, $1] = 1
    if (in_packet && $3 == "arith.select" && $NF == shape && nan_test[current, clean($4)] == $6 &&
        canonical_nan[current, clean($5)])
        packed_value[current, $1] = 1
    if (in_packet && $3 == "llvm.getelementptr") {
        base = $4
        sub(/\[.*$/, "", base)
        pointer_base[current, $1] = base
    }
    if (in_packet && $1 == "llvm.store" && $0 ~ (shape ", !llvm[.]ptr") && packed_value[current, clean($2)]) {
        packed_store[current]++
        packed_base[current] = pointer_base[current, clean($3)]
    }

    if (prefix != "" && $1 == "llvm.store" && clean($2) == prefix "_cleanup") {
        cursor[current] = clean($3)
        if (constant[current, prefix "_cleanup"] != packet_end[current]) fail("cleanup skips or repeats packet elements in " current)
    }
    if (cursor[current] != "" && $3 == "llvm.load" && $4 == cursor[current]) cursor_read[current, $1] = 1
    if ($3 == "arith.cmpi" && $4 == "ult," && cursor_read[current, clean($5)] && constant[current, $6] == n)
        tail_predicate[current, $1] = 1
    if ($1 == "cf.cond_br" && tail_predicate[current, clean($2)]) scalar_tail[current]++
}

/^  }$/ { current = "" }

END {
    for (f in called_load) if (load_definition[f] != 1) fail("missing selected partial-load body: " f)
    for (f in called_store) if (store_definition[f] != 1) fail("missing selected partial-store body: " f)
    if (store_contexts[0] != 2 || store_contexts[1] != 2) fail("missing ordinary or requested public-store calls")
    for (n = 3; n <= 5; n += 2) {
        plain = defined_consumer[n, 0]
        packed = defined_consumer[n, 1]
        if (plain == "" || !scalar[plain]) fail("missing scalar consumer for extent " n)
        if (packed == "" || packets[packed] != 1 || packed_store[packed] != 1 ||
            scalar_tail[packed] != 1 || !scalar[packed] || published[packed, packed_base[packed]] != n * 4)
            fail("missing packed computation, exact scalar tail or complete result for extent " n)
        if (load_contexts[n, 0] != 1 || load_contexts[n, 1] != 1) fail("missing partial-load contexts for extent " n)
        if (calls[n] != 5) fail("missing consumer calls for extent " n)
        for (i = 1; i <= 5; i++) {
            expected = i == 1 || i == 5 ? plain : packed
            if (targets[n, i] != expected) fail("wrong selected consumer at extent " n " call " i)
            if ((i == 3 || i == 4) && (!load(from_load[n, i]) ||
                extent(from_load[n, i]) != n || requested(from_load[n, i]) != i - 3))
                fail("consumer is disconnected from the public partial-load result at extent " n " call " i)
        }
    }
    if (failed) exit 1
    print "public partial loads select exact 3-element and 5-element packed consumers"
    print "ordinary controls and plain/requested partial-store ABI retained"
}
