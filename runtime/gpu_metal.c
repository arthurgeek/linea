#include "gpu_metal.h"

#include <stddef.h>
#include <errno.h>
#include <stdlib.h>

#if defined(__APPLE__)
#include "gpu_metal_shader.h"
#include <dlfcn.h>
#include <string.h>
#include <stdio.h>

/* The Objective-C runtime is loaded dynamically alongside the Vulkan loader.
 * Metal is optional and a missing framework must leave Vulkan usable. The
 * typed message signatures below are the Apple 64-bit Objective-C ABI. */
typedef void *metal_object;
typedef void *metal_selector;
struct metal_size { unsigned long width, height, depth; };

struct metal_api {
    metal_object (*get_class)(const char *);
    metal_selector (*selector)(const char *);
    void *(*pool_push)(void);
    void (*pool_pop)(void *);
    metal_object (*object)(metal_object, metal_selector);
    metal_object (*new_buffer)(metal_object, metal_selector, unsigned long, unsigned long);
    metal_object (*string)(metal_object, metal_selector, const void *, unsigned long, unsigned long);
    metal_object (*object_arg)(metal_object, metal_selector, metal_object);
    metal_object (*pipeline)(metal_object, metal_selector, metal_object, metal_object *);
    metal_object (*library)(metal_object, metal_selector, metal_object, metal_object, metal_object *);
    unsigned long (*number)(metal_object, metal_selector);
    signed char (*supports_family)(metal_object, metal_selector, long);
    double (*seconds)(metal_object, metal_selector);
    void (*action)(metal_object, metal_selector);
    void (*set_object)(metal_object, metal_selector, metal_object);
    void (*set_bool)(metal_object, metal_selector, signed char);
    void (*set_number)(metal_object, metal_selector, unsigned long);
    void (*event)(metal_object, metal_selector, metal_object, unsigned long);
    void (*buffer)(metal_object, metal_selector, metal_object, unsigned long, unsigned long);
    void (*bytes)(metal_object, metal_selector, const void *, unsigned long, unsigned long);
    void (*dispatch)(metal_object, metal_selector, metal_object, unsigned long, struct metal_size);
    void (*dispatch_direct)(metal_object, metal_selector, struct metal_size, struct metal_size);
    metal_object (*matrix_descriptor)(metal_object, metal_selector, unsigned long, unsigned long,
        unsigned long, unsigned long, unsigned long, uint32_t);
    metal_object (*matrix_view)(metal_object, metal_selector, metal_object, unsigned long, metal_object);
    metal_object (*matrix_product)(metal_object, metal_selector, metal_object, signed char, signed char,
        unsigned long, unsigned long, unsigned long, double, double);
    void (*matrix_encode)(metal_object, metal_selector, metal_object, metal_object, metal_object, metal_object);
};

struct linea_metal_device {
    void *objc, *foundation, *metal, *mps;
    struct metal_api api;
    metal_object queue, pipeline, event, native_device;
};

struct linea_metal_command {
    struct linea_metal_device *device;
    metal_object command;
    metal_object matrix_resources[4];
    uint64_t signal_value;
    int committed;
    int observed;
    int completed;
};

static int load_api(struct linea_metal_device *d) {
    d->objc = dlopen("/usr/lib/libobjc.A.dylib", RTLD_NOW | RTLD_LOCAL);
    d->foundation = dlopen("/System/Library/Frameworks/Foundation.framework/Foundation", RTLD_NOW | RTLD_LOCAL);
    d->metal = dlopen("/System/Library/Frameworks/Metal.framework/Metal", RTLD_NOW | RTLD_LOCAL);
    if (!d->objc || !d->foundation || !d->metal) return 0;
#define LOAD(field, name) do { \
    void *symbol = dlsym(d->objc, name); \
    if (!symbol || sizeof(symbol) != sizeof(d->api.field)) return 0; \
    memcpy(&d->api.field, &symbol, sizeof(symbol)); \
} while (0)
    LOAD(get_class, "objc_getClass");
    LOAD(selector, "sel_registerName");
    LOAD(pool_push, "objc_autoreleasePoolPush");
    LOAD(pool_pop, "objc_autoreleasePoolPop");
    LOAD(object, "objc_msgSend");
    LOAD(new_buffer, "objc_msgSend");
    LOAD(string, "objc_msgSend");
    LOAD(object_arg, "objc_msgSend");
    LOAD(pipeline, "objc_msgSend");
    LOAD(library, "objc_msgSend");
    LOAD(number, "objc_msgSend");
    LOAD(supports_family, "objc_msgSend");
    LOAD(seconds, "objc_msgSend");
    LOAD(action, "objc_msgSend");
    LOAD(set_object, "objc_msgSend");
    LOAD(set_bool, "objc_msgSend");
    LOAD(set_number, "objc_msgSend");
    LOAD(event, "objc_msgSend");
    LOAD(buffer, "objc_msgSend");
    LOAD(bytes, "objc_msgSend");
    LOAD(dispatch, "objc_msgSend");
    LOAD(dispatch_direct, "objc_msgSend");
    LOAD(matrix_descriptor, "objc_msgSend");
    LOAD(matrix_view, "objc_msgSend");
    LOAD(matrix_product, "objc_msgSend");
    LOAD(matrix_encode, "objc_msgSend");
#undef LOAD
    return 1;
}

static void metal_release(struct linea_metal_device *d, metal_object object) {
    if (object) d->api.action(object, d->api.selector("release"));
}

void linea_metal_close(struct linea_metal_device *d) {
    if (!d) return;
    if (d->api.pool_push && d->api.pool_pop && d->api.action && d->api.selector) {
        void *pool = d->api.pool_push();
        metal_release(d, d->pipeline);
        metal_release(d, d->queue);
        metal_release(d, d->event);
        metal_release(d, d->native_device);
        d->api.pool_pop(pool);
    }
    if (d->mps) dlclose(d->mps);
    if (d->metal) dlclose(d->metal);
    if (d->foundation) dlclose(d->foundation);
    if (d->objc) dlclose(d->objc);
    free(d);
}

