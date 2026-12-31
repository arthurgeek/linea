#define _POSIX_C_SOURCE 200809L
#include "gpu.h"
#include "gpu_metal.h"
#include "gpu_metal_peak.h"
#include "gpu_metal_finite.h"
#include "park.h"
#include "profile.h"

#define VK_NO_PROTOTYPES
#define VK_USE_PLATFORM_METAL_EXT
#include <vulkan/vulkan.h>
#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

unsigned long linea_alloc_for_overwrite(unsigned long size);
void linea_free(unsigned long at, unsigned long size, unsigned long align);

/* Built-in native records are generated on a Darwin build host. Other
 * builds retain the portable SPIR-V images and no Metal tool dependency. */
#if defined(__APPLE__) && __has_include(<gpu_gather_rows_metal.inc>)
#define NATIVE_BUILTINS 1
#define NATIVE_ENTRIES(name) .native_entries = {name##_metal_image, sizeof(name##_metal_image)},
#else
#define NATIVE_BUILTINS 0
#define NATIVE_ENTRIES(name)
#endif

typedef char linea_gpu_kernel_width[sizeof(struct linea_gpu_kernel) == 24 ? 1 : -1];
typedef char linea_gpu_variants_width[sizeof(struct linea_gpu_kernel_variants) == 56 ? 1 : -1];
typedef char linea_gpu_fma_variants_width[sizeof(struct linea_gpu_kernel_fma_variants) == 88 ? 1 : -1];
typedef char linea_gpu_metal_entries_width[sizeof(struct linea_gpu_kernel_metal_entries) == 104 ? 1 : -1];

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

/* Timestamp support is optional, including on an otherwise usable Vulkan
 * device. The ordinary loader and execution path remain independent. */
struct gpu_profile_api {
    PFN_vkCreateQueryPool create;
    PFN_vkDestroyQueryPool destroy;
    PFN_vkCmdResetQueryPool reset;
    PFN_vkCmdWriteTimestamp write;
    PFN_vkGetQueryPoolResults results;
    PFN_vkGetCalibratedTimestampsKHR calibrate;
    PFN_vkCmdBeginDebugUtilsLabelEXT begin_label;
    PFN_vkCmdEndDebugUtilsLabelEXT end_label;
    PFN_vkSetDebugUtilsObjectNameEXT name_object;
};

struct gpu_api {
#define FIELD(name) PFN_vk##name name;
    GPU_FUNCTIONS(FIELD)
#undef FIELD
};

/* Keep a mixed working set of maps, reductions and matrix kernels warm.
 * A measured 66-entry cyclic workload recreated every pipeline with a
 * 64-entry cache. Allow a larger bounded set without retaining arbitrary
 * numbers of resident driver objects. */
enum { pipeline_cache_slots = 128, recording_cache_slots = 2, gpu_workgroup_width = 64 };
// A multi-stage command chain can retire hundreds of small results together.
// Keep a bounded working set across successive submissions, with the same
// backing-byte limit for large results.
enum { result_cache_slots = 512, result_cache_limit = 64 * 1024 * 1024 };
enum { submission_credit_limit = 64, submission_chain_limit = 16, independent_credit_reserve = 8 };
/* Keep a burst of independent workers warm without retaining unbounded
 * native thread stacks after a device has finished its work. */
enum { idle_worker_limit = 8 };
enum gpu_credit { no_credit, shared_credit, reserved_credit };
enum { batch_scratch_limit = 64 * 1024 * 1024, idle_batch_scratch_slots = 2 };

struct gpu_pipeline {
    void *native_pipeline;
    VkDescriptorSetLayout set_layout;
    VkPipelineLayout layout;
    VkPipeline pipeline;
    atomic_ulong references;
    const char *entry; /* internal entry-point literal */
    unsigned long image_bytes, identity;
    uint64_t creation_ns;
    unsigned long profile_identity, profile_hash;
    uint32_t image[];
};

struct gpu_recording {
    VkDescriptorPool descriptors;
    VkDescriptorSet sets[2];
    VkCommandPool commands;
    VkCommandBuffer command;
    VkFence fence;
    VkQueryPool profile_queries;
    unsigned long profile_identity;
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
    // Keep rectangular products and their two pullbacks resident
    // across a mixed forward/reverse program on one device.
    matrix_plan_slots = 16,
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
    uint32_t rows, inner, columns, batches, minimum;
};

struct gpu_matrix_plan {
    struct gpu_matrix_key key;
    unsigned long generation;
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

struct gpu_mps_cached_plan {
    struct linea_metal_mps_plan *plan;
    uint32_t dimensions[5];
    unsigned long identity;
};

struct gpu_device {
    void *library;
    struct gpu_api api;
    VkInstance instance;
    VkPhysicalDevice physical;
    VkDevice logical;
    VkQueue queue;
    PFN_vkExportMetalObjectsEXT metal_export;
    PFN_vkDestroySemaphore metal_destroy_semaphore;
    VkSemaphore metal_semaphore;
    void *metal_device_object, *metal_event_object;
    struct linea_metal_device *metal;
    void *native_matrix_pipeline;
    int native_metal;
    int native_guarded;
    int requested_float32_mode;
    uint64_t physical_identity[2];
    int metal_attempted, metal_disabled, metal_mps;
    int requested_matrix_provider;
    struct gpu_mps_cached_plan mps_plans[matrix_plan_slots];
    unsigned next_mps_plan;
    uint64_t metal_value;
    unsigned long metal_pipeline_identity, metal_shader_hash;
    uint32_t family;
    uint32_t profile_timestamp_bits;
    int profile_enabled;
    unsigned long profile_identity;
    struct profile_device_storage profile_storage;
    int profile_storage_intervals;
    uint64_t interval_peak_live, interval_peak_allocated, interval_peak_submissions;
    VkTimeDomainKHR profile_host_domain;
    atomic_uint profile_completed;
    struct gpu_profile_api profile;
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
    struct gpu_completion_worker *idle_workers[idle_worker_limit];
    unsigned idle_worker_count;
    struct gpu_buffer *idle_results[result_cache_slots]; /* oldest first */
    unsigned idle_count;
    unsigned long idle_bytes;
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
    unsigned submission_credits, shared_submission_credits, credit_limit;
    atomic_int terminal;
};

struct gpu_buffer {
    struct gpu_device *device;
    VkBuffer buffer;
    VkDeviceMemory memory;
    void *native_buffer;
    void *mapped;
    unsigned long bytes;
    unsigned long references;
    unsigned long in_flight;
    unsigned long content_identity; /* zero until a plan observes current contents */
    int reusable_result;
    int profile_charged;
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
    if (p->native_pipeline) linea_metal_native_object_drop(d->metal, p->native_pipeline);
    if (p->pipeline) d->api.DestroyPipeline(d->logical, p->pipeline, NULL);
    if (p->layout) d->api.DestroyPipelineLayout(d->logical, p->layout, NULL);
    if (p->set_layout) d->api.DestroyDescriptorSetLayout(d->logical, p->set_layout, NULL);
    free(p);
}

/* Only profiling executions account for physical backing allocations.
 * references_lock serializes both allocation and cache ownership changes.
 * Arena views borrow their backing block, whose allocation is counted once. */
static void storage_add(struct profile_device_storage *storage, uint64_t *counter, uint64_t amount) {
    if (amount > UINT64_MAX - *counter) storage->overflow = 1;
    else *counter += amount;
}

static void storage_subtract(struct profile_device_storage *storage, uint64_t *counter, uint64_t amount) {
    if (*counter < amount) storage->overflow = 1;
    else *counter -= amount;
}

static void profile_buffer_live(struct gpu_device *d, const struct gpu_buffer *b, int reuse) {
    if (!b->profile_charged) return;
    struct profile_device_storage *storage = &d->profile_storage;
    storage_add(storage, &storage->live_bytes, b->allocated);
    if (storage->live_bytes > storage->peak_live_bytes) storage->peak_live_bytes = storage->live_bytes;
    if (d->profile_storage_intervals && storage->live_bytes > d->interval_peak_live) d->interval_peak_live = storage->live_bytes;
    if (reuse) {
        storage_add(storage, &storage->reuses, 1);
        storage_add(storage, &storage->reused_bytes, b->allocated);
    }
}

static void profile_buffer_idle(struct gpu_device *d, const struct gpu_buffer *b) {
    if (b->profile_charged) storage_subtract(&d->profile_storage, &d->profile_storage.live_bytes, b->allocated);
}

static void profile_buffer_allocate(struct gpu_device *d, struct gpu_buffer *b) {
    if (!d->profile_enabled) return;
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    struct profile_device_storage *storage = &d->profile_storage;
    b->profile_charged = 1;
    storage_add(storage, &storage->allocated_bytes, b->allocated);
    storage_add(storage, &storage->allocations, 1);
    if (storage->allocated_bytes > storage->peak_allocated_bytes) storage->peak_allocated_bytes = storage->allocated_bytes;
    if (d->profile_storage_intervals && storage->allocated_bytes > d->interval_peak_allocated) d->interval_peak_allocated = storage->allocated_bytes;
    profile_buffer_live(d, b, 0);
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
}

static void buffer_destroy(struct gpu_device *d, struct gpu_buffer *b) {
    if (!b) return;
    if (d->native_metal) linea_metal_native_object_drop(d->metal, b->native_buffer);
    else if (b->mapped) d->api.UnmapMemory(d->logical, b->memory);
    if (b->buffer) d->api.DestroyBuffer(d->logical, b->buffer, NULL);
    if (b->memory) d->api.FreeMemory(d->logical, b->memory, NULL);
    if (b->profile_charged) {
        if (pthread_mutex_lock(&d->references_lock) != 0) abort();
        storage_subtract(&d->profile_storage, &d->profile_storage.allocated_bytes, b->allocated);
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    }
    free(b);
}

/* Only detached, last-reference results can be on this list. Run Vulkan
 * destruction outside references_lock, including on allocation pressure. */
static int drain_results(struct gpu_device *d) {
    struct gpu_buffer *idle[result_cache_slots];
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    const unsigned count = d->idle_count;
    memcpy(idle, d->idle_results, count * sizeof(*idle));
    d->idle_count = 0;
    d->idle_bytes = 0;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    for (unsigned i = 0; i < count; ++i) buffer_destroy(d, idle[i]);
    return count != 0;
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
    if (r->profile_queries) d->profile.destroy(d->logical, r->profile_queries, NULL);
    if (r->fence) d->api.DestroyFence(d->logical, r->fence, NULL);
    if (r->commands) d->api.DestroyCommandPool(d->logical, r->commands, NULL);
    if (r->descriptors) d->api.DestroyDescriptorPool(d->logical, r->descriptors, NULL);
    pipeline_release(d, r->pipeline);
}

/* Capture one conservative host bracket surrounding the driver's paired
 * sample. Do not use it as an exact host timestamp for a dispatch. */
static void profile_calibrate_clock(struct gpu_device *d) {
    if (!profile_timestamps_enabled()) return;
    struct profile_clock_sample sample = {
        .device = d->profile_identity, .host_domain = d->profile_host_domain,
        .timestamp_bits = d->profile_timestamp_bits,
        .timestamp_period = d->properties.limits.timestampPeriod,
        .result = VK_ERROR_EXTENSION_NOT_PRESENT,
    };
    sample.host_before = profile_clock();
    if (d->profile.calibrate && d->profile_timestamp_bits && !atomic_load(&d->terminal)) {
        const VkCalibratedTimestampInfoKHR domains[] = {
            { .sType = VK_STRUCTURE_TYPE_CALIBRATED_TIMESTAMP_INFO_KHR, .timeDomain = VK_TIME_DOMAIN_DEVICE_KHR },
            { .sType = VK_STRUCTURE_TYPE_CALIBRATED_TIMESTAMP_INFO_KHR, .timeDomain = d->profile_host_domain },
        };
        uint64_t ticks[2] = {0}, deviation = 0;
        sample.result = d->profile.calibrate(d->logical, 2, domains, ticks, &deviation);
        if (sample.result == VK_SUCCESS) {
            const uint64_t mask = d->profile_timestamp_bits == 64 ? UINT64_MAX : (UINT64_C(1) << d->profile_timestamp_bits) - 1;
            sample.device_tick = ticks[0] & mask;
            sample.host_tick = ticks[1];
            sample.max_deviation = deviation;
        }
    }
    sample.host_after = profile_clock();
    if (!sample.host_before || sample.host_after < sample.host_before) sample.result = VK_ERROR_UNKNOWN;
    profile_clock_record(&sample);
}

static void device_destroy(struct gpu_device *d) {
    if (d->submission_credits || d->shared_submission_credits || d->credit_waiters.first || d->scratch_waiters.first) abort();
    for (unsigned i = 0; i < d->idle_worker_count; ++i) {
        struct gpu_completion_worker *worker = d->idle_workers[i];
        /* The worker owns its park and frees it after observing shutdown.
         * It may be the thread that just released the last device reference. */
        linea_park_lock(&worker->park);
        worker->stopping = 1;
        linea_unpark(&worker->park);
        linea_park_unlock(&worker->park);
    }
    for (unsigned i = 0; i < recording_cache_slots; ++i) recording_destroy(d, &d->idle_recordings[i]);
    drain_results(d);
    evict_idle_scratch(d);
    if (d->profile_enabled && d->profile_identity) profile_device_storage_final(d->profile_identity, &d->profile_storage);
    if (d->batch_scratch_bytes) abort();
    for (unsigned i = 0; i < pipeline_cache_slots; ++i) pipeline_release(d, d->pipelines[i]);
    if (pthread_mutex_destroy(&d->pipeline_lock) != 0) abort();
    if (d->logical && d->profile_enabled && d->profile.calibrate && !atomic_load(&d->terminal))
        profile_calibrate_clock(d);
    for (unsigned i = 0; i < matrix_plan_slots; ++i) linea_metal_mps_plan_drop(d->mps_plans[i].plan);
    linea_metal_close(d->metal);
    if (d->metal_semaphore) d->metal_destroy_semaphore(d->logical, d->metal_semaphore, NULL);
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

/* Stable physical identity and resolved immutable execution configuration.
 * Unlike trace IDs, these words are suitable for cross-process comparison. */
static int resolved_matrix_provider(const struct gpu_device *d) {
    if (d->metal_mps) return 1;
    if (d->metal_disabled) return 2;
    return d->native_metal ? 3 : 0;
}

uint64_t linea_gpu_execution_identity(unsigned long device, unsigned long field) {
    const struct gpu_device *d = (const struct gpu_device *)(uintptr_t)device;
    switch (field) {
        case 0: return d->native_metal ? 1 : 0;
        case 1: return (uint64_t)d->requested_matrix_provider;
        case 2: return (uint64_t)(d->native_metal ? (d->native_guarded ? f32_guarded : f32_software) : d->float_mode);
        case 3: return d->physical_identity[0];
        case 4: return d->physical_identity[1];
        case 5: return d->properties.driverVersion;
        case 6: return (uint64_t)d->requested_float32_mode;
        case 7: return d->native_metal || d->metal_device_object != NULL ? 1 : 0;
        case 8: return (uint64_t)resolved_matrix_provider(d);
        default: return 0;
    }
}

/* Snapshot and begin a new diagnostic interval without changing the
 * process-wide peaks reported in the closing provider capture. Runtime
 * storage and Metal device readings are taken under separate locks; they
 * are adjacent observations, not one atomic system-wide snapshot. */
long linea_gpu_storage_observation(unsigned long device, unsigned long words_at, unsigned long count) {
    struct gpu_device *d = (struct gpu_device *)(uintptr_t)device;
    if (!words_at || words_at % sizeof(uint64_t) || count != 13) return -EINVAL;
    uint64_t *words = (uint64_t *)(uintptr_t)words_at;
    if (!d->profile_storage_intervals) return -ENOTSUP;
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    const struct profile_device_storage *storage = &d->profile_storage;
    if (storage->overflow) {
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
        return -EOVERFLOW;
    }
    words[0] = profile_clock();
    words[1] = storage->allocated_bytes;
    words[2] = storage->live_bytes;
    words[3] = d->interval_peak_allocated;
    words[4] = d->interval_peak_live;
    words[5] = storage->allocations;
    words[6] = storage->reuses;
    words[7] = storage->reused_bytes;
    words[8] = d->active_submissions;
    words[9] = d->interval_peak_submissions;
    d->interval_peak_allocated = storage->allocated_bytes;
    d->interval_peak_live = storage->live_bytes;
    d->interval_peak_submissions = d->active_submissions;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    words[10] = words[11] = words[12] = 0;
    if (pthread_mutex_lock(&d->pipeline_lock) != 0) abort();
    if (d->metal) words[10] = (uint64_t)linea_metal_memory_observation(d->metal, &words[11], &words[12]);
    if (pthread_mutex_unlock(&d->pipeline_lock) != 0) abort();
    return 0;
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

static int metal_matrix_available(struct gpu_device *d);

long linea_gpu_open(void) {
    return linea_gpu_open_backend(LINEA_GPU_BACKEND_ENVIRONMENT);
}

long linea_gpu_open_backend(unsigned long request) {
    const char *backend;
    switch (request) {
        case LINEA_GPU_BACKEND_ENVIRONMENT: backend = getenv("LINEA_GPU_BACKEND"); break;
        case LINEA_GPU_BACKEND_METAL: backend = "metal"; break;
        case LINEA_GPU_BACKEND_VULKAN: backend = "vulkan"; break;
        default: return -EINVAL;
    }
    if (profile_runtime_gpu_open() != 0) return -EIO;
    if (backend && strcmp(backend, "vulkan") && strcmp(backend, "metal")) return -EINVAL;
    const char *float_profile = getenv("LINEA_GPU_NATIVE_FLOAT_MODE");
    if (float_profile && strcmp(float_profile, "auto") && strcmp(float_profile, "software") && strcmp(float_profile, "guarded")) return -EINVAL;
    const int requested_float32_mode = !float_profile || !strcmp(float_profile, "auto") ? 0 : !strcmp(float_profile, "software") ? 1 : 2;
    const char *matrix_provider = getenv("LINEA_GPU_MATRIX_PROVIDER");
    if (matrix_provider && strcmp(matrix_provider, "auto") && strcmp(matrix_provider, "vulkan") &&
        strcmp(matrix_provider, "mps") && strcmp(matrix_provider, "generated")) return -EINVAL;
    const int requested_matrix_provider = !matrix_provider || !strcmp(matrix_provider, "auto") ? 0 :
        !strcmp(matrix_provider, "mps") ? 1 : !strcmp(matrix_provider, "vulkan") ? 2 : 3;
    /* The generated matrix override explicitly selects the native Metal path. */
    if (requested_matrix_provider == 3 && (!backend || strcmp(backend, "metal"))) return -EINVAL;
    struct gpu_device *d = calloc(1, sizeof(*d));
    if (!d) return -ENOMEM;
    d->requested_float32_mode = requested_float32_mode;
    d->requested_matrix_provider = requested_matrix_provider;
    d->metal_disabled = requested_matrix_provider == 2;
    d->metal_mps = requested_matrix_provider == 1;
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
    atomic_init(&d->profile_completed, 0);
    d->profile_enabled = profile_gpu_enabled();
    const char *storage_intervals = getenv("LINEA_PROFILE_STORAGE_INTERVALS");
    d->profile_storage_intervals = d->profile_enabled && storage_intervals && !strcmp(storage_intervals, "1");
    d->credit_limit = submission_credit_limit;
    if (d->profile_enabled) {
        const unsigned diagnostic_limit = profile_submission_credit_limit();
        if (diagnostic_limit) d->credit_limit = diagnostic_limit;
    }
    long error = -ENODEV;
    VkExtensionProperties *extensions = NULL;
    VkPhysicalDevice *devices = NULL;
    if (backend && !strcmp(backend, "metal")) {
        d->native_metal = 1;
        int failure;
        d->metal = linea_metal_open_default(&failure);
        if (!d->metal) { error = failure; goto fail; }
        if (d->metal_mps && !linea_metal_enable_mps(d->metal)) goto fail;
        /* Auto prefers the qualified MPS geometry on stand-alone Metal.
         * Missing optional framework leaves the generated provider active. */
        if (requested_matrix_provider == 0)
            d->metal_mps = linea_metal_enable_mps(d->metal);
        if (!float_profile || strcmp(float_profile, "software"))
            d->native_guarded = linea_metal_guarded_float32_supported(d->metal);
        if (d->native_guarded < 0) { error = d->native_guarded; goto fail; }
        if (float_profile && !strcmp(float_profile, "guarded") && !d->native_guarded) goto fail;
        uint64_t maximum = linea_metal_max_buffer_length(d->metal);
        if (!maximum) { error = -EIO; goto fail; }
        /* The current portable shader ABI uses 32-bit element indices.
         * Keep arena offsets conservative and qualify each pipeline width
         * against Metal's actual maxTotalThreadsPerThreadgroup on encoding. */
        d->properties.limits.maxStorageBufferRange = maximum > UINT32_MAX ? UINT32_MAX : (uint32_t)maximum;
        d->properties.limits.minStorageBufferOffsetAlignment = 256;
        d->properties.limits.nonCoherentAtomSize = 1;
        d->properties.limits.maxComputeWorkGroupInvocations = gpu_workgroup_width;
        d->properties.limits.maxComputeWorkGroupSize[0] = gpu_workgroup_width;
        d->properties.limits.maxComputeWorkGroupCount[0] = UINT32_MAX / gpu_workgroup_width;
        d->properties.limits.maxComputeWorkGroupCount[1] = UINT32_MAX;
        if ((uintptr_t)d > LONG_MAX) { error = -EOVERFLOW; goto fail; }
        char physical_name[256] = {0};
        d->physical_identity[0] = linea_metal_device_identity(d->metal, physical_name, sizeof(physical_name));
        if (d->profile_enabled) {
            d->profile_identity = profile_identity();
            struct profile_device_identity identity = { .device = d->profile_identity, .native_metal = 1,
                .requested_matrix_provider = d->requested_matrix_provider,
                .resolved_matrix_provider = resolved_matrix_provider(d),
                .float32_mode = d->native_guarded ? f32_guarded : f32_software, .requested_float32_mode = requested_float32_mode };
            identity.metal_registry_id = d->physical_identity[0];
            memcpy(identity.name, physical_name, sizeof(identity.name));
            memcpy(identity.metal_name, identity.name, sizeof(identity.name));
            profile_device_record(&identity);
        }
        return (long)(uintptr_t)d;
    }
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
    const int labels = d->profile_enabled && profile_labels_enabled() &&
        has_extension(extensions, count, VK_EXT_DEBUG_UTILS_EXTENSION_NAME);
    const char *instance_extensions[2];
    uint32_t instance_count = 0;
    if (portable) instance_extensions[instance_count++] = portability;
    if (labels) instance_extensions[instance_count++] = VK_EXT_DEBUG_UTILS_EXTENSION_NAME;
    free(extensions); extensions = NULL;
    VkApplicationInfo app = { .sType = VK_STRUCTURE_TYPE_APPLICATION_INFO,
        .pApplicationName = "Linea", .apiVersion = application_version };
    /* Export capability is optional. Unsupported drivers keep the portable
     * path, including when the instance rejects the export declaration. */
#if defined(__APPLE__)
    int metal_requested = !d->metal_disabled && application_version >= VK_API_VERSION_1_2;
#else
    int metal_requested = 0;
#endif
    VkExportMetalObjectCreateInfoEXT metal_device_export = { .sType = VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECT_CREATE_INFO_EXT,
        .exportObjectType = VK_EXPORT_METAL_OBJECT_TYPE_METAL_DEVICE_BIT_EXT };
    VkInstanceCreateInfo instance = { .sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
        .pNext = metal_requested ? &metal_device_export : NULL,
        .pApplicationInfo = &app, .enabledExtensionCount = instance_count,
        .ppEnabledExtensionNames = instance_extensions,
        .flags = portable ? VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR : 0u };
    VkInstance made_instance;
    r = d->api.CreateInstance(&instance, NULL, &made_instance);
    if (metal_requested && (r == VK_ERROR_EXTENSION_NOT_PRESENT || r == VK_ERROR_FEATURE_NOT_PRESENT)) {
        metal_requested = 0;
        instance.pNext = NULL;
        r = d->api.CreateInstance(&instance, NULL, &made_instance);
    }
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    d->instance = made_instance;
    PFN_vkGetInstanceProcAddr instance_proc = NULL;
    if (d->profile_enabled || metal_requested) {
        void *symbol = dlsym(d->library, "vkGetInstanceProcAddr");
        if (symbol && sizeof(symbol) == sizeof(instance_proc)) memcpy(&instance_proc, &symbol, sizeof(symbol));
    }
    metal_requested = metal_requested && instance_proc != NULL;
    if (labels && instance_proc) {
        d->profile.begin_label = (PFN_vkCmdBeginDebugUtilsLabelEXT)instance_proc(d->instance, "vkCmdBeginDebugUtilsLabelEXT");
        d->profile.end_label = (PFN_vkCmdEndDebugUtilsLabelEXT)instance_proc(d->instance, "vkCmdEndDebugUtilsLabelEXT");
        d->profile.name_object = (PFN_vkSetDebugUtilsObjectNameEXT)instance_proc(d->instance, "vkSetDebugUtilsObjectNameEXT");
        if (!d->profile.begin_label || !d->profile.end_label) {
            d->profile.begin_label = NULL;
            d->profile.end_label = NULL;
        }
    }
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
                d->profile_timestamp_bits = profile_timestamps_enabled() ? queues[j].timestampValidBits : 0;
                d->properties = p;
                break;
            }
        }
        free(queues);
    }
    const uint32_t physical_count = count;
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
    const char *enabled[6];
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
    metal_requested = metal_requested && instance_proc && core_float_controls &&
        has_extension(extensions, count, VK_EXT_METAL_OBJECTS_EXTENSION_NAME);
    VkPhysicalDeviceTimelineSemaphoreFeatures metal_timeline = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_TIMELINE_SEMAPHORE_FEATURES, .pNext = query_fma ? &controls2 : NULL };
    VkPhysicalDeviceFeatures2 features = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,
        .pNext = metal_requested ? (void *)&metal_timeline : query_fma ? (void *)&controls2 : NULL };
    d->api.GetPhysicalDeviceFeatures2(d->physical, &features);
    metal_requested = metal_requested && metal_timeline.timelineSemaphore;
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
    /* Clock correlation is an optional profiling extension. Prefer KHR and
     * fall back to EXT when the driver exports only the older spelling. */
    const char *calibrated_proc = NULL;
    if (d->profile_enabled && d->profile_timestamp_bits && instance_proc) {
        const char *clock_extensions[] = { VK_KHR_CALIBRATED_TIMESTAMPS_EXTENSION_NAME, VK_EXT_CALIBRATED_TIMESTAMPS_EXTENSION_NAME };
        const char *domain_procs[] = { "vkGetPhysicalDeviceCalibrateableTimeDomainsKHR", "vkGetPhysicalDeviceCalibrateableTimeDomainsEXT" };
        const char *sample_procs[] = { "vkGetCalibratedTimestampsKHR", "vkGetCalibratedTimestampsEXT" };
        for (unsigned i = 0; i < 2 && !calibrated_proc; ++i) {
            if (!has_extension(extensions, count, clock_extensions[i])) continue;
            PFN_vkGetPhysicalDeviceCalibrateableTimeDomainsKHR domains =
                (PFN_vkGetPhysicalDeviceCalibrateableTimeDomainsKHR)instance_proc(d->instance, domain_procs[i]);
            VkTimeDomainKHR values[16];
            uint32_t n = sizeof(values) / sizeof(*values);
            if (!domains || domains(d->physical, &n, values) != VK_SUCCESS) continue;
            int device_time = 0, monotonic = 0, raw = 0;
            for (uint32_t j = 0; j < n; ++j) {
                device_time |= values[j] == VK_TIME_DOMAIN_DEVICE_KHR;
                monotonic |= values[j] == VK_TIME_DOMAIN_CLOCK_MONOTONIC_KHR;
                raw |= values[j] == VK_TIME_DOMAIN_CLOCK_MONOTONIC_RAW_KHR;
            }
            if (device_time && (monotonic || raw)) {
                d->profile_host_domain = monotonic ? VK_TIME_DOMAIN_CLOCK_MONOTONIC_KHR : VK_TIME_DOMAIN_CLOCK_MONOTONIC_RAW_KHR;
                enabled[enabled_count++] = clock_extensions[i];
                calibrated_proc = sample_procs[i];
            }
        }
    }
    free(extensions); extensions = NULL;
    float priority = 1.0f;
    VkDeviceQueueCreateInfo queue = { .sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
        .queueFamilyIndex = d->family, .queueCount = 1, .pQueuePriorities = &priority };
    const VkPhysicalDeviceFeatures enabled_features = {
        .shaderFloat64 = d->f64_native ? VK_TRUE : VK_FALSE,
        .shaderInt64 = d->shader_int64 ? VK_TRUE : VK_FALSE };
    metal_timeline.pNext = d->f32_fma ? &controls2 : NULL;
    if (metal_requested) enabled[enabled_count++] = VK_EXT_METAL_OBJECTS_EXTENSION_NAME;
    VkDeviceCreateInfo device = { .sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
        .pNext = metal_requested ? (void *)&metal_timeline : d->f32_fma ? (void *)&controls2 : NULL, .pEnabledFeatures = &enabled_features,
        .queueCreateInfoCount = 1, .pQueueCreateInfos = &queue,
        .enabledExtensionCount = enabled_count, .ppEnabledExtensionNames = enabled };
    VkDevice made_device;
    r = d->api.CreateDevice(d->physical, &device, NULL, &made_device);
    if (metal_requested && (r == VK_ERROR_EXTENSION_NOT_PRESENT || r == VK_ERROR_FEATURE_NOT_PRESENT)) {
        metal_requested = 0;
        device.pNext = d->f32_fma ? &controls2 : NULL;
        device.enabledExtensionCount = --enabled_count;
        r = d->api.CreateDevice(d->physical, &device, NULL, &made_device);
    }
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    d->logical = made_device;
    d->api.GetDeviceQueue(d->logical, d->family, 0, &d->queue);
    if (metal_requested) {
        PFN_vkGetDeviceProcAddr proc = (PFN_vkGetDeviceProcAddr)instance_proc(d->instance, "vkGetDeviceProcAddr");
        if (proc) {
            PFN_vkExportMetalObjectsEXT export_objects = (PFN_vkExportMetalObjectsEXT)proc(d->logical, "vkExportMetalObjectsEXT");
            PFN_vkCreateSemaphore create_semaphore = (PFN_vkCreateSemaphore)proc(d->logical, "vkCreateSemaphore");
            PFN_vkDestroySemaphore destroy_semaphore = (PFN_vkDestroySemaphore)proc(d->logical, "vkDestroySemaphore");
            if (export_objects && create_semaphore && destroy_semaphore) {
                VkExportMetalObjectCreateInfoEXT export_event = { .sType = VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECT_CREATE_INFO_EXT,
                    .exportObjectType = VK_EXPORT_METAL_OBJECT_TYPE_METAL_SHARED_EVENT_BIT_EXT };
                VkSemaphoreTypeCreateInfo timeline_type = { .sType = VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO,
                    .pNext = &export_event, .semaphoreType = VK_SEMAPHORE_TYPE_TIMELINE };
                VkSemaphoreCreateInfo semaphore_info = { .sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO, .pNext = &timeline_type };
                VkSemaphore semaphore;
                r = create_semaphore(d->logical, &semaphore_info, NULL, &semaphore);
                if (r != VK_SUCCESS && r != VK_ERROR_FEATURE_NOT_PRESENT && r != VK_ERROR_EXTENSION_NOT_PRESENT) {
                    error = gpu_error(r);
                    goto fail;
                }
                if (r == VK_SUCCESS) {
                    VkExportMetalSharedEventInfoEXT event = { .sType = VK_STRUCTURE_TYPE_EXPORT_METAL_SHARED_EVENT_INFO_EXT,
                        .semaphore = semaphore };
                    VkExportMetalDeviceInfoEXT metal = { .sType = VK_STRUCTURE_TYPE_EXPORT_METAL_DEVICE_INFO_EXT, .pNext = &event };
                    VkExportMetalObjectsInfoEXT exports = { .sType = VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECTS_INFO_EXT, .pNext = &metal };
                    export_objects(d->logical, &exports);
                    if (metal.mtlDevice && event.mtlSharedEvent) {
                        d->metal_export = export_objects;
                        d->metal_destroy_semaphore = destroy_semaphore;
                        d->metal_semaphore = semaphore;
                        d->metal_device_object = metal.mtlDevice;
                        d->metal_event_object = event.mtlSharedEvent;
                    } else destroy_semaphore(d->logical, semaphore, NULL);
                }
            }
        }
    }
    VkPhysicalDeviceIDProperties ids = { .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ID_PROPERTIES };
    VkPhysicalDeviceProperties2 properties = { .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, .pNext = &ids };
    d->api.GetPhysicalDeviceProperties2(d->physical, &properties);
    for (unsigned i = 0; i < 16; ++i)
        d->physical_identity[i / 8] |= (uint64_t)ids.deviceUUID[i] << (8 * (i % 8));
    if (d->metal_mps) {
        const int available = metal_matrix_available(d);
        if (available <= 0) { error = available < 0 ? available : -ENODEV; goto fail; }
    }
    if (d->profile_enabled) {
        d->profile_identity = profile_identity();
        struct profile_device_identity identity = { .device = d->profile_identity, .vulkan_physical_count = physical_count,
            .vulkan_vendor_id = d->properties.vendorID, .vulkan_device_id = d->properties.deviceID,
            .requested_matrix_provider = d->requested_matrix_provider,
            .resolved_matrix_provider = resolved_matrix_provider(d),
            .float32_mode = (int)d->float_mode, .requested_float32_mode = requested_float32_mode };
        memcpy(identity.vulkan_uuid, ids.deviceUUID, sizeof(identity.vulkan_uuid));
        memcpy(identity.name, d->properties.deviceName, sizeof(identity.name));
        identity.name[sizeof(identity.name) - 1] = 0;
        if (d->metal)
            identity.metal_registry_id = linea_metal_device_identity(d->metal, identity.metal_name, sizeof(identity.metal_name));
        profile_device_record(&identity);
    }
    if (calibrated_proc) {
        PFN_vkGetDeviceProcAddr device_proc = (PFN_vkGetDeviceProcAddr)instance_proc(d->instance, "vkGetDeviceProcAddr");
        if (device_proc) d->profile.calibrate = (PFN_vkGetCalibratedTimestampsKHR)device_proc(d->logical, calibrated_proc);
    }
    if (d->profile_enabled && d->profile_timestamp_bits) {
#define PROFILE_LOAD(field, name) do { \
        void *symbol = dlsym(d->library, "vk" #name); \
        if (!symbol || sizeof(symbol) != sizeof(d->profile.field)) d->profile_timestamp_bits = 0; \
        else memcpy(&d->profile.field, &symbol, sizeof(symbol)); \
    } while (0)
        PROFILE_LOAD(create, CreateQueryPool);
        PROFILE_LOAD(destroy, DestroyQueryPool);
        PROFILE_LOAD(reset, CmdResetQueryPool);
        PROFILE_LOAD(write, CmdWriteTimestamp);
        PROFILE_LOAD(results, GetQueryPoolResults);
#undef PROFILE_LOAD
        if (d->profile_timestamp_bits > 64)
            d->profile_timestamp_bits = 0;
    }
    if ((uintptr_t)d > LONG_MAX) { error = -EOVERFLOW; goto fail; }
    if (d->profile_enabled) profile_calibrate_clock(d);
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
    if (last) profile_buffer_idle(d, b);
    struct gpu_buffer *retired[result_cache_slots];
    unsigned count = 0;
    if (last && !atomic_load(&d->terminal) && b->reusable_result && b->allocated <= result_cache_limit) {
        if (b->in_flight) abort();
        while (d->idle_count - count == result_cache_slots || d->idle_bytes > result_cache_limit - b->allocated) {
            retired[count] = d->idle_results[count];
            d->idle_bytes -= retired[count]->allocated;
            ++count;
        }
        d->idle_count -= count;
        if (count) memmove(d->idle_results, d->idle_results + count, d->idle_count * sizeof(*retired));
        d->idle_results[d->idle_count++] = b;
        d->idle_bytes += b->allocated;
    } else if (last) retired[count++] = b;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    if (!last) return;
    for (unsigned i = 0; i < count; ++i) buffer_destroy(d, retired[i]);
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
    struct gpu_buffer *b = calloc(1, sizeof(*b));
    if (!b) return -ENOMEM;
    device_retain(d);
    b->device = d;
    b->bytes = bytes;
    b->capacity = extent;
    b->references = 1;
    long error = -ENOMEM;
    if (d->native_metal) {
        if (extent > budget) {
            if (required) *required = extent;
            error = budget_error;
            goto fail;
        }
        b->native_buffer = linea_metal_buffer_new(d->metal, extent);
        if (!b->native_buffer) goto fail;
        b->mapped = linea_metal_buffer_contents(d->metal, b->native_buffer);
        if (!b->mapped) goto fail;
        b->allocated = extent;
        if ((uintptr_t)b > LONG_MAX) { error = -EOVERFLOW; goto fail; }
        profile_buffer_allocate(d, b);
        return (long)(uintptr_t)b;
    }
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
    VkExportMetalObjectCreateInfoEXT export_buffer = { .sType = VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECT_CREATE_INFO_EXT,
        .exportObjectType = VK_EXPORT_METAL_OBJECT_TYPE_METAL_BUFFER_BIT_EXT };
    VkMemoryAllocateInfo allocation = { .sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
        .pNext = d->metal_export ? &export_buffer : NULL,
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
    profile_buffer_allocate(d, b);
    return (long)(uintptr_t)b;
fail:
    linea_gpu_buffer_drop((unsigned long)(uintptr_t)b);
    return error;
}

