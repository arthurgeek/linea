// Each thread computes one row, publishing both normalized values and
// the inverse deviation. Admitted rows retain ordered binary32 accumulation.
static inline uint linea_norm_ordered_divide(uint value, uint width) {
    // A power-of-two divisor is an exact binary scaling for a normal result.
    if ((width & (width - 1u)) == 0u) {
        float quotient = as_type<float>(value) * (1.0f / float(width));
        uint bits = as_type<uint>(quotient);
        if ((bits & 0x7fffffffu) >= 0x00800000u || (value & 0x7fffffffu) == 0u) return bits;
    }
    return linea_f32_div(value, linea_u32_to_f32(width));
}
kernel void linea_layer_norm_forward(device const uint *_input [[buffer(0)]], device uint *_output [[buffer(1)]], device uint *right [[buffer(2)]], constant LineaNormShape &count [[buffer(3)]], uint row [[thread_position_in_grid]]) {
    if (row >= count.rows) return;
    uint base = row * count.width;
    bool eligible = true;
    float low = INFINITY, high = -INFINITY, sum = 0.0f;
    for (uint column = 0u; column < count.width; ++column) {
        uint word = _input[base + column];
        bool admitted = linea_norm_admitted(word, 0x2f800000u, 0x4f800000u);
        eligible = eligible && admitted;
        float value = admitted ? as_type<float>(word) : 0.0f;
        low = min(low, value);
        high = max(high, value);
        sum += value;
    }
    if (eligible) {
        // The admitted magnitudes keep centering and sums normal or zero.
        // Preserve increasing-column rounding order and the canonical inverse.
        float edge = high > -low ? high : low;
        float anchor = low <= 0.0f && high >= 0.0f ? 0.0f : edge;
        if (anchor != 0.0f) {
            sum = 0.0f;
            for (uint column = 0u; column < count.width; ++column)
                sum += as_type<float>(_input[base + column]) - anchor;
        }
        float mean = as_type<float>(linea_norm_ordered_divide(as_type<uint>(sum), count.width));
        uint squared = 0u;
        for (uint column = 0u; column < count.width; ++column) {
            float centered = (as_type<float>(_input[base + column]) - anchor) - mean;
            uint term = as_type<uint>(centered * centered);
            if ((term & 0x7fffffffu) < 0x00800000u)
                term = linea_f32_mul(as_type<uint>(centered), as_type<uint>(centered));
            if (term == 0u) continue;
            if ((term & 0x7fffffffu) >= 0x00800000u &&
                ((squared & 0x7fffffffu) >= 0x00800000u || squared == 0u))
                squared = as_type<uint>(as_type<float>(squared) + as_type<float>(term));
            else
                squared = linea_f32_add(squared, term);
        }
        uint inverse_bits = linea_layer_inverse(linea_norm_ordered_divide(squared, count.width), 0u, count.scalar);
        right[row] = linea_f32_eq(inverse_bits, 0u) ? linea_layer_inverse(0u, 0u, count.scalar) : inverse_bits;
        float inverse = as_type<float>(inverse_bits);
        for (uint column = 0u; column < count.width; ++column)
            _output[base + column] = as_type<uint>(((as_type<float>(_input[base + column]) - anchor) - mean) * inverse);
        return;
    }
    uint anchor = 0u, scale = 0x3f800000u, mean = 0u, inverse = 0u;
    uint minimum = 0x7f800000u, maximum = 0xff800000u;
    for (uint column = 0u; column < count.width; ++column) {
        uint value = _input[base + column];
        if (linea_f32_ne(value, value) || linea_f32_lt(value, minimum)) minimum = value;
        maximum = linea_norm_maximum(maximum, value);
    }
    uint edge = linea_f32_gt(maximum, linea_f32_sub(0u, minimum)) ? maximum : minimum;
    scale = linea_norm_scale(edge);
    anchor = linea_f32_le(minimum, 0u) && linea_f32_ge(maximum, 0u) && scale == 0x3f800000u ? 0u : edge;
    uint total = 0u;
    for (uint column = 0u; column < count.width; ++column)
        total = linea_f32_add(total, linea_norm_offset(_input[base + column], anchor, scale));
    uint divisor = linea_u32_to_f32(count.width);
    mean = linea_f32_div(total, divisor);
    uint squared = 0u;
    for (uint column = 0u; column < count.width; ++column) {
        uint centered = linea_f32_sub(linea_norm_offset(_input[base + column], anchor, scale), mean);
        squared = linea_f32_add(squared, linea_f32_mul(centered, centered));
    }
    inverse = linea_layer_inverse(linea_f32_div(squared, divisor), anchor, count.scalar);
    right[row] = linea_f32_eq(inverse, 0u) ? linea_layer_inverse(0u, 0u, count.scalar) : linea_f32_div(inverse, scale);
    for (uint column = 0u; column < count.width; ++column) {
        uint centered = linea_f32_sub(linea_norm_offset(_input[base + column], anchor, scale), mean);
        _output[base + column] = linea_f32_mul(centered, inverse);
    }
}
