kernel void linea_compensated_sum(device const uint *_input [[buffer(0)]], device uint *_output [[buffer(1)]], constant LineaCompensatedShape &axis_parameters [[buffer(2)]], uint3 gl_NumWorkGroups [[threadgroups_per_grid]], uint3 gl_GlobalInvocationID [[thread_position_in_grid]]) {
    uint index = linea_dispatch_index(gl_GlobalInvocationID, 64u, gl_NumWorkGroups);
    if (index >= axis_parameters.outputs) return;
    uint terms = axis_parameters.extent & 0x3fffffffu;
    bool masked = (axis_parameters.extent & 0x40000000u) != 0u;
    uint stride = axis_parameters.stride;
    uint base = (index / stride) * (terms * stride) + index % stride;
    uint sum_bits = axis_parameters.initial;
    uint correction_bits = 0u;
    uint i = 0u;
    if (linea_compensated_admitted(sum_bits)) {
        float sum = as_type<float>(sum_bits);
        float correction = 0.0f;
        for (; i < terms; ++i) {
            uint bits = _input[base + i * stride];
            if (masked && bits == 0x80000000u) continue;
            if (!linea_compensated_admitted(bits) ||
                (as_type<uint>(sum) & 0x7fffffffu) > 0x76800000u ||
                (as_type<uint>(correction) & 0x7fffffffu) > 0x76800000u) break;
            float value = as_type<float>(bits) - correction;
            float next = sum + value;
            correction = (next - sum) - value;
            sum = next;
        }
        sum_bits = as_type<uint>(sum);
        correction_bits = as_type<uint>(correction);
    }
    // The native prefix preserves the sum and compensation bits; use the
    // original scalar callback for every subsequent term after refusal.
    for (; i < terms; ++i) {
        uint bits = _input[base + i * stride];
        if (masked && bits == 0x80000000u) continue;
        uint value = linea_native_entry(bits, correction_bits ^ 0x80000000u);
        uint next = linea_native_entry(sum_bits, value);
        correction_bits = linea_native_entry(linea_native_entry(next, sum_bits ^ 0x80000000u), value ^ 0x80000000u);
        sum_bits = next;
    }
    _output[index] = sum_bits;
}