static long buffer_new(unsigned long device, unsigned long bytes, unsigned long budget) {
    struct gpu_device *d = (struct gpu_device *)(uintptr_t)device;
    VkDeviceSize required = 0;
    long result = buffer_new_with_usage(device, bytes, budget, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, -ENOMEM, &required);
    /* An ordinary buffer always has its own storage. Keep detached private
     * results available unless their memory can relieve allocation pressure.
     * A request beyond its own arena budget cannot benefit from eviction. */
    if (result == -ENOMEM && !required && drain_results(d) && !atomic_load(&d->terminal))
        result = buffer_new_with_usage(device, bytes, budget, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, -ENOMEM, NULL);
    return result;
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
    view->native_buffer = block->native_buffer;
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
    VkResult r = b->device->native_metal ? VK_SUCCESS : b->device->api.FlushMappedMemoryRanges(b->device->logical, 1, &range);
    if (r == VK_SUCCESS && b->device->profile_enabled) {
        struct profile_device_storage *storage = &b->device->profile_storage;
        storage_add(storage, &storage->host_writes, 1);
        storage_add(storage, &storage->host_write_bytes, bytes);
    }
    return buffer_access_end(b, r);
}

static long buffer_read(unsigned long buffer, void *destination, unsigned long bytes, int boolean_words) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)buffer;
    if (bytes > b->bytes) return -EINVAL;
    if (!bytes) return 0;
    if (!buffer_access_begin(b)) return -EBUSY;
    VkMappedMemoryRange range = cache_range(b, bytes);
    VkResult r = b->device->native_metal ? VK_SUCCESS : b->device->api.InvalidateMappedMemoryRanges(b->device->logical, 1, &range);
    if (r == VK_SUCCESS) {
        if (boolean_words) {
            unsigned char *output = destination;
            for (unsigned long i = 0; i < bytes / sizeof(uint32_t); i++) {
                uint32_t word;
                memcpy(&word, (const unsigned char *)b->mapped + i * sizeof(word), sizeof(word));
                output[i] = word != 0;
            }
        } else memcpy(destination, b->mapped, bytes);
        if (b->device->profile_enabled) {
            struct profile_device_storage *storage = &b->device->profile_storage;
            storage_add(storage, &storage->host_reads, 1);
            storage_add(storage, &storage->host_read_bytes, bytes);
        }
    }
    return buffer_access_end(b, r);
}

unsigned long linea_gpu_buffers_share_device(unsigned long first, unsigned long second) {
    const struct gpu_buffer *left = (const struct gpu_buffer *)(uintptr_t)first;
    const struct gpu_buffer *right = (const struct gpu_buffer *)(uintptr_t)second;
    return left && right && left->device == right->device;
}

unsigned long linea_gpu_buffer_matches_device(unsigned long buffer, unsigned long device) {
    const struct gpu_buffer *b = (const struct gpu_buffer *)(uintptr_t)buffer;
    return b && device && b->device == (const struct gpu_device *)(uintptr_t)device;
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
    struct gpu_buffer *rights[2 * LINEA_GPU_PIPELINE_BATCH_LIMIT];
    struct gpu_submission *retained_rights[2 * LINEA_GPU_PIPELINE_BATCH_LIMIT];
    unsigned count, right_count;
    unsigned published_rights, private_rights; /* bit indices in rights[] */
};

enum { profile_stage_limit = LINEA_GPU_PIPELINE_BATCH_LIMIT + 2 };
struct gpu_profile_submission {
    struct profile_source source;
    unsigned long identity, queued_at, reserved_at, recording_started_at, recorded_at;
    unsigned long queue_entered_at, queue_locked_at, accepted_at, fence_wait_started_at, completed_at;
    struct profile_credit_observation credit;
    struct profile_metal_observation metal;
    int matrix_cache_hit, matrix_cache_inserted, matrix_cache_evicted, matrix_calibration, matrix_stale;
    unsigned count;
    int command_named, metal_command_named;
    struct profile_gpu_event stages[profile_stage_limit];
};

enum gpu_metal_lifecycle {
    metal_unsubmitted,
    metal_prepared,
    metal_classifier_accepted,
    metal_final_accepted,
    metal_committed,
    metal_retired,
    metal_lost,
    metal_retirement_indeterminate,
};

struct gpu_submission {
    struct gpu_profile_submission *profile;
    struct linea_park park;
    struct gpu_device *device;
    struct gpu_buffer *input;
    struct gpu_buffer *output;
    struct gpu_buffer *right;
    struct gpu_submission *predecessor;
    struct gpu_submission *saved_left;
    struct gpu_submission *right_predecessor;
    struct gpu_submission *successor; /* queued, with a completion reference */
    struct gpu_submission *credit_head; /* retained by every descendant */
    unsigned chain_credits; /* stored on the head, guarded by credits_changed */
    enum gpu_credit credit;
    unsigned long result_identity;
    unsigned long right_result_identity;
    unsigned long *group_result_identities;
    unsigned group_result_count;
    unsigned long chain_position;
    struct gpu_pipeline *kernel;
    struct gpu_pipeline *classifier;
    struct gpu_pipeline *tiled;
    struct gpu_buffer *dispatch_arguments;
    struct gpu_recording recording;
    VkCommandBuffer metal_classify;
    VkFence metal_classify_fence;
    struct linea_metal_command *metal_command, *metal_mps_command;
    unsigned long metal_mps_pipeline;
    int metal_mps_used, metal_mps_named;
    int metal_admission_valid, metal_admitted;
    enum gpu_metal_lifecycle metal_lifecycle;
    unsigned long metal_command_identity;
    void *metal_buffers[4];
    uint32_t metal_dimensions[5];
    struct gpu_map_batch *batch;
    struct gpu_execution_sample timing;
    uint64_t batch_creation_ns;
    struct gpu_execution_preparation *optional_preparation;
    struct gpu_matrix_plan *matrix_plan;
    unsigned long matrix_generation;
    struct gpu_matrix_contents matrix_content;
    int matrix_inspect;
    unsigned references;
    int done;
    long status;
};

/* Dependent callers may use the shared capacity and each chain has a
 * smaller limit. Head submissions can also use the independent reserve. */
