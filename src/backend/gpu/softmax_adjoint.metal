struct AdjointShape { uint rows; uint width; uint reserved0; uint reserved1; };

static inline bool admitted(uint bits) {
    uint magnitude = bits & 0x7fffffffu;
    return magnitude == 0u || (magnitude >= 0x2b800000u && magnitude <= 0x4e800000u);
}

static inline uint weighted(uint gradient, uint probability) {
    uint w = probability & 0x7fffffffu;
    uint g = gradient & 0x7fffffffu;
    if (!w) return 0u;
    // Qualified native Float32 can round a finite normal product exactly.
    // Subnormal operands or a nonnormal result use the scalar helper.
    if (w >= 0x00800000u && w < 0x7f800000u && g >= 0x00800000u && g < 0x7f800000u) {
        uint product = as_type<uint>(as_type<float>(probability) * as_type<float>(gradient));
        uint magnitude = product & 0x7fffffffu;
        if (magnitude >= 0x00800000u && magnitude < 0x7f800000u) return product;
    }
    return linea_f32_mul(probability, gradient);
}

// Normal operands at least 2^-100 are multiples of 2^-123. A
// nonzero sum cannot be subnormal and the upper bound leaves headroom
// for one addition. All other additions use the exact scalar helper.
static inline uint ordered_add(uint a, uint b) {
    uint x = a & 0x7fffffffu;
    uint y = b & 0x7fffffffu;
    bool eligible = (x == 0u || (x >= 0x0d800000u && x <= 0x76800000u)) &&
        (y == 0u || (y >= 0x0d800000u && y <= 0x76800000u));
    if (eligible) return as_type<uint>(as_type<float>(a) + as_type<float>(b));
    return linea_f32_add(a, b);
}

kernel void linea_softmax_adjoint(device const uint *_input [[buffer(0)]], device uint *_output [[buffer(1)]], device const uint *right [[buffer(2)]], constant AdjointShape &count [[buffer(3)]], uint group [[threadgroup_position_in_grid]], uint simd [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    uint row = group * 2u + simd;
    if (row >= count.rows) return;
    uint base = row * count.width;
    bool eligible = true;
    for (uint column = lane; column < count.width; column += 32u) {
        uint weight = right[base + column];
        eligible = eligible && ((weight & 0x7fffffffu) == 0u ||
            (weight >= 0x2b800000u && weight <= 0x3f800000u && admitted(_input[base + column])));
    }
    if (simd_all(eligible)) {
        float partial = 0.0f;
        for (uint column = lane; column < count.width; column += 32u) {
            uint weight = right[base + column];
            if ((weight & 0x7fffffffu) != 0u)
                partial += as_type<float>(weight) * as_type<float>(_input[base + column]);
        }
        float dot = simd_sum(partial);
        for (uint column = lane; column < count.width; column += 32u) {
            uint weight = right[base + column];
            uint result = 0u;
            if ((weight & 0x7fffffffu) != 0u) {
                float centered = as_type<float>(_input[base + column]) - dot;
                result = as_type<uint>(as_type<float>(weight) * centered);
                // The row admission bounds all dot terms away from denormal
                // magnitudes. A final product can still underflow after cancellation.
                if ((result & 0x7fffffffu) < 0x00800000u)
                    result = linea_f32_mul(weight, as_type<uint>(centered));
            }
            _output[base + column] = result;
        }
        return;
    }
    // Rejected rows retain the ordered dot, but its independently rounded
    // products can be evaluated by every lane before the serial reduction.
    // Separate scratch per SIMD group allows one admitted row and one
    // rejected row (or an absent final row) in the same threadgroup.
    threadgroup uint products[2][256];
    for (uint column = lane; column < count.width; column += 32u)
        products[simd][column] = weighted(_input[base + column], right[base + column]);
    simdgroup_barrier(mem_flags::mem_threadgroup);
    uint dot = 0u;
    if (lane == 0u) {
        for (uint column = 0u; column < count.width; ++column)
            dot = ordered_add(dot, products[simd][column]);
    }
    dot = simd_broadcast_first(dot);
    for (uint column = lane; column < count.width; column += 32u)
        _output[base + column] = linea_softmax_adjoint_element(_input[base + column], right[base + column], dot);
}
