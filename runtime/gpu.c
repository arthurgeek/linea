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
    X(EnumerateInstanceExtensionProperties) \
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

struct gpu_pipeline {
    VkDescriptorSetLayout set_layout;
    VkPipelineLayout layout;
    VkPipeline pipeline;
    atomic_ulong references;
    const char *entry; /* internal entry-point literal */
    unsigned long image_bytes;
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

struct gpu_device {
    void *library;
    struct gpu_api api;
    VkInstance instance;
    VkPhysicalDevice physical;
    VkDevice logical;
    VkQueue queue;
    uint32_t family;
    enum { f32_software, f32_guarded, f32_native } float_mode;
    int f32_fma;
    VkPhysicalDeviceProperties properties;
    VkPhysicalDeviceMemoryProperties memory;
    pthread_mutex_t references_lock;
    pthread_mutex_t queue_lock;
    pthread_mutex_t pipeline_lock;
    struct gpu_pipeline *pipelines[pipeline_cache_slots];
    unsigned next_pipeline;
    unsigned long references;
    /* Idle slots are guarded by references_lock and own no device reference. */
    struct gpu_recording idle_recordings[recording_cache_slots];
    struct gpu_completion_worker *idle_worker;
    struct gpu_buffer *idle_result;
    struct linea_park storage_changed;
    int terminal;
};

struct gpu_buffer {
    struct gpu_device *device;
    VkBuffer buffer;
    VkDeviceMemory memory;
    void *mapped;
    unsigned long bytes;
    unsigned long references;
    unsigned long in_flight;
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

static void recording_destroy(struct gpu_device *d, struct gpu_recording *r) {
    if (r->fence) d->api.DestroyFence(d->logical, r->fence, NULL);
    if (r->commands) d->api.DestroyCommandPool(d->logical, r->commands, NULL);
    if (r->descriptors) d->api.DestroyDescriptorPool(d->logical, r->descriptors, NULL);
    pipeline_release(d, r->pipeline);
}

static void device_destroy(struct gpu_device *d) {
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
    for (unsigned i = 0; i < pipeline_cache_slots; ++i) pipeline_release(d, d->pipelines[i]);
    if (pthread_mutex_destroy(&d->pipeline_lock) != 0) abort();
    if (d->logical) d->api.DestroyDevice(d->logical, NULL);
    if (d->instance) d->api.DestroyInstance(d->instance, NULL);
    if (d->library) dlclose(d->library);
    if (pthread_mutex_destroy(&d->queue_lock) != 0) abort();
    if (pthread_mutex_destroy(&d->references_lock) != 0) abort();
    linea_park_destroy(&d->storage_changed);
    free(d);
}

static void device_retain(struct gpu_device *d) {
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    if (d->references == ULONG_MAX) abort();
    ++d->references;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
}

void linea_gpu_close(unsigned long device) {
    struct gpu_device *d = (struct gpu_device *)(uintptr_t)device;
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    int last = --d->references == 0;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    if (last) device_destroy(d);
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
    lock_status = pthread_mutex_init(&d->pipeline_lock, NULL);
    if (lock_status != 0) {
        linea_park_destroy(&d->storage_changed);
        pthread_mutex_destroy(&d->queue_lock);
        pthread_mutex_destroy(&d->references_lock);
        free(d);
        return -lock_status;
    }
    d->references = 1;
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
    uint32_t count = 0;
    VkResult r = d->api.EnumerateInstanceExtensionProperties(NULL, &count, NULL);
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    extensions = calloc(count ? count : 1, sizeof(*extensions));
    if (!extensions) { error = -ENOMEM; goto fail; }
    r = d->api.EnumerateInstanceExtensionProperties(NULL, &count, extensions);
    if (r != VK_SUCCESS) { error = gpu_error(r); goto fail; }
    const char *portability = VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME;
    int portable = has_extension(extensions, count, portability);
    free(extensions); extensions = NULL;
    VkApplicationInfo app = { .sType = VK_STRUCTURE_TYPE_APPLICATION_INFO,
        .pApplicationName = "Linea", .apiVersion = VK_API_VERSION_1_2 };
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
    int core_float_controls = d->properties.apiVersion >= VK_API_VERSION_1_2;
    if (core_float_controls || has_extension(extensions, count, float_controls)) {
        VkPhysicalDeviceFloatControlsProperties controls = {
            .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FLOAT_CONTROLS_PROPERTIES };
        VkPhysicalDeviceProperties2 properties = {
            .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, .pNext = &controls };
        d->api.GetPhysicalDeviceProperties2(d->physical, &properties);
        if (controls.shaderRoundingModeRTEFloat32 && controls.shaderSignedZeroInfNanPreserveFloat32) {
            d->float_mode = controls.shaderDenormPreserveFloat32 ? f32_native : f32_guarded;
            if (!core_float_controls) enabled[enabled_count++] = float_controls;
        }
    }
    const char *float_controls2 = VK_KHR_SHADER_FLOAT_CONTROLS_2_EXTENSION_NAME;
    const char *shader_fma = VK_KHR_SHADER_FMA_EXTENSION_NAME;
    VkPhysicalDeviceShaderFmaFeaturesKHR fma = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FMA_FEATURES_KHR };
    VkPhysicalDeviceShaderFloatControls2FeaturesKHR controls2 = {
        .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_FLOAT_CONTROLS_2_FEATURES_KHR, .pNext = &fma };
    if (d->float_mode != f32_software && has_extension(extensions, count, float_controls2) &&
        has_extension(extensions, count, shader_fma)) {
        VkPhysicalDeviceFeatures2 features = {
            .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, .pNext = &controls2 };
        d->api.GetPhysicalDeviceFeatures2(d->physical, &features);
        if (controls2.shaderFloatControls2 && fma.shaderFmaFloat32) {
            d->f32_fma = 1;
            fma.shaderFmaFloat16 = VK_FALSE;
            fma.shaderFmaFloat64 = VK_FALSE;
            enabled[enabled_count++] = float_controls2;
            enabled[enabled_count++] = shader_fma;
        }
    }
    free(extensions); extensions = NULL;
    float priority = 1.0f;
    VkDeviceQueueCreateInfo queue = { .sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
        .queueFamilyIndex = d->family, .queueCount = 1, .pQueuePriorities = &priority };
    VkDeviceCreateInfo device = { .sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
        .pNext = d->f32_fma ? &controls2 : NULL,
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
    if (last && b->reusable_result && b->allocated <= result_cache_limit) {
        if (b->in_flight) abort();
        retired = d->idle_result;
        d->idle_result = b;
    }
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    if (!last) return;
    buffer_destroy(d, retired);
    linea_gpu_close((unsigned long)(uintptr_t)d);
}

static long buffer_new_with_usage(unsigned long device, unsigned long bytes, unsigned long budget, VkBufferUsageFlags usage) {
    struct gpu_device *d = (struct gpu_device *)(uintptr_t)device;
    if (bytes > d->properties.limits.maxStorageBufferRange) return -EOVERFLOW;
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
    b->capacity = bytes ? bytes : 4;
    b->references = 1;
    long error = -ENOMEM;
    VkBufferCreateInfo info = { .sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
        .size = bytes ? bytes : 4, .usage = usage,
        .sharingMode = VK_SHARING_MODE_EXCLUSIVE };
    VkBuffer made_buffer;
    VkResult r = d->api.CreateBuffer(d->logical, &info, NULL, &made_buffer);
    if (r != VK_SUCCESS) { if (r == VK_ERROR_DEVICE_LOST) d->terminal = 1; error = gpu_error(r); goto fail; }
    b->buffer = made_buffer;
    VkMemoryRequirements requirements;
    d->api.GetBufferMemoryRequirements(d->logical, b->buffer, &requirements);
    if (requirements.size > budget || requirements.size > ULONG_MAX) {
        error = -ENOMEM; goto fail;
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
    if (r != VK_SUCCESS) { if (r == VK_ERROR_DEVICE_LOST) d->terminal = 1; error = gpu_error(r); goto fail; }
    b->memory = made_memory;
    r = d->api.BindBufferMemory(d->logical, b->buffer, b->memory, 0);
    if (r != VK_SUCCESS) { if (r == VK_ERROR_DEVICE_LOST) d->terminal = 1; error = gpu_error(r); goto fail; }
    void *made_mapping;
    r = d->api.MapMemory(d->logical, b->memory, 0, VK_WHOLE_SIZE, 0, &made_mapping);
    if (r != VK_SUCCESS) { if (r == VK_ERROR_DEVICE_LOST) d->terminal = 1; error = gpu_error(r); goto fail; }
    b->mapped = made_mapping;
    if ((uintptr_t)b > LONG_MAX) { error = -EOVERFLOW; goto fail; }
    return (long)(uintptr_t)b;
fail:
    linea_gpu_buffer_drop((unsigned long)(uintptr_t)b);
    return error;
}

static long buffer_new(unsigned long device, unsigned long bytes, unsigned long budget) {
    return buffer_new_with_usage(device, bytes, budget, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT);
}

long linea_gpu_buffer_new(unsigned long device, unsigned long bytes) {
    struct gpu_device *d = (struct gpu_device *)(uintptr_t)device;
    linea_park_lock(&d->storage_changed);
    long result = d->terminal ? -EIO : buffer_new(device, bytes, ULONG_MAX);
    linea_park_unlock(&d->storage_changed);
    return result;
}

static unsigned long gcd(unsigned long a, unsigned long b) {
    while (b) { unsigned long rem = a % b; a = b; b = rem; }
    return a;
}
static int view_alignment(struct gpu_device *d, unsigned long *answer) {
    unsigned long alignment = 4;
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
    unsigned long alignment, extent = bytes ? bytes : 4;
    if (extent > d->properties.limits.maxStorageBufferRange || !view_alignment(d, &alignment)) return -EOVERFLOW;
    linea_park_lock(&d->storage_changed);
    long result = -ENOMEM;
    if (d->terminal) { result = -EIO; goto done; }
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
    a->draining = 0; long result = d->terminal ? -EIO : 0;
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

static void buffer_access_end(struct gpu_buffer *b) {
    struct gpu_device *d = b->device;
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    linea_park_unlock(&d->storage_changed);
}

long linea_gpu_buffer_write(unsigned long buffer, const void *source, unsigned long bytes) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)buffer;
    if (bytes > b->bytes) return -EINVAL;
    if (!bytes) return 0;
    if (!buffer_access_begin(b)) return -EBUSY;
    memcpy(b->mapped, source, bytes);
    VkMappedMemoryRange range = cache_range(b, bytes);
    VkResult r = b->device->api.FlushMappedMemoryRanges(b->device->logical, 1, &range);
    buffer_access_end(b);
    return r == VK_SUCCESS ? 0 : gpu_error(r);
}

long linea_gpu_buffer_read(unsigned long buffer, void *destination, unsigned long bytes) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)buffer;
    if (bytes > b->bytes) return -EINVAL;
    if (!bytes) return 0;
    if (!buffer_access_begin(b)) return -EBUSY;
    VkMappedMemoryRange range = cache_range(b, bytes);
    VkResult r = b->device->api.InvalidateMappedMemoryRanges(b->device->logical, 1, &range);
    if (r == VK_SUCCESS) memcpy(destination, b->mapped, bytes);
    buffer_access_end(b);
    return r == VK_SUCCESS ? 0 : gpu_error(r);
}