static enum gpu_credit submission_credit_available(const struct gpu_device *d, const struct gpu_submission *head) {
    if (d->submission_credits == d->credit_limit) return no_credit;
    if (head && head->chain_credits == submission_chain_limit) return no_credit;
    if (d->shared_submission_credits < d->credit_limit - independent_credit_reserve)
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
static enum gpu_credit submission_acquire_credit(struct gpu_device *d, struct gpu_submission *head,
                                                  struct profile_credit_observation *observation) {
    struct gpu_admission_waiter waiter = {.head = head};
    if (observation) observation->started = profile_clock();
    linea_park_lock(&d->credits_changed);
    if (observation) {
        observation->initial_count = d->submission_credits;
        observation->initial_shared = d->shared_submission_credits;
        observation->initial_chain = head ? head->chain_credits : 0;
        observation->limit = d->credit_limit;
    }
    if (d->credit_waiters.first || !submission_credit_available(d, head)) {
        admission_append(&d->credit_waiters, &waiter);
        while (!atomic_load(&d->terminal) && first_eligible_credit_waiter(d) != &waiter) {
            const unsigned long before = observation ? profile_clock() : 0;
            (void)linea_park(&d->credits_changed, 0);
            if (observation) {
                const unsigned long after = profile_clock();
                if (before && after >= before) observation->park_ns += after - before;
                ++observation->park_count;
            }
        }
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
    if (observation) observation->finished = profile_clock();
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

static struct gpu_matrix_key matrix_key(unsigned long pipeline, const uint32_t dimensions[4], uint32_t minimum) {
    return (struct gpu_matrix_key){
        .pipeline = pipeline,
        .rows = dimensions[1], .inner = dimensions[2], .columns = dimensions[3],
        .batches = dimensions[0] / dimensions[1] / dimensions[3], .minimum = minimum,
    };
}

static int matrix_keys_match(struct gpu_matrix_key a, struct gpu_matrix_key b) {
    return a.pipeline == b.pipeline && a.rows == b.rows && a.inner == b.inner &&
        a.columns == b.columns && a.batches == b.batches && a.minimum == b.minimum;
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
    unsigned long left_bytes = (unsigned long)key.rows * key.inner * key.batches * sizeof(uint32_t);
    const unsigned long right_bytes = (unsigned long)key.inner * key.columns * key.batches * sizeof(uint32_t);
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

static int matrix_plan_current(const struct gpu_submission *s) {
    return !s->matrix_plan || s->matrix_plan->generation == s->matrix_generation;
}

static void execution_finish_measurement(struct gpu_submission *s, uint64_t finished) {
    struct gpu_device *d = s->device;
    if (d->execution_sample != s) return;
    d->execution_sample = NULL;
    const struct gpu_execution_sample sample = s->timing;
    if (finished <= sample.started || atomic_load(&d->terminal) || !matrix_plan_current(s)) return;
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

enum { matrix_tile_width = 16, matrix_cooperative_tile_width = 32, matrix_wide_tile_width = 64,
       matrix_wide_lanes = 128, matrix_wide_shared_bytes = 2 * matrix_wide_tile_width * 16 * 4 };

static uint32_t matrix_tile_extent(const struct gpu_device *d, const uint32_t dimensions[4]) {
    const uint32_t rows = dimensions[1], inner = dimensions[2], columns = dimensions[3];
    const VkPhysicalDeviceLimits *limits = &d->properties.limits;
    /* The larger register tile needs enough independent workgroups to amortize
     * its larger allocation. The measured dense geometry favors it from 64
     * complete tiles; smaller and packed products retain the previous path. */
    if (dimensions[0] == (uint64_t)rows * columns &&
        dimensions[0] >= 64 * matrix_wide_tile_width * matrix_wide_tile_width && inner >= 256 &&
        rows % matrix_wide_tile_width == 0 && columns % matrix_wide_tile_width == 0 &&
        limits->maxComputeWorkGroupInvocations >= matrix_wide_lanes &&
        limits->maxComputeWorkGroupSize[0] >= matrix_wide_lanes &&
        limits->maxComputeSharedMemorySize >= matrix_wide_shared_bytes)
        return matrix_wide_tile_width;
    return rows % matrix_cooperative_tile_width == 0 && columns % matrix_cooperative_tile_width == 0
        ? matrix_cooperative_tile_width : matrix_tile_width;
}

static const char *matrix_tiled_entry(const struct gpu_device *d, const uint32_t dimensions[4], int layout) {
    static const char *const entries[][4] = {
        {"linea_matmul_tiled", "linea_matmul_tiled_rhs_transposed", "linea_matmul_tiled_lhs_transposed", "linea_matmul_tiled_both_transposed"},
        {"linea_matmul_tiled32", "linea_matmul_tiled32_rhs_transposed", "linea_matmul_tiled32_lhs_transposed", "linea_matmul_tiled32_both_transposed"},
        {"linea_matmul_tiled64", "linea_matmul_tiled64_rhs_transposed", "linea_matmul_tiled64_lhs_transposed", "linea_matmul_tiled64_both_transposed"},
    };
    switch (matrix_tile_extent(d, dimensions)) {
    case matrix_wide_tile_width: return entries[2][layout];
    case matrix_cooperative_tile_width: return entries[1][layout];
    default: return entries[0][layout];
    }
}

static unsigned matrix_cold_classifiers(struct gpu_device *d, const void *image, unsigned long image_bytes,
                                       const uint32_t dimensions[4], int layout) {
    const char *const entries[] = {"linea_matmul_classify", matrix_tiled_entry(d, dimensions, layout)};
    return (unsigned)__builtin_popcount(pipeline_cache_misses(d, image, image_bytes, entries, 2));
}

static struct gpu_matrix_plan *matrix_create_plan(struct gpu_device *d, struct gpu_matrix_key key) {
    struct gpu_matrix_plan *plan = &d->matrix_plans[d->next_matrix_plan];
    if (plan->generation == ULONG_MAX) abort();
    *plan = (struct gpu_matrix_plan){ .key = key, .generation = plan->generation + 1 };
    d->next_matrix_plan = (d->next_matrix_plan + 1) % matrix_plan_slots;
    return plan;
}

static int matrix_plan_begin(struct gpu_submission *s, const uint32_t dimensions[4], uint32_t minimum,
                             const void *image, unsigned long image_bytes, int layout) {
    struct gpu_device *d = s->device;
    const unsigned cold_entries[] = {0, matrix_cold_classifiers(d, image, image_bytes, dimensions, layout)};
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    int classified = 0;
    if (atomic_load(&d->terminal) || !s->kernel->identity) goto done;
    const struct gpu_matrix_key key = matrix_key(s->kernel->identity, dimensions, minimum);
    struct gpu_matrix_plan *plan = NULL;
    for (unsigned i = 0; i < matrix_plan_slots; ++i) {
        if (matrix_keys_match(d->matrix_plans[i].key, key)) {
            plan = &d->matrix_plans[i];
            break;
        }
    }
    if (s->profile) s->profile->matrix_cache_hit = plan != NULL;
    if (d->active_submissions != 1) {
        /* Overlap prevents isolated timing, but a large ordered product
         * can amortize a classifier scan even before calibration. Prefer
         * a completed measured decision whenever one exists. The
         * classifier checks inputs in queue order and can select the exact
         * ordinary path; no generation evidence or timing is published. */
        const uint64_t products = (uint64_t)dimensions[0] * dimensions[2];
        if (products >= (UINT64_C(1) << 27) && (!plan || plan->policy.trials != matrix_plan_trials)) {
            if (!plan) {
                if (s->profile) {
                    s->profile->matrix_cache_inserted = 1;
                    s->profile->matrix_cache_evicted = d->matrix_plans[d->next_matrix_plan].generation != 0;
                }
                plan = matrix_create_plan(d, key);
            }
            s->matrix_plan = plan;
            s->matrix_generation = plan->generation;
            struct gpu_execution_preparation *path = &plan->policy.preparation[1];
            if (plan->skip) --plan->skip;
            else if (path->skip) --path->skip;
            else {
                classified = 1;
                s->optional_preparation = path;
            }
        } else {
            if (plan) {
                s->matrix_plan = plan;
                s->matrix_generation = plan->generation;
                classified = execution_select(s, &plan->policy, 2, cold_entries, 0, 0) != 0;
            }
        }
        goto done;
    }
    s->matrix_content = (struct gpu_matrix_contents){
        .key = key,
        .left = buffer_content_identity(d, s->input),
        .right = buffer_content_identity(d, s->right),
    };
    if (!s->matrix_content.left || !s->matrix_content.right) goto done;
    if (!plan) {
        if (s->profile) {
            s->profile->matrix_cache_inserted = 1;
            s->profile->matrix_cache_evicted = d->matrix_plans[d->next_matrix_plan].generation != 0;
        }
        plan = matrix_create_plan(d, key);
    }
    s->matrix_plan = plan;
    s->matrix_generation = plan->generation;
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
    if (s->profile) s->profile->matrix_calibration = s->timing.started != 0;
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
    if (!matrix_plan_current(s)) return 0;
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
    if (!matrix_plan_current(s)) {
        if (s->profile) s->profile->matrix_stale = 1;
        execution_finish_measurement(s, 0);
        s->timing.started = 0;
        s->matrix_inspect = 0;
    } else if (prepared) *path = (struct gpu_execution_preparation){0};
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
        profile_buffer_idle(d, buffer);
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

static void submission_release(struct gpu_submission *s);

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
    for (unsigned i = 0; i < batch->right_count; ++i) {
        if (batch->retained_rights[i]) submission_release(batch->retained_rights[i]);
        batch->retained_rights[i] = NULL;
    }
}

static void discard_map_batch(struct gpu_submission *s) {
    release_batch_resources(s, 0);
    free(s->batch);
    s->batch = NULL;
}

enum { submission_buffer_limit = 3 + 2 * LINEA_GPU_PIPELINE_BATCH_LIMIT };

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

/* Capture on the submitting carrier before acquiring credits or waiting. The
 * metadata moves with the submission; completion workers own no caller TLS. */
static void profile_prepare_submission(struct gpu_submission *s, struct profile_source source, unsigned long queued_at,
                                       const struct profile_credit_observation *observation) {
    if (!s->device->profile_enabled) return;
    s->profile = calloc(1, sizeof(*s->profile));
    if (!s->profile) { profile_omit(1); return; }
    s->profile->source = source;
    s->profile->matrix_cache_hit = -1;
    s->profile->metal.mps_cache_hit = -1;
    s->profile->identity = profile_identity();
    s->profile->queued_at = queued_at;
    s->profile->reserved_at = profile_clock();
    s->profile->credit = *observation;
}

/* A recording may be reused, but a submission's name must remain unique.
 * Drivers can expose this object name on the native command buffer even
 * when nested Vulkan debug labels are absent from system trace exports. */
static int profile_command_label(struct gpu_submission *s, unsigned long command, char *name, size_t capacity) {
    if (!profile_labels_enabled()) return 0;
    const int length = snprintf(name, capacity, "linea-submit-%lu-%lu-%lu",
        s->device->profile_identity, s->profile->identity, command);
    return length >= 0 && (size_t)length < capacity;
}

static int profile_name_submission(struct gpu_submission *s) {
    if (!s->profile || !s->device->profile.name_object) return 0;
    char name[128];
    if (!profile_command_label(s, s->recording.profile_identity, name, sizeof(name))) return 0;
    const VkDebugUtilsObjectNameInfoEXT info = {
        .sType = VK_STRUCTURE_TYPE_DEBUG_UTILS_OBJECT_NAME_INFO_EXT,
        .objectType = VK_OBJECT_TYPE_COMMAND_BUFFER,
        .objectHandle = (uint64_t)(uintptr_t)s->recording.command,
        .pObjectName = name,
    };
    return s->device->profile.name_object(s->device->logical, &info) == VK_SUCCESS;
}

/* Name the Vulkan recording before BeginCommandBuffer. Some drivers
 * prefill their native command buffers during recording. */
static void profile_record_prepare(struct gpu_submission *s) {
    if (!s->profile) return;
    s->profile->count = 0;
    s->profile->recording_started_at = profile_clock();
    if (!s->recording.profile_identity) s->recording.profile_identity = profile_identity();
    s->profile->command_named = profile_name_submission(s);
}

static void profile_record_begin(struct gpu_submission *s) {
    if (!s->profile) return;
    struct gpu_device *d = s->device;
    struct gpu_recording *r = &s->recording;
    if (!d->profile_timestamp_bits) return;
    if (!r->profile_queries) {
        const VkQueryPoolCreateInfo info = { .sType = VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO,
            .queryType = VK_QUERY_TYPE_TIMESTAMP, .queryCount = 2 * profile_stage_limit };
        VkQueryPool pool;
        if (d->profile.create(d->logical, &info, NULL, &pool) == VK_SUCCESS) r->profile_queries = pool;
    }
    if (r->profile_queries) d->profile.reset(r->command, r->profile_queries, 0, 2 * profile_stage_limit);
}

static void profile_dispatch_begin(struct gpu_submission *s, const struct gpu_pipeline *pipeline,
                                   const uint32_t *push, uint32_t push_bytes, uint32_t x, uint32_t y,
                                   uint32_t width, int indirect) {
    if (!s->profile) return;
    struct gpu_profile_submission *p = s->profile;
    if (p->count >= profile_stage_limit) abort();
    const unsigned i = p->count++;
    struct profile_gpu_event *event = &p->stages[i];
    *event = (struct profile_gpu_event){ .source = p->source, .entry = pipeline->entry,
        .device = s->device->profile_identity, .submission = p->identity, .command = s->recording.profile_identity,
        .stage = i, .command_named = p->command_named,
        .pipeline = pipeline->profile_identity, .shader_hash = pipeline->profile_hash,
        .groups_x = x, .groups_y = y, .workgroup_width = width, .indirect = indirect, .classifier_outcome = -1,
        .timestamp_bits = s->device->profile_timestamp_bits, .timestamp_period = s->device->properties.limits.timestampPeriod };
    if (!strcmp(pipeline->entry, "linea_matmul_classify") || !strcmp(pipeline->entry, "linea_matmul_classify_accelerated"))
        event->classifier_elements_per_thread = 1;
    for (uint32_t at = 0; at < push_bytes / sizeof(uint32_t) && at < 4; ++at) event->push[at] = push[at];
    if (s->device->profile.begin_label) {
        char name[256];
        snprintf(name, sizeof(name), "Linea device=%lu submission=%lu command=%lu stage=%u shader=%016lx %s",
            event->device, event->submission, event->command, event->stage, event->shader_hash, event->entry);
        const VkDebugUtilsLabelEXT label = { .sType = VK_STRUCTURE_TYPE_DEBUG_UTILS_LABEL_EXT, .pLabelName = name };
        s->device->profile.begin_label(s->recording.command, &label);
        event->debug_labeled = 1;
    }
    if (s->recording.profile_queries) s->device->profile.write(s->recording.command,
        VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, s->recording.profile_queries, 2 * i);
}

static void profile_dispatch_end(struct gpu_submission *s) {
    if (!s->profile) return;
    if (s->recording.profile_queries) s->device->profile.write(s->recording.command,
        VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, s->recording.profile_queries, 2 * s->profile->count - 1);
    if (s->profile->stages[s->profile->count - 1].debug_labeled) s->device->profile.end_label(s->recording.command);
}

static void profile_collect_submission(struct gpu_submission *s, int completed) {
    struct gpu_profile_submission *p = s->profile;
    if (!p) return;
    if (completed && p->count) {
        struct gpu_device *d = s->device;
        int outcome = -1;
        if (s->matrix_plan) {
            if (pthread_mutex_lock(&d->references_lock) != 0) abort();
            if (!matrix_plan_current(s)) p->matrix_stale = 1;
            if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
        }
        if ((profile_classifier_enabled() || s->metal_command) && !atomic_load(&d->terminal)) {
            struct gpu_buffer *arguments = s->dispatch_arguments;
            if (!arguments && s->batch) arguments = s->batch->classified.arguments;
            uint32_t tiled_groups;
            if (s->metal_admission_valid) outcome = s->metal_admitted;
            else if (arguments && linea_gpu_buffer_read((unsigned long)(uintptr_t)arguments,
                    &tiled_groups, sizeof(tiled_groups)) == 0) outcome = tiled_groups != 0;
        }
        uint64_t ticks[2 * profile_stage_limit];
        const int valid = s->recording.profile_queries && d->profile.results(d->logical, s->recording.profile_queries,
            0, 2 * p->count, sizeof(ticks), ticks, sizeof(uint64_t), VK_QUERY_RESULT_64_BIT) == VK_SUCCESS;
        const uint64_t mask = d->profile_timestamp_bits == 64 ? UINT64_MAX : (UINT64_C(1) << d->profile_timestamp_bits) - 1;
        uint64_t command_start = 0, command_end = 0;
        if (d->native_metal && s->metal_command && profile_timestamps_enabled())
            linea_metal_command_times(s->metal_command, &command_start, &command_end);
        for (unsigned i = 0; i < p->count; ++i) {
            struct profile_gpu_event *event = &p->stages[i];
            event->queued_at = p->queued_at;
            event->credit = p->credit;
            event->reserved_at = p->reserved_at;
            event->recording_started_at = p->recording_started_at;
            event->recorded_at = p->recorded_at;
            event->queue_entered_at = p->queue_entered_at;
            event->queue_locked_at = p->queue_locked_at;
            event->accepted_at = p->accepted_at;
            event->fence_wait_started_at = p->fence_wait_started_at;
            event->completed_at = p->completed_at ? p->completed_at : profile_clock();
            event->valid_ticks = valid;
            event->matrix_cache_hit = p->matrix_cache_hit;
            event->matrix_cache_inserted = p->matrix_cache_inserted;
            event->matrix_cache_evicted = p->matrix_cache_evicted;
            event->matrix_calibration = p->matrix_calibration;
            event->matrix_stale = p->matrix_stale;
            if (event->indirect || !strcmp(event->entry, "linea_matmul_classify") || !strcmp(event->entry, "linea_matmul_classify_accelerated") ||
                    (d->native_metal && !strcmp(event->entry, "linea_mps_matrix_product")))
                event->classifier_outcome = outcome;
            if (valid) { event->first_tick = ticks[2 * i] & mask; event->last_tick = ticks[2 * i + 1] & mask; }
            if (d->native_metal && s->metal_command) {
                event->native_metal = 1;
                event->metal = p->metal;
                event->metal_command_stage_count = p->count;
                event->metal_command_start_ns = command_start;
                event->metal_command_end_ns = command_end;
                if (p->count == 1) {
                    event->metal_gpu_start_ns = event->metal_command_start_ns;
                    event->metal_gpu_end_ns = event->metal_command_end_ns;
                }
            } else if (s->metal_command && i == 1) event->stage = 2;
            profile_gpu_record(event);
        }
        if (s->metal_command && !d->native_metal) {
            struct profile_gpu_event native = p->stages[0];
            native.entry = s->metal_mps_used ? "linea_mps_matrix_product" : "linea_metal_matrix_product";
            native.native_metal = 1;
            native.classifier_elements_per_thread = 0;
            native.metal_right_transposed = !!(s->metal_dimensions[4] & 1);
            native.metal_left_transposed = !!(s->metal_dimensions[4] & 2);
            native.stage = 1;
            native.command = s->metal_command_identity;
            native.pipeline = s->metal_mps_used ? s->metal_mps_pipeline : d->metal_pipeline_identity;
            native.shader_hash = s->metal_mps_used ? 0 : d->metal_shader_hash;
            native.groups_x = s->metal_mps_used ? 0 : s->metal_dimensions[0] / (64 * 64);
            native.groups_y = s->metal_mps_used ? 0 : 1;
            native.workgroup_width = s->metal_mps_used ? 0 : 128;
            memcpy(native.push, s->metal_dimensions, sizeof(native.push));
            native.indirect = !s->metal_mps_used;
            native.classifier_outcome = outcome;
            native.debug_labeled = 0;
            native.command_named = s->metal_mps_used ? s->metal_mps_named : p->metal_command_named;
            native.valid_ticks = 0;
            native.first_tick = native.last_tick = native.timestamp_bits = 0;
            native.timestamp_period = 0;
            native.metal = p->metal;
            native.metal_gpu_start_ns = native.metal_gpu_end_ns = 0;
            if (profile_timestamps_enabled())
                linea_metal_command_times(s->metal_mps_used ? s->metal_mps_command : s->metal_command, &native.metal_gpu_start_ns, &native.metal_gpu_end_ns);
            profile_gpu_record(&native);
        }
        /* Sparse calibration samples avoid per-dispatch host synchronization.
         * Distinct completion workers claim sample indices atomically. */
        if (d->profile.calibrate && (atomic_fetch_add_explicit(&d->profile_completed, 1, memory_order_relaxed) + 1) % 256 == 0)
            profile_calibrate_clock(d);
    }
    free(p); s->profile = NULL;
}

static void discard_metal_recording(struct gpu_submission *s) {
    if (s->metal_lifecycle == metal_classifier_accepted || s->metal_lifecycle == metal_final_accepted ||
            s->metal_lifecycle == metal_committed || s->metal_lifecycle == metal_retirement_indeterminate) abort();
    if (s->metal_classify_fence) s->device->api.DestroyFence(s->device->logical, s->metal_classify_fence, NULL);
    s->metal_classify_fence = VK_NULL_HANDLE;
    s->metal_classify = VK_NULL_HANDLE;
    linea_metal_command_drop(s->metal_command);
    linea_metal_command_drop(s->metal_mps_command);
    s->metal_command = NULL;
    s->metal_mps_command = NULL;
    s->metal_dimensions[0] = 0;
    s->metal_lifecycle = metal_unsubmitted;
}

static void submission_detach(struct gpu_submission *s, int completed, uint64_t measured_end) {
    profile_collect_submission(s, completed);
    struct gpu_device *d = s->device;
    discard_metal_recording(s);
    if (completed && s->kernel && !s->classifier && !d->native_metal) {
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
        struct gpu_submission *saved_left = s->saved_left;
        struct gpu_submission *right_predecessor = s->right_predecessor;
        struct gpu_submission *head = s->credit_head == s ? NULL : s->credit_head;
        free(s->profile);
        free(s->group_result_identities);
        linea_park_destroy(&s->park); free(s);
        linea_gpu_close((unsigned long)(uintptr_t)d);
        /* A credit head has no predecessor or separately retained head. */
        if (head) submission_release(head);
        /* An accepted right predecessor keeps its own completion reference
         * until it has cleared both of its dependency references. */
        if (saved_left) submission_release(saved_left);
        if (right_predecessor) submission_release(right_predecessor);
        s = predecessor;
    }
}

/* Only terminal fence results authorize retirement of Vulkan pins.
 * Retry transient host/device allocation failures without releasing any
 * recording. A persistent indeterminate result has no safe destruction
 * contract; preserve the existing fail-stop invariant in that narrow case. */
static VkResult retire_metal_fence(struct gpu_submission *s, VkFence fence) {
    struct gpu_device *d = s->device;
    VkResult result = VK_NOT_READY;
    for (unsigned attempt = 0; attempt < 3; ++attempt) {
        result = d->api.WaitForFences(d->logical, 1, &fence, VK_TRUE, UINT64_MAX);
        if (result == VK_SUCCESS || result == VK_ERROR_DEVICE_LOST) return result;
        if (result != VK_ERROR_OUT_OF_HOST_MEMORY && result != VK_ERROR_OUT_OF_DEVICE_MEMORY &&
                result != VK_TIMEOUT && result != VK_NOT_READY) break;
    }
    s->metal_lifecycle = metal_retirement_indeterminate;
    abort();
}

/* The final submit failed before Metal was committed. The accepted
 * classifier owns its pins until its fence settles. This runs outside
 * the queue and predecessor locks; rejecting a successor never changes
 * the caller's predecessor ownership. */
static VkResult retire_rejected_metal_classifier(struct gpu_submission *s, VkResult refusal) {
    if (s->metal_lifecycle != metal_classifier_accepted) return refusal;
    VkResult result = retire_metal_fence(s, s->metal_classify_fence);
    s->metal_lifecycle = result == VK_SUCCESS ? metal_retired : metal_lost;
    if (result == VK_ERROR_DEVICE_LOST) {
        device_mark_lost(s->device);
        return result;
    }
    return refusal;
}

/* The classifier fence has completed. Its indirect arguments are a private
 * allocation owned by this submission; the final recording cannot access
 * them until Metal signals the next timeline value. Unlike a public buffer
 * read, there is no competing host access or reservation to serialize. */
static VkResult read_metal_classifier_grid(struct gpu_submission *s, uint32_t *grid) {
    struct gpu_buffer *arguments = s->dispatch_arguments;
    struct gpu_device *d = s->device;
    VkMappedMemoryRange range = cache_range(arguments, sizeof(*grid));
    VkResult result = d->api.InvalidateMappedMemoryRanges(d->logical, 1, &range);
    if (result == VK_SUCCESS) memcpy(grid, arguments->mapped, sizeof(*grid));
    return result;
}

static struct gpu_submission *complete_submission(struct gpu_completion_worker *worker, struct gpu_submission *s, int *retained) {
    struct gpu_device *d = s->device;
    if (s->status == 0 && d->native_metal && s->metal_lifecycle == metal_committed) {
        if (s->profile) s->profile->fence_wait_started_at = profile_clock();
        const int completed = linea_metal_command_wait(s->metal_command);
        s->metal_lifecycle = completed ? metal_retired : metal_lost;
        if (s->profile) {
            s->profile->completed_at = profile_clock();
            s->profile->metal.metal_completed_at = s->profile->completed_at;
        }
        if (!completed) {
            s->status = -EIO;
            device_mark_lost(d);
        }
    }
    if (s->status == 0 && s->recording.fence) {
        if (s->profile) s->profile->fence_wait_started_at = profile_clock();
        int metal_completed = 1;
        VkResult classified = VK_SUCCESS, provider_failure = VK_SUCCESS;
        if (s->metal_lifecycle == metal_final_accepted) {
            /* Never commit an indirect Metal product before its classifier
             * has established a valid argument buffer. The Vulkan final
             * recording waits on Metal's future signal on the device. */
            classified = retire_metal_fence(s, s->metal_classify_fence);
            if (s->profile) s->profile->metal.classifier_ready_at = profile_clock();
            if (classified == VK_SUCCESS) {
                // The optional direct MPS recording may execute only after
                // the classifier's certified nonzero grid is observable.
                // Keep the uncommitted alternative pinned until retirement.
                struct linea_metal_command *active = s->metal_command;
                uint32_t admitted = 0;
                if (s->metal_mps_command) {
                    const unsigned long read_started = s->profile ? profile_clock() : 0;
                    const VkResult read_status = read_metal_classifier_grid(s, &admitted);
                    if (s->profile) s->profile->metal.admission_readback_ns = profile_clock() - read_started;
                    if (read_status == VK_SUCCESS) {
                        s->metal_admission_valid = 1;
                        s->metal_admitted = admitted != 0;
                        if (admitted != 0) {
                            active = s->metal_mps_command;
                            s->metal_mps_used = 1;
                        }
                    } else if (read_status == VK_ERROR_DEVICE_LOST) classified = read_status;
                    else {
                        /* The already accepted final recording still needs
                         * its signal. Retire through the indirect command,
                         * then propagate the forced provider's read error
                         * without publishing the alternative result. */
                        provider_failure = read_status;
                    }
                }
                if (classified == VK_SUCCESS) {
                    if (s->profile) s->profile->metal.commit_at = profile_clock();
                    linea_metal_command_commit(active);
                    if (s->profile) s->profile->metal.commit_returned_at = profile_clock();
                    s->metal_lifecycle = metal_committed;
                    metal_completed = linea_metal_command_wait(active);
                    if (s->profile) s->profile->metal.metal_completed_at = profile_clock();
                }
            }
            if (classified != VK_SUCCESS) {
                s->metal_lifecycle = metal_lost;
                metal_completed = 0;
                device_mark_lost(d);
            }
        }
        VkResult r = s->metal_command ? retire_metal_fence(s, s->recording.fence) :
            d->api.WaitForFences(d->logical, 1, &s->recording.fence, VK_TRUE, UINT64_MAX);
        if (s->metal_command)
            s->metal_lifecycle = r == VK_ERROR_DEVICE_LOST || classified == VK_ERROR_DEVICE_LOST ?
                metal_lost : metal_retired;
        if (s->profile) s->profile->completed_at = profile_clock();
        /* Only completion or device loss permits destruction of resources
         * referenced by submitted commands. Other results leave completion
         * indeterminate: abort the process without clearing in-flight state or
         * freeing queued resources. Retrying or reporting a recoverable error
         * would require a separate proof that commands no longer use them. */
        if (r != VK_SUCCESS && r != VK_ERROR_DEVICE_LOST) abort();
        s->status = r == VK_SUCCESS ? (metal_completed ? (provider_failure == VK_SUCCESS ? 0 : gpu_error(provider_failure)) : -EIO) : gpu_error(r);
        if (r == VK_ERROR_DEVICE_LOST || !metal_completed) device_mark_lost(d);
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
    /* A read-only branch owns its worker and can wait for both inputs,
     * including two retained references to the same producer. */
    struct gpu_submission *inputs[] = {s->saved_left, s->right_predecessor};
    s->saved_left = s->right_predecessor = NULL;
    for (unsigned i = 0; i < 2; ++i) {
        if (!inputs[i]) continue;
        if (s->status == 0) s->status = linea_gpu_wait((uintptr_t)inputs[i]);
        submission_release(inputs[i]);
    }
    if (s->batch) {
        for (unsigned i = 0; i < s->batch->right_count; ++i) {
            struct gpu_submission *dependency = s->batch->retained_rights[i];
            if (dependency && s->status == 0)
                s->status = linea_gpu_wait((uintptr_t)dependency);
        }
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
        *retained = !atomic_load(&d->terminal) && d->idle_worker_count < idle_worker_limit;
        if (*retained) d->idle_workers[d->idle_worker_count++] = worker;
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
    struct gpu_completion_worker *worker = NULL;
    if (d->idle_worker_count) {
        worker = d->idle_workers[--d->idle_worker_count];
    }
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

/* Each independently written buffer has its own generation. A remembered
 * generation cannot authorize a buffer that has since been reused. */
static int submission_matches_result(const struct gpu_submission *s, const struct gpu_buffer *b) {
    if (!b || !b->content_identity) return 0;
    if (s->result_identity == b->content_identity || s->right_result_identity == b->content_identity) return 1;
    for (unsigned i = 0; i < s->group_result_count; ++i)
        if (s->group_result_identities[i] == b->content_identity) return 1;
    return 0;
}

long linea_gpu_submission_retain_output(unsigned long submission, unsigned long buffer) {
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)submission;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)buffer;
    if (!s || !b || s->device != b->device) return -EINVAL;
    struct gpu_device *d = b->device;
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    const int matches = submission_matches_result(s, b);
    if (matches && !b->arena) {
        if (b->references == ULONG_MAX) abort();
        ++b->references;
    }
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    if (!matches) return -EINVAL;
    submission_retain(s);
    return 0;
}

void linea_gpu_submission_drop(unsigned long submission) {
    (void)linea_gpu_wait(submission);
    submission_release((struct gpu_submission *)(uintptr_t)submission);
}

static int buffer_overlap(const struct gpu_buffer *a, const struct gpu_buffer *b) {
    if (a->device != b->device) return 0;
    if (a->device->native_metal ? a->native_buffer != b->native_buffer : a->memory != b->memory) return 0;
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
    if (d->native_metal) {
        int failure;
        p->native_pipeline = linea_metal_pipeline_new(d->metal, image, image_bytes, entry, &failure);
        if (!p->native_pipeline) {
            pipeline_release(d, p);
            if (failure == -ENODEV) return VK_ERROR_FEATURE_NOT_PRESENT;
            return failure == -ENOMEM ? VK_ERROR_OUT_OF_HOST_MEMORY : VK_ERROR_INITIALIZATION_FAILED;
        }
        *out = p;
        return VK_SUCCESS;
    }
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
    VkPushConstantRange push = { .stageFlags = VK_SHADER_STAGE_COMPUTE_BIT, .size = 32 };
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
            if (d->profile_enabled) {
                p->profile_identity = profile_identity();
                uint64_t hash = UINT64_C(14695981039346656037);
                const unsigned char *data = image;
                for (unsigned long i = 0; i < image_bytes; ++i)
                    (void)__builtin_mul_overflow(hash ^ data[i], UINT64_C(1099511628211), &hash);
                p->profile_hash = hash;
            }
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

enum gpu_right_access {
    gpu_right_read,
    gpu_right_write, /* synchronous auxiliary output, as in top-k */
    gpu_right_publish, /* independently retained pending result */
};

struct gpu_kernel_selection {
    const void *image;
    unsigned long bytes, input_bytes, right_bytes, output_bytes;
    int linear_grid, tune_workgroup, direct_f64, output_only, retained_pair;
    enum gpu_right_access right_access;
    uint32_t matrix_minimum;
    int matrix_layout;
    int matrix_accelerated;
    struct linea_gpu_image native_entries;
};

static unsigned long ceil_div(unsigned long count, unsigned long divisor) {
    return count / divisor + (count % divisor != 0);
}

/* The shader flattens this rectangle to unsigned 32-bit indices. Compact
 * the rectangle to limit padding; near the address limit, power-of-two
 * rows divide the largest representable invocation count exactly. */
static int dispatch_grid(unsigned long groups, uint32_t max_x, uint32_t max_y,
                         int linear_grid, uint32_t width, uint32_t *x, uint32_t *y) {
    if (!width) return 0;
    const uint64_t max_groups = (UINT64_C(1) << 32) / width;
    if (groups > max_groups) return 0;
    *y = 1;
    if (groups <= max_x) { *x = (uint32_t)groups; return 1; }
    if (!linear_grid || !max_x) return 0;
    unsigned long rows = ceil_div(groups, max_x);
    unsigned long columns = ceil_div(groups, rows);
    if ((uint64_t)rows * columns > max_groups) {
        unsigned long rounded_rows = 1;
        while (rounded_rows < rows) rounded_rows *= 2;
        rows = rounded_rows;
        columns = ceil_div(groups, rows);
    }
    if (rows > max_y || (uint64_t)rows * columns > max_groups) return 0;
    *x = (uint32_t)columns;
    *y = (uint32_t)rows;
    return 1;
}

struct gpu_launch {
    const char *entry;
    uint32_t x, y, width;
};

static const char *const *workgroup_entries(const char *entry) {
    static const char *const entries[][workgroup_variants] = {
        { "linea_map", "linea_map_32", "linea_map_128" },
        { "linea_map_split", "linea_map_split_32", "linea_map_split_128" },
        { "linea_uniform", "linea_uniform_32", "linea_uniform_128" },
        { "linea_zip", "linea_zip_32", "linea_zip_128" },
        { "linea_zip_rows", "linea_zip_rows_32", "linea_zip_rows_128" },
        { "linea_zip_columns", "linea_zip_columns_32", "linea_zip_columns_128" },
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
    launch->width = width;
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
                          VkDescriptorSet set, const uint32_t *push, uint32_t bytes) {
    d->api.CmdBindPipeline(command, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline->pipeline);
    d->api.CmdBindDescriptorSets(command, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline->layout, 0, 1, &set, 0, NULL);
    d->api.CmdPushConstants(command, pipeline->layout, VK_SHADER_STAGE_COMPUTE_BIT, 0, bytes, push);
}

enum {
    matrix_indirect_words = 7,
    matrix_exact_offset = sizeof(VkDispatchIndirectCommand),
};

struct gpu_classified_grid { uint32_t scan_x, scan_y, tiled_x, tiled_y, tiled_width, left_words, right_words; };

static int matrix_classified_grid(const struct gpu_device *d, const uint32_t push[4], uint32_t minimum,
                                  struct gpu_classified_grid *grid) {
    const uint32_t rows = push[1], inner = push[2], columns = push[3];
    if (!minimum || !rows || !inner || !columns || rows % matrix_tile_width || columns % matrix_tile_width) return 0;
    /* All planes are contiguous. Each tile belongs to one plane because
     * its row count is aligned. Certify every operand in every plane. */
    const uint64_t plane_words = (uint64_t)rows * columns;
    if (!push[0] || push[0] % plane_words) return 0;
    const uint64_t batches = push[0] / plane_words;
    const uint64_t left_words = batches * rows * inner, right_words = batches * inner * columns;
    if (left_words > UINT32_MAX || right_words > UINT32_MAX) return 0;
    grid->left_words = (uint32_t)left_words;
    grid->right_words = (uint32_t)right_words;
    const uint64_t scan = left_words > right_words ? left_words : right_words;
    const uint32_t max_x = d->properties.limits.maxComputeWorkGroupCount[0];
    const uint32_t max_y = d->properties.limits.maxComputeWorkGroupCount[1];
    const uint32_t tile = matrix_tile_extent(d, push);
    grid->tiled_width = tile == matrix_wide_tile_width ? matrix_wide_lanes : gpu_workgroup_width;
    return dispatch_grid(ceil_div(scan, gpu_workgroup_width), max_x, max_y, 1, gpu_workgroup_width, &grid->scan_x, &grid->scan_y) &&
        dispatch_grid(push[0] / (tile * tile), max_x, max_y, 1, grid->tiled_width, &grid->tiled_x, &grid->tiled_y);
}

static void record_matrix_classification(struct gpu_submission *s, VkCommandBuffer command, VkDescriptorSet classifier_set,
                                     const struct gpu_launch *launch, const struct gpu_classified_grid *grid,
                                     struct gpu_pipeline *classifier, struct gpu_buffer *arguments) {
    struct gpu_device *d = s->device;
    VkBuffer buffer = arguments->buffer;
    const uint32_t initial[matrix_indirect_words] = { grid->tiled_x, grid->tiled_y, 1, 0, launch->y, 1, launch->x };
    d->api.CmdUpdateBuffer(command, buffer, 0, sizeof(initial), initial);
    VkMemoryBarrier initialize = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT,
        .dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_INDIRECT_COMMAND_READ_BIT };
    d->api.CmdPipelineBarrier(command, VK_PIPELINE_STAGE_TRANSFER_BIT,
        VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT, 0, 1, &initialize, 0, NULL, 0, NULL);
    const uint32_t scan[4] = { grid->left_words, grid->right_words, 0, 0 };
    bind_dispatch(d, command, classifier, classifier_set, scan, 8);
    profile_dispatch_begin(s, classifier, scan, 8, grid->scan_x, grid->scan_y, gpu_workgroup_width, 0);
    d->api.CmdDispatch(command, grid->scan_x, grid->scan_y, 1);
    profile_dispatch_end(s);
    VkMemoryBarrier classified = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT, .dstAccessMask = VK_ACCESS_INDIRECT_COMMAND_READ_BIT };
    d->api.CmdPipelineBarrier(command, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT,
        0, 1, &classified, 0, NULL, 0, NULL);
}

static void record_matrix_fallback(struct gpu_submission *s, VkCommandBuffer command, VkDescriptorSet matrix_set,
                                   struct gpu_pipeline *ordinary, const uint32_t push[4],
                                   const struct gpu_launch *launch, VkBuffer buffer) {
    struct gpu_device *d = s->device;
    bind_dispatch(d, command, ordinary, matrix_set, push, 16);
    profile_dispatch_begin(s, ordinary, push, 16, launch->x, launch->y, gpu_workgroup_width, 1);
    d->api.CmdDispatchIndirect(command, buffer, matrix_exact_offset);
    profile_dispatch_end(s);
}

static void record_classified_matrix(struct gpu_submission *s, VkCommandBuffer command, VkDescriptorSet classifier_set,
                                     VkDescriptorSet matrix_set, struct gpu_pipeline *ordinary, const uint32_t push[4],
                                     const struct gpu_launch *launch, const struct gpu_classified_grid *grid,
                                     const struct gpu_classified_resources *resources) {
    struct gpu_device *d = s->device;
    VkBuffer buffer = resources->arguments->buffer;
    record_matrix_classification(s, command, classifier_set, launch, grid, resources->classifier, resources->arguments);
    bind_dispatch(d, command, resources->tiled, matrix_set, push, 16);
    profile_dispatch_begin(s, resources->tiled, push, 16, grid->tiled_x, grid->tiled_y, grid->tiled_width, 1);
    d->api.CmdDispatchIndirect(command, buffer, 0);
    profile_dispatch_end(s);
    record_matrix_fallback(s, command, matrix_set, ordinary, push, launch, buffer);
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

static long submission_allocate(struct gpu_device *d) {
    struct gpu_submission *s = calloc(1, sizeof(*s));
    if (!s) return -ENOMEM;
    if ((uintptr_t)s > LONG_MAX) { free(s); return -EOVERFLOW; }
    const int status = linea_park_init(&s->park);
    if (status != 0) { free(s); return -status; }
    s->references = 1;
    s->device = d;
    device_retain(d);
    return (long)(uintptr_t)s;
}

/* A published resident tensor is immutable. Give the caller a second
 * buffer reference and an already settled chain head. No recording,
 * worker, in-flight pin or queue credit exists until a real operation. */
long linea_gpu_ready(unsigned long buffer) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)buffer;
    if (!b) return -EINVAL;
    struct gpu_device *d = b->device;
    const long handle = submission_allocate(d);
    if (handle < 0) return handle;
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)handle;
    s->credit_head = s;
    s->done = 1;
    linea_park_lock(&d->storage_changed);
    long error = atomic_load(&d->terminal) ? -EIO : 0;
    if (!error && b->arena && b->arena->draining) error = -EBUSY;
    if (!error) {
        if (pthread_mutex_lock(&d->references_lock) != 0) abort();
        s->result_identity = buffer_content_identity(d, b);
        if (!s->result_identity || (!b->arena && b->references == ULONG_MAX)) error = -EOVERFLOW;
        else if (!b->arena) ++b->references;
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    }
    linea_park_unlock(&d->storage_changed);
    if (error) { submission_release(s); return error; }
    return handle;
}

static long submission_begin(struct gpu_device *d, struct gpu_submission *predecessor,
                             struct profile_credit_observation *observation) {
    if (predecessor && predecessor->chain_position == ULONG_MAX) return -EOVERFLOW;
    struct gpu_submission *head = predecessor ? predecessor->credit_head : NULL;
    const enum gpu_credit credit = submission_acquire_credit(d, head, observation);
    if (!credit) return -EIO;
    const long handle = submission_allocate(d);
    if (handle < 0) { submission_return_credit(d, head, credit); return handle; }
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)handle;
    if (predecessor) {
        submission_retain(predecessor);
        s->predecessor = predecessor;
        s->chain_position = predecessor->chain_position + 1;
    }
    if (head) submission_retain(head);
    else s->chain_credits = 1;
    s->credit_head = head ? head : s;
    s->credit = credit;

    /* Exclude concurrent preparation as well as queued work from an
     * isolated timing observation. */
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (d->active_submissions == ULONG_MAX) abort();
    ++d->active_submissions;
    if (d->profile_enabled) {
        if (d->active_submissions > d->profile_storage.peak_active_submissions)
            d->profile_storage.peak_active_submissions = d->active_submissions;
        if (d->profile_storage_intervals && d->active_submissions > d->interval_peak_submissions)
            d->interval_peak_submissions = d->active_submissions;
    }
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
                              struct gpu_buffer *c, enum gpu_right_access right_access) {
    struct gpu_device *d = s->device;
    struct gpu_submission *predecessor = s->saved_left ? s->saved_left : s->predecessor;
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
    /* A join reads its saved operand at binding 2. A new read-only
     * branch reads binding 0 instead, leaving 2 for shape metadata. */
    const struct gpu_buffer *saved = predecessor ? c : a;
    int invalid_dependency = 0;
    if (s->batch) {
        for (unsigned i = 0; i < s->batch->right_count; ++i) {
            const struct gpu_submission *dependency = s->batch->retained_rights[i];
            if (dependency && (dependency->device != d ||
                    !submission_matches_result(dependency, s->batch->rights[i]))) {
                invalid_dependency = 1;
                break;
            }
        }
    }
    if (invalid_dependency || (predecessor && !submission_matches_result(predecessor, a)) ||
        (right_predecessor && !submission_matches_result(right_predecessor, saved))) {
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
        linea_park_unlock(&d->storage_changed);
        return -EINVAL;
    }
    const unsigned generations = 1 + (unsigned)(right_access == gpu_right_publish) + s->group_result_count;
    if (generations > 1 && d->next_content_identity > ULONG_MAX - generations) {
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
        linea_park_unlock(&d->storage_changed);
        return -EOVERFLOW;
    }
    s->input = a;
    s->output = b;
    s->right = c;
    /* Reserve a distinct write generation even if queue admission fails. */
    b->content_identity = 0;
    s->result_identity = buffer_content_identity(d, b);
    if (right_access != gpu_right_read) {
        c->content_identity = 0;
        if (right_access == gpu_right_publish)
            s->right_result_identity = buffer_content_identity(d, c);
    }
    if (s->batch && (s->batch->published_rights || s->batch->private_rights)) {
        unsigned index = 0;
        for (unsigned i = 0; i < s->batch->right_count; ++i) {
            const unsigned bit = 1u << i;
            if (!((s->batch->published_rights | s->batch->private_rights) & bit)) continue;
            struct gpu_buffer *result = s->batch->rights[i];
            result->content_identity = 0;
            if (s->batch->published_rights & bit)
                s->group_result_identities[index++] = buffer_content_identity(d, result);
        }
        if (index != s->group_result_count) abort();
    }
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
                               enum gpu_right_access right_access, int retained_pair, struct profile_credit_observation *observation) {
    long reserved = submission_begin(a->device, retained_pair ? NULL : predecessor, observation);
    if (reserved < 0) return reserved;
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)reserved;
    if (retained_pair) {
        submission_retain(predecessor);
        s->saved_left = predecessor;
    }
    if (right_predecessor) {
        submission_retain(right_predecessor);
        s->right_predecessor = right_predecessor;
    }
    long result = submission_attach(s, a, b, c, right_access);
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

/* Compile the optional device program only for an accelerated product.
 * Its lifetime is the resident device's, including all submitted commands. */
static int metal_matrix_available(struct gpu_device *d) {
    if (!d->metal_export || d->metal_disabled) return 0;
    if (pthread_mutex_lock(&d->pipeline_lock) != 0) abort();
    int failure = -ENODEV;
    if (!d->metal_attempted) {
        d->metal = linea_metal_open(d->metal_device_object, d->metal_event_object, &failure);
        d->metal_attempted = d->metal != NULL || failure == -ENODEV;
        if (d->metal && d->metal_mps && !linea_metal_enable_mps(d->metal)) {
            linea_metal_close(d->metal);
            d->metal = NULL;
            failure = -ENODEV;
        }
        if (d->metal && d->profile_enabled) {
            char metal_name[256];
            const uint64_t registry = linea_metal_device_identity(d->metal, metal_name, sizeof(metal_name));
            if (d->profile_identity) profile_device_metal(d->profile_identity, registry, metal_name);
            d->metal_pipeline_identity = profile_identity();
            d->metal_shader_hash = (unsigned long)linea_metal_shader_hash();
        }
    }
    const int available = d->metal ? 1 : (failure == -ENODEV ? 0 : failure);
    if (pthread_mutex_unlock(&d->pipeline_lock) != 0) abort();
    return available;
}

static int metal_matrix_buffers(struct gpu_submission *s) {
    struct gpu_device *d = s->device;
    struct gpu_buffer *buffers[4] = { s->input, s->right, s->output, s->dispatch_arguments };
    VkExportMetalBufferInfoEXT items[4] = {0};
    for (unsigned i = 0; i < 4; ++i) {
        items[i].sType = VK_STRUCTURE_TYPE_EXPORT_METAL_BUFFER_INFO_EXT;
        items[i].memory = buffers[i]->memory;
        items[i].pNext = i == 3 ? NULL : &items[i + 1];
    }
    VkExportMetalObjectsInfoEXT exports = { .sType = VK_STRUCTURE_TYPE_EXPORT_METAL_OBJECTS_INFO_EXT, .pNext = items };
    d->metal_export(d->logical, &exports);
    for (unsigned i = 0; i < 4; ++i) {
        if (!items[i].mtlBuffer) return 0;
        s->metal_buffers[i] = items[i].mtlBuffer;
    }
    return 1;
}

/* Called under queue_lock for interop and pipeline_lock for standalone Metal.
 * Plans are bounded by device cache lifetime;
 * the encoded MPS command retains its own product and matrix views across
 * eviction. The generated indirect command remains the safe alternative. */
static struct gpu_mps_cached_plan *mps_cached_plan(struct gpu_submission *s, const uint32_t dimensions[5], int *failure) {
    *failure = -ENODEV;
    struct gpu_device *d = s->device;
    struct gpu_mps_cached_plan *cached = NULL;
    for (unsigned i = 0; i < matrix_plan_slots; ++i) {
        if (d->mps_plans[i].plan && !memcmp(d->mps_plans[i].dimensions, dimensions, sizeof(s->metal_dimensions))) {
            cached = &d->mps_plans[i];
            break;
        }
    }
    if (s->profile) s->profile->metal.mps_cache_hit = cached != NULL;
    if (!cached) {
        const uint64_t plane = (uint64_t)dimensions[1] * dimensions[3];
        if (!plane || dimensions[0] % plane) return NULL;
        struct linea_metal_mps_plan *plan = linea_metal_mps_plan_new(d->metal,
            (uint32_t)(dimensions[0] / plane), dimensions[1], dimensions[2], dimensions[3], !!(dimensions[4] & 2), dimensions[4] & 1, failure);
        if (!plan) return NULL;
        cached = &d->mps_plans[d->next_mps_plan];
        d->next_mps_plan = (d->next_mps_plan + 1) % matrix_plan_slots;
        linea_metal_mps_plan_drop(cached->plan);
        *cached = (struct gpu_mps_cached_plan){ .plan = plan, .identity = d->profile_enabled ? profile_identity() : 0 };
        memcpy(cached->dimensions, dimensions, sizeof(cached->dimensions));
    }
    return cached;
}

static VkResult prepare_mps_candidate(struct gpu_submission *s, uint64_t wait_value, uint64_t signal_value, const char *label) {
    int failure;
    struct gpu_mps_cached_plan *cached = mps_cached_plan(s, s->metal_dimensions, &failure);
    if (!cached) {
        if (failure == -ENODEV) return VK_ERROR_FEATURE_NOT_PRESENT;
        if (failure == -ENOMEM) return VK_ERROR_OUT_OF_HOST_MEMORY;
        return VK_ERROR_INITIALIZATION_FAILED;
    }
    s->metal_mps_command = linea_metal_mps_prepare_timeline(cached->plan,
        s->metal_buffers[0], s->input->offset, s->metal_buffers[1], s->right->offset,
        s->metal_buffers[2], s->output->offset, wait_value, signal_value, label, &s->metal_mps_named);
    if (!s->metal_mps_command) return VK_ERROR_INITIALIZATION_FAILED;
    s->metal_mps_pipeline = cached->identity;
    return VK_SUCCESS;
}

/* Both queue handoffs are one logical submission. The classifier selects
 * exactly one product, and the final fence protects all buffer pins. */
static VkResult metal_matrix_submit(struct gpu_submission *s) {
    struct gpu_device *d = s->device;
    if (d->metal_value > UINT64_MAX - 2) return VK_ERROR_TOO_MANY_OBJECTS;
    const uint64_t one = d->metal_value + 1, two = one + 1;
    char label[128];
    const char *name = s->profile && profile_labels_enabled() &&
        profile_command_label(s, s->metal_command_identity, label, sizeof(label)) ? label : NULL;
    unsigned long started = s->profile ? profile_clock() : 0;
    s->metal_command = linea_metal_matrix_prepare(d->metal,
        s->metal_buffers[0], s->input->offset, s->metal_buffers[1], s->right->offset,
        s->metal_buffers[2], s->output->offset, s->metal_buffers[3], s->dispatch_arguments->offset,
        s->metal_dimensions, one, two, name, s->profile ? &s->profile->metal_command_named : NULL);
    if (s->profile) s->profile->metal.generated_prepare_ns = profile_clock() - started;
    if (!s->metal_command) return VK_ERROR_OUT_OF_HOST_MEMORY;
    if (d->metal_mps) {
        started = s->profile ? profile_clock() : 0;
        const VkResult prepared = prepare_mps_candidate(s, one, two, name);
        if (s->profile) s->profile->metal.mps_prepare_ns = profile_clock() - started;
        if (prepared != VK_SUCCESS) return prepared;
    }
    s->metal_lifecycle = metal_prepared;
    VkTimelineSemaphoreSubmitInfo first_values = { .sType = VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO,
        .signalSemaphoreValueCount = 1, .pSignalSemaphoreValues = &one };
    VkSubmitInfo first = { .sType = VK_STRUCTURE_TYPE_SUBMIT_INFO, .pNext = &first_values,
        .commandBufferCount = 1, .pCommandBuffers = &s->metal_classify,
        .signalSemaphoreCount = 1, .pSignalSemaphores = &d->metal_semaphore };
    started = s->profile ? profile_clock() : 0;
    VkResult r = d->api.QueueSubmit(d->queue, 1, &first, s->metal_classify_fence);
    if (s->profile) s->profile->metal.classifier_submit_ns = profile_clock() - started;
    if (r != VK_SUCCESS) {
        linea_metal_command_drop(s->metal_command);
        s->metal_command = NULL;
        s->metal_lifecycle = metal_unsubmitted;
        return r;
    }
    s->metal_lifecycle = metal_classifier_accepted;
    d->metal_value = one;
    VkPipelineStageFlags stage = VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    VkTimelineSemaphoreSubmitInfo last_values = { .sType = VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO,
        .waitSemaphoreValueCount = 1, .pWaitSemaphoreValues = &two };
    VkSubmitInfo last = { .sType = VK_STRUCTURE_TYPE_SUBMIT_INFO, .pNext = &last_values,
        .waitSemaphoreCount = 1, .pWaitSemaphores = &d->metal_semaphore, .pWaitDstStageMask = &stage,
        .commandBufferCount = 1, .pCommandBuffers = &s->recording.command };
    started = s->profile ? profile_clock() : 0;
    r = d->api.QueueSubmit(d->queue, 1, &last, s->recording.fence);
    if (s->profile) s->profile->metal.final_submit_ns = profile_clock() - started;
    if (r == VK_SUCCESS) {
        s->metal_lifecycle = metal_final_accepted;
        d->metal_value = two;
    }
    /* The completion worker commits Metal only after classifier success.
     * If the second submission is refused, retire the classifier outside
     * the submission locks before returning the failure. */
    return r;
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
        if (s->profile) s->profile->queue_entered_at = profile_clock();
        if (pthread_mutex_lock(&d->queue_lock) != 0) abort();
        if (s->profile) s->profile->queue_locked_at = profile_clock();
        if (atomic_load(&d->terminal)) r = VK_ERROR_DEVICE_LOST;
        else if (d->native_metal) {
            if (s->profile) s->profile->metal.commit_at = profile_clock();
            linea_metal_command_commit(s->metal_command);
            if (s->profile) s->profile->metal.commit_returned_at = profile_clock();
            s->metal_lifecycle = metal_committed;
        } else r = s->metal_dimensions[0] ? metal_matrix_submit(s) :
            d->api.QueueSubmit(d->queue, 1, &submit, s->recording.fence);
        if (s->profile && r == VK_SUCCESS) s->profile->accepted_at = profile_clock();
        if (r == VK_ERROR_DEVICE_LOST) device_mark_lost(d);
        if (pthread_mutex_unlock(&d->queue_lock) != 0) abort();
    }
    if (follows_pending) {
        /* No successor becomes visible until its fence has been accepted by
         * the queue. On failure the predecessor remains owned by the caller. */
        if (r == VK_SUCCESS) predecessor->successor = s;
        linea_park_unlock(&predecessor->park);
        if (r == VK_SUCCESS) return (long)(uintptr_t)s;
    }
    if (r != VK_SUCCESS) {
        r = retire_rejected_metal_classifier(s, r);
        /* No command owns these buffers. Retire the reservation before
         * returning the failure so the caller can immediately reuse them.
         * Waiting for a worker here could block on an uncompleted input. */
        if (!follows_pending) {
            linea_park_lock(&worker->park);
            worker->stopping = 1;
            linea_unpark(&worker->park);
            linea_park_unlock(&worker->park);
        }
        s->references = 1;
        submission_detach(s, 0, 0);
        submission_release(s);
        return gpu_error(r);
    }
    linea_park_lock(&worker->park);
    worker->job = s;
    linea_unpark(&worker->park);
    linea_park_unlock(&worker->park);
    return (long)(uintptr_t)s;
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

struct gpu_native_entry {
    const void *source;
    unsigned long bytes;
    uint32_t bindings;
};

/* Each entry is a bounded byte record, matching gpu/metal_image.zig:
 * name length, source length, native resource indices + 1, name, source.
 * Validate the record and all indices before using the translated image. */
static int native_entry(struct linea_gpu_image image, const char *entry, struct gpu_native_entry *out) {
    if (!image.image) return 0;
    const unsigned char *at = image.image;
    unsigned long remaining = image.bytes;
    const size_t length = strlen(entry);
    while (remaining >= 12) {
        uint32_t header[3];
        memcpy(header, at, sizeof(header));
        at += sizeof(header);
        remaining -= sizeof(header);
        const uint32_t name_bytes = header[0], source_bytes = header[1], bindings = header[2];
        if (!name_bytes || name_bytes > remaining || !source_bytes || source_bytes > remaining - name_bytes) return 0;
        if (length == name_bytes && !memcmp(at, entry, length)) {
            if (!(bindings & 0xff00) || !(bindings >> 24)) return 0;
            uint32_t occupied = 0;
            for (unsigned i = 0; i < 4; ++i) {
                unsigned index = (bindings >> (8 * i)) & 255;
                if (!index) continue;
                if (index > 31 || (occupied & (1u << (index - 1)))) return 0;
                occupied |= 1u << (index - 1);
            }
            *out = (struct gpu_native_entry){ at + name_bytes, source_bytes, bindings };
            return 1;
        }
        at += (unsigned long)name_bytes + source_bytes;
        remaining -= (unsigned long)name_bytes + source_bytes;
    }
    return 0;
}

/* Qualified alternate translations share the strict callback contract.
 * Missing alternate entries retain the portable software implementation. */
static int native_arithmetic_entry(struct gpu_device *d, struct linea_gpu_image image,
        const char *entry, struct gpu_native_entry *out) {
    if (d->native_guarded) {
        char name[128];
        int length = snprintf(name, sizeof(name), "guarded:%s", entry);
        if (length > 0 && (size_t)length < sizeof(name) && native_entry(image, name, out)) return 1;
    }
    return native_entry(image, entry, out);
}

/* Pipeline preparation has not submitted device work. A declined alternate
 * can safely retry the software image before any resource is encoded. */
static VkResult acquire_native_arithmetic_pipeline(struct gpu_device *d, struct linea_gpu_image image,
        const char *entry, struct gpu_native_entry *selected, struct gpu_pipeline **out) {
    VkResult result = acquire_pipeline(d, selected->source, selected->bytes, entry, out);
    if (result == VK_ERROR_FEATURE_NOT_PRESENT && d->native_guarded) {
        struct gpu_native_entry software;
        if (native_entry(image, entry, &software) && software.source != selected->source) {
            *selected = software;
            result = acquire_pipeline(d, selected->source, selected->bytes, entry, out);
        }
    }
    return result;
}

static uint32_t native_bindings(struct gpu_device *d, const struct gpu_native_entry *entry,
        struct gpu_buffer *const buffers[3], struct linea_metal_binding bindings[3]) {
    uint32_t count = 0;
    for (unsigned i = 0; i < 3; ++i) {
        const unsigned index = (entry->bindings >> (8 * i)) & 255;
        if (index) bindings[count++] = (struct linea_metal_binding){
            buffers[i]->native_buffer, buffers[i]->offset, storage_extent(d, buffers[i]->bytes), index - 1
        };
    }
    return count;
}

/* The ordinary and accelerated providers use the same private argument
 * layout and integer admission shader. Native Metal puts classification,
 * the conditional SIMD product and the conditional strict fallback in
 * ordered encoders of one command buffer. No host decision splits the
 * dependency chain. */
static void *native_matrix_pipeline(struct gpu_device *d, int *failure) {
    *failure = -ENODEV;
    if (d->metal_disabled) return NULL;
    if (pthread_mutex_lock(&d->pipeline_lock) != 0) abort();
    if (!d->metal_attempted) {
        d->native_matrix_pipeline = linea_metal_matrix_pipeline(d->metal, failure);
        d->metal_attempted = d->native_matrix_pipeline != NULL || *failure == -ENODEV;
        if (d->native_matrix_pipeline && d->profile_enabled) {
            d->metal_pipeline_identity = profile_identity();
            d->metal_shader_hash = (unsigned long)linea_metal_shader_hash();
        }
    }
    void *pipeline = d->native_matrix_pipeline;
    if (pthread_mutex_unlock(&d->pipeline_lock) != 0) abort();
    return pipeline;
}

/* Medium contractions also amortize classification and bounded zero padding.
 * The same work threshold applies to the original and the padded geometry. */
static uint64_t native_matrix_minimum_work(const struct gpu_device *d) {
    return UINT64_C(1) << (d->metal_mps ? 23 : 25);
}

static int native_accelerated_geometry(const struct gpu_device *d, const uint32_t push[4]) {
    /* MPS has its own matrix layout. Keep generated Metal's complete 64
     * tiles separate from the independently qualified 32-aligned MPS path. */
    const uint32_t alignment = d->metal_mps ? 32 : 64;
    return push[0] && push[1] && push[2] && push[3] &&
        !(push[1] % alignment) && !(push[2] % 32) && !(push[3] % alignment) &&
        push[2] <= (1u << 20) && (uint64_t)push[0] * push[2] >= native_matrix_minimum_work(d);
}

static int prepare_native_accelerated(struct gpu_submission *s, struct gpu_kernel_selection kernel,
        const struct gpu_native_entry *ordinary, const uint32_t *push, uint32_t push_bytes,
        const struct gpu_launch *launch, const char *label) {
    struct gpu_device *d = s->device;
    if (!kernel.matrix_accelerated || push_bytes != 16 || !native_accelerated_geometry(d, push)) return 0;
    if (kernel.input_bytes != 4 || kernel.right_bytes != 4 || kernel.output_bytes != 4) return 0;
    struct gpu_native_entry classifier;
    if (!native_entry(kernel.native_entries, "linea_matmul_classify_accelerated", &classifier)) return d->requested_matrix_provider == 1 ? -ENODEV : 0;
    struct gpu_classified_grid grid;
    if (!matrix_classified_grid(d, push, 1, &grid)) return 0;
    const unsigned long classifier_started = s->profile ? profile_clock() : 0;
    int failure;
    void *pipeline = d->metal_mps ? NULL : native_matrix_pipeline(d, &failure);
    if (!d->metal_mps && !pipeline) return failure == -ENODEV ? 0 : failure;
    VkResult acquired = VK_ERROR_FEATURE_NOT_PRESENT;
    uint32_t classifier_elements_per_thread = 1;
    struct gpu_native_entry packed;
    uint32_t packed_x, packed_y;
    const unsigned long scan_words = grid.left_words > grid.right_words ? grid.left_words : grid.right_words;
    if (!(s->input->offset % 16) && !(s->right->offset % 16) &&
            native_entry(kernel.native_entries, "packed:linea_matmul_classify_accelerated", &packed) &&
            dispatch_grid(ceil_div(scan_words, 4 * gpu_workgroup_width),
                d->properties.limits.maxComputeWorkGroupCount[0], d->properties.limits.maxComputeWorkGroupCount[1],
                1, gpu_workgroup_width, &packed_x, &packed_y)) {
        acquired = acquire_pipeline(d, packed.source, packed.bytes, "linea_matmul_classify_accelerated", &s->classifier);
        if (acquired == VK_SUCCESS) {
            classifier = packed;
            classifier_elements_per_thread = 4;
            grid.scan_x = packed_x;
            grid.scan_y = packed_y;
        }
    }
    if (acquired == VK_ERROR_FEATURE_NOT_PRESENT)
        acquired = acquire_pipeline(d, classifier.source, classifier.bytes, "linea_matmul_classify_accelerated", &s->classifier);
    if (acquired != VK_SUCCESS)
        return acquired == VK_ERROR_FEATURE_NOT_PRESENT && d->requested_matrix_provider != 1 ? 0 : (int)gpu_error(acquired);
    failure = -ENOMEM;
    if (s->profile) s->profile->metal.classifier_resources_ns = profile_clock() - classifier_started;
    const unsigned long alloc_started = s->profile ? profile_clock() : 0;
    long arguments = buffer_new_with_usage((uintptr_t)d, matrix_indirect_words * sizeof(uint32_t),
        ULONG_MAX, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT, -ENOMEM, NULL);
    if (s->profile) s->profile->metal.indirect_alloc_ns = profile_clock() - alloc_started;
    if (arguments < 0) { failure = (int)arguments; goto reject; }
    s->dispatch_arguments = (struct gpu_buffer *)(uintptr_t)arguments;
    /* MPS is encoded provisionally, without an indirect tile grid. The
     * classifier needs only a nonzero admission word in that case. */
    const uint32_t tiled_x = d->metal_mps ? 1 : push[0] / (64 * 64);
    const uint32_t initial[matrix_indirect_words] = { tiled_x, 1, 1, 0, launch->y, 1, launch->x };
    if (linea_gpu_buffer_write((unsigned long)arguments, initial, sizeof(initial)) != 0) { failure = -EIO; goto reject; }
    const uint32_t scan[4] = {grid.left_words, grid.right_words, 0, 0};
    const uint32_t dimensions[5] = {push[0], push[1], push[2], push[3], (uint32_t)kernel.matrix_layout};
    struct gpu_buffer *classifier_buffers[] = {s->input, s->dispatch_arguments, s->right};
    struct gpu_buffer *product_buffers[] = {s->input, s->output, s->right};
    struct linea_metal_binding bindings[3][3];
    const struct gpu_native_entry hardware = { .bindings = 0x04030201 };
    const uint32_t counts[] = {
        native_bindings(d, &classifier, classifier_buffers, bindings[0]),
        native_bindings(d, &hardware, product_buffers, bindings[1]),
        native_bindings(d, ordinary, product_buffers, bindings[2]),
    };
    struct linea_metal_dispatch commands[3] = {
        {.pipeline = s->classifier->native_pipeline, .bindings = bindings[0], .binding_count = counts[0],
         .push = scan, .push_bytes = 8, .push_index = (classifier.bindings >> 24) - 1,
         .groups = {grid.scan_x, grid.scan_y, 1}, .width = gpu_workgroup_width},
        {.pipeline = pipeline, .bindings = bindings[1], .binding_count = counts[1],
         .push = dimensions, .push_bytes = sizeof(dimensions), .push_index = 3,
         .groups = {tiled_x, 1, 1}, .width = 128,
         .indirect_buffer = s->dispatch_arguments->native_buffer},
        {.pipeline = s->kernel->native_pipeline, .bindings = bindings[2], .binding_count = counts[2],
         .push = push, .push_bytes = push_bytes, .push_index = (ordinary->bindings >> 24) - 1,
         .groups = {launch->x, launch->y, 1}, .width = launch->width,
         .indirect_buffer = s->dispatch_arguments->native_buffer, .indirect_offset = matrix_exact_offset},
    };
    const char *entries[] = { "linea_matmul_classify_accelerated", "linea_metal_matrix_product", launch->entry };
    char names[3][192];
    if (label) for (unsigned i = 0; i < 3; ++i) {
        const int length = snprintf(names[i], sizeof(names[i]), "%s:Compute Command %u %s", label, i, entries[i]);
        if (length >= 0 && (size_t)length < sizeof(names[i])) commands[i].label = names[i];
    }
    /* MPS can write a provisional product before the classifier outcome is
     * observed. The strict indirect dispatch overwrites it on rejection.
     * The shared command and submission pins prevent early observation. */
    if (d->metal_mps) {
        if (pthread_mutex_lock(&d->pipeline_lock) != 0) abort();
        const unsigned long started = s->profile ? profile_clock() : 0;
        struct gpu_mps_cached_plan *cached = mps_cached_plan(s, dimensions, &failure);
        if (cached) {
            failure = -EIO;
            s->metal_command = linea_metal_mps_classified_prepare(cached->plan,
                s->input->native_buffer, s->input->offset, s->right->native_buffer, s->right->offset,
                s->output->native_buffer, s->output->offset, &commands[0], &commands[2], label);
            if (s->metal_command) {
                s->metal_mps_used = 1;
                s->metal_mps_pipeline = cached->identity;
            }
        }
        if (s->profile) s->profile->metal.mps_prepare_ns = profile_clock() - started;
        if (pthread_mutex_unlock(&d->pipeline_lock) != 0) abort();
    }
    if (d->metal_mps && !s->metal_command) goto reject;
    if (!s->metal_command) {
        const unsigned long started = s->profile ? profile_clock() : 0;
        s->metal_command = linea_metal_batch_prepare(d->metal, commands, 3, label);
        if (s->profile) s->profile->metal.generated_prepare_ns = profile_clock() - started;
    }
    if (!s->metal_command) { failure = -EIO; goto reject; }
    if (s->profile) {
        const struct gpu_pipeline observed = {
            .entry = s->metal_mps_used ? "linea_mps_matrix_product" : entries[1],
            .profile_identity = s->metal_mps_used ? s->metal_mps_pipeline : d->metal_pipeline_identity,
            .profile_hash = s->metal_mps_used ? 0 : d->metal_shader_hash,
        };
        profile_dispatch_begin(s, s->classifier, scan, 8, grid.scan_x, grid.scan_y, gpu_workgroup_width, 0);
        s->profile->stages[s->profile->count - 1].classifier_elements_per_thread = classifier_elements_per_thread;
        profile_dispatch_begin(s, &observed, dimensions, 16, s->metal_mps_used ? 0 : tiled_x,
            s->metal_mps_used ? 0 : 1, s->metal_mps_used ? 0 : 128, !s->metal_mps_used);
        s->profile->stages[s->profile->count - 1].metal_right_transposed = !!(kernel.matrix_layout & 1);
        s->profile->stages[s->profile->count - 1].metal_left_transposed = !!(kernel.matrix_layout & 2);
        profile_dispatch_begin(s, s->kernel, push, push_bytes, launch->x, launch->y, launch->width, 1);
    }
    return 1;
reject:
    discard_classified_resources(s);
    return failure == -ENODEV && d->requested_matrix_provider != 1 ? 0 : failure;
}

/* Native commands share the existing reservation, buffer pins, bounded
 * pipeline cache and completion-worker handoff. Commit in queue order, so
 * dependent commands require no host wait between dispatches. */
static long native_dispatch_selected(struct gpu_buffer *a, struct gpu_buffer *b, struct gpu_buffer *c,
        struct gpu_kernel_selection kernel, struct gpu_native_entry selected, const char *entry,
        const uint32_t *push, uint32_t push_bytes, unsigned long groups, uint32_t grid_rows,
        struct gpu_submission *predecessor, struct gpu_submission *right_predecessor) {
    struct gpu_device *d = a->device;
    struct gpu_launch launch;
    if (!dispatch_launch(d, entry, groups, grid_rows, kernel.linear_grid, gpu_workgroup_width, &launch)) return -EOVERFLOW;
    const struct profile_source source = d->profile_enabled ? profile_source_capture() : (struct profile_source){0};
    const unsigned long queued = d->profile_enabled ? profile_clock() : 0;
    struct profile_credit_observation credit = {0};
    long handle = submission_reserve(a, b, c, predecessor, right_predecessor, kernel.right_access, kernel.retained_pair, d->profile_enabled ? &credit : NULL);
    if (handle < 0) return handle;
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)handle;
    profile_prepare_submission(s, source, queued, &credit);
    if (!groups && !predecessor && !right_predecessor) {
        submission_detach(s, 0, 0);
        s->done = 1;
        return handle;
    }
    long error = -ENOMEM;
    if (groups) {
        if (s->profile) {
            s->profile->recording_started_at = profile_clock();
            s->recording.profile_identity = profile_identity();
        }
        VkResult result = acquire_native_arithmetic_pipeline(d, kernel.native_entries, entry, &selected, &s->kernel);
        if (result != VK_SUCCESS) { error = gpu_error(result); goto reject; }
        struct gpu_buffer *buffers[] = {a, b, c};
        struct linea_metal_binding bindings[3];
        uint32_t binding_count = native_bindings(d, &selected, buffers, bindings);
        const uint32_t grid[] = {launch.x, launch.y, 1};
        char name[128];
        const char *label = NULL;
        if (s->profile && profile_command_label(s, s->recording.profile_identity, name, sizeof(name))) {
            label = name;
            s->profile->command_named = 1;
        }
        const int accelerated = prepare_native_accelerated(s, kernel, &selected, push, push_bytes, &launch, label);
        if (accelerated < 0) { error = accelerated; goto reject; }
        if (!accelerated) {
            const unsigned long preparing = s->profile ? profile_clock() : 0;
            s->metal_command = linea_metal_dispatch_prepare(d->metal, s->kernel->native_pipeline,
                bindings, binding_count, push, push_bytes, (selected.bindings >> 24) - 1, grid, launch.width, label);
            if (s->profile) s->profile->metal.generated_prepare_ns += profile_clock() - preparing;
            if (!s->metal_command) goto reject;
            profile_dispatch_begin(s, s->kernel, push, push_bytes, launch.x, launch.y, launch.width, 0);
        }
        if (s->profile) s->profile->recorded_at = profile_clock();
    }
    int follows = submission_follow_pending(s);
    if (follows < 0) { error = follows; goto reject; }
    struct gpu_completion_worker *worker = NULL;
    if (!follows) {
        int status = acquire_completion_worker(d, &worker);
        if (status) { error = -status; goto reject; }
    }
    return submission_enqueue(s, worker, follows, groups != 0);
reject:
    submission_detach(s, 0, 0);
    submission_release(s);
    return error;
}

static long native_dispatch(struct gpu_buffer *a, struct gpu_buffer *b, struct gpu_buffer *c,
        struct gpu_kernel_selection kernel, const char *entry, const uint32_t *push, uint32_t push_bytes,
        unsigned long groups, uint32_t grid_rows, struct gpu_submission *predecessor, struct gpu_submission *right_predecessor) {
    struct gpu_native_entry selected;
    // Two 32-lane SIMD groups per workgroup. Limit the flattened launch
    // to one grid row and the contraction to the accelerated envelope.
    if (kernel.matrix_accelerated && kernel.matrix_layout == 1 && a->device->native_guarded &&
        !a->device->metal_disabled && push_bytes == 16 && push[1] == 1 &&
        push[2] >= 32 && push[2] <= (1u << 20) && push[0] && push[0] <= UINT32_MAX / 32 &&
        native_entry(kernel.native_entries, "linea_matmul_rows", &selected)) {
        const long result = native_dispatch_selected(a, b, c, kernel, selected, "linea_matmul_rows", push, push_bytes,
            ceil_div(push[0], 2), 0, predecessor, right_predecessor);
        if (result != -ENODEV) return result;
    }
    if (!native_arithmetic_entry(a->device, kernel.native_entries, entry, &selected)) return -ENODEV;
    return native_dispatch_selected(a, b, c, kernel, selected, entry, push, push_bytes, groups, grid_rows, predecessor, right_predecessor);
}

/* The specialized operation consumes a retained producer, using the same
 * asynchronous reservation, pipeline cache, pins and completion as a map. */
int linea_gpu_row_softmax_available(unsigned long input, unsigned long width) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    if (!a || !a->device->native_metal || !a->device->native_guarded || !width || width > 256 ||
        !a->bytes || a->bytes % (4 * width) || a->bytes / 4 > UINT32_MAX) return 0;
    const unsigned long rows = a->bytes / (4 * width);
    return ceil_div(rows, 2) <= a->device->properties.limits.maxComputeWorkGroupCount[0];
}


static long gpu_dispatch(unsigned long input, unsigned long right, unsigned long output,
                         struct gpu_kernel_selection kernel, const char *entry,
                         const uint32_t *push_words, uint32_t push_bytes, unsigned long groups,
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
    if (right_predecessor && right_predecessor->device != d) return -EINVAL;
    /* A saved result may feed a later stage of the same chain. A stage at
     * the same position or later cannot settle ahead of the left handoff. */
    if (kernel.retained_pair && (!predecessor || !right_predecessor || kernel.right_access != gpu_right_read)) return -EINVAL;
    if (!kernel.retained_pair && predecessor && right_predecessor && right_predecessor->credit_head == predecessor->credit_head &&
        right_predecessor->chain_position >= predecessor->chain_position) return -EINVAL;
    if (kernel.right_access != gpu_right_read &&
        ((right_predecessor && (predecessor || kernel.right_access != gpu_right_publish)) ||
         a == c || buffer_overlap(a, c))) return -EINVAL;
    if (b->device != d || c->device != d ||
        (!kernel.output_only && (buffer_overlap(a, b) || buffer_overlap(c, b))) ||
        a->offset % kernel.input_bytes || b->offset % kernel.output_bytes || c->offset % kernel.right_bytes ||
        !kernel.image || kernel.bytes < 20) return -EINVAL;
    if (d->native_metal)
        return native_dispatch(a, b, c, kernel, entry, push_words, push_bytes, groups, grid_rows, predecessor, right_predecessor);
    if (kernel.bytes % 4 || (uintptr_t)kernel.image % 4) return -EINVAL;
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
    const struct profile_source trace_source = d->profile_enabled ? profile_source_capture() : (struct profile_source){0};
    const unsigned long trace_queued = d->profile_enabled ? profile_clock() : 0;
    struct gpu_classified_grid classified_grid;
    int classified = matrix_classified_grid(d, push_words, kernel.matrix_minimum, &classified_grid);
    struct profile_credit_observation credit = {0};
    long reserved = submission_reserve(a, b, c, predecessor, right_predecessor, kernel.right_access, kernel.retained_pair,
        d->profile_enabled ? &credit : NULL);
    if (reserved < 0) return reserved;
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)reserved;
    profile_prepare_submission(s, trace_source, trace_queued, &credit);
    struct gpu_buffer *buffers[3] = { a, b, c };
    int status;
    if (!groups && !predecessor && !right_predecessor) { submission_detach(s, 0, 0); s->done = 1; return (long)(uintptr_t)s; }
    long error = -EIO;
    VkResult r;
    struct gpu_completion_worker *worker = NULL;
#define GPU_CHECK(expr) do { r = (expr); if (r != VK_SUCCESS) { if (r == VK_ERROR_DEVICE_LOST) device_mark_lost(d); error = gpu_error(r); goto fail; } } while (0)
    int native = kernel.matrix_accelerated && classified && groups && push_bytes == 16 &&
        push_words[1] % 64 == 0 && push_words[2] % 32 == 0 && push_words[3] % 64 == 0 &&
        push_words[2] <= (1u << 20) && (uint64_t)push_words[0] * push_words[2] >= (UINT64_C(1) << 27);
    if (native) native = metal_matrix_available(d);
    if (native < 0) {
        submission_detach(s, 0, 0);
        submission_release(s);
        return native;
    }
    if (native) {
        memcpy(s->metal_dimensions, push_words, 4 * sizeof(uint32_t));
        s->metal_dimensions[4] = (uint32_t)kernel.matrix_layout;
        if (s->profile) s->metal_command_identity = profile_identity();
        classified_grid.tiled_x = push_words[0] / (64 * 64);
        classified_grid.tiled_y = 1;
        classified_grid.tiled_width = 128;
    }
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
    classified = native || (can_classify && matrix_plan_begin(s, push_words, kernel.matrix_minimum, kernel.image, kernel.bytes, kernel.matrix_layout));
prepare:
    if (classified) {
        GPU_CHECK(acquire_pipeline(d, kernel.image, kernel.bytes, native ? "linea_matmul_classify_accelerated" : "linea_matmul_classify", &s->classifier));
        if (!native) GPU_CHECK(acquire_pipeline(d, kernel.image, kernel.bytes, matrix_tiled_entry(d, push_words, kernel.matrix_layout), &s->tiled));
        const unsigned long indirect_started = native && s->profile ? profile_clock() : 0;
        linea_park_lock(&d->storage_changed);
        long scratch = atomic_load(&d->terminal) ? -EIO : buffer_new_with_usage((uintptr_t)d, matrix_indirect_words * sizeof(uint32_t),
            ULONG_MAX, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT | VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT, -ENOMEM, NULL);
        linea_park_unlock(&d->storage_changed);
        if (scratch < 0) { error = scratch; goto fail; }
        s->dispatch_arguments = (struct gpu_buffer *)(uintptr_t)scratch;
        if (native) {
            if (s->profile) s->profile->metal.indirect_alloc_ns = profile_clock() - indirect_started;
            const unsigned long export_started = s->profile ? profile_clock() : 0;
            if (!metal_matrix_buffers(s)) goto fail;
            if (s->profile) s->profile->metal.buffer_export_ns = profile_clock() - export_started;
        }
    }
    GPU_CHECK(acquire_recording(s));
    const VkDescriptorSet *sets = s->recording.sets;
    VkCommandBuffer command = s->recording.command;
    const VkCommandBuffer final = command;
    if (native) {
        const unsigned long resource_started = s->profile ? profile_clock() : 0;
        VkCommandBufferAllocateInfo allocation = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
            .commandPool = s->recording.commands, .level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 1 };
        VkCommandBuffer classifier_command;
        GPU_CHECK(d->api.AllocateCommandBuffers(d->logical, &allocation, &classifier_command));
        s->metal_classify = classifier_command;
        VkFenceCreateInfo fence = { .sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
        VkFence classifier_fence;
        GPU_CHECK(d->api.CreateFence(d->logical, &fence, NULL, &classifier_fence));
        s->metal_classify_fence = classifier_fence;
        if (s->profile) s->profile->metal.classifier_resources_ns = profile_clock() - resource_started;
        command = s->recording.command = s->metal_classify;
    }
    VkCommandBufferBeginInfo begin = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
        .flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT };
    profile_record_prepare(s);
    GPU_CHECK(d->api.BeginCommandBuffer(command, &begin));
    profile_record_begin(s);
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
    if (native) {
        record_matrix_classification(s, command, sets[1], launch, &classified_grid, s->classifier, s->dispatch_arguments);
        if (d->metal_mps) record_host_reads(d, command, 1);
        GPU_CHECK(d->api.EndCommandBuffer(command));
        command = s->recording.command = final;
        if (s->profile) {
            s->recording.profile_identity = profile_identity();
            s->profile->command_named = profile_name_submission(s);
        }
        GPU_CHECK(d->api.BeginCommandBuffer(command, &begin));
        record_matrix_fallback(s, command, sets[0], s->kernel, push_words, launch, s->dispatch_arguments->buffer);
    } else if (classified) {
        const struct gpu_classified_resources resources = { s->classifier, s->tiled, s->dispatch_arguments };
        record_classified_matrix(s, command, sets[1], sets[0], s->kernel, push_words, launch, &classified_grid, &resources);
    } else {
        bind_dispatch(d, command, s->kernel, sets[0], push_words, push_bytes);
        profile_dispatch_begin(s, s->kernel, push_words, push_bytes, launch->x, launch->y, launch->width, 0);
        d->api.CmdDispatch(command, launch->x, launch->y, 1);
        profile_dispatch_end(s);
    }
    record_host_reads(d, command, s->matrix_inspect || (s->profile && s->classifier && (native || profile_classifier_enabled())));
    GPU_CHECK(d->api.EndCommandBuffer(command));
    if (s->profile) s->profile->recorded_at = profile_clock();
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
    /* Back off the failed optional plan even when the caller must observe
     * the error. A matrix provider can retry only on a capability refusal.
     * Workgroup tuning has its own ordinary pipeline already prepared. */
    execution_finish_preparation(s, 0);
    if ((classified || ordinary || native) && !atomic_load(&d->terminal) &&
            (error == -ENODEV || (ordinary && !classified && !native))) {
        native = 0;
        discard_metal_recording(s);
        classified = 0;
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
                       unsigned long count, struct gpu_submission *predecessor, int retained) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    if (count > UINT32_MAX || count > a->bytes / kernel.input_bytes || count > b->bytes / kernel.output_bytes) return -EINVAL;
    const uint32_t push[4] = { (uint32_t)count, 0, 0, 0 };
    return gpu_dispatch(input, input, output, kernel, "linea_map", push, 4,
                        ceil_div(count, gpu_workgroup_width), 0, retained ? NULL : predecessor, retained ? predecessor : NULL);
}

