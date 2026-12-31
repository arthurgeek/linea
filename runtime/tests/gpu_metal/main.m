// Independent hardware qualification of the native provider, including the
// zero indirect grid used when Vulkan's numerical classifier rejects a job.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "gpu_metal.h"
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static float from_bits(uint32_t bits) { float value; memcpy(&value, &bits, sizeof(value)); return value; }
static uint32_t bits(float value) { uint32_t word; memcpy(&word, &value, sizeof(word)); return word; }

enum { rows = 64, inner = 32, columns = 64, cells = rows * columns };

static int submit(struct linea_metal_device *provider, id<MTLSharedEvent> event,
                  id<MTLBuffer> left, id<MTLBuffer> right, id<MTLBuffer> output,
                  id<MTLBuffer> arguments, const uint32_t dimensions[5], uint64_t *timeline) {
    const uint64_t one = *timeline + 1, two = one + 1;
    int named = 0;
    struct linea_metal_command *command = linea_metal_matrix_prepare(provider,
        (__bridge void *)left, 0, (__bridge void *)right, 0, (__bridge void *)output, 0,
        (__bridge void *)arguments, 0, dimensions, one, two, "linea-submit-1-2-3", &named);
    if (!command) return 0;
    event.signaledValue = one;
    linea_metal_command_commit(command);
    const int completed = linea_metal_command_wait(command);
    linea_metal_command_drop(command);
    *timeline = two;
    return completed && named && event.signaledValue == two;
}

// A native-only queue, generated-kernel ABI, and two resident commands.
// The fixture uses integer arithmetic with an independent exact oracle.
static int native_queue_fixture(void) {
    int failure;
    struct linea_metal_device *device = linea_metal_open_default(&failure);
    if (!device) return 0;
    id<MTLDevice> expected_device = MTLCreateSystemDefaultDevice();
    char actual_name[256];
    if (!expected_device || linea_metal_device_identity(device, actual_name, sizeof(actual_name)) != expected_device.registryID ||
            strcmp(actual_name, expected_device.name.UTF8String)) {
        linea_metal_close(device);
        return 0;
    }
    const char source[] =
        "#include <metal_stdlib>\n"
        "using namespace metal;\n"
        "kernel void add_words(device const uint *a [[buffer(0)]], "
        "device uint *b [[buffer(1)]], constant uint2 &args [[buffer(2)]], "
        "uint i [[thread_position_in_grid]]) { if (i < args.x) b[i] = a[i] + args.y; }\n";
    uint32_t input[] = { 8, 10, 20, 30, 40, 50 }, actual[6] = {0};
    const uint64_t bytes = sizeof(input);
    void *a = linea_metal_buffer_new(device, bytes);
    void *b = linea_metal_buffer_new(device, bytes);
    void *c = linea_metal_buffer_new(device, bytes);
    void *pipeline = linea_metal_pipeline_new(device, source, sizeof(source) - 1, "add_words", &failure);
    struct linea_metal_command *first = NULL, *second = NULL, *rejected = NULL;
    int ok = 0;
    if (!a || !b || !c || !pipeline) goto done;
    void *oversized = linea_metal_buffer_new(device, UINT64_MAX);
    void *missing = linea_metal_pipeline_new(device, source, sizeof(source) - 1, "missing_entry", &failure);
    if (oversized || missing) {
        linea_metal_native_object_drop(device, oversized);
        linea_metal_native_object_drop(device, missing);
        goto done;
    }
    const uint32_t groups[] = {1, 1, 1}, push[] = {5, 7};
    struct linea_metal_binding bindings[] = {{a, 4, bytes - 4, 0}, {b, 4, bytes - 4, 1}};
    if (!linea_metal_buffer_write(device, a, 0, input, bytes) ||
        !linea_metal_buffer_write(device, b, 0, input, sizeof(uint32_t)) ||
        !linea_metal_buffer_write(device, c, 0, input, sizeof(uint32_t)) ||
        linea_metal_buffer_write(device, a, bytes - 1, input, 4) ||
        linea_metal_buffer_read(device, a, bytes, actual, 4)) goto done;
    // Duplicate indices, a push collision, an out-of-range extent and a
    // zero workgroup must fail before encoding.
    bindings[1].index = 0;
    rejected = linea_metal_dispatch_prepare(device, pipeline, bindings, 2, push, sizeof(push), 2, groups, 32, NULL);
    if (rejected) goto done;
    bindings[1].index = 1;
    rejected = linea_metal_dispatch_prepare(device, pipeline, bindings, 2, push, sizeof(push), 1, groups, 32, NULL);
    if (rejected) goto done;
    bindings[1].bytes = bytes;
    rejected = linea_metal_dispatch_prepare(device, pipeline, bindings, 2, push, sizeof(push), 2, groups, 32, NULL);
    if (rejected) goto done;
    bindings[1].bytes = bytes - 4;
    rejected = linea_metal_dispatch_prepare(device, pipeline, bindings, 2, push, sizeof(push), 2, groups, 0, NULL);
    if (rejected) goto done;
    first = linea_metal_dispatch_prepare(device, pipeline, bindings, 2, push, sizeof(push), 2, groups, 32, "linea-native-add-first");
    if (!first || linea_metal_command_wait(first)) goto done;
    bindings[0].buffer = b;
    bindings[1].buffer = c;
    second = linea_metal_dispatch_prepare(device, pipeline, bindings, 2, push, sizeof(push), 2, groups, 32, "linea-native-add-second");
    if (!second) goto done;
    linea_metal_command_commit(first);
    linea_metal_command_commit(second);
    if (!linea_metal_command_wait(second) || !linea_metal_command_wait(first)) goto done;
    if (!linea_metal_buffer_read(device, c, 0, actual, bytes) || actual[0] != input[0]) goto done;
    for (size_t i = 1; i < sizeof(input) / sizeof(*input); ++i)
        if (actual[i] != input[i] + 14) goto done;
    uint64_t start, end;
    linea_metal_command_times(second, &start, &end);
    printf("native_queue_fixture=passed,commands=2,bytes=%llu,device_interval_ns=%llu\n",
        (unsigned long long)bytes, (unsigned long long)(end - start));
    ok = 1;
done:
    linea_metal_command_drop(rejected);
    linea_metal_command_drop(second);
    linea_metal_command_drop(first);
    linea_metal_native_object_drop(device, pipeline);
    linea_metal_native_object_drop(device, c);
    linea_metal_native_object_drop(device, b);
    linea_metal_native_object_drop(device, a);
    linea_metal_close(device);
    return ok;
}

