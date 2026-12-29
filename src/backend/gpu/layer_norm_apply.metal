// In both numerical branches, restore the row factor before multiplying the
// corrected derivative. The software helper preserves subnormal products.
kernel void linea_layer_norm_apply(device const uint *_input [[buffer(0)]], device uint *_output [[buffer(1)]], device const uint *right [[buffer(2)]], constant LineaNormShape &count [[buffer(3)]], uint group [[threadgroup_position_in_grid]], uint simd [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    uint row = group * 2u + simd;
    if (row >= count.rows) return;
    uint base = row * count.width;
    uint size = count.rows * count.width;
    uint factor = 0u;
    if (lane == 0u) factor = linea_f32_mul(right[row], _input[size + row]);
    factor = simd_broadcast_first(factor);
    for (uint column = lane; column < count.width; column += 32u)
        _output[base + column] = linea_f32_mul(_input[base + column], factor);
}