long linea_gpu_submit(unsigned long input, unsigned long output, const void *image,
                      unsigned long image_bytes, unsigned long count) {
    return submit_map(input, output, (struct gpu_kernel_selection){ .image = image, .bytes = image_bytes,
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4 }, count, NULL, 0);
}

long linea_gpu_buffer_sized_like(unsigned long input, unsigned long bytes) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)input;
    return b->arena ? linea_gpu_arena_buffer_new((unsigned long)(uintptr_t)b->arena, bytes) :
        linea_gpu_buffer_new((unsigned long)(uintptr_t)b->device, bytes);
}

/* The caller must fully overwrite an idle allocation before any read.
 * Metadata always lives outside the caller's arena and retires on its
 * submission's last pin, exactly like a private tensor result. */
static long private_result_buffer(struct gpu_device *d, unsigned long bytes) {
    linea_park_lock(&d->storage_changed);
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (atomic_load(&d->terminal)) {
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
        linea_park_unlock(&d->storage_changed);
        return -EIO;
    }
    struct gpu_buffer *cached = NULL;
    for (unsigned n = d->idle_count; n; --n) {
        if (d->idle_results[n - 1]->bytes != bytes) continue;
        cached = d->idle_results[n - 1];
        memmove(d->idle_results + n - 1, d->idle_results + n, (d->idle_count - n) * sizeof(cached));
        --d->idle_count;
        d->idle_bytes -= cached->allocated;
        cached->references = 1;
        profile_buffer_live(d, cached, 1);
        cached->content_identity = 0;
        break;
    }
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    long result;
    if (cached) {
        device_retain(d);
        result = (long)(uintptr_t)cached;
    } else {
        /* Preserve other sizes on a miss. Retry once only if reclaiming
         * idle allocations can actually relieve memory pressure. */
        result = buffer_new_with_usage((uintptr_t)d, bytes, ULONG_MAX, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, -ENOMEM, NULL);
        if (result == -ENOMEM && drain_results(d) && !atomic_load(&d->terminal))
            result = buffer_new_with_usage((uintptr_t)d, bytes, ULONG_MAX, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, -ENOMEM, NULL);
        if (result > 0) ((struct gpu_buffer *)(uintptr_t)result)->reusable_result = 1;
    }
    linea_park_unlock(&d->storage_changed);
    return result;
}