struct linea_metal_device *linea_metal_open(void *device, void *event, int *failure) {
    *failure = -ENODEV;
    if (!device || !event) return NULL;
    struct linea_metal_device *d = calloc(1, sizeof(*d));
    if (!d) { *failure = -ENOMEM; return NULL; }
    if (!load_api(d)) { *failure = -EIO; linea_metal_close(d); return NULL; }
    struct metal_api *a = &d->api;
    void *pool = a->pool_push();
    d->native_device = a->object(device, a->selector("retain"));
    if (!d->native_device) *failure = -EIO;
    else if (linea_metal_matrix_pipeline(d, failure)) {
        *failure = -EIO;
        d->queue = a->object(device, a->selector("newCommandQueue"));
        if (d->queue) d->event = a->object(event, a->selector("retain"));
    }
    a->pool_pop(pool);
    if (!d->pipeline || !d->queue || !d->event) { linea_metal_close(d); return NULL; }
    *failure = 0;
    return d;
}

static int default_device_queue(struct linea_metal_device *d, metal_object (*create_device)(void)) {
    void *pool = d->api.pool_push();
    // MTLCreateSystemDefaultDevice is NS_RETURNS_RETAINED.
    d->native_device = create_device();
    if (d->native_device)
        d->queue = d->api.object(d->native_device, d->api.selector("newCommandQueue"));
    d->api.pool_pop(pool);
    if (!d->native_device) return -ENODEV;
    return d->queue ? 0 : -EIO;
}

struct linea_metal_device *linea_metal_open_default(int *failure) {
    struct linea_metal_device *d = calloc(1, sizeof(*d));
    if (!d) { *failure = -ENOMEM; return NULL; }
    *failure = -EIO;
    if (!load_api(d)) { linea_metal_close(d); return NULL; }
    metal_object (*create_device)(void) = NULL;
    void *symbol = dlsym(d->metal, "MTLCreateSystemDefaultDevice");
    if (!symbol || sizeof(symbol) != sizeof(create_device)) { linea_metal_close(d); return NULL; }
    memcpy(&create_device, &symbol, sizeof(symbol));
    *failure = default_device_queue(d, create_device);
    if (*failure) { linea_metal_close(d); return NULL; }
    return d;
}

int linea_metal_enable_mps(struct linea_metal_device *d) {
    if (!d || !d->native_device) return 0;
    if (!d->mps)
        d->mps = dlopen("/System/Library/Frameworks/MetalPerformanceShaders.framework/MetalPerformanceShaders", RTLD_NOW | RTLD_LOCAL);
    return d->mps != NULL;
}

static int native_object_matches(struct linea_metal_device *d, metal_object object) {
    return d && d->native_device && object &&
        d->api.object(object, d->api.selector("device")) == d->native_device;
}

uint64_t linea_metal_max_buffer_length(struct linea_metal_device *d) {
    return d && d->native_device ? d->api.number(d->native_device, d->api.selector("maxBufferLength")) : 0;
}

int linea_metal_memory_observation(struct linea_metal_device *d, uint64_t *allocated, uint64_t *recommended) {
    if (!d || !d->native_device || !allocated || !recommended) return 0;
    *allocated = d->api.number(d->native_device, d->api.selector("currentAllocatedSize"));
    *recommended = d->api.number(d->native_device, d->api.selector("recommendedMaxWorkingSetSize"));
    return *recommended != 0;
}

uint64_t linea_metal_device_identity(struct linea_metal_device *d, char *name, size_t capacity) {
    if (!d || !d->native_device || !name || !capacity) return 0;
    name[0] = 0;
    struct metal_api *a = &d->api;
    void *pool = a->pool_push();
    const uint64_t registry = a->number(d->native_device, a->selector("registryID"));
    metal_object metal_name = a->object(d->native_device, a->selector("name"));
    const char *text = metal_name ? a->object(metal_name, a->selector("UTF8String")) : NULL;
    const int count = text ? snprintf(name, capacity, "%s", text) : 0;
    a->pool_pop(pool);
    return count > 0 && (size_t)count < capacity ? registry : 0;
}

void *linea_metal_buffer_contents(struct linea_metal_device *d, void *buffer) {
    if (!native_object_matches(d, buffer)) return NULL;
    return d->api.object(buffer, d->api.selector("contents"));
}

void *linea_metal_buffer_new(struct linea_metal_device *d, uint64_t bytes) {
    if (!d || !d->native_device || !bytes || bytes > SIZE_MAX) return NULL;
    struct metal_api *a = &d->api;
    if (bytes > a->number(d->native_device, a->selector("maxBufferLength"))) return NULL;
    void *pool = a->pool_push();
    // MTLResourceStorageModeShared = 0. Only the ordered explicit transfer
    // entry points expose the contents to the host.
    metal_object buffer = a->new_buffer(d->native_device, a->selector("newBufferWithLength:options:"), bytes, 0);
    a->pool_pop(pool);
    return buffer;
}

void linea_metal_native_object_drop(struct linea_metal_device *d, void *object) {
    if (!native_object_matches(d, object)) return;
    void *pool = d->api.pool_push();
    metal_release(d, object);
    d->api.pool_pop(pool);
}

static int native_transfer(struct linea_metal_device *d, metal_object buffer,
        uint64_t offset, void *destination, const void *source, uint64_t bytes, int write) {
    if (!native_object_matches(d, buffer)) return 0;
    struct metal_api *a = &d->api;
    const uint64_t size = a->number(buffer, a->selector("length"));
    if (offset > size || bytes > size - offset || bytes > SIZE_MAX) return 0;
    if (!bytes) return 1;
    if (write ? !source : !destination) return 0;
    unsigned char *mapped = a->object(buffer, a->selector("contents"));
    if (!mapped) return 0;
    if (write) memcpy(mapped + offset, source, bytes);
    else memcpy(destination, mapped + offset, bytes);
    return 1;
}

int linea_metal_buffer_write(struct linea_metal_device *d, void *buffer,
        uint64_t offset, const void *data, uint64_t bytes) {
    return native_transfer(d, buffer, offset, NULL, data, bytes, 1);
}