// The standalone queue can also encode reusable MPS matrix plans. These
// odd, independent planes exercise physical strides and right transposes.
static int native_mps_fixture(void) {
    int failure;
    struct linea_metal_device *device = linea_metal_open_default(&failure);
    if (!device) return 0;
    if (!linea_metal_enable_mps(device)) { linea_metal_close(device); return 0; }
    enum { planes = 2, m = 3, k = 4, n = 5 };
    float a[planes * m * k], b[planes * n * k], c[planes * m * n];
    for (unsigned i = 0; i < sizeof(a) / sizeof(*a); ++i) a[i] = (float)((int)(i % 7) - 3) * 0.25f;
    for (unsigned i = 0; i < sizeof(b) / sizeof(*b); ++i) b[i] = (float)((int)(i % 9) - 4) * 0.5f;
    void *left = linea_metal_buffer_new(device, sizeof(a) + 16);
    void *right = linea_metal_buffer_new(device, sizeof(b));
    void *output = linea_metal_buffer_new(device, sizeof(c) + 16);
    struct linea_metal_mps_plan *plan = linea_metal_mps_plan_new(device, planes, m, k, n, 0, 1, &failure);
    struct linea_metal_command *first = NULL, *second = NULL, *rejected = NULL;
    int ok = 0;
    if (!left || !right || !output || !plan) goto done;
    struct linea_metal_mps_plan *bad = linea_metal_mps_plan_new(device, 0, m, k, n, 0, 1, &failure);
    if (bad) { linea_metal_mps_plan_drop(bad); goto done; }
    if (!linea_metal_buffer_write(device, left, 16, a, sizeof(a)) ||
        !linea_metal_buffer_write(device, right, 0, b, sizeof(b))) goto done;
    rejected = linea_metal_mps_prepare(plan, left, 17, right, 0, output, 16, NULL);
    if (rejected) goto done;
    rejected = linea_metal_mps_prepare(plan, left, 16, right, 0, right, 0, NULL);
    if (rejected) goto done;
    first = linea_metal_mps_prepare(plan, left, 16, right, 0, output, 16, "linea-native-mps-first");
    second = linea_metal_mps_prepare(plan, left, 16, right, 0, output, 16, "linea-native-mps-reuse");
    if (!first || !second) goto done;
    linea_metal_command_commit(first);
    linea_metal_command_commit(second);
    // The encoded commands independently retain their plan resources.
    linea_metal_mps_plan_drop(plan);
    plan = NULL;
    if (!linea_metal_command_wait(second) || !linea_metal_command_wait(first) ||
        !linea_metal_buffer_read(device, output, 16, c, sizeof(c))) goto done;
    for (unsigned p = 0; p < planes; ++p) for (unsigned r = 0; r < m; ++r) for (unsigned j = 0; j < n; ++j) {
        float expected = 0.0f;
        for (unsigned q = 0; q < k; ++q) expected += a[(p*m+r)*k+q] * b[(p*n+j)*k+q];
        if (c[(p*m+r)*n+j] != expected) goto done;
    }
    linea_metal_command_drop(first); first = NULL;
    linea_metal_command_drop(second); second = NULL;
    // A single term isolates operand precision from contraction association.
    // Normal minimum and maximum admitted operands produce normal results.
    plan = linea_metal_mps_plan_new(device, 1, 1, 1, 4, 0, 0, &failure);
    if (!plan) goto done;
    const uint32_t left_bits[] = {0x3f800001u, 0x00800000u, 0x53800000u};
    const float right_values[] = {1.0f, -1.0f, 0x1p40f, -0x1p39f};
    if (!linea_metal_buffer_write(device, right, 0, right_values, sizeof(right_values))) goto done;
    for (unsigned i = 0; i < sizeof(left_bits) / sizeof(*left_bits); ++i) {
        const float value = from_bits(left_bits[i]);
        if (!linea_metal_buffer_write(device, left, 16, &value, sizeof(value))) goto done;
        first = linea_metal_mps_prepare(plan, left, 16, right, 0, output, 16, "linea-native-mps-precision");
        if (!first) goto done;
        linea_metal_command_commit(first);
        if (!linea_metal_command_wait(first) || !linea_metal_buffer_read(device, output, 16, c, sizeof(right_values))) goto done;
        for (unsigned j = 0; j < 4; ++j) if (bits(c[j]) != bits(value * right_values[j])) goto done;
        linea_metal_command_drop(first); first = NULL;
    }
    printf("native_mps_plan=passed,planes=%u,rows=%u,inner=%u,columns=%u,commands=2,precision_probes=12\n", planes, m, k, n);
    ok = 1;
done:
    linea_metal_command_drop(rejected);
    linea_metal_command_drop(second);
    linea_metal_command_drop(first);
    linea_metal_mps_plan_drop(plan);
    linea_metal_native_object_drop(device, output);
    linea_metal_native_object_drop(device, right);
    linea_metal_native_object_drop(device, left);
    linea_metal_close(device);
    return ok;
}

