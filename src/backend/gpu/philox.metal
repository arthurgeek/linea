#include <metal_stdlib>
using namespace metal;

struct PhiloxParameters {
    uint count;
    uint seed_low;
    uint seed_high;
    uint stream;
    uint position_low;
    uint position_high;
    uint argument_low;
    uint argument_high;
};

// Each lane carries the same 32-bit counter and key words as GPU random MLIR.
static inline uint4 philox_words(uint block_low, uint block_high, uint stream,
                                 uint seed_low, uint seed_high) {
    uint4 state(block_low, block_high, stream, 0u);
    #pragma clang loop unroll(full)
    for (uint round = 0; round < 10; ++round) {
        const uint low0 = state.x * 0xd2511f53u;
        const uint high0 = mulhi(state.x, 0xd2511f53u);
        const uint low1 = state.z * 0xcd9e8d57u;
        const uint high1 = mulhi(state.z, 0xcd9e8d57u);
        state = uint4(high1 ^ state.y ^ seed_low, low1,
                      high0 ^ state.w ^ seed_high, low0);
        seed_low += 0x9e3779b9u;
        seed_high += 0xbb67ae85u;
    }
    return state;
}

template <bool dropout>
static inline void philox_output(device uint* output, constant PhiloxParameters& parameters,
                                 uint block_low, uint block_high, uint skip, uint blocks,
                                 uint3 position, uint3 groups) {
    const uint block = position.y * (groups.x * 64u) + position.x;
    if (block >= blocks) return;
    const uint low = block_low + block;
    const uint4 words = philox_words(low, block_high + uint(low < block_low),
                                     parameters.stream, parameters.seed_low, parameters.seed_high);
    const uint first = block == 0u ? skip : 0u;
    const uint base = block * 4u - skip;
    const uint available = min(parameters.count - (base + first), 4u - first);
    for (uint lane = first; lane < first + available; ++lane) {
        const uint upper = words[lane] >> 8u;
        output[base + lane] = dropout
            ? (upper < parameters.argument_low ? 0u : parameters.argument_high)
            : as_type<uint>(float(upper) * 0x1p-24f);
    }
}