int linea_metal_buffer_read(struct linea_metal_device *d, void *buffer,
        uint64_t offset, void *data, uint64_t bytes) {
    return native_transfer(d, buffer, offset, data, NULL, bytes, 0);
}

static int metal_pipeline_compatible(struct metal_api *a, metal_object pipeline, const char *entry) {
    if (strcmp(entry, "linea_matmul_rows") && strcmp(entry, "linea_row_softmax") &&
            strcmp(entry, "linea_softmax_adjoint") && strncmp(entry, "linea_layer_norm_", 17) &&
            strncmp(entry, "linea_gradient_peak_", 20)) return 1;
    return a->number(pipeline, a->selector("threadExecutionWidth")) == 32 &&
        a->number(pipeline, a->selector("maxTotalThreadsPerThreadgroup")) >= 64;
}

void *linea_metal_pipeline_new(struct linea_metal_device *d, const char *source,
        uint64_t source_bytes, const char *entry, int *failure) {
    *failure = -EINVAL;
    if (!d || !d->native_device || !source || !source_bytes || source_bytes > SIZE_MAX ||
            !entry || !*entry) return NULL;
    struct metal_api *a = &d->api;
    void *pool = a->pool_push();
    metal_object text = a->string(a->object(a->get_class("NSString"), a->selector("alloc")),
        a->selector("initWithBytes:length:encoding:"), source, source_bytes, 4);
    metal_object name = a->string(a->object(a->get_class("NSString"), a->selector("alloc")),
        a->selector("initWithBytes:length:encoding:"), entry, strlen(entry), 4);
    metal_object options = a->object(a->get_class("MTLCompileOptions"), a->selector("new"));
    if (options) a->set_bool(options, a->selector("setFastMathEnabled:"), 0);
    metal_object library = text && options ? a->library(d->native_device,
        a->selector("newLibraryWithSource:options:error:"), text, options, NULL) : NULL;
    metal_object function = library && name ? a->object_arg(library, a->selector("newFunctionWithName:"), name) : NULL;
    metal_object pipeline = function ? a->pipeline(d->native_device,
        a->selector("newComputePipelineStateWithFunction:error:"), function, NULL) : NULL;
    *failure = !text || !name || !options ? -ENOMEM : -EIO;
    if (pipeline && !metal_pipeline_compatible(a, pipeline, entry)) {
        metal_release(d, pipeline);
        pipeline = NULL;
        *failure = -ENODEV;
    }
    metal_release(d, function);
    metal_release(d, library);
    metal_release(d, options);
    metal_release(d, name);
    metal_release(d, text);
    a->pool_pop(pool);
    return pipeline;
}

void *linea_metal_matrix_pipeline(struct linea_metal_device *d, int *failure) {
    *failure = -ENODEV;
    if (!d || !d->native_device) return NULL;
    if (d->pipeline) return d->pipeline;
    struct metal_api *a = &d->api;
    /* Apple GPU family 7 introduced the matrix instructions used here. */
    if (!a->supports_family(d->native_device, a->selector("supportsFamily:"), 1007)) return NULL;
    const size_t line_count = sizeof(linea_metal_matrix_source) / sizeof(*linea_metal_matrix_source);
    size_t size = 0;
    for (size_t i = 0; i < line_count; ++i) size += strlen(linea_metal_matrix_source[i]);
    char *source = malloc(size);
    if (!source) { *failure = -ENOMEM; return NULL; }
    size_t at = 0;
    for (size_t i = 0; i < line_count; ++i) {
        const size_t length = strlen(linea_metal_matrix_source[i]);
        memcpy(source + at, linea_metal_matrix_source[i], length);
        at += length;
    }
    metal_object pipeline = linea_metal_pipeline_new(d, source, size, "linea_matrix_product", failure);
    free(source);
    if (pipeline &&
            (a->number(pipeline, a->selector("threadExecutionWidth")) != 32 ||
             a->number(pipeline, a->selector("maxTotalThreadsPerThreadgroup")) < 128)) {
        linea_metal_native_object_drop(d, pipeline);
        *failure = -ENODEV;
        return NULL;
    }
    d->pipeline = pipeline;
    return pipeline;
}

static int buffer_contains(struct linea_metal_device *d, metal_object buffer, uint64_t offset, uint64_t bytes) {
    if (!buffer || offset % 4) return 0;
    const unsigned long length = d->api.number(buffer, d->api.selector("length"));
    return offset <= length && bytes <= length - offset;
}

struct linea_metal_mps_plan {
    struct linea_metal_device *device;
    metal_object descriptors[3], product;
    uint64_t bytes[3];
};

void linea_metal_mps_plan_drop(struct linea_metal_mps_plan *plan) {
    if (!plan) return;
    struct linea_metal_device *d = plan->device;
    void *pool = d->api.pool_push();
    metal_release(d, plan->product);
    for (unsigned i = 0; i < 3; ++i) metal_release(d, plan->descriptors[i]);
    d->api.pool_pop(pool);
    free(plan);
}