/* The tensor job keeps this storage private until a successful submission
 * has written the entire result. Previous contents need no initialization. */
long linea_gpu_result_buffer_sized_like(unsigned long input, unsigned long bytes) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)input;
    if (b->arena) return linea_gpu_buffer_sized_like(input, bytes);
    return private_result_buffer(b->device, bytes);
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

enum { allow_uniform_zip = 1u << 4, allow_split_map = 1u << 5,
       allow_uniform_pair_zip = 1u << 6, allow_uniform_triple_zip = 1u << 7, allow_scan_words = 1u << 8 };

static long kernel_image(struct gpu_device *d, unsigned long handle, unsigned allowed_kinds,
                         struct gpu_kernel_selection *selected) {
    const struct linea_gpu_kernel *kernel = (const struct linea_gpu_kernel *)(uintptr_t)handle;
    const unsigned long profiles = LINEA_GPU_KERNEL_VARIANTS | LINEA_GPU_KERNEL_FMA_VARIANTS |
        LINEA_GPU_KERNEL_CLASSIFIED_MATRIX;
    const unsigned long classification = LINEA_GPU_KERNEL_VARIANTS | LINEA_GPU_KERNEL_CLASSIFIED_MATRIX;
    const unsigned long wide_profiles = LINEA_GPU_KERNEL_F64 | LINEA_GPU_KERNEL_I64;
    const unsigned long flags = kernel->kind & UINT32_MAX;
    const unsigned long wide = flags & wide_profiles;
    const int typed = !!(flags & LINEA_GPU_KERNEL_BINDING_WIDTHS);
    const int converts = !!(flags & LINEA_GPU_KERNEL_MIXED_CONVERSION);
    const int direct_f64 = !!(flags & LINEA_GPU_KERNEL_F64_DIRECT);
    const unsigned long kind = flags & ~(profiles | LINEA_GPU_KERNEL_LINEAR_GRID | wide_profiles |
        LINEA_GPU_KERNEL_BINDING_WIDTHS | LINEA_GPU_KERNEL_MIXED_CONVERSION |
        LINEA_GPU_KERNEL_WORKGROUP_VARIANTS | LINEA_GPU_KERNEL_F64_DIRECT | LINEA_GPU_KERNEL_METAL_ENTRIES);
    if (kind == 2 && (flags & LINEA_GPU_KERNEL_WORKGROUP_VARIANTS)) return -EINVAL;
    const uint32_t payload = (uint32_t)(kernel->kind >> 32);
    const uint32_t minimum = typed ? 0 : payload;
    if (minimum && (kind != 2 || (flags & classification) != classification ||
        !(flags & LINEA_GPU_KERNEL_LINEAR_GRID) || minimum > UINT32_C(0x7fffffff))) return -EINVAL;
    if (kind == LINEA_GPU_KERNEL_ZIP_UNIFORM || kind == LINEA_GPU_KERNEL_ZIP_UNIFORM_PAIR || kind == LINEA_GPU_KERNEL_ZIP_UNIFORM_TRIPLE) {
        const unsigned allowed = kind == LINEA_GPU_KERNEL_ZIP_UNIFORM ? allow_uniform_zip :
            kind == LINEA_GPU_KERNEL_ZIP_UNIFORM_PAIR ? allow_uniform_pair_zip : allow_uniform_triple_zip;
        if (!(allowed_kinds & allowed) || wide || typed || (flags & LINEA_GPU_KERNEL_CLASSIFIED_MATRIX)) return -EINVAL;
    } else if (kind == LINEA_GPU_KERNEL_SCAN_WORDS) {
        if (!(allowed_kinds & allow_scan_words) || wide || typed || (flags & profiles)) return -EINVAL;
    } else if (kind == LINEA_GPU_KERNEL_MAP_SPLIT) {
        if (!(allowed_kinds & allow_split_map) || wide || !typed || (flags & LINEA_GPU_KERNEL_CLASSIFIED_MATRIX)) return -EINVAL;
    } else if (kind > LINEA_GPU_KERNEL_ZIP_WORDS || !(allowed_kinds & (1u << kind))) return -EINVAL;
    if (wide && (wide == wide_profiles ||
        ((wide == LINEA_GPU_KERNEL_F64 || !typed) && (flags & profiles)) ||
        (!typed && kind == LINEA_GPU_KERNEL_ZIP_WORDS)))
        return -EINVAL;
    if ((converts && !typed) || ((converts || direct_f64) && wide != LINEA_GPU_KERNEL_F64)) return -EINVAL;
    unsigned long input_bytes = wide ? 8 : 4, right_bytes = input_bytes, output_bytes = input_bytes;
    if (typed) {
        if ((kind != 0 && kind != 1 && kind != 2 && kind != LINEA_GPU_KERNEL_ZIP_WORDS && kind != LINEA_GPU_KERNEL_MAP_SPLIT) || payload >> 24 || (flags & LINEA_GPU_KERNEL_CLASSIFIED_MATRIX))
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
        else if (d->float_mode >= f32_guarded && variants->guarded.image) {
            image = variants->guarded;
            /* The classifier proves that the separate rounded products
             * and sums can use the native arithmetic. It needs no FMA. */
            matrix_minimum = minimum;
        }
        if (d->f32_fma && (flags & LINEA_GPU_KERNEL_FMA_VARIANTS)) {
            const struct linea_gpu_kernel_fma_variants *fma = (const struct linea_gpu_kernel_fma_variants *)kernel;
            if (d->float_mode == f32_native && fma->native_fma.image) {
                image = fma->native_fma;
                matrix_minimum = 0;
            }
            else if (d->float_mode == f32_guarded && fma->guarded_fma.image) {
                image = fma->guarded_fma;
                matrix_minimum = minimum;
            }
        }
    }
    struct linea_gpu_image native_entries = {0};
    if (flags & LINEA_GPU_KERNEL_METAL_ENTRIES) {
        if (wide) return -EINVAL;
        const struct linea_gpu_kernel_metal_entries *native = (const struct linea_gpu_kernel_metal_entries *)kernel;
        native_entries = native->metal;
    }
    if (d->native_metal && !native_entries.image) return -ENODEV;
    *selected = (struct gpu_kernel_selection){ .image = image.image, .bytes = image.bytes,
        .input_bytes = input_bytes, .right_bytes = right_bytes, .output_bytes = output_bytes,
        .direct_f64 = direct_f64,
        .linear_grid = !!(flags & LINEA_GPU_KERNEL_LINEAR_GRID),
        .tune_workgroup = !!(flags & LINEA_GPU_KERNEL_WORKGROUP_VARIANTS), .matrix_minimum = matrix_minimum,
        .native_entries = native_entries };
    return unavailable ? -ENODEV : 0;
}

long linea_gpu_map(unsigned long input, unsigned long output, unsigned long kernel, unsigned long count) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    long status = kernel_image(a->device, kernel, 1u << 0, &image);
    if (status < 0) return status;
    return submit_map(input, output, image, count, NULL, 0);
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
                           unsigned long count, unsigned long uniform_bits, int pair, struct gpu_submission *predecessor, int retained) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    if (count > UINT32_MAX || (!pair && image.right_bytes == 4 && uniform_bits > UINT32_MAX) ||
        count > a->bytes / image.input_bytes || count > b->bytes / image.output_bytes) return -EINVAL;
    uint32_t push[4] = {0};
    uint32_t push_bytes;
    if (pair) {
        push[0] = (uint32_t)count;
        push[1] = (uint32_t)uniform_bits;
        push[2] = (uint32_t)(uniform_bits >> 32);
        push_bytes = 16;
    } else {
        push_bytes = push_scalar_bits(push, count, uniform_bits, image.right_bytes, image.direct_f64);
    }
    return gpu_dispatch(input, input, output, image, "linea_uniform", push, push_bytes,
                        ceil_div(count, gpu_workgroup_width), 0, retained ? NULL : predecessor, retained ? predecessor : NULL);
}

long linea_gpu_map_uniform(unsigned long input, unsigned long output, unsigned long kernel,
                           unsigned long count, unsigned long uniform_bits) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    long status = kernel_image(a->device, kernel, 1u << 1, &image);
    if (status < 0) return status;
    return submit_uniform(input, output, image, count, uniform_bits, 0, NULL, 0);
}

static long map_dependency(unsigned long predecessor, unsigned long input, unsigned long output,
                         unsigned long kernel, unsigned long count, unsigned long uniform_count,
                         unsigned long uniform_bits, int retained) {
    if (!predecessor || uniform_count > 2) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_kernel_selection image;
    const unsigned allowed = uniform_count == 2 ? allow_uniform_zip : 1u << uniform_count;
    long result = kernel_image(a->device, kernel, allowed, &image);
    if (result < 0) return result;
    result = uniform_count ? submit_uniform(input, output, image, count, uniform_bits, uniform_count == 2, prior, retained) :
        submit_map(input, output, image, count, prior, retained);
    if (result >= 0) submission_release(prior);
    return result;
}

long linea_gpu_map_after(unsigned long predecessor, unsigned long input, unsigned long output,
                         unsigned long kernel, unsigned long count, unsigned long uniform_count,
                         unsigned long uniform_bits) {
    return map_dependency(predecessor, input, output, kernel, count, uniform_count, uniform_bits, 0);
}

long linea_gpu_map_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                         unsigned long kernel, unsigned long count, unsigned long uniform_count,
                         unsigned long uniform_bits) {
    return map_dependency(predecessor, input, output, kernel, count, uniform_count, uniform_bits, 1);
}

/* The retained producer supplies binding 0; bindings 1 and 2 are distinct
 * outputs. On success the caller's producer reference is consumed. */
/* A peak leaf uses the same NaN selection and binary32 magnitude as
 * the historical ordered clipping fold. Packed partials retain the original
 * first NaN word, so the finishing command does not pin the dense input. */
static const char *const gradient_peak_entries[] = {
    "linea_gradient_peak_partials", "linea_gradient_peak_finish"
};

static int gradient_peak_geometry(struct gpu_device *d, unsigned long count, unsigned long columns) {
    return d->native_metal && count >= 16384 && count <= UINT32_MAX - 4095 &&
        columns == (count % 256 == 0 ? 256u : 1u) &&
        ceil_div(count, 4096) <= d->properties.limits.maxComputeWorkGroupCount[0];
}

int linea_gpu_gradient_peak_available(unsigned long input, unsigned long count, unsigned long columns) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    if (!a || !gradient_peak_geometry(a->device, count, columns) ||
            a->bytes != count * 4 || a->offset % 4) return 0;
    for (unsigned i = 0; i < sizeof gradient_peak_entries / sizeof *gradient_peak_entries; ++i) {
        struct gpu_pipeline *pipeline = NULL;
        if (acquire_pipeline(a->device, linea_metal_gradient_peak_source,
                sizeof(linea_metal_gradient_peak_source) - 1, gradient_peak_entries[i], &pipeline) != VK_SUCCESS) return 0;
        pipeline_release(a->device, pipeline);
    }
    return 1;
}

long linea_gpu_gradient_peak_retained(unsigned long predecessor, unsigned long input, unsigned long output,
        unsigned long count, unsigned long columns, unsigned long stage) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    if (!a || !b || !prior || stage > 1 || a->device != b->device || prior->device != a->device ||
            a->offset % 4 || b->offset % 4 || buffer_overlap(a, b)) return -EINVAL;
    if (!gradient_peak_geometry(a->device, count, columns)) return -ENODEV;
    const unsigned long groups = ceil_div(count, 4096), packed = groups * 16;
    if (a->bytes != (stage ? packed : count * 4) || b->bytes != (stage ? 4 : packed)) return -EINVAL;
    if ((stage ? a->offset : b->offset) % 16) return -ENODEV;
    const uint32_t push[] = {(uint32_t)count, (uint32_t)columns, (uint32_t)(count / columns), (uint32_t)groups};
    const struct gpu_kernel_selection kernel = {.input_bytes = 4, .output_bytes = 4, .right_bytes = 4};
    const struct gpu_native_entry entry = {linea_metal_gradient_peak_source,
        sizeof(linea_metal_gradient_peak_source) - 1, UINT32_C(0x03000201)};
    /* Partial reduction retains the source without taking its advancement
     * right. Finish advances only the unique packed-result chain. */
    long result = native_dispatch_selected(a, b, a, kernel, entry, gradient_peak_entries[stage],
        push, sizeof push, stage ? 1 : groups, 0, stage ? prior : NULL, stage ? NULL : prior);
    if (result >= 0) submission_release(prior);
    return result;
}

static int finite_pair_geometry(struct gpu_buffer *a, struct gpu_buffer *b,
        unsigned long count, unsigned long lanes) {
    return a && b && a->device == b->device && a->device->native_metal &&
        count && count <= UINT32_MAX - 4096 && (lanes == 1 || lanes == 64) &&
        a->bytes == count * 4 && b->bytes == count * 4 &&
        !(a->offset % 4) && !(b->offset % 4);
}

static int finite_pair_available(unsigned long left, unsigned long right,
        unsigned long count, unsigned long lanes, int accumulate) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)left;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)right;
    if (!finite_pair_geometry(a, b, count, lanes)) return 0;
    struct gpu_pipeline *pipeline = NULL;
    const char *source = accumulate ? linea_metal_finite_accumulate_source : linea_metal_finite_pair_source;
    const size_t bytes = accumulate ? sizeof(linea_metal_finite_accumulate_source) - 1 : sizeof(linea_metal_finite_pair_source) - 1;
    const char *name = accumulate ? "linea_finite_accumulate" : "linea_finite_pair";
    if (acquire_pipeline(a->device, source, bytes, name, &pipeline) != VK_SUCCESS) return 0;
    pipeline_release(a->device, pipeline);
    return 1;
}

static long finite_pair_retained(unsigned long predecessor, unsigned long right_predecessor,
        unsigned long input, unsigned long right, unsigned long output,
        unsigned long count, unsigned long lanes, int accumulate) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)right;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    struct gpu_submission *saved = (struct gpu_submission *)(uintptr_t)right_predecessor;
    if (!a || !b || !c || !prior || !saved || a->device != b->device ||
            a->device != c->device || prior->device != a->device || saved->device != a->device ||
            b->bytes != (accumulate ? 4 : lanes * 4) || b->offset % 4 || buffer_overlap(a, b) || buffer_overlap(c, b)) return -EINVAL;
    if (!finite_pair_geometry(a, c, count, lanes)) return -ENODEV;
    const uint32_t push[] = {(uint32_t)count, (uint32_t)lanes, a == c};
    const struct gpu_kernel_selection kernel = {.input_bytes = 4, .output_bytes = 4, .right_bytes = 4, .retained_pair = 1};
    const struct gpu_native_entry entry = {
        accumulate ? linea_metal_finite_accumulate_source : linea_metal_finite_pair_source,
        accumulate ? sizeof(linea_metal_finite_accumulate_source) - 1 : sizeof(linea_metal_finite_pair_source) - 1,
        UINT32_C(0x04030201)};
    long result = native_dispatch_selected(a, b, c, kernel, entry,
        accumulate ? "linea_finite_accumulate" : "linea_finite_pair",
        push, sizeof push, lanes, 0, prior, saved);
    if (result >= 0) {
        submission_release(prior);
        submission_release(saved);
    }
    return result;
}

int linea_gpu_finite_pair_available(unsigned long left, unsigned long right,
        unsigned long count, unsigned long lanes) {
    return finite_pair_available(left, right, count, lanes, 0);
}

int linea_gpu_finite_accumulate_available(unsigned long left, unsigned long right,
        unsigned long count, unsigned long lanes) {
    return finite_pair_available(left, right, count, lanes, 1);
}

long linea_gpu_finite_pair_retained(unsigned long predecessor, unsigned long right_predecessor,
        unsigned long input, unsigned long right, unsigned long output,
        unsigned long count, unsigned long lanes) {
    return finite_pair_retained(predecessor, right_predecessor, input, right, output, count, lanes, 0);
}

long linea_gpu_finite_accumulate_retained(unsigned long predecessor, unsigned long right_predecessor,
        unsigned long input, unsigned long right, unsigned long output,
        unsigned long count, unsigned long lanes) {
    return finite_pair_retained(predecessor, right_predecessor, input, right, output, count, lanes, 1);
}

/* A group is a bounded set of independent read-only pairs writing the
 * same monotone flag. Every source generation is retained and checked in
 * the ordinary attachment path. No host waits are needed before encoding;
 * the completion worker observes all producers after the shared command
 * reaches a terminal state. */
enum { finite_group_limit = LINEA_GPU_PIPELINE_BATCH_LIMIT / 2 };

long linea_gpu_finite_accumulate_group(unsigned long flag, unsigned long descriptors_at, unsigned long pairs) {
    struct gpu_buffer *output = (struct gpu_buffer *)(uintptr_t)flag;
    if (!output || !descriptors_at || !pairs || pairs > finite_group_limit ||
            output->bytes != 4 || output->offset % 4) return -EINVAL;
    const uint64_t *descriptors = (const uint64_t *)(uintptr_t)descriptors_at;
    struct gpu_device *d = output->device;
    struct gpu_buffer *buffers[finite_group_limit][2];
    struct gpu_submission *producers[finite_group_limit][2];
    uint32_t pushes[finite_group_limit][3];
    for (unsigned i = 0; i < pairs; ++i) {
        const uint64_t *pair = descriptors + i * 6;
        for (unsigned j = 0; j < 2; ++j) {
            producers[i][j] = (struct gpu_submission *)(uintptr_t)pair[j];
            buffers[i][j] = (struct gpu_buffer *)(uintptr_t)pair[j + 2];
            if (!producers[i][j] || !buffers[i][j] || producers[i][j]->device != d ||
                    buffers[i][j]->device != d || buffer_overlap(buffers[i][j], output)) return -EINVAL;
        }
        if (!finite_pair_geometry(buffers[i][0], buffers[i][1], pair[4], pair[5])) return -ENODEV;
        pushes[i][0] = (uint32_t)pair[4];
        pushes[i][1] = (uint32_t)pair[5];
        pushes[i][2] = buffers[i][0] == buffers[i][1];
    }
    const struct profile_source source = d->profile_enabled ? profile_source_capture() : (struct profile_source){0};
    const unsigned long queued = d->profile_enabled ? profile_clock() : 0;
    struct profile_credit_observation credit = {0};
    long reserved = submission_begin(d, NULL, d->profile_enabled ? &credit : NULL);
    if (reserved < 0) return reserved;
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)reserved;
    s->batch = calloc(1, sizeof(*s->batch));
    if (!s->batch) { submission_discard_unattached(s); return -ENOMEM; }
    s->batch->count = (unsigned)pairs;
    submission_retain(producers[0][0]);
    submission_retain(producers[0][1]);
    s->saved_left = producers[0][0];
    s->right_predecessor = producers[0][1];
    for (unsigned i = 1; i < pairs; ++i) {
        for (unsigned j = 0; j < 2; ++j) {
            const unsigned slot = s->batch->right_count++;
            s->batch->rights[slot] = buffers[i][j];
            submission_retain(producers[i][j]);
            s->batch->retained_rights[slot] = producers[i][j];
        }
    }
    long error = submission_attach(s, buffers[0][0], output, buffers[0][1], gpu_right_read);
    if (error < 0) { submission_discard_unattached(s); return error; }
    profile_prepare_submission(s, source, queued, &credit);
    if (s->profile) {
        s->profile->recording_started_at = profile_clock();
        s->recording.profile_identity = profile_identity();
    }
    const struct gpu_native_entry entry = {linea_metal_finite_accumulate_source,
        sizeof(linea_metal_finite_accumulate_source) - 1, UINT32_C(0x04030201)};
    struct linea_metal_dispatch commands[finite_group_limit] = {0};
    struct linea_metal_binding bindings[finite_group_limit][3];
    for (unsigned i = 0; i < pairs; ++i) {
        VkResult result = acquire_pipeline(d, entry.source, entry.bytes, "linea_finite_accumulate", &s->batch->pipelines[i]);
        if (result != VK_SUCCESS) { error = gpu_error(result); goto reject; }
        struct gpu_buffer *operands[] = {buffers[i][0], output, buffers[i][1]};
        commands[i] = (struct linea_metal_dispatch){
            .pipeline = s->batch->pipelines[i]->native_pipeline,
            .bindings = bindings[i], .binding_count = native_bindings(d, &entry, operands, bindings[i]),
            .push = pushes[i], .push_bytes = sizeof pushes[i], .push_index = 3,
            .groups = {pushes[i][1], 1, 1}, .width = gpu_workgroup_width,
        };
        profile_dispatch_begin(s, s->batch->pipelines[i], pushes[i], sizeof pushes[i], pushes[i][1], 1, gpu_workgroup_width, 0);
    }
    char name[128];
    const char *label = NULL;
    if (s->profile && profile_command_label(s, s->recording.profile_identity, name, sizeof(name))) {
        label = name;
        s->profile->command_named = 1;
    }
    const unsigned long preparing = s->profile ? profile_clock() : 0;
    s->metal_command = linea_metal_batch_prepare(d->metal, commands, (uint32_t)pairs, label);
    if (s->profile) {
        s->profile->metal.generated_prepare_ns = profile_clock() - preparing;
        s->profile->recorded_at = profile_clock();
    }
    if (!s->metal_command) { error = -ENOMEM; goto reject; }
    struct gpu_completion_worker *worker = NULL;
    const int status = acquire_completion_worker(d, &worker);
    if (status) { error = -status; goto reject; }
    const long result = submission_enqueue(s, worker, 0, 1);
    if (result >= 0) {
        for (unsigned i = 0; i < pairs; ++i)
            for (unsigned j = 0; j < 2; ++j) submission_release(producers[i][j]);
    }
    return result;
