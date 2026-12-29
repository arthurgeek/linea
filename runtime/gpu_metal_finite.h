#ifndef LINEA_GPU_METAL_FINITE_H
#define LINEA_GPU_METAL_FINITE_H

/* The result is a Boolean failure encoded as +infinity. Inspect the
 * stored exponent bits directly, including all NaN payloads and signs.
 * Each workgroup emits one independent summary; the caller merges them
 * with the existing idempotent finite reduction. */
static const char linea_metal_finite_pair_source[] =
    "#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "struct Shape { uint count, groups, same; };\n"
    "kernel void linea_finite_pair(device const uint *left [[buffer(0)]],\n"
    "    device uint *output [[buffer(1)]], device const uint *right [[buffer(2)]],\n"
    "    constant Shape &shape [[buffer(3)]], uint group [[threadgroup_position_in_grid]],\n"
    "    uint lane [[thread_index_in_threadgroup]]) {\n"
    "    threadgroup atomic_uint bad;\n"
    "    if (lane == 0) atomic_store_explicit(&bad, 0u, memory_order_relaxed);\n"
    "    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    "    bool invalid = false;\n"
    "    for (uint i = group * 64u + lane; i < shape.count; i += shape.groups * 64u) {\n"
    "        invalid |= (left[i] & 0x7f800000u) == 0x7f800000u;\n"
    "        if (shape.same == 0u) invalid |= (right[i] & 0x7f800000u) == 0x7f800000u;\n"
    "    }\n"
    "    if (invalid) atomic_store_explicit(&bad, 0x7f800000u, memory_order_relaxed);\n"
    "    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
    "    if (lane == 0) output[group] = atomic_load_explicit(&bad, memory_order_relaxed);\n"
    "}\n";

/* The initial pair command writes one flag. Later contributions can
 * only set it; all workgroups leave an existing failure intact. */
static const char linea_metal_finite_accumulate_source[] =
    "#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "struct Shape { uint count, groups, same; };\n"
    "kernel void linea_finite_accumulate(device const uint *left [[buffer(0)]],\n"
    "    device atomic_uint *output [[buffer(1)]], device const uint *right [[buffer(2)]],\n"
    "    constant Shape &shape [[buffer(3)]], uint group [[threadgroup_position_in_grid]],\n"
    "    uint lane [[thread_index_in_threadgroup]]) {\n"
    "    bool invalid = false;\n"
    "    for (uint i = group * 64u + lane; i < shape.count; i += shape.groups * 64u) {\n"
    "        invalid |= (left[i] & 0x7f800000u) == 0x7f800000u;\n"
    "        if (shape.same == 0u) invalid |= (right[i] & 0x7f800000u) == 0x7f800000u;\n"
    "    }\n"
    "    if (invalid) atomic_fetch_or_explicit(output, 0x7f800000u, memory_order_relaxed);\n"
    "}\n";

#endif
