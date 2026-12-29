#include <metal_stdlib>
#include <metal_atomic>
using namespace metal;

static inline bool rejected(uint word) {
    uint magnitude = word & 0x7fffffffu;
    return magnitude != 0 && (magnitude < LINEA_ADMISSION_MIN || magnitude > LINEA_ADMISSION_MAX);
}

static inline bool rejected4(device const uint *words, uint count, ulong first) {
    if (first >= count) return false;
    if (ulong(count) - first >= 4) {
        uint4 magnitude = reinterpret_cast<device const uint4 *>(words)[first / 4] & 0x7fffffffu;
        return any((magnitude != 0u) & ((magnitude < LINEA_ADMISSION_MIN) | (magnitude > LINEA_ADMISSION_MAX)));
    }
    bool bad = false;
    for (ulong i = first; i < count; ++i) bad |= rejected(words[i]);
    return bad;
}

kernel void linea_matmul_classify_accelerated(device const uint *_input [[buffer(0)]], device uint *_output [[buffer(1)]], device const uint *right [[buffer(2)]], constant uint2 &count [[buffer(3)]], uint3 groups [[threadgroups_per_grid]], uint3 id [[thread_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
    ulong first = (ulong(id.y) * groups.x * 64 + id.x) * 4;
    bool bad = rejected4(_input, count.x, first) | rejected4(right, count.y, first);
    if (simd_any(bad) && lane == 0) {
        atomic_exchange_explicit(reinterpret_cast<device atomic_uint *>(_output), 0u, memory_order_relaxed);
        atomic_exchange_explicit(reinterpret_cast<device atomic_uint *>(_output + 3), _output[6], memory_order_relaxed);
    }
}