reject:
    submission_detach(s, 0, 0);
    submission_release(s);
    return error;
}

static long native_row_softmax_retained(unsigned long predecessor, unsigned long mask_predecessor,
        unsigned long input, unsigned long mask, unsigned long output, unsigned long kernel, unsigned long width,
        const char *entry, uint32_t push_bytes, unsigned long explicit_mask) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)mask;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    struct gpu_submission *saved = (struct gpu_submission *)(uintptr_t)mask_predecessor;
    if (!a || !b || !c || !prior || !saved || !kernel || explicit_mask > 1 || a->device != b->device || a->device != c->device ||
        a->device != prior->device || a->device != saved->device || a->bytes != b->bytes || a->bytes != c->bytes ||
        a->offset % 4 || b->offset % 4 || c->offset % 4 || buffer_overlap(a, b) || buffer_overlap(c, b)) return -EINVAL;
    if (!linea_gpu_row_softmax_available(input, width)) return -ENODEV;
    struct gpu_kernel_selection image;
    long status = kernel_image(a->device, kernel, allow_uniform_zip, &image);
    if (status < 0) return status;
    struct gpu_native_entry selected;
    if (!native_entry(image.native_entries, entry, &selected)) return -ENODEV;
    image.retained_pair = 1;
    const uint32_t rows = (uint32_t)(a->bytes / (4 * width));
    const uint32_t push[] = {rows, (uint32_t)width, (uint32_t)explicit_mask, 0};
    long result = native_dispatch_selected(a, b, c, image, selected, entry, push,
        push_bytes, ceil_div(rows, 2), 0, prior, saved);
    if (result >= 0) {
        submission_release(prior);
        submission_release(saved);
    }
    return result;
}

long linea_gpu_row_softmax_retained(unsigned long predecessor, unsigned long mask_predecessor,
        unsigned long input, unsigned long mask, unsigned long output, unsigned long kernel, unsigned long width, unsigned long explicit_mask) {
    return native_row_softmax_retained(predecessor, mask_predecessor, input, mask, output, kernel, width,
        "linea_row_softmax", 3 * sizeof(uint32_t), explicit_mask);
}

long linea_gpu_row_softmax_adjoint_retained(unsigned long predecessor, unsigned long probability_predecessor,
        unsigned long input, unsigned long probability, unsigned long output, unsigned long kernel, unsigned long width) {
    return native_row_softmax_retained(predecessor, probability_predecessor, input, probability, output, kernel, width,
        "linea_softmax_adjoint", 4 * sizeof(uint32_t), 0);
}

/* Fused row normalization uses the translated inverse callback's private
 * native entries, with a software row fallback inside the shader. The
 * backward reduction writes a checked packed correction and row scale;
 * the apply stage reads the separate saved inverse. */
static const char *const row_layer_norm_entries[] = {
    "linea_layer_norm_forward", "linea_layer_norm_backward", "linea_layer_norm_apply"
};

static int row_layer_norm_geometry(struct gpu_device *d, unsigned long rows, unsigned long width) {
    return d->native_metal && d->native_guarded && rows && width && width <= 1024 &&
        rows <= UINT32_MAX / (width + 1) && ceil_div(rows, 2) <= d->properties.limits.maxComputeWorkGroupCount[0];
}

int linea_gpu_row_layer_norm_available(unsigned long input, unsigned long kernel, unsigned long rows,
        unsigned long width, unsigned long epsilon) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    if (!a || !kernel || epsilon < UINT32_C(0x2b800000) || epsilon > UINT32_C(0x53800000) ||
            !row_layer_norm_geometry(a->device, rows, width) || a->bytes != rows * width * 4) return 0;
    struct gpu_kernel_selection image;
    if (kernel_image(a->device, kernel, allow_uniform_zip, &image) < 0) return 0;
    for (unsigned i = 0; i < sizeof row_layer_norm_entries / sizeof *row_layer_norm_entries; ++i) {
        struct gpu_native_entry entry;
        struct gpu_pipeline *pipeline = NULL;
        if (!native_entry(image.native_entries, row_layer_norm_entries[i], &entry) ||
                acquire_pipeline(a->device, entry.source, entry.bytes, row_layer_norm_entries[i], &pipeline) != VK_SUCCESS) return 0;
        pipeline_release(a->device, pipeline);
    }
    return 1;
}

long linea_gpu_row_layer_norm_retained(unsigned long predecessor, unsigned long right_predecessor,
        unsigned long input, unsigned long right, unsigned long output, unsigned long kernel,
        unsigned long rows, unsigned long width, unsigned long scalar, unsigned long stage) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)right;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    struct gpu_submission *saved = (struct gpu_submission *)(uintptr_t)right_predecessor;
    if (!a || !b || !c || !prior || !kernel || stage >= sizeof row_layer_norm_entries / sizeof *row_layer_norm_entries ||
            a->device != b->device || a->device != c->device || prior->device != a->device ||
            (stage == 0 ? saved != NULL : !saved || saved->device != a->device) || scalar > UINT32_MAX ||
            a->offset % 4 || b->offset % 4 || c->offset % 4 || buffer_overlap(a, b) || buffer_overlap(c, b) ||
            (stage == 0 && buffer_overlap(a, c))) return -EINVAL;
    if (!row_layer_norm_geometry(a->device, rows, width)) return -ENODEV;
    const unsigned long dense = rows * width * 4, stats = rows * 4, packed = dense + stats;
    if (a->bytes != (stage == 2 ? packed : dense) || b->bytes != (stage == 1 ? packed : dense) ||
            c->bytes != (stage == 1 ? dense : stats)) return -EINVAL;
    if (stage == 0 && (scalar < UINT32_C(0x2b800000) || scalar > UINT32_C(0x53800000))) return -ENODEV;
    struct gpu_kernel_selection image;
    long status = kernel_image(a->device, kernel, allow_uniform_zip, &image);
    if (status < 0) return status;
    struct gpu_native_entry selected;
    const char *entry = row_layer_norm_entries[stage];
    if (!native_entry(image.native_entries, entry, &selected)) return -ENODEV;
    image.right_access = stage == 0 ? gpu_right_publish : gpu_right_read;
    image.retained_pair = stage != 0;
    const uint32_t push[] = {(uint32_t)rows, (uint32_t)width, (uint32_t)scalar, 0};
    /* Forward publishes two outputs from a saved source. Like the generic
     * retained split map, it has its own credit and observes binding zero
     * through right_predecessor, without taking the source's advance right. */
    long result = native_dispatch_selected(a, b, c, image, selected, entry, push, sizeof push, ceil_div(rows, stage == 0 ? gpu_workgroup_width : 2), 0,
        stage == 0 ? NULL : prior, stage == 0 ? prior : saved);
    if (result >= 0) {
        submission_release(prior);
        if (saved) submission_release(saved);
    }
    return result;
}

long linea_gpu_map_split_retained(unsigned long predecessor, unsigned long input,
                                  unsigned long output, unsigned long second,
                                  unsigned long kernel, unsigned long count) {
    if (!predecessor || !input || !output || !second || !kernel) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)second;
    if (prior->device != a->device || b->device != a->device || c->device != a->device)
        return -EINVAL;
    struct gpu_kernel_selection image;
    long status = kernel_image(a->device, kernel, allow_split_map, &image);
    if (status < 0) return status;
    if (image.input_bytes != 4 || image.output_bytes != 4 || image.right_bytes != 4 ||
        count > UINT32_MAX || count > a->bytes / 4 || count > b->bytes / 4 ||
        count > c->bytes / 4) return -EINVAL;
    image.right_access = gpu_right_publish;
    const uint32_t push = (uint32_t)count;
    struct gpu_native_entry semantic;
    const int native_gelu = a->device->native_metal &&
        native_entry(image.native_entries, "linea_gelu_pair", &semantic);
    long result = gpu_dispatch(input, second, output, image,
        native_gelu ? "linea_gelu_pair" : "linea_map_split", &push, 4,
        ceil_div(count, gpu_workgroup_width), 0, NULL, prior);
    if (native_gelu && result == -ENODEV)
        result = gpu_dispatch(input, second, output, image, "linea_map_split", &push, 4,
            ceil_div(count, gpu_workgroup_width), 0, NULL, prior);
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

/* Return the three trailing zero-padding extents packed in bytes. Only
 * native Metal has a measured benefit here. Keep the added work bounded
 * and check all shader index and allocation limits before allocating. */
long linea_gpu_matrix_padding(unsigned long buffer, unsigned long kernel,
        unsigned long batches, unsigned long rows, unsigned long inner, unsigned long columns) {
    if (!buffer || !kernel || !batches || !rows || !inner || !columns ||
        rows > UINT32_MAX - 63u || inner > (1u << 20) || columns > UINT32_MAX - 63u) return 0;
    struct gpu_buffer *source = (struct gpu_buffer *)(uintptr_t)buffer;
    /* Explicit arena budgets describe the unpadded logical operation. */
    if (source->arena) return 0;
    struct gpu_device *d = source->device;
    if (!d->native_metal || d->metal_disabled || atomic_load(&d->terminal)) return 0;
    /* A fully 32-aligned MPS contraction needs no materialized padding.
     * Keep the existing 64-aligned padding rule for all other geometries. */
    if (d->metal_mps && !(rows % 32) && !(inner % 32) && !(columns % 32)) return 0;
    const unsigned long m = (rows + 63) & ~63ul, k = (inner + 31) & ~31ul, n = (columns + 63) & ~63ul;
    if (m == rows && k == inner && n == columns) return 0;
    struct gpu_matrix_geometry geometry;
    if (!matrix_geometry(m, k, n, &geometry)) return 0;
    const unsigned long limit = d->properties.limits.maxStorageBufferRange / 4;
    if (batches > limit / geometry.left || batches > limit / geometry.right ||
        batches > limit / geometry.result) return 0;
    const uint64_t original_work = (uint64_t)batches * rows * inner * columns;
    const uint32_t push[4] = { (uint32_t)(batches * geometry.result), (uint32_t)m, (uint32_t)k, (uint32_t)n };
    if (original_work < native_matrix_minimum_work(d) ||
        (uint64_t)push[0] * push[2] > 2 * original_work || !native_accelerated_geometry(d, push)) return 0;
    struct gpu_kernel_selection image;
    struct gpu_native_entry classifier;
    struct gpu_classified_grid grid;
    int failure;
    if (kernel_image(d, kernel, 1u << 2, &image) < 0 || image.input_bytes != 4 ||
        image.right_bytes != 4 || image.output_bytes != 4 ||
        !native_entry(image.native_entries, "linea_matmul_classify_accelerated", &classifier) ||
        !matrix_classified_grid(d, push, 1, &grid)) return 0;
    if (!d->metal_mps && !native_matrix_pipeline(d, &failure)) return failure == -ENODEV ? 0 : failure;
    return (long)(((m - rows) << 16) | ((k - inner) << 8) | (n - columns));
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
    if (!pipeline || !step->push[1] || !step->push[3]) return (struct gpu_matrix_contents){0};
    return (struct gpu_matrix_contents){
        .key = matrix_key(pipeline, step->push, step->image.matrix_minimum),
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
                classifier_costs[recording] = matrix_cold_classifiers(d, step->image.image, step->image.bytes, step->push, step->image.matrix_layout);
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
            profile_buffer_live(d, candidate, 1);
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
    if (usage == VK_BUFFER_USAGE_STORAGE_BUFFER_BIT) drain_results(d);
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

static VkResult record_native_batch(struct gpu_submission *s, const struct gpu_pipeline_recording *plan) {
    struct gpu_device *d = s->device;
    struct gpu_map_batch *batch = s->batch;
    struct linea_metal_dispatch commands[LINEA_GPU_PIPELINE_BATCH_LIMIT] = {0};
    struct linea_metal_binding bindings[LINEA_GPU_PIPELINE_BATCH_LIMIT][3];
    char label[128], encoder_labels[LINEA_GPU_PIPELINE_BATCH_LIMIT][192];
    const char *name = NULL;
    if (s->profile) {
        s->profile->recording_started_at = profile_clock();
        s->recording.profile_identity = profile_identity();
        if (profile_command_label(s, s->recording.profile_identity, label, sizeof(label))) {
            name = label;
            s->profile->command_named = 1;
        }
    }
    struct gpu_buffer *input = s->input;
    for (unsigned i = 0; i < batch->count; ++i) {
        const struct gpu_pipeline_step *stage = &plan->steps[i];
        const struct gpu_launch *launch = &stage->launch;
        struct gpu_native_entry entry;
        if (!native_arithmetic_entry(d, stage->image.native_entries, launch->entry, &entry)) return VK_ERROR_FEATURE_NOT_PRESENT;
        VkResult result = acquire_native_arithmetic_pipeline(d, stage->image.native_entries, launch->entry, &entry, &batch->pipelines[i]);
        if (result != VK_SUCCESS) return result;
        const int writes_output = i + 1 == batch->count && plan->output_bytes;
        struct gpu_buffer *output = writes_output ? s->output : batch->scratch[i % 2];
        struct gpu_buffer *buffers[3] = {input, output, stage->right ? stage->right : input};
        commands[i] = (struct linea_metal_dispatch){
            .pipeline = batch->pipelines[i]->native_pipeline,
            .bindings = bindings[i], .binding_count = native_bindings(d, &entry, buffers, bindings[i]),
            .push = stage->push, .push_bytes = stage->push_bytes, .push_index = (entry.bindings >> 24) - 1,
            .groups = {launch->x, launch->y, 1}, .width = launch->width,
        };
        if (name) {
            const int length = snprintf(encoder_labels[i], sizeof(encoder_labels[i]), "%s:Compute Command %u %s", name, i, launch->entry);
            if (length >= 0 && (size_t)length < sizeof(encoder_labels[i])) commands[i].label = encoder_labels[i];
        }
        profile_dispatch_begin(s, batch->pipelines[i], stage->push, stage->push_bytes, launch->x, launch->y, launch->width, 0);
        input = output;
    }
    const unsigned long preparing = s->profile ? profile_clock() : 0;
    s->metal_command = linea_metal_batch_prepare(d->metal, commands, batch->count, name);
    if (s->profile) {
        s->profile->metal.generated_prepare_ns = profile_clock() - preparing;
        s->profile->recorded_at = profile_clock();
    }
    return s->metal_command ? VK_SUCCESS : VK_ERROR_OUT_OF_HOST_MEMORY;
}

static VkResult record_map_batch(struct gpu_submission *s, const struct gpu_batch_choice *choice) {
    struct gpu_device *d = s->device;
    if (d->native_metal) return record_native_batch(s, choice->recording);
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
        r = acquire_pipeline(d, step->image.image, step->image.bytes, matrix_tiled_entry(d, step->push, step->image.matrix_layout), &batch->classified.tiled);
        if (r != VK_SUCCESS) return r;
        layouts[set_count++] = batch->classified.classifier->set_layout;
    }
    r = create_recording(d, &s->recording, set_count, layouts, sets, 0);
    if (r != VK_SUCCESS) return r;
    VkCommandBuffer command = s->recording.command;
    const VkCommandBufferBeginInfo begin = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
        .flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT };
    profile_record_prepare(s);
    r = d->api.BeginCommandBuffer(command, &begin);
    if (r != VK_SUCCESS) return r;
    profile_record_begin(s);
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
            record_classified_matrix(s, command, classifier_set, sets[i], batch->pipelines[i], stage->push,
                &stage->launch, &classified->grid, &batch->classified);
        } else {
            const struct gpu_launch *launch = pipeline_launch(stage, choice->workgroup);
            bind_dispatch(d, command, batch->pipelines[i], sets[i], stage->push, stage->push_bytes);
            profile_dispatch_begin(s, batch->pipelines[i], stage->push, stage->push_bytes, launch->x, launch->y, launch->width, 0);
            d->api.CmdDispatch(command, launch->x, launch->y, 1);
            profile_dispatch_end(s);
        }
        input = output;
    }
    record_host_reads(d, command, classified && (s->timing.started || (s->profile && profile_classifier_enabled())));
    r = d->api.EndCommandBuffer(command);
    if (r != VK_SUCCESS) return r;
    if (s->profile) s->profile->recorded_at = profile_clock();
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
                          unsigned long columns, struct gpu_submission *prior, struct gpu_submission *right_prior, int retained_pair);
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
    const struct profile_source trace_source = d->profile_enabled ? profile_source_capture() : (struct profile_source){0};
    const unsigned long trace_queued = d->profile_enabled ? profile_clock() : 0;
    struct gpu_pipeline_recording ordinary = {0}, materialized = {0};
    long result = plan_pipeline(a, stages, *offered, count, 0, &ordinary);
    if (result < 0) return result;
    const unsigned long stage_count = ordinary.length;
    if (ordinary.has_alternative && !d->native_metal) {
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
        struct profile_credit_observation credit = {0};
        long reserved = submission_begin(d, prior, d->profile_enabled ? &credit : NULL);
        if (reserved < 0) return reserved == -EAGAIN ? -ENOMEM : reserved;
        s = (struct gpu_submission *)(uintptr_t)reserved;
        profile_prepare_submission(s, trace_source, trace_queued, &credit);
        qualification = d->native_metal ? (struct gpu_batch_classification){0} : qualified_batch_classification(d, &ordinary);
        unsigned variants = 0, alternatives = 0;
        if (d->native_metal) choices[variants++] = (struct gpu_batch_choice){ .recording = &ordinary };
        else add_batch_choices(choices, &variants, &alternatives,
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
            case pipeline_map: result = submit_map(input, buffer, image, count, prior, 0); break;
            case pipeline_uniform: result = submit_uniform(input, buffer, image, count, first->scalar_bits, 0, prior, 0); break;
            case pipeline_zip: result = submit_zip(input, first->right, buffer, first->kernel, count, prior, NULL); break;
            case pipeline_matrix: result = submit_matmul(input, first->right, buffer, first->kernel,
                first->rows, first->inner, first->columns, prior, NULL, 0); break;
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

static long submit_zip_operand(unsigned long left, unsigned long right, unsigned long output,
                               unsigned long kernel, unsigned long count, struct gpu_submission *prior,
                               struct gpu_submission *right_prior, const uint32_t *scalars, unsigned scalar_count,
                               uint32_t row_width, int columns, int retained_pair) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)left;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)right;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)output;
    const unsigned allowed_kinds[] = { (1u << 1) | (1u << LINEA_GPU_KERNEL_ZIP_WORDS),
        allow_uniform_zip, allow_uniform_pair_zip, allow_uniform_triple_zip };
    if (scalar_count > 3 || (scalar_count && (!scalars || row_width))) return -EINVAL;
    const unsigned allowed = allowed_kinds[scalar_count];
    long status = kernel_image(a->device, kernel, allowed, &image);
    if (status < 0) return status;
    const unsigned long left_count = row_width ? (columns ? row_width : count / row_width) : count;
    if (count > UINT32_MAX || left_count > a->bytes / image.input_bytes ||
        count > b->bytes / image.right_bytes || count > c->bytes / image.output_bytes) return -EINVAL;
    uint32_t push[4] = { (uint32_t)count, row_width, 0, 0 };
    for (unsigned i = 0; i < scalar_count; ++i) push[i + 1] = scalars[i];
    const uint32_t push_bytes = scalar_count >= 2 ? 16 : (scalar_count || row_width ? 8 : 4);
    image.retained_pair = retained_pair;
    return gpu_dispatch(left, right, output, image, row_width ? (columns ? "linea_zip_columns" : "linea_zip_rows") : "linea_zip",
                        push, push_bytes,
                        ceil_div(count, gpu_workgroup_width), 0, prior, right_prior);
}

static long submit_zip(unsigned long left, unsigned long right, unsigned long output,
                       unsigned long kernel, unsigned long count, struct gpu_submission *prior,
                       struct gpu_submission *right_prior) {
    return submit_zip_operand(left, right, output, kernel, count, prior, right_prior, NULL, 0, 0, 0, 0);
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

static long zip_join(unsigned long left_pending, unsigned long right_pending,
                     unsigned long left, unsigned long right, unsigned long output,
                     unsigned long kernel, unsigned long count, const uint32_t *scalars, unsigned scalar_count,
                     uint32_t row_width, int columns, int retained_pair) {
    if (!left_pending || !right_pending) return -EINVAL;
    struct gpu_submission *left_prior = (struct gpu_submission *)(uintptr_t)left_pending;
    struct gpu_submission *right_prior = (struct gpu_submission *)(uintptr_t)right_pending;
    long result = submit_zip_operand(left, right, output, kernel, count, left_prior, right_prior, scalars, scalar_count, row_width, columns, retained_pair);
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

long linea_gpu_zip_join(unsigned long left_pending, unsigned long right_pending,
                        unsigned long left, unsigned long right, unsigned long output,
                        unsigned long kernel, unsigned long count) {
    return zip_join(left_pending, right_pending, left, right, output, kernel, count, NULL, 0, 0, 0, 0);
}

long linea_gpu_zip_retained_pair(unsigned long left_pending, unsigned long right_pending,
                        unsigned long left, unsigned long right, unsigned long output,
                        unsigned long kernel, unsigned long count) {
    return zip_join(left_pending, right_pending, left, right, output, kernel, count, NULL, 0, 0, 0, 1);
}

static long zip_rows_join(unsigned long left_pending, unsigned long right_pending,
                             unsigned long left, unsigned long right, unsigned long output,
                             unsigned long kernel, unsigned long count, unsigned long width, int retained_pair) {
    if (!width || width > UINT32_MAX || count % width) return -EINVAL;
    return zip_join(left_pending, right_pending, left, right, output, kernel, count, NULL, 0, (uint32_t)width, 0, retained_pair);
}

long linea_gpu_zip_rows_join(unsigned long left_pending, unsigned long right_pending,
                             unsigned long left, unsigned long right, unsigned long output,
                             unsigned long kernel, unsigned long count, unsigned long width) {
    return zip_rows_join(left_pending, right_pending, left, right, output, kernel, count, width, 0);
}

long linea_gpu_zip_rows_retained_pair(unsigned long left_pending, unsigned long right_pending,
                             unsigned long left, unsigned long right, unsigned long output,
                             unsigned long kernel, unsigned long count, unsigned long width) {
    return zip_rows_join(left_pending, right_pending, left, right, output, kernel, count, width, 1);
}

long linea_gpu_zip_columns_join(unsigned long left_pending, unsigned long right_pending,
                                unsigned long left, unsigned long right, unsigned long output,
                                unsigned long kernel, unsigned long count, unsigned long width, unsigned long retained) {
    if (!width || width > UINT32_MAX || count % width || retained > 1) return -EINVAL;
    return zip_join(left_pending, right_pending, left, right, output, kernel, count, NULL, 0, (uint32_t)width, 1, (int)retained);
}

struct gpu_native_uniform_stage {
    struct gpu_kernel_selection image;
    struct gpu_native_entry selected;
    struct gpu_launch launch;
    struct gpu_buffer *operands[3];
    uint32_t push[4];
    uint32_t push_bytes;
};

static long prepare_native_uniform_stage(struct gpu_device *d, const char *entry, unsigned long kernel,
        unsigned allowed, unsigned long count, struct gpu_native_uniform_stage *stage) {
    if (!kernel) return -EINVAL;
    long status = kernel_image(d, kernel, allowed, &stage->image);
    if (status < 0) return status;
    if (stage->image.input_bytes != 4 || stage->image.right_bytes != 4 || stage->image.output_bytes != 4) return -EINVAL;
    if (!native_arithmetic_entry(d, stage->image.native_entries, entry, &stage->selected)) return -ENODEV;
    if (!dispatch_launch(d, entry, ceil_div(count, gpu_workgroup_width), 0,
            stage->image.linear_grid, gpu_workgroup_width, &stage->launch)) return -EOVERFLOW;
    return 0;
}

/* Native groups share the ordinary generated kernel selection and dispatch
 * metadata. All attached buffers and dependencies survive terminal retirement. */
static long submit_native_uniform_stages(struct gpu_submission *s, const char *entry,
        struct gpu_native_uniform_stage *stages, unsigned count) {
    struct gpu_device *d = s->device;
    long error = -ENOMEM;
    if (s->profile) {
        s->profile->recording_started_at = profile_clock();
        s->recording.profile_identity = profile_identity();
    }
    struct linea_metal_dispatch commands[LINEA_GPU_PIPELINE_BATCH_LIMIT] = {0};
    struct linea_metal_binding bindings[LINEA_GPU_PIPELINE_BATCH_LIMIT][3];
    for (unsigned i = 0; i < count; ++i) {
        struct gpu_native_uniform_stage *stage = &stages[i];
        VkResult result = acquire_native_arithmetic_pipeline(d, stage->image.native_entries, entry, &stage->selected, &s->batch->pipelines[i]);
        if (result != VK_SUCCESS) { error = gpu_error(result); goto reject; }
        commands[i] = (struct linea_metal_dispatch){
            .pipeline = s->batch->pipelines[i]->native_pipeline,
            .bindings = bindings[i], .binding_count = native_bindings(d, &stage->selected, stage->operands, bindings[i]),
            .push = stage->push, .push_bytes = stage->push_bytes, .push_index = (stage->selected.bindings >> 24) - 1,
            .groups = {stage->launch.x, stage->launch.y, 1}, .width = stage->launch.width,
        };
        profile_dispatch_begin(s, s->batch->pipelines[i], stage->push, stage->push_bytes, stage->launch.x, stage->launch.y, stage->launch.width, 0);
    }
    char name[128];
    const char *label = NULL;
    if (s->profile && profile_command_label(s, s->recording.profile_identity, name, sizeof(name))) {
        label = name;
        s->profile->command_named = 1;
    }
    const unsigned long preparing = s->profile ? profile_clock() : 0;
    s->metal_command = linea_metal_batch_prepare(d->metal, commands, count, label);
    if (s->profile) {
        s->profile->metal.generated_prepare_ns = profile_clock() - preparing;
        s->profile->recorded_at = profile_clock();
    }
    if (!s->metal_command) goto reject;
    struct gpu_completion_worker *worker = NULL;
    const int status = acquire_completion_worker(d, &worker);
    if (status) { error = -status; goto reject; }
    return submission_enqueue(s, worker, 0, 1);
reject:
    submission_detach(s, 0, 0);
    submission_release(s);
    return error;
}

struct gpu_uniform_zip_stage {
    unsigned long kernel;
    unsigned uniforms;
    uint32_t push[4];
    struct gpu_buffer *operands[3];
};

/* Both independent and dependent native zip pairs use the ordinary scalar
 * images, launch geometry, dependency attachment and retirement rules.
 * The auxiliary destination is either a published result or private scratch. */
static long submit_uniform_zip_pair(struct gpu_submission *const producers[3],
        struct gpu_buffer *const inputs[3], struct gpu_buffer *const outputs[2],
        const struct gpu_uniform_zip_stage stages[2], enum gpu_right_access right_access, unsigned long count) {
    if (!inputs[0] || !producers[0] || count > UINT32_MAX) return -EINVAL;
    struct gpu_device *d = inputs[0]->device;
    if (!d->native_metal || !count) return -ENODEV;
    if (inputs[0]->bytes != count * 4) return -EINVAL;
    for (unsigned i = 0; i < 3; ++i) {
        if (!inputs[i] || !producers[i] || inputs[i]->device != d ||
                producers[i]->device != d || inputs[i]->bytes != count * 4 || inputs[i]->offset % 4) return -EINVAL;
    }
    for (unsigned i = 0; i < 2; ++i) {
        if (!outputs[i] || outputs[i]->device != d || outputs[i]->bytes != count * 4 || outputs[i]->offset % 4) return -EINVAL;
        for (unsigned j = 0; j < 3; ++j)
            if (buffer_overlap(inputs[j], outputs[i])) return -EINVAL;
    }
    if (buffer_overlap(outputs[0], outputs[1])) return -EINVAL;
    struct gpu_native_uniform_stage prepared[2] = {0};
    const unsigned allowed[] = {allow_uniform_zip, allow_uniform_pair_zip, allow_uniform_triple_zip};
    const char *entry = "linea_zip";
    for (unsigned i = 0; i < 2; ++i) {
        if (stages[i].uniforms < 1 || stages[i].uniforms > 3) return -EINVAL;
        long status = prepare_native_uniform_stage(d, entry, stages[i].kernel, allowed[stages[i].uniforms - 1], count, &prepared[i]);
        if (status < 0) return status;
        memcpy(prepared[i].operands, stages[i].operands, sizeof prepared[i].operands);
        memcpy(prepared[i].push, stages[i].push, sizeof prepared[i].push);
        prepared[i].push_bytes = stages[i].uniforms == 1 ? 8 : 16;
    }
    const struct profile_source source = d->profile_enabled ? profile_source_capture() : (struct profile_source){0};
    const unsigned long queued = d->profile_enabled ? profile_clock() : 0;
    struct profile_credit_observation credit = {0};
    long reserved = submission_begin(d, NULL, d->profile_enabled ? &credit : NULL);
    if (reserved < 0) return reserved;
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)reserved;
    s->batch = calloc(1, sizeof(*s->batch));
    if (!s->batch) { submission_discard_unattached(s); return -ENOMEM; }
    s->batch->count = 2;
    submission_retain(producers[0]);
    s->saved_left = producers[0];
    for (unsigned i = 0; i < 2; ++i) {
        const unsigned slot = s->batch->right_count++;
        s->batch->rights[slot] = inputs[i + 1];
        submission_retain(producers[i + 1]);
        s->batch->retained_rights[slot] = producers[i + 1];
    }
    long error = submission_attach(s, inputs[0], outputs[0], outputs[1], right_access);
    if (error < 0) { submission_discard_unattached(s); return error; }
    profile_prepare_submission(s, source, queued, &credit);
    const long result = submit_native_uniform_stages(s, entry, prepared, 2);
    if (result >= 0)
        for (unsigned i = 0; i < 3; ++i) submission_release(producers[i]);
    return result;
}

long linea_gpu_zip_uniform_shared(unsigned long common_pending, unsigned long first_pending,
        unsigned long second_pending, unsigned long common, unsigned long first, unsigned long second,
        unsigned long first_output, unsigned long second_output, unsigned long first_kernel,
        unsigned long second_kernel, unsigned long count, unsigned long first_scalar, unsigned long second_scalar) {
    if (count > UINT32_MAX || first_scalar > UINT32_MAX || second_scalar > UINT32_MAX) return -EINVAL;
    struct gpu_buffer *inputs[] = {(struct gpu_buffer *)(uintptr_t)common,
        (struct gpu_buffer *)(uintptr_t)first, (struct gpu_buffer *)(uintptr_t)second};
    struct gpu_buffer *outputs[] = {(struct gpu_buffer *)(uintptr_t)first_output, (struct gpu_buffer *)(uintptr_t)second_output};
    struct gpu_submission *producers[] = {(struct gpu_submission *)(uintptr_t)common_pending,
        (struct gpu_submission *)(uintptr_t)first_pending, (struct gpu_submission *)(uintptr_t)second_pending};
    const struct gpu_uniform_zip_stage stages[] = {
        {first_kernel, 1, {(uint32_t)count, (uint32_t)first_scalar}, {inputs[1], outputs[0], inputs[0]}},
        {second_kernel, 1, {(uint32_t)count, (uint32_t)second_scalar}, {inputs[2], outputs[1], inputs[0]}},
    };
    return submit_uniform_zip_pair(producers, inputs, outputs, stages, gpu_right_publish, count);
}

long linea_gpu_zip_uniform_chain(unsigned long first_pending, unsigned long second_pending,
        unsigned long late_pending, unsigned long first, unsigned long second, unsigned long late,
        unsigned long scratch, unsigned long output, unsigned long first_kernel, unsigned long second_kernel,
        unsigned long count, unsigned long first_scalar, unsigned long first_remaining, unsigned long second_scalars) {
    if (count > UINT32_MAX || first_scalar > UINT32_MAX) return -EINVAL;
    struct gpu_buffer *inputs[] = {(struct gpu_buffer *)(uintptr_t)first,
        (struct gpu_buffer *)(uintptr_t)second, (struct gpu_buffer *)(uintptr_t)late};
    struct gpu_buffer *outputs[] = {(struct gpu_buffer *)(uintptr_t)output, (struct gpu_buffer *)(uintptr_t)scratch};
    struct gpu_submission *producers[] = {(struct gpu_submission *)(uintptr_t)first_pending,
        (struct gpu_submission *)(uintptr_t)second_pending, (struct gpu_submission *)(uintptr_t)late_pending};
    const struct gpu_uniform_zip_stage stages[] = {
        {first_kernel, 3, {(uint32_t)count, (uint32_t)first_scalar, (uint32_t)first_remaining, (uint32_t)(first_remaining >> 32)},
            {inputs[0], outputs[1], inputs[1]}},
        {second_kernel, 2, {(uint32_t)count, (uint32_t)second_scalars, (uint32_t)(second_scalars >> 32), 0},
            {inputs[2], outputs[0], outputs[1]}},
    };
    return submit_uniform_zip_pair(producers, inputs, outputs, stages, gpu_right_write, count);
}

/* Independent maps carry a separate result generation for every member.
 * The common submission has one caller reference per result, so ownership
 * can be split without any fallible operations after acceptance. */
enum { uniform_map_group_limit = LINEA_GPU_PIPELINE_BATCH_LIMIT / 2 };
long linea_gpu_uniform_map_group(unsigned long descriptors_at, unsigned long count) {
    if (!descriptors_at || !count || count > uniform_map_group_limit) return -EINVAL;
    const uint64_t *descriptors = (const uint64_t *)(uintptr_t)descriptors_at;
    struct gpu_buffer *inputs[uniform_map_group_limit], *outputs[uniform_map_group_limit];
    struct gpu_submission *producers[uniform_map_group_limit];
    struct gpu_native_uniform_stage stages[uniform_map_group_limit] = {0};
    struct gpu_device *d = NULL;
    const char *entry = "linea_uniform";
    for (unsigned i = 0; i < count; ++i) {
        const uint64_t *row = descriptors + i * 6;
        producers[i] = (struct gpu_submission *)(uintptr_t)row[0];
        inputs[i] = (struct gpu_buffer *)(uintptr_t)row[1];
        outputs[i] = (struct gpu_buffer *)(uintptr_t)row[2];
        if (!producers[i] || !inputs[i] || !outputs[i] || !row[3] || row[4] > UINT32_MAX || row[5] > UINT32_MAX) return -EINVAL;
        if (!d) d = inputs[i]->device;
        if (!d->native_metal || !row[4] || count == 1) return -ENODEV;
        if (inputs[i]->device != d || outputs[i]->device != d || producers[i]->device != d ||
                inputs[i]->bytes != row[4] * 4 || outputs[i]->bytes != row[4] * 4 ||
                inputs[i]->offset % 4 || outputs[i]->offset % 4) return -EINVAL;
        for (unsigned j = 0; j <= i; ++j) {
            if (buffer_overlap(outputs[i], inputs[j]) || buffer_overlap(outputs[j], inputs[i]) ||
                    (j != i && buffer_overlap(outputs[i], outputs[j]))) return -EINVAL;
        }
        struct gpu_native_uniform_stage *stage = &stages[i];
        long status = prepare_native_uniform_stage(d, entry, (unsigned long)row[3], 1u << 1, (unsigned long)row[4], stage);
        if (status < 0) return status;
        stage->operands[0] = inputs[i]; stage->operands[1] = outputs[i]; stage->operands[2] = inputs[i];
        stage->push[0] = (uint32_t)row[4]; stage->push[1] = (uint32_t)row[5]; stage->push_bytes = 8;
    }
    const struct profile_source source = d->profile_enabled ? profile_source_capture() : (struct profile_source){0};
    const unsigned long queued = d->profile_enabled ? profile_clock() : 0;
    struct profile_credit_observation credit = {0};
    long reserved = submission_begin(d, NULL, d->profile_enabled ? &credit : NULL);
    if (reserved < 0) return reserved;
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)reserved;
    s->batch = calloc(1, sizeof(*s->batch));
    s->group_result_identities = calloc(count - 1, sizeof(*s->group_result_identities));
    if (!s->batch || !s->group_result_identities) { submission_discard_unattached(s); return -ENOMEM; }
    s->group_result_count = (unsigned)count - 1;
    s->batch->count = (unsigned)count;
    submission_retain(producers[0]);
    s->saved_left = producers[0];
    for (unsigned i = 1; i < count; ++i) {
        unsigned slot = s->batch->right_count++;
        s->batch->rights[slot] = inputs[i];
        submission_retain(producers[i]);
        s->batch->retained_rights[slot] = producers[i];
        slot = s->batch->right_count++;
        s->batch->rights[slot] = outputs[i];
        s->batch->published_rights |= 1u << slot;
    }
    long error = submission_attach(s, inputs[0], outputs[0], NULL, gpu_right_read);
    if (error < 0) { submission_discard_unattached(s); return error; }
    profile_prepare_submission(s, source, queued, &credit);
    const long result = submit_native_uniform_stages(s, entry, stages, (unsigned)count);
    if (result >= 0) {
        for (unsigned i = 1; i < count; ++i) submission_retain(s);
        for (unsigned i = 0; i < count; ++i) submission_release(producers[i]);
    }
    return result;
}

