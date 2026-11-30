# Follow a packed comparison through the Bool ABI conversion to its store.
# The scalar cleanup must start immediately after the complete packets.
function mp_fail(message) {
    print "SIMD mask packets: " message > "/dev/stderr"
    failed = 1
}
function mp_require(name, predicate, element, extent,    width, packet_end) {
    if (mp_writes[name] != 1 || mp_predicate[name] != predicate ||
        (element ~ /^f/ ? mp_element[name] != element : mp_element[name] !~ /^i[0-9]+$/))
        mp_fail("missing stored vector predicate in " name)
    if (mp_relaxed[name]) mp_fail("comparison relaxes floating-point semantics in " name)
    mp_require_extent(name, mp_width[name], extent)
}
function mp_require_selection(name, element, extent) {
    if (mp_selected_writes[name] != 1 || mp_selected_element[name] != element)
        mp_fail("missing bit-preserving masked transfer in " name)
    mp_require_extent(name, mp_selected_width[name], extent)
}
function mp_require_extent(name, width, extent,    packet_end) {
    packet_end = mp_packets[name] * width
    if (width < 2 || packet_end < 2 || packet_end > extent ||
        extent - packet_end >= width || mp_cleanup[name] != packet_end)
        mp_fail("packed loop does not cover the exact extent in " name)
}
/^  func.func .*@".*[{]$/ { mp_function = wf_symbol($0) }
mp_function != "" && /_packets = arith.constant [0-9]+ : index/ { mp_packets[mp_function] = $4 + 0 }
mp_function != "" && /_cleanup = arith.constant [0-9]+ : i64/ { mp_cleanup[mp_function] = $4 + 0 }
mp_function != "" && / = arith.cmp[fi] .* : vector<[0-9]+x[fi][0-9]+>/ {
    if (/fastmath/) mp_relaxed[mp_function] = 1
    mp_type = $NF
    sub(/^vector</, "", mp_type)
    sub(/>$/, "", mp_type)
    split(mp_type, mp_parts, "x")
    mp_comparison[mp_function, $1] = substr($4, 1, length($4) - 1)
    mp_compare_width[mp_function, $1] = mp_parts[1]
    mp_compare_element[mp_function, $1] = mp_parts[2]
}
mp_function != "" && / = arith.extui .* : vector<[0-9]+xi1> to vector<[0-9]+xi8>/ {
    mp_width_text = mp_compare_width[mp_function, $4]
    if (mp_width_text != "" && $6 == ("vector<" mp_width_text "xi1>") && $8 == ("vector<" mp_width_text "xi8>"))
        mp_encoded[mp_function, $1] = $4
}
mp_function != "" && /llvm.store .*alignment = 1 : i64.* : vector<[0-9]+xi8>, !llvm.ptr/ {
    mp_value = substr($2, 1, length($2) - 1)
    mp_pred = mp_encoded[mp_function, mp_value]
    if (mp_pred != "" && $(NF-1) == ("vector<" mp_compare_width[mp_function, mp_pred] "xi8>,")) {
        mp_writes[mp_function]++
        mp_predicate[mp_function] = mp_comparison[mp_function, mp_pred]
        mp_width[mp_function] = mp_compare_width[mp_function, mp_pred]
        mp_element[mp_function] = mp_compare_element[mp_function, mp_pred]
    }
}
mp_function != "" && / = llvm.intr.masked.load / {
    mp_source[mp_function, $1] = $1
    mp_source_mask[mp_function, $1] = substr($5, 1, length($5) - 1)
    mp_source_type[mp_function, $1] = $NF
}
mp_function != "" && / = arith.(extsi|extui|trunci) / {
    if (mp_source[mp_function, $4] != "") mp_source[mp_function, $1] = mp_source[mp_function, $4]
}
mp_function != "" && /llvm.intr.masked.store / {
    mp_value = substr($2, 1, length($2) - 1)
    mp_root = mp_source[mp_function, mp_value]
    mp_type = $(NF-3)
    sub(/,$/, "", mp_type)
    if (mp_root != "" && mp_source_mask[mp_function, mp_root] == $4 && mp_source_type[mp_function, mp_root] == mp_type) {
        sub(/^vector</, "", mp_type)
        sub(/>$/, "", mp_type)
        split(mp_type, mp_parts, "x")
        mp_selected_writes[mp_function]++
        mp_selected_width[mp_function] = mp_parts[1]
        mp_selected_element[mp_function] = mp_parts[2]
    }
}
/^  }$/ { mp_function = "" }
