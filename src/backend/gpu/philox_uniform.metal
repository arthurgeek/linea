kernel void linea_random_uniform(device uint* _output [[buffer(0)]], constant PhiloxParameters& parameters [[buffer(1)]], uint3 position [[thread_position_in_grid]], uint3 groups [[threadgroups_per_grid]]) {
    philox_output<false>(_output, parameters, parameters.position_low, parameters.position_high,
                         parameters.argument_low, parameters.argument_high, position, groups);
}
