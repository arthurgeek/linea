#define _POSIX_C_SOURCE 200809L
#include "gpu.h"
#include "park.h"

#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>
#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

unsigned long linea_alloc_for_overwrite(unsigned long size);
void linea_free(unsigned long at, unsigned long size, unsigned long align);

typedef char linea_gpu_kernel_width[sizeof(struct linea_gpu_kernel) == 24 ? 1 : -1];
typedef char linea_gpu_variants_width[sizeof(struct linea_gpu_kernel_variants) == 56 ? 1 : -1];
typedef char linea_gpu_fma_variants_width[sizeof(struct linea_gpu_kernel_fma_variants) == 88 ? 1 : -1];

#if defined(__APPLE__)
#define GPU_VULKAN_SONAME "libvulkan.1.dylib"
#else
#define GPU_VULKAN_SONAME "libvulkan.so.1"
#endif

#define GPU_FUNCTIONS(X) \
    X(EnumerateInstanceVersion) X(EnumerateInstanceExtensionProperties) \
    X(CreateInstance) X(DestroyInstance) X(EnumeratePhysicalDevices) \
    X(GetPhysicalDeviceProperties) X(GetPhysicalDeviceProperties2) X(GetPhysicalDeviceFeatures2) X(GetPhysicalDeviceMemoryProperties) \
    X(GetPhysicalDeviceQueueFamilyProperties) X(EnumerateDeviceExtensionProperties) \
    X(CreateDevice) X(DestroyDevice) X(GetDeviceQueue) \
    X(CreateBuffer) X(DestroyBuffer) X(GetBufferMemoryRequirements) \
    X(AllocateMemory) X(FreeMemory) X(BindBufferMemory) \
    X(MapMemory) X(UnmapMemory) X(FlushMappedMemoryRanges) X(InvalidateMappedMemoryRanges) \
    X(CreateShaderModule) X(DestroyShaderModule) X(CreateDescriptorSetLayout) X(DestroyDescriptorSetLayout) \
    X(CreatePipelineLayout) X(DestroyPipelineLayout) X(CreateComputePipelines) X(DestroyPipeline) \
    X(CreateDescriptorPool) X(DestroyDescriptorPool) X(AllocateDescriptorSets) X(UpdateDescriptorSets) \
    X(CreateCommandPool) X(DestroyCommandPool) X(AllocateCommandBuffers) X(BeginCommandBuffer) \
    X(CmdPipelineBarrier) X(CmdBindPipeline) X(CmdBindDescriptorSets) X(CmdPushConstants) \
    X(CmdUpdateBuffer) X(CmdDispatch) X(CmdDispatchIndirect) X(EndCommandBuffer) X(CreateFence) X(DestroyFence) X(ResetFences) X(QueueSubmit) X(WaitForFences)

struct gpu_api {
#define FIELD(name) PFN_vk##name name;
    GPU_FUNCTIONS(FIELD)
#undef FIELD
};

enum { pipeline_cache_slots = 8, recording_cache_slots = 2, gpu_workgroup_width = 64, result_cache_limit = 32 * 1024 * 1024 };
enum { submission_credit_limit = 64, submission_chain_limit = 16, independent_credit_reserve = 8 };
enum gpu_credit { no_credit, shared_credit, reserved_credit };
enum { batch_scratch_limit = 64 * 1024 * 1024, idle_batch_scratch_slots = 2 };

struct gpu_pipeline {
    VkDescriptorSetLayout set_layout;
    VkPipelineLayout layout;
    VkPipeline pipeline;
    atomic_ulong references;
    const char *entry; /* internal entry-point literal */
    unsigned long image_bytes, identity;
    uint64_t creation_ns;
    uint32_t image[];
};

struct gpu_recording {
    VkDescriptorPool descriptors;
    VkDescriptorSet sets[2];
    VkCommandPool commands;
    VkCommandBuffer command;
    VkFence fence;
    struct gpu_pipeline *pipeline; /* owned while idle */
};

struct gpu_submission;

struct gpu_completion_worker {
    struct linea_park park;
    struct gpu_submission *job;
    int stopping;
};

enum gpu_batch_traversal { batch_direct, batch_materialized, batch_classified, batch_combined, batch_traversal_count };
enum { workgroup_plan_slots = 8, workgroup_variants = 3 };

enum {
    matrix_plan_slots = 8,
    matrix_content_slots = 16,
    execution_samples = 3,
    execution_variant_limit = batch_traversal_count * workgroup_variants,
    execution_preparation_delay_limit = 64,
    execution_probe_interval_windows = 4,
    matrix_plan_trials = 2 * (1 + execution_samples),
    matrix_probe_delay_limit = 8 * matrix_plan_trials,
};

static const uint32_t workgroup_widths[workgroup_variants] = {gpu_workgroup_width, 32, 128};

struct gpu_execution_preparation {
    unsigned delay, skip;
};

/* The variant order and calibration policy are shared by every kernel
 * family. Keys and non-timing evidence belong to each family. */
struct gpu_execution_plan {
    uint64_t elapsed[execution_variant_limit][execution_samples];
    uint64_t validation[execution_samples], recent_regular[execution_samples], regular_budget;
    uint64_t probes[execution_variant_limit][execution_samples];
    struct gpu_execution_preparation preparation[execution_variant_limit];
    unsigned trained[execution_variant_limit], sampled_probes[execution_variant_limit];
    unsigned trials, winner, until_validation, validations, next_regular;
    unsigned next_trial, until_budget, until_probe, next_probe, enabled;
};

enum gpu_execution_measurement { execution_calibration, execution_budget, execution_validation, execution_probe };

struct gpu_execution_sample {
    struct gpu_execution_plan *plan;
    uint64_t started;
    unsigned count, choice;
    enum gpu_execution_measurement mode;
};

enum gpu_pipeline_kind { pipeline_map, pipeline_uniform, pipeline_reduce, pipeline_zip, pipeline_matrix, pipeline_outer };

struct gpu_pipeline_stage {
    enum gpu_pipeline_kind kind;
    unsigned long kernel, scalar_bits, map_kernel, combine_kernel;
    unsigned long right, rows, inner, columns;
};

enum { pipeline_policy_slots = 4 };

struct gpu_pipeline_policy {
    struct gpu_pipeline_stage stages[LINEA_GPU_PIPELINE_BATCH_LIMIT];
    unsigned long elements, length;
    unsigned alternatives;
    uint64_t creation_ns;
    struct gpu_execution_plan policy;
    struct gpu_execution_preparation classifier_recovery[execution_variant_limit];
};

struct gpu_workgroup_plan {
    unsigned long pipeline, columns;
    uint32_t rows;
    struct gpu_execution_plan policy;
};

struct gpu_matrix_key {
    unsigned long pipeline;
    uint32_t rows, inner, columns, minimum;
};

struct gpu_matrix_plan {
    struct gpu_matrix_key key;
    struct gpu_execution_plan policy;
    unsigned misses, delay, skip;
};

enum gpu_matrix_evidence { matrix_unknown, matrix_admitted, matrix_rejected };

struct gpu_matrix_contents {
    struct gpu_matrix_key key;
    unsigned long left, right;
    enum gpu_matrix_evidence evidence;
};

struct gpu_admission_waiter {
    struct gpu_admission_waiter *previous, *next;
    struct gpu_submission *head;
};

struct gpu_admission_queue {
    struct gpu_admission_waiter *first, *last;
};

static void admission_append(struct gpu_admission_queue *queue, struct gpu_admission_waiter *waiter) {
    waiter->previous = queue->last;
    if (waiter->previous) waiter->previous->next = waiter;
    else queue->first = waiter;
    queue->last = waiter;
}

static void admission_remove(struct gpu_admission_queue *queue, struct gpu_admission_waiter *waiter) {
    if (waiter->previous) waiter->previous->next = waiter->next;
    else queue->first = waiter->next;
    if (waiter->next) waiter->next->previous = waiter->previous;
    else queue->last = waiter->previous;
}

struct gpu_device {
    void *library;
    struct gpu_api api;
    VkInstance instance;
    VkPhysicalDevice physical;
    VkDevice logical;
    VkQueue queue;
    uint32_t family;
    enum { f32_software, f32_guarded, f32_native } float_mode;
    int f32_fma, f64_native, f32_f64_native, shader_int64;
    VkPhysicalDeviceProperties properties;
    VkPhysicalDeviceMemoryProperties memory;
    pthread_mutex_t references_lock;
    pthread_mutex_t queue_lock;
    pthread_mutex_t pipeline_lock;
    struct gpu_pipeline *pipelines[pipeline_cache_slots];
    unsigned next_pipeline;
    unsigned long next_pipeline_identity;
    unsigned long references;
    /* Idle slots are guarded by references_lock and own no device reference. */
    struct gpu_recording idle_recordings[recording_cache_slots];
    struct gpu_completion_worker *idle_worker;
    struct gpu_buffer *idle_result;
    struct gpu_workgroup_plan workgroups[workgroup_plan_slots];
    unsigned next_workgroup;
    struct gpu_pipeline_policy pipeline_policies[pipeline_policy_slots];
    unsigned next_pipeline_policy;
    struct gpu_matrix_plan matrix_plans[matrix_plan_slots];
    struct gpu_matrix_contents matrix_contents[matrix_content_slots];
    unsigned next_matrix_plan, next_matrix_content;
    unsigned long next_content_identity, active_submissions;
    struct gpu_submission *execution_sample;
    struct linea_park storage_changed;
    struct linea_park credits_changed;
    /* Guarded by storage_changed. Idle scratch owns no device reference. */
    struct gpu_buffer *idle_batch_scratch[idle_batch_scratch_slots];
    unsigned long batch_scratch_bytes; /* active and idle Vulkan allocations */
    struct gpu_admission_queue scratch_waiters;
    /* Guarded by credits_changed. Callers keep their waiter and chain alive. */
    struct gpu_admission_queue credit_waiters;
    unsigned submission_credits, shared_submission_credits;
    atomic_int terminal;
};

struct gpu_buffer {
    struct gpu_device *device;
    VkBuffer buffer;
    VkDeviceMemory memory;
    void *mapped;
    unsigned long bytes;
    unsigned long references;
    unsigned long in_flight;
    unsigned long content_identity; /* zero until a plan observes current contents */
    int reusable_result;
    struct gpu_arena *arena;
    struct gpu_buffer *block, *next, *reuse_next;
    unsigned long offset, capacity, allocated, cursor;
};

struct gpu_arena {
    struct gpu_device *device;
    struct gpu_buffer *blocks, *views, *current;
    unsigned long limit, committed, pending;
    int draining;
};

static long gpu_error(VkResult status) {
    if (status == VK_ERROR_OUT_OF_HOST_MEMORY || status == VK_ERROR_OUT_OF_DEVICE_MEMORY) return -ENOMEM;
    if (status == VK_ERROR_FEATURE_NOT_PRESENT || status == VK_ERROR_INCOMPATIBLE_DRIVER) return -ENODEV;
    return -EIO;
}

/* The cache and each submission own separate references. Eviction may
 * therefore overlap command recording and execution. */
static void pipeline_release(struct gpu_device *d, struct gpu_pipeline *p) {
    if (!p || atomic_fetch_sub(&p->references, 1) != 1) return;
    if (p->pipeline) d->api.DestroyPipeline(d->logical, p->pipeline, NULL);
    if (p->layout) d->api.DestroyPipelineLayout(d->logical, p->layout, NULL);
    if (p->set_layout) d->api.DestroyDescriptorSetLayout(d->logical, p->set_layout, NULL);
    free(p);
}

static void buffer_destroy(struct gpu_device *d, struct gpu_buffer *b) {
    if (!b) return;
    if (b->mapped) d->api.UnmapMemory(d->logical, b->memory);
    if (b->buffer) d->api.DestroyBuffer(d->logical, b->buffer, NULL);
    if (b->memory) d->api.FreeMemory(d->logical, b->memory, NULL);
    free(b);
}

static void destroy_idle_scratch(struct gpu_device *d, struct gpu_buffer *buffer) {
    if (!buffer) return;
    if (buffer->references || buffer->in_flight || buffer->arena || d->batch_scratch_bytes < buffer->allocated) abort();
    const unsigned long charged = buffer->allocated;
    buffer_destroy(d, buffer);
    d->batch_scratch_bytes -= charged;
}

static void evict_idle_scratch(struct gpu_device *d) {
    for (unsigned i = 0; i < idle_batch_scratch_slots; ++i) {
        destroy_idle_scratch(d, d->idle_batch_scratch[i]);
        d->idle_batch_scratch[i] = NULL;
    }
}

static void recording_destroy(struct gpu_device *d, struct gpu_recording *r) {
    if (r->fence) d->api.DestroyFence(d->logical, r->fence, NULL);
    if (r->commands) d->api.DestroyCommandPool(d->logical, r->commands, NULL);
    if (r->descriptors) d->api.DestroyDescriptorPool(d->logical, r->descriptors, NULL);
    pipeline_release(d, r->pipeline);
}

static void device_destroy(struct gpu_device *d) {
    if (d->submission_credits || d->shared_submission_credits || d->credit_waiters.first || d->scratch_waiters.first) abort();
    struct gpu_completion_worker *worker = d->idle_worker;
    if (worker) {
        /* The worker owns its park and frees it after observing shutdown.
         * It may be the thread that just released the last device reference. */
        linea_park_lock(&worker->park);
        worker->stopping = 1;
        linea_unpark(&worker->park);
        linea_park_unlock(&worker->park);
    }
    for (unsigned i = 0; i < recording_cache_slots; ++i) recording_destroy(d, &d->idle_recordings[i]);
    buffer_destroy(d, d->idle_result);
    evict_idle_scratch(d);
    if (d->batch_scratch_bytes) abort();
    for (unsigned i = 0; i < pipeline_cache_slots; ++i) pipeline_release(d, d->pipelines[i]);
    if (pthread_mutex_destroy(&d->pipeline_lock) != 0) abort();
    if (d->logical) d->api.DestroyDevice(d->logical, NULL);
    if (d->instance) d->api.DestroyInstance(d->instance, NULL);
    if (d->library) dlclose(d->library);
    if (pthread_mutex_destroy(&d->queue_lock) != 0) abort();
    if (pthread_mutex_destroy(&d->references_lock) != 0) abort();
    linea_park_destroy(&d->storage_changed);
    linea_park_destroy(&d->credits_changed);
    free(d);
}

static void device_retain(struct gpu_device *d) {
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (d->references == ULONG_MAX) abort();
    ++d->references;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
}

/* A strict mixed entry requests the same mode at both widths. Every
 * independence level permits that pairing when both widths support it. */
static int supports_common_float_mode(VkShaderFloatControlsIndependence independence,
                                      VkBool32 narrow, VkBool32 wide) {
    switch (independence) {
    case VK_SHADER_FLOAT_CONTROLS_INDEPENDENCE_NONE:
    case VK_SHADER_FLOAT_CONTROLS_INDEPENDENCE_32_BIT_ONLY:
    case VK_SHADER_FLOAT_CONTROLS_INDEPENDENCE_ALL:
        return narrow && wide;
    default:
        return 0;
    }
}

int linea_gpu_supports_int64(unsigned long device) {
    const struct gpu_device *d = (const struct gpu_device *)(uintptr_t)device;
    return d->shader_int64;
}

void linea_gpu_close(unsigned long device) {
    struct gpu_device *d = (struct gpu_device *)(uintptr_t)device;
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    int last = --d->references == 0;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    if (last) device_destroy(d);
}

/* Serialize loss with acquiring and returning idle resources. Operations
 * already admitted at loss retain their resources until the driver settles. */
static void device_mark_lost_locked(struct gpu_device *d) {
    if (atomic_exchange(&d->terminal, 1)) return;
    linea_park_lock(&d->credits_changed);
    linea_unpark(&d->credits_changed);
    linea_park_unlock(&d->credits_changed);
}

static void device_mark_lost(struct gpu_device *d) {
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    device_mark_lost_locked(d);
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
}

static int has_extension(const VkExtensionProperties *list, uint32_t count, const char *name) {
    for (uint32_t i = 0; i < count; ++i)
        if (strcmp(list[i].extensionName, name) == 0) return 1;
    return 0;
}

long linea_gpu_open(void) {
    struct gpu_device *d = calloc(1, sizeof(*d));
    if (!d) return -ENOMEM;
    int lock_status = pthread_mutex_init(&d->references_lock, NULL);
    if (lock_status != 0) { free(d); return -lock_status; }
    lock_status = pthread_mutex_init(&d->queue_lock, NULL);
    if (lock_status != 0) {
        if (pthread_mutex_destroy(&d->references_lock) != 0) abort();
        free(d);
        return -lock_status;
    }
    lock_status = linea_park_init(&d->storage_changed);
    if (lock_status != 0) { pthread_mutex_destroy(&d->queue_lock); pthread_mutex_destroy(&d->references_lock); free(d); return -lock_status; }
    lock_status = linea_park_init(&d->credits_changed);
    if (lock_status != 0) {
        linea_park_destroy(&d->storage_changed);
        pthread_mutex_destroy(&d->queue_lock);
        pthread_mutex_destroy(&d->references_lock);
        free(d);
        return -lock_status;
    }
    lock_status = pthread_mutex_init(&d->pipeline_lock, NULL);
    if (lock_status != 0) {
        linea_park_destroy(&d->credits_changed);
        linea_park_destroy(&d->storage_changed);
        pthread_mutex_destroy(&d->queue_lock);
        pthread_mutex_destroy(&d->references_lock);
        free(d);
        return -lock_status;
    }
    d->references = 1;
    atomic_init(&d->terminal, 0);
    long error = -ENODEV;
    VkExtensionProperties *extensions = NULL;
    VkPhysicalDevice *devices = NULL;
    /* Prefer the deployment machine's standard loader. A build-pinned Nix
     * path is only a development fallback; it must not tie shipped programs
     * to the build host's store. A present loader's errors remain errors. */
    d->library = dlopen(GPU_VULKAN_SONAME, RTLD_NOW | RTLD_LOCAL);
#ifdef LINEA_VULKAN_LIBRARY
    if (!d->library && strcmp(GPU_VULKAN_SONAME, LINEA_VULKAN_LIBRARY) != 0)
        d->library = dlopen(LINEA_VULKAN_LIBRARY, RTLD_NOW | RTLD_LOCAL);
#endif
    if (!d->library) goto fail;
#define LOAD(name) do { \
    void *symbol = dlsym(d->library, "vk" #name); \
    if (!symbol || sizeof(symbol) != sizeof(d->api.name)) goto fail; \
    memcpy(&d->api.name, &symbol, sizeof(symbol)); \
} while (0);
    GPU_FUNCTIONS(LOAD)
#undef LOAD
    uint32_t loader_version = 0;
    VkResult r = d->api.EnumerateInstanceVersion(&loader_version);
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    if (VK_API_VERSION_VARIANT(loader_version) != 0 || loader_version < VK_API_VERSION_1_1) goto fail;
    /* Vulkan 1.1 supplies the instance queries needed for device selection.
     * Use 1.2 core features only when the instance can request 1.2. */
    const uint32_t application_version =
        loader_version >= VK_API_VERSION_1_2 ? VK_API_VERSION_1_2 : VK_API_VERSION_1_1;
    uint32_t count = 0;
    r = d->api.EnumerateInstanceExtensionProperties(NULL, &count, NULL);
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    extensions = calloc(count ? count : 1, sizeof(*extensions));
    if (!extensions) { error = -ENOMEM; goto fail; }
    r = d->api.EnumerateInstanceExtensionProperties(NULL, &count, extensions);
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    const char *portability = VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME;
    int portable = has_extension(extensions, count, portability);
    free(extensions); extensions = NULL;
    VkApplicationInfo app = { .sType = VK_STRUCTURE_TYPE_APPLICATION_INFO,
        .pApplicationName = "Linea", .apiVersion = application_version };
    VkInstanceCreateInfo instance = { .sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
        .pApplicationInfo = &app, .enabledExtensionCount = portable ? 1u : 0u,
        .ppEnabledExtensionNames = &portability,
        .flags = portable ? VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR : 0u };
    VkInstance made_instance;
    r = d->api.CreateInstance(&instance, NULL, &made_instance);
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    d->instance = made_instance;
    count = 0;
    r = d->api.EnumeratePhysicalDevices(d->instance, &count, NULL);
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    if (!count) goto fail;
    devices = calloc(count, sizeof(*devices));
    if (!devices) { error = -ENOMEM; goto fail; }
    r = d->api.EnumeratePhysicalDevices(d->instance, &count, devices);
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    for (uint32_t i = 0; i < count && !d->physical; ++i) {
        VkPhysicalDeviceProperties p;
        d->api.GetPhysicalDeviceProperties(devices[i], &p);
        if (p.apiVersion < VK_API_VERSION_1_1 ||
            (p.deviceType != VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU &&
             p.deviceType != VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU)) continue;
#if defined(__APPLE__)
        if (p.vendorID != 0x106b) continue;
#endif
        uint32_t n = 0;
        d->api.GetPhysicalDeviceQueueFamilyProperties(devices[i], &n, NULL);
        VkQueueFamilyProperties *queues = calloc(n ? n : 1, sizeof(*queues));
        if (!queues) { error = -ENOMEM; goto fail; }
        d->api.GetPhysicalDeviceQueueFamilyProperties(devices[i], &n, queues);
        for (uint32_t j = 0; j < n; ++j) {
            if (queues[j].queueCount && (queues[j].queueFlags & VK_QUEUE_COMPUTE_BIT)) {
                d->physical = devices[i];
                d->family = j;
                d->properties = p;
                break;
            }
        }
        free(queues);
    }
    free(devices); devices = NULL;
    if (!d->physical) goto fail;
    d->api.GetPhysicalDeviceMemoryProperties(d->physical, &d->memory);
    count = 0;
    r = d->api.EnumerateDeviceExtensionProperties(d->physical, NULL, &count, NULL);
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    extensions = calloc(count ? count : 1, sizeof(*extensions));
    if (!extensions) { error = -ENOMEM; goto fail; }
    r = d->api.EnumerateDeviceExtensionProperties(d->physical, NULL, &count, extensions);
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    const char *subset = "VK_KHR_portability_subset";
    const char *float_controls = VK_KHR_SHADER_FLOAT_CONTROLS_EXTENSION_NAME;
    const char *enabled[4];
    uint32_t enabled_count = 0;
    if (has_extension(extensions, count, subset)) enabled[enabled_count++] = subset;
    const int core_float_controls = application_version >= VK_API_VERSION_1_2 &&
        d->properties.apiVersion >= VK_API_VERSION_1_2;
    VkPhysicalDeviceFloatControlsProperties controls = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FLOAT_CONTROLS_PROPERTIES };
    if (core_float_controls || has_extension(extensions, count, float_controls)) {
        VkPhysicalDeviceProperties2 properties = {
            .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, .pNext = &controls };
        d->api.GetPhysicalDeviceProperties2(d->physical, &properties);
        if (controls.shaderRoundingModeRTEFloat32 && controls.shaderSignedZeroInfNanPreserveFloat32)
            d->float_mode = controls.shaderDenormPreserveFloat32 ? f32_native : f32_guarded;
    }
    const char *float_controls2 = VK_KHR_SHADER_FLOAT_CONTROLS_2_EXTENSION_NAME;
    const char *shader_fma = VK_KHR_SHADER_FMA_EXTENSION_NAME;
    VkPhysicalDeviceShaderFmaFeaturesKHR fma = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FMA_FEATURES_KHR };
    VkPhysicalDeviceShaderFloatControls2FeaturesKHR controls2 = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FLOAT_CONTROLS_2_FEATURES_KHR, .pNext = &fma };
    const int query_fma = d->float_mode != f32_software &&
        has_extension(extensions, count, float_controls2) && has_extension(extensions, count, shader_fma);
    VkPhysicalDeviceFeatures2 features = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, .pNext = query_fma ? &controls2 : NULL };
    d->api.GetPhysicalDeviceFeatures2(d->physical, &features);
    d->shader_int64 = features.features.shaderInt64 != VK_FALSE;
    d->f64_native = features.features.shaderFloat64 &&
        controls.shaderRoundingModeRTEFloat64 && controls.shaderSignedZeroInfNanPreserveFloat64 &&
        controls.shaderDenormPreserveFloat64;
    d->f32_f64_native = d->f64_native && d->float_mode == f32_native &&
        supports_common_float_mode(controls.denormBehaviorIndependence,
            controls.shaderDenormPreserveFloat32, controls.shaderDenormPreserveFloat64) &&
        supports_common_float_mode(controls.roundingModeIndependence,
            controls.shaderRoundingModeRTEFloat32, controls.shaderRoundingModeRTEFloat64);
    if (!core_float_controls && (d->float_mode != f32_software || d->f64_native))
        enabled[enabled_count++] = float_controls;
    if (query_fma && controls2.shaderFloatControls2 && fma.shaderFmaFloat32) {
        d->f32_fma = 1;
        fma.shaderFmaFloat16 = VK_FALSE;
        fma.shaderFmaFloat64 = VK_FALSE;
        enabled[enabled_count++] = float_controls2;
        enabled[enabled_count++] = shader_fma;
    }
    free(extensions); extensions = NULL;
    float priority = 1.0f;
    VkDeviceQueueCreateInfo queue = { .sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
        .queueFamilyIndex = d->family, .queueCount = 1, .pQueuePriorities = &priority };
    const VkPhysicalDeviceFeatures enabled_features = {
        .shaderFloat64 = d->f64_native ? VK_TRUE : VK_FALSE,
        .shaderInt64 = d->shader_int64 ? VK_TRUE : VK_FALSE };
    VkDeviceCreateInfo device = { .sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
        .pNext = d->f32_fma ? &controls2 : NULL, .pEnabledFeatures = &enabled_features,
        .queueCreateInfoCount = 1, .pQueueCreateInfos = &queue,
        .enabledExtensionCount = enabled_count, .ppEnabledExtensionNames = enabled };
    VkDevice made_device;
    r = d->api.CreateDevice(d->physical, &device, NULL, &made_device);
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    d->logical = made_device;
    d->api.GetDeviceQueue(d->logical, d->family, 0, &d->queue);
    if ((uintptr_t)d > LONG_MAX) { error = -EOVERFLOW; goto fail; }
    return (long)(uintptr_t)d;