struct gpu_submission {
    struct linea_park park;
    struct gpu_device *device;
    struct gpu_buffer *input;
    struct gpu_buffer *output;
    struct gpu_buffer *right;
    struct gpu_pipeline *kernel;
    struct gpu_pipeline *classifier;
    struct gpu_pipeline *tiled;
    struct gpu_buffer *dispatch_arguments;
    struct gpu_recording recording;
    unsigned references;
    int done;
    long status;
};

/* Lock order: storage_changed, then references_lock. Neither is held during
 * queue calls, fence waits or Vulkan submission teardown. Each argument occurrence
 * owns one pin; repeated read inputs acquire and release identically. */
static unsigned recording_index(const struct gpu_device *d, const struct gpu_pipeline *pipeline) {
    for (unsigned i = 0; i < recording_cache_slots; ++i) {
        if (d->idle_recordings[i].pipeline == pipeline) return i;
    }
    return recording_cache_slots;
}

static void submission_detach(struct gpu_submission *s, int completed) {
    struct gpu_device *d = s->device;
    if (completed && !s->classifier) {
        struct gpu_recording evicted = {0};
        if (pthread_mutex_lock(&d->references_lock) != 0) abort();
        if (recording_index(d, s->kernel) == recording_cache_slots) {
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
    pipeline_release(d, s->classifier);
    pipeline_release(d, s->tiled);
    s->kernel = s->classifier = s->tiled = NULL;
    if (s->dispatch_arguments) {
        linea_gpu_buffer_drop((unsigned long)(uintptr_t)s->dispatch_arguments);
        s->dispatch_arguments = NULL;
    }
    linea_park_lock(&d->storage_changed);
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    struct gpu_buffer *buffers[3] = {s->input, s->output, s->right};
    for (unsigned i = 0; i < 3; ++i) {
        if (!buffers[i]->in_flight) abort();
        --buffers[i]->in_flight;
        if (buffers[i]->arena) { if (!buffers[i]->arena->pending) abort(); --buffers[i]->arena->pending; }
    }
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    for (unsigned i = 0; i < 3; ++i) linea_gpu_buffer_drop((unsigned long)(uintptr_t)buffers[i]);
    s->input = NULL; s->output = NULL; s->right = NULL;
    linea_unpark(&d->storage_changed);
    linea_park_unlock(&d->storage_changed);
}
static void submission_release(struct gpu_submission *s) {
    linea_park_lock(&s->park);
    int last = --s->references == 0;
    linea_park_unlock(&s->park);
    if (!last) return;
    struct gpu_device *d = s->device;
    linea_park_destroy(&s->park); free(s);
    linea_gpu_close((unsigned long)(uintptr_t)d);
}

static int complete_submission(struct gpu_completion_worker *worker, struct gpu_submission *s) {
    struct gpu_device *d = s->device;
    if (s->status == 0) {
        VkResult r = d->api.WaitForFences(d->logical, 1, &s->recording.fence, VK_TRUE, UINT64_MAX);
        /* Only completion or device loss permits destruction of resources
         * referenced by submitted commands. Other results leave completion
         * indeterminate: abort the process without clearing in-flight state or
         * freeing queued resources. Retrying or reporting a recoverable error
         * would require a separate proof that commands no longer use them. */
        if (r != VK_SUCCESS && r != VK_ERROR_DEVICE_LOST) abort();
        s->status = r == VK_SUCCESS ? 0 : gpu_error(r);
        if (r == VK_ERROR_DEVICE_LOST) { linea_park_lock(&d->storage_changed); d->terminal = 1; linea_park_unlock(&d->storage_changed); }
    }
    int completed = s->status == 0;
    submission_detach(s, completed);
    int retained = 0;
    if (completed) {
        if (pthread_mutex_lock(&d->references_lock) != 0) abort();
        retained = d->idle_worker == NULL;
        if (retained) d->idle_worker = worker;
        if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    }
    linea_park_lock(&s->park);
    s->done = 1;
    linea_unpark(&s->park);
    linea_park_unlock(&s->park);
    submission_release(s);
    return retained;
}

static void *submission_complete(void *argument) {
    struct gpu_completion_worker *worker = argument;
    for (;;) {
        linea_park_lock(&worker->park);
        while (!worker->job && !worker->stopping) (void)linea_park(&worker->park, 0);
        struct gpu_submission *s = worker->job;
        worker->job = NULL;
        linea_park_unlock(&worker->park);
        if (!s || !complete_submission(worker, s)) break;
    }
    linea_park_destroy(&worker->park);
    free(worker);
    return NULL;
}

/* Reserve an idle worker or create one before queuing commands. Each pending
 * submission has its own waiter, including independent arena submissions. */
static int acquire_completion_worker(struct gpu_device *d, struct gpu_completion_worker **result) {
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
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
    unsigned long ae = a->bytes ? a->bytes : 4, be = b->bytes ? b->bytes : 4;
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

static VkResult acquire_pipeline(struct gpu_device *d, const void *image, unsigned long image_bytes,
                                 const char *entry, struct gpu_pipeline **out) {
    if (pthread_mutex_lock(&d->pipeline_lock) != 0) abort();
    struct gpu_pipeline *p = NULL, *evicted = NULL;
    VkResult result = VK_SUCCESS;
    for (unsigned i = 0; i < pipeline_cache_slots; ++i) {
        p = d->pipelines[i];
        if (p && p->image_bytes == image_bytes && strcmp(entry, p->entry) == 0 &&
            memcmp(image, p->image, image_bytes) == 0) break;
        p = NULL;
    }
    if (!p) {
        result = make_pipeline(d, image, image_bytes, entry, &p);
        if (result == VK_SUCCESS) {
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
    unsigned long bytes;
    int linear_grid;
    int classified_matrix;
};

static unsigned long ceil_div(unsigned long count, unsigned long divisor) {
    return count / divisor + (count % divisor != 0);
}

/* The shader flattens this rectangle to unsigned 32-bit indices. Compact
 * the rectangle to limit padding; near the address limit, power-of-two
 * rows divide the largest representable invocation count exactly. */
static int dispatch_grid(unsigned long groups, uint32_t max_x, uint32_t max_y,
                         int linear_grid, uint32_t *x, uint32_t *y) {
    *y = 1;
    if (groups <= max_x) { *x = (uint32_t)groups; return 1; }
    if (!linear_grid || !max_x) return 0;
    unsigned long rows = ceil_div(groups, max_x);
    unsigned long columns = ceil_div(groups, rows);
    const uint64_t max_groups = (UINT64_C(1) << 32) / gpu_workgroup_width;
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

static void write_dispatch_descriptors(struct gpu_device *d, VkDescriptorSet set, struct gpu_buffer *const buffers[3]) {
    VkDescriptorBufferInfo buffer_info[3];
    VkWriteDescriptorSet writes[3];
    for (uint32_t i = 0; i < 3; ++i) {
        buffer_info[i] = (VkDescriptorBufferInfo){ .buffer = buffers[i]->buffer, .offset = buffers[i]->offset,
            .range = buffers[i]->bytes ? buffers[i]->bytes : 4 };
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

static void record_classified_matrix(struct gpu_submission *s, VkCommandBuffer command, VkDescriptorSet classifier_set,
                                     VkDescriptorSet matrix_set, const uint32_t push[4],
                                     uint32_t scan_x, uint32_t scan_y, uint32_t fast_x, uint32_t fast_y,
                                     uint32_t exact_x, uint32_t exact_y) {
    struct gpu_device *d = s->device;
    VkBuffer buffer = s->dispatch_arguments->buffer;
    const uint32_t initial[matrix_indirect_words] = { fast_x, fast_y, 1, 0, exact_y, 1, exact_x };
    d->api.CmdUpdateBuffer(command, buffer, 0, sizeof(initial), initial);
    VkMemoryBarrier initialize = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT,
        .dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_INDIRECT_COMMAND_READ_BIT };
    d->api.CmdPipelineBarrier(command, VK_PIPELINE_STAGE_TRANSFER_BIT,
        VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT, 0, 1, &initialize, 0, NULL, 0, NULL);
    const uint32_t scan[4] = { push[1] * push[2], push[2] * push[3], 0, 0 };
    bind_dispatch(d, command, s->classifier, classifier_set, scan, 8);
    d->api.CmdDispatch(command, scan_x, scan_y, 1);
    VkMemoryBarrier classified = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT, .dstAccessMask = VK_ACCESS_INDIRECT_COMMAND_READ_BIT };
    d->api.CmdPipelineBarrier(command, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_PIPELINE_STAGE_DRAW_INDIRECT_BIT,
        0, 1, &classified, 0, NULL, 0, NULL);
    bind_dispatch(d, command, s->tiled, matrix_set, push, 16);
    d->api.CmdDispatchIndirect(command, buffer, 0);
    bind_dispatch(d, command, s->kernel, matrix_set, push, 16);
    d->api.CmdDispatchIndirect(command, buffer, matrix_exact_offset);
}

static VkResult acquire_recording(struct gpu_submission *s) {
    struct gpu_device *d = s->device;
    struct gpu_recording *r = &s->recording;
    if (!s->classifier) {
        if (pthread_mutex_lock(&d->references_lock) != 0) abort();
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
    const uint32_t set_count = s->classifier ? 2u : 1u;
    VkDescriptorPoolSize pool_size = { .type = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = set_count * 3 };
    VkDescriptorPoolCreateInfo pool_info = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
        .maxSets = set_count, .poolSizeCount = 1, .pPoolSizes = &pool_size };
    VkDescriptorPool descriptors;
    VkResult status = d->api.CreateDescriptorPool(d->logical, &pool_info, NULL, &descriptors);
    if (status != VK_SUCCESS) return status;
    r->descriptors = descriptors;
    const VkDescriptorSetLayout layouts[2] = { s->kernel->set_layout,
        s->classifier ? s->classifier->set_layout : VK_NULL_HANDLE };
    VkDescriptorSetAllocateInfo allocate = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
        .descriptorPool = r->descriptors, .descriptorSetCount = set_count, .pSetLayouts = layouts };
    status = d->api.AllocateDescriptorSets(d->logical, &allocate, r->sets);
    if (status != VK_SUCCESS) return status;
    VkCommandPoolCreateInfo command_info = { .sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
        .flags = s->classifier ? 0 : VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, .queueFamilyIndex = d->family };
    VkCommandPool commands;
    status = d->api.CreateCommandPool(d->logical, &command_info, NULL, &commands);
    if (status != VK_SUCCESS) return status;
    r->commands = commands;
    VkCommandBufferAllocateInfo command_allocate = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
        .commandPool = r->commands, .level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 1 };
    return d->api.AllocateCommandBuffers(d->logical, &command_allocate, &r->command);
}

/* One command path owns layouts, synchronization and completion for every
 * kernel kind. Repeated input handles deliberately acquire repeated references
 * and in-flight counts, so aliased matrix operands have symmetric settlement. */
static long gpu_dispatch(unsigned long input, unsigned long right, unsigned long output,
                         struct gpu_kernel_selection kernel, const char *entry,
                         const uint32_t push_words[4], uint32_t push_bytes, unsigned long groups,
                         uint32_t grid_rows) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)right;
    struct gpu_device *d = a->device;
    if (b->device != d || c->device != d || buffer_overlap(a, b) || buffer_overlap(c, b) ||
        !kernel.image || kernel.bytes < 20 || kernel.bytes % 4 || (uintptr_t)kernel.image % 4) return -EINVAL;
    uint32_t dispatch_x, dispatch_y;
    const uint32_t max_x = d->properties.limits.maxComputeWorkGroupCount[0];
    const uint32_t max_y = d->properties.limits.maxComputeWorkGroupCount[1];
    if (grid_rows) {
        if (groups > max_x || grid_rows > max_y) return -EOVERFLOW;
        dispatch_x = (uint32_t)groups;
        dispatch_y = grid_rows;
    } else if (!dispatch_grid(groups, max_x, max_y, kernel.linear_grid, &dispatch_x, &dispatch_y)) {
        return -EOVERFLOW;
    }
    if (d->properties.limits.maxComputeWorkGroupInvocations < gpu_workgroup_width ||
        d->properties.limits.maxComputeWorkGroupSize[0] < gpu_workgroup_width) return -EOVERFLOW;
    uint32_t scan_x, scan_y, fast_x, fast_y;
    int classified = 0;
    if (kernel.classified_matrix) {
        const unsigned long left_words = (unsigned long)push_words[1] * push_words[2];
        const unsigned long right_words = (unsigned long)push_words[2] * push_words[3];
        const unsigned long scan = left_words > right_words ? left_words : right_words;
        classified = dispatch_grid(ceil_div(scan, gpu_workgroup_width), max_x, max_y, 1, &scan_x, &scan_y) &&
            dispatch_grid(push_words[0] / matrix_cells_per_tile, max_x, max_y, 1, &fast_x, &fast_y);
    }
    struct gpu_buffer *buffers[3] = { a, b, c };
    struct gpu_submission *s = calloc(1, sizeof(*s));
    if (!s) return -ENOMEM;
    if ((uintptr_t)s > LONG_MAX) { free(s); return -EOVERFLOW; }
    int status = linea_park_init(&s->park);
    if (status != 0) { free(s); return -status; }
    s->input = a;
    s->output = b;
    s->right = c;
    s->references = 1;
    s->device = d; device_retain(d);
    linea_park_lock(&d->storage_changed);
    if (d->terminal || (a->arena && a->arena->draining) || (b->arena && b->arena->draining) || (c->arena && c->arena->draining)) {
        long rejected = d->terminal ? -EIO : -EBUSY;
        linea_park_unlock(&d->storage_changed); submission_release(s); return rejected;
    }
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    for (unsigned i = 0; i < 3; ++i) {
        if (buffers[i]->in_flight == ULONG_MAX || buffers[i]->references == ULONG_MAX) abort();
        ++buffers[i]->in_flight;
        if (buffers[i]->arena) {
            if (buffers[i]->arena->pending == ULONG_MAX) abort();
            ++buffers[i]->arena->pending;
        } else ++buffers[i]->references;
    }
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    linea_park_unlock(&d->storage_changed);
    if (!groups) { submission_detach(s, 0); s->done = 1; return (long)(uintptr_t)s; }
    long error = -EIO;
    VkResult r;
#define GPU_CHECK(expr) do { r = (expr); if (r != VK_SUCCESS) { if (r == VK_ERROR_DEVICE_LOST) { linea_park_lock(&d->storage_changed); d->terminal = 1; linea_park_unlock(&d->storage_changed); } error = gpu_error(r); goto fail; } } while (0)
    GPU_CHECK(acquire_pipeline(d, kernel.image, kernel.bytes, entry, &s->kernel));
    if (classified) {
        GPU_CHECK(acquire_pipeline(d, kernel.image, kernel.bytes, "linea_matmul_classify", &s->classifier));
        GPU_CHECK(acquire_pipeline(d, kernel.image, kernel.bytes, "linea_matmul_tiled", &s->tiled));
        linea_park_lock(&d->storage_changed);
        long scratch = d->terminal ? -EIO : buffer_new_with_usage((uintptr_t)d, matrix_indirect_words * sizeof(uint32_t),
            ULONG_MAX, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT | VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT);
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
    write_dispatch_descriptors(d, sets[0], buffers);
    if (classified) {
        struct gpu_buffer *classifier_buffers[3] = { a, s->dispatch_arguments, c };
        write_dispatch_descriptors(d, sets[1], classifier_buffers);
    }
    VkMemoryBarrier before = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_HOST_WRITE_BIT | VK_ACCESS_SHADER_WRITE_BIT,
        .dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT };
    d->api.CmdPipelineBarrier(command, VK_PIPELINE_STAGE_HOST_BIT | VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
        VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 0, 1, &before, 0, NULL, 0, NULL);
    if (classified) {
        record_classified_matrix(s, command, sets[1], sets[0], push_words, scan_x, scan_y,
                                 fast_x, fast_y, dispatch_x, dispatch_y);
    } else {
        bind_dispatch(d, command, s->kernel, sets[0], push_words, push_bytes);
        d->api.CmdDispatch(command, dispatch_x, dispatch_y, 1);
    }
    VkMemoryBarrier after = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER,
        .srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT, .dstAccessMask = VK_ACCESS_HOST_READ_BIT };
    d->api.CmdPipelineBarrier(command, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_PIPELINE_STAGE_HOST_BIT,
        0, 1, &after, 0, NULL, 0, NULL);
    GPU_CHECK(d->api.EndCommandBuffer(command));
    if (!s->recording.fence) {
        VkFenceCreateInfo fence_info = { .sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
        VkFence fence;
        GPU_CHECK(d->api.CreateFence(d->logical, &fence_info, NULL, &fence));
        s->recording.fence = fence;
    }
    struct gpu_completion_worker *worker;
    status = acquire_completion_worker(d, &worker);
    if (status != 0) { error = -status; goto fail; }
    s->references = 2;
    VkSubmitInfo submit = { .sType = VK_STRUCTURE_TYPE_SUBMIT_INFO,
        .commandBufferCount = 1, .pCommandBuffers = &command };
    if (pthread_mutex_lock(&d->queue_lock) != 0) abort();
    r = d->api.QueueSubmit(d->queue, 1, &submit, s->recording.fence);
    if (pthread_mutex_unlock(&d->queue_lock) != 0) abort();
    if (r != VK_SUCCESS) s->status = gpu_error(r);
    if (r == VK_ERROR_DEVICE_LOST) { linea_park_lock(&d->storage_changed); d->terminal = 1; linea_park_unlock(&d->storage_changed); }
    linea_park_lock(&worker->park);
    worker->job = s;
    linea_unpark(&worker->park);
    linea_park_unlock(&worker->park);
    if (r == VK_SUCCESS) return (long)(uintptr_t)s;
    error = gpu_error(r);
    submission_release(s);
    return error;
fail:
    submission_detach(s, 0);
    submission_release(s);
    return error;
#undef GPU_CHECK
}

static long submit_map(unsigned long input, unsigned long output, struct gpu_kernel_selection kernel,
                       unsigned long count) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    if (count > UINT32_MAX || count > a->bytes / 4 || count > b->bytes / 4) return -EINVAL;
    const uint32_t push[4] = { (uint32_t)count, 0, 0, 0 };
    return gpu_dispatch(input, input, output, kernel, "linea_map", push, 4, ceil_div(count, gpu_workgroup_width), 0);
}

long linea_gpu_submit(unsigned long input, unsigned long output, const void *image,
                      unsigned long image_bytes, unsigned long count) {
    return submit_map(input, output, (struct gpu_kernel_selection){ .image = image, .bytes = image_bytes }, count);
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
    if (d->terminal) { linea_park_unlock(&d->storage_changed); return -EIO; }
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    struct gpu_buffer *cached = d->idle_result;
    if (cached && cached->bytes == bytes) {
        d->idle_result = NULL;
        cached->references = 1;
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

long linea_gpu_download_owned(unsigned long buffer, unsigned long bytes) {
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)buffer;
    if (bytes > b->bytes) return -EINVAL;
    unsigned long reserved = bytes ? bytes : 1;
    unsigned long at = linea_alloc_for_overwrite(reserved);
    if (!at) return -ENOMEM;
    long status = at <= LONG_MAX ? linea_gpu_buffer_read(buffer, (void *)(uintptr_t)at, bytes) : -EOVERFLOW;
    if (status < 0) {
        linea_free(at, reserved, 8);
        return status;
    }
    return (long)at;
}

static int kernel_image(struct gpu_device *d, unsigned long handle, unsigned long kind,
                        struct gpu_kernel_selection *selected) {
    const struct linea_gpu_kernel *kernel = (const struct linea_gpu_kernel *)(uintptr_t)handle;
    if ((kernel->kind & ~(LINEA_GPU_KERNEL_VARIANTS | LINEA_GPU_KERNEL_FMA_VARIANTS | LINEA_GPU_KERNEL_LINEAR_GRID | LINEA_GPU_KERNEL_CLASSIFIED_MATRIX)) != kind) return 0;
    struct linea_gpu_image image = { kernel->image, kernel->bytes };
    int classified = 0;
    if (kernel->kind & LINEA_GPU_KERNEL_VARIANTS) {
        const struct linea_gpu_kernel_variants *variants = (const struct linea_gpu_kernel_variants *)kernel;
        if (d->float_mode == f32_native && variants->native.image) image = variants->native;
        else if (d->float_mode >= f32_guarded && variants->guarded.image) image = variants->guarded;
        if (d->f32_fma && (kernel->kind & LINEA_GPU_KERNEL_FMA_VARIANTS)) {
            const struct linea_gpu_kernel_fma_variants *fma = (const struct linea_gpu_kernel_fma_variants *)kernel;
            if (d->float_mode == f32_native && fma->native_fma.image) image = fma->native_fma;
            else if (d->float_mode == f32_guarded && fma->guarded_fma.image) {
                image = fma->guarded_fma;
                classified = kind == 2 && (kernel->kind & LINEA_GPU_KERNEL_CLASSIFIED_MATRIX);
            }
        }
    }
    *selected = (struct gpu_kernel_selection){ .image = image.image, .bytes = image.bytes,
        .linear_grid = !!(kernel->kind & LINEA_GPU_KERNEL_LINEAR_GRID), .classified_matrix = classified };
    return 1;
}

long linea_gpu_map(unsigned long input, unsigned long output, unsigned long kernel, unsigned long count) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    if (!kernel_image(a->device, kernel, 0, &image)) return -EINVAL;
    return submit_map(input, output, image, count);
}

long linea_gpu_reduce(unsigned long input, unsigned long output, unsigned long kernel,
                      unsigned long count, unsigned long initial_bits) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    if (!kernel_image(a->device, kernel, 1, &image) || count > UINT32_MAX || initial_bits > UINT32_MAX ||
        count > a->bytes / 4 || b->bytes < 4) return -EINVAL;
    const uint32_t push[4] = { (uint32_t)count, (uint32_t)initial_bits, 0, 0 };
    return gpu_dispatch(input, input, output, image, "linea_reduce", push, 8, 1, 0);
}