struct linea_metal_mps_plan *linea_metal_mps_plan_new(struct linea_metal_device *d,
        uint32_t batches, uint32_t rows, uint32_t inner, uint32_t columns,
        uint32_t transpose_left, uint32_t transpose_right, int *failure) {
    *failure = -ENODEV;
    if (!d || !d->native_device || !d->mps || !batches || !rows || !inner || !columns ||
            inner > (1u << 20) || transpose_left > 1 || transpose_right > 1) return NULL;
    const uint32_t physical_rows[] = {transpose_left ? inner : rows, transpose_right ? columns : inner, rows};
    const uint32_t physical_columns[] = {transpose_left ? rows : inner, transpose_right ? inner : columns, columns};
    struct linea_metal_mps_plan *plan = calloc(1, sizeof(*plan));
    if (!plan) { *failure = -ENOMEM; return NULL; }
    plan->device = d;
    struct metal_api *a = &d->api;
    void *pool = a->pool_push();
    const unsigned long maximum = a->number(d->native_device, a->selector("maxBufferLength"));
    const metal_object descriptor_class = a->get_class("MPSMatrixDescriptor");
    const metal_object product_class = a->get_class("MPSMatrixMultiplication");
    if (!descriptor_class || !product_class || !a->get_class("MPSMatrix")) goto failure;
    if (!maximum) { *failure = -EIO; goto failure; }
    for (unsigned i = 0; i < 3; ++i) {
        const uint64_t row_bytes = (uint64_t)physical_columns[i] * 4;
        uint64_t matrix_bytes;
        if (__builtin_mul_overflow(row_bytes, (uint64_t)physical_rows[i], &matrix_bytes) ||
                __builtin_mul_overflow(matrix_bytes, (uint64_t)batches, &plan->bytes[i]) ||
                plan->bytes[i] > maximum) goto failure;
        // MPSDataTypeFloat32 = MPSDataTypeFloatBit | 32.
        const metal_object descriptor = a->matrix_descriptor(descriptor_class,
            a->selector("matrixDescriptorWithRows:columns:matrices:rowBytes:matrixBytes:dataType:"),
            physical_rows[i], physical_columns[i], batches, row_bytes, matrix_bytes, UINT32_C(0x10000020));
        if (!descriptor) { *failure = -EIO; goto failure; }
        plan->descriptors[i] = a->object(descriptor, a->selector("retain"));
        if (!plan->descriptors[i]) { *failure = -EIO; goto failure; }
    }
    const metal_object product = a->object(product_class, a->selector("alloc"));
    if (!product) { *failure = -ENOMEM; goto failure; }
    plan->product = a->matrix_product(product,
        a->selector("initWithDevice:transposeLeft:transposeRight:resultRows:resultColumns:interiorColumns:alpha:beta:"),
        d->native_device, (signed char)transpose_left, (signed char)transpose_right, rows, columns, inner, 1.0, 0.0);
    if (!plan->product) { *failure = -EIO; goto failure; }
    a->set_number(plan->product, a->selector("setBatchSize:"), batches);
    a->pool_pop(pool);
    *failure = 0;
    return plan;
failure:
    a->pool_pop(pool);
    linea_metal_mps_plan_drop(plan);
    return NULL;
}

static int mps_bindings_valid(struct linea_metal_mps_plan *plan, const metal_object buffers[3], const uint64_t offsets[3]) {
    struct linea_metal_device *d = plan->device;
    for (unsigned i = 0; i < 3; ++i) {
        if (!native_object_matches(d, buffers[i]) || !buffer_contains(d, buffers[i], offsets[i], plan->bytes[i])) return 0;
    }
    for (unsigned i = 0; i < 2; ++i) {
        if (buffers[i] == buffers[2] && offsets[i] < offsets[2] + plan->bytes[2] &&
                offsets[2] < offsets[i] + plan->bytes[i]) return 0;
    }
    return 1;
}

static int mps_bind(struct linea_metal_command *pending, struct linea_metal_mps_plan *plan, const metal_object buffers[3], const uint64_t offsets[3]) {
    struct metal_api *a = &pending->device->api;
    for (unsigned i = 0; i < 3; ++i) {
        pending->matrix_resources[i] = a->matrix_view(a->object(a->get_class("MPSMatrix"), a->selector("alloc")),
            a->selector("initWithBuffer:offset:descriptor:"), buffers[i], offsets[i], plan->descriptors[i]);
        if (!pending->matrix_resources[i]) return 0;
    }
    pending->matrix_resources[3] = a->object(plan->product, a->selector("retain"));
    return 1;
}

struct linea_metal_command *linea_metal_mps_prepare_timeline(struct linea_metal_mps_plan *plan,
        void *left, uint64_t left_offset, void *right, uint64_t right_offset,
        void *output, uint64_t output_offset, uint64_t wait_value, uint64_t signal_value,
        const char *label, int *named) {
    if (named) *named = 0;
    if (!plan) return NULL;
    struct linea_metal_device *d = plan->device;
    if ((wait_value || signal_value) && (!d->event || !wait_value || signal_value <= wait_value)) return NULL;
    const metal_object buffers[] = {left, right, output};
    const uint64_t offsets[] = {left_offset, right_offset, output_offset};
    if (!mps_bindings_valid(plan, buffers, offsets)) return NULL;
    struct linea_metal_command *pending = calloc(1, sizeof(*pending));
    if (!pending) return NULL;
    pending->device = d;
    pending->signal_value = signal_value;
    struct metal_api *a = &d->api;
    void *pool = a->pool_push();
    metal_object command = a->object(d->queue, a->selector("commandBuffer"));
    if (!command) goto failure;
    if (!mps_bind(pending, plan, buffers, offsets)) goto failure;
    if (label) {
        metal_object name = a->string(a->object(a->get_class("NSString"), a->selector("alloc")),
            a->selector("initWithBytes:length:encoding:"), label, strlen(label), 4);
        if (name) {
            a->set_object(command, a->selector("setLabel:"), name);
            if (named) *named = 1;
            metal_release(d, name);
        }
    }
    if (wait_value) a->event(command, a->selector("encodeWaitForEvent:value:"), d->event, wait_value);
    a->matrix_encode(plan->product, a->selector("encodeToCommandBuffer:leftMatrix:rightMatrix:resultMatrix:"),
        command, pending->matrix_resources[0], pending->matrix_resources[1], pending->matrix_resources[2]);
    if (signal_value) a->event(command, a->selector("encodeSignalEvent:value:"), d->event, signal_value);
    pending->command = a->object(command, a->selector("retain"));
    a->pool_pop(pool);
    return pending;
failure:
    a->pool_pop(pool);
    linea_metal_command_drop(pending);
    return NULL;
}

struct linea_metal_command *linea_metal_mps_prepare(struct linea_metal_mps_plan *plan,
        void *left, uint64_t left_offset, void *right, uint64_t right_offset,
        void *output, uint64_t output_offset, const char *label) {
    return linea_metal_mps_prepare_timeline(plan, left, left_offset, right, right_offset,
        output, output_offset, 0, 0, label, NULL);
}