fail:
    free(extensions);
    free(devices);
    device_destroy(d);
    return error;
}

void linea_gpu_buffer_drop(unsigned long buffer) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)buffer;
    struct gpu_device *d = b->device;
    if (b->arena) return;
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    int last = --b->references == 0;
    struct gpu_buffer *retired = b;
    if (last && !atomic_load(&d->terminal) && b->reusable_result && b->allocated <= result_cache_limit) {
        if (b->in_flight) abort();
        retired = d->idle_result;
        d->idle_result = b;
    }
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    if (!last) return;
    buffer_destroy(d, retired);
    linea_gpu_close((unsigned long)(uintptr_t)d);
}

/* Empty descriptors still need backing bytes, and an arena may lend the
 * same physical block to both narrow and wide tensor views. */
static unsigned long storage_extent(const struct gpu_device *d, unsigned long bytes) {
    return bytes ? bytes : (d->shader_int64 || d->f64_native ? 8 : 4);
}

static long buffer_new_with_usage(unsigned long device, unsigned long bytes, unsigned long budget,
                                  VkBufferUsageFlags usage, long budget_error, VkDeviceSize *required) {
    struct gpu_device *d = (struct gpu_device *)(uintptr_t)device;
    unsigned long extent = storage_extent(d, bytes);
    if (extent > d->properties.limits.maxStorageBufferRange) return -EOVERFLOW;
    /* Make the idle allocation available before asking the driver for more
     * memory, including allocations on behalf of a different owner. */
    if (usage == VK_BUFFER_USAGE_STORAGE_BUFFER_BIT) {
        if (pthread_mutex_lock(&d->references_lock) != 0) abort();
        struct gpu_buffer *idle = d->idle_result;
        d->idle_result = NULL;
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
        buffer_destroy(d, idle);
    }
    struct gpu_buffer *b = calloc(1, sizeof(*b));
    if (!b) return -ENOMEM;
    device_retain(d);
    b->device = d;
    b->bytes = bytes;
    b->capacity = extent;
    b->references = 1;
    long error = -ENOMEM;
    VkBufferCreateInfo info = { .sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
        .size = extent, .usage = usage,
        .sharingMode = VK_SHARING_MODE_EXCLUSIVE };
    VkBuffer made_buffer;
    VkResult r = d->api.CreateBuffer(d->logical, &info, NULL, &made_buffer);
    if (r != VK_SUCCESS) { if (r == VK_ERROR_DEVICE_LOST) device_mark_lost(d); error = gpu_error(r); goto fail; }
    b->buffer = made_buffer;
    VkMemoryRequirements requirements;
    d->api.GetBufferMemoryRequirements(d->logical, b->buffer, &requirements);
    if (requirements.size > budget || requirements.size > ULONG_MAX) {
        if (required) *required = requirements.size;
        error = budget_error; goto fail;
    }
    b->allocated = (unsigned long)requirements.size;
    uint32_t memory_type = UINT32_MAX;
    for (uint32_t i = 0; i < d->memory.memoryTypeCount; ++i) {
        if ((requirements.memoryTypeBits & (1u << i)) &&
            (d->memory.memoryTypes[i].propertyFlags & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT)) {
            memory_type = i;
            break;
        }
    }
    if (memory_type == UINT32_MAX) { error = -ENODEV; goto fail; }
    VkMemoryAllocateInfo allocation = { .sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
        .allocationSize = requirements.size, .memoryTypeIndex = memory_type };
    VkDeviceMemory made_memory;
    r = d->api.AllocateMemory(d->logical, &allocation, NULL, &made_memory);
    if (r != VK_SUCCESS) { if (r == VK_ERROR_DEVICE_LOST) device_mark_lost(d); error = gpu_error(r); goto fail; }
    b->memory = made_memory;
    r = d->api.BindBufferMemory(d->logical, b->buffer, b->memory, 0);
    if (r != VK_SUCCESS) { if (r == VK_ERROR_DEVICE_LOST) device_mark_lost(d); error = gpu_error(r); goto fail; }
    void *made_mapping;
    r = d->api.MapMemory(d->logical, b->memory, 0, VK_WHOLE_SIZE, 0, &made_mapping);
    if (r != VK_SUCCESS) { if (r == VK_ERROR_DEVICE_LOST) device_mark_lost(d); error = gpu_error(r); goto fail; }
    b->mapped = made_mapping;
    if ((uintptr_t)b > LONG_MAX) { error = -EOVERFLOW; goto fail; }
    return (long)(uintptr_t)b;
fail:
    linea_gpu_buffer_drop((unsigned long)(uintptr_t)b);
    return error;
}

static long buffer_new(unsigned long device, unsigned long bytes, unsigned long budget) {
    return buffer_new_with_usage(device, bytes, budget, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, -ENOMEM, NULL);
}

long linea_gpu_buffer_new(unsigned long device, unsigned long bytes) {
    struct gpu_device *d = (struct gpu_device *)(uintptr_t)device;
    linea_park_lock(&d->storage_changed);
    long result = atomic_load(&d->terminal) ? -EIO : buffer_new(device, bytes, ULONG_MAX);
    linea_park_unlock(&d->storage_changed);
    return result;
}

static unsigned long gcd(unsigned long a, unsigned long b) {
    while (b) { unsigned long rem = a % b; a = b; b = rem; }
    return a;
}
static int view_alignment(struct gpu_device *d, unsigned long *answer) {
    unsigned long alignment = storage_extent(d, 0);
    VkDeviceSize limits[2] = { d->properties.limits.minStorageBufferOffsetAlignment,
        d->properties.limits.nonCoherentAtomSize };
    for (unsigned i = 0; i < 2; ++i) {
        if (limits[i] > ULONG_MAX) return 0;
        unsigned long part = (unsigned long)limits[i];
        if (!part) part = 1;
        unsigned long factor = part / gcd(alignment, part);
        if (alignment > ULONG_MAX / factor) return 0;
        alignment *= factor;
    }
    *answer = alignment; return 1;
}
long linea_gpu_arena_new(unsigned long device, unsigned long limit) {
    struct gpu_device *d = (struct gpu_device *)(uintptr_t)device;
    struct gpu_arena *a = calloc(1, sizeof(*a));
    if (!a) return -ENOMEM;
    if ((uintptr_t)a > LONG_MAX) { free(a); return -EOVERFLOW; }
    device_retain(d); a->device = d; a->limit = limit;
    return (long)(uintptr_t)a;
}
long linea_gpu_arena_buffer_new(unsigned long arena, unsigned long bytes) {
    struct gpu_arena *a = (struct gpu_arena *)(uintptr_t)arena;
    struct gpu_device *d = a->device;
    unsigned long alignment, extent = storage_extent(d, bytes);
    if (extent > d->properties.limits.maxStorageBufferRange || !view_alignment(d, &alignment)) return -EOVERFLOW;
    linea_park_lock(&d->storage_changed);
    long result = -ENOMEM;
    if (atomic_load(&d->terminal)) { result = -EIO; goto done; }
    if (a->draining) { result = -EBUSY; goto done; }
    struct gpu_buffer *view = calloc(1, sizeof(*view));
    if (!view) goto done;
    if ((uintptr_t)view > LONG_MAX) { free(view); result = -EOVERFLOW; goto done; }
    struct gpu_buffer *block;
    unsigned long offset = 0;
    /* The reuse chain advances monotonically per epoch: successful reservations
     * visit each retained block at most once, then use the current block. */
    for (block = a->current; block; block = block->reuse_next) {
        unsigned long gap = (alignment - block->cursor % alignment) % alignment;
        if (gap > block->capacity - block->cursor) continue;
        offset = block->cursor + gap;
        if (extent <= block->capacity - offset) break;
    }
    if (!block) {
        unsigned long remaining = a->limit - a->committed;
        unsigned long preferred = a->committed < 65536 ? 65536 : a->committed;
        if (preferred < extent) preferred = extent;
        if (preferred > remaining) preferred = remaining;
        if (preferred > d->properties.limits.maxStorageBufferRange) preferred = d->properties.limits.maxStorageBufferRange;
        if (preferred < extent) { free(view); goto done; }
        result = buffer_new((unsigned long)(uintptr_t)d, preferred, remaining);
        /* Preferred growth is an optimization: budget padding or recoverable
         * host/device allocation failure may still permit the exact extent. */
        if (result == -ENOMEM && preferred != extent)
            result = buffer_new((unsigned long)(uintptr_t)d, extent, remaining);
        if (result < 0) { free(view); goto done; }
        block = (struct gpu_buffer *)(uintptr_t)result;
        block->next = a->blocks; a->blocks = block;
        a->committed += block->allocated; offset = 0;
    }
    /* Commit only after metadata and all Vulkan setup succeed. Atom alignment
     * of the next start reserves the current view's entire cache atom. */
    a->current = block;
    block->cursor = offset + extent;
    view->device = d; view->arena = a; view->block = block;
    view->buffer = block->buffer; view->memory = block->memory;
    view->mapped = (unsigned char *)block->mapped + offset;
    view->offset = offset; view->bytes = bytes; view->allocated = block->allocated;
    view->next = a->views; a->views = view;
    result = (long)(uintptr_t)view;
done:
    linea_park_unlock(&d->storage_changed); return result;
}
static void arena_rewind(struct gpu_arena *a) {
    while (a->views) { struct gpu_buffer *next = a->views->next; free(a->views); a->views = next; }
    for (struct gpu_buffer *b = a->blocks; b; b = b->next) { b->cursor = 0; b->reuse_next = b->next; }
    a->current = a->blocks;
}
long linea_gpu_arena_reset(unsigned long arena) {
    struct gpu_arena *a = (struct gpu_arena *)(uintptr_t)arena;
    struct gpu_device *d = a->device;
    linea_park_lock(&d->storage_changed);
    while (a->draining) (void)linea_park(&d->storage_changed, 0);
    a->draining = 1;
    while (a->pending) (void)linea_park(&d->storage_changed, 0);
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    arena_rewind(a);
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    a->draining = 0; long result = atomic_load(&d->terminal) ? -EIO : 0;
    linea_unpark(&d->storage_changed);
    linea_park_unlock(&d->storage_changed); return result;
}
void linea_gpu_arena_drop(unsigned long arena) {
    struct gpu_arena *a = (struct gpu_arena *)(uintptr_t)arena;
    struct gpu_device *d = a->device;
    (void)linea_gpu_arena_reset(arena);
    while (a->blocks) { struct gpu_buffer *next = a->blocks->next;
        linea_gpu_buffer_drop((unsigned long)(uintptr_t)a->blocks); a->blocks = next; }
    free(a); linea_gpu_close((unsigned long)(uintptr_t)d);
}
static VkMappedMemoryRange cache_range(struct gpu_buffer *b, unsigned long bytes) {
    unsigned long atom = (unsigned long)b->device->properties.limits.nonCoherentAtomSize;
    if (!atom) atom = 1;
    unsigned long start = b->offset - b->offset % atom;
    unsigned long end = b->offset + bytes;
    unsigned long gap = (atom - end % atom) % atom;
    end += gap < b->allocated - end ? gap : b->allocated - end;
    return (VkMappedMemoryRange){ .sType = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE,
        .memory = b->memory, .offset = start, .size = end - start };
}

/* A host access and the reservation of a submission are one decision under
 * the device lock. The certified caller still keeps its buffer owner alive;
 * this guard serializes activity, not the lifetime of an unowned C handle. */
static int buffer_access_begin(struct gpu_buffer *b) {
    struct gpu_device *d = b->device;
    linea_park_lock(&d->storage_changed);
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (!b->in_flight) return 1;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    linea_park_unlock(&d->storage_changed);
    return 0;
}

static long buffer_access_end(struct gpu_buffer *b, VkResult result) {
    struct gpu_device *d = b->device;
    if (result == VK_ERROR_DEVICE_LOST) device_mark_lost_locked(d);
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    linea_park_unlock(&d->storage_changed);
    return result == VK_SUCCESS ? 0 : gpu_error(result);
}

static long buffer_write(unsigned long buffer, const void *source, unsigned long bytes, int boolean_words) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)buffer;
    if (bytes > b->bytes) return -EINVAL;
    if (!bytes) return 0;
    if (!buffer_access_begin(b)) return -EBUSY;
    b->content_identity = 0;
    if (boolean_words) {
        const unsigned char *input = source;
        for (unsigned long i = 0; i < bytes / sizeof(uint32_t); i++) {
            uint32_t word = input[i] != 0;
            memcpy((unsigned char *)b->mapped + i * sizeof(word), &word, sizeof(word));
        }
    } else memcpy(b->mapped, source, bytes);
    VkMappedMemoryRange range = cache_range(b, bytes);
    VkResult r = b->device->api.FlushMappedMemoryRanges(b->device->logical, 1, &range);
    return buffer_access_end(b, r);
}

static long buffer_read(unsigned long buffer, void *destination, unsigned long bytes, int boolean_words) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)buffer;
    if (bytes > b->bytes) return -EINVAL;
    if (!bytes) return 0;
    if (!buffer_access_begin(b)) return -EBUSY;
    VkMappedMemoryRange range = cache_range(b, bytes);
    VkResult r = b->device->api.InvalidateMappedMemoryRanges(b->device->logical, 1, &range);
    if (r == VK_SUCCESS) {
        if (boolean_words) {
            unsigned char *output = destination;
            for (unsigned long i = 0; i < bytes / sizeof(uint32_t); i++) {
                uint32_t word;
                memcpy(&word, (const unsigned char *)b->mapped + i * sizeof(word), sizeof(word));
                output[i] = word != 0;
            }
        } else memcpy(destination, b->mapped, bytes);
    }
    return buffer_access_end(b, r);
}

long linea_gpu_buffer_write(unsigned long buffer, const void *source, unsigned long bytes) {
    return buffer_write(buffer, source, bytes, 0);
}

long linea_gpu_buffer_read(unsigned long buffer, void *destination, unsigned long bytes) {
    return buffer_read(buffer, destination, bytes, 0);
}

struct gpu_classified_resources {
    struct gpu_pipeline *classifier, *tiled;
    struct gpu_buffer *arguments;
};

struct gpu_map_batch {
    struct gpu_classified_resources classified;
    struct gpu_matrix_contents matrix_contents;
    struct gpu_buffer *matrix_right;
    struct gpu_execution_preparation *classifier_recovery;
    struct gpu_buffer *scratch[2];
    struct gpu_pipeline *pipelines[LINEA_GPU_PIPELINE_BATCH_LIMIT];
    struct gpu_buffer *rights[LINEA_GPU_PIPELINE_BATCH_LIMIT];
    unsigned count, right_count;
};

struct gpu_submission {
    struct linea_park park;
    struct gpu_device *device;
    struct gpu_buffer *input;
    struct gpu_buffer *output;
    struct gpu_buffer *right;
    struct gpu_submission *predecessor;
    struct gpu_submission *right_predecessor;
    struct gpu_submission *successor; /* queued, with a completion reference */
    struct gpu_submission *credit_head; /* retained by every descendant */
    unsigned chain_credits; /* stored on the head, guarded by credits_changed */
    enum gpu_credit credit;
    unsigned long result_identity;
    struct gpu_pipeline *kernel;
    struct gpu_pipeline *classifier;
    struct gpu_pipeline *tiled;
    struct gpu_buffer *dispatch_arguments;
    struct gpu_recording recording;
    struct gpu_map_batch *batch;
    struct gpu_execution_sample timing;
    uint64_t batch_creation_ns;
    struct gpu_execution_preparation *optional_preparation;
    struct gpu_matrix_plan *matrix_plan;
    struct gpu_matrix_contents matrix_content;
    int matrix_inspect;
    unsigned references;
    int done;
    long status;
};

/* Dependent callers may use the shared capacity and each chain has a
 * smaller limit. Head submissions can also use the independent reserve. */
static enum gpu_credit submission_credit_available(const struct gpu_device *d, const struct gpu_submission *head) {
    if (d->submission_credits == submission_credit_limit) return no_credit;
    if (head && head->chain_credits == submission_chain_limit) return no_credit;
    if (d->shared_submission_credits < submission_credit_limit - independent_credit_reserve)
        return shared_credit;
    return head ? no_credit : reserved_credit;
}

static const struct gpu_admission_waiter *first_eligible_credit_waiter(const struct gpu_device *d) {
    for (const struct gpu_admission_waiter *waiter = d->credit_waiters.first; waiter; waiter = waiter->next)
        if (submission_credit_available(d, waiter->head)) return waiter;
    return NULL;
}

/* An eligible waiter has priority over later arrivals. An ineligible chain
 * does not delay independent work or other chains that can use free credit.
 * The credit lock never nests any other lock, including submission parks. */
static enum gpu_credit submission_acquire_credit(struct gpu_device *d, struct gpu_submission *head) {
    struct gpu_admission_waiter waiter = {.head = head};
    linea_park_lock(&d->credits_changed);
    if (d->credit_waiters.first || !submission_credit_available(d, head)) {
        admission_append(&d->credit_waiters, &waiter);
        while (!atomic_load(&d->terminal) && first_eligible_credit_waiter(d) != &waiter)
            (void)linea_park(&d->credits_changed, 0);
        admission_remove(&d->credit_waiters, &waiter);
    }
    const enum gpu_credit acquired = atomic_load(&d->terminal) ? no_credit : submission_credit_available(d, head);
    if (acquired) {
        ++d->submission_credits;
        if (acquired == shared_credit) ++d->shared_submission_credits;
        if (head) ++head->chain_credits;
        if (first_eligible_credit_waiter(d)) linea_unpark(&d->credits_changed);
    }
    linea_park_unlock(&d->credits_changed);
    return acquired;
}

static void submission_return_credit(struct gpu_device *d, struct gpu_submission *head, enum gpu_credit credit) {
    linea_park_lock(&d->credits_changed);
    if (!d->submission_credits || (head && !head->chain_credits)) abort();
    --d->submission_credits;
    if (credit == shared_credit) {
        if (!d->shared_submission_credits) abort();
        --d->shared_submission_credits;
    }
    if (head) --head->chain_credits;
    linea_unpark(&d->credits_changed);
    linea_park_unlock(&d->credits_changed);
}

static uint64_t execution_time(void) {
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) != 0 || now.tv_sec < 0) return 0;
    const uint64_t scale = UINT64_C(1000000000);
    if ((uint64_t)now.tv_sec > (UINT64_MAX - (uint64_t)now.tv_nsec) / scale) return 0;
    return (uint64_t)now.tv_sec * scale + (uint64_t)now.tv_nsec;
}

static unsigned long buffer_content_identity(struct gpu_device *d, struct gpu_buffer *buffer) {
    if (!buffer->content_identity && d->next_content_identity != ULONG_MAX)
        buffer->content_identity = ++d->next_content_identity;
    return buffer->content_identity;
}

static int matrix_keys_match(struct gpu_matrix_key a, struct gpu_matrix_key b) {
    return a.pipeline == b.pipeline && a.rows == b.rows && a.inner == b.inner &&
        a.columns == b.columns && a.minimum == b.minimum;
}

static struct gpu_matrix_contents *matrix_find_contents(struct gpu_device *d, struct gpu_matrix_contents key) {
    for (unsigned i = 0; i < matrix_content_slots; ++i) {
        struct gpu_matrix_contents *candidate = &d->matrix_contents[i];
        if (candidate->left == key.left && candidate->right == key.right &&
            matrix_keys_match(candidate->key, key.key)) return candidate;
    }
    return NULL;
}

static void matrix_remember_contents(struct gpu_device *d, struct gpu_matrix_contents key,
                                     enum gpu_matrix_evidence evidence) {
    struct gpu_matrix_contents *known = matrix_find_contents(d, key);
    if (!known) {
        known = &d->matrix_contents[d->next_matrix_content];
        d->next_matrix_content = (d->next_matrix_content + 1) % matrix_content_slots;
    }
    key.evidence = evidence;
    *known = key;
}

/* Repeatedly unsuitable inputs use regular GPU work with infrequent probes.
 * A successful sample clears the delay so a later eligible stream can train. */
static void matrix_missed_probe(struct gpu_matrix_plan *plan) {
    if (plan->misses < matrix_plan_trials) ++plan->misses;
    if (plan->misses == matrix_plan_trials) {
        if (!plan->delay) plan->delay = 1;
        else if (plan->delay < matrix_probe_delay_limit) plan->delay *= 2;
        plan->skip = plan->delay;
    }
}

static int matrix_range_admitted(const struct gpu_buffer *input, unsigned long bytes, uint32_t minimum) {
    const unsigned char *mapped = input->mapped;
    for (unsigned long offset = 0; offset < bytes; offset += sizeof(uint32_t)) {
        uint32_t word;
        memcpy(&word, mapped + offset, sizeof(word));
        const uint32_t magnitude = word & UINT32_C(0x7fffffff);
        if (magnitude && magnitude < minimum) return 0;
    }
    return 1;
}

/* Only an otherwise isolated original submission may inspect these pinned
 * inputs. Holding references_lock excludes new device reservations and host
 * writes while the previously completed device contents become host visible.
 * This compares regular-path samples with eligible tiled samples. The shader
 * classifier remains responsible for every tiled launch. */
static enum gpu_matrix_evidence matrix_regular_evidence(struct gpu_submission *s) {
    struct gpu_device *d = s->device;
    const struct gpu_matrix_key key = s->matrix_content.key;
    unsigned long left_bytes = (unsigned long)key.rows * key.inner * sizeof(uint32_t);
    const unsigned long right_bytes = (unsigned long)key.inner * key.columns * sizeof(uint32_t);
    const int aliased = s->input == s->right;
    if (aliased && right_bytes > left_bytes) left_bytes = right_bytes;
    const VkMappedMemoryRange ranges[] = { cache_range(s->input, left_bytes),
        cache_range(s->right, right_bytes) };
    VkResult r = d->api.InvalidateMappedMemoryRanges(d->logical, aliased ? 1 : 2, ranges);
    if (r == VK_ERROR_DEVICE_LOST) device_mark_lost_locked(d);
    if (r != VK_SUCCESS) return matrix_unknown;
    return matrix_range_admitted(s->input, left_bytes, key.minimum) &&
        (aliased || matrix_range_admitted(s->right, right_bytes, key.minimum))
        ? matrix_admitted : matrix_rejected;
}

static uint64_t execution_saturated_add(uint64_t left, uint64_t right) {
    return left > UINT64_MAX - right ? UINT64_MAX : left + right;
}

static uint64_t execution_median(const uint64_t samples[execution_samples]) {
    uint64_t left = samples[0], middle = samples[1], right = samples[2];
    if (left > middle) { uint64_t first = left; left = middle; middle = first; }
    if (middle > right) middle = right;
    return left > middle ? left : middle;
}

static unsigned execution_trials(unsigned count) {
    return (1 + execution_samples) * count;
}

static int execution_start_measurement(struct gpu_submission *s, struct gpu_execution_plan *plan,
                                       unsigned count, unsigned choice, enum gpu_execution_measurement mode) {
    const uint64_t started = execution_time();
    if (!started) return 0;
    s->timing = (struct gpu_execution_sample){ .plan = plan, .started = started,
        .count = count, .choice = choice, .mode = mode };
    s->device->execution_sample = s;
    return 1;
}

static uint64_t execution_preparation_cost(const struct gpu_submission *s, unsigned entries) {
    if (!entries) return 0;
    const uint64_t cost = s->kernel ? s->kernel->creation_ns : s->batch_creation_ns;
    return cost > UINT64_MAX / entries ? UINT64_MAX : cost * entries;
}

static uint64_t execution_cost_per_request(uint64_t cost, unsigned requests) {
    return cost / requests + (cost % requests != 0);
}

/* An ordinary interval is an upper bound on a candidate's possible saving.
 * A training candidate must be able to repay its cold setup in one
 * window, in addition to the budget checked by execution_select. */
static int execution_trial_affordable(const struct gpu_execution_plan *plan, unsigned count, uint64_t cost) {
    if (!cost) return 1;
    const unsigned latest = (plan->next_regular + execution_samples - 1) % execution_samples;
    const uint64_t observed = plan->recent_regular[execution_samples - 1] ?
        execution_median(plan->recent_regular) : plan->recent_regular[latest];
    return observed >= execution_cost_per_request(cost, execution_trials(count));
}

static void execution_recalibrate(struct gpu_execution_plan *plan) {
    /* Retain earned preparation budget and backoff across a timing change. */
    plan->trials = plan->winner = plan->next_trial = 0;
    plan->until_validation = plan->validations = 0;
    plan->until_budget = plan->until_probe = plan->next_probe = 0;
    memset(plan->trained, 0, sizeof(plan->trained));
    memset(plan->sampled_probes, 0, sizeof(plan->sampled_probes));
}