long linea_gpu_map_uniform(unsigned long input, unsigned long output, unsigned long kernel,
                           unsigned long count, unsigned long uniform_bits) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)output;
    if (!kernel_image(a->device, kernel, 1, &image) || count > UINT32_MAX || uniform_bits > UINT32_MAX ||
        count > a->bytes / 4 || count > b->bytes / 4) return -EINVAL;
    const uint32_t push[4] = { (uint32_t)count, (uint32_t)uniform_bits, 0, 0 };
    return gpu_dispatch(input, input, output, image, "linea_uniform", push, 8,
                        ceil_div(count, gpu_workgroup_width), 0);
}

long linea_gpu_zip(unsigned long left, unsigned long right, unsigned long output,
                   unsigned long kernel, unsigned long count) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)left;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)right;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)output;
    if (count > UINT32_MAX || count > a->bytes / 4 || count > b->bytes / 4 || count > c->bytes / 4) return -EINVAL;
    if (!kernel_image(a->device, kernel, 1, &image) &&
        !kernel_image(a->device, kernel, LINEA_GPU_KERNEL_ZIP_WORDS, &image)) return -EINVAL;
    const uint32_t push[4] = { (uint32_t)count, 0, 0, 0 };
    return gpu_dispatch(left, right, output, image, "linea_zip", push, 4,
                        ceil_div(count, gpu_workgroup_width), 0);
}

