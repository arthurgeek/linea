// Independent hardware qualification of generated queues, MPS plans
// and the timeline that retires a rejected interop product.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "gpu_metal.h"
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static float from_bits(uint32_t bits) { float value; memcpy(&value, &bits, sizeof(value)); return value; }
static uint32_t bits(float value) { uint32_t word; memcpy(&word, &value, sizeof(word)); return word; }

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

static int timeline_fixture(struct linea_metal_device *provider, id<MTLSharedEvent> event) {
    if (!linea_metal_enable_mps(provider)) return 0;
    int failure, ok = 0;
    struct linea_metal_mps_plan *plan = linea_metal_mps_plan_new(provider, 1, 1, 1, 1, 0, 0, &failure);
    void *left = linea_metal_buffer_new(provider, sizeof(float));
    void *right = linea_metal_buffer_new(provider, sizeof(float));
    void *output = linea_metal_buffer_new(provider, sizeof(float));
    struct linea_metal_command *rejected = NULL, *admitted = NULL;
    const float a = 2.0f, b = 3.0f, sentinel = -1.0f;
    float result;
    if (!plan || !left || !right || !output ||
        !linea_metal_buffer_write(provider, left, 0, &a, sizeof(a)) ||
        !linea_metal_buffer_write(provider, right, 0, &b, sizeof(b)) ||
        !linea_metal_buffer_write(provider, output, 0, &sentinel, sizeof(sentinel))) goto done;
    const uint64_t initial = event.signaledValue;
    rejected = linea_metal_mps_prepare_timeline(plan, left, 0, right, 0, output, 0,
        initial + 1, initial + 2, "linea-rejection", NULL, &failure);
    admitted = linea_metal_mps_prepare_timeline(plan, left, 0, right, 0, output, 0,
        initial + 3, initial + 4, "linea-admission", NULL, &failure);
    if (!rejected || !admitted) goto done;
    // The deferred encoding must survive eviction of the cached plan.
    linea_metal_mps_plan_drop(plan);
    plan = NULL;
    event.signaledValue = initial + 1;
    linea_metal_mps_commit_timeline(rejected, 0);
    if (!linea_metal_command_wait(rejected) || event.signaledValue != initial + 2 ||
        !linea_metal_buffer_read(provider, output, 0, &result, sizeof(result)) || result != sentinel) goto done;
    event.signaledValue = initial + 3;
    linea_metal_mps_commit_timeline(admitted, 1);
    ok = linea_metal_command_wait(admitted) && event.signaledValue == initial + 4 &&
        linea_metal_buffer_read(provider, output, 0, &result, sizeof(result)) && result == 6.0f;
done:
    linea_metal_command_drop(rejected);
    linea_metal_command_drop(admitted);
    linea_metal_mps_plan_drop(plan);
    linea_metal_native_object_drop(provider, output);
    linea_metal_native_object_drop(provider, right);
    linea_metal_native_object_drop(provider, left);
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
        const int completed = timeline_fixture(provider, event);
        linea_metal_close(provider);
        return completed ? 0 : 1;
    }
}