static unsigned execution_measure_ready(struct gpu_submission *s, struct gpu_execution_plan *plan, unsigned count,
                                        unsigned available, const unsigned *cold_entries, unsigned window) {
    if (!(available & (1u << plan->winner))) return 0;
    if (++plan->until_validation >= window) {
        plan->until_validation = 0;
        (void)execution_start_measurement(s, plan, count, plan->winner, execution_validation);
        return plan->winner;
    }
    /* Spend at most one request per interval on an alternative. The measured
     * incumbent must pay back the estimated setup within that interval. */
    const unsigned interval = execution_probe_interval_windows * window;
    if (plan->until_probe < interval) ++plan->until_probe;
    if (plan->until_probe == interval) {
        const uint64_t incumbent = execution_median(plan->elapsed[plan->winner]);
        for (unsigned i = 0; i < count; ++i) {
            const unsigned choice = (plan->next_probe + i) % count;
            const uint64_t minimum = execution_cost_per_request(execution_preparation_cost(s, cold_entries[choice]), interval);
            if (choice == plan->winner || !(available & (1u << choice)) || incumbent < minimum) continue;
            if (!execution_start_measurement(s, plan, count, choice, execution_probe)) break;
            plan->next_probe = (choice + 1) % count;
            plan->until_probe = 0;
            return choice;
        }
    }
    return plan->winner;
}

static unsigned execution_select(struct gpu_submission *s, struct gpu_execution_plan *plan, unsigned count,
                                 const unsigned *cold_entries, int isolated, unsigned unavailable) {
    const unsigned enabled = plan->enabled ? plan->enabled : (1u << count) - 1;
    const unsigned candidates = (unsigned)__builtin_popcount(enabled);
    const unsigned window = execution_trials(candidates);
    unsigned available = 0;
    uint64_t setup[execution_variant_limit] = {0};
    /* Retry spacing counts every request eligible for this plan. Starting
     * a timing observation still requires an isolated submission. */
    for (unsigned choice = 0; choice < count; ++choice) {
        struct gpu_execution_preparation *preparation = &plan->preparation[choice];
        if (preparation->skip) {
            --preparation->skip;
            continue;
        }
        /* Training survives eviction, but its previous payment covered
         * the earlier pipeline. Charge again whenever setup is cold. */
        setup[choice] = choice ? execution_preparation_cost(s, cold_entries[choice]) : 0;
        if ((enabled & ~unavailable & (1u << choice)) && setup[choice] <= plan->regular_budget)
            available |= 1u << choice;
    }
    unsigned selected = available & (1u << plan->winner) ? plan->winner : 0;
    if (isolated && plan->trials == window) {
        selected = execution_measure_ready(s, plan, count, available, cold_entries, window);
    } else if (isolated) {
        for (unsigned i = 0; i < count; ++i) {
            const unsigned choice = (plan->next_trial + i) % count;
            if (!(available & (1u << choice)) || plan->trained[choice] == 1 + execution_samples) continue;
            if (!execution_trial_affordable(plan, candidates, setup[choice])) continue;
            if (execution_start_measurement(s, plan, count, choice, execution_calibration)) {
                if (!choice) plan->until_budget = 0;
                selected = choice;
            }
            break;
        }
        if (!s->timing.started && selected && ++plan->until_budget >= window) {
            /* Keep using the incumbent between budget and speed checks
             * while a cold rival waits to be admitted. */
            plan->until_budget = 0;
            if (plan->until_validation) {
                plan->until_validation = 0;
                (void)execution_start_measurement(s, plan, count, selected, execution_validation);
            } else {
                plan->until_validation = 1;
                selected = 0;
            }
        }
    }
    /* A regular fallback forced by classifier evidence cannot time a
     * comparison with the unavailable incumbent. */
    if (isolated && !s->timing.started && !selected &&
        !(unavailable & (1u << plan->winner)) && (plan->winner || plan->trials != window))
        (void)execution_start_measurement(s, plan, count, 0, execution_budget);
    if (selected) {
        plan->regular_budget -= setup[selected];
        s->optional_preparation = &plan->preparation[selected];
    }
    return selected;
}

static int execution_preferred(const struct gpu_execution_plan *plan, unsigned choice, unsigned other) {
    const uint64_t candidate = execution_median(plan->elapsed[choice]);
    const uint64_t rival = execution_median(plan->elapsed[other]);
    return candidate < rival || (candidate == rival && choice < other);
}

static void execution_validate_plan(struct gpu_execution_plan *plan, unsigned count, uint64_t elapsed) {
    plan->validation[plan->validations++] = elapsed;
    if (plan->validations < execution_samples) return;
    plan->validations = 0;
    memcpy(plan->elapsed[plan->winner], plan->validation, sizeof(plan->validation));
    for (unsigned choice = 0; choice < count; ++choice) {
        if (choice == plan->winner || plan->trained[choice] < 1 + execution_samples) continue;
        if (execution_preferred(plan, choice, plan->winner)) {
            execution_recalibrate(plan);
            return;
        }
    }
}

static void execution_finish_measurement(struct gpu_submission *s, uint64_t finished) {
    struct gpu_device *d = s->device;
    if (d->execution_sample != s) return;
    d->execution_sample = NULL;
    const struct gpu_execution_sample sample = s->timing;
    if (finished <= sample.started || atomic_load(&d->terminal)) return;
    struct gpu_execution_plan *plan = sample.plan;
    const uint64_t elapsed = finished - sample.started;
    if (!sample.choice) {
        plan->regular_budget = execution_saturated_add(plan->regular_budget, elapsed);
        plan->recent_regular[plan->next_regular] = elapsed;
        plan->next_regular = (plan->next_regular + 1) % execution_samples;
    }
    if (sample.mode == execution_validation) {
        execution_validate_plan(plan, sample.count, elapsed);
        return;
    }
    if (sample.mode == execution_probe) {
        const unsigned choice = sample.choice;
        plan->probes[choice][plan->sampled_probes[choice]++] = elapsed;
        if (plan->sampled_probes[choice] == execution_samples) {
            plan->sampled_probes[choice] = 0;
            memcpy(plan->elapsed[choice], plan->probes[choice], sizeof(plan->probes[choice]));
            if (execution_preferred(plan, choice, plan->winner)) execution_recalibrate(plan);
        }
        return;
    }
    if (sample.mode == execution_budget) {
        if (plan->winner && plan->recent_regular[execution_samples - 1] &&
            execution_median(plan->recent_regular) <= execution_median(plan->elapsed[plan->winner]))
            execution_recalibrate(plan);
        return;
    }
    const unsigned choice = sample.choice;
    const unsigned previous = plan->trained[choice]++;
    if (previous) plan->elapsed[choice][previous - 1] = elapsed;
    ++plan->trials;
    plan->next_trial = (choice + 1) % sample.count;
    if (plan->trained[choice] == 1 + execution_samples &&
        (plan->trained[plan->winner] < 1 + execution_samples || execution_preferred(plan, choice, plan->winner))) {
        plan->winner = choice;
    }
}

/* Warm each path once, then time three alternating samples on this device
 * and shape. Content identities only record whether an input was accepted
 * by the classifier. They never partition the shape's profitability samples. */
static unsigned pipeline_cache_misses(struct gpu_device *d, const void *image, unsigned long image_bytes,
                                       const char *const *entries, unsigned count);

static unsigned matrix_cold_classifiers(struct gpu_device *d, const void *image, unsigned long image_bytes) {
    const char *const entries[] = {"linea_matmul_classify", "linea_matmul_tiled"};
    return (unsigned)__builtin_popcount(pipeline_cache_misses(d, image, image_bytes, entries, 2));
}

static int matrix_plan_begin(struct gpu_submission *s, const uint32_t dimensions[4], uint32_t minimum,
                             const void *image, unsigned long image_bytes) {
    struct gpu_device *d = s->device;
    const unsigned cold_entries[] = {0, matrix_cold_classifiers(d, image, image_bytes)};
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    int classified = 0;
    if (atomic_load(&d->terminal) || !s->kernel->identity) goto done;
    const struct gpu_matrix_key key = {
        .pipeline = s->kernel->identity,
        .rows = dimensions[1], .inner = dimensions[2], .columns = dimensions[3], .minimum = minimum,
    };
    struct gpu_matrix_plan *plan = NULL;
    for (unsigned i = 0; i < matrix_plan_slots; ++i) {
        if (matrix_keys_match(d->matrix_plans[i].key, key)) {
            plan = &d->matrix_plans[i];
            break;
        }
    }
    if (d->active_submissions != 1) {
        /* An overlapping request can use a calibrated shape. Its own
         * classifier still checks inputs in queue order. Do not inspect or
         * cache generations whose relative write order may be unresolved. */
        classified = plan && execution_select(s, &plan->policy, 2, cold_entries, 0, 0);
        goto done;
    }
    s->matrix_content = (struct gpu_matrix_contents){
        .key = key,
        .left = buffer_content_identity(d, s->input),
        .right = buffer_content_identity(d, s->right),
    };
    if (!s->matrix_content.left || !s->matrix_content.right) goto done;
    if (!plan) {
        plan = &d->matrix_plans[d->next_matrix_plan];
        *plan = (struct gpu_matrix_plan){ .key = key };
        d->next_matrix_plan = (d->next_matrix_plan + 1) % matrix_plan_slots;
    }
    s->matrix_plan = plan;
    const struct gpu_matrix_contents *known = matrix_find_contents(d, s->matrix_content);
    const enum gpu_matrix_evidence evidence = known ? known->evidence : matrix_unknown;
    if (evidence == matrix_rejected) goto done;
    if (plan->skip && (evidence == matrix_unknown || plan->policy.trials != matrix_plan_trials)) {
        --plan->skip;
        goto done;
    }
    classified = execution_select(s, &plan->policy, 2, cold_entries, 1, 0) != 0;
    s->matrix_inspect = classified && (evidence == matrix_unknown || s->timing.started);
    if (!classified && s->timing.started && evidence == matrix_unknown) {
        const enum gpu_matrix_evidence qualified = matrix_regular_evidence(s);
        if (qualified == matrix_rejected) matrix_remember_contents(d, s->matrix_content, qualified);
        if (qualified == matrix_admitted) s->timing.started = execution_time();
        else if (s->timing.mode == execution_calibration) matrix_missed_probe(plan);
        if (qualified != matrix_admitted || !s->timing.started) {
            s->timing.started = 0;
            d->execution_sample = NULL;
        }
    }
done:
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    return classified;
}


/* Timings belong to a concrete pipeline and dispatch shape on this
 * logical device. Each legal width warms once and times three requests.
 * Overlap drops the measurement without invalidating an existing choice. */
static unsigned workgroup_plan_begin(struct gpu_submission *s, unsigned long columns, uint32_t rows,
                                     const unsigned legal[workgroup_variants], unsigned count,
                                     const void *image, unsigned long image_bytes, const char *const *entries) {
    struct gpu_device *d = s->device;
    if (count == 1 || !s->kernel->identity) return legal[0];
    const unsigned missing = pipeline_cache_misses(d, image, image_bytes, entries, workgroup_variants);
    unsigned cold_entries[workgroup_variants] = {0};
    for (unsigned i = 1; i < count; ++i) cold_entries[i] = (missing >> legal[i]) & 1u;
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    unsigned choice = 0;
    struct gpu_workgroup_plan *plan = NULL;
    for (unsigned i = 0; i < workgroup_plan_slots; ++i) {
        struct gpu_workgroup_plan *candidate = &d->workgroups[i];
        if (candidate->pipeline == s->kernel->identity && candidate->columns == columns && candidate->rows == rows) {
            plan = candidate;
            break;
        }
    }
    const int isolated = d->active_submissions == 1 && !atomic_load(&d->terminal);
    if (!plan && isolated) {
        plan = &d->workgroups[d->next_workgroup];
        *plan = (struct gpu_workgroup_plan){ .pipeline = s->kernel->identity, .columns = columns, .rows = rows };
        d->next_workgroup = (d->next_workgroup + 1) % workgroup_plan_slots;
    }
    if (plan) choice = execution_select(s, &plan->policy, count, cold_entries, isolated, 0);
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    return legal[choice];
}

static uint64_t matrix_qualify_measurement(struct gpu_submission *s, uint64_t finished) {
    struct gpu_device *d = s->device;
    struct gpu_matrix_plan *plan = s->matrix_plan;
    if (!plan || atomic_load(&d->terminal)) return finished;
    /* A competing write clears the generation at reservation time.
     * Queue order can differ from reservation order, so publish evidence
     * only while both observed generations are still current. Read-only
     * overlap invalidates timing without invalidating the evidence. */
    const int current = s->input->content_identity == s->matrix_content.left &&
        s->right->content_identity == s->matrix_content.right;
    const enum gpu_matrix_evidence outcome = current ? s->matrix_content.evidence : matrix_unknown;
    if (s->matrix_inspect && outcome != matrix_unknown) {
        matrix_remember_contents(d, s->matrix_content, outcome);
        if (plan->policy.trials == matrix_plan_trials) {
            if (outcome == matrix_rejected) matrix_missed_probe(plan);
            else plan->misses = plan->delay = 0;
        }
    }
    if (d->execution_sample != s) return finished;
    if (finished <= s->timing.started) return 0;
    if (s->matrix_inspect && outcome != matrix_admitted) {
        if (s->timing.mode == execution_calibration) matrix_missed_probe(plan);
        return 0;
    }
    if (s->timing.mode == execution_calibration) plan->misses = plan->delay = 0;
    return finished;
}

static void execution_delay_retry(struct gpu_execution_preparation *path) {
    if (!path->delay) path->delay = 1;
    else if (path->delay < execution_preparation_delay_limit) path->delay *= 2;
    path->skip = path->delay;
}

/* A timed rejected recording includes the same ordinary matrix plus a scan.
 * Keep it out of the tiled timings and postpone the next unknown probe.
 * The observation itself is outside the measured interval. */
static uint64_t batch_qualify_measurement(struct gpu_submission *s, uint64_t finished) {
    struct gpu_map_batch *batch = s->batch;
    if (!batch || !batch->classifier_recovery) return finished;
    struct gpu_device *d = s->device;
    const enum gpu_matrix_evidence outcome = batch->matrix_contents.evidence;
    if (!atomic_load(&d->terminal) && outcome != matrix_unknown && batch->matrix_right &&
        s->input->content_identity == batch->matrix_contents.left &&
        batch->matrix_right->content_identity == batch->matrix_contents.right)
        matrix_remember_contents(d, batch->matrix_contents, outcome);

    if (d->execution_sample != s || finished <= s->timing.started) return finished;
    if (outcome == matrix_admitted) {
        *batch->classifier_recovery = (struct gpu_execution_preparation){0};
        return finished;
    }
    if (outcome == matrix_rejected) execution_delay_retry(batch->classifier_recovery);
    return 0;
}

/* Preparation settles before submission and independently of timing. An
 * ordinary retry contributes neither an optional sample nor matrix evidence. */
static void execution_finish_preparation(struct gpu_submission *s, int prepared) {
    struct gpu_execution_preparation *path = s->optional_preparation;
    if (!path) return;
    struct gpu_device *d = s->device;
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (prepared) *path = (struct gpu_execution_preparation){0};
    else {
        execution_delay_retry(path);
        execution_finish_measurement(s, 0);
        s->timing.started = 0;
        s->matrix_inspect = 0;
    }
    s->optional_preparation = NULL;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
}

/* Lock order: storage_changed, then references_lock. Neither is held during
 * queue calls, fence waits or Vulkan submission teardown. Each argument occurrence
 * owns one pin; repeated read inputs acquire and release identically. */
static unsigned recording_index(const struct gpu_device *d, const struct gpu_pipeline *pipeline) {
    for (unsigned i = 0; i < recording_cache_slots; ++i) {
        if (d->idle_recordings[i].pipeline == pipeline) return i;
    }
    return recording_cache_slots;
}

static void discard_classified_resources(struct gpu_submission *s) {
    pipeline_release(s->device, s->classifier);
    pipeline_release(s->device, s->tiled);
    s->classifier = s->tiled = NULL;
    if (s->dispatch_arguments) {
        linea_gpu_buffer_drop((unsigned long)(uintptr_t)s->dispatch_arguments);
        s->dispatch_arguments = NULL;
    }
}

static void release_batch_pipelines(struct gpu_submission *s) {
    struct gpu_map_batch *batch = s->batch;
    for (unsigned i = 0; i < batch->count; ++i) {
        pipeline_release(s->device, batch->pipelines[i]);
        batch->pipelines[i] = NULL;
    }
    pipeline_release(s->device, batch->classified.classifier);
    pipeline_release(s->device, batch->classified.tiled);
    batch->classified.classifier = NULL;
    batch->classified.tiled = NULL;
}

/* Caller holds storage_changed. */
static void drop_batch_region(struct gpu_device *d, struct gpu_buffer **region) {
    struct gpu_buffer *buffer = *region;
    if (!buffer) return;
    *region = NULL;
    const unsigned long charged = buffer->allocated;
    linea_gpu_buffer_drop((unsigned long)(uintptr_t)buffer);
    d->batch_scratch_bytes -= charged;
}

static void discard_batch_arguments(struct gpu_submission *s) {
    if (!s->batch->classified.arguments) return;
    struct gpu_device *d = s->device;
    linea_park_lock(&d->storage_changed);
    drop_batch_region(d, &s->batch->classified.arguments);
    linea_park_unlock(&d->storage_changed);
}

/* The submission keeps the device alive during the transfer. A parked
 * buffer owns its Vulkan handles but has no independent device reference. */
static int cache_batch_scratch(struct gpu_device *d, struct gpu_buffer *buffer) {
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    const int cached = !atomic_load(&d->terminal);
    struct gpu_buffer *evicted = NULL;
    if (cached) {
        if (buffer->references != 1 || buffer->in_flight || buffer->arena) abort();
        buffer->references = 0;
        evicted = d->idle_batch_scratch[idle_batch_scratch_slots - 1];
        memmove(d->idle_batch_scratch + 1, d->idle_batch_scratch,
            (idle_batch_scratch_slots - 1) * sizeof(d->idle_batch_scratch[0]));
        d->idle_batch_scratch[0] = buffer;
    }
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    if (cached) {
        destroy_idle_scratch(d, evicted);
        linea_gpu_close((unsigned long)(uintptr_t)d);
    }
    return cached;
}

static void release_batch_resources(struct gpu_submission *s, int completed) {
    struct gpu_map_batch *batch = s->batch;
    if (!batch) return;
    struct gpu_device *d = s->device;
    release_batch_pipelines(s);
    discard_batch_arguments(s);
    linea_park_lock(&d->storage_changed);
    for (unsigned i = 0; i < 2; ++i) {
        struct gpu_buffer *buffer = batch->scratch[i];
        if (!buffer) continue;
        if (completed && cache_batch_scratch(d, buffer))
            batch->scratch[i] = NULL;
        else
            drop_batch_region(d, &batch->scratch[i]);
    }
    linea_park_unlock(&d->storage_changed);
}

static void discard_map_batch(struct gpu_submission *s) {
    release_batch_resources(s, 0);
    free(s->batch);
    s->batch = NULL;
}

enum { submission_buffer_limit = 3 + LINEA_GPU_PIPELINE_BATCH_LIMIT };

static unsigned submission_buffers(struct gpu_submission *s, struct gpu_buffer *a, struct gpu_buffer *b,
                                   struct gpu_buffer *c, struct gpu_buffer *buffers[submission_buffer_limit]) {
    unsigned count = 2;
    buffers[0] = a;
    buffers[1] = b;
    if (c) buffers[count++] = c;
    if (s->batch) {
        for (unsigned i = 0; i < s->batch->right_count; ++i)
            buffers[count++] = s->batch->rights[i];
    }
    return count;
}

static void submission_detach(struct gpu_submission *s, int completed, uint64_t measured_end) {
    struct gpu_device *d = s->device;
    if (completed && s->kernel && !s->classifier) {
        struct gpu_recording evicted = {0};
        if (pthread_mutex_lock(&d->references_lock) != 0) abort();
        if (!atomic_load(&d->terminal) && recording_index(d, s->kernel) == recording_cache_slots) {
            /* Keep the newest completed recording first, with at most one
             * per pipeline. Transfer its layout reference and release the
             * old buffer pins below. */
            evicted = d->idle_recordings[recording_cache_slots - 1];
            memmove(d->idle_recordings + 1, d->idle_recordings,
                (recording_cache_slots - 1) * sizeof(*d->idle_recordings));
            s->recording.pipeline = s->kernel;
            d->idle_recordings[0] = s->recording;
            s->recording = (struct gpu_recording){0};
            s->kernel = NULL;
        }
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
        if (evicted.pipeline) recording_destroy(d, &evicted);
    }
    recording_destroy(d, &s->recording);
    pipeline_release(d, s->kernel);
    s->kernel = NULL;
    discard_classified_resources(s);
    release_batch_resources(s, completed);
    struct gpu_buffer *buffers[submission_buffer_limit];
    const unsigned count = submission_buffers(s, s->input, s->output, s->right, buffers);
    linea_park_lock(&d->storage_changed);
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (!d->active_submissions) abort();
    --d->active_submissions;
    measured_end = matrix_qualify_measurement(s, measured_end);
    execution_finish_measurement(s, batch_qualify_measurement(s, measured_end));
    for (unsigned i = 0; i < count; ++i) {
        if (!buffers[i]->in_flight) abort();
        --buffers[i]->in_flight;
        if (buffers[i]->arena) { if (!buffers[i]->arena->pending) abort(); --buffers[i]->arena->pending; }
    }
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    for (unsigned i = 0; i < count; ++i) linea_gpu_buffer_drop((unsigned long)(uintptr_t)buffers[i]);
    s->input = NULL; s->output = NULL; s->right = NULL;
    free(s->batch);
    s->batch = NULL;
    linea_unpark(&d->storage_changed);
    linea_park_unlock(&d->storage_changed);
    submission_return_credit(d, s->credit_head, s->credit);
}
static void submission_retain(struct gpu_submission *s) {
    linea_park_lock(&s->park);
    if (s->references == UINT_MAX) abort();
    ++s->references;
    linea_park_unlock(&s->park);
}

static void submission_release(struct gpu_submission *s) {
    while (s) {
        linea_park_lock(&s->park);
        int last = --s->references == 0;
        linea_park_unlock(&s->park);
        if (!last) return;
        struct gpu_device *d = s->device;
        struct gpu_submission *predecessor = s->predecessor;
        struct gpu_submission *right_predecessor = s->right_predecessor;
        struct gpu_submission *head = s->credit_head == s ? NULL : s->credit_head;
        linea_park_destroy(&s->park); free(s);
        linea_gpu_close((unsigned long)(uintptr_t)d);
        /* A credit head has no predecessor or separately retained head. */
        if (head) submission_release(head);
        /* An accepted right predecessor keeps its own completion reference
         * until it has cleared both of its dependency references. */
        if (right_predecessor) submission_release(right_predecessor);
        s = predecessor;
    }
}

static struct gpu_submission *complete_submission(struct gpu_completion_worker *worker, struct gpu_submission *s, int *retained) {
    struct gpu_device *d = s->device;
    if (s->status == 0 && s->recording.fence) {
        VkResult r = d->api.WaitForFences(d->logical, 1, &s->recording.fence, VK_TRUE, UINT64_MAX);
        /* Only completion or device loss permits destruction of resources
         * referenced by submitted commands. Other results leave completion
         * indeterminate: abort the process without clearing in-flight state or
         * freeing queued resources. Retrying or reporting a recoverable error
         * would require a separate proof that commands no longer use them. */
        if (r != VK_SUCCESS && r != VK_ERROR_DEVICE_LOST) abort();
        s->status = r == VK_SUCCESS ? 0 : gpu_error(r);
        if (r == VK_ERROR_DEVICE_LOST) device_mark_lost(d);
    }
    /* Both recordings have the same timed boundary. Classifier readback
     * and dependency settlement qualify the result outside that interval. */
    const uint64_t measured_end = s->status == 0 && s->timing.started ? execution_time() : 0;
    /* The handoff runs only after publication of the predecessor. Still
     * inspect this job's own fence before propagating dependency failure:
     * device loss on another fence does not retire this recording. */
    if (s->predecessor) {
        struct gpu_submission *prior = s->predecessor;
        linea_park_lock(&prior->park);
        if (!prior->done) abort();
        if (s->status == 0) s->status = prior->status;
        linea_park_unlock(&prior->park);
        submission_release(prior);
        s->predecessor = NULL;
    }
    if (s->right_predecessor) {
        struct gpu_submission *right = s->right_predecessor;
        /* Only the left predecessor hands off its worker. The independent
         * right chain settles on its own worker. Its fence status may be
         * published after this recording's fence has already completed. */
        if (s->status == 0) s->status = linea_gpu_wait((unsigned long)(uintptr_t)right);
        submission_release(right);
        s->right_predecessor = NULL;
    }
    int completed = s->status == 0;
    struct gpu_buffer *arguments = NULL;
    enum gpu_matrix_evidence *evidence = NULL;
    if (s->matrix_inspect) {
        arguments = s->dispatch_arguments;
        evidence = &s->matrix_content.evidence;
    } else if (s->batch && s->batch->classifier_recovery &&
               (measured_end || s->batch->matrix_right)) {
        arguments = s->batch->classified.arguments;
        evidence = &s->batch->matrix_contents.evidence;
    }
    if (completed && arguments && !atomic_load(&d->terminal)) {
        uint32_t tiled_groups;
        long inspected = linea_gpu_buffer_read((unsigned long)(uintptr_t)arguments,
            &tiled_groups, sizeof(tiled_groups));
        if (inspected == 0) *evidence = tiled_groups ? matrix_admitted : matrix_rejected;
    }
    submission_detach(s, completed, completed ? measured_end : 0);
    linea_park_lock(&s->park);
    struct gpu_submission *successor = s->successor;
    s->successor = NULL;
    *retained = 0;
    /* A queued successor inherits this worker before the slot can become
     * available to unrelated work. Publishing done and choosing that path
     * share the same lock as the successor handoff. */
    if (!successor && completed) {
        if (pthread_mutex_lock(&d->references_lock) != 0) abort();
        *retained = !atomic_load(&d->terminal) && d->idle_worker == NULL;
        if (*retained) d->idle_worker = worker;
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    }
    s->done = 1;
    linea_unpark(&s->park);
    linea_park_unlock(&s->park);
    submission_release(s);
    return successor;
}