long linea_gpu_outer_words(unsigned long columns, unsigned long rows, unsigned long output,
                           unsigned long kernel, unsigned long width, unsigned long height) {
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)columns;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)rows;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)output;
    if (width > UINT32_MAX || height > UINT32_MAX || (width && height > UINT32_MAX / width)) return -EOVERFLOW;
    const unsigned long count = width * height;
    if (width > a->bytes / 4 || height > b->bytes / 4 || count > c->bytes / 4) return -EINVAL;
    struct gpu_kernel_selection image;
    if (!kernel_image(a->device, kernel, LINEA_GPU_KERNEL_ZIP_WORDS, &image)) return -EINVAL;
    const uint32_t push[4] = { (uint32_t)width, (uint32_t)height, 0, 0 };
    const unsigned long column_groups = ceil_div(width, gpu_workgroup_width);
    if (count && column_groups <= a->device->properties.limits.maxComputeWorkGroupCount[0] &&
        height <= a->device->properties.limits.maxComputeWorkGroupCount[1])
        return gpu_dispatch(columns, rows, output, image, "linea_outer_words", push, 8, column_groups, (uint32_t)height);
    return gpu_dispatch(columns, rows, output, image, "linea_outer_words_flat", push, 8,
                        ceil_div(count, gpu_workgroup_width), 0);
}

