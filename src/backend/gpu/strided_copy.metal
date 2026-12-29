#include <metal_stdlib>
using namespace metal;

// Axes are supplied from the innermost to outermost. Each first-axis
// coordinate denotes a group of four elements. The host validates alignment,
// bounds, and the exact floor(2^32 / extent) multiplier for extent > 1.
struct Axis {
    uint extent;
    uint stride;
    uint reciprocal;
};
struct CopyParams {
    uint groups;
    uint rank;
    uint element_stride;
    uint first;
};

kernel void linea_copy_four(device const uint *input [[buffer(0)]],
                            device uint4 *output [[buffer(1)]],
                            device const Axis *axes [[buffer(2)]],
                            constant CopyParams &params [[buffer(3)]],
                            uint3 id [[thread_position_in_grid]],
                            uint3 grid [[threadgroups_per_grid]]) {
    uint word = id.x + id.y * grid.x * 64u;
    if (word >= params.groups) return;
    uint remaining = word;
    uint source = params.first;
    for (uint i = 0; i + 1 < params.rank; ++i) {
        Axis a = axes[i];
        uint quotient = a.extent == 1u ? remaining : mulhi(remaining, a.reciprocal);
        uint coordinate = remaining - quotient * a.extent;
        if (coordinate >= a.extent) {
            coordinate -= a.extent;
            ++quotient;
        }
        source += coordinate * a.stride;
        remaining = quotient;
    }
    source += remaining * axes[params.rank - 1].stride;
    uint s = params.element_stride;
    if (s == 1 && (source & 3u) == 0u)
        output[word] = reinterpret_cast<device const uint4 *>(input)[source / 4u];
    else
        output[word] = uint4(input[source], input[source + s], input[source + 2*s], input[source + 3*s]);
}

// Exact row-major two-dimensional transpose. The +1 column avoids bank
// conflicts when the same tile is read along its other dimension.
struct TransposeParams { uint rows, columns, first, unused; };
kernel void linea_transpose_tile(device const uint *input [[buffer(0)]],
                                 device uint *output [[buffer(1)]],
                                 constant TransposeParams &params [[buffer(3)]],
                                 uint lane [[thread_index_in_threadgroup]],
                                 uint3 group [[threadgroup_position_in_grid]]) {
    threadgroup uint tile[32][33];
    uint x = lane % 32u;
    uint y = lane / 32u;
    uint col = group.x * 32u + x;
    for (uint j = y; j < 32u; j += 2u) {
        uint row = group.y * 32u + j;
        if (col < params.columns && row < params.rows)
            tile[j][x] = input[params.first + row * params.columns + col];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint out_col = group.y * 32u + x;
    for (uint j = y; j < 32u; j += 2u) {
        uint out_row = group.x * 32u + j;
        if (out_col < params.rows && out_row < params.columns)
            output[out_row * params.rows + out_col] = tile[x][j];
    }
}