static void *submission_complete(void *argument) {
    struct gpu_completion_worker *worker = argument;
    for (;;) {
        linea_park_lock(&worker->park);
        while (!worker->job && !worker->stopping) (void)linea_park(&worker->park, 0);
        struct gpu_submission *s = worker->job;
        worker->job = NULL;
        linea_park_unlock(&worker->park);
        int retained = 0;
        while (s) s = complete_submission(worker, s, &retained);
        if (!retained) break;
    }
    linea_park_destroy(&worker->park);
    free(worker);
    return NULL;
}

/* Reserve an idle worker or create one before queuing independent commands.
 * A dependent chain hands its worker from one queued submission to the next. */
static int acquire_completion_worker(struct gpu_device *d, struct gpu_completion_worker **result) {
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (atomic_load(&d->terminal)) {
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
        return EIO;
    }
    struct gpu_completion_worker *worker = d->idle_worker;
    d->idle_worker = NULL;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    if (!worker) {
        worker = calloc(1, sizeof(*worker));
        if (!worker) return ENOMEM;
        int error = linea_park_init(&worker->park);
        if (error) { free(worker); return error; }
        pthread_attr_t attributes;
        error = pthread_attr_init(&attributes);
        if (!error) {
            error = pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
            pthread_t thread;
            if (!error) error = pthread_create(&thread, &attributes, submission_complete, worker);
            if (pthread_attr_destroy(&attributes) != 0) abort();
        }
        if (error) {
            linea_park_destroy(&worker->park);
            free(worker);
            return error;
        }
    }
    *result = worker;
    return 0;
}

long linea_gpu_wait(unsigned long submission) {
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)submission;
    linea_park_lock(&s->park);
    while (!s->done) (void)linea_park(&s->park, 0);
    long status = s->status;
    linea_park_unlock(&s->park);
    return status;
}

void linea_gpu_submission_drop(unsigned long submission) {
    (void)linea_gpu_wait(submission);
    submission_release((struct gpu_submission *)(uintptr_t)submission);
}

static int buffer_overlap(struct gpu_buffer *a, struct gpu_buffer *b) {
    if (a->memory != b->memory) return 0;
    unsigned long ae = storage_extent(a->device, a->bytes), be = storage_extent(b->device, b->bytes);
    return a->offset < b->offset + be && b->offset < a->offset + ae;
}

static VkResult make_pipeline(struct gpu_device *d, const void *image, unsigned long image_bytes,
                              const char *entry, struct gpu_pipeline **out) {
    if (image_bytes > SIZE_MAX - sizeof(struct gpu_pipeline)) return VK_ERROR_OUT_OF_HOST_MEMORY;
    struct gpu_pipeline *p = calloc(1, sizeof(*p) + image_bytes);
    if (!p) return VK_ERROR_OUT_OF_HOST_MEMORY;
    atomic_init(&p->references, 1);
    p->entry = entry;
    p->image_bytes = image_bytes;
    memcpy(p->image, image, image_bytes);
    VkShaderModule module = VK_NULL_HANDLE;
    VkResult result;
#define MAKE(call) do { result = (call); if (result != VK_SUCCESS) goto done; } while (0)
    VkShaderModuleCreateInfo shader = { .sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
        .codeSize = image_bytes, .pCode = image };
    VkShaderModule made_shader;
    MAKE(d->api.CreateShaderModule(d->logical, &shader, NULL, &made_shader));
    module = made_shader;
    VkDescriptorSetLayoutBinding bindings[3];
    for (uint32_t i = 0; i < 3; ++i)
        bindings[i] = (VkDescriptorSetLayoutBinding){ .binding = i,
            .descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = 1,
            .stageFlags = VK_SHADER_STAGE_COMPUTE_BIT };
    VkDescriptorSetLayoutCreateInfo set_info = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
        .bindingCount = 3, .pBindings = bindings };
    VkDescriptorSetLayout made_set_layout;
    MAKE(d->api.CreateDescriptorSetLayout(d->logical, &set_info, NULL, &made_set_layout));
    p->set_layout = made_set_layout;
    VkPushConstantRange push = { .stageFlags = VK_SHADER_STAGE_COMPUTE_BIT, .size = 16 };
    VkPipelineLayoutCreateInfo layout_info = { .sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
        .setLayoutCount = 1, .pSetLayouts = &p->set_layout, .pushConstantRangeCount = 1, .pPushConstantRanges = &push };
    VkPipelineLayout made_layout;
    MAKE(d->api.CreatePipelineLayout(d->logical, &layout_info, NULL, &made_layout));
    p->layout = made_layout;
    VkComputePipelineCreateInfo pipeline_info = { .sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,
        .stage = { .sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
            .stage = VK_SHADER_STAGE_COMPUTE_BIT, .module = module, .pName = entry }, .layout = p->layout };
    /* Vulkan may produce a pipeline on partial failure; publish that handle
     * for cleanup even when the result reports an error. */
    MAKE(d->api.CreateComputePipelines(d->logical, VK_NULL_HANDLE, 1, &pipeline_info, NULL, &p->pipeline));
done:
#undef MAKE
    if (module) d->api.DestroyShaderModule(d->logical, module, NULL);
    if (result == VK_SUCCESS) *out = p;
    else pipeline_release(d, p);
    return result;
}

/* The caller holds pipeline_lock. Images supplied by native callers can
 * reuse an address, so match their contents as well as the entry name. */
static struct gpu_pipeline *find_pipeline(struct gpu_device *d, const void *image, unsigned long image_bytes,
                                          const char *entry) {
    for (unsigned i = 0; i < pipeline_cache_slots; ++i) {
        struct gpu_pipeline *p = d->pipelines[i];
        if (p && p->image_bytes == image_bytes && strcmp(entry, p->entry) == 0 &&
            memcmp(image, p->image, image_bytes) == 0) return p;
    }
    return NULL;
}

/* Residency is a snapshot. Concurrent recording can change the cache after
 * the planner lets go of pipeline_lock. */
static unsigned pipeline_cache_misses(struct gpu_device *d, const void *image, unsigned long image_bytes,
                                       const char *const *entries, unsigned count) {
    unsigned missing = 0;
    if (pthread_mutex_lock(&d->pipeline_lock) != 0) abort();
    for (unsigned i = 0; i < count; ++i)
        if (!find_pipeline(d, image, image_bytes, entries[i])) missing |= 1u << i;
    if (pthread_mutex_unlock(&d->pipeline_lock) != 0) abort();
    return missing;
}

static VkResult acquire_pipeline(struct gpu_device *d, const void *image, unsigned long image_bytes,
                                 const char *entry, struct gpu_pipeline **out) {
    if (pthread_mutex_lock(&d->pipeline_lock) != 0) abort();
    struct gpu_pipeline *p = find_pipeline(d, image, image_bytes, entry), *evicted = NULL;
    VkResult result = VK_SUCCESS;
    if (!p) {
        const uint64_t started = execution_time();
        result = make_pipeline(d, image, image_bytes, entry, &p);
        if (result == VK_SUCCESS) {
            const uint64_t finished = started ? execution_time() : 0;
            if (finished > started) p->creation_ns = finished - started;
            if (d->next_pipeline_identity != ULONG_MAX) p->identity = ++d->next_pipeline_identity;
            evicted = d->pipelines[d->next_pipeline];
            d->pipelines[d->next_pipeline] = p;
            d->next_pipeline = (d->next_pipeline + 1) % pipeline_cache_slots;
        }
    }
    if (p) {
        if (atomic_fetch_add(&p->references, 1) == ULONG_MAX) abort();
        *out = p;
    }
    if (pthread_mutex_unlock(&d->pipeline_lock) != 0) abort();
    pipeline_release(d, evicted);
    return result;
}

struct gpu_kernel_selection {
    const void *image;
    unsigned long bytes, input_bytes, right_bytes, output_bytes;
    int linear_grid, tune_workgroup, direct_f64, writes_right, output_only;
    uint32_t matrix_minimum;
};

static unsigned long ceil_div(unsigned long count, unsigned long divisor) {
    return count / divisor + (count % divisor != 0);
}

/* The shader flattens this rectangle to unsigned 32-bit indices. Compact
 * the rectangle to limit padding; near the address limit, power-of-two
 * rows divide the largest representable invocation count exactly. */
static int dispatch_grid(unsigned long groups, uint32_t max_x, uint32_t max_y,
                         int linear_grid, uint32_t width, uint32_t *x, uint32_t *y) {
    *y = 1;
    if (groups <= max_x) { *x = (uint32_t)groups; return 1; }
    if (!linear_grid || !max_x) return 0;
    unsigned long rows = ceil_div(groups, max_x);
    unsigned long columns = ceil_div(groups, rows);
    const uint64_t max_groups = (UINT64_C(1) << 32) / width;
    if ((uint64_t)rows * columns > max_groups) {
        unsigned long rounded_rows = 1;
        while (rounded_rows < rows) rounded_rows *= 2;
        rows = rounded_rows;
        columns = ceil_div(groups, rows);
    }
    if (rows > max_y) return 0;
    *x = (uint32_t)columns;
    *y = (uint32_t)rows;
    return 1;
}

struct gpu_launch {
    const char *entry;
    uint32_t x, y;
};

static const char *const *workgroup_entries(const char *entry) {
    static const char *const entries[][workgroup_variants] = {
        { "linea_map", "linea_map_32", "linea_map_128" },
        { "linea_uniform", "linea_uniform_32", "linea_uniform_128" },
        { "linea_zip", "linea_zip_32", "linea_zip_128" },
        { "linea_outer_words", "linea_outer_words_32", "linea_outer_words_128" },
        { "linea_outer_words_flat", "linea_outer_words_flat_32", "linea_outer_words_flat_128" },
    };
    for (unsigned i = 0; i < sizeof(entries) / sizeof(*entries); ++i)
        if (strcmp(entry, entries[i][0]) == 0) return entries[i];
    return NULL;
}

static int dispatch_launch(struct gpu_device *d, const char *entry, unsigned long groups, uint32_t rows,
                            int linear_grid, uint32_t width, struct gpu_launch *launch) {
    const VkPhysicalDeviceLimits *limits = &d->properties.limits;
    if (width > limits->maxComputeWorkGroupInvocations || width > limits->maxComputeWorkGroupSize[0]) return 0;
    const uint32_t max_x = limits->maxComputeWorkGroupCount[0], max_y = limits->maxComputeWorkGroupCount[1];
    launch->entry = entry;
    if (!rows) return dispatch_grid(groups, max_x, max_y, linear_grid, width, &launch->x, &launch->y);
    if (groups > max_x || rows > max_y) return 0;
    launch->x = (uint32_t)groups;
    launch->y = rows;
    return 1;
}

static void write_dispatch_descriptors(struct gpu_device *d, VkDescriptorSet set, struct gpu_buffer *const buffers[3],
                                       const unsigned long *binding_bytes) {
    VkDescriptorBufferInfo buffer_info[3];
    VkWriteDescriptorSet writes[3];
    for (uint32_t i = 0; i < 3; ++i) {
        unsigned long range = binding_bytes ? binding_bytes[i] : buffers[i]->bytes;
        if (!range) {
            /* An omitted empty stage can leave an earlier, narrower buffer
             * as this descriptor's backing. The shader has no elements to read. */
            const unsigned long backing = storage_extent(d, buffers[i]->bytes);
            const unsigned long empty = storage_extent(d, 0);
            range = backing < empty ? backing : empty;
        }
        buffer_info[i] = (VkDescriptorBufferInfo){ .buffer = buffers[i]->buffer, .offset = buffers[i]->offset,
            .range = range };
        writes[i] = (VkWriteDescriptorSet){ .sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
            .dstSet = set, .dstBinding = i, .descriptorCount = 1,
            .descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .pBufferInfo = &buffer_info[i] };
    }
    d->api.UpdateDescriptorSets(d->logical, 3, writes, 0, NULL);
}

static void bind_dispatch(struct gpu_device *d, VkCommandBuffer command, struct gpu_pipeline *pipeline,
                          VkDescriptorSet set, const uint32_t push[4], uint32_t bytes) {
    d->api.CmdBindPipeline(command, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline->pipeline);
    d->api.CmdBindDescriptorSets(command, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline->layout, 0, 1, &set, 0, NULL);
    d->api.CmdPushConstants(command, pipeline->layout, VK_SHADER_STAGE_COMPUTE_BIT, 0, bytes, push);
}

enum {
    matrix_tile_width = 16,
    matrix_cells_per_tile = matrix_tile_width * matrix_tile_width,
    matrix_indirect_words = 7,
    matrix_exact_offset = sizeof(VkDispatchIndirectCommand),
};

struct gpu_classified_grid { uint32_t scan_x, scan_y, tiled_x, tiled_y; };

static int matrix_classified_grid(const struct gpu_device *d, const uint32_t push[4], uint32_t minimum,
                                  struct gpu_classified_grid *grid) {
    const uint32_t rows = push[1], inner = push[2], columns = push[3];
    if (!minimum || !rows || !inner || !columns || rows % matrix_tile_width || columns % matrix_tile_width) return 0;
    const unsigned long left_words = (unsigned long)rows * inner, right_words = (unsigned long)inner * columns;
    const unsigned long scan = left_words > right_words ? left_words : right_words;
    const uint32_t max_x = d->properties.limits.maxComputeWorkGroupCount[0];
    const uint32_t max_y = d->properties.limits.maxComputeWorkGroupCount[1];
    return dispatch_grid(ceil_div(scan, gpu_workgroup_width), max_x, max_y, 1, gpu_workgroup_width, &grid->scan_x, &grid->scan_y) &&
        dispatch_grid(push[0] / matrix_cells_per_tile, max_x, max_y, 1, gpu_workgroup_width, &grid->tiled_x, &grid->tiled_y);
}

static void record_classified_matrix(struct gpu_device *d, VkCommandBuffer command, VkDescriptorSet classifier_set,
                                     VkDescriptorSet matrix_set, struct gpu_pipeline *ordinary, const uint32_t push[4],
                                     const struct gpu_launch *launch, const struct gpu_classified_grid *grid,
                                     const struct gpu_classified_resources *resources) {
    VkBuffer buffer = resources->arguments->buffer;
    const uint32_t initial[matrix_indirect_words] = { grid->tiled_x, grid->tiled_y, 1, 0, launch->y, 1, launch->x };
    d->api.CmdUpdateBuffer(command, buffer, 0, sizeof(initial), initial);
    VkMemoryBarrier initialize = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT,
        .dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_INDIRECT_COMMAND_READ_BIT };
    d->api.CmdPipelineBarrier(command, VK_PIPELINE_STAGE_TRANSFER_BIT,
        VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT, 0, 1, &initialize, 0, NULL, 0, NULL);
    const uint32_t scan[4] = { push[1] * push[2], push[2] * push[3], 0, 0 };
    bind_dispatch(d, command, resources->classifier, classifier_set, scan, 8);
    d->api.CmdDispatch(command, grid->scan_x, grid->scan_y, 1);
    VkMemoryBarrier classified = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT, .dstAccessMask = VK_ACCESS_INDIRECT_COMMAND_READ_BIT };
    d->api.CmdPipelineBarrier(command, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT,
        0, 1, &classified, 0, NULL, 0, NULL);
    bind_dispatch(d, command, resources->tiled, matrix_set, push, 16);
    d->api.CmdDispatchIndirect(command, buffer, 0);
    bind_dispatch(d, command, ordinary, matrix_set, push, 16);
    d->api.CmdDispatchIndirect(command, buffer, matrix_exact_offset);
}

static VkResult create_recording(struct gpu_device *d, struct gpu_recording *r, uint32_t set_count,
                                 const VkDescriptorSetLayout *layouts, VkDescriptorSet *sets, int resettable) {
    VkDescriptorPoolSize pool_size = { .type = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = set_count * 3 };
    VkDescriptorPoolCreateInfo pool_info = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
        .maxSets = set_count, .poolSizeCount = 1, .pPoolSizes = &pool_size };
    VkDescriptorPool descriptors;
    VkResult status = d->api.CreateDescriptorPool(d->logical, &pool_info, NULL, &descriptors);
    if (status != VK_SUCCESS) return status;
    r->descriptors = descriptors;
    VkDescriptorSetAllocateInfo allocate = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
        .descriptorPool = r->descriptors, .descriptorSetCount = set_count, .pSetLayouts = layouts };
    status = d->api.AllocateDescriptorSets(d->logical, &allocate, sets);
    if (status != VK_SUCCESS) return status;
    VkCommandPoolCreateInfo command_info = { .sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
        .flags = resettable ? VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT : 0, .queueFamilyIndex = d->family };
    VkCommandPool commands;
    status = d->api.CreateCommandPool(d->logical, &command_info, NULL, &commands);
    if (status != VK_SUCCESS) return status;
    r->commands = commands;
    VkCommandBufferAllocateInfo command_allocate = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
        .commandPool = r->commands, .level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 1 };
    return d->api.AllocateCommandBuffers(d->logical, &command_allocate, &r->command);
}

static VkResult acquire_recording(struct gpu_submission *s) {
    struct gpu_device *d = s->device;
    struct gpu_recording *r = &s->recording;
    if (!s->classifier) {
        if (pthread_mutex_lock(&d->references_lock) != 0) abort();
        if (atomic_load(&d->terminal)) {
            if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
            return VK_ERROR_DEVICE_LOST;
        }
        unsigned index = recording_index(d, s->kernel);
        if (index < recording_cache_slots) {
            *r = d->idle_recordings[index];
            memmove(d->idle_recordings + index, d->idle_recordings + index + 1,
                (recording_cache_slots - index - 1) * sizeof(*d->idle_recordings));
            d->idle_recordings[recording_cache_slots - 1] = (struct gpu_recording){0};
        }
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
        if (r->pipeline) {
            pipeline_release(d, r->pipeline);
            r->pipeline = NULL;
            return d->api.ResetFences(d->logical, 1, &r->fence);
        }
    }
    const VkDescriptorSetLayout layouts[2] = { s->kernel->set_layout,
        s->classifier ? s->classifier->set_layout : VK_NULL_HANDLE };
    return create_recording(d, r, s->classifier ? 2u : 1u, layouts, r->sets, !s->classifier);
}

static long submission_begin(struct gpu_device *d, struct gpu_submission *predecessor) {
    struct gpu_submission *head = predecessor ? predecessor->credit_head : NULL;
    const enum gpu_credit credit = submission_acquire_credit(d, head);
    if (!credit) return -EIO;
    struct gpu_submission *s = calloc(1, sizeof(*s));
    if (!s) { submission_return_credit(d, head, credit); return -ENOMEM; }
    if ((uintptr_t)s > LONG_MAX) { free(s); submission_return_credit(d, head, credit); return -EOVERFLOW; }
    const int status = linea_park_init(&s->park);
    if (status != 0) { free(s); submission_return_credit(d, head, credit); return -status; }
    s->references = 1;
    if (predecessor) {
        submission_retain(predecessor);
        s->predecessor = predecessor;
    }
    if (head) submission_retain(head);
    else s->chain_credits = 1;
    s->credit_head = head ? head : s;
    s->credit = credit;
    s->device = d; device_retain(d);

    /* Exclude concurrent preparation as well as queued work from an
     * isolated timing observation. */
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (d->active_submissions == ULONG_MAX) abort();
    ++d->active_submissions;
    d->execution_sample = NULL;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    return (long)(uintptr_t)s;
}

static void submission_discard_unattached(struct gpu_submission *s) {
    struct gpu_device *d = s->device;
    discard_map_batch(s);
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (!d->active_submissions) abort();
    --d->active_submissions;
    execution_finish_measurement(s, 0);
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    submission_return_credit(d, s->credit_head, s->credit);
    submission_release(s);
}

/* Repeated input occurrences have separate pins, including aliased matrix
 * operands. The public caller owns each buffer until pins are established. */
static long submission_attach(struct gpu_submission *s, struct gpu_buffer *a, struct gpu_buffer *b,
                              struct gpu_buffer *c, int writes_right) {
    struct gpu_device *d = s->device;
    struct gpu_submission *predecessor = s->predecessor;
    struct gpu_buffer *buffers[submission_buffer_limit];
    const unsigned count = submission_buffers(s, a, b, c, buffers);
    linea_park_lock(&d->storage_changed);
    long rejected = atomic_load(&d->terminal) ? -EIO : 0;
    for (unsigned i = 0; !rejected && i < count; ++i) {
        if (buffers[i]->device != d) rejected = -EINVAL;
        else if (buffers[i]->arena && buffers[i]->arena->draining) rejected = -EBUSY;
    }
    if (rejected) {
        linea_park_unlock(&d->storage_changed);
        return rejected;
    }
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    const struct gpu_submission *right_predecessor = s->right_predecessor;
    if ((predecessor && (!predecessor->result_identity || predecessor->result_identity != a->content_identity)) ||
        (right_predecessor && (!c || !right_predecessor->result_identity || right_predecessor->result_identity != c->content_identity))) {
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
        linea_park_unlock(&d->storage_changed);
        return -EINVAL;
    }
    s->input = a;
    s->output = b;
    s->right = c;
    /* Reserve a distinct write generation even if queue admission fails. */
    b->content_identity = 0;
    s->result_identity = buffer_content_identity(d, b);
    /* Only the primary output can be named by a pending successor. */
    if (writes_right) c->content_identity = 0;
    for (unsigned i = 0; i < count; ++i) {
        if (buffers[i]->in_flight == ULONG_MAX || buffers[i]->references == ULONG_MAX) abort();
        ++buffers[i]->in_flight;
        if (buffers[i]->arena) {
            if (buffers[i]->arena->pending == ULONG_MAX) abort();
            ++buffers[i]->arena->pending;
        } else ++buffers[i]->references;
    }
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    linea_park_unlock(&d->storage_changed);
    return 0;
}

static long submission_reserve(struct gpu_buffer *a, struct gpu_buffer *b, struct gpu_buffer *c,
                               struct gpu_submission *predecessor, struct gpu_submission *right_predecessor,
                               int writes_right) {
    long reserved = submission_begin(a->device, predecessor);
    if (reserved < 0) return reserved;
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)reserved;
    if (right_predecessor) {
        submission_retain(right_predecessor);
        s->right_predecessor = right_predecessor;
    }
    long result = submission_attach(s, a, b, c, writes_right);
    if (result < 0) {
        submission_discard_unattached(s);
        return result;
    }
    return reserved;
}

/* A successful pending lookup keeps the predecessor locked until the
 * queue answers, so completion cannot lose the successor handoff. */
static int submission_follow_pending(struct gpu_submission *s) {
    struct gpu_submission *predecessor = s->predecessor;
    if (!predecessor) return 0;
    linea_park_lock(&predecessor->park);
    if (!predecessor->done && !predecessor->successor) return 1;
    const int result = predecessor->done ? 0 : -EBUSY;
    linea_park_unlock(&predecessor->park);
    return result;
}

static long submission_enqueue(struct gpu_submission *s, struct gpu_completion_worker *worker,
                               int follows_pending, int dispatch) {
    struct gpu_device *d = s->device;
    struct gpu_submission *predecessor = s->predecessor;
    s->references = 2;
    VkResult r = VK_SUCCESS;
    if (dispatch) {
        VkSubmitInfo submit = { .sType = VK_STRUCTURE_TYPE_SUBMIT_INFO,
            .commandBufferCount = 1, .pCommandBuffers = &s->recording.command };
        if (pthread_mutex_lock(&d->queue_lock) != 0) abort();
        r = atomic_load(&d->terminal) ? VK_ERROR_DEVICE_LOST :
            d->api.QueueSubmit(d->queue, 1, &submit, s->recording.fence);
        if (r == VK_ERROR_DEVICE_LOST) device_mark_lost(d);
        if (pthread_mutex_unlock(&d->queue_lock) != 0) abort();
    }
    if (follows_pending) {
        /* No successor becomes visible until its fence has been accepted by
         * the queue. On failure the predecessor remains owned by the caller. */
        if (r == VK_SUCCESS) predecessor->successor = s;
        linea_park_unlock(&predecessor->park);
        if (r == VK_SUCCESS) return (long)(uintptr_t)s;
        s->references = 1;
        submission_detach(s, 0, 0);
        submission_release(s);
        return gpu_error(r);
    }
    if (r != VK_SUCCESS) s->status = gpu_error(r);
    linea_park_lock(&worker->park);
    worker->job = s;
    linea_unpark(&worker->park);
    linea_park_unlock(&worker->park);
    if (r == VK_SUCCESS) return (long)(uintptr_t)s;
    const long error = gpu_error(r);
    submission_release(s);
    return error;
}