long linea_gpu_uniform_zip_program(unsigned long inputs_at, unsigned long input_count,
        unsigned long destinations_at, unsigned long destination_count,
        unsigned long stages_at, unsigned long stage_count) {
    enum { limit = LINEA_GPU_PIPELINE_BATCH_LIMIT };
    if (!inputs_at || !destinations_at || !stages_at || !input_count || input_count > limit ||
            !destination_count || destination_count > limit || stage_count != destination_count)
        return -EINVAL;
    const uint64_t *inputs = (const uint64_t *)(uintptr_t)inputs_at;
    const uint64_t *destinations = (const uint64_t *)(uintptr_t)destinations_at;
    const uint64_t *steps = (const uint64_t *)(uintptr_t)stages_at;
    struct gpu_buffer *buffers[2 * limit];
    struct gpu_submission *producers[limit];
    struct gpu_native_uniform_stage stages[limit] = {0};
    struct gpu_device *d = NULL;
    unsigned publications = 0, primary = 0, written = 0;
    for (unsigned i = 0; i < input_count; ++i) {
        producers[i] = (struct gpu_submission *)(uintptr_t)inputs[2 * i];
        buffers[i] = (struct gpu_buffer *)(uintptr_t)inputs[2 * i + 1];
        if (!producers[i] || !buffers[i]) return -EINVAL;
        if (!d) d = buffers[i]->device;
        if (!d->native_metal) return -ENODEV;
        if (producers[i]->device != d || buffers[i]->device != d || buffers[i]->offset % 4)
            return -EINVAL;
    }
    for (unsigned i = 0; i < destination_count; ++i) {
        struct gpu_buffer *output = (struct gpu_buffer *)(uintptr_t)destinations[2 * i];
        const uint64_t publish = destinations[2 * i + 1];
        if (!output || output->device != d || output->offset % 4 || publish > 1) return -EINVAL;
        const unsigned slot = (unsigned)input_count + i;
        for (unsigned j = 0; j < slot; ++j)
            if (buffer_overlap(output, buffers[j])) return -EINVAL;
        buffers[slot] = output;
        if (publish) {
            if (!publications) primary = i;
            ++publications;
        }
    }
    if (!publications) return -EINVAL;
    const unsigned allowed[] = {allow_uniform_zip, allow_uniform_pair_zip, allow_uniform_triple_zip};
    const char *entry = "linea_zip";
    for (unsigned i = 0; i < stage_count; ++i) {
        const uint64_t *row = steps + i * 7;
        const uint64_t left = row[0], right = row[1], output = row[2];
        const uint64_t slots = input_count + destination_count;
        if (left >= slots || right >= slots || output < input_count || output >= slots ||
                row[4] < 1 || row[4] > 3 || row[5] > UINT32_MAX ||
                (row[4] < 3 && row[6] > UINT32_MAX) || (row[4] == 1 && row[6]))
            return -EINVAL;
        const unsigned bit = 1u << (output - input_count);
        if ((written & bit) ||
                (left >= input_count && !(written & (1u << (left - input_count)))) ||
                (right >= input_count && !(written & (1u << (right - input_count)))))
            return -EINVAL;
        const unsigned long bytes = buffers[output]->bytes;
        if (!bytes) return -ENODEV;
        if (bytes % 4 || bytes / 4 > UINT32_MAX || buffers[left]->bytes != bytes ||
                buffers[right]->bytes != bytes) return -EINVAL;
        struct gpu_native_uniform_stage *stage = &stages[i];
        long status = prepare_native_uniform_stage(d, entry, (unsigned long)row[3],
            allowed[row[4] - 1], bytes / 4, stage);
        if (status < 0) return status;
        stage->operands[0] = buffers[left]; stage->operands[1] = buffers[output];
        stage->operands[2] = buffers[right];
        stage->push[0] = (uint32_t)(bytes / 4); stage->push[1] = (uint32_t)row[5];
        stage->push[2] = (uint32_t)row[6]; stage->push[3] = (uint32_t)(row[6] >> 32);
        stage->push_bytes = row[4] == 1 ? 8 : 16;
        written |= bit;
    }
    const struct profile_source source = d->profile_enabled ? profile_source_capture() : (struct profile_source){0};
    const unsigned long queued = d->profile_enabled ? profile_clock() : 0;
    struct profile_credit_observation credit = {0};
    long reserved = submission_begin(d, NULL, d->profile_enabled ? &credit : NULL);
    if (reserved < 0) return reserved;
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)reserved;
    s->batch = calloc(1, sizeof(*s->batch));
    if (publications > 1)
        s->group_result_identities = calloc(publications - 1, sizeof(*s->group_result_identities));
    if (!s->batch || (publications > 1 && !s->group_result_identities)) {
        submission_discard_unattached(s); return -ENOMEM;
    }
    s->group_result_count = publications - 1;
    s->batch->count = (unsigned)stage_count;
    submission_retain(producers[0]);
    s->saved_left = producers[0];
    for (unsigned i = 1; i < input_count; ++i) {
        const unsigned slot = s->batch->right_count++;
        s->batch->rights[slot] = buffers[i];
        submission_retain(producers[i]);
        s->batch->retained_rights[slot] = producers[i];
    }
    for (unsigned i = 0; i < destination_count; ++i) {
        if (i == primary) continue;
        const unsigned slot = s->batch->right_count++;
        s->batch->rights[slot] = buffers[input_count + i];
        if (destinations[2 * i + 1]) s->batch->published_rights |= 1u << slot;
        else s->batch->private_rights |= 1u << slot;
    }
    long error = submission_attach(s, buffers[0], buffers[input_count + primary], NULL, gpu_right_read);
    if (error < 0) { submission_discard_unattached(s); return error; }
    profile_prepare_submission(s, source, queued, &credit);
    const long result = submit_native_uniform_stages(s, entry, stages, (unsigned)stage_count);
    if (result >= 0) {
        for (unsigned i = 1; i < publications; ++i) submission_retain(s);
        for (unsigned i = 0; i < input_count; ++i) submission_release(producers[i]);
    }
    return result;
}

long linea_gpu_zip_uniform_join(unsigned long left_pending, unsigned long right_pending,
                                unsigned long left, unsigned long right, unsigned long output,
                                unsigned long kernel, unsigned long count, unsigned long scalar_bits) {
    if (scalar_bits > UINT32_MAX) return -EINVAL;
    const uint32_t scalar = (uint32_t)scalar_bits;
    return zip_join(left_pending, right_pending, left, right, output, kernel, count, &scalar, 1, 0, 0, 0);
}

long linea_gpu_zip_uniforms_join(unsigned long left_pending, unsigned long right_pending,
                                 unsigned long left, unsigned long right, unsigned long output,
                                 unsigned long kernel, unsigned long count, unsigned long uniform_count,
                                 unsigned long first_bits, unsigned long remaining_bits, unsigned long retained) {
    if (uniform_count < 2 || uniform_count > 3 || retained > 1 || first_bits > UINT32_MAX ||
        (uniform_count == 2 && remaining_bits > UINT32_MAX)) return -EINVAL;
    const uint32_t scalars[] = { (uint32_t)first_bits, (uint32_t)remaining_bits, (uint32_t)(remaining_bits >> 32) };
    return zip_join(left_pending, right_pending, left, right, output, kernel, count, scalars, (unsigned)uniform_count, 0, 0, (int)retained);
}

long linea_gpu_outer_words(unsigned long columns, unsigned long rows, unsigned long output,
                           unsigned long kernel, unsigned long width, unsigned long height) {
    return submit_outer(columns, rows, output, kernel, width, height, NULL, NULL);
}

static long dispatch_with_geometry(unsigned long input, unsigned long output,
                                   struct gpu_kernel_selection image, const char *entry,
                                   const uint32_t push[4], unsigned long groups,
                                   const uint32_t *geometry, unsigned long bytes,
                                   struct gpu_submission *prior, struct gpu_submission *saved) {
    const struct gpu_buffer *source = (const struct gpu_buffer *)(uintptr_t)input;
    long allocation = private_result_buffer(source->device, bytes);
    if (allocation < 0) return allocation;
    const unsigned long buffer = (unsigned long)allocation;
    long result = linea_gpu_buffer_write(buffer, geometry, bytes);
    if (result >= 0)
        result = gpu_dispatch(input, buffer, output, image, entry, push, 16, groups, 0, prior, saved);
    // Refused staging or submission must release its temporary immediately,
    // including a buffer previously borrowed from the idle pool.
    if (result < 0) ((struct gpu_buffer *)(uintptr_t)buffer)->reusable_result = 0;
    linea_gpu_buffer_drop(buffer);
    return result;
}

static const unsigned char compact_words_image[] __attribute__((aligned(4))) = {
#include <gpu_compact_words.inc>
};
#if NATIVE_BUILTINS
static const unsigned char compact_words_metal_image[] = {
#include <gpu_compact_words_metal.inc>
};
#endif

/* Ranks come only from the inclusive scan of a resident Boolean mask.
 * A change in rank names the unique output slot for this input word. */
static long submit_compaction(unsigned long input, unsigned long ranks, unsigned long output,
                              struct gpu_submission *prior) {
    const struct gpu_buffer *source = (const struct gpu_buffer *)(uintptr_t)input;
    const struct gpu_buffer *prefix = (const struct gpu_buffer *)(uintptr_t)ranks;
    const struct gpu_buffer *target = (const struct gpu_buffer *)(uintptr_t)output;
    if (!source || !prefix || !target || source->device != prefix->device || source->device != target->device ||
        source->bytes != prefix->bytes || source->bytes % 4 || target->bytes % 4 || target->bytes > source->bytes)
        return -EINVAL;
    if (source->bytes > UINT32_MAX) return -EOVERFLOW;
    if (!target->bytes) return linea_gpu_ready(output);
    const struct gpu_kernel_selection image = {
        .image = compact_words_image, .bytes = sizeof(compact_words_image),
        NATIVE_ENTRIES(compact_words)
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[2] = { (uint32_t)(source->bytes / 4), (uint32_t)(target->bytes / 4) };
    return gpu_dispatch(ranks, input, output, image, "linea_compact_words", push, sizeof(push),
                        ceil_div(push[0], gpu_workgroup_width), 0, prior, NULL);
}

long linea_gpu_compact_words(unsigned long input, unsigned long ranks, unsigned long output) {
    return submit_compaction(input, ranks, output, NULL);
}

static const unsigned char gather_rows_image[] __attribute__((aligned(4))) = {
#include <gpu_gather_rows.inc>
};
#if NATIVE_BUILTINS
static const unsigned char gather_rows_metal_image[] = {
#include <gpu_gather_rows_metal.inc>
};
#endif

static long submit_gather_rows(unsigned long input, unsigned long output, unsigned long indices_at,
                               unsigned long index_count, unsigned long rows, unsigned long columns,
                               unsigned long element_bytes, struct gpu_submission *prior, struct gpu_submission *saved) {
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
        NATIVE_ENTRIES(gather_rows)
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[4] = { (uint32_t)words, words ? (uint32_t)(columns * (element_bytes / 4)) : 0, 0, 0 };
    if (!words)
        return gpu_dispatch(input, input, output, image, "linea_gather_rows", push,
                            sizeof(push), 0, 0, prior, saved);
    return dispatch_with_geometry(input, output, image, "linea_gather_rows", push,
                                  ceil_div(words, gpu_workgroup_width), indices, index_bytes, prior, saved);
}

long linea_gpu_gather_rows(unsigned long input, unsigned long output, unsigned long indices_at,
                           unsigned long index_count, unsigned long rows, unsigned long columns,
                           unsigned long element_bytes) {
    return submit_gather_rows(input, output, indices_at, index_count, rows, columns, element_bytes, NULL, NULL);
}

long linea_gpu_gather_rows_after(unsigned long predecessor, unsigned long input, unsigned long output,
                                 unsigned long indices_at, unsigned long index_count, unsigned long rows,
                                 unsigned long columns, unsigned long element_bytes) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    const long result = submit_gather_rows(input, output, indices_at, index_count, rows, columns, element_bytes, prior, NULL);
    if (result >= 0) submission_release(prior);
    return result;
}

long linea_gpu_gather_rows_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                                    unsigned long indices_at, unsigned long index_count, unsigned long rows,
                                    unsigned long columns, unsigned long element_bytes) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *saved = (struct gpu_submission *)(uintptr_t)predecessor;
    const long result = submit_gather_rows(input, output, indices_at, index_count, rows, columns, element_bytes, NULL, saved);
    if (result >= 0) submission_release(saved);
    return result;
}

static const unsigned char indexed_columns_image[] __attribute__((aligned(4))) = {
#include <gpu_indexed_columns.inc>
};
#if NATIVE_BUILTINS
static const unsigned char indexed_columns_metal_image[] = {
#include <gpu_indexed_columns_metal.inc>
};
#endif

long linea_gpu_indexed_columns(unsigned long predecessor, unsigned long input, unsigned long output,
                                unsigned long indices, unsigned long columns, unsigned long mode) {
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    const struct gpu_buffer *a = (const struct gpu_buffer *)(uintptr_t)input;
    const struct gpu_buffer *b = (const struct gpu_buffer *)(uintptr_t)output;
    const struct gpu_buffer *ids = (const struct gpu_buffer *)(uintptr_t)indices;
    if (!prior || !a || !b || !ids || !columns || mode > 2 || ids->bytes % 4 ||
        a->device != b->device || a->device != ids->device) return -EINVAL;
    const unsigned long rows = ids->bytes / 4;
    if (!rows) return -EINVAL;
    if (columns > UINT32_MAX / rows) return -EOVERFLOW;
    const unsigned long count = rows * columns;
    const unsigned long words = mode == 0 ? rows : count;
    if (a->bytes != (mode == 2 ? rows : count) * 4 || b->bytes != words * 4) return -EINVAL;
    const struct gpu_kernel_selection image = {
        .image = indexed_columns_image, .bytes = sizeof(indexed_columns_image),
        NATIVE_ENTRIES(indexed_columns)
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[4] = { (uint32_t)words, (uint32_t)columns, (uint32_t)mode, 0 };
    /* Pick reads a saved matrix. Exclude and place advance their chains. */
    long result = gpu_dispatch(input, indices, output, image, "linea_indexed_columns", push,
                               sizeof(push), ceil_div(words, gpu_workgroup_width), 0, mode ? prior : NULL, mode ? NULL : prior);
    if (result >= 0) submission_release(prior);
    return result;
}

static const unsigned char scatter_add_rows_image[] __attribute__((aligned(4))) = {
#include <gpu_scatter_add_rows.inc>
};
#if NATIVE_BUILTINS
static const unsigned char scatter_add_rows_metal_image[] = {
#include <gpu_scatter_add_rows_metal.inc>
};
#endif

static long submit_scatter_add_rows(unsigned long predecessor, unsigned long input, unsigned long output,
                                unsigned long indices_at, unsigned long index_count, unsigned long rows,
                                unsigned long columns, int retained) {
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
        NATIVE_ENTRIES(scatter_add_rows)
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
                               sizeof(push), ceil_div(words, gpu_workgroup_width), 0, retained ? NULL : prior, retained ? prior : NULL);
    if (words) linea_gpu_buffer_drop(metadata);
    if (result >= 0 && prior) submission_release(prior);
    return result;
}

long linea_gpu_scatter_add_rows(unsigned long predecessor, unsigned long input, unsigned long output,
                                unsigned long indices_at, unsigned long index_count, unsigned long rows,
                                unsigned long columns) {
    return submit_scatter_add_rows(predecessor, input, output, indices_at, index_count, rows, columns, 0);
}

long linea_gpu_scatter_add_rows_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                                unsigned long indices_at, unsigned long index_count, unsigned long rows,
                                unsigned long columns) {
    if (!predecessor) return -EINVAL;
    return submit_scatter_add_rows(predecessor, input, output, indices_at, index_count, rows, columns, 1);
}

static const unsigned char broadcast_image[] __attribute__((aligned(4))) = {
#include <gpu_broadcast.inc>
};
#if NATIVE_BUILTINS
static const unsigned char broadcast_metal_image[] = {
#include <gpu_broadcast_metal.inc>
};
#endif

/* The ordinary copy admits both native algorithms after its full shape and
 * source-range validation. Unsupported geometry or a missing native pipeline
 * uses the translated image; allocation and execution errors propagate. */
static long native_copy_strided(unsigned long input, unsigned long output,
                                struct gpu_kernel_selection image, const uint64_t *dimensions,
                                const uint64_t *strides, unsigned long rank, unsigned long words,
                                unsigned long first, struct gpu_submission *prior, struct gpu_submission *saved) {
    const struct gpu_buffer *source = (const struct gpu_buffer *)(uintptr_t)input;
    const struct gpu_buffer *target = (const struct gpu_buffer *)(uintptr_t)output;
    if (!source->device->native_metal || words < 16384 || !rank || rank > 4) return -ENODEV;
    if (rank == 2 && dimensions[0] >= 32 && dimensions[1] >= 32 &&
            strides[0] == 1 && strides[1] == dimensions[0]) {
        const uint32_t push[4] = {(uint32_t)dimensions[1], (uint32_t)dimensions[0], (uint32_t)first, 0};
        return gpu_dispatch(input, input, output, image, "linea_transpose_tile", push, sizeof(push),
            ceil_div(dimensions[0], 32), (uint32_t)ceil_div(dimensions[1], 32), prior, saved);
    }
    if (source->offset % 16 || target->offset % 16 || dimensions[rank - 1] % 4 ||
            strides[rank - 1] > UINT32_MAX / 4) return -ENODEV;
    uint32_t axes[12];
    for (unsigned long axis = 0; axis < rank; ++axis) {
        const unsigned long original = rank - 1 - axis;
        const uint32_t extent = (uint32_t)dimensions[original] / (axis == 0 ? 4u : 1u);
        axes[axis * 3] = extent;
        axes[axis * 3 + 1] = (uint32_t)strides[original] * (axis == 0 ? 4u : 1u);
        /* floor(2^32 / extent) gives a quotient at most one below the
         * exact quotient; a remainder comparison supplies the correction. */
        axes[axis * 3 + 2] = extent > 1 ? (uint32_t)(UINT64_C(0x100000000) / extent) : 0;
    }
    const uint32_t push[4] = {(uint32_t)(words / 4), (uint32_t)rank, (uint32_t)strides[rank - 1], (uint32_t)first};
    return dispatch_with_geometry(input, output, image, "linea_copy_four", push,
        ceil_div(words / 4, gpu_workgroup_width), axes, rank * 3 * sizeof(uint32_t), prior, saved);
}

static long submit_copy_strided(unsigned long input, unsigned long output, unsigned long shape_at,
                                 unsigned long strides_at, unsigned long rank, unsigned long element_bytes,
                                 unsigned long first, struct gpu_submission *prior, struct gpu_submission *saved) {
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
        NATIVE_ENTRIES(broadcast)
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[4] = { (uint32_t)output_words, (uint32_t)rank, (uint32_t)(element_bytes / 4), output_words ? (uint32_t)first : 0 };
    const unsigned long groups = ceil_div(output_words, gpu_workgroup_width);
    if (!output_words)
        return gpu_dispatch(input, input, output, image, "linea_broadcast", push, sizeof(push), 0, 0, prior, saved);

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
        return gpu_dispatch(input, input, output, image, "linea_broadcast", push, sizeof(push), groups, 0, prior, saved);
    if (element_bytes == 4) {
        long specialized = native_copy_strided(input, output, image, dimensions, strides, rank,
            output_words, first, prior, saved);
        if (specialized != -ENODEV) return specialized;
    }

    const unsigned long bytes = rank * 2 * sizeof(uint32_t);
    if (bytes > source->device->properties.limits.maxStorageBufferRange) return -EOVERFLOW;
    uint32_t *axes = calloc(rank * 2, sizeof(*axes));
    if (!axes) return -ENOMEM;
    for (unsigned long axis = 0; axis < rank; ++axis) {
        const unsigned long original = rank - 1 - axis;
        axes[axis * 2] = (uint32_t)dimensions[original];
        axes[axis * 2 + 1] = (uint32_t)strides[original];
    }
    long result = dispatch_with_geometry(input, output, image, "linea_broadcast", push, groups, axes, bytes, prior, saved);
    free(axes);
    return result;
}

long linea_gpu_copy_strided(unsigned long input, unsigned long output, unsigned long shape_at,
                         unsigned long strides_at, unsigned long rank, unsigned long element_bytes, unsigned long first) {
    return submit_copy_strided(input, output, shape_at, strides_at, rank, element_bytes, first, NULL, NULL);
}

long linea_gpu_broadcast_after(unsigned long predecessor, unsigned long input, unsigned long output,
                               unsigned long shape_at, unsigned long strides_at, unsigned long rank,
                               unsigned long element_bytes) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    const long result = submit_copy_strided(input, output, shape_at, strides_at, rank, element_bytes, 0, prior, NULL);
    if (result >= 0) submission_release(prior);
    return result;
}

long linea_gpu_broadcast_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                               unsigned long shape_at, unsigned long strides_at, unsigned long rank,
                               unsigned long element_bytes) {
    return linea_gpu_copy_strided_retained(predecessor, input, output, shape_at, strides_at, rank, element_bytes, 0);
}

long linea_gpu_copy_strided_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                                     unsigned long shape_at, unsigned long strides_at, unsigned long rank,
                                     unsigned long element_bytes, unsigned long first) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    const long result = submit_copy_strided(input, output, shape_at, strides_at, rank, element_bytes, first, NULL, prior);
    if (result >= 0) submission_release(prior);
    return result;
}

/* Copy all raw words from an allocation into a checked destination range.
 * A retained producer is optional. The normal dispatch path validates the
 * result identity and physical nonoverlap and pins both allocations until
 * retirement; no host mapping or intermediate data buffer is required. */
