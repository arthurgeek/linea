// One SIMD group computes one dot product. The runtime admits one left
// row per batch, and the right matrix is already stored by output column.
struct RowProduct { uint count; uint rows; uint inner; uint columns; };

static inline bool linea_row_admitted(uint word) {
    uint magnitude = word & 0x7fffffffu;
    return magnitude == 0u || (magnitude >= LINEA_ADMISSION_MIN && magnitude <= LINEA_ADMISSION_MAX);
}

kernel void linea_matmul_rows(device const uint *_input [[buffer(0)]], device uint *_output [[buffer(1)]], device const uint *right [[buffer(2)]], constant RowProduct &count [[buffer(3)]], uint group [[threadgroup_position_in_grid]], uint simd [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    uint output = group * 2u + simd;
    if (output >= count.count) return;
    uint a = (output / count.columns) * count.inner;
    uint b = output * count.inner;
    bool admitted = true;
    float partial = 0.0f;
    for (uint k = lane; k < count.inner; k += 32u) {
        uint x = _input[a + k];
        uint y = right[b + k];
        admitted = admitted && linea_row_admitted(x) && linea_row_admitted(y);
        partial = fma(as_type<float>(x), as_type<float>(y), partial);
    }
    // A disallowed operand invalidates the entire dot. Recompute from
    // the original words with the same software helpers as strict matmul.
    if (simd_all(admitted)) {
        float sum = simd_sum(partial);
        if (lane == 0u) _output[output] = as_type<uint>(sum);
    } else if (lane == 0u) {
        uint sum = 0u;
        for (uint k = 0; k < count.inner; ++k) {
            sum = linea_f32_add(sum, linea_f32_mul(_input[a + k], right[b + k]));
        }
        _output[output] = sum;
    }
}