static void record_host_reads(struct gpu_device *d, VkCommandBuffer command, int inspect_classifier) {
    VkMemoryBarrier after = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT, .dstAccessMask = VK_ACCESS_HOST_READ_BIT };
    VkPipelineStageFlags after_stages = VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT;
    if (inspect_classifier) {
        /* An accepted classifier leaves the transfer's initial tiled
         * count intact, so the host observation also needs that write. */
        after.srcAccessMask |= VK_ACCESS_TRANSFER_WRITE_BIT;
        after_stages |= VK_PIPELINE_STAGE_TRANSFER_BIT;
    }
    d->api.CmdPipelineBarrier(command, after_stages, VK_PIPELINE_STAGE_HOST_BIT,
        0, 1, &after, 0, NULL, 0, NULL);
}

static long gpu_dispatch(unsigned long input, unsigned long right, unsigned long output,
                         struct gpu_kernel_selection kernel, const char *entry,
                         const uint32_t push_words[4], uint32_t push_bytes, unsigned long groups,
                         uint32_t grid_rows, struct gpu_submission *predecessor,
                         struct gpu_submission *right_predecessor) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    /* A generator references only binding 1. The other descriptor bindings
     * use the same allocation without introducing input storage. */
    if (kernel.output_only && (input || right || predecessor || right_predecessor)) return -EINVAL;
    struct gpu_buffer *a = kernel.output_only ? b : (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *c = kernel.output_only ? b : (struct gpu_buffer *)(uintptr_t)right;
    struct gpu_device *d = a->device;
    if (predecessor && predecessor->device != d) return -EINVAL;
    if (right_predecessor && (!predecessor || right_predecessor->device != d ||
        right_predecessor->credit_head == predecessor->credit_head)) return -EINVAL;
    if (kernel.writes_right && (right_predecessor || a == c || buffer_overlap(a, c))) return -EINVAL;
    if (b->device != d || c->device != d ||
        (!kernel.output_only && (buffer_overlap(a, b) || buffer_overlap(c, b))) ||
        a->offset % kernel.input_bytes || b->offset % kernel.output_bytes || c->offset % kernel.right_bytes ||
        !kernel.image || kernel.bytes < 20 || kernel.bytes % 4 || (uintptr_t)kernel.image % 4) return -EINVAL;
    struct gpu_launch launches[workgroup_variants];
    unsigned legal[workgroup_variants], legal_count = 0;
    const char *const *entries = kernel.tune_workgroup ? workgroup_entries(entry) : NULL;
    unsigned long logical_columns = push_words[0];
    if (entries && strcmp(entry, "linea_outer_words_flat") == 0)
        logical_columns *= push_words[1];
    const unsigned available = entries ? workgroup_variants : 1;
    for (unsigned i = 0; i < available; ++i) {
        const uint32_t width = workgroup_widths[i];
        const unsigned long work = entries ? ceil_div(logical_columns, width) : groups;
        if (dispatch_launch(d, entries ? entries[i] : entry, work, grid_rows, kernel.linear_grid, width, &launches[i]))
            legal[legal_count++] = i;
    }
    if (!legal_count) return -EOVERFLOW;
    const struct gpu_launch *launch = &launches[legal[0]];
    struct gpu_classified_grid classified_grid;
    int classified = matrix_classified_grid(d, push_words, kernel.matrix_minimum, &classified_grid);
    long reserved = submission_reserve(a, b, c, predecessor, right_predecessor, kernel.writes_right);
    if (reserved < 0) return reserved;
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)reserved;
    struct gpu_buffer *buffers[3] = { a, b, c };
    int status;
    if (!groups && !predecessor) { submission_detach(s, 0, 0); s->done = 1; return (long)(uintptr_t)s; }
    long error = -EIO;
    VkResult r;
    struct gpu_completion_worker *worker = NULL;
#define GPU_CHECK(expr) do { r = (expr); if (r != VK_SUCCESS) { if (r == VK_ERROR_DEVICE_LOST) device_mark_lost(d); error = gpu_error(r); goto fail; } } while (0)
    const int can_classify = classified;
    const struct gpu_launch *ordinary_launch = launch;
    struct gpu_pipeline *ordinary = NULL;
    classified = 0;
    if (!groups) goto enqueue_worker;
    GPU_CHECK(acquire_pipeline(d, kernel.image, kernel.bytes, launch->entry, &s->kernel));
    if (legal_count > 1) {
        const unsigned choice = workgroup_plan_begin(s, logical_columns, grid_rows, legal, legal_count,
            kernel.image, kernel.bytes, entries);
        if (choice != legal[0]) {
            ordinary = s->kernel;
            s->kernel = NULL;
            launch = &launches[choice];
            GPU_CHECK(acquire_pipeline(d, kernel.image, kernel.bytes, launch->entry, &s->kernel));
        }
    }
    classified = can_classify && matrix_plan_begin(s, push_words, kernel.matrix_minimum, kernel.image, kernel.bytes);
prepare:
    if (classified) {
        GPU_CHECK(acquire_pipeline(d, kernel.image, kernel.bytes, "linea_matmul_classify", &s->classifier));
        GPU_CHECK(acquire_pipeline(d, kernel.image, kernel.bytes, "linea_matmul_tiled", &s->tiled));
        linea_park_lock(&d->storage_changed);
        long scratch = atomic_load(&d->terminal) ? -EIO : buffer_new_with_usage((uintptr_t)d, matrix_indirect_words * sizeof(uint32_t),
            ULONG_MAX, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT | VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT, -ENOMEM, NULL);
        linea_park_unlock(&d->storage_changed);
        if (scratch < 0) { error = scratch; goto fail; }
        s->dispatch_arguments = (struct gpu_buffer *)(uintptr_t)scratch;
    }
    GPU_CHECK(acquire_recording(s));
    const VkDescriptorSet *sets = s->recording.sets;
    VkCommandBuffer command = s->recording.command;
    VkCommandBufferBeginInfo begin = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
        .flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT };
    GPU_CHECK(d->api.BeginCommandBuffer(command, &begin));
    write_dispatch_descriptors(d, sets[0], buffers, NULL);
    if (classified) {
        struct gpu_buffer *classifier_buffers[3] = { a, s->dispatch_arguments, c };
        write_dispatch_descriptors(d, sets[1], classifier_buffers, NULL);
    }
    VkMemoryBarrier before = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_HOST_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT,
        .dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT };
    d->api.CmdPipelineBarrier(command, VK_PIPELINE_STAGE_HOST_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
        VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 0, 1, &before, 0, NULL, 0, NULL);
    if (classified) {
        const struct gpu_classified_resources resources = { s->classifier, s->tiled, s->dispatch_arguments };
        record_classified_matrix(d, command, sets[1], sets[0], s->kernel, push_words, launch, &classified_grid, &resources);
    } else {
        bind_dispatch(d, command, s->kernel, sets[0], push_words, push_bytes);
        d->api.CmdDispatch(command, launch->x, launch->y, 1);
    }
    record_host_reads(d, command, s->matrix_inspect);
    GPU_CHECK(d->api.EndCommandBuffer(command));
    if (!s->recording.fence) {
        VkFenceCreateInfo fence_info = { .sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
        VkFence fence;
        GPU_CHECK(d->api.CreateFence(d->logical, &fence_info, NULL, &fence));
        s->recording.fence = fence;
    }
enqueue_worker:;
    int follows_pending = submission_follow_pending(s);
    if (follows_pending < 0) { error = follows_pending; goto reject; }
    if (!follows_pending) {
        status = acquire_completion_worker(d, &worker);
        if (status != 0) { error = -status; goto fail; }
    }
    execution_finish_preparation(s, 1);
    if (ordinary) pipeline_release(d, ordinary);
    return submission_enqueue(s, worker, follows_pending, groups != 0);
fail:
    /* No command was submitted on this path. The ordinary plan can still
     * use the existing input and output reservation if optional setup failed. */
    if ((classified || ordinary) && !atomic_load(&d->terminal)) {
        classified = 0;
        execution_finish_preparation(s, 0);
        recording_destroy(d, &s->recording);
        s->recording = (struct gpu_recording){0};
        discard_classified_resources(s);
        if (ordinary) {
            pipeline_release(d, s->kernel);
            s->kernel = ordinary;
            ordinary = NULL;
            launch = ordinary_launch;
        }
        goto prepare;
    }
reject:
    if (ordinary) pipeline_release(d, ordinary);
    submission_detach(s, 0, 0);
    submission_release(s);
    return error;
#undef GPU_CHECK
}

static long submit_map(unsigned long input, unsigned long output, struct gpu_kernel_selection kernel,
                       unsigned long count, struct gpu_submission *predecessor) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    if (count > UINT32_MAX || count > a->bytes / kernel.input_bytes || count > b->bytes / kernel.output_bytes) return -EINVAL;
    const uint32_t push[4] = { (uint32_t)count, 0, 0, 0 };
    return gpu_dispatch(input, input, output, kernel, "linea_map", push, 4,
                        ceil_div(count, gpu_workgroup_width), 0, predecessor, NULL);
}

long linea_gpu_submit(unsigned long input, unsigned long output, const void *image,
                      unsigned long image_bytes, unsigned long count) {
    return submit_map(input, output, (struct gpu_kernel_selection){ .image = image, .bytes = image_bytes,
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4 }, count, NULL);
}

long linea_gpu_buffer_sized_like(unsigned long input, unsigned long bytes) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)input;
    return b->arena ? linea_gpu_arena_buffer_new((unsigned long)(uintptr_t)b->arena, bytes) :
        linea_gpu_buffer_new((unsigned long)(uintptr_t)b->device, bytes);
}

/* The tensor job keeps this storage private until a successful submission
 * has written the entire result. Previous contents need no initialization. */
long linea_gpu_result_buffer_sized_like(unsigned long input, unsigned long bytes) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)input;
    if (b->arena) return linea_gpu_buffer_sized_like(input, bytes);
    struct gpu_device *d = b->device;
    linea_park_lock(&d->storage_changed);
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (atomic_load(&d->terminal)) {
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
        linea_park_unlock(&d->storage_changed);
        return -EIO;
    }
    struct gpu_buffer *cached = d->idle_result;
    if (cached && cached->bytes == bytes) {
        d->idle_result = NULL;
        cached->references = 1;
        cached->content_identity = 0;
    } else cached = NULL;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    long result;
    if (cached) {
        device_retain(d);
        result = (long)(uintptr_t)cached;
    } else {
        result = buffer_new((unsigned long)(uintptr_t)d, bytes, ULONG_MAX);
        if (result > 0) ((struct gpu_buffer *)(uintptr_t)result)->reusable_result = 1;
    }
    linea_park_unlock(&d->storage_changed);
    return result;
}

long linea_gpu_buffer_like(unsigned long buffer) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)buffer;
    return linea_gpu_buffer_sized_like(buffer, b->bytes);
}

long linea_gpu_upload(unsigned long buffer, unsigned long at, unsigned long bytes) {
    return linea_gpu_buffer_write(buffer, (const void *)(uintptr_t)at, bytes);
}

long linea_gpu_download_into(unsigned long buffer, unsigned long at, unsigned long bytes) {
    return linea_gpu_buffer_read(buffer, (void *)(uintptr_t)at, bytes);
}

static long download_owned(unsigned long buffer, unsigned long bytes, int boolean_words) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)buffer;
    if (bytes > b->bytes) return -EINVAL;
    unsigned long host_bytes = boolean_words ? bytes / sizeof(uint32_t) : bytes;
    unsigned long reserved = host_bytes ? host_bytes : 1;
    unsigned long at = linea_alloc_for_overwrite(reserved);
    if (!at) return -ENOMEM;
    long status = at <= LONG_MAX ? buffer_read(buffer, (void *)(uintptr_t)at, bytes, boolean_words) : -EOVERFLOW;
    if (status < 0) {
        linea_free(at, reserved, 8);
        return status;
    }
    return (long)at;
}

long linea_gpu_download_owned(unsigned long buffer, unsigned long bytes) {
    return download_owned(buffer, bytes, 0);
}

long linea_gpu_upload_bool(unsigned long buffer, unsigned long at, unsigned long count) {
    if (count > ULONG_MAX / sizeof(uint32_t)) return -EOVERFLOW;
    return buffer_write(buffer, (const void *)(uintptr_t)at, count * sizeof(uint32_t), 1);
}

long linea_gpu_download_bool_into(unsigned long buffer, unsigned long at, unsigned long count) {
    if (count > ULONG_MAX / sizeof(uint32_t)) return -EOVERFLOW;
    return buffer_read(buffer, (void *)(uintptr_t)at, count * sizeof(uint32_t), 1);
}

long linea_gpu_download_bool_owned(unsigned long buffer, unsigned long count) {
    if (count > ULONG_MAX / sizeof(uint32_t)) return -EOVERFLOW;
    return download_owned(buffer, count * sizeof(uint32_t), 1);
}

static long kernel_image(struct gpu_device *d, unsigned long handle, unsigned allowed_kinds,
                         struct gpu_kernel_selection *selected) {
    const struct linea_gpu_kernel *kernel = (const struct linea_gpu_kernel *)(uintptr_t)handle;
    const unsigned long profiles = LINEA_GPU_KERNEL_VARIANTS | LINEA_GPU_KERNEL_FMA_VARIANTS |
        LINEA_GPU_KERNEL_CLASSIFIED_MATRIX;
    const unsigned long wide_profiles = LINEA_GPU_KERNEL_F64 | LINEA_GPU_KERNEL_I64;
    const unsigned long flags = kernel->kind & UINT32_MAX;
    const unsigned long wide = flags & wide_profiles;
    const int typed = !!(flags & LINEA_GPU_KERNEL_BINDING_WIDTHS);
    const int converts = !!(flags & LINEA_GPU_KERNEL_MIXED_CONVERSION);
    const int direct_f64 = !!(flags & LINEA_GPU_KERNEL_F64_DIRECT);
    const unsigned long kind = flags & ~(profiles | LINEA_GPU_KERNEL_LINEAR_GRID | wide_profiles |
        LINEA_GPU_KERNEL_BINDING_WIDTHS | LINEA_GPU_KERNEL_MIXED_CONVERSION |
        LINEA_GPU_KERNEL_WORKGROUP_VARIANTS | LINEA_GPU_KERNEL_F64_DIRECT);
    if (kind == 2 && (flags & LINEA_GPU_KERNEL_WORKGROUP_VARIANTS)) return -EINVAL;
    const uint32_t payload = (uint32_t)(kernel->kind >> 32);
    const uint32_t minimum = typed ? 0 : payload;
    if (minimum && (kind != 2 || (flags & profiles) != profiles ||
        !(flags & LINEA_GPU_KERNEL_LINEAR_GRID) || minimum > UINT32_C(0x7fffffff))) return -EINVAL;
    if (kind > LINEA_GPU_KERNEL_ZIP_WORDS || !(allowed_kinds & (1u << kind))) return -EINVAL;
    if (wide && (wide == wide_profiles || (flags & profiles) || (!typed && kind == LINEA_GPU_KERNEL_ZIP_WORDS)))
        return -EINVAL;
    if ((converts && !typed) || ((converts || direct_f64) && wide != LINEA_GPU_KERNEL_F64)) return -EINVAL;
    unsigned long input_bytes = wide ? 8 : 4, right_bytes = input_bytes, output_bytes = input_bytes;
    if (typed) {
        if ((kind != 0 && kind != 1 && kind != 2 && kind != LINEA_GPU_KERNEL_ZIP_WORDS) || payload >> 24 || (flags & LINEA_GPU_KERNEL_CLASSIFIED_MATRIX))
            return -EINVAL;
        input_bytes = payload & 255u;
        right_bytes = (payload >> 8) & 255u;
        output_bytes = (payload >> 16) & 255u;
        if ((input_bytes != 4 && input_bytes != 8) || (right_bytes != 4 && right_bytes != 8) ||
            (output_bytes != 4 && output_bytes != 8) || ((kind == 0 || kind == 2) && input_bytes != right_bytes) ||
            (!wide && (input_bytes == 8 || right_bytes == 8 || output_bytes == 8))) return -EINVAL;
    }
    const int unavailable = (wide == LINEA_GPU_KERNEL_F64 && (!d->f64_native || (!direct_f64 && !d->shader_int64))) ||
        (converts && !d->f32_f64_native) || (wide == LINEA_GPU_KERNEL_I64 && !d->shader_int64);
    struct linea_gpu_image image = { kernel->image, kernel->bytes };
    uint32_t matrix_minimum = 0;
    if (flags & LINEA_GPU_KERNEL_VARIANTS) {
        const struct linea_gpu_kernel_variants *variants = (const struct linea_gpu_kernel_variants *)kernel;
        if (d->float_mode == f32_native && variants->native.image) image = variants->native;
        else if (d->float_mode >= f32_guarded && variants->guarded.image) image = variants->guarded;
        if (d->f32_fma && (flags & LINEA_GPU_KERNEL_FMA_VARIANTS)) {
            const struct linea_gpu_kernel_fma_variants *fma = (const struct linea_gpu_kernel_fma_variants *)kernel;
            if (d->float_mode == f32_native && fma->native_fma.image) image = fma->native_fma;
            else if (d->float_mode == f32_guarded && fma->guarded_fma.image) {
                image = fma->guarded_fma;
                matrix_minimum = minimum;
            }
        }
    }
    *selected = (struct gpu_kernel_selection){ .image = image.image, .bytes = image.bytes,
        .input_bytes = input_bytes, .right_bytes = right_bytes, .output_bytes = output_bytes,
        .direct_f64 = direct_f64,
        .linear_grid = !!(flags & LINEA_GPU_KERNEL_LINEAR_GRID),
        .tune_workgroup = !!(flags & LINEA_GPU_KERNEL_WORKGROUP_VARIANTS), .matrix_minimum = matrix_minimum };
    return unavailable ? -ENODEV : 0;
}

long linea_gpu_map(unsigned long input, unsigned long output, unsigned long kernel, unsigned long count) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    long status = kernel_image(a->device, kernel, 1u << 0, &image);
    if (status < 0) return status;
    return submit_map(input, output, image, count, NULL);
}

/* Narrow seeds occupy byte 4. At byte 8, an integer-encoded seed uses
 * explicit low/high words, while a native Float64 uses the same scalar
 * byte representation as typed resident storage. */
static uint32_t push_scalar_bits(uint32_t push[4], unsigned long count, unsigned long bits,
                                 unsigned long element_bytes, int direct_f64) {
    push[0] = (uint32_t)count;
    if (element_bytes == 4) {
        push[1] = (uint32_t)bits;
        return 8;
    }
    push[1] = 0;
    if (direct_f64) {
        const uint64_t scalar_bits = (uint64_t)bits;
        memcpy(&push[2], &scalar_bits, sizeof(scalar_bits));
    } else {
        push[2] = (uint32_t)bits;
        push[3] = (uint32_t)(bits >> 32);
    }
    return 16;
}

static long submit_reduce(unsigned long input, unsigned long output, unsigned long kernel,
                          unsigned long count, unsigned long initial_bits, struct gpu_submission *prior) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    long status = kernel_image(a->device, kernel, 1u << 1, &image);
    if (status < 0) return status;
    if (count > UINT32_MAX || (image.output_bytes == 4 && initial_bits > UINT32_MAX) ||
        count > a->bytes / image.input_bytes || b->bytes < image.output_bytes) return -EINVAL;
    uint32_t push[4] = {0};
    const uint32_t push_bytes = push_scalar_bits(push, count, initial_bits, image.output_bytes, image.direct_f64);
    return gpu_dispatch(input, input, output, image, "linea_reduce", push, push_bytes, 1, 0, prior, NULL);
}

long linea_gpu_reduce(unsigned long input, unsigned long output, unsigned long kernel,
                      unsigned long count, unsigned long initial_bits) {
    return submit_reduce(input, output, kernel, count, initial_bits, NULL);
}

long linea_gpu_reduce_after(unsigned long predecessor, unsigned long input, unsigned long output,
                            unsigned long kernel, unsigned long count, unsigned long initial_bits) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    long result = submit_reduce(input, output, kernel, count, initial_bits, prior);
    if (result >= 0) submission_release(prior);
    return result;
}

static long submit_uniform(unsigned long input, unsigned long output, struct gpu_kernel_selection image,
                           unsigned long count, unsigned long uniform_bits, struct gpu_submission *predecessor) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    if (count > UINT32_MAX || (image.right_bytes == 4 && uniform_bits > UINT32_MAX) ||
        count > a->bytes / image.input_bytes || count > b->bytes / image.output_bytes) return -EINVAL;
    uint32_t push[4] = {0};
    const uint32_t push_bytes = push_scalar_bits(push, count, uniform_bits, image.right_bytes, image.direct_f64);
    return gpu_dispatch(input, input, output, image, "linea_uniform", push, push_bytes,
                        ceil_div(count, gpu_workgroup_width), 0, predecessor, NULL);
}

long linea_gpu_map_uniform(unsigned long input, unsigned long output, unsigned long kernel,
                           unsigned long count, unsigned long uniform_bits) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    long status = kernel_image(a->device, kernel, 1u << 1, &image);
    if (status < 0) return status;
    return submit_uniform(input, output, image, count, uniform_bits, NULL);
}

long linea_gpu_map_after(unsigned long predecessor, unsigned long input, unsigned long output,
                         unsigned long kernel, unsigned long count, unsigned long use_uniform,
                         unsigned long uniform_bits) {
    if (!predecessor || use_uniform > 1) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_kernel_selection image;
    long result = kernel_image(a->device, kernel, use_uniform ? 1u << 1 : 1u << 0, &image);
    if (result < 0) return result;
    result = use_uniform ? submit_uniform(input, output, image, count, uniform_bits, prior) :
        submit_map(input, output, image, count, prior);
    if (result >= 0) submission_release(prior);
    return result;
}

struct gpu_matrix_geometry { unsigned long left, right, result; };

static int matrix_geometry(unsigned long rows, unsigned long inner, unsigned long columns,
                           struct gpu_matrix_geometry *geometry) {
    if (rows > UINT32_MAX || inner > UINT32_MAX || columns > UINT32_MAX ||
        (inner && rows > UINT32_MAX / inner) || (columns && inner > UINT32_MAX / columns) ||
        (columns && rows > UINT32_MAX / columns)) return 0;
    *geometry = (struct gpu_matrix_geometry){ rows * inner, inner * columns, rows * columns };
    return 1;
}

static int outer_result_count(unsigned long width, unsigned long height, unsigned long *count) {
    if (width > UINT32_MAX || height > UINT32_MAX || (width && height > UINT32_MAX / width)) return 0;
    *count = width * height;
    return 1;
}

static uint32_t outer_grid_rows(const struct gpu_device *d, unsigned long width, unsigned long height) {
    return width && height && ceil_div(width, gpu_workgroup_width) <= d->properties.limits.maxComputeWorkGroupCount[0] &&
        height <= d->properties.limits.maxComputeWorkGroupCount[1] ? (uint32_t)height : 0;
}

struct gpu_pipeline_step {
    struct gpu_kernel_selection image;
    struct gpu_launch launch, workgroups[workgroup_variants - 1];
    uint32_t push[4], push_bytes;
    struct gpu_buffer *right;
    unsigned long input_bytes, right_bytes, output_bytes, output_elements;
};

struct gpu_pipeline_recording {
    struct gpu_pipeline_step steps[LINEA_GPU_PIPELINE_BATCH_LIMIT];
    unsigned long scratch[2], output_bytes, before_scratch_growth;
    unsigned count, length;
    int has_alternative;
};

struct gpu_batch_classification {
    struct gpu_classified_grid grid;
    unsigned step;
    int available;
};

struct gpu_batch_choice {
    const struct gpu_pipeline_recording *recording;
    const struct gpu_batch_classification *classified;
    unsigned workgroup;
};

/* A recording can change the width of each eligible stage. Other stages
 * keep their ordinary launch. The shape key records which combinations
 * exist so a candidate's index always identifies the same combination. */
static void add_batch_choices(struct gpu_batch_choice *choices, unsigned *count, unsigned *alternatives,
                              struct gpu_batch_choice choice, enum gpu_batch_traversal traversal) {
    unsigned widths = 1;
    for (unsigned i = 0; i < choice.recording->count; ++i)
        for (unsigned width = 1; width < workgroup_variants; ++width)
            if (choice.recording->steps[i].workgroups[width - 1].entry) widths |= 1u << width;
    for (unsigned width = 0; width < workgroup_variants; ++width) {
        if (!(widths & (1u << width))) continue;
        choice.workgroup = width;
        choices[(*count)++] = choice;
        *alternatives |= 1u << ((unsigned)traversal * workgroup_variants + width);
    }
}

/* Legality and image admission are shared with standalone matrix dispatch.
 * Profitability comes from the complete mixed recording, including the
 * real producer of the left operand and any in-queue exact fallback. */
static struct gpu_batch_classification qualified_batch_classification(struct gpu_device *d,
                                                                      const struct gpu_pipeline_recording *plan) {
    struct gpu_batch_classification candidate = {0};
    /* Both indirect alternatives are recorded even when one dispatches
     * zero work. Reserve space for them and the classifier itself. */
    if (plan->count > LINEA_GPU_PIPELINE_BATCH_LIMIT - 2) return candidate;
    for (unsigned i = 0; i < plan->count; ++i) {
        const struct gpu_pipeline_step *step = &plan->steps[i];
        if (!matrix_classified_grid(d, step->push, step->image.matrix_minimum, &candidate.grid)) continue;
        candidate.available = 1;
        candidate.step = i;
        break;
    }
    return candidate;
}