static int native_dispatch_valid(struct linea_metal_device *d, const struct linea_metal_dispatch *dispatch) {
    if (!native_object_matches(d, dispatch->pipeline) ||
            !dispatch->groups[0] || !dispatch->groups[1] || !dispatch->groups[2] ||
            !dispatch->width || dispatch->groups[0] > UINT32_MAX / dispatch->width ||
            dispatch->width > d->api.number(dispatch->pipeline, d->api.selector("maxTotalThreadsPerThreadgroup")) ||
            dispatch->binding_count > 31 || (dispatch->binding_count && !dispatch->bindings) ||
            dispatch->push_bytes > 4096 || (dispatch->push_bytes && (!dispatch->push || dispatch->push_index >= 31))) return 0;
    if (dispatch->indirect_buffer &&
            (!native_object_matches(d, dispatch->indirect_buffer) ||
             !buffer_contains(d, dispatch->indirect_buffer, dispatch->indirect_offset, 3 * sizeof(uint32_t)))) return 0;
    uint32_t occupied = dispatch->push_bytes ? UINT32_C(1) << dispatch->push_index : 0;
    for (uint32_t i = 0; i < dispatch->binding_count; ++i) {
        const struct linea_metal_binding *binding = &dispatch->bindings[i];
        if (binding->index >= 31 || !binding->bytes || (occupied & (UINT32_C(1) << binding->index)) ||
                !native_object_matches(d, binding->buffer) ||
                !buffer_contains(d, binding->buffer, binding->offset, binding->bytes)) return 0;
        occupied |= UINT32_C(1) << binding->index;
    }
    return 1;
}

static void native_label(struct linea_metal_device *d, metal_object object, const char *label) {
    if (!label) return;
    struct metal_api *a = &d->api;
    metal_object name = a->string(a->object(a->get_class("NSString"), a->selector("alloc")),
        a->selector("initWithBytes:length:encoding:"), label, strlen(label), 4);
    if (name) {
        a->set_object(object, a->selector("setLabel:"), name);
        metal_release(d, name);
    }
}

static int native_encode_dispatch(struct linea_metal_device *d, metal_object command,
        const struct linea_metal_dispatch *dispatch) {
    struct metal_api *a = &d->api;
    metal_object encoder = a->object(command, a->selector("computeCommandEncoder"));
    if (!encoder) return 0;
    native_label(d, encoder, dispatch->label);
    a->set_object(encoder, a->selector("setComputePipelineState:"), dispatch->pipeline);
    for (uint32_t j = 0; j < dispatch->binding_count; ++j) {
        const struct linea_metal_binding *binding = &dispatch->bindings[j];
        a->buffer(encoder, a->selector("setBuffer:offset:atIndex:"), binding->buffer, binding->offset, binding->index);
    }
    if (dispatch->push_bytes)
        a->bytes(encoder, a->selector("setBytes:length:atIndex:"), dispatch->push, dispatch->push_bytes, dispatch->push_index);
    const struct metal_size threads = {dispatch->width, 1, 1};
    if (dispatch->indirect_buffer)
        a->dispatch(encoder, a->selector("dispatchThreadgroupsWithIndirectBuffer:indirectBufferOffset:threadsPerThreadgroup:"),
            dispatch->indirect_buffer, dispatch->indirect_offset, threads);
    else
        a->dispatch_direct(encoder, a->selector("dispatchThreadgroups:threadsPerThreadgroup:"),
            (struct metal_size){dispatch->groups[0], dispatch->groups[1], dispatch->groups[2]}, threads);
    a->action(encoder, a->selector("endEncoding"));
    return 1;
}

struct linea_metal_command *linea_metal_batch_prepare(struct linea_metal_device *d,
        const struct linea_metal_dispatch *dispatches, uint32_t count, const char *label) {
    if (!d || !dispatches || !count || count > 64) return NULL;
    for (uint32_t i = 0; i < count; ++i)
        if (!native_dispatch_valid(d, &dispatches[i])) return NULL;
    struct linea_metal_command *pending = calloc(1, sizeof(*pending));
    if (!pending) return NULL;
    struct metal_api *a = &d->api;
    void *pool = a->pool_push();
    metal_object command = a->object(d->queue, a->selector("commandBuffer"));
    if (!command) goto failure;
    native_label(d, command, label);
    for (uint32_t i = 0; i < count; ++i) {
        const struct linea_metal_dispatch *dispatch = &dispatches[i];
        if (!native_encode_dispatch(d, command, dispatch)) goto failure;
    }
    pending->device = d;
    pending->command = a->object(command, a->selector("retain"));
    a->pool_pop(pool);
    return pending;
failure:
    /* Nothing has been committed. The autorelease pool retires the partial
     * encoding while the caller still owns every referenced resource. */
    free(pending);
    a->pool_pop(pool);
    return NULL;
}

/* The MPS product may write a provisional result for any Float32 inputs.
 * The device classifier controls the ordered fallback, which overwrites
 * every output element on rejection. No intermediate result is observable
 * before the entire retained command completes. */
struct linea_metal_command *linea_metal_mps_classified_prepare(struct linea_metal_mps_plan *plan,
        void *left, uint64_t left_offset, void *right, uint64_t right_offset,
        void *output, uint64_t output_offset, const struct linea_metal_dispatch *classifier,
        const struct linea_metal_dispatch *fallback, const char *label) {
    if (!plan || !classifier || !fallback) return NULL;
    struct linea_metal_device *d = plan->device;
    const metal_object buffers[] = {left, right, output};
    const uint64_t offsets[] = {left_offset, right_offset, output_offset};
    if (!mps_bindings_valid(plan, buffers, offsets) || !native_dispatch_valid(d, classifier) ||
            !native_dispatch_valid(d, fallback) || !fallback->indirect_buffer) return NULL;
    struct linea_metal_command *pending = calloc(1, sizeof(*pending));
    if (!pending) return NULL;
    pending->device = d;
    struct metal_api *a = &d->api;
    void *pool = a->pool_push();
    metal_object command = a->object(d->queue, a->selector("commandBuffer"));
    if (!command || !mps_bind(pending, plan, buffers, offsets)) goto failure;
    native_label(d, command, label);
    if (!native_encode_dispatch(d, command, classifier)) goto failure;
    a->matrix_encode(plan->product, a->selector("encodeToCommandBuffer:leftMatrix:rightMatrix:resultMatrix:"),
        command, pending->matrix_resources[0], pending->matrix_resources[1], pending->matrix_resources[2]);
    if (!native_encode_dispatch(d, command, fallback)) goto failure;
    pending->command = a->object(command, a->selector("retain"));
    a->pool_pop(pool);
    return pending;
failure:
    a->pool_pop(pool);
    linea_metal_command_drop(pending);
    return NULL;
}