long linea_gpu_store_words(unsigned long predecessor, unsigned long input,
                           unsigned long output, unsigned long first) {
    struct gpu_buffer *source = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *target = (struct gpu_buffer *)(uintptr_t)output;
    if (!source || !target || source->device != target->device ||
            !source->bytes || source->bytes % 4 || target->bytes % 4) return -EINVAL;
    const unsigned long words = source->bytes / 4;
    const unsigned long capacity = target->bytes / 4;
    if (capacity > UINT32_MAX || words > UINT32_MAX) return -EOVERFLOW;
    if (first > capacity || words > capacity - first) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    const struct gpu_kernel_selection image = {
        .image = broadcast_image, .bytes = sizeof(broadcast_image),
        NATIVE_ENTRIES(broadcast)
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[4] = {(uint32_t)words, (uint32_t)first, 0, 0};
    const long result = gpu_dispatch(input, input, output, image, "linea_store_words",
        push, sizeof(push), ceil_div(words, gpu_workgroup_width), 0, NULL, prior);
    if (result >= 0 && prior) submission_release(prior);
    return result;
}

/* Keep the scalar collection's one-word, retained-producer contract. */
long linea_gpu_store_scalar_after(unsigned long predecessor, unsigned long input,
                                  unsigned long output, unsigned long index) {
    struct gpu_buffer *source = (struct gpu_buffer *)(uintptr_t)input;
    if (!predecessor || !source || source->bytes != 4) return -EINVAL;
    return linea_gpu_store_words(predecessor, input, output, index);
}

// Shape extents and kept axes have been checked. Return a positive stride
// for one regular reduced interval, zero for the general geometry, or a
// negative error if the input product does not match its storage.
static long axis_regular_stride(const uint64_t *input_shape, const uint64_t *kept_shape,
                                unsigned long rank, unsigned long input_count) {
    unsigned long stride = 1, reduction_stride = 1;
    int reduced = 0, separated = 0, regular = 1;
    for (unsigned long axis = rank; axis > 0; --axis) {
        const uint64_t extent = input_shape[axis - 1];
        if (!extent || extent > input_count / stride) return -EINVAL;
        // Extent-one coordinates do not split the reduced interval.
        if (extent > 1) {
            if (kept_shape[axis - 1] == 1) {
                if (separated) regular = 0;
                if (!reduced) reduction_stride = stride;
                reduced = 1;
            } else if (reduced) {
                separated = 1;
            }
        }
        stride *= extent;
    }
    if (stride != input_count) return -EINVAL;
    return regular ? (long)reduction_stride : 0;
}

enum axis_reduction_mode {
    AXIS_REDUCTION_ORDERED,
    AXIS_REDUCTION_COMPENSATED,
    AXIS_REDUCTION_MASKED_COMPENSATED
};

static long submit_reduce_axes(unsigned long input, unsigned long output, unsigned long kernel,
                               unsigned long input_shape_at, unsigned long kept_shape_at,
                               unsigned long rank, unsigned long initial_bits, enum axis_reduction_mode mode, struct gpu_submission *prior,
                               struct gpu_submission *saved) {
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
    // Input count fits in 30 bits. Bit 31 selects compensation; bit 30
    // additionally admits the private masked-softmax weight marker.
    uint32_t flags = mode == AXIS_REDUCTION_ORDERED ? 0 : 0x80000000u;
    if (mode == AXIS_REDUCTION_MASKED_COMPENSATED) flags |= 0x40000000u;
    uint32_t push[4] = { (uint32_t)output_count, (uint32_t)rank, flags, (uint32_t)initial_bits };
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
        return gpu_dispatch(input, input, output, image, "linea_axis_reduce", push, sizeof(push), 0, 0, prior, saved);
    if (kept_count != output_count || input_count % output_count) return -EINVAL;
    const unsigned long groups = ceil_div(output_count, gpu_workgroup_width);
    push[2] |= (uint32_t)(input_count / output_count);
    if (!input_count || !rank) {
        if (!rank && input_count != 1) return -EINVAL;
        return gpu_dispatch(input, input, output, image, "linea_axis_reduce", push, sizeof(push), groups, 0, prior, saved);
    }

    const long regular_stride = axis_regular_stride(input_shape, kept_shape, rank, input_count);
    if (regular_stride < 0) return regular_stride;
    if (regular_stride) {
        // A contiguous interval of reduced axes is one strided line. Its
        // elements occur in the same row-major fold order as the general case.
        push[1] = (uint32_t)regular_stride;
        struct gpu_native_entry semantic;
        const char *sum_entry = mode == AXIS_REDUCTION_ORDERED ? "linea_ordered_sum" : "linea_compensated_sum";
        if (source->device->native_metal && source->device->native_guarded &&
                native_entry(image.native_entries, sum_entry, &semantic)) {
            long result = native_dispatch_selected((struct gpu_buffer *)(uintptr_t)input,
                (struct gpu_buffer *)(uintptr_t)output, (struct gpu_buffer *)(uintptr_t)input,
                image, semantic, sum_entry, push, sizeof(push), groups, 0, prior, saved);
            if (result != -ENODEV) return result;
        }
        return gpu_dispatch(input, input, output, image, "linea_axis_reduce_regular", push, sizeof(push), groups, 0, prior, saved);
    }

    const unsigned long bytes = rank * 3 * sizeof(uint32_t);
    if (bytes > source->device->properties.limits.maxStorageBufferRange) return -EOVERFLOW;
    uint32_t *geometry = calloc(rank * 3, sizeof(uint32_t));
    if (!geometry) return -ENOMEM;
    unsigned long stride = 1;
    for (unsigned long axis = 0; axis < rank; ++axis) {
        const unsigned long original = rank - 1 - axis;
        const uint32_t extent = (uint32_t)input_shape[original];
        const uint32_t kept = (uint32_t)kept_shape[original];
        geometry[axis * 3] = (uint32_t)stride;
        geometry[axis * 3 + 1] = kept;
        geometry[axis * 3 + 2] = extent / kept;
        stride *= extent;
    }
    const long result = dispatch_with_geometry(input, output, image, "linea_axis_reduce", push, groups, geometry, bytes, prior, saved);
    free(geometry);
    return result;
}

long linea_gpu_reduce_axes(unsigned long input, unsigned long output, unsigned long kernel,
                           unsigned long input_shape_at, unsigned long kept_shape_at,
                           unsigned long rank, unsigned long initial_bits) {
    return submit_reduce_axes(input, output, kernel, input_shape_at, kept_shape_at, rank, initial_bits, AXIS_REDUCTION_ORDERED, NULL, NULL);
}

long linea_gpu_reduce_axes_after(unsigned long predecessor, unsigned long input, unsigned long output,
                                 unsigned long kernel, unsigned long input_shape_at, unsigned long kept_shape_at,
                                 unsigned long rank, unsigned long initial_bits) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    const long result = submit_reduce_axes(input, output, kernel, input_shape_at, kept_shape_at, rank, initial_bits, AXIS_REDUCTION_ORDERED, prior, NULL);
    if (result >= 0) submission_release(prior);
    return result;
}

long linea_gpu_reduce_axes_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                                 unsigned long kernel, unsigned long input_shape_at, unsigned long kept_shape_at,
                                 unsigned long rank, unsigned long initial_bits) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    const long result = submit_reduce_axes(input, output, kernel, input_shape_at, kept_shape_at, rank, initial_bits, AXIS_REDUCTION_ORDERED, NULL, prior);
    if (result >= 0) submission_release(prior);
    return result;
}

long linea_gpu_sum_softmax_weights(unsigned long input, unsigned long output, unsigned long kernel,
                                    unsigned long input_shape_at, unsigned long kept_shape_at, unsigned long rank) {
    return submit_reduce_axes(input, output, kernel, input_shape_at, kept_shape_at, rank, 0, AXIS_REDUCTION_COMPENSATED, NULL, NULL);
}

long linea_gpu_sum_softmax_weights_after(unsigned long predecessor, unsigned long input, unsigned long output, unsigned long kernel,
                                    unsigned long input_shape_at, unsigned long kept_shape_at, unsigned long rank) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    const long result = submit_reduce_axes(input, output, kernel, input_shape_at, kept_shape_at, rank, 0, AXIS_REDUCTION_COMPENSATED, prior, NULL);
    if (result >= 0) submission_release(prior);
    return result;
}

long linea_gpu_sum_masked_softmax_weights_after(unsigned long predecessor, unsigned long input, unsigned long output, unsigned long kernel,
                                    unsigned long input_shape_at, unsigned long kept_shape_at, unsigned long rank) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    const long result = submit_reduce_axes(input, output, kernel, input_shape_at, kept_shape_at, rank, 0, AXIS_REDUCTION_MASKED_COMPENSATED, prior, NULL);
    if (result >= 0) submission_release(prior);
    return result;
}

/* A tile summary never includes the caller's seed. Recursively scanning the
 * summaries exclusively supplies the incoming value for each tile. Only
 * O(count / tile_width) scratch words are live, including the deeper levels. */
enum { scan_width = 256, scan_exclusive = 1, scan_offsets = 2, scan_summary = 4 };

/* Consume the previous stage's submission. The queue acquires a pin on its
 * result before the previous handle is released. A refused enqueue still
 * settles earlier work before the error escapes to the caller. */
static long scan_dispatch(struct gpu_kernel_selection image, unsigned long input, unsigned long right,
                          unsigned long output, uint32_t count, uint32_t mode, uint32_t seed,
                          unsigned long predecessor) {
    const uint32_t push[4] = { count, scan_width, mode, seed };
    const unsigned long tiles = ceil_div(count, scan_width);
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    // The shared tree pays for barriers even on short inputs. Keep a single
    // ordered fold for small scans, including the top of a recursive chain.
    const int cooperative = count >= 128;
    const char *entry = cooperative ? "linea_scan_cooperative" : "linea_scan_words";
    const unsigned long groups = cooperative ? tiles : ceil_div(tiles, gpu_workgroup_width);
    const long result = gpu_dispatch(input, right, output, image, entry, push, sizeof(push),
                                     groups, 0, prior, NULL);
    if (prior) {
        if (result < 0) linea_gpu_submission_drop(predecessor);
        else submission_release(prior);
    }
    return result;
}

static long scan_words(struct gpu_kernel_selection image, unsigned long input, unsigned long output,
                       uint32_t count, uint32_t seed, uint32_t mode, unsigned long predecessor) {
    if (count <= scan_width)
        return scan_dispatch(image, input, input, output, count, mode, seed, predecessor);

    // Each pass initializes its full output. The submission pins these
    // private buffers until the last consumer retires, independently of
    // the source's arena and any other scan in flight.
    struct gpu_device *device = ((struct gpu_buffer *)(uintptr_t)input)->device;
    const uint32_t tiles = (uint32_t)ceil_div(count, scan_width);
    const long summary_handle = private_result_buffer(device, tiles * sizeof(uint32_t));
    if (summary_handle < 0) {
        if (predecessor) linea_gpu_submission_drop(predecessor);
        return summary_handle;
    }
    const unsigned long summaries = (unsigned long)summary_handle;
    const long offset_handle = private_result_buffer(device, tiles * sizeof(uint32_t));
    if (offset_handle < 0) {
        if (predecessor) linea_gpu_submission_drop(predecessor);
        linea_gpu_buffer_drop(summaries);
        return offset_handle;
    }
    const unsigned long offsets = (unsigned long)offset_handle;
    long result = scan_dispatch(image, input, input, summaries, count, scan_summary, 0, predecessor);
    if (result >= 0)
        result = scan_words(image, summaries, offsets, tiles, seed, scan_exclusive, (unsigned long)result);
    if (result >= 0)
        result = scan_dispatch(image, offsets, input, output, count, mode | scan_offsets, seed, (unsigned long)result);
    linea_gpu_buffer_drop(offsets);
    linea_gpu_buffer_drop(summaries);
    return result;
}

long linea_gpu_scan_words(unsigned long input, unsigned long output, unsigned long kernel,
                          unsigned long initial, unsigned long exclusive) {
    const struct gpu_buffer *source = (const struct gpu_buffer *)(uintptr_t)input;
    const struct gpu_buffer *target = (const struct gpu_buffer *)(uintptr_t)output;
    if (!source || !target || source == target || !kernel || source->device != target->device ||
        source->bytes != target->bytes || source->bytes % 4 || initial > UINT32_MAX || exclusive > 1)
        return -EINVAL;
    if (source->bytes > UINT32_MAX) return -EOVERFLOW;
    struct gpu_kernel_selection image;
    const long status = kernel_image(source->device, kernel, allow_scan_words, &image);
    if (status < 0) return status;
    if (image.input_bytes != 4 || image.right_bytes != 4 || image.output_bytes != 4) return -EINVAL;
    image.linear_grid = 1;
    image.tune_workgroup = 0;
    return scan_words(image, input, output, (uint32_t)(source->bytes / 4), (uint32_t)initial,
                      exclusive ? scan_exclusive : 0, 0);
}

/* Map a mask, scan the flags, compact the words and publish the final
 * count as a separate resident scalar. Only the final job escapes. The
 * earlier stages pin their inputs, so the host can retire its temporaries
 * immediately. Scratch allocation and admission failures settle the
 * already queued chain before returning. */
long linea_gpu_compact_pending(unsigned long input, unsigned long mask, unsigned long output,
                               unsigned long count, unsigned long map, unsigned long scan) {
    const struct gpu_buffer *source = (const struct gpu_buffer *)(uintptr_t)input;
    const struct gpu_buffer *selected = (const struct gpu_buffer *)(uintptr_t)mask;
    const struct gpu_buffer *target = (const struct gpu_buffer *)(uintptr_t)output;
    const struct gpu_buffer *length = (const struct gpu_buffer *)(uintptr_t)count;
    if (!source || !selected || !target || !length || !map || !scan ||
        source->device != selected->device || source->device != target->device || source->device != length->device ||
        !source->bytes || source->bytes % 4 || source->bytes != selected->bytes ||
        source->bytes != target->bytes || length->bytes != 4 ||
        buffer_overlap(source, target) || buffer_overlap(selected, target) ||
        buffer_overlap(source, length) || buffer_overlap(selected, length) || buffer_overlap(target, length))
        return -EINVAL;
    if (source->bytes > UINT32_MAX) return -EOVERFLOW;
    struct gpu_kernel_selection scan_image;
    const long status = kernel_image(source->device, scan, allow_scan_words, &scan_image);
    if (status < 0) return status;
    scan_image.linear_grid = 1;
    scan_image.tune_workgroup = 0;
    struct gpu_device *device = source->device;
    const uint32_t words = (uint32_t)(source->bytes / 4);
    const long flags_handle = private_result_buffer(device, source->bytes);
    if (flags_handle < 0) return flags_handle;
    const unsigned long flags = (unsigned long)flags_handle;
    const long ranks_handle = private_result_buffer(device, source->bytes);
    if (ranks_handle < 0) {
        linea_gpu_buffer_drop(flags);
        return ranks_handle;
    }
    const unsigned long ranks = (unsigned long)ranks_handle;
    long result = linea_gpu_map(mask, flags, map, words);
    if (result > 0) result = scan_words(scan_image, flags, ranks, words, 0, 0, (unsigned long)result);
    linea_gpu_buffer_drop(flags);
    if (result > 0) {
        struct gpu_submission *prefix = (struct gpu_submission *)(uintptr_t)result;
        result = submit_compaction(input, ranks, output, prefix);
        if (result > 0) {
            struct gpu_submission *compacted = (struct gpu_submission *)(uintptr_t)result;
            const struct gpu_kernel_selection image = {
                .image = compact_words_image, .bytes = sizeof(compact_words_image),
                NATIVE_ENTRIES(compact_words)
                .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
            };
            const uint32_t push[2] = { words, 1 };
            result = gpu_dispatch(output, ranks, count, image, "linea_compact_count", push, sizeof(push),
                                  1, 0, compacted, prefix);
            if (result < 0) linea_gpu_submission_drop((unsigned long)(uintptr_t)compacted);
            else submission_release(compacted);
            submission_release(prefix);
        } else {
            linea_gpu_submission_drop((unsigned long)(uintptr_t)prefix);
        }
    }
    linea_gpu_buffer_drop(ranks);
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
#if NATIVE_BUILTINS
static const unsigned char maximum_metal_image[] = {
#include <gpu_maximum_metal.inc>
};
#endif

static const unsigned char axis_sort_image[] __attribute__((aligned(4))) = {
#include <gpu_axis_sort.inc>
};
#if NATIVE_BUILTINS
static const unsigned char axis_sort_metal_image[] = {
#include <gpu_axis_sort_metal.inc>
};
#endif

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
        NATIVE_ENTRIES(axis_sort)
        /* The shader publishes each UInt64 coordinate as two i32 words. */
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4,
        .linear_grid = 1, .right_access = gpu_right_write,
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
        NATIVE_ENTRIES(axis_sort)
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
#if NATIVE_BUILTINS
static const unsigned char random_metal_image[] = {
#include <gpu_random_metal.inc>
};
#endif

long linea_gpu_random_uniform(unsigned long output, unsigned long seed, unsigned long stream) {
    return linea_gpu_random_uniform_at(output, seed, stream, 0);
}

static long random_submit(unsigned long output, unsigned long seed, unsigned long stream, unsigned long offset, uint32_t threshold, uint32_t multiplier, int mask) {
    const struct gpu_buffer *target = (const struct gpu_buffer *)(uintptr_t)output;
    if (!target || target->bytes % 4 || stream > UINT32_MAX) return -EINVAL;
    const unsigned long count = target->bytes / 4;
    if (count > UINT32_MAX) return -EOVERFLOW;
    const struct gpu_kernel_selection image = {
        .image = random_image, .bytes = sizeof(random_image),
        NATIVE_ENTRIES(random)
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1, .output_only = 1,
    };
    // Count whole counter blocks including the skipped prefix. Keep the
    // addition wide even for a maximum-sized output starting at lane 3.
    const unsigned long first = offset / 4;
    const uint32_t skip = (uint32_t)(offset % 4);
    const uint32_t blocks = count ? (uint32_t)ceil_div(count + skip, 4) : 0;
    const uint32_t push[8] = {
        (uint32_t)count, (uint32_t)seed, (uint32_t)(seed >> 32), (uint32_t)stream,
        mask ? (uint32_t)offset : (uint32_t)first,
        mask ? (uint32_t)(offset >> 32) : (uint32_t)(first >> 32),
        mask ? threshold : skip, mask ? multiplier : blocks,
    };
    return gpu_dispatch(0, 0, output, image, mask ? "linea_random_dropout_mask" : "linea_random_uniform", push, sizeof(push),
                        ceil_div(blocks, gpu_workgroup_width), 0, NULL, NULL);
}

long linea_gpu_random_uniform_at(unsigned long output, unsigned long seed, unsigned long stream, unsigned long offset) {
    return random_submit(output, seed, stream, offset, 0, 0, 0);
}

long linea_gpu_random_dropout_mask(unsigned long output, unsigned long seed, unsigned long stream, unsigned long offset,
                                   unsigned long threshold, unsigned long multiplier) {
    // Inverted dropout for binary32 probabilities in [0, 1).
    if (threshold > 16777216 || multiplier < 0x3f800000 || multiplier > 0x4b800000) return -EINVAL;
    return random_submit(output, seed, stream, offset, (uint32_t)threshold, (uint32_t)multiplier, 1);
}

static long submit_maximum(unsigned long input, unsigned long output, unsigned long width, unsigned long stride, unsigned long order) {
    struct gpu_buffer *source = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *target = (struct gpu_buffer *)(uintptr_t)output;
    const unsigned long result_bytes = order >= 3 ? 4 : 8;
    if (!source || !target || source == target || source->device != target->device ||
        source->bytes % 4 || target->bytes % result_bytes) return -EINVAL;
    const unsigned long elements = source->bytes / 4;
    const unsigned long lines = target->bytes / result_bytes;
    if (elements > UINT32_MAX || lines > UINT32_MAX / (result_bytes / 4)) return -EOVERFLOW;
    // A classifier launches 64 invocations per row, including padding lanes.
    if (order >= 3 && lines > (UINT64_C(1) << 32) / gpu_workgroup_width) return -EOVERFLOW;
    if (lines) {
        if (!stride || lines % stride || elements % lines || elements / lines != width || !width)
            return -EINVAL;
    } else {
        if (elements) return -EINVAL;
        width = stride = 0;
    }
    // General coordinates occupy two words. Class predictions occupy one.
    const struct gpu_kernel_selection image = {
        .image = maximum_image, .bytes = sizeof(maximum_image),
        NATIVE_ENTRIES(maximum)
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[4] = { (uint32_t)lines, (uint32_t)width, (uint32_t)stride, (uint32_t)order };
    const char *entry = order >= 3 ? "linea_classify_rows" : "linea_argmax";
    const unsigned long groups = order >= 3 ? lines : ceil_div(lines, gpu_workgroup_width);
    return gpu_dispatch(input, input, output, image, entry, push, sizeof(push), groups, 0, NULL, NULL);
}

long linea_gpu_argmax(unsigned long input, unsigned long output, unsigned long width, unsigned long stride, unsigned long order) {
    if (order > 2) return -EINVAL;
    return submit_maximum(input, output, width, stride, order);
}

long linea_gpu_classify_rows(unsigned long input, unsigned long output, unsigned long width, unsigned long last) {
    if (last > 1) return -EINVAL;
    return submit_maximum(input, output, width, 1, 3 + last);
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
        NATIVE_ENTRIES(maximum)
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
    const long result = dispatch_with_geometry(input, output, image, entry, push, groups, metadata, bytes, NULL, NULL);
    free(metadata);
    return result;
}

static const unsigned char concat_image[] __attribute__((aligned(4))) = {
#include <gpu_concat.inc>
};
#if NATIVE_BUILTINS
static const unsigned char concat_metal_image[] = {
#include <gpu_concat_metal.inc>
};
#endif

static long submit_concat(unsigned long left, unsigned long right, unsigned long output,
                          unsigned long left_words, unsigned long right_words,
                          struct gpu_submission *prior, struct gpu_submission *right_prior, int retained_pair) {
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
        NATIVE_ENTRIES(concat)
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1, .retained_pair = retained_pair,
    };
    const uint32_t push[4] = { (uint32_t)count, (uint32_t)left_words, (uint32_t)right_words, 0 };
    return gpu_dispatch(left, right, output, image, "linea_concat", push, sizeof(push),
                        ceil_div(count, gpu_workgroup_width), 0, prior, right_prior);
}

long linea_gpu_concat(unsigned long left, unsigned long right, unsigned long output,
                      unsigned long left_words, unsigned long right_words) {
    return submit_concat(left, right, output, left_words, right_words, NULL, NULL, 0);
}

static long concat_join(unsigned long left_pending, unsigned long right_pending, unsigned long left,
                           unsigned long right, unsigned long output, unsigned long left_words,
                           unsigned long right_words, int retained_pair) {
    if (!left_pending || !right_pending) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)left_pending;
    struct gpu_submission *other = (struct gpu_submission *)(uintptr_t)right_pending;
    const long result = submit_concat(left, right, output, left_words, right_words, prior, other, retained_pair);
    if (result >= 0) {
        submission_release(prior);
        submission_release(other);
    }
    return result;
}

long linea_gpu_concat_join(unsigned long left_pending, unsigned long right_pending, unsigned long left,
                           unsigned long right, unsigned long output, unsigned long left_words,
                           unsigned long right_words) {
    return concat_join(left_pending, right_pending, left, right, output, left_words, right_words, 0);
}

long linea_gpu_concat_retained_pair(unsigned long left_pending, unsigned long right_pending, unsigned long left,
                           unsigned long right, unsigned long output, unsigned long left_words,
                           unsigned long right_words) {
    return concat_join(left_pending, right_pending, left, right, output, left_words, right_words, 1);
}

static const unsigned char pad_image[] __attribute__((aligned(4))) = {
#include <gpu_pad.inc>
};
#if NATIVE_BUILTINS
static const unsigned char pad_metal_image[] = {
#include <gpu_pad_metal.inc>
};
#endif

static long submit_pad(unsigned long input, unsigned long output, unsigned long input_at,
                       unsigned long output_at, unsigned long low_at, unsigned long rank,
                       unsigned long element_bytes, unsigned long fill_bits, struct gpu_submission *saved) {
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
        return submit_copy_strided(input, output, 0, 0, 0, element_bytes, 0, NULL, saved);
    }

    const struct gpu_kernel_selection image = {
        .image = pad_image, .bytes = sizeof(pad_image),
        NATIVE_ENTRIES(pad)
        .input_bytes = 4, .right_bytes = 4, .output_bytes = 4, .linear_grid = 1,
    };
    const uint32_t push[4] = { (uint32_t)output_words, (uint32_t)rank,
                               (uint32_t)(element_bytes / 4), source_count != 0 };
    if (!output_words) {
        if (source_count) return -EINVAL;
        return gpu_dispatch(input, input, output, image, "linea_pad", push, sizeof(push), 0, 0, NULL, saved);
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
                                               ceil_div(output_words, gpu_workgroup_width), metadata, bytes, NULL, saved);
    free(metadata);
    return result;
}

long linea_gpu_pad(unsigned long input, unsigned long output, unsigned long input_at,
                   unsigned long output_at, unsigned long low_at, unsigned long rank,
                   unsigned long element_bytes, unsigned long fill_bits) {
    return submit_pad(input, output, input_at, output_at, low_at, rank, element_bytes, fill_bits, NULL);
}

long linea_gpu_pad_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                            unsigned long input_at, unsigned long output_at, unsigned long low_at,
                            unsigned long rank, unsigned long element_bytes, unsigned long fill_bits) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *saved = (struct gpu_submission *)(uintptr_t)predecessor;
    const long result = submit_pad(input, output, input_at, output_at, low_at, rank, element_bytes, fill_bits, saved);
    if (result >= 0) submission_release(saved);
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
                          unsigned long columns, struct gpu_submission *prior, struct gpu_submission *right_prior, int retained_pair) {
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
    image.retained_pair = retained_pair;
    return gpu_dispatch(left, right, output, image, "linea_matmul", push, 16,
                        ceil_div(cc, gpu_workgroup_width), 0, prior, right_prior);
}

long linea_gpu_matmul(unsigned long left, unsigned long right, unsigned long output,
                      unsigned long kernel, unsigned long rows, unsigned long inner,
                      unsigned long columns) {
    return submit_matmul(left, right, output, kernel, rows, inner, columns, NULL, NULL, 0);
}

static long submit_batched_matmul(unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns,
                                  struct gpu_submission *prior, struct gpu_submission *right_prior, int retained_pair, int layout, int accelerated, int seeded) {
    if (!left || !right || !output || !kernel || (seeded && (layout || accelerated))) return -EINVAL;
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

    if ((layout || seeded) && (image.input_bytes != 4 || image.right_bytes != 4 || image.output_bytes != 4)) return -EINVAL;
    if (seeded) {
        /* A is followed by the output-shaped seed. The generated entry
         * reads exactly that immutable tail, so its combined word index
         * must fit the shader index width. No zero-seeded provider applies. */
        const unsigned long left_count = batches * geometry.left;
        if (count > UINT32_MAX - left_count || a->bytes % 4 || a->bytes / 4 != left_count + count) return -EINVAL;
        image.matrix_minimum = 0;
    }
    image.retained_pair = retained_pair;
    image.matrix_layout = layout;
    image.matrix_accelerated = accelerated;
    const uint32_t push[4] = { (uint32_t)count, (uint32_t)rows, (uint32_t)inner, (uint32_t)columns };
    const char *const entries[] = {"linea_batched_matmul", "linea_batched_matmul_rhs_transposed", "linea_batched_matmul_lhs_transposed", "linea_batched_matmul_both_transposed"};
    return gpu_dispatch(left, right, output, image, seeded ? "linea_batched_matmul_seeded" : entries[layout], push, sizeof(push),
                        ceil_div(count, gpu_workgroup_width), 0, prior, right_prior);
}

long linea_gpu_batched_matmul(unsigned long left, unsigned long right, unsigned long output,
                             unsigned long kernel, unsigned long batches, unsigned long rows,
                             unsigned long inner, unsigned long columns) {
    return submit_batched_matmul(left, right, output, kernel, batches, rows, inner, columns, NULL, NULL, 0, 0, 0, 0);
}

static long batched_matmul_join(unsigned long left_pending, unsigned long right_pending,
                                  unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns, int retained_pair, int layout, int accelerated, int seeded) {
    if (!left_pending || !right_pending) return -EINVAL;
    struct gpu_submission *left_prior = (struct gpu_submission *)(uintptr_t)left_pending;
    struct gpu_submission *right_prior = (struct gpu_submission *)(uintptr_t)right_pending;
    long result = submit_batched_matmul(left, right, output, kernel, batches, rows, inner, columns,
                                       left_prior, right_prior, retained_pair, layout, accelerated, seeded);
    if (result >= 0) {
        submission_release(left_prior);
        submission_release(right_prior);
    }
    return result;
}

long linea_gpu_batched_matmul_join(unsigned long left_pending, unsigned long right_pending,
                                  unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns) {
    return batched_matmul_join(left_pending, right_pending, left, right, output, kernel, batches, rows,
                               inner, columns, 0, 0, 0, 0);
}

long linea_gpu_batched_matmul_retained_pair(unsigned long left_pending, unsigned long right_pending,
                                  unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns) {
    return batched_matmul_join(left_pending, right_pending, left, right, output, kernel, batches, rows,
                               inner, columns, 1, 0, 0, 0);
}

long linea_gpu_batched_matmul_rhs_transposed_join(unsigned long left_pending, unsigned long right_pending,
                                  unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns, unsigned long retained_pair) {
    if (retained_pair > 1) return -EINVAL;
    return batched_matmul_join(left_pending, right_pending, left, right, output, kernel, batches, rows,
                               inner, columns, (int)retained_pair, 1, 0, 0);
}

long linea_gpu_batched_matmul_policy(unsigned long left_pending, unsigned long right_pending,
                                  unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns, unsigned long flags) {
    if (flags > 31 || !!left_pending != !!right_pending || (!left_pending && (flags & 1))) return -EINVAL;
    const int retained = !!(flags & 1), layout = (int)((flags & 2) >> 1) | (int)((flags & 8) >> 2), accelerated = !!(flags & 4);
    const int seeded = !!(flags & 16);
    if (seeded && (layout || accelerated)) return -EINVAL;
    if (left_pending)
        return batched_matmul_join(left_pending, right_pending, left, right, output, kernel, batches, rows,
                                   inner, columns, retained, layout, accelerated, seeded);
    return submit_batched_matmul(left, right, output, kernel, batches, rows, inner, columns,
                                 NULL, NULL, 0, layout, accelerated, seeded);
}

long linea_gpu_matmul_after(unsigned long predecessor, unsigned long left, unsigned long right,
                            unsigned long output, unsigned long kernel, unsigned long rows,
                            unsigned long inner, unsigned long columns) {
    if (!predecessor) return -EINVAL;
    struct gpu_submission *prior = (struct gpu_submission *)(uintptr_t)predecessor;
    long result = submit_matmul(left, right, output, kernel, rows, inner, columns, prior, NULL, 0);
    if (result >= 0) submission_release(prior);
    return result;
}

static long matmul_join(unsigned long left_pending, unsigned long right_pending,
                           unsigned long left, unsigned long right, unsigned long output,
                           unsigned long kernel, unsigned long rows, unsigned long inner,
                           unsigned long columns, int retained_pair) {
    if (!left_pending || !right_pending) return -EINVAL;
    struct gpu_submission *left_prior = (struct gpu_submission *)(uintptr_t)left_pending;
    struct gpu_submission *right_prior = (struct gpu_submission *)(uintptr_t)right_pending;
    long result = submit_matmul(left, right, output, kernel, rows, inner, columns, left_prior, right_prior, retained_pair);
    if (result >= 0) {
        submission_release(left_prior);
        submission_release(right_prior);
    }
    return result;
}

long linea_gpu_matmul_join(unsigned long left_pending, unsigned long right_pending,
                           unsigned long left, unsigned long right, unsigned long output,
                           unsigned long kernel, unsigned long rows, unsigned long inner,
                           unsigned long columns) {
    return matmul_join(left_pending, right_pending, left, right, output, kernel, rows, inner, columns, 0);
}

long linea_gpu_matmul_retained_pair(unsigned long left_pending, unsigned long right_pending,
                           unsigned long left, unsigned long right, unsigned long output,
                           unsigned long kernel, unsigned long rows, unsigned long inner,
                           unsigned long columns) {
    return matmul_join(left_pending, right_pending, left, right, output, kernel, rows, inner, columns, 1);
}
