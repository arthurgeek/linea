// Write n corrected gradients followed by rows gradient scales. Keeping the
// scale separately preserves the original (inverse * scale) * correction
// evaluation order, including when a large gradient required rescaling.
kernel void linea_layer_norm_backward(device const uint *_input [[buffer(0)]], device uint *_output [[buffer(1)]], device const uint *right [[buffer(2)]], constant LineaNormShape &count [[buffer(3)]], uint group [[threadgroup_position_in_grid]], uint simd [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    uint row = group * 2u + simd;
    if (row >= count.rows) return;
    uint base = row * count.width;
    uint size = count.rows * count.width;
    bool eligible = true;
    for (uint column = lane; column < count.width; column += 32u) {
        eligible = eligible && linea_norm_admitted(_input[base + column], 0x21800000u, 0x4f800000u) &&
            linea_norm_admitted(right[base + column], 0x21800000u, 0x4f800000u);
    }
    if (simd_all(eligible)) {
        float sum = 0.0f, weighted = 0.0f;
        for (uint column = lane; column < count.width; column += 32u) {
            float value = as_type<float>(_input[base + column]);
            sum += value;
            weighted += value * as_type<float>(right[base + column]);
        }
        float mean = simd_sum(sum) / float(count.width);
        float projection = simd_sum(weighted) / float(count.width);
        if (lane == 0u) _output[size + row] = 0x3f800000u;
        for (uint column = lane; column < count.width; column += 32u) {
            float centered = as_type<float>(_input[base + column]) - mean;
            _output[base + column] = as_type<uint>(centered - as_type<float>(right[base + column]) * projection);
        }
        return;
    }

    uint scale = 0x3f800000u, mean = 0u, projection = 0u;
    if (lane == 0u) {
        uint maximum = 0u;
        for (uint column = 0u; column < count.width; ++column)
            maximum = linea_norm_gradient_maximum(maximum, _input[base + column]);
        if (linea_f32_gt(maximum, count.scalar)) scale = linea_f32_div(maximum, count.scalar);
        uint sum = 0u, weighted = 0u;
        for (uint column = 0u; column < count.width; ++column) {
            uint value = linea_f32_div(_input[base + column], scale);
            sum = linea_f32_add(sum, value);
            weighted = linea_f32_add(weighted, linea_f32_mul(value, right[base + column]));
        }
        uint divisor = linea_u32_to_f32(count.width);
        mean = linea_f32_div(sum, divisor);
        projection = linea_f32_div(weighted, divisor);
        _output[size + row] = scale;
    }
    scale = simd_broadcast_first(scale);
    mean = simd_broadcast_first(mean);
    projection = simd_broadcast_first(projection);
    for (uint column = lane; column < count.width; column += 32u) {
        uint centered = linea_f32_sub(linea_f32_div(_input[base + column], scale), mean);
        _output[base + column] = linea_f32_sub(centered, linea_f32_mul(right[base + column], projection));
    }
}