long linea_gpu_matmul(unsigned long left, unsigned long right, unsigned long output,
                      unsigned long kernel, unsigned long rows, unsigned long inner,
                      unsigned long columns) {
    struct gpu_kernel_selection image;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)left;
    struct gpu_buffer *b = (struct gpu_buffer *)(uintptr_t)right;
    struct gpu_buffer *c = (struct gpu_buffer *)(uintptr_t)output;
    if (!kernel_image(a->device, kernel, 2, &image)) return -EINVAL;
    if (rows > UINT32_MAX || inner > UINT32_MAX || columns > UINT32_MAX ||
        (inner && rows > UINT32_MAX / inner) ||
        (columns && inner > UINT32_MAX / columns) ||
        (columns && rows > UINT32_MAX / columns)) return -EOVERFLOW;
    const unsigned long ac = rows * inner, bc = inner * columns, cc = rows * columns;
    if (ac > a->bytes / 4 || bc > b->bytes / 4 || cc > c->bytes / 4) return -EINVAL;
    // The measured benefit begins at large aligned problems. The portable
    // one-output entry handles small or unaligned shapes on all profiles.
    image.classified_matrix = image.classified_matrix && rows >= 512 && inner >= 512 && columns >= 512 &&
        rows % matrix_tile_width == 0 && columns % matrix_tile_width == 0;
    const uint32_t push[4] = { (uint32_t)cc, (uint32_t)rows, (uint32_t)inner, (uint32_t)columns };
    return gpu_dispatch(left, right, output, image, "linea_matmul", push, 16,
                        ceil_div(cc, gpu_workgroup_width), 0);
}