int main(void) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) return 77;
        if (!native_queue_fixture() || !native_mps_fixture()) return 1;
        id<MTLSharedEvent> event = [device newSharedEvent];
        if (!event) return 77;
        int failure;
        struct linea_metal_device *provider = linea_metal_open((__bridge void *)device, (__bridge void *)event, &failure);
        if (!provider) return failure == -ENODEV ? 77 : 1;
        id<MTLBuffer> left = [device newBufferWithLength:2 * rows * inner * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> right = [device newBufferWithLength:2 * inner * columns * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> output = [device newBufferWithLength:2 * cells * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> arguments = [device newBufferWithLength:3 * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        if (!left || !right || !output || !arguments) { linea_metal_close(provider); return 1; }
        uint32_t *grid = arguments.contents;
        float *a = left.contents, *b = right.contents, *c = output.contents;
        uint32_t dimensions[5] = { cells, rows, inner, columns, 0 };
        uint64_t timeline = 0;
        int result = 1;
        memset(a, 0, left.length); memset(b, 0, right.length);
        // A single product in each dot exposes reduced operand precision.
        // Low mantissa bits, signs and the admitted exponent extremes vary.
        for (unsigned narrow_side = 0; narrow_side < 2; ++narrow_side) {
            for (unsigned r = 0; r < rows; ++r) {
                const uint32_t exponent = narrow_side == 0 ? 1 + r * 165 / (rows - 1) : 127 + r * 39 / (rows - 1);
                a[r * inner] = from_bits(((r & 1u) << 31) | (exponent << 23) | (1u + 17u * r));
            }
            for (unsigned col = 0; col < columns; ++col) {
                const uint32_t exponent = narrow_side == 1 ? 1 + col * 165 / (columns - 1) : 127 + col * 39 / (columns - 1);
                b[col] = from_bits(((col & 1u) << 31) | (exponent << 23) | (3u + 29u * col));
            }
            grid[0] = 1; grid[1] = 1; grid[2] = 1;
            if (!submit(provider, event, left, right, output, arguments, dimensions, &timeline)) goto done;
            for (unsigned r = 0; r < rows; ++r) for (unsigned col = 0; col < columns; ++col) {
                const float expected = (float)((double)a[r * inner] * (double)b[col]);
                if (bits(c[r * columns + col]) != bits(expected)) {
                    fprintf(stderr, "full precision product mismatch side=%u r=%u c=%u expected=%08x got=%08x\n", narrow_side, r, col, bits(expected), bits(c[r * columns + col]));
                    goto done;
                }
            }
        }
        // Opposing terms at the lower admissible lattice, including the
        // cancellation case that distinguishes fused and two-round arithmetic.
        for (unsigned fixture = 0; fixture < 2; ++fixture) {
            const float unit = fixture == 0 ? 1.0f : from_bits(0x2c000000);
            const float above = unit * from_bits(0x3f800001);
            const float below = unit * from_bits(0x3f7ffffe);
            const float exact = fixture == 0 ? from_bits(0xa8800000) : from_bits(0x81800000);
            memset(a, 0, left.length); memset(b, 0, right.length);
            for (unsigned r = 0; r < rows; ++r) { a[r * inner] = -unit; a[r * inner + 1] = above; }
            for (unsigned col = 0; col < columns; ++col) { b[col] = unit; b[columns + col] = below; }
            if (!submit(provider, event, left, right, output, arguments, dimensions, &timeline)) goto done;
            for (unsigned i = 0; i < cells; ++i) if (c[i] != 0.0f && c[i] != exact) {
                fprintf(stderr, "cancellation fixture %u: expected zero or %08x, got %08x\n", fixture, bits(exact), bits(c[i]));
                goto done;
            }
        }
        // Normal input operands down to 2^-126 are retained even on a
        // device that flushes underflowing intermediate products. A large
        // partner makes their single product exactly normal (2^-86).
        memset(a, 0, left.length); memset(b, 0, right.length);
        for (unsigned r = 0; r < rows; ++r) a[r * inner] = from_bits(0x00800000);
        for (unsigned col = 0; col < columns; ++col) b[col] = from_bits(0x53800000);
        if (!submit(provider, event, left, right, output, arguments, dimensions, &timeline)) goto done;
        for (unsigned i = 0; i < cells; ++i) if (bits(c[i]) != 0x14800000) goto done;

        // Every nonzero operand is normal, but products underflow to the
        // subnormal range. Qualify the absolute underflow allowance against
        // the exact real products using an independent binary64 oracle.
        for (unsigned r = 0; r < rows; ++r) a[r * inner] = from_bits(0x1c800000);
        for (unsigned col = 0; col < columns; ++col) b[col] = from_bits(0x1c800000);
        if (!submit(provider, event, left, right, output, arguments, dimensions, &timeline)) goto done;
        const double normal_floor = (double)from_bits(0x00800000);
        const double exact_underflow = (double)a[0] * (double)b[0];
        const double allowance = (2.0 * inner * exact_underflow / 16777216.0 +
            6.0 * inner * normal_floor) / (1.0 - 2.0 * inner / 16777216.0);
        for (unsigned i = 0; i < cells; ++i) {
            const double absolute = (double)c[i] - exact_underflow;
            if (!(absolute <= allowance && absolute >= -allowance)) goto done;
        }
        // The other end of the admitted exponent interval cannot overflow.
        for (unsigned i = 0; i < rows * inner; ++i) a[i] = from_bits(0x53800000);
        for (unsigned i = 0; i < inner * columns; ++i) b[i] = from_bits(0x53800000);
        if (!submit(provider, event, left, right, output, arguments, dimensions, &timeline)) goto done;
        for (unsigned i = 0; i < cells; ++i) if (bits(c[i]) != 0x6a000000) goto done;

        // Independent Float64 reference for the declared finite-dot error
        // bound, using non-exact and mixed-sign input mantissas.
        for (unsigned i = 0; i < rows * inner; ++i) a[i] = from_bits(((i % 3u == 0) ? 0x80000000u : 0) | ((115u + i % 25u) << 23) | ((i * 7919u) & 0x7fffffu));
        for (unsigned i = 0; i < inner * columns; ++i) b[i] = from_bits(((i % 5u == 0) ? 0x80000000u : 0) | ((115u + i % 24u) << 23) | ((i * 3571u) & 0x7fffffu));
        if (!submit(provider, event, left, right, output, arguments, dimensions, &timeline)) goto done;
        const double gamma = (2.0 * inner / 16777216.0) / (1.0 - 2.0 * inner / 16777216.0);
        for (unsigned r = 0; r < rows; ++r) for (unsigned col = 0; col < columns; ++col) {
            double reference = 0.0, magnitude = 0.0;
            for (unsigned k = 0; k < inner; ++k) {
                const double product = (double)a[r * inner + k] * (double)b[k * columns + col];
                reference += product;
                magnitude += product < 0.0 ? -product : product;
            }
            const double difference = (double)c[r * columns + col] - reference;
            const double absolute = difference < 0.0 ? -difference : difference;
            if (!(absolute <= gamma * magnitude)) goto done;
        }
        // A rejected classifier's zero grid must leave every word alone.
        memset(c, 0x5a, output.length);
        grid[0] = 0;
        if (!submit(provider, event, left, right, output, arguments, dimensions, &timeline)) goto done;
        for (unsigned i = 0; i < 2 * cells; ++i) if (bits(c[i]) != 0x5a5a5a5a) goto done;
        // Two independent planes with right matrices stored transposed.
        // Every result is exactly representable and the planes must not mix.
        memset(a, 0, left.length); memset(b, 0, right.length);
        for (unsigned r = 0; r < rows; ++r) {
            a[r * inner] = (float)(r + 1);
            a[rows * inner + r * inner] = -(float)(r + 1);
        }
        for (unsigned col = 0; col < columns; ++col) {
            b[col * inner] = (float)(col + 1);
            b[columns * inner + col * inner] = 2.0f;
        }
        dimensions[0] = 2 * cells; dimensions[4] = 1; grid[0] = 2;
        if (!submit(provider, event, left, right, output, arguments, dimensions, &timeline)) goto done;
        for (unsigned r = 0; r < rows; ++r) for (unsigned col = 0; col < columns; ++col) {
            if (c[r * columns + col] != (float)((r + 1) * (col + 1)) ||
                c[cells + r * columns + col] != -2.0f * (float)(r + 1)) goto done;
        }
        printf("native_matrix_full_precision=%u,zero_grid=%u,transposed_planes=%u,timeline=%llu\n", 2 * cells, 2 * cells, 2 * cells, (unsigned long long)timeline);
        result = 0;
    done:
        linea_metal_close(provider);
        return result;
    }
}
