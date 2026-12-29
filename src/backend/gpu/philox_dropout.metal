kernel void linea_random_dropout_mask(device uint* _output [[buffer(0)]], constant PhiloxParameters& parameters [[buffer(1)]], uint3 position [[thread_position_in_grid]], uint3 groups [[threadgroups_per_grid]]) {
    const uint skip = parameters.position_low & 3u;
    const uint first_low = (parameters.position_low >> 2u) | (parameters.position_high << 30u);
    const uint first_high = parameters.position_high >> 2u;
    const uint blocks = (parameters.count >> 2u) + ((((parameters.count & 3u) + skip) + 3u) >> 2u);
    philox_output<true>(_output, parameters, first_low, first_high, skip, blocks, position, groups);
}
