kernel void linea_ordered_sum(device const uint *_input [[buffer(0)]], device uint *_output [[buffer(1)]], constant LineaCompensatedShape &axis_parameters [[buffer(2)]], uint3 gl_NumWorkGroups [[threadgroups_per_grid]], uint3 gl_GlobalInvocationID [[thread_position_in_grid]]) {
    uint index = linea_dispatch_index(gl_GlobalInvocationID, 64u, gl_NumWorkGroups);
    if (index >= axis_parameters.outputs) return;
    uint terms = axis_parameters.extent;
    uint stride = axis_parameters.stride;
    uint base = (index / stride) * (terms * stride) + index % stride;
    uint sum_bits = axis_parameters.initial;
    uint i = 0u;
    if (linea_compensated_admitted(sum_bits)) {
        float sum = as_type<float>(sum_bits);
        // Schedule four independent strided loads before advancing the
        // ordered accumulator. A refused group leaves its first term
        // untouched for the original callback, with no partial publication.
        for (; terms - i >= 4u; i += 4u) {
            uint at = base + i * stride;
            uint4 bits = uint4(_input[at], _input[at + stride],
                _input[at + 2u * stride], _input[at + 3u * stride]);
            bool eligible = linea_compensated_admitted(bits.x) &
                linea_compensated_admitted(bits.y) &
                linea_compensated_admitted(bits.z) &
                linea_compensated_admitted(bits.w);
            if (!eligible || (as_type<uint>(sum) & 0x7fffffffu) > 0x76800000u) break;
            // Every addition keeps its original Float32 rounding point.
            sum = sum + as_type<float>(bits.x);
            sum = sum + as_type<float>(bits.y);
            sum = sum + as_type<float>(bits.z);
            sum = sum + as_type<float>(bits.w);
        }
        // Only a short final group takes this loop. A rejected full group
        // instead continues directly through the original scalar callback.
        if (terms - i < 4u) {
            for (; i < terms; ++i) {
                uint bits = _input[base + i * stride];
                if (!linea_compensated_admitted(bits) ||
                    (as_type<uint>(sum) & 0x7fffffffu) > 0x76800000u) break;
                sum = sum + as_type<float>(bits);
            }
        }
        sum_bits = as_type<uint>(sum);
    }
    // Continue from the original rounded prefix at the first refused term.
    for (; i < terms; ++i) {
        sum_bits = linea_native_entry(sum_bits, _input[base + i * stride]);
    }
    _output[index] = sum_bits;
}