static long select_elementwise_launch(struct gpu_device *d, const char *entry, unsigned long columns, uint32_t rows,
                                      struct gpu_pipeline_step *step) {
    const struct gpu_kernel_selection *image = &step->image;
    const char *const *entries = image->tune_workgroup ? workgroup_entries(entry) : NULL;
    const unsigned variants = entries ? workgroup_variants : 1;
    for (unsigned i = 0; i < variants; ++i) {
        struct gpu_launch launch;
        const uint32_t width = workgroup_widths[i];
        if (!dispatch_launch(d, entries ? entries[i] : entry, ceil_div(columns, width), rows,
                             image->linear_grid, width, &launch)) continue;
        if (!step->launch.entry) step->launch = launch;
        else step->workgroups[i - 1] = launch;
    }
    return step->launch.entry ? 0 : -EOVERFLOW;
}

static long select_pipeline_step(struct gpu_device *d, enum gpu_pipeline_kind kind, unsigned long kernel,
                                 unsigned long scalar, unsigned long count, struct gpu_pipeline_step *step) {
    if (!kernel) return -EINVAL;
    struct gpu_kernel_selection *image = &step->image;
    long status = kernel_image(d, kernel, kind == pipeline_map ? 1u << 0 : 1u << 1, image);
    if (status < 0) return status;
    if (!image->image || image->bytes < 20 || image->bytes % 4 || (uintptr_t)image->image % 4) return -EINVAL;
    step->input_bytes = count * image->input_bytes;
    step->output_elements = kind == pipeline_reduce ? 1 : count;
    step->output_bytes = step->output_elements * image->output_bytes;
    step->push[0] = (uint32_t)count;
    step->push_bytes = 4;
    if (kind != pipeline_map) {
        const unsigned long width = kind == pipeline_reduce ? image->output_bytes : image->right_bytes;
        if (width == 4 && scalar > UINT32_MAX) return -EINVAL;
        step->push_bytes = push_scalar_bits(step->push, count, scalar, width, image->direct_f64);
    }
    if (kind == pipeline_reduce)
        return dispatch_launch(d, "linea_reduce", 1, 0, 0, gpu_workgroup_width, &step->launch) ? 0 : -EOVERFLOW;
    const char *entry = kind == pipeline_uniform ? "linea_uniform" : "linea_map";
    return select_elementwise_launch(d, entry, count, 0, step);
}

static long select_pipeline_binary_step(struct gpu_device *d, const struct gpu_pipeline_stage *stage,
                                        unsigned long count, struct gpu_pipeline_step *step) {
    const int matrix = stage->kind == pipeline_matrix;
    const int outer = stage->kind == pipeline_outer;
    struct gpu_kernel_selection *image = &step->image;
    const unsigned kinds = matrix ? 1u << 2 : (1u << 1) | (1u << LINEA_GPU_KERNEL_ZIP_WORDS);
    long status = kernel_image(d, stage->kernel, kinds, image);
    if (status < 0) return status;
    if (!image->image || image->bytes < 20 || image->bytes % 4 || (uintptr_t)image->image % 4) return -EINVAL;
    struct gpu_buffer *right = (struct gpu_buffer *)(uintptr_t)stage->right;
    if (right->device != d || right->offset % image->right_bytes) return -EINVAL;

    struct gpu_matrix_geometry geometry = { count, count, count };
    if (matrix) {
        if (!matrix_geometry(stage->rows, stage->inner, stage->columns, &geometry)) return -EOVERFLOW;
    } else if (outer) {
        geometry.left = stage->columns;
        geometry.right = stage->rows;
        if (!outer_result_count(geometry.left, geometry.right, &geometry.result)) return -EOVERFLOW;
    }
    if (geometry.left != count || geometry.right > right->bytes / image->right_bytes) return -EINVAL;
    step->right = right;
    step->input_bytes = count * image->input_bytes;
    step->right_bytes = geometry.right * image->right_bytes;
    step->output_elements = geometry.result;
    step->output_bytes = geometry.result * image->output_bytes;
    step->push[0] = (uint32_t)geometry.result;
    step->push_bytes = 4;
    if (outer) {
        const uint32_t rows = outer_grid_rows(d, geometry.left, geometry.right);
        step->push[0] = (uint32_t)geometry.left;
        step->push[1] = (uint32_t)geometry.right;
        step->push_bytes = 8;
        return select_elementwise_launch(d, rows ? "linea_outer_words" : "linea_outer_words_flat",
            rows ? geometry.left : geometry.result, rows, step);
    }
    if (!matrix) return select_elementwise_launch(d, "linea_zip", count, 0, step);
    step->push[1] = (uint32_t)stage->rows;
    step->push[2] = (uint32_t)stage->inner;
    step->push[3] = (uint32_t)stage->columns;
    step->push_bytes = 16;
    return dispatch_launch(d, "linea_matmul", ceil_div(geometry.result, gpu_workgroup_width), 0,
        image->linear_grid, gpu_workgroup_width, &step->launch) ? 0 : -EOVERFLOW;
}

static void keep_last_pipeline_write(struct gpu_pipeline_recording *plan, unsigned long prefix) {
    const unsigned previous = plan->count - 1;
    const unsigned long bytes = plan->steps[previous].output_bytes;
    if (bytes > plan->scratch[previous % 2]) {
        plan->scratch[previous % 2] = bytes;
        plan->before_scratch_growth = prefix;
    }
}

static void append_pipeline_step(struct gpu_pipeline_recording *plan, const struct gpu_pipeline_step *step) {
    if (!step->output_bytes) return;
    if (plan->count) keep_last_pipeline_write(plan, plan->length);
    plan->steps[plan->count++] = *step;
}

static long plan_pipeline(struct gpu_buffer *input, const struct gpu_pipeline_stage *stages, unsigned long stage_count,
                          unsigned long count, int materialize, struct gpu_pipeline_recording *plan) {
    struct gpu_device *d = input->device;
    unsigned long width = 0, last_write = 0;
    for (unsigned i = 0; i < stage_count; ++i) {
        const struct gpu_pipeline_stage *stage = &stages[i];
        struct gpu_pipeline_step first = {0}, last = {0};
        const int materialized_only = stage->kind == pipeline_reduce && !stage->kernel && stage->map_kernel;
        long result = materialized_only ? -ENODEV :
            (stage->right ? select_pipeline_binary_step(d, stage, count, &last) :
                select_pipeline_step(d, stage->kind, stage->kernel, stage->scalar_bits, count, &last));
        const int comparable = result == 0 && count && stage->kind == pipeline_reduce && stage->map_kernel;
        if ((comparable && materialize) || (result == -ENODEV && stage->kind == pipeline_reduce && stage->map_kernel)) {
            const struct gpu_kernel_selection fused = last.image;
            result = select_pipeline_step(d, pipeline_map, stage->map_kernel, 0, count, &first);
            if (result < 0) return result;
            result = select_pipeline_step(d, pipeline_reduce, stage->combine_kernel, stage->scalar_bits, count, &last);
            if (result < 0) return result;
            if (first.image.output_bytes != last.image.input_bytes || last.image.input_bytes != last.image.output_bytes ||
                (!materialized_only && (first.image.input_bytes != fused.input_bytes || last.image.output_bytes != fused.output_bytes)))
                return -EINVAL;
        } else if (result < 0) return result;

        const unsigned long incoming = first.image.image ? first.image.input_bytes : last.image.input_bytes;
        if (i ? width != incoming : (count > input->bytes / incoming || input->offset % incoming)) return -EINVAL;
        /* Keep a materialized reduction intact. Only complete logical
         * stages may enter the prefix or change its published extent. */
        const unsigned dispatches = (first.output_bytes != 0) + (last.output_bytes != 0);
        if (dispatches > LINEA_GPU_PIPELINE_BATCH_LIMIT - plan->count) {
            if (materialize) return -E2BIG;
            break;
        }
        append_pipeline_step(plan, &first);
        append_pipeline_step(plan, &last);
        ++plan->length;
        if (dispatches) last_write = plan->length;
        plan->has_alternative |= comparable;
        width = last.image.output_bytes;
        count = last.output_elements;
        plan->output_bytes = last.output_bytes;
    }
    /* A zero-output tail has no dispatch. The last physical dispatch
     * still needs writable storage for its nonempty result. */
    if (plan->count && !plan->output_bytes) keep_last_pipeline_write(plan, last_write);
    return 0;
}

static int pipeline_matches(const struct gpu_pipeline_policy *entry, const struct gpu_pipeline_stage *stages,
                            unsigned long length, unsigned long count, unsigned alternatives) {
    if (entry->length != length || entry->elements != count || entry->alternatives != alternatives) return 0;
    for (unsigned i = 0; i < length; ++i) {
        const struct gpu_pipeline_stage *a = &entry->stages[i], *b = &stages[i];
        if (a->kind != b->kind || a->kernel != b->kernel ||
            a->map_kernel != b->map_kernel || a->combine_kernel != b->combine_kernel ||
            a->rows != b->rows || a->inner != b->inner || a->columns != b->columns) return 0;
    }
    return 1;
}

static const struct gpu_launch *pipeline_launch(const struct gpu_pipeline_step *step, unsigned workgroup) {
    return workgroup && step->workgroups[workgroup - 1].entry ? &step->workgroups[workgroup - 1] : &step->launch;
}

static int pipeline_step_present(const struct gpu_batch_choice *choice, unsigned count,
                                 const struct gpu_pipeline_step *step, const char *entry) {
    const struct gpu_pipeline_step *steps = choice->recording->steps;
    for (unsigned i = 0; i < count; ++i)
        if (steps[i].image.image == step->image.image && steps[i].image.bytes == step->image.bytes &&
            strcmp(pipeline_launch(&steps[i], choice->workgroup)->entry, entry) == 0) return 1;
    return 0;
}

static unsigned pipeline_cold_entries(struct gpu_device *d, const struct gpu_batch_choice *ordinary,
                                      const struct gpu_batch_choice *alternative) {
    unsigned missing = 0;
    if (pthread_mutex_lock(&d->pipeline_lock) != 0) abort();
    for (unsigned i = 0; i < alternative->recording->count; ++i) {
        const struct gpu_pipeline_step *step = &alternative->recording->steps[i];
        const char *entry = pipeline_launch(step, alternative->workgroup)->entry;
        if (pipeline_step_present(ordinary, ordinary->recording->count, step, entry) ||
            pipeline_step_present(alternative, i, step, entry)) continue;
        if (!find_pipeline(d, step->image.image, step->image.bytes, entry)) ++missing;
    }
    if (pthread_mutex_unlock(&d->pipeline_lock) != 0) abort();
    return missing;
}

static struct gpu_matrix_contents batch_matrix_contents(struct gpu_device *d, struct gpu_buffer *left,
                                                         const struct gpu_pipeline_step *step,
                                                         unsigned long pipeline) {
    if (!pipeline) return (struct gpu_matrix_contents){0};
    return (struct gpu_matrix_contents){
        .key = { .pipeline = pipeline, .rows = step->push[1], .inner = step->push[2],
            .columns = step->push[3], .minimum = step->image.matrix_minimum },
        .left = buffer_content_identity(d, left),
        .right = buffer_content_identity(d, step->right),
    };
}

/* Classification changes a matrix stage, while alternate workgroup widths
 * change other stages in the same recording. Measure each dimension alone
 * first. Combine them when every measured width sample beat every baseline
 * sample. Materialization can create an entirely different parallel map,
 * so each recording must first measure its own widths. */
static unsigned pipeline_exploration_candidates(const struct gpu_batch_choice *choices, unsigned count,
                                                const struct gpu_execution_plan *plan) {
    unsigned enabled = 0;
    for (unsigned i = 0; i < count; ++i) {
        const struct gpu_batch_choice *choice = &choices[i];
        if (!choice->classified || !choice->workgroup || plan->trained[i]) {
            enabled |= 1u << i;
            continue;
        }
        unsigned width = count, ordinary = count;
        for (unsigned j = 0; j < i; ++j) {
            if (choices[j].recording != choice->recording || choices[j].classified) continue;
            if (choices[j].workgroup == choice->workgroup) width = j;
            if (!choices[j].workgroup) ordinary = j;
        }
        if (width == count || ordinary == count) continue;
        if (plan->trained[width] != 1 + execution_samples || plan->trained[ordinary] != 1 + execution_samples) continue;
        uint64_t widest = 0, ordinary_best = UINT64_MAX;
        for (unsigned k = 0; k < execution_samples; ++k) {
            if (plan->elapsed[width][k] > widest) widest = plan->elapsed[width][k];
            if (plan->elapsed[ordinary][k] < ordinary_best) ordinary_best = plan->elapsed[ordinary][k];
        }
        if (widest < ordinary_best) enabled |= 1u << i;
    }
    return enabled;
}

static struct gpu_pipeline_policy *pipeline_policy_begin(struct gpu_submission *s, struct gpu_buffer *input,
                                                        const struct gpu_pipeline_stage *stages,
                                                        unsigned long length, unsigned long count,
                                                        const struct gpu_batch_choice *choices, unsigned variants,
                                                        unsigned alternatives, unsigned *selected) {
    struct gpu_device *d = s->device;
    /* Classification and width selection can reuse the same lookups. */
    unsigned cold_entries[execution_variant_limit] = {0};
    unsigned width_costs[2][workgroup_variants] = {0}, checked_widths[2] = {1, 0};
    unsigned classifier_costs[2] = {0}, checked_classifiers = 0;
    for (unsigned i = 1; i < variants; ++i) {
        const struct gpu_batch_choice *choice = &choices[i];
        const unsigned recording = choice->recording != choices[0].recording;
        const unsigned width = choice->workgroup;
        if (!(checked_widths[recording] & (1u << width))) {
            width_costs[recording][width] = pipeline_cold_entries(d, &choices[0], choice);
            checked_widths[recording] |= 1u << width;
        }
        cold_entries[i] = width_costs[recording][width];
        if (choice->classified) {
            if (!(checked_classifiers & (1u << recording))) {
                const struct gpu_pipeline_step *step = &choice->recording->steps[choice->classified->step];
                classifier_costs[recording] = matrix_cold_classifiers(d, step->image.image, step->image.bytes);
                checked_classifiers |= 1u << recording;
            }
            cold_entries[i] += classifier_costs[recording];
        }
    }
    unsigned long resident_matrix = 0;
    const struct gpu_pipeline_step *first = &choices[0].recording->steps[0];
    if (first->image.matrix_minimum) {
        if (pthread_mutex_lock(&d->pipeline_lock) != 0) abort();
        const struct gpu_pipeline *pipeline = find_pipeline(d, first->image.image, first->image.bytes, first->launch.entry);
        if (pipeline) resident_matrix = pipeline->identity;
        if (pthread_mutex_unlock(&d->pipeline_lock) != 0) abort();
    }
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    const int isolated = d->active_submissions == 1;
    struct gpu_pipeline_policy *entry = NULL;
    if (atomic_load(&d->terminal)) goto done;
    for (unsigned i = 0; i < pipeline_policy_slots; ++i) {
        if (!pipeline_matches(&d->pipeline_policies[i], stages, length, count, alternatives)) continue;
        entry = &d->pipeline_policies[i];
        break;
    }
    if (!entry && isolated) {
        entry = &d->pipeline_policies[d->next_pipeline_policy];
        d->next_pipeline_policy = (d->next_pipeline_policy + 1) % pipeline_policy_slots;
        *entry = (struct gpu_pipeline_policy){ .length = length, .elements = count, .alternatives = alternatives };

        for (unsigned i = 0; i < length; ++i) {
            entry->stages[i] = stages[i];
            /* Bindings and push values belong to the request. They do not
             * change the recorded shader choices or their preparation cost. */
            entry->stages[i].right = 0;
            entry->stages[i].scalar_bits = 0;
        }
    }
    if (entry) {
        s->batch_creation_ns = entry->creation_ns;
        enum gpu_matrix_evidence evidence = matrix_unknown;
        if (isolated && resident_matrix && !input->in_flight && !first->right->in_flight) {
            const struct gpu_matrix_contents key = batch_matrix_contents(d, input, first, resident_matrix);
            if (key.left && key.right) {
                const struct gpu_matrix_contents *known = matrix_find_contents(d, key);
                if (known) evidence = known->evidence;
            }
        }
        unsigned unavailable = 0;
        for (unsigned i = 1; i < variants; ++i) {
            const struct gpu_batch_classification *classifier = choices[i].classified;
            if (!classifier) continue;
            struct gpu_execution_preparation *recovery = &entry->classifier_recovery[i];
            const enum gpu_matrix_evidence candidate = classifier->step ? matrix_unknown : evidence;
            if (candidate == matrix_rejected) unavailable |= 1u << i;
            else if (candidate == matrix_unknown && recovery->skip) {
                --recovery->skip;
                unavailable |= 1u << i;
            }
        }
        entry->policy.enabled = pipeline_exploration_candidates(choices, variants, &entry->policy);
        *selected = execution_select(s, &entry->policy, variants, cold_entries, isolated, unavailable);
    }
done:
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    return entry;
}

static void pipeline_note_creation(struct gpu_submission *s, struct gpu_pipeline_policy *entry) {
    if (!entry || s->timing.choice) return;
    struct gpu_device *d = s->device;
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (d->execution_sample == s) {
        for (unsigned i = 0; i < s->batch->count; ++i) {
            const uint64_t cost = s->batch->pipelines[i]->creation_ns;
            if (cost > entry->creation_ns) entry->creation_ns = cost;
        }
    }
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
}

static struct gpu_buffer *checkout_batch_scratch(struct gpu_device *d, unsigned long bytes) {
    struct gpu_buffer *buffer = NULL;
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (!atomic_load(&d->terminal)) {
        for (unsigned i = 0; i < idle_batch_scratch_slots; ++i) {
            struct gpu_buffer *candidate = d->idle_batch_scratch[i];
            if (!candidate || candidate->capacity != bytes) continue;
            if (candidate->references || candidate->in_flight || candidate->arena) abort();
            memmove(d->idle_batch_scratch + i, d->idle_batch_scratch + i + 1,
                (idle_batch_scratch_slots - i - 1) * sizeof(d->idle_batch_scratch[0]));
            d->idle_batch_scratch[idle_batch_scratch_slots - 1] = NULL;
            candidate->references = 1;
            buffer = candidate;
            break;
        }
    }
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    if (buffer) device_retain(d);
    return buffer;
}

static long allocate_batch_region(struct gpu_device *d, unsigned long bytes, VkBufferUsageFlags usage,
                                  VkDeviceSize *required) {
    if (atomic_load(&d->terminal)) return -EIO;
    const unsigned long remaining = batch_scratch_limit - d->batch_scratch_bytes;
    return buffer_new_with_usage((unsigned long)(uintptr_t)d, bytes, remaining, usage, -EAGAIN, required);
}

static long acquire_batch_region(struct gpu_device *d, unsigned long bytes, VkBufferUsageFlags usage,
                                 struct gpu_buffer **buffer, unsigned long owned) {
    VkDeviceSize required = 0;
    long result = allocate_batch_region(d, bytes, usage, &required);
    if (result == -EAGAIN && d->idle_batch_scratch[0]) {
        evict_idle_scratch(d);
        result = allocate_batch_region(d, bytes, usage, &required);
    }
    if (result == -EAGAIN && required <= batch_scratch_limit - owned) return -EBUSY;
    if (result < 0) return result;
    *buffer = (struct gpu_buffer *)(uintptr_t)result;
    d->batch_scratch_bytes += (*buffer)->allocated;
    return 0;
}

static long try_batch_scratch(struct gpu_submission *s, const unsigned long bytes[2], int classified) {
    struct gpu_device *d = s->device;
    if (atomic_load(&d->terminal)) return -EIO;
    unsigned long owned = 0;
    /* Take all matching capacities before evicting unmatched idle space.
     * An exact-capacity hit does not pin an oversized allocation. */
    for (unsigned i = 0; i < 2 && bytes[i]; ++i) {
        s->batch->scratch[i] = checkout_batch_scratch(d, bytes[i]);
        if (s->batch->scratch[i]) owned += s->batch->scratch[i]->allocated;
    }
    for (unsigned i = 0; i < 2 && bytes[i]; ++i) {
        struct gpu_buffer **buffer = &s->batch->scratch[i];
        if (*buffer) continue;
        long error = acquire_batch_region(d, bytes[i], VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, buffer, owned);
        if (error < 0) return error;
        owned += (*buffer)->allocated;
    }
    if (!classified) return 0;
    return acquire_batch_region(d, matrix_indirect_words * sizeof(uint32_t),
        VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT | VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT,
        &s->batch->classified.arguments, owned);
}

static long acquire_batch_scratch(struct gpu_submission *s, const unsigned long bytes[2], int classified,
                                  int optional) {
    struct gpu_device *d = s->device;
    if (!bytes[0] && !classified) return atomic_load(&d->terminal) ? -EIO : 0;
    struct gpu_admission_queue *queue = &d->scratch_waiters;
    struct gpu_admission_waiter waiter = {0};
    int queued = 0;
    linea_park_lock(&d->storage_changed);
    for (;;) {
        long error = -EBUSY;
        if (atomic_load(&d->terminal)) error = -EIO;
        else if (!queue->first || queue->first == &waiter)
            error = try_batch_scratch(s, bytes, classified);

        /* Leave no partial reservation for another waiter to depend on. */
        if (error < 0)
            for (unsigned i = 0; i < 2; ++i)
                drop_batch_region(d, &s->batch->scratch[i]);
        if (error != -EBUSY || optional) {
            if (queued) {
                admission_remove(queue, &waiter);
                if (queue->first) {
                    linea_park_lock(&d->credits_changed);
                    linea_unpark(&d->credits_changed);
                    linea_park_unlock(&d->credits_changed);
                }
            }
            linea_park_unlock(&d->storage_changed);
            return error;
        }
        /* Let the oldest reservation collect capacity as other batches
         * retire. Jobs without scratch can still submit. Credits are
         * returned after scratch retirement. Take their park's lock before
         * releasing storage to observe retirement or loss. */
        if (!queued) {
            admission_append(queue, &waiter);
            queued = 1;
        }
        linea_park_lock(&d->credits_changed);
        linea_park_unlock(&d->storage_changed);
        if (!atomic_load(&d->terminal)) (void)linea_park(&d->credits_changed, 0);
        linea_park_unlock(&d->credits_changed);
        linea_park_lock(&d->storage_changed);
    }
}

static VkResult record_map_batch(struct gpu_submission *s, const struct gpu_batch_choice *choice) {
    struct gpu_device *d = s->device;
    struct gpu_map_batch *batch = s->batch;
    const struct gpu_pipeline_step *stages = choice->recording->steps;
    const struct gpu_batch_classification *classified = choice->classified;
    VkDescriptorSetLayout layouts[LINEA_GPU_PIPELINE_BATCH_LIMIT];
    VkDescriptorSet sets[LINEA_GPU_PIPELINE_BATCH_LIMIT];
    for (unsigned i = 0; i < batch->count; ++i) {
        const struct gpu_pipeline_step *stage = &stages[i];
        const char *entry = pipeline_launch(stage, choice->workgroup)->entry;
        VkResult r = acquire_pipeline(d, stage->image.image, stage->image.bytes, entry, &batch->pipelines[i]);
        if (r != VK_SUCCESS) return r;
        layouts[i] = batch->pipelines[i]->set_layout;
    }
    unsigned set_count = batch->count;
    VkResult r;
    if (classified) {
        const struct gpu_pipeline_step *step = &stages[classified->step];
        r = acquire_pipeline(d, step->image.image, step->image.bytes, "linea_matmul_classify", &batch->classified.classifier);
        if (r != VK_SUCCESS) return r;
        r = acquire_pipeline(d, step->image.image, step->image.bytes, "linea_matmul_tiled", &batch->classified.tiled);
        if (r != VK_SUCCESS) return r;
        layouts[set_count++] = batch->classified.classifier->set_layout;
    }
    r = create_recording(d, &s->recording, set_count, layouts, sets, 0);
    if (r != VK_SUCCESS) return r;
    VkCommandBuffer command = s->recording.command;
    const VkCommandBufferBeginInfo begin = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
        .flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT };
    r = d->api.BeginCommandBuffer(command, &begin);
    if (r != VK_SUCCESS) return r;
    const VkMemoryBarrier before = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_HOST_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT,
        .dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT };
    d->api.CmdPipelineBarrier(command, VK_PIPELINE_STAGE_HOST_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
        VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 0, 1, &before, 0, NULL, 0, NULL);
    const VkMemoryBarrier between = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT,
        .dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT };
    struct gpu_buffer *input = s->input;
    for (unsigned i = 0; i < batch->count; ++i) {
        const struct gpu_pipeline_step *stage = &stages[i];
        if (i) d->api.CmdPipelineBarrier(command, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
            VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 0, 1, &between, 0, NULL, 0, NULL);
        const int writes_output = i + 1 == batch->count && choice->recording->output_bytes;
        struct gpu_buffer *output = writes_output ? s->output : batch->scratch[i % 2];
        struct gpu_buffer *buffers[3] = {input, output, stage->right ? stage->right : input};
        const unsigned long bytes[3] = {stage->input_bytes, stage->output_bytes,
            stage->right ? stage->right_bytes : stage->input_bytes};
        write_dispatch_descriptors(d, sets[i], buffers, bytes);
        if (classified && i == classified->step) {
            struct gpu_buffer *classifier_buffers[3] = {input, batch->classified.arguments, stage->right};
            const unsigned long classifier_bytes[3] = {stage->input_bytes, batch->classified.arguments->bytes, stage->right_bytes};
            const VkDescriptorSet classifier_set = sets[batch->count];
            write_dispatch_descriptors(d, classifier_set, classifier_buffers, classifier_bytes);
            record_classified_matrix(d, command, classifier_set, sets[i], batch->pipelines[i], stage->push,
                &stage->launch, &classified->grid, &batch->classified);
        } else {
            const struct gpu_launch *launch = pipeline_launch(stage, choice->workgroup);
            bind_dispatch(d, command, batch->pipelines[i], sets[i], stage->push, stage->push_bytes);
            d->api.CmdDispatch(command, launch->x, launch->y, 1);
        }
        input = output;
    }
    record_host_reads(d, command, classified && s->timing.started);
    r = d->api.EndCommandBuffer(command);
    if (r != VK_SUCCESS) return r;
    const VkFenceCreateInfo fence_info = { .sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
    VkFence fence;
    r = d->api.CreateFence(d->logical, &fence_info, NULL, &fence);
    if (r == VK_SUCCESS) s->recording.fence = fence;
    return r;
}

