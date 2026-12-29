// A candidate is accepted only when the fused residual falls strictly
// between the exact half-spacing boundaries. Borderline cases use software.
static inline bool linea_div_residual_matches(float numerator, float divisor, uint candidate, thread bool &increase) {
    uint exponent = candidate >> 23;
    if ((exponent != 126u && exponent != 127u) || (candidate & 0x007fffffu) == 0u) return false;
    float quotient = as_type<float>(candidate);
    float residual = fma(-quotient, divisor, numerator);
    float half_spacing = as_type<float>((exponent - 24u) << 23);
    float boundary = half_spacing * divisor; // exact power-of-two scaling
    increase = residual > 0.0f;
    return fabs(residual) < boundary;
}
static inline uint linea_residual_div(uint a, uint b) {
    uint am = a & 0x7fffffffu, bm = b & 0x7fffffffu;
    uint ae = am >> 23, be = bm >> 23;
    if (ae == 0u || ae == 255u || be == 0u || be == 255u) return linea_f32_div(a, b);
    float numerator = as_type<float>((am & 0x007fffffu) | 0x3f800000u);
    float divisor = as_type<float>((bm & 0x007fffffu) | 0x3f800000u);
    uint candidate = as_type<uint>(numerator / divisor);
    bool increase = false;
    if (!linea_div_residual_matches(numerator, divisor, candidate, increase)) {
        if ((candidate & 0x007fffffu) == 0u || ((candidate >> 23) != 126u && (candidate >> 23) != 127u)) return linea_f32_div(a, b);
        candidate = increase ? candidate + 1u : candidate - 1u;
        if (!linea_div_residual_matches(numerator, divisor, candidate, increase)) return linea_f32_div(a, b);
    }
    int exponent = int(ae) - int(be) + int(candidate >> 23);
    if (exponent < 1 || exponent > 254) return linea_f32_div(a, b);
    return ((a ^ b) & 0x80000000u) | (uint(exponent) << 23) | (candidate & 0x007fffffu);
}
struct RowGeometry { uint rows; uint width; uint explicit_mask; };

// Compare finite binary32 words without flushing subnormal scores.
static inline uint linea_softmax_ordered_key(uint bits) {
    return (bits & 0x80000000u) ? ~bits : bits ^ 0x80000000u;
}

static inline uint linea_softmax_from_key(uint key) {
    return (key & 0x80000000u) ? key ^ 0x80000000u : ~key;
}
// The visible weights are produced in parallel. One lane folds them in
// increasing column order, preserving the compensated binary32 recurrence.
kernel void linea_row_softmax(device const uint *_input [[buffer(0)]], device uint *_output [[buffer(1)]], device const uint *right [[buffer(2)]], constant RowGeometry &count [[buffer(3)]], uint group [[threadgroup_position_in_grid]], uint simd [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    uint row = group * 2u + simd;
    if (row >= count.rows) return;
    uint base = row * count.width;
    uint values[8];
    bool visible[8];
    bool invalid = false;
    uint last = 0u;
    uint maximum_key = linea_softmax_ordered_key(0xff800000u);
    for (uint i = 0u; i < 8u; ++i) {
        uint column = lane + 32u * i;
        visible[i] = column < count.width && (count.explicit_mask == 0u || (right[base + column] & 0x7fffffffu) == 0u);
        if (visible[i]) last = column + 1u;
        uint word = visible[i] ? _input[base + column] : 0xff800000u;
        bool bad = (word & 0x7fffffffu) > 0x7f800000u || word == 0x7f800000u;
        invalid = invalid || bad;
        values[i] = word;
        maximum_key = max(maximum_key, linea_softmax_ordered_key(bad ? 0xff800000u : word));
    }
    invalid = simd_any(invalid);
    uint extent = simd_max(last);
    uint maximum = linea_softmax_from_key(simd_max(maximum_key));
    if (invalid || maximum == 0xff800000u) {
        if (count.explicit_mask != 0u) {
            // Match explicitly masked CPU normalization. Empty lines yield
            // zeros, invalid kept logits yield NaNs only at kept positions.
            for (uint i = 0u; i < 8u; ++i) {
                uint column = lane + 32u * i;
                if (column < count.width)
                    _output[base + column] = visible[i] ? 0x7fc00000u : 0u;
            }
        } else {
            // An invalid unmasked row produces NaNs at every position.
            uint result = invalid ? 0x7fc00000u : 0u;
            for (uint column = lane; column < count.width; column += 32u)
                _output[base + column] = result;
        }
        return;
    }

    threadgroup uint weights[2][256];
    // The exponential is positive or +0. Use the negative zero word
    // only in scratch so visible underflows still advance compensation.
    const uint excluded = 0x80000000u;
    for (uint i = 0u; i < 8u; ++i) {
        uint column = lane + 32u * i;
        if (column < count.width) {
            uint weight = visible[i] ? linea_native_entry(maximum, values[i], 0u) : 0u;
            values[i] = weight;
            weights[simd][column] = visible[i] ? weight : excluded;
        }
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    uint total = 0u;
    if (lane == 0u) {
        // A normal weight at least 2^-100 has a binary32 spacing above
        // the subnormal range. The compensated prefix stays normal or
        // zero. Continue from the exact prefix using software for a tiny
        // term instead of flushing it or recomputing the entire sum.
        float sum = 0.0f, correction = 0.0f;
        uint column = 0u;
        // Ignore a masked suffix without assuming the visible prefix
        // is contiguous. Neither pass needs to reread the device mask.
        for (; column < extent; ++column) {
            uint word = weights[simd][column];
            if (word == excluded) continue;
            uint magnitude = word & 0x7fffffffu;
            if (magnitude != 0u && magnitude < 0x0d800000u) break;
            float value = as_type<float>(word) - correction;
            float next = sum + value;
            correction = (next - sum) - value;
            sum = next;
        }
        total = as_type<uint>(sum);
        uint lost = as_type<uint>(correction);
        for (; column < extent; ++column) {
            uint word = weights[simd][column];
            if (word == excluded) continue;
            uint value = linea_soft_f32_sub(word, lost);
            uint next = linea_soft_f32_add(total, value);
            lost = linea_soft_f32_sub(linea_soft_f32_sub(next, total), value);
            total = next;
        }
    }
    total = simd_broadcast_first(total);
    for (uint i = 0u; i < 8u; ++i) {
        uint column = lane + 32u * i;
        if (column < count.width)
            _output[base + column] = visible[i] ? linea_residual_div(values[i], total) : 0u;
    }
}