struct linea_metal_command *linea_metal_dispatch_prepare(struct linea_metal_device *d,
        void *pipeline, const struct linea_metal_binding *bindings, uint32_t binding_count,
        const void *push, uint32_t push_bytes, uint32_t push_index,
        const uint32_t groups[3], uint32_t width, const char *label) {
    if (!groups) return NULL;
    const struct linea_metal_dispatch dispatch = {
        .pipeline = pipeline, .bindings = bindings, .binding_count = binding_count,
        .push = push, .push_bytes = push_bytes, .push_index = push_index,
        .groups = {groups[0], groups[1], groups[2]}, .width = width, .label = label,
    };
    return linea_metal_batch_prepare(d, &dispatch, 1, label);
}

/* MSL precise arithmetic specifies correct rounding, but the native
 * rounding mode need not be nearest-even. Disambiguate the mode on the
 * actual Apple device using the same compiler options and explicit FMA
 * encodings as the translated guarded profile. This does not qualify
 * denormal preservation, which remains the integer helpers' responsibility. */
int linea_metal_guarded_float32_supported(struct linea_metal_device *d) {
    if (!d || !d->native_device ||
            !d->api.supports_family(d->native_device, d->api.selector("supportsFamily:"), 1007)) return 0;
    static const char source[] =
        "#include <metal_stdlib>\n"
        "using namespace metal;\n"
        "kernel void linea_float32_mode(device const uint *input [[buffer(0)]], "
        "device uint *output [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
        "  float a = as_type<float>(input[3*i]);\n"
        "  float b = as_type<float>(input[3*i+1]);\n"
        "  float c = as_type<float>(input[3*i+2]);\n"
        "  float r = fma(a,b,c);\n"
        "  output[2*i] = isnan(r) ? 0x7fc00000u : as_type<uint>(r);\n"
        "  output[2*i+1] = uint(a == b) | (uint(a < b) << 1) | (uint(a > b) << 2) | (uint(a != b) << 3);\n"
        "}\n";
    static const uint32_t input[][3] = {
        {0x3f800000, 0x3f800000, 0x33800000}, /* even tie */
        {0x3f800000, 0x3f800001, 0x33800000}, /* odd tie */
        {0xbf800000, 0x3f800001, 0xb3800000}, /* negative tie */
        {0x3f800001, 0x3fc00000, 0x80000000}, /* product tie */
        {0xbf800000, 0x33800000, 0x3f800002}, /* subtraction tie */
        {0x80000000, 0x3f800000, 0x80000000}, /* negative zero */
        {0x00000000, 0x80000000, 0},          /* opposite zeros */
        {0x7f7fffff, 0x40000000, 0x80000000}, /* overflow */
        {0x7f800000, 0, 0x80000000},          /* invalid product */
        {0x7fa12345, 0x3f800000, 0},          /* signaling NaN */
        {0x3f800000, 0x7fc12345, 0},          /* quiet NaN */
        {0x7f800000, 0x7f800000, 0},         /* infinity */
    };
    static const uint32_t expected[][2] = {
        {0x3f800000, 1}, {0x3f800002, 10}, {0xbf800002, 10},
        {0x3fc00002, 10}, {0x3f800002, 10}, {0x80000000, 10},
        {0, 1}, {0x7f800000, 12}, {0x7fc00000, 12},
        {0x7fc00000, 8}, {0x7fc00000, 8}, {0x7f800000, 1},
    };
    uint32_t observed[sizeof expected / sizeof *expected][2] = {{0}};
    int failure;
    void *pipeline = linea_metal_pipeline_new(d, source, sizeof source - 1, "linea_float32_mode", &failure);
    if (!pipeline) return failure == -ENODEV ? 0 : failure;
    void *left = linea_metal_buffer_new(d, sizeof input);
    void *right = linea_metal_buffer_new(d, sizeof observed);
    struct linea_metal_command *command = NULL;
    int supported = -ENOMEM;
    if (!left || !right) goto done;
    supported = -EIO;
    if (!linea_metal_buffer_write(d, left, 0, input, sizeof input) ||
            !linea_metal_buffer_write(d, right, 0, observed, sizeof observed)) goto done;
    const struct linea_metal_binding bindings[] = {{left, 0, sizeof input, 0}, {right, 0, sizeof observed, 1}};
    const uint32_t groups[] = {1, 1, 1};
    command = linea_metal_dispatch_prepare(d, pipeline, bindings, 2, NULL, 0, 0, groups,
        sizeof input / sizeof *input, NULL);
    if (!command) goto done;
    linea_metal_command_commit(command);
    if (!linea_metal_command_wait(command) || !linea_metal_buffer_read(d, right, 0, observed, sizeof observed)) goto done;
    supported = memcmp(observed, expected, sizeof expected) == 0;
done:
    linea_metal_command_drop(command);
    linea_metal_native_object_drop(d, right);
    linea_metal_native_object_drop(d, left);
    linea_metal_native_object_drop(d, pipeline);
    return supported;
}