static long prepare_pipeline_scratch(struct gpu_submission *s, const struct gpu_pipeline_recording *plan,
                                     const struct gpu_pipeline_recording *fallback, int classified, int optional) {
    if (!plan->count) return 0;
    s->batch = calloc(1, sizeof(*s->batch));
    if (!s->batch) return -ENOMEM;
    s->batch->count = plan->count;
    for (unsigned i = 0; i < plan->count; ++i)
        if (plan->steps[i].right) s->batch->rights[s->batch->right_count++] = plan->steps[i].right;
    unsigned long bytes[2] = {plan->scratch[0], plan->scratch[1]};
    /* Both plans fit the already allocated scratch if optional recording
     * fails after an arena output is reserved. */
    for (unsigned i = 0; i < 2; ++i)
        if (bytes[i] < fallback->scratch[i]) bytes[i] = fallback->scratch[i];
    return acquire_batch_scratch(s, bytes, classified, optional);
}

static long enqueue_map_batch(struct gpu_submission *s, const struct gpu_batch_choice *choice,
                              const struct gpu_batch_choice *fallback, struct gpu_pipeline_policy *policy) {
    const struct gpu_pipeline_recording *plan = choice->recording;
    if (!plan->count && !s->predecessor) {
        submission_detach(s, 0, 0);
        s->done = 1;
        return (long)(uintptr_t)s;
    }
    long result;
    if (plan->count) {
        VkResult r = record_map_batch(s, choice);
        if (r != VK_SUCCESS && r != VK_ERROR_DEVICE_LOST && choice != fallback &&
            !atomic_load(&s->device->terminal)) {
            execution_finish_preparation(s, 0);
            recording_destroy(s->device, &s->recording);
            s->recording = (struct gpu_recording){0};
            release_batch_pipelines(s);
            discard_batch_arguments(s);
            s->batch->count = fallback->recording->count;
            choice = fallback;
            r = record_map_batch(s, choice);
        }
        if (r != VK_SUCCESS) {
            if (r == VK_ERROR_DEVICE_LOST) device_mark_lost(s->device);
            result = gpu_error(r);
            goto fail;
        }
        if (choice->classified) {
            const unsigned variant = (unsigned)(choice - fallback);
            struct gpu_map_batch *batch = s->batch;
            batch->classifier_recovery = &policy->classifier_recovery[variant];
            if (!choice->classified->step && s->timing.started) {
                struct gpu_device *d = s->device;
                if (pthread_mutex_lock(&d->references_lock) != 0) abort();
                const struct gpu_pipeline_step *step = &choice->recording->steps[0];
                if (d->execution_sample == s) {
                    batch->matrix_contents = batch_matrix_contents(d, s->input, step, batch->pipelines[0]->identity);
                    if (batch->matrix_contents.left && batch->matrix_contents.right)
                        batch->matrix_right = step->right;
                }
                if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
            }
        }
        pipeline_note_creation(s, policy);
    }
    struct gpu_completion_worker *worker = NULL;
    int follows_pending = submission_follow_pending(s);
    if (follows_pending < 0) { result = follows_pending; goto fail; }
    if (!follows_pending) {
        int status = acquire_completion_worker(s->device, &worker);
        if (status) { result = status == EAGAIN ? -ENOMEM : -status; goto fail; }
    }
    execution_finish_preparation(s, 1);
    return submission_enqueue(s, worker, follows_pending, plan->count != 0);
fail:
    submission_detach(s, 0, 0);
    submission_release(s);
    return result;
}

static long submit_zip(unsigned long left, unsigned long right, unsigned long output,
                       unsigned long kernel, unsigned long count, struct gpu_submission *prior,
                       struct gpu_submission *right_prior);
static long submit_matmul(unsigned long left, unsigned long right, unsigned long output,
                          unsigned long kernel, unsigned long rows, unsigned long inner,
                          unsigned long columns, struct gpu_submission *prior, struct gpu_submission *right_prior);
static long submit_outer(unsigned long columns, unsigned long rows, unsigned long output,
                         unsigned long kernel, unsigned long width, unsigned long height,
                         struct gpu_submission *prior, struct gpu_submission *right_prior);

static long submit_pipeline_batch(unsigned long predecessor, unsigned long input, unsigned long *output,
                                  unsigned long *output_bytes, const struct gpu_pipeline_stage *stages,
                                  unsigned long *offered, unsigned long count, unsigned long *retry_length) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_device *d = a->device;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    if (prior && prior->device != d) return -EINVAL;
    struct gpu_pipeline_recording ordinary = {0}, materialized = {0};
    long result = plan_pipeline(a, stages, *offered, count, 0, &ordinary);
    if (result < 0) return result;
    const unsigned long stage_count = ordinary.length;
    if (ordinary.has_alternative) {
        result = plan_pipeline(a, stages, stage_count, count, 1, &materialized);
        if (result == -E2BIG || result == -EOVERFLOW || result == -ENODEV || result == -EINVAL) materialized.count = 0;
        else if (result < 0) return result;
    }
    const struct gpu_pipeline_stage *first = &stages[0];
    const int single_eager = stage_count == 1 && first->kind != pipeline_reduce &&
        (ordinary.count == 1 || first->right);
    struct gpu_pipeline_policy *policy = NULL;
    struct gpu_submission *s = NULL;
    struct gpu_batch_choice choices[execution_variant_limit];
    const struct gpu_batch_choice *selected = &choices[0];
    struct gpu_batch_classification qualification, combined;
    if (!single_eager) {
        long reserved = submission_begin(d, prior);
        if (reserved < 0) return reserved == -EAGAIN ? -ENOMEM : reserved;
        s = (struct gpu_submission *)(uintptr_t)reserved;
        qualification = qualified_batch_classification(d, &ordinary);
        unsigned variants = 0, alternatives = 0;
        add_batch_choices(choices, &variants, &alternatives,
            (struct gpu_batch_choice){ .recording = &ordinary }, batch_direct);
        if (materialized.count)
            add_batch_choices(choices, &variants, &alternatives,
                (struct gpu_batch_choice){ .recording = &materialized }, batch_materialized);
        if (qualification.available) {
            add_batch_choices(choices, &variants, &alternatives,
                (struct gpu_batch_choice){ .recording = &ordinary, .classified = &qualification }, batch_classified);
            if (materialized.count) {
                combined = qualified_batch_classification(d, &materialized);
                if (combined.available)
                    add_batch_choices(choices, &variants, &alternatives,
                        (struct gpu_batch_choice){ .recording = &materialized, .classified = &combined }, batch_combined);
            }
        }
        if (variants > 1) {
            unsigned choice = 0;
            policy = pipeline_policy_begin(s, a, stages, stage_count, count, choices, variants, alternatives, &choice);
            selected = &choices[choice];
        }
        result = prepare_pipeline_scratch(s, selected->recording, &ordinary, selected->classified != NULL, selected != choices);
        if (result < 0 && selected != choices && !atomic_load(&d->terminal)) {
            execution_finish_preparation(s, 0);
            discard_map_batch(s);
            selected = choices;
            result = prepare_pipeline_scratch(s, &ordinary, &ordinary, 0, 0);
        }
        if (result < 0) {
            /* Stop before the last logical stage that increased scratch.
             * Every longer prefix needs the exact same two ranges. Both
             * passes of a materialized reduction count as one stage. */
            if (result == -EAGAIN) *retry_length = ordinary.before_scratch_growth;
            goto abandon;
        }
    }
    long allocated = linea_gpu_result_buffer_sized_like(input, ordinary.output_bytes);
    if (allocated < 0) { result = allocated; goto abandon; }
    const unsigned long buffer = (unsigned long)allocated;
    if (s) {
        result = submission_attach(s, a, (struct gpu_buffer *)(uintptr_t)buffer, NULL, 0);
        if (result < 0) submission_discard_unattached(s);
        else result = enqueue_map_batch(s, selected, choices, policy);
    } else {
        const struct gpu_kernel_selection image = ordinary.steps[0].image;
        switch (first->kind) {
            case pipeline_map: result = submit_map(input, buffer, image, count, prior); break;
            case pipeline_uniform: result = submit_uniform(input, buffer, image, count, first->scalar_bits, prior); break;
            case pipeline_zip: result = submit_zip(input, first->right, buffer, first->kernel, count, prior, NULL); break;
            case pipeline_matrix: result = submit_matmul(input, first->right, buffer, first->kernel,
                first->rows, first->inner, first->columns, prior, NULL); break;
            case pipeline_outer: result = submit_outer(input, first->right, buffer, first->kernel,
                first->columns, first->rows, prior, NULL); break;
            case pipeline_reduce: abort();
        }
    }
    if (result < 0) {
        linea_gpu_buffer_drop(buffer);
        return result;
    }
    if (prior) submission_release(prior);
    *output = buffer;
    *output_bytes = ordinary.output_bytes;
    *offered = stage_count;
    return result;
abandon:
    if (s) submission_discard_unattached(s);
    return result;
}

static int valid_pipeline_arguments(const unsigned long *output, unsigned long stages_at,
                                    unsigned long stage_count, unsigned long count) {
    return output && stages_at && stages_at % sizeof(unsigned long) == 0 && stage_count &&
        stage_count <= LINEA_GPU_PIPELINE_BATCH_LIMIT && count <= UINT32_MAX && count <= ULONG_MAX / 8;
}

long linea_gpu_pipeline_batch(unsigned long predecessor, unsigned long input, unsigned long *output,
                              unsigned long *output_bytes, unsigned long stages_at, unsigned long *offered,
                              unsigned long count) {
    if (!output_bytes || !offered || !valid_pipeline_arguments(output, stages_at, *offered, count)) return -EINVAL;
    const unsigned long stage_count = *offered;
    const unsigned long (*words)[9] = (const unsigned long (*)[9])(uintptr_t)stages_at;
    struct gpu_pipeline_stage stages[LINEA_GPU_PIPELINE_BATCH_LIMIT] = {0};
    for (unsigned i = 0; i < stage_count; ++i) {
        const unsigned long *stage = words[i];
        const int outer = stage[0] == pipeline_outer;
        const int binary = stage[0] == pipeline_zip || stage[0] == pipeline_matrix || outer;
        if (stage[0] > pipeline_outer || binary != !!stage[3] || (binary && (!stage[1] || stage[2])) ||
            (stage[0] != pipeline_matrix && (stage[5] || (!outer && (stage[4] || stage[6])))) ||
            (!!stage[7] != !!stage[8]) || (stage[0] != pipeline_reduce && stage[7])) return -EINVAL;
        stages[i] = (struct gpu_pipeline_stage){ .kind = (enum gpu_pipeline_kind)stage[0],
            .kernel = stage[1], .scalar_bits = stage[2], .map_kernel = stage[7], .combine_kernel = stage[8],
            .right = stage[3], .rows = stage[4], .inner = stage[5], .columns = stage[6] };
    }
    unsigned long length = stage_count;
    while (1) {
        unsigned long retry_length = 0;
        long result = submit_pipeline_batch(predecessor, input, output, output_bytes, stages, &length, count, &retry_length);
        if (result >= 0) {
            *offered = length;
            return result;
        }
        if (!retry_length) return result;
        length = retry_length;
    }
}

static long submit_zip(unsigned long left, unsigned long right, unsigned long output,
                       unsigned long kernel, unsigned long count, struct gpu_submission *prior,
                       struct gpu_submission *right_prior) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)left;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)right;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)output;
    long status = kernel_image(a->device, kernel, (1u << 1) | (1u << LINEA_GPU_KERNEL_ZIP_WORDS), &image);
    if (status < 0) return status;
    if (count > UINT32_MAX || count > a->bytes / image.input_bytes ||
        count > b->bytes / image.right_bytes || count > c->bytes / image.output_bytes) return -EINVAL;
    const uint32_t push[4] = { (uint32_t)count, 0, 0, 0 };
    return gpu_dispatch(left, right, output, image, "linea_zip", push, 4,
                        ceil_div(count, gpu_workgroup_width), 0, prior, right_prior);
}

long linea_gpu_zip(unsigned long left, unsigned long right, unsigned long output,
                   unsigned long kernel, unsigned long count) {
    return submit_zip(left, right, output, kernel, count, NULL, NULL);
}

long linea_gpu_zip_after(unsigned long predecessor, unsigned long left, unsigned long right,
                         unsigned long output, unsigned long kernel, unsigned long count) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    long result = submit_zip(left, right, output, kernel, count, prior, NULL);
    if (result >= 0) submission_release(prior);
    return result;
}

long linea_gpu_zip_join(unsigned long left_pending, unsigned long right_pending,
                        unsigned long left, unsigned long right, unsigned long output,
                        unsigned long kernel, unsigned long count) {
    if (!left_pending || !right_pending) return -EINVAL;
    struct gpu_submission *left_prior = (struct gpu_submission *)(uintptr_t)left_pending;
    struct gpu_submission *right_prior = (struct gpu_submission *)(uintptr_t)right_pending;
    long result = submit_zip(left, right, output, kernel, count, left_prior, right_prior);
    if (result >= 0) {
        submission_release(left_prior);
        submission_release(right_prior);
    }
    return result;
}

static long submit_outer(unsigned long columns, unsigned long rows, unsigned long output,
                         unsigned long kernel, unsigned long width, unsigned long height,
                         struct gpu_submission *prior, struct gpu_submission *right_prior) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)columns;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)rows;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)output;
    unsigned long count;
    if (!outer_result_count(width, height, &count)) return -EOVERFLOW;
    struct gpu_kernel_selection image;
    long status = kernel_image(a->device, kernel, (1u << 1) | (1u << LINEA_GPU_KERNEL_ZIP_WORDS), &image);
    if (status < 0) return status;
    if (width > a->bytes / image.input_bytes || height > b->bytes / image.right_bytes ||
        count > c->bytes / image.output_bytes) return -EINVAL;
    const uint32_t push[4] = { (uint32_t)width, (uint32_t)height, 0, 0 };
    const uint32_t grid_rows = outer_grid_rows(a->device, width, height);
    return gpu_dispatch(columns, rows, output, image, grid_rows ? "linea_outer_words" : "linea_outer_words_flat",
        push, 8, ceil_div(grid_rows ? width : count, gpu_workgroup_width), grid_rows, prior, right_prior);
}

long linea_gpu_outer_words(unsigned long columns, unsigned long rows, unsigned long output,
                           unsigned long kernel, unsigned long width, unsigned long height) {
    return submit_outer(columns, rows, output, kernel, width, height, NULL, NULL);
}

static long dispatch_with_geometry(unsigned long input, unsigned long output,
                                   struct gpu_kernel_selection image, const char *entry,
                                   const uint32_t push[4], unsigned long groups,
                                   const uint32_t *geometry, unsigned long bytes) {
    const struct gpu_buffer *source = (const struct gpu_buffer *)(uintptr_t)input;
    long allocation = linea_gpu_buffer_new((unsigned long)(uintptr_t)source->device, bytes);
    if (allocation < 0) return allocation;
    const unsigned long buffer = (unsigned long)allocation;
    long result = linea_gpu_buffer_write(buffer, geometry, bytes);
    if (result >= 0)
        result = gpu_dispatch(input, buffer, output, image, entry, push, 16, groups, 0, NULL, NULL);
    linea_gpu_buffer_drop(buffer);
    return result;
}

static const unsigned char gather_rows_image[] __attribute__((aligned(4))) = {
#include <gpu_gather_rows.inc>
};

