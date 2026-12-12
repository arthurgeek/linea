# Only the named GPU results vary with host capability. Preserve every other byte.
BEGIN {
    gpu["gpu.resident casts round integer ties to even and preserve shape"] = 1
    gpu["gpu.SIMD GPU Float32 operations and helper calls preserve raw component bits"] = 1
    gpu["gpu.an arena handle copies rows directly without changing their bits"] = 1
    gpu["gpu.an arena opens without committing bytes and rejects a zero budget reservation"] = 1
    gpu["gpu.reset permits another epoch after the last observation"] = 1
    gpu["gpu.resident tensor broadcast preserves arena allocation and empty scalar shapes"] = 1
    gpu["gpu.resident tensor broadcast preserves wide bits across an interior axis"] = 1
    gpu["gpu.compiled maps preserve composition reduction and product order"] = 1
    gpu["gpu.compiled zip maps the ordered difference and refuses unequal shapes"] = 1
    gpu["gpu.deferred compiled matrix epilogue runs after the complete dot product"] = 1
    gpu["gpu.deferred compiled matrix join applies its epilogue to both mapped inputs"] = 1
    gpu["gpu.deferred compiled reduction applies the seed to mapped values"] = 1
    gpu["gpu.deferred compiled zip joins both mapped branches in operand order"] = 1
    gpu["gpu.deferred compiled zip maps the difference after its predecessor"] = 1
    gpu["gpu.pending compiled matrix epilogue runs after the complete dot product"] = 1
    gpu["gpu.pending compiled matrix join applies its epilogue to both mapped inputs"] = 1
    gpu["gpu.pending compiled reduction applies the seed to mapped values"] = 1
    gpu["gpu.pending compiled zip joins both mapped branches in operand order"] = 1
    gpu["gpu.pending compiled zip maps the difference after its predecessor"] = 1
    gpu["gpu.completed map preserves GPU subnormals and refuses unsupported ordinary bodies"] = 1
    gpu["gpu.matrix dimensions follow nested array lengths"] = 1
    gpu["gpu.opening a device reports unavailable capability or owns a device"] = 1
    gpu["gpu.pending batched products preserve batch order and reject oversized results"] = 1
    gpu["gpu.pending maps publish the final result after dependent dispatch"] = 1
    gpu["gpu.pending row gather stages host indices before a dependent map"] = 1
    gpu["gpu.pending row scatter stages indices and accumulates in source order"] = 1
    gpu["gpu.projected uploads hold device inputs through pending zip settlement"] = 1
    gpu["gpu.raw byte downloads preserve the complete device representation"] = 1
    gpu["gpu.typed resident Boolean masks preserve logical values and device words"] = 1
    gpu["gpu.upload preserves raw bits and checks zero dimensions before overflow"] = 1
    gpu["gpu.resident Float32 logarithm matches CPU bits and a decimal oracle"] = 1
    gpu["gpu.resident batched matmul isolates batch offsets and initializes empty contractions"] = 1
    gpu["gpu.resident batched matmul rejects mismatched storage and overflowing output bytes"] = 1
    gpu["gpu.resident broadcast zip aligns trailing axes and preserves operand order"] = 1
    for (name in gpu) named_gpu++
}
substr($0, 7) in gpu {
    name = substr($0, 7)
    if (seen[name]++ || ($1 != "ok" && $1 != "SKIP")) {
        bad = 1
        print
        next
    }
    pending_skip = $1 == "SKIP"
    if (pending_skip) skipped_gpu++
    print "GPU   " name
    next
}
/^        GPU device unavailable$/ && pending_skip { pending_skip = 0; next }
/^[0-9]+ passed, [0-9]+ failed(, [0-9]+ skipped)?$/ {
    summaries++
    skipped = NF == 6 ? $5 : 0
    if ($3 != 0 || $1 + skipped != expected || skipped != skipped_gpu) bad = 1
    print "non-GPU: " $1 - (named_gpu - skipped_gpu) " passed, " $3 " failed"
    next
}
{ pending_skip = 0; print }
END {
    for (name in gpu) if (seen[name] != 1) bad = 1
    if (summaries != 1 || bad) exit 1
}