struct linea_metal_command *linea_metal_matrix_prepare(struct linea_metal_device *d,
    void *left, uint64_t left_offset, void *right, uint64_t right_offset,
    void *output, uint64_t output_offset, void *arguments, uint64_t arguments_offset,
    const uint32_t dimensions[5], uint64_t wait_value, uint64_t signal_value,
    const char *label, int *named) {
    if (named) *named = 0;
    if (!d || !dimensions || !dimensions[0] || !dimensions[1] || !dimensions[2] || !dimensions[3] ||
        dimensions[1] % 64 || dimensions[2] % 32 || dimensions[3] % 64 || dimensions[4] > 3 ||
        dimensions[2] > (1u << 20) || !wait_value || signal_value <= wait_value) return NULL;
    const uint64_t plane = (uint64_t)dimensions[1] * dimensions[3];
    if (dimensions[0] % plane) return NULL;
    const uint64_t left_bytes = (uint64_t)(dimensions[0] / dimensions[3]) * dimensions[2] * 4;
    const uint64_t right_bytes = (uint64_t)(dimensions[0] / dimensions[1]) * dimensions[2] * 4;
    const uint64_t output_bytes = (uint64_t)dimensions[0] * 4;
    struct metal_api *a = &d->api;
    void *pool = a->pool_push();
    struct linea_metal_command *pending = NULL;
    if (!buffer_contains(d, left, left_offset, left_bytes) || !buffer_contains(d, right, right_offset, right_bytes) ||
        !buffer_contains(d, output, output_offset, output_bytes) || !buffer_contains(d, arguments, arguments_offset, 12)) goto done;
    metal_object command = a->object(d->queue, a->selector("commandBuffer"));
    if (!command) goto done;
    a->event(command, a->selector("encodeWaitForEvent:value:"), d->event, wait_value);
    metal_object encoder = a->object(command, a->selector("computeCommandEncoder"));
    if (!encoder) goto done;
    if (label) {
        char encoder_label[192];
        const int length = snprintf(encoder_label, sizeof(encoder_label), "%s:linea_metal_matrix_product ComputeEncoder", label);
        if (length >= 0 && (size_t)length < sizeof(encoder_label)) {
            metal_object command_name = a->string(a->object(a->get_class("NSString"), a->selector("alloc")),
                a->selector("initWithBytes:length:encoding:"), label, strlen(label), 4);
            metal_object encoder_name = a->string(a->object(a->get_class("NSString"), a->selector("alloc")),
                a->selector("initWithBytes:length:encoding:"), encoder_label, (size_t)length, 4);
            if (command_name && encoder_name) {
                a->set_object(command, a->selector("setLabel:"), command_name);
                a->set_object(encoder, a->selector("setLabel:"), encoder_name);
                if (named) *named = 1;
            }
            metal_release(d, command_name);
            metal_release(d, encoder_name);
        }
    }
    a->set_object(encoder, a->selector("setComputePipelineState:"), d->pipeline);
    a->buffer(encoder, a->selector("setBuffer:offset:atIndex:"), left, left_offset, 0);
    a->buffer(encoder, a->selector("setBuffer:offset:atIndex:"), output, output_offset, 1);
    a->buffer(encoder, a->selector("setBuffer:offset:atIndex:"), right, right_offset, 2);
    a->bytes(encoder, a->selector("setBytes:length:atIndex:"), dimensions, 5 * sizeof(uint32_t), 3);
    a->dispatch(encoder, a->selector("dispatchThreadgroupsWithIndirectBuffer:indirectBufferOffset:threadsPerThreadgroup:"),
        arguments, arguments_offset, (struct metal_size){ 128, 1, 1 });
    a->action(encoder, a->selector("endEncoding"));
    a->event(command, a->selector("encodeSignalEvent:value:"), d->event, signal_value);
    pending = calloc(1, sizeof(*pending));
    if (pending) {
        pending->device = d;
        pending->command = a->object(command, a->selector("retain"));
        pending->signal_value = signal_value;
    }
done:
    a->pool_pop(pool);
    return pending;
}

void linea_metal_command_commit(struct linea_metal_command *command) {
    struct metal_api *a = &command->device->api;
    void *pool = a->pool_push();
    if (!command->committed) {
        a->action(command->command, a->selector("commit"));
        command->committed = 1;
    }
    a->pool_pop(pool);
}

int linea_metal_command_wait(struct linea_metal_command *command) {
    if (!command || !command->committed) return 0;
    if (command->observed) return command->completed;
    struct linea_metal_device *d = command->device;
    struct metal_api *a = &d->api;
    void *pool = a->pool_push();
    a->action(command->command, a->selector("waitUntilCompleted"));
    // MTLCommandBufferStatusCompleted = 4. A terminal command may have
    // failed to signal its event. Check the signal independently of status:
    // only after terminal completion may the host release the downstream
    // wait, and a missing signal makes the operation unsuccessful.
    int completed = a->number(command->command, a->selector("status")) == 4;
    if (command->signal_value && a->number(d->event, a->selector("signaledValue")) < command->signal_value) {
        a->set_number(d->event, a->selector("setSignaledValue:"), command->signal_value);
        completed = 0;
    }
    a->pool_pop(pool);
    command->completed = completed;
    command->observed = 1;
    return completed;
}

void linea_metal_command_times(struct linea_metal_command *command, uint64_t *start, uint64_t *end) {
    *start = *end = 0;
    struct linea_metal_device *d = command->device;
    struct metal_api *a = &d->api;
    void *pool = a->pool_push();
    const double first = a->seconds(command->command, a->selector("GPUStartTime")) * 1e9;
    const double last = a->seconds(command->command, a->selector("GPUEndTime")) * 1e9;
    if (first > 0 && last >= first && last < 18446744073709551616.0) {
        *start = (uint64_t)first;
        *end = (uint64_t)last;
    }
    a->pool_pop(pool);
}

uint64_t linea_metal_shader_hash(void) {
    uint64_t hash = UINT64_C(14695981039346656037);
    for (size_t i = 0; i < sizeof(linea_metal_matrix_source) / sizeof(*linea_metal_matrix_source); ++i) {
        const unsigned char *bytes = (const unsigned char *)linea_metal_matrix_source[i];
        for (; *bytes; ++bytes) (void)__builtin_mul_overflow(hash ^ *bytes, UINT64_C(1099511628211), &hash);
    }
    return hash;
}

void linea_metal_command_drop(struct linea_metal_command *command) {
    if (!command) return;
    if (command->committed && !command->signal_value && !command->observed)
        (void)linea_metal_command_wait(command);
    struct linea_metal_device *d = command->device;
    void *pool = d->api.pool_push();
    metal_release(d, command->command);
    for (unsigned i = 0; i < 4; ++i) metal_release(d, command->matrix_resources[i]);
    d->api.pool_pop(pool);
    free(command);
}
#else