long linea_gpu_gather_rows(unsigned long input, unsigned long output, unsigned long indices_at,
                           unsigned long index_count, unsigned long rows, unsigned long columns,
                           unsigned long element_bytes) {
    struct gpu_buffer *source = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *target = (struct gpu_buffer *)(uintptr_t)output;
    if (!source || !target || source->device != target->device ||
        (element_bytes != 4 && element_bytes != 8) ||
        source->bytes % element_bytes || target->bytes % element_bytes ||
        (index_count && !indices_at)) return -EINVAL;
    if (index_count > ULONG_MAX / sizeof(uint32_t) ||
        (columns && (rows > ULONG_MAX / columns || index_count > ULONG_MAX / columns)) ||
        source->bytes / 4 > UINT32_MAX || target->bytes / 4 > UINT32_MAX)
        return -EOVERFLOW;
    if (rows * columns != source->bytes / element_bytes ||
        index_count * columns != target->bytes / element_bytes) return -EINVAL;

    const unsigned long words = target->bytes / 4;
    const unsigned long index_bytes = index_count * sizeof(uint32_t);
    if (words && index_bytes > source->device->properties.limits.maxStorageBufferRange)
        return -EOVERFLOW;
    const uint32_t *indices = (const uint32_t *)(uintptr_t)indices_at;
    for (unsigned long i = 0; i < index_count; ++i)
        if (indices[i] >= rows) return -EINVAL;

    const struct gpu_kernel_selection image = {
        .image = gather_rows_image, .bytes = sizeof(gather_rows_image),
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[4] = { (uint32_t)words, words ? (uint32_t)(columns * (element_bytes / 4)) : 0, 0, 0 };
    if (!words)
        return gpu_dispatch(input, input, output, image, "linea_gather_rows", push,
                            sizeof(push), 0, 0, NULL, NULL);
    return dispatch_with_geometry(input, output, image, "linea_gather_rows", push,
                                  ceil_div(words, gpu_workgroup_width), indices, index_bytes);
}

static const unsigned char scatter_add_rows_image[] __attribute__((aligned(4))) = {
#include <gpu_scatter_add_rows.inc>
};

long linea_gpu_scatter_add_rows(unsigned long predecessor, unsigned long input, unsigned long output,
                                unsigned long indices_at, unsigned long index_count, unsigned long rows,
                                unsigned long columns) {
    struct gpu_buffer *source = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *target = (struct gpu_buffer *)(uintptr_t)output;
    if (!source || !target || source->device != target->device ||
        source->bytes % 4 || target->bytes % 4 || (index_count && !indices_at)) return -EINVAL;
    if (index_count > ULONG_MAX / sizeof(uint32_t) ||
        (columns && (rows > ULONG_MAX / columns || index_count > ULONG_MAX / columns)) ||
        source->bytes / 4 > UINT32_MAX || target->bytes / 4 > UINT32_MAX)
        return -EOVERFLOW;
    if (rows * columns != target->bytes / 4 || index_count * columns != source->bytes / 4)
        return -EINVAL;

    const unsigned long words = target->bytes / 4;
    const unsigned long budget = source->device->properties.limits.maxStorageBufferRange / sizeof(uint32_t);
    if (words && (rows >= budget || index_count > budget - rows - 1)) return -EOVERFLOW;
    const uint32_t *indices = (const uint32_t *)(uintptr_t)indices_at;
    for (unsigned long i = 0; i < index_count; ++i)
        if (indices[i] >= rows) return -EINVAL;

    const struct gpu_kernel_selection image = {
        .image = scatter_add_rows_image, .bytes = sizeof(scatter_add_rows_image),
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    const uint32_t push[4] = { (uint32_t)words, words ? (uint32_t)columns : 0, words ? (uint32_t)(rows + 1) : 0, 0 };
    unsigned long metadata = input;
    if (words) {
        const unsigned long prefix = rows + 1;
        const unsigned long metadata_count = prefix + index_count;
        const unsigned long bytes = metadata_count * sizeof(uint32_t);
        uint32_t *groups = calloc(metadata_count, sizeof(*groups));
        if (!groups) return -ENOMEM;
        for (unsigned long i = 0; i < index_count; ++i) ++groups[indices[i] + 1];
        for (unsigned long row = 0; row < rows; ++row) groups[row + 1] += groups[row];
        // Filling groups backwards preserves source order within each group.
        // Once all indices are written, each decremented end is a group start.
        for (unsigned long i = index_count; i > 0; --i)
            groups[prefix + --groups[indices[i - 1] + 1]] = (uint32_t)(i - 1);
        for (unsigned long row = 0; row < rows; ++row) groups[row] = groups[row + 1];
        groups[rows] = (uint32_t)index_count;

        const long handle = linea_gpu_buffer_new((unsigned long)(uintptr_t)source->device, bytes);
        if (handle < 0) {
            free(groups);
            return handle;
        }
        metadata = (unsigned long)handle;
        const long staged = linea_gpu_buffer_write(metadata, groups, bytes);
        free(groups);
        if (staged < 0) {
            linea_gpu_buffer_drop(metadata);
            return staged;
        }
    }
    long result = gpu_dispatch(input, metadata, output, image, "linea_scatter_add_rows", push,
                               sizeof(push), ceil_div(words, gpu_workgroup_width), 0, prior, NULL);
    if (words) linea_gpu_buffer_drop(metadata);
    if (result >= 0 && prior) submission_release(prior);
    return result;
}

static const unsigned char broadcast_image[] __attribute__((aligned(4))) = {
#include <gpu_broadcast.inc>
};

long linea_gpu_copy_strided(unsigned long input, unsigned long output, unsigned long shape_at,
                         unsigned long strides_at, unsigned long rank, unsigned long element_bytes, unsigned long first) {
    struct gpu_buffer *source = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *target = (struct gpu_buffer *)(uintptr_t)output;
    if (!source || !target || source->device != target->device ||
        (element_bytes != 4 && element_bytes != 8) ||
        source->bytes % element_bytes || target->bytes % element_bytes) return -EINVAL;
    const unsigned long output_words = target->bytes / 4;
    if (output_words > UINT32_MAX || source->bytes / 4 > UINT32_MAX || rank > UINT32_MAX / 2)
        return -EOVERFLOW;
    const unsigned long source_count = source->bytes / element_bytes;
    if (output_words && first >= source_count) return -EINVAL;
    const struct gpu_kernel_selection image = {
        .image = broadcast_image, .bytes = sizeof(broadcast_image),
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[4] = { (uint32_t)output_words, (uint32_t)rank, (uint32_t)(element_bytes / 4), output_words ? (uint32_t)first : 0 };
    const unsigned long groups = ceil_div(output_words, gpu_workgroup_width);
    if (!output_words)
        return gpu_dispatch(input, input, output, image, "linea_broadcast", push, sizeof(push), 0, 0, NULL, NULL);

    const unsigned long target_count = target->bytes / element_bytes;
    if (rank && (!shape_at || !strides_at)) return -EINVAL;
    const uint64_t *dimensions = (const uint64_t *)(uintptr_t)shape_at;
    const uint64_t *strides = (const uint64_t *)(uintptr_t)strides_at;
    unsigned long count = 1;
    uint64_t last = first;
    for (unsigned long axis = 0; axis < rank; ++axis) {
        const uint64_t extent = dimensions[axis], stride = strides[axis];
        if (!extent || extent > target_count / count || stride > UINT32_MAX) return -EINVAL;
        const uint64_t delta = (extent - 1) * stride;
        if (delta >= source_count - last) return -EINVAL;
        last += delta;
        count *= extent;
    }
    if (count != target_count) return -EINVAL;
    if (!rank)
        return gpu_dispatch(input, input, output, image, "linea_broadcast", push, sizeof(push), groups, 0, NULL, NULL);

    const unsigned long bytes = rank * 2 * sizeof(uint32_t);
    if (bytes > source->device->properties.limits.maxStorageBufferRange) return -EOVERFLOW;
    uint32_t *axes = calloc(rank * 2, sizeof(*axes));
    if (!axes) return -ENOMEM;
    for (unsigned long axis = 0; axis < rank; ++axis) {
        const unsigned long original = rank - 1 - axis;
        axes[axis * 2] = (uint32_t)dimensions[original];
        axes[axis * 2 + 1] = (uint32_t)strides[original];
    }
    long result = dispatch_with_geometry(input, output, image, "linea_broadcast", push, groups, axes, bytes);
    free(axes);
    return result;
}

long linea_gpu_reduce_axes(unsigned long input, unsigned long output, unsigned long kernel,
                           unsigned long input_shape_at, unsigned long kept_shape_at,
                           unsigned long rank, unsigned long initial_bits) {
    const struct gpu_buffer *source = (const struct gpu_buffer *)(uintptr_t)input;
    const struct gpu_buffer *target = (const struct gpu_buffer *)(uintptr_t)output;
    if (!source || !target || !kernel || source->device != target->device ||
        source->bytes % 4 || target->bytes % 4 || initial_bits > UINT32_MAX ||
        (rank && (!input_shape_at || !kept_shape_at))) return -EINVAL;
    const unsigned long input_count = source->bytes / 4;
    const unsigned long output_count = target->bytes / 4;
    if (rank > UINT32_MAX / 3 || input_count > UINT32_MAX / 4 || output_count > UINT32_MAX / 4)
        return -EOVERFLOW;
    struct gpu_kernel_selection image;
    long status = kernel_image(source->device, kernel, 1u << 1, &image);
    if (status < 0) return status;
    if (image.input_bytes != 4 || image.right_bytes != 4 || image.output_bytes != 4) return -EINVAL;
    image.linear_grid = 1;
    image.tune_workgroup = 0;
    uint32_t push[4] = { (uint32_t)output_count, (uint32_t)rank, 0, (uint32_t)initial_bits };
    const uint64_t *input_shape = (const uint64_t *)(uintptr_t)input_shape_at;
    const uint64_t *kept_shape = (const uint64_t *)(uintptr_t)kept_shape_at;
    unsigned long kept_count = 1;
    int input_empty = 0, output_empty = 0;
    for (unsigned long axis = 0; axis < rank; ++axis) {
        const uint64_t extent = input_shape[axis], kept = kept_shape[axis];
        if (kept != extent && kept != 1) return -EINVAL;
        if (output_count) {
            if (!kept || kept > output_count / kept_count) return -EINVAL;
            kept_count *= kept;
        }
        input_empty |= !extent;
        output_empty |= !kept;
    }
    if (input_empty != !input_count || output_empty != !output_count) return -EINVAL;
    if (!output_count)
        return gpu_dispatch(input, input, output, image, "linea_axis_reduce", push, sizeof(push), 0, 0, NULL, NULL);
    if (kept_count != output_count || input_count % output_count) return -EINVAL;
    const unsigned long groups = ceil_div(output_count, gpu_workgroup_width);
    push[2] = (uint32_t)(input_count / output_count);
    if (!input_count || !rank) {
        if (!rank && input_count != 1) return -EINVAL;
        return gpu_dispatch(input, input, output, image, "linea_axis_reduce", push, sizeof(push), groups, 0, NULL, NULL);
    }

    unsigned long stride = 1;
    for (unsigned long axis = rank; axis > 0; --axis) {
        const uint64_t extent = input_shape[axis - 1];
        if (extent > input_count / stride) return -EINVAL;
        stride *= extent;
    }
    if (stride != input_count) return -EINVAL;

    const unsigned long bytes = rank * 3 * sizeof(uint32_t);
    if (bytes > source->device->properties.limits.maxStorageBufferRange) return -EOVERFLOW;
    uint32_t *geometry = calloc(rank * 3, sizeof(uint32_t));
    if (!geometry) return -ENOMEM;
    stride = 1;
    for (unsigned long axis = 0; axis < rank; ++axis) {
        const unsigned long original = rank - 1 - axis;
        const uint32_t extent = (uint32_t)input_shape[original];
        const uint32_t kept = (uint32_t)kept_shape[original];
        geometry[axis * 3] = (uint32_t)stride;
        geometry[axis * 3 + 1] = kept;
        geometry[axis * 3 + 2] = extent / kept;
        stride *= extent;
    }
    const long result = dispatch_with_geometry(input, output, image, "linea_axis_reduce", push, groups, geometry, bytes);
    free(geometry);
    return result;
}

long linea_gpu_scan_axis(unsigned long input, unsigned long output, unsigned long kernel,
                         unsigned long width, unsigned long stride, unsigned long initial_bits,
                         unsigned long exclusive) {
    const struct gpu_buffer *source = (const struct gpu_buffer *)(uintptr_t)input;
    const struct gpu_buffer *target = (const struct gpu_buffer *)(uintptr_t)output;
    if (!source || !target || source == target || !kernel || source->device != target->device ||
        source->bytes != target->bytes || source->bytes % 4 || initial_bits > UINT32_MAX || exclusive > 1)
        return -EINVAL;
    const unsigned long count = source->bytes / 4;
    if (count > UINT32_MAX / 4) return -EOVERFLOW;

    uint32_t push[4] = { 0, 0, 0, (uint32_t)initial_bits };
    if (count) {
        if (!width || !stride || width > count || stride > count / width ||
            count % (width * stride)) return -EINVAL;
        push[0] = (uint32_t)(count / width);
        /* The element limit above leaves the high width bit available. */
        push[1] = (uint32_t)width | ((uint32_t)exclusive << 31);
        push[2] = (uint32_t)stride;
    }
    struct gpu_kernel_selection image;
    const long status = kernel_image(source->device, kernel, 1u << 1, &image);
    if (status < 0) return status;
    if (image.input_bytes != 4 || image.right_bytes != 4 || image.output_bytes != 4) return -EINVAL;
    image.linear_grid = 1;
    image.tune_workgroup = 0;
    return gpu_dispatch(input, input, output, image, "linea_axis_scan", push, sizeof(push),
        ceil_div(push[0], gpu_workgroup_width), 0, NULL, NULL);
}

static const unsigned char maximum_image[] __attribute__((aligned(4))) = {
#include <gpu_maximum.inc>
};

static const unsigned char axis_sort_image[] __attribute__((aligned(4))) = {
#include <gpu_axis_sort.inc>
};

long linea_gpu_top_k(unsigned long input, unsigned long output, unsigned long coordinates,
                     unsigned long width, unsigned long stride, unsigned long selected) {
    struct gpu_buffer *source = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *values = (struct gpu_buffer *)(uintptr_t)output;
    struct gpu_buffer *indices = (struct gpu_buffer *)(uintptr_t)coordinates;
    if (!source || !values || !indices || source == values || source == indices || values == indices ||
        source->device != values->device || source->device != indices->device ||
        source->bytes % 4 || values->bytes % 4 || indices->bytes % 8 ||
        values->bytes / 4 != indices->bytes / 8) return -EINVAL;
    const unsigned long count = source->bytes / 4;
    const unsigned long results = values->bytes / 4;
    if (count > UINT32_MAX / 4) return -EOVERFLOW;
    unsigned long lines = 0;
    if (count) {
        if (!width || !stride || selected > width || count % width) return -EINVAL;
        lines = count / width;
        if (lines % stride || lines * selected != results) return -EINVAL;
        if (!selected) lines = 0;
    } else {
        if (results) return -EINVAL;
        width = stride = selected = 0;
    }
    const struct gpu_kernel_selection image = {
        .image = axis_sort_image, .bytes = sizeof(axis_sort_image),
        /* The shader publishes each UInt64 coordinate as two i32 words. */
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4,
        .linear_grid = 1, .writes_right = 1,
    };
    const uint32_t push[4] = { (uint32_t)lines, (uint32_t)width, (uint32_t)stride, (uint32_t)selected };
    return gpu_dispatch(input, coordinates, output, image, "linea_top_k", push, sizeof(push),
                        ceil_div(lines, gpu_workgroup_width), 0, NULL, NULL);
}

long linea_gpu_axis_sort(unsigned long input, unsigned long output, unsigned long width,
                         unsigned long stride, unsigned long descending) {
    struct gpu_buffer *source = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *target = (struct gpu_buffer *)(uintptr_t)output;
    if (!source || !target || source == target || source->device != target->device ||
        source->bytes != target->bytes || source->bytes % 4 || descending > 1) return -EINVAL;
    const unsigned long count = source->bytes / 4;
    /* The merge loop adds up to two runs to a coordinate before clamping. */
    if (count > UINT32_MAX / 4) return -EOVERFLOW;
    unsigned long lines = 0;
    if (count) {
        if (!width || !stride || count % width) return -EINVAL;
        lines = count / width;
        if (lines % stride) return -EINVAL;
    } else {
        width = stride = 0;
    }
    const struct gpu_kernel_selection image = {
        .image = axis_sort_image, .bytes = sizeof(axis_sort_image),
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[4] = { (uint32_t)lines, (uint32_t)width, (uint32_t)stride, (uint32_t)descending };
    const unsigned long groups = ceil_div(lines, gpu_workgroup_width);
    if (width <= 1)
        return gpu_dispatch(input, input, output, image, "linea_axis_sort", push, sizeof(push), groups, 0, NULL, NULL);
    /* Scratch is private to this submission. After admission the queue pins it. */
    const long scratch = linea_gpu_buffer_new((unsigned long)(uintptr_t)source->device, source->bytes);
    if (scratch < 0) return scratch;
    const long result = gpu_dispatch(input, (unsigned long)scratch, output, image, "linea_axis_sort",
                                     push, sizeof(push), groups, 0, NULL, NULL);
    linea_gpu_buffer_drop((unsigned long)scratch);
    return result;
}

static const unsigned char random_image[] __attribute__((aligned(4))) = {
#include <gpu_random.inc>
};

long linea_gpu_random_uniform(unsigned long output, unsigned long seed, unsigned long stream) {
    const struct gpu_buffer *target = (const struct gpu_buffer *)(uintptr_t)output;
    if (!target || target->bytes % 4 || stream > UINT32_MAX) return -EINVAL;
    const unsigned long count = target->bytes / 4;
    if (count > UINT32_MAX) return -EOVERFLOW;
    const struct gpu_kernel_selection image = {
        .image = random_image, .bytes = sizeof(random_image),
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1, .output_only = 1,
    };
    const uint32_t push[4] = { (uint32_t)count, (uint32_t)seed, (uint32_t)(seed >> 32), (uint32_t)stream };
    return gpu_dispatch(0, 0, output, image, "linea_random_uniform", push, sizeof(push),
                        ceil_div(ceil_div(count, 4), gpu_workgroup_width), 0, NULL, NULL);
}

long linea_gpu_argmax(unsigned long input, unsigned long output, unsigned long width, unsigned long stride, unsigned long order) {
    struct gpu_buffer *source = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *target = (struct gpu_buffer *)(uintptr_t)output;
    if (!source || !target || source == target || source->device != target->device ||
        source->bytes % 4 || target->bytes % 8 || order > 2) return -EINVAL;
    const unsigned long elements = source->bytes / 4;
    const unsigned long lines = target->bytes / 8;
    if (elements > UINT32_MAX || lines > UINT32_MAX / 2) return -EOVERFLOW;
    if (lines) {
        if (!stride || lines % stride || elements % lines || elements / lines != width || !width)
            return -EINVAL;
    } else {
        if (elements) return -EINVAL;
        width = stride = 0;
    }
    // The shader writes each coordinate as two 32-bit storage words.
    const struct gpu_kernel_selection image = {
        .image = maximum_image, .bytes = sizeof(maximum_image),
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[4] = { (uint32_t)lines, (uint32_t)width, (uint32_t)stride, (uint32_t)order };
    return gpu_dispatch(input, input, output, image, "linea_argmax", push, sizeof(push),
                        ceil_div(lines, gpu_workgroup_width), 0, NULL, NULL);
}

long linea_gpu_window(unsigned long input, unsigned long output, unsigned long shape_at,
                           unsigned long window_at, unsigned long strides_at, unsigned long rank,
                           unsigned long operation) {
    struct gpu_buffer *source = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *target = (struct gpu_buffer *)(uintptr_t)output;
    if (!source || !target || source->device != target->device || source->bytes % 4 || target->bytes % 4 || operation > 2)
        return -EINVAL;
    const unsigned long source_count = source->bytes / 4, count = target->bytes / 4;
    if (source_count > UINT32_MAX || count > UINT32_MAX || rank > UINT32_MAX / 4) return -EOVERFLOW;
    const struct gpu_kernel_selection image = {
        .image = maximum_image, .bytes = sizeof(maximum_image),
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const char *entry = operation == 2 ? "linea_reversed_windows" : "linea_window_pool";
    if (!rank) {
        if (source_count != 1 || count != 1) return -EINVAL;
        const uint32_t scalar_push[4] = {1, 0, 1, (uint32_t)(operation == 1)};
        return gpu_dispatch(input, input, output, image, entry, scalar_push, sizeof(scalar_push),
                            1, 0, NULL, NULL);
    }
    if (!shape_at || !window_at || !strides_at) return -EINVAL;
    const uint64_t *shape = (const uint64_t *)(uintptr_t)shape_at;
    const uint64_t *window = (const uint64_t *)(uintptr_t)window_at;
    const uint64_t *steps = (const uint64_t *)(uintptr_t)strides_at;
    unsigned long source_product = 1;
    int empty_source = 0, empty_output = 0;
    for (unsigned long axis = 0; axis < rank; ++axis) {
        if (!window[axis] || !steps[axis]) return -EINVAL;
        empty_source |= shape[axis] == 0;
        empty_output |= window[axis] > shape[axis];
        if (source_count) {
            if (!shape[axis] || shape[axis] > source_count / source_product) return -EINVAL;
            source_product *= shape[axis];
        }
    }
    if ((source_count ? source_product != source_count : !empty_source) || empty_output != !count)
        return -EINVAL;
    if (empty_output) {
        const uint32_t empty_push[4] = {0};
        return gpu_dispatch(input, input, output, image, entry, empty_push, sizeof(empty_push),
                            0, 0, NULL, NULL);
    }
    unsigned long output_product = 1, taps = 1;
    for (unsigned long axis = 0; axis < rank; ++axis) {
        const uint64_t extent = (shape[axis] - window[axis]) / steps[axis] + 1;
        if (extent > count / output_product) return -EINVAL;
        output_product *= extent;
        taps *= window[axis];
    }
    if (operation == 2) {
        if (count % taps || count / taps != output_product) return -EINVAL;
    } else if (output_product != count) {
        return -EINVAL;
    }

    const unsigned long words = 4 * rank, bytes = words * sizeof(uint32_t);
    if (bytes > source->device->properties.limits.maxStorageBufferRange) return -EOVERFLOW;
    uint32_t *metadata = calloc(words, sizeof(uint32_t));
    if (!metadata) return -ENOMEM;
    unsigned long source_stride = 1;
    for (unsigned long axis = 0; axis < rank; ++axis) {
        const unsigned long original = rank - 1 - axis;
        const uint64_t extent = (shape[original] - window[original]) / steps[original] + 1;
        metadata[4 * axis] = (uint32_t)extent;
        metadata[4 * axis + 1] = (uint32_t)window[original];
        /* A lone output uses origin zero even with an oversized logical step. */
        metadata[4 * axis + 2] = extent == 1 ? 0 : (uint32_t)steps[original];
        metadata[4 * axis + 3] = (uint32_t)source_stride;
        source_stride *= shape[original];
    }
    const uint32_t push[4] = { (uint32_t)count, (uint32_t)rank, (uint32_t)taps, (uint32_t)(operation == 1) };
    const unsigned long groups = ceil_div(count, gpu_workgroup_width);
    const long result = dispatch_with_geometry(input, output, image, entry, push, groups, metadata, bytes);
    free(metadata);
    return result;
}

static const unsigned char concat_image[] __attribute__((aligned(4))) = {
#include <gpu_concat.inc>
};

long linea_gpu_concat(unsigned long left, unsigned long right, unsigned long output,
                      unsigned long left_words, unsigned long right_words) {
    const struct gpu_buffer *a = (const struct gpu_buffer *)(uintptr_t)left;
    const struct gpu_buffer *b = (const struct gpu_buffer *)(uintptr_t)right;
    const struct gpu_buffer *target = (const struct gpu_buffer *)(uintptr_t)output;
    if (!a || !b || !target || a->device != b->device || a->device != target->device ||
        a->bytes % 4 || b->bytes % 4 || target->bytes % 4) return -EINVAL;
    const unsigned long count = target->bytes / 4;
    if (count > UINT32_MAX) return -EOVERFLOW;
    if (left_words > count || right_words > count - left_words) return -EINVAL;
    const unsigned long width = left_words + right_words;
    if (count && (!width || count % width)) return -EINVAL;
    const unsigned long blocks = count ? count / width : 0;
    if (a->bytes / 4 != blocks * left_words || b->bytes / 4 != blocks * right_words) return -EINVAL;

    const struct gpu_kernel_selection image = {
        .image = concat_image, .bytes = sizeof(concat_image),
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[4] = { (uint32_t)count, (uint32_t)left_words, (uint32_t)right_words, 0 };
    return gpu_dispatch(left, right, output, image, "linea_concat", push, sizeof(push),
                        ceil_div(count, gpu_workgroup_width), 0, NULL, NULL);
}

static const unsigned char pad_image[] __attribute__((aligned(4))) = {
#include <gpu_pad.inc>
};

long linea_gpu_pad(unsigned long input, unsigned long output, unsigned long input_at,
                   unsigned long output_at, unsigned long low_at, unsigned long rank,
                   unsigned long element_bytes, unsigned long fill_bits) {
    struct gpu_buffer *source = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *target = (struct gpu_buffer *)(uintptr_t)output;
    if (!source || !target || source->device != target->device ||
        (element_bytes != 4 && element_bytes != 8) ||
        source->bytes % element_bytes || target->bytes % element_bytes) return -EINVAL;
    const unsigned long source_count = source->bytes / element_bytes;
    const unsigned long target_count = target->bytes / element_bytes;
    const unsigned long output_words = target->bytes / 4;
    if (source->bytes / 4 > UINT32_MAX || output_words > UINT32_MAX || rank > (UINT32_MAX - 2) / 4)
        return -EOVERFLOW;
    if (!rank) {
        if (source_count != 1 || target_count != 1) return -EINVAL;
        return linea_gpu_copy_strided(input, output, 0, 0, 0, element_bytes, 0);
    }

    const struct gpu_kernel_selection image = {
        .image = pad_image, .bytes = sizeof(pad_image),
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[4] = { (uint32_t)output_words, (uint32_t)rank,
                               (uint32_t)(element_bytes / 4), source_count != 0 };
    if (!output_words) {
        if (source_count) return -EINVAL;
        return gpu_dispatch(input, input, output, image, "linea_pad", push, sizeof(push), 0, 0, NULL, NULL);
    }
    if (!input_at || !output_at || !low_at) return -EINVAL;
    const uint64_t *input_shape = (const uint64_t *)(uintptr_t)input_at;
    const uint64_t *output_shape = (const uint64_t *)(uintptr_t)output_at;
    const uint64_t *low = (const uint64_t *)(uintptr_t)low_at;
    unsigned long input_product = 1, output_product = 1;
    int input_empty = 0;
    for (unsigned long axis = 0; axis < rank; ++axis) {
        const uint64_t inner = input_shape[axis], outer = output_shape[axis];
        if (!outer || outer > target_count / output_product || inner > outer || low[axis] > outer - inner)
            return -EINVAL;
        output_product *= outer;
        input_empty |= inner == 0;
        if (source_count) {
            if (!inner || inner > source_count / input_product) return -EINVAL;
            input_product *= inner;
        }
    }
    if (output_product != target_count || (source_count ? input_product != source_count : !input_empty))
        return -EINVAL;

    const unsigned long count = 2 + 4 * rank;
    const unsigned long bytes = count * sizeof(uint32_t);
    if (bytes > source->device->properties.limits.maxStorageBufferRange) return -EOVERFLOW;
    uint32_t *metadata = calloc(count, sizeof(uint32_t));
    if (!metadata) return -ENOMEM;
    metadata[0] = (uint32_t)fill_bits;
    metadata[1] = (uint32_t)((uint64_t)fill_bits >> 32);
    unsigned long stride = source_count ? 1 : 0;
    for (unsigned long axis = 0; axis < rank; ++axis) {
        const unsigned long original = rank - 1 - axis;
        const unsigned long offset = 2 + 4 * axis;
        metadata[offset] = (uint32_t)output_shape[original];
        metadata[offset + 1] = (uint32_t)input_shape[original];
        metadata[offset + 2] = (uint32_t)low[original];
        metadata[offset + 3] = (uint32_t)stride;
        stride *= input_shape[original];
    }
    const long result = dispatch_with_geometry(input, output, image, "linea_pad", push,
                                               ceil_div(output_words, gpu_workgroup_width), metadata, bytes);
    free(metadata);
    return result;
}

long linea_gpu_outer_join(unsigned long column_pending, unsigned long row_pending,
                          unsigned long columns, unsigned long rows, unsigned long output,
                          unsigned long kernel, unsigned long width, unsigned long height) {
    if (!column_pending || !row_pending) return -EINVAL;
    struct gpu_submission *column_prior = (struct gpu_submission *)(uintptr_t)column_pending;
    struct gpu_submission *row_prior = (struct gpu_submission *)(uintptr_t)row_pending;
    long result = submit_outer(columns, rows, output, kernel, width, height, column_prior, row_prior);
    if (result >= 0) {
        submission_release(column_prior);
        submission_release(row_prior);
    }
    return result;
}

static long submit_matmul(unsigned long left, unsigned long right, unsigned long output,
                          unsigned long kernel, unsigned long rows, unsigned long inner,
                          unsigned long columns, struct gpu_submission *prior, struct gpu_submission *right_prior) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)left;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)right;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)output;
    long status = kernel_image(a->device, kernel, 1u << 2, &image);
    if (status < 0) return status;
    struct gpu_matrix_geometry geometry;
    if (!matrix_geometry(rows, inner, columns, &geometry)) return -EOVERFLOW;
    if (geometry.left > a->bytes / image.input_bytes || geometry.right > b->bytes / image.right_bytes ||
        geometry.result > c->bytes / image.output_bytes) return -EINVAL;
    const unsigned long cc = geometry.result;
    const uint32_t push[4] = { (uint32_t)cc, (uint32_t)rows, (uint32_t)inner, (uint32_t)columns };
    return gpu_dispatch(left, right, output, image, "linea_matmul", push, 16,
                        ceil_div(cc, gpu_workgroup_width), 0, prior, right_prior);
}

long linea_gpu_matmul(unsigned long left, unsigned long right, unsigned long output,
                      unsigned long kernel, unsigned long rows, unsigned long inner,
                      unsigned long columns) {
    return submit_matmul(left, right, output, kernel, rows, inner, columns, NULL, NULL);
}

static long submit_batched_matmul(unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns,
                                  struct gpu_submission *prior, struct gpu_submission *right_prior) {
    if (!left || !right || !output || !kernel) return -EINVAL;
    /* When all three products have zero elements, no dimension reaches a shader. */
    if (!batches || (!rows && !columns) || (!inner && (!rows || !columns))) {
        batches = rows = inner = columns = 0;
    }
    struct gpu_matrix_geometry geometry;
    if (!matrix_geometry(rows, inner, columns, &geometry) || batches > UINT32_MAX ||
        (geometry.left && batches > UINT32_MAX / geometry.left) ||
        (geometry.right && batches > UINT32_MAX / geometry.right) ||
        (geometry.result && batches > UINT32_MAX / geometry.result)) return -EOVERFLOW;

    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)left;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)right;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)output;
    struct gpu_kernel_selection image;
    long status = kernel_image(a->device, kernel, 1u << 2, &image);
    if (status < 0) return status;
    const unsigned long count = batches * geometry.result;
    if (batches * geometry.left > a->bytes / image.input_bytes ||
        batches * geometry.right > b->bytes / image.right_bytes ||
        count > c->bytes / image.output_bytes) return -EINVAL;

    /* The tiled classifier addresses a single matrix. The strict entry
     * computes its batch from the flat output row. */
    image.matrix_minimum = 0;
    const uint32_t push[4] = { (uint32_t)count, (uint32_t)rows, (uint32_t)inner, (uint32_t)columns };
    return gpu_dispatch(left, right, output, image, "linea_batched_matmul", push, sizeof(push),
                        ceil_div(count, gpu_workgroup_width), 0, prior, right_prior);
}

long linea_gpu_batched_matmul(unsigned long left, unsigned long right, unsigned long output,
                             unsigned long kernel, unsigned long batches, unsigned long rows,
                             unsigned long inner, unsigned long columns) {
    return submit_batched_matmul(left, right, output, kernel, batches, rows, inner, columns, NULL, NULL);
}

long linea_gpu_batched_matmul_join(unsigned long left_pending, unsigned long right_pending,
                                  unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns) {
    if (!left_pending || !right_pending) return -EINVAL;
    struct gpu_submission *left_prior = (struct gpu_submission *)(uintptr_t)left_pending;
    struct gpu_submission *right_prior = (struct gpu_submission *)(uintptr_t)right_pending;
    long result = submit_batched_matmul(left, right, output, kernel, batches, rows, inner, columns,
                                       left_prior, right_prior);
    if (result >= 0) {
        submission_release(left_prior);
        submission_release(right_prior);
    }
    return result;
}

long linea_gpu_matmul_after(unsigned long predecessor, unsigned long left, unsigned long right,
                            unsigned long output, unsigned long kernel, unsigned long rows,
                            unsigned long inner, unsigned long columns) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    long result = submit_matmul(left, right, output, kernel, rows, inner, columns, prior, NULL);
    if (result >= 0) submission_release(prior);
    return result;
}

long linea_gpu_matmul_join(unsigned long left_pending, unsigned long right_pending,
                           unsigned long left, unsigned long right, unsigned long output,
                           unsigned long kernel, unsigned long rows, unsigned long inner,
                           unsigned long columns) {
    if (!left_pending || !right_pending) return -EINVAL;
    struct gpu_submission *left_prior = (struct gpu_submission *)(uintptr_t)left_pending;
    struct gpu_submission *right_prior = (struct gpu_submission *)(uintptr_t)right_pending;
    long result = submit_matmul(left, right, output, kernel, rows, inner, columns, left_prior, right_prior);
    if (result >= 0) {
        submission_release(left_prior);
        submission_release(right_prior);
    }
    return result;
}