struct linea_metal_device *linea_metal_open(void *device, void *event, int *failure) {
    (void)device; (void)event; *failure = -ENODEV; return NULL;
}
struct linea_metal_device *linea_metal_open_default(int *failure) { *failure = -ENODEV; return NULL; }
uint64_t linea_metal_max_buffer_length(struct linea_metal_device *device) { (void)device; return 0; }
int linea_metal_memory_observation(struct linea_metal_device *d, uint64_t *allocated, uint64_t *recommended) {
    (void)d; (void)allocated; (void)recommended; return 0;
}
uint64_t linea_metal_device_identity(struct linea_metal_device *device, char *name, size_t capacity) {
    (void)device;
    if (name && capacity) name[0] = 0;
    return 0;
}
int linea_metal_guarded_float32_supported(struct linea_metal_device *device) { (void)device; return 0; }
void *linea_metal_buffer_contents(struct linea_metal_device *device, void *buffer) { (void)device; (void)buffer; return NULL; }
void *linea_metal_buffer_new(struct linea_metal_device *device, uint64_t bytes) { (void)device; (void)bytes; return NULL; }
void linea_metal_native_object_drop(struct linea_metal_device *device, void *object) { (void)device; (void)object; }
int linea_metal_buffer_write(struct linea_metal_device *device, void *buffer, uint64_t offset, const void *data, uint64_t bytes) {
    (void)device; (void)buffer; (void)offset; (void)data; (void)bytes; return 0;
}
int linea_metal_buffer_read(struct linea_metal_device *device, void *buffer, uint64_t offset, void *data, uint64_t bytes) {
    (void)device; (void)buffer; (void)offset; (void)data; (void)bytes; return 0;
}
void *linea_metal_matrix_pipeline(struct linea_metal_device *device, int *failure) { (void)device; *failure = -ENODEV; return NULL; }
void *linea_metal_pipeline_new(struct linea_metal_device *device, const char *source, uint64_t source_bytes, const char *entry, int *failure) {
    *failure = -ENODEV;
    (void)device; (void)source; (void)source_bytes; (void)entry; return NULL;
}
int linea_metal_enable_mps(struct linea_metal_device *device) { (void)device; return 0; }
struct linea_metal_mps_plan *linea_metal_mps_plan_new(struct linea_metal_device *device,
        uint32_t batches, uint32_t rows, uint32_t inner, uint32_t columns,
        uint32_t transpose_left, uint32_t transpose_right, int *failure) {
    *failure = -ENODEV;
    (void)device; (void)batches; (void)rows; (void)inner; (void)columns;
    (void)transpose_left; (void)transpose_right; return NULL;
}
void linea_metal_mps_plan_drop(struct linea_metal_mps_plan *plan) { (void)plan; }
struct linea_metal_command *linea_metal_mps_prepare(struct linea_metal_mps_plan *plan,
        void *left, uint64_t left_offset, void *right, uint64_t right_offset,
        void *output, uint64_t output_offset, const char *label) {
    (void)plan; (void)left; (void)left_offset; (void)right; (void)right_offset;
    (void)output; (void)output_offset; (void)label; return NULL;
}
struct linea_metal_command *linea_metal_mps_prepare_timeline(struct linea_metal_mps_plan *plan,
        void *left, uint64_t left_offset, void *right, uint64_t right_offset,
        void *output, uint64_t output_offset, uint64_t wait_value, uint64_t signal_value,
        const char *label, int *named) {
    (void)plan; (void)left; (void)left_offset; (void)right; (void)right_offset;
    (void)output; (void)output_offset; (void)wait_value; (void)signal_value; (void)label;
    if (named) *named = 0;
    return NULL;
}
struct linea_metal_command *linea_metal_mps_classified_prepare(struct linea_metal_mps_plan *plan,
        void *left, uint64_t left_offset, void *right, uint64_t right_offset,
        void *output, uint64_t output_offset, const struct linea_metal_dispatch *classifier,
        const struct linea_metal_dispatch *fallback, const char *label) {
    (void)plan; (void)left; (void)left_offset; (void)right; (void)right_offset;
    (void)output; (void)output_offset; (void)classifier; (void)fallback; (void)label;
    return NULL;
}
struct linea_metal_command *linea_metal_batch_prepare(struct linea_metal_device *device,
        const struct linea_metal_dispatch *dispatches, uint32_t count, const char *label) {
    (void)device; (void)dispatches; (void)count; (void)label; return NULL;
}
struct linea_metal_command *linea_metal_dispatch_prepare(struct linea_metal_device *device,
        void *pipeline, const struct linea_metal_binding *bindings, uint32_t binding_count,
        const void *push, uint32_t push_bytes, uint32_t push_index,
        const uint32_t groups[3], uint32_t width, const char *label) {
    (void)device; (void)pipeline; (void)bindings; (void)binding_count; (void)push; (void)push_bytes;
    (void)push_index; (void)groups; (void)width; (void)label; return NULL;
}

void linea_metal_close(struct linea_metal_device *device) { (void)device; }
struct linea_metal_command *linea_metal_matrix_prepare(struct linea_metal_device *device,
    void *left, uint64_t left_offset, void *right, uint64_t right_offset,
    void *output, uint64_t output_offset, void *arguments, uint64_t arguments_offset,
    const uint32_t dimensions[5], uint64_t wait_value, uint64_t signal_value,
    const char *label, int *named) {
    (void)label;
    if (named) *named = 0;
    (void)device; (void)left; (void)left_offset; (void)right; (void)right_offset;
    (void)output; (void)output_offset; (void)arguments; (void)arguments_offset;
    (void)dimensions; (void)wait_value; (void)signal_value; return NULL;
}
void linea_metal_command_commit(struct linea_metal_command *command) { (void)command; }
int linea_metal_command_wait(struct linea_metal_command *command) { (void)command; return 0; }
void linea_metal_command_times(struct linea_metal_command *command, uint64_t *start, uint64_t *end) {
    (void)command; *start = *end = 0;
}
uint64_t linea_metal_shader_hash(void) { return 0; }
void linea_metal_command_drop(struct linea_metal_command *command) { (void)command; }
#endif
