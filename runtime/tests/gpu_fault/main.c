#define _POSIX_C_SOURCE 200809L
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>
#include <dlfcn.h>
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <signal.h>
#include <sys/wait.h>
#include <sys/resource.h>
#include <unistd.h>
#include "../../fiber.h"
#include "../../loop.h"
#include "../../park.h"
#include "../../task.h"

/* Substitute the dynamic loader and failure-capable CPU resource constructors,
 * and observe production abort before calling the real abort. Park/task/fiber
 * remain the actual runtime, including synchronization and context switches. */
static void *test_dlopen(const char *, int);
static void *test_dlsym(void *, const char *);
static int test_dlclose(void *);
static void *test_calloc(size_t, size_t);
static void test_free(void *);
static int test_mutex_init(pthread_mutex_t *, const pthread_mutexattr_t *);
static int test_mutex_destroy(pthread_mutex_t *);
static int test_attr_init(pthread_attr_t *);
static int test_attr_setdetachstate(pthread_attr_t *, int);
static int test_attr_destroy(pthread_attr_t *);
static int test_clock_gettime(clockid_t, struct timespec *);
static int test_gpu_park(struct linea_park *, unsigned long);
static int test_thread_create(pthread_t *, const pthread_attr_t *, void *(*)(void *), void *);
static void test_abort(void) __attribute__((noreturn));
#undef LINEA_VULKAN_LIBRARY
#define LINEA_VULKAN_LIBRARY "/missing-build-host/libvulkan-test"
#define dlopen test_dlopen
#define dlsym test_dlsym
#define dlclose test_dlclose
#define calloc test_calloc
#define free test_free
#define pthread_mutex_init test_mutex_init
#define pthread_mutex_destroy test_mutex_destroy
#define pthread_attr_init test_attr_init
#define pthread_attr_setdetachstate test_attr_setdetachstate
#define pthread_attr_destroy test_attr_destroy
#define pthread_create test_thread_create
#define clock_gettime test_clock_gettime
#define linea_park(park, timeout) test_gpu_park((park), (timeout))
#define abort test_abort
#include "../../gpu.c"
#undef abort
#undef linea_park
#undef dlopen
#undef dlsym
#undef dlclose
#undef calloc
#undef free
#undef pthread_mutex_init
#undef pthread_mutex_destroy
#undef pthread_attr_init
#undef pthread_attr_setdetachstate
#undef pthread_attr_destroy
#undef pthread_create
#undef clock_gettime

#define REQUIRE(condition) do { if (!(condition)) { fprintf(stderr, "GPU fault: %s:%d: %s\n", __FILE__, __LINE__, #condition); _Exit(1); } } while (0)
#define ID(handle) ((unsigned)(uintptr_t)(handle))
#define HANDLE(type, id) ((type)(uintptr_t)(id))
enum object_kind { INSTANCE=1, DEVICE, BUFFER, MEMORY, SHADER, SET_LAYOUT, PIPELINE_LAYOUT, PIPELINE, DESCRIPTOR_POOL, DESCRIPTOR_SET, COMMAND_POOL, COMMAND_BUFFER, FENCE };
struct object { unsigned kind, owner, bound, barriers, pipeline; int alive, mapped, signaled; VkDeviceSize size, requirements; unsigned char *bytes; VkDescriptorBufferInfo bindings[3]; int pending;
    unsigned dispatch_count, dispatch_sets[LINEA_GPU_PIPELINE_BATCH_LIMIT], dispatch_pipelines[LINEA_GPU_PIPELINE_BATCH_LIMIT], indirect_buffer, local_width;
    unsigned dispatch_elements[LINEA_GPU_PIPELINE_BATCH_LIMIT], dispatch_groups[LINEA_GPU_PIPELINE_BATCH_LIMIT];
    unsigned dispatch_rows[LINEA_GPU_PIPELINE_BATCH_LIMIT];
    unsigned classifier_pass, classifier_barrier;
    VkBufferUsageFlags usage;
};
enum { fake_object_limit = 16384, fake_allocation_limit = 8192 };
struct fake_state {
    struct object objects[fake_object_limit];
    void *allocations[fake_allocation_limit];
    pthread_mutex_t *mutexes[8];
    unsigned next, live, cpu_live, cpu_calls, mutex_live, mutex_calls, attr_live;
    unsigned fail_cpu, fail_mutex, dlsym_calls, fail_symbol, thread_calls;
    const char *fail_name, *fail_host;
    unsigned fail_nth, named_calls;
    VkResult fail_result, wait_result;
    unsigned loader_calls, memory_calls;
    VkDeviceSize requirement_round, requirement_extra, descriptor_align, atom;
    VkMappedMemoryRange last_flush, last_invalidate;
    uint32_t loader_version, device_version, application_version;
    int float_extension, subset_extension, enabled_float_extension, enabled_subset;
    int controls2_extension, fma_extension, enabled_controls2, enabled_fma;
    VkBool32 rte, preserve_special, preserve_denorm, controls2, fma32;
    VkBool32 float64, int64, rte64, preserve_special64, preserve_denorm64;
    VkShaderFloatControlsIndependence denorm_independence, rounding_independence;
    VkBool32 enabled_float64, enabled_int64;
    uint32_t push_words[4], push_bytes;
    unsigned features_queries;
    unsigned controls_queries;
    uint32_t shader_bound;
    uint32_t group_limit_x, group_limit_y, dispatched_x, dispatched_y, max_local_width, launched_width;
    unsigned classifier_reject, indirect_calls;
    int map_batch, inspect_pipeline, mixed_classification;
    unsigned classifier_host_barriers;
    unsigned pipeline_dispatches;
    int hold_matrix_recording, matrix_recorded, resume_matrix_recording;
    unsigned queue_submits;
    uint32_t storage_limit;
    uint64_t plan_clock, regular_ns, classified_ns, combined_ns, matrix_observation_ns, matrix_pipeline_ns;
    uint64_t local_ns[3], materialized_local_ns[3];
    unsigned refused_width, refused_width_attempts;
    size_t shader_bytes;
    int standard_only, pinned_only;
    int library_live, fail_loader, no_devices, unsuitable_device, no_queues, no_host_memory;
    int allow_completion, wait_entered, gpu_pending, partial_pipeline;
    int selective_completion, fence_entered[fake_object_limit], fence_allowed[fake_object_limit];
    VkResult fence_results[fake_object_limit];
    int about_wait, cpu_progress, gpu_done;
    void *paused_free;
    int entered_free, release_free;
    int teardown_gate, teardown_entered, allow_teardown, reset_entered, reset_done;
    int monitor_host, allow_host, host_guarded, submit_host_overlap;
    unsigned host_entries, host_active, host_peak, host_workers;
    pthread_mutex_t *host_reference_lock;
    pthread_t gpu_carrier, cpu_carrier;
    pthread_t credit_caller;
    int watch_credit, credit_parked, credit_returned;
    struct linea_park *admission_park;
    pthread_t older_credit_caller;
    unsigned admission_parks, admission_count;
    int delay_older_credit, older_credit_delayed;
    unsigned admitted[2];
};
static struct fake_state state;
static pthread_mutex_t state_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t state_changed = PTHREAD_COND_INITIALIZER;
static unsigned cases;
static unsigned long expected_loop;
static pthread_mutex_t watchdog_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t watchdog_changed = PTHREAD_COND_INITIALIZER;
static int watchdog_finished;
static const uint32_t image_words[5] = {0x07230203, 0x00010300, 0, 1, 0};
static void lock_state(void) { REQUIRE(pthread_mutex_lock(&state_lock) == 0); }
static void unlock_state(void) { REQUIRE(pthread_mutex_unlock(&state_lock) == 0); }
static void changed(void) { REQUIRE(pthread_cond_broadcast(&state_changed) == 0); }
static struct timespec deadline(void) {
    struct timespec end; REQUIRE(clock_gettime(CLOCK_REALTIME, &end) == 0); end.tv_sec += 10; return end;
}
static void wait_changed(const struct timespec *end) {
    int result = pthread_cond_timedwait(&state_changed, &state_lock, end);
    if (result == ETIMEDOUT) { fprintf(stderr, "GPU fault: timed out waiting for deterministic completion/cleanup\n"); _Exit(1); }
    REQUIRE(result == 0);
}
static int test_gpu_park(struct linea_park *park, unsigned long timeout) {
    lock_state();
    if (state.watch_credit && pthread_equal(pthread_self(), state.credit_caller)) {
        state.credit_parked = 1;
        changed();
    }
    const int admission = park == state.admission_park;
    if (admission) {
        ++state.admission_parks;
        changed();
    }
    unlock_state();
    const int result = linea_park(park, timeout);
    if (!admission) return result;
    lock_state();
    if (state.delay_older_credit && pthread_equal(pthread_self(), state.older_credit_caller)) {
        linea_park_unlock(park);
        state.older_credit_delayed = 1;
        changed();
        const struct timespec end = deadline();
        while (state.delay_older_credit) wait_changed(&end);
        unlock_state();
        linea_park_lock(park);
    } else {
        unlock_state();
    }
    return result;
}
static void reset(void) {
    lock_state();
    REQUIRE(!state.live && !state.cpu_live && !state.mutex_live && !state.attr_live && !state.library_live);
    memset(&state, 0, sizeof(state)); state.next = 1; state.fail_nth = 1;
    state.fail_result = VK_ERROR_OUT_OF_HOST_MEMORY; state.wait_result = VK_SUCCESS; state.allow_completion = 1; state.requirement_round = 256; state.descriptor_align = 16; state.atom = 64;
    state.loader_version = VK_API_VERSION_1_2;
    state.group_limit_x = state.group_limit_y = 65535;
    state.dispatched_x = state.dispatched_y = 1;
    unlock_state(); ++cases;
}
static void clean(void) {
    struct timespec end = deadline(); lock_state();
    while (state.live || state.cpu_live || state.mutex_live || state.attr_live || state.library_live) wait_changed(&end);
    REQUIRE(!state.gpu_pending); unlock_state();
}
static unsigned acquired(unsigned kind, unsigned owner) {
    lock_state(); unsigned id = state.next++; REQUIRE(id < fake_object_limit);
    state.objects[id].alive = 1; state.objects[id].kind = kind; state.objects[id].owner = owner; ++state.live;
    unlock_state(); return id;
}
static void released(unsigned id, unsigned kind) {
    lock_state(); REQUIRE(id < state.next && state.objects[id].alive && state.objects[id].kind == kind);
    REQUIRE(!state.objects[id].pending); REQUIRE(!state.objects[id].mapped);
    if (kind == MEMORY) {
        /* Only buffer bindings refer to device memory. A command buffer
         * records its descriptor binding independently of this check. */
        for (unsigned i = 1; i < state.next; ++i) {
            const struct object *buffer = &state.objects[i];
            if (buffer->alive && buffer->kind == BUFFER) REQUIRE(buffer->bound != id);
        }
    }
    if (kind == DESCRIPTOR_POOL || kind == COMMAND_POOL)
        for (unsigned i = 1; i < state.next; ++i)
            if (state.objects[i].alive && state.objects[i].owner == id) { state.objects[i].alive = 0; --state.live; }
    if (kind == DEVICE) REQUIRE(state.live == 2);
    if (kind == INSTANCE) REQUIRE(state.live == 1);
    if (kind == MEMORY) { free(state.objects[id].bytes); state.objects[id].bytes = NULL; }
    state.objects[id].alive = 0; state.objects[id].bound = 0; --state.live; changed(); unlock_state();
}
static VkResult tick(const char *name) {
    lock_state(); VkResult result = VK_SUCCESS;
    if (state.fail_name && !strcmp(state.fail_name, name)) {
        ++state.named_calls;
        if (!state.fail_nth || state.named_calls == state.fail_nth) result = state.fail_result;
    }
    unlock_state(); return result;
}
/* Pause an actual production host-copy API inside its fake Vulkan call.
 * A first caller's trylock result chooses which barrier the test can await:
 * an unguarded implementation must allow the competing operation to arrive,
 * while the guarded implementation cannot progress until host access ends. */
static VkResult host_range(const char *name) {
    VkResult result = tick(name);
    lock_state();
    if (state.monitor_host) {
        if (++state.host_entries == 1) {
            int status = pthread_mutex_trylock(state.host_reference_lock);
            if (status == 0) REQUIRE(pthread_mutex_unlock(state.host_reference_lock) == 0);
            else REQUIRE(status == EBUSY);
            state.host_guarded = status == EBUSY;
        }
        ++state.host_active;
        if (state.host_active > state.host_peak) state.host_peak = state.host_active;
        changed();
        struct timespec end = deadline();
        while (!state.allow_host) wait_changed(&end);
        --state.host_active;
    }
    unlock_state();
    return result;
}
static int host_failure(const char *name) { return state.fail_host && !strcmp(state.fail_host, name); }
static void *test_calloc(size_t count, size_t bytes) {
    lock_state(); unsigned call = ++state.cpu_calls;
    if (state.fail_cpu && call == state.fail_cpu) { unlock_state(); return NULL; }
    void *value = calloc(count, bytes); REQUIRE(value != NULL);
    unsigned i; for (i = 0; i < fake_allocation_limit && state.allocations[i]; ++i) {}
    REQUIRE(i < fake_allocation_limit); state.allocations[i] = value; ++state.cpu_live; unlock_state(); return value;
}
static void test_free(void *value) {
    if (!value) return;
    lock_state(); unsigned i; for (i = 0; i < fake_allocation_limit && state.allocations[i] != value; ++i) {}
    REQUIRE(i < fake_allocation_limit);
    if (state.paused_free == value) {
        state.entered_free = 1;
        changed();
        struct timespec end = deadline();
        while (!state.release_free) wait_changed(&end);
        state.paused_free = NULL;
    }
    state.allocations[i] = NULL; --state.cpu_live; changed(); unlock_state(); free(value);
}
static int test_mutex_init(pthread_mutex_t *mutex, const pthread_mutexattr_t *attr) {
    lock_state(); unsigned call = ++state.mutex_calls;
    if (state.fail_mutex == call) { unlock_state(); return EAGAIN; }
    int result = pthread_mutex_init(mutex, attr); REQUIRE(result == 0);
    unsigned i; for (i = 0; i < 8 && state.mutexes[i]; ++i) {}
    REQUIRE(i < 8); state.mutexes[i] = mutex; ++state.mutex_live; unlock_state(); return 0;
}
static int test_mutex_destroy(pthread_mutex_t *mutex) {
    lock_state(); unsigned i; for (i = 0; i < 8 && state.mutexes[i] != mutex; ++i) {}
    REQUIRE(i < 8); state.mutexes[i] = NULL; --state.mutex_live; changed(); unlock_state(); return pthread_mutex_destroy(mutex);
}
static int test_attr_init(pthread_attr_t *attr) {
    if (host_failure("pthread_attr_init")) return EAGAIN;
    int result = pthread_attr_init(attr); REQUIRE(result == 0); lock_state(); ++state.attr_live; unlock_state(); return result;
}
static int test_attr_setdetachstate(pthread_attr_t *attr, int detach) {
    if (host_failure("pthread_attr_setdetachstate")) return EAGAIN;
    return pthread_attr_setdetachstate(attr, detach);
}
static int test_attr_destroy(pthread_attr_t *attr) {
    lock_state(); REQUIRE(state.attr_live); --state.attr_live; changed(); unlock_state(); return pthread_attr_destroy(attr);
}
static int test_thread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*entry)(void *), void *arg) {
    if (host_failure("pthread_create")) return EAGAIN;
    lock_state(); ++state.thread_calls; unlock_state();
    return pthread_create(thread, attr, entry, arg);
}
static int test_clock_gettime(clockid_t clock, struct timespec *now) {
    lock_state();
    const uint64_t measured = state.plan_clock;
    unlock_state();
    if (!measured) return clock_gettime(clock, now);
    REQUIRE(clock == CLOCK_MONOTONIC);
    now->tv_sec = (time_t)(measured / UINT64_C(1000000000));
    now->tv_nsec = (long)(measured % UINT64_C(1000000000));
    return 0;
}
static void *test_dlopen(const char *path, int flags) {
    REQUIRE(path != NULL && (flags & RTLD_NOW)); lock_state();
#if defined(__APPLE__)
    const char *standard = "libvulkan.1.dylib";
#else
    const char *standard = "libvulkan.so.1";
#endif
    ++state.loader_calls;
    int is_standard = strcmp(path, standard) == 0;
    REQUIRE(is_standard || strcmp(path, LINEA_VULKAN_LIBRARY) == 0);
    if (state.standard_only) REQUIRE(state.loader_calls == 1 && is_standard);
    if (state.pinned_only) REQUIRE((state.loader_calls == 1 && is_standard) || (state.loader_calls == 2 && !is_standard));
    if (state.fail_loader || (state.pinned_only && is_standard)) { unlock_state(); return NULL; }
    REQUIRE(!state.library_live); state.library_live = 1; unlock_state(); return &state;
}
static int test_dlclose(void *library) {
    REQUIRE(library == &state); lock_state(); REQUIRE(state.library_live && !state.live);
    state.library_live = 0; changed(); unlock_state(); return 0;
}

#include "vulkan.inc"

static long device(void) { long value = linea_gpu_open(); REQUIRE(value > 0); return value; }
static long buffer(long owner) { long value = linea_gpu_buffer_new((unsigned long)owner, 64); REQUIRE(value > 0); return value; }
static long submit_test_pipeline(unsigned long predecessor, unsigned long input, unsigned long *output,
                                 unsigned long stages, unsigned long count, unsigned long elements) {
    unsigned long accepted = count, bytes = ULONG_MAX;
    const long result = linea_gpu_pipeline_batch(predecessor, input, output, &bytes, stages, &accepted, elements);
    REQUIRE(accepted == count);
    REQUIRE(result < 0 ? bytes == ULONG_MAX : bytes != ULONG_MAX);
    return result;
}

static void owners(long d, long a, long b, long c) {
    if (a > 0) linea_gpu_buffer_drop((unsigned long)a);
    if (b > 0 && b != a) linea_gpu_buffer_drop((unsigned long)b);
    if (c > 0 && c != a && c != b) linea_gpu_buffer_drop((unsigned long)c);
    linea_gpu_close((unsigned long)d);
}
static void dispatch_clean(unsigned cpu, unsigned handles) {
    struct timespec end = deadline(); lock_state();
    while (state.cpu_live != cpu || state.live != handles || state.attr_live) wait_changed(&end);
    unlock_state();
}
static void accessible(long handle) {
    uint32_t word = 0; REQUIRE(linea_gpu_buffer_read((unsigned long)handle, &word, 4) == 0);
}
static void inject(const char *name, unsigned nth) { state.fail_name = name; state.fail_nth = nth; state.named_calls = 0; }
static void float_images(void) {
    static const uint32_t guarded[6] = {0x07230203, 0x00010300, 0, 2, 0, 1};
    static const uint32_t native[7] = {0x07230203, 0x00010300, 0, 3, 0, 1, 2};
    static const uint32_t raw_words[5] = {0x07230203, 0x00010300, 0, 4, 0};
    const struct {
        uint32_t version;
        int extension;
        VkBool32 rte, special, denorm;
        int queried, enabled;
        const uint32_t *expected;
    } devices[] = {
        {VK_API_VERSION_1_1, 0, 1, 1, 1, 0, 0, image_words},
        {VK_API_VERSION_1_1, 1, 1, 1, 0, 1, 1, guarded},
        {VK_API_VERSION_1_1, 1, 1, 1, 1, 1, 1, native},
        {VK_API_VERSION_1_2, 0, 1, 1, 0, 1, 0, guarded},
        {VK_API_VERSION_1_2, 1, 1, 1, 1, 1, 0, native},
        {VK_API_VERSION_1_2, 0, 0, 1, 1, 1, 0, image_words},
        {VK_API_VERSION_1_2, 0, 1, 0, 1, 1, 0, image_words},
    };
    for (size_t i = 0; i < sizeof(devices) / sizeof(devices[0]); ++i) {
        reset(); state.device_version = devices[i].version;
        state.float_extension = devices[i].extension; state.subset_extension = 1;
        state.rte = devices[i].rte; state.preserve_special = devices[i].special;
        state.preserve_denorm = devices[i].denorm;
        long d = device(), a = buffer(d), b = buffer(d);
        REQUIRE(state.controls_queries == (unsigned)devices[i].queried);
        REQUIRE(state.enabled_float_extension == devices[i].enabled);
        REQUIRE(state.enabled_subset == 1);
        if (state.device_version >= VK_API_VERSION_1_2) REQUIRE(state.application_version >= VK_API_VERSION_1_2);
        struct linea_gpu_kernel_variants images = {
            {image_words, sizeof(image_words), LINEA_GPU_KERNEL_VARIANTS},
            {guarded, sizeof(guarded)}, {native, sizeof(native)}
        };
        long job = linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&images, 1);
        REQUIRE(job > 0);
        REQUIRE(state.shader_bound == devices[i].expected[3]);
        REQUIRE(state.shader_bytes == (devices[i].expected == guarded ? sizeof(guarded) :
                                      devices[i].expected == native ? sizeof(native) : sizeof(image_words)));
        linea_gpu_submission_drop((unsigned long)job);
        if (devices[i].expected == native) {
            images.native.image = NULL;
            job = linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&images, 1);
            REQUIRE(job > 0 && state.shader_bound == guarded[3]); linea_gpu_submission_drop((unsigned long)job);
            images.guarded.image = NULL;
            job = linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&images, 1);
            REQUIRE(job > 0 && state.shader_bound == image_words[3]); linea_gpu_submission_drop((unsigned long)job);
            struct linea_gpu_kernel raw = {raw_words, sizeof(raw_words), 0};
            job = linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&raw, 1);
            REQUIRE(job > 0 && state.shader_bound == raw_words[3]); linea_gpu_submission_drop((unsigned long)job);
        }
        owners(d, a, b, 0); clean();
    }
}
static void fma_images(void) {
    static const uint32_t guarded[] = {0x07230203, 0x00010300, 0, 2, 0};
    static const uint32_t native[] = {0x07230203, 0x00010300, 0, 3, 0};
    static const uint32_t guarded_fma[] = {0x07230203, 0x00010300, 0, 4, 0};
    static const uint32_t native_fma[] = {0x07230203, 0x00010300, 0, 5, 0};
    const struct {
        int controls2_extension, fma_extension;
        VkBool32 controls2, fma32, denorm, rte;
        unsigned queried, bound;
    } devices[] = {
        {0, 1, 1, 1, 0, 1, 0, 2},
        {1, 0, 1, 1, 0, 1, 0, 2},
        {1, 1, 0, 1, 0, 1, 1, 2},
        {1, 1, 1, 0, 1, 1, 1, 3},
        {1, 1, 1, 1, 0, 1, 1, 4},
        {1, 1, 1, 1, 1, 1, 1, 5},
        {1, 1, 1, 1, 1, 0, 0, image_words[3]},
    };
    for (size_t i = 0; i < sizeof(devices) / sizeof(devices[0]); ++i) {
        reset(); state.device_version = VK_API_VERSION_1_2;
        state.controls2_extension = devices[i].controls2_extension;
        state.fma_extension = devices[i].fma_extension;
        state.controls2 = devices[i].controls2; state.fma32 = devices[i].fma32;
        state.rte = devices[i].rte; state.preserve_special = VK_TRUE;
        state.preserve_denorm = devices[i].denorm;
        long d = device(), a = buffer(d), b = buffer(d);
        int enabled = devices[i].bound == 4 || devices[i].bound == 5;
        REQUIRE(state.features_queries == devices[i].queried);
        REQUIRE(state.enabled_controls2 == enabled && state.enabled_fma == enabled);
        struct linea_gpu_kernel_fma_variants images = {
            {{image_words, sizeof(image_words), LINEA_GPU_KERNEL_VARIANTS | LINEA_GPU_KERNEL_FMA_VARIANTS},
             {guarded, sizeof(guarded)}, {native, sizeof(native)}},
            {guarded_fma, sizeof(guarded_fma)}, {native_fma, sizeof(native_fma)}
        };
        long job = linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&images, 1);
        REQUIRE(job > 0 && state.shader_bound == devices[i].bound);
        linea_gpu_submission_drop((unsigned long)job);
        if (enabled) {
            images.guarded_fma.image = images.native_fma.image = NULL;
            job = linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&images, 1);
            REQUIRE(job > 0 && state.shader_bound == (devices[i].denorm ? 3u : 2u));
            linea_gpu_submission_drop((unsigned long)job);
        }
        owners(d, a, b, 0); clean();
    }
}
static void wide_images(void) {
    const struct {
        uint32_t version;
        int extension;
        VkBool32 float64, int64, rte, special, denorm;
        VkBool32 enabled;
    } devices[] = {
        {VK_API_VERSION_1_2, 0, 1, 1, 1, 1, 1, 1},
        {VK_API_VERSION_1_2, 0, 0, 1, 1, 1, 1, 0},
        {VK_API_VERSION_1_2, 0, 1, 0, 1, 1, 1, 0},
        {VK_API_VERSION_1_2, 0, 1, 1, 0, 1, 1, 0},
        {VK_API_VERSION_1_2, 0, 1, 1, 1, 0, 1, 0},
        {VK_API_VERSION_1_2, 0, 1, 1, 1, 1, 0, 0},
        {VK_API_VERSION_1_1, 1, 1, 1, 1, 1, 1, 1},
        {VK_API_VERSION_1_1, 0, 1, 1, 1, 1, 1, 0},
    };
    for (size_t i = 0; i < sizeof(devices) / sizeof(devices[0]); ++i) {
        reset();
        state.loader_version = devices[i].version;
        state.device_version = VK_API_VERSION_1_2;
        state.float_extension = devices[i].extension;
        state.float64 = devices[i].float64;
        state.int64 = devices[i].int64;
        state.rte64 = devices[i].rte;
        state.preserve_special64 = devices[i].special;
        state.preserve_denorm64 = devices[i].denorm;
        long d = device(), a = buffer(d), b = buffer(d);
        REQUIRE(linea_gpu_supports_int64((unsigned long)d) == (devices[i].int64 != VK_FALSE));
        const VkBool32 direct = devices[i].float64 && devices[i].rte && devices[i].special && devices[i].denorm &&
            (devices[i].version >= VK_API_VERSION_1_2 || devices[i].extension);
        REQUIRE(state.enabled_float64 == direct);
        REQUIRE(state.enabled_int64 == devices[i].int64);
        REQUIRE(state.enabled_float_extension == (direct && devices[i].extension));
        struct linea_gpu_kernel image = {image_words, sizeof(image_words), LINEA_GPU_KERNEL_F64};
        long job = linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&image, 1);
        if (devices[i].enabled) {
            REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
            linea_gpu_submission_drop((unsigned long)job);
        } else REQUIRE(job == -ENODEV && state.queue_submits == 0 && !state.shader_bound);
        image.kind = LINEA_GPU_KERNEL_I64;
        job = linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&image, 1);
        if (devices[i].int64) {
            REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
            linea_gpu_submission_drop((unsigned long)job);
        } else REQUIRE(job == -ENODEV && state.queue_submits == 0 && !state.shader_bound);
        image.kind = LINEA_GPU_KERNEL_F64 | LINEA_GPU_KERNEL_BINDING_WIDTHS | LINEA_GPU_KERNEL_F64_DIRECT |
            UINT64_C(0x0008080800000000);
        job = linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&image, 1);
        if (direct) {
            REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
            linea_gpu_submission_drop((unsigned long)job);
        } else REQUIRE(job == -ENODEV);
        image.kind |= 1u;
        const uint64_t seed = UINT64_C(0xfff0000012345678);
        job = linea_gpu_reduce((unsigned long)a, (unsigned long)b, (uintptr_t)&image, 1, seed);
        if (direct) {
            uint64_t native_seed;
            memcpy(&native_seed, &state.push_words[2], sizeof(native_seed));
            REQUIRE(job > 0 && state.push_bytes == 16 && state.push_words[0] == 1 && native_seed == seed);
            REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
            linea_gpu_submission_drop((unsigned long)job);
        } else REQUIRE(job == -ENODEV);
        owners(d, a, b, 0);
        clean();
    }
}

static void wide_dispatch(void) {
    reset();
    state.device_version = VK_API_VERSION_1_2;
    state.float64 = state.int64 = state.rte64 = state.preserve_special64 = state.preserve_denorm64 = VK_TRUE;
    state.storage_limit = 16;
    long d = device();
    REQUIRE(linea_gpu_buffer_new((unsigned long)d, 17) == -EOVERFLOW);
    const long a = linea_gpu_buffer_new((unsigned long)d, 16);
    const long b = linea_gpu_buffer_new((unsigned long)d, 8);
    const long small = linea_gpu_buffer_new((unsigned long)d, 4);
    REQUIRE(a > 0 && b > 0 && small > 0);
    const struct linea_gpu_kernel narrow = {image_words, sizeof(image_words), 0};
    struct linea_gpu_kernel image = {image_words, sizeof(image_words), LINEA_GPU_KERNEL_F64};
    long output = linea_gpu_result_buffer_sized_like((unsigned long)a, 16);
    REQUIRE(output > 0);
    long job = linea_gpu_map((unsigned long)a, (unsigned long)output, (uintptr_t)&narrow, 4);
    REQUIRE(job > 0);
    linea_gpu_submission_drop((unsigned long)job);
    linea_gpu_buffer_drop((unsigned long)output);
    /* Equal byte extents may reuse one allocation after the prior write
     * settles. Wide and narrow dispatch validate their own element counts. */
    REQUIRE(linea_gpu_result_buffer_sized_like((unsigned long)a, 16) == output);
    REQUIRE(linea_gpu_map((unsigned long)a, (unsigned long)output, (uintptr_t)&image, 3) == -EINVAL);
    job = linea_gpu_map((unsigned long)a, (unsigned long)output, (uintptr_t)&image, 2);
    REQUIRE(job > 0 && state.push_bytes == 4 && state.push_words[0] == 2);
    linea_gpu_submission_drop((unsigned long)job);

    image.kind = LINEA_GPU_KERNEL_F64 | 1u;
    const unsigned long seed = UINT64_C(0xfff0000012345678);
    REQUIRE(linea_gpu_reduce((unsigned long)a, (unsigned long)small, (uintptr_t)&image, 2, seed) == -EINVAL);
    job = linea_gpu_reduce((unsigned long)a, (unsigned long)output, (uintptr_t)&image, 2, seed);
    REQUIRE(job > 0 && state.push_bytes == 16 &&
        state.push_words[0] == 2 && state.push_words[1] == 0 &&
        state.push_words[2] == UINT32_C(0x12345678) && state.push_words[3] == UINT32_C(0xfff00000));
    linea_gpu_submission_drop((unsigned long)job);
    job = linea_gpu_map_uniform((unsigned long)a, (unsigned long)output, (uintptr_t)&image, 2, seed);
    REQUIRE(job > 0 && state.push_bytes == 16 &&
        state.push_words[0] == 2 && state.push_words[1] == 0 &&
        state.push_words[2] == UINT32_C(0x12345678) && state.push_words[3] == UINT32_C(0xfff00000));
    linea_gpu_submission_drop((unsigned long)job);
    REQUIRE(linea_gpu_zip((unsigned long)a, (unsigned long)b, (unsigned long)output, (uintptr_t)&image, 2) == -EINVAL);
    job = linea_gpu_zip((unsigned long)a, (unsigned long)a, (unsigned long)output, (uintptr_t)&image, 2);
    REQUIRE(job > 0 && state.push_bytes == 4 && state.push_words[0] == 2);
    linea_gpu_submission_drop((unsigned long)job);
    REQUIRE(linea_gpu_outer_words((unsigned long)a, (unsigned long)b, (unsigned long)output, (uintptr_t)&image, 1, 2) == -EINVAL);
    job = linea_gpu_outer_words((unsigned long)a, (unsigned long)b, (unsigned long)output, (uintptr_t)&image, 2, 1);
    REQUIRE(job > 0 && state.push_bytes == 8 && state.push_words[0] == 2 && state.push_words[1] == 1);
    linea_gpu_submission_drop((unsigned long)job);

    image.kind = LINEA_GPU_KERNEL_F64 | 2u;
    REQUIRE(linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)output, (uintptr_t)&image, 2, 2, 1) == -EINVAL);
    job = linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)output, (uintptr_t)&image, 2, 1, 1);
    REQUIRE(job > 0 && state.push_bytes == 16 && state.push_words[0] == 2 && state.push_words[1] == 2 &&
        state.push_words[2] == 1 && state.push_words[3] == 1);
    linea_gpu_submission_drop((unsigned long)job);
    image.kind = LINEA_GPU_KERNEL_F64 | LINEA_GPU_KERNEL_I64;
    REQUIRE(linea_gpu_map((unsigned long)a, (unsigned long)output, (uintptr_t)&image, 1) == -EINVAL);
    image.kind = LINEA_GPU_KERNEL_F64 | LINEA_GPU_KERNEL_VARIANTS;
    REQUIRE(linea_gpu_map((unsigned long)a, (unsigned long)output, (uintptr_t)&image, 1) == -EINVAL);
    image.kind = LINEA_GPU_KERNEL_F64 | LINEA_GPU_KERNEL_CLASSIFIED_MATRIX | 2u;
    REQUIRE(linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)output, (uintptr_t)&image, 2, 1, 1) == -EINVAL);

    const unsigned long typed = LINEA_GPU_KERNEL_I64 | LINEA_GPU_KERNEL_BINDING_WIDTHS;
    const unsigned long narrow_wide_narrow = UINT64_C(0x0004080400000000);
    const unsigned long narrow_narrow_wide = UINT64_C(0x0008040400000000);
    image.kind = typed | narrow_narrow_wide;
    REQUIRE(linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&image, 2) == -EINVAL);
    job = linea_gpu_map((unsigned long)b, (unsigned long)output, (uintptr_t)&image, 2);
    REQUIRE(job > 0 && state.push_words[0] == 2);
    linea_gpu_submission_drop((unsigned long)job);
    image.kind = typed | narrow_wide_narrow | LINEA_GPU_KERNEL_ZIP_WORDS;
    REQUIRE(linea_gpu_zip((unsigned long)b, (unsigned long)small, (unsigned long)output, (uintptr_t)&image, 1) == -EINVAL);
    job = linea_gpu_zip((unsigned long)b, (unsigned long)a, (unsigned long)output, (uintptr_t)&image, 2);
    REQUIRE(job > 0 && state.push_words[0] == 2);
    linea_gpu_submission_drop((unsigned long)job);
    state.dispatched_y = 2;
    job = linea_gpu_outer_words((unsigned long)b, (unsigned long)a, (unsigned long)output, (uintptr_t)&image, 2, 2);
    REQUIRE(job > 0 && state.push_words[0] == 2 && state.push_words[1] == 2);
    linea_gpu_submission_drop((unsigned long)job);
    state.dispatched_y = 1;
    REQUIRE(linea_gpu_reduce((unsigned long)b, (unsigned long)output, (uintptr_t)&image, 2, 0) == -EINVAL);
    image.kind = LINEA_GPU_KERNEL_F64 | LINEA_GPU_KERNEL_F64_DIRECT |
        LINEA_GPU_KERNEL_BINDING_WIDTHS | narrow_narrow_wide | 2u;
    REQUIRE(linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)b, (uintptr_t)&image, 2, 1, 1) == -EINVAL);
    job = linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)output, (uintptr_t)&image, 2, 1, 1);
    REQUIRE(job > 0 && state.push_bytes == 16 && state.push_words[0] == 2 &&
        state.push_words[1] == 2 && state.push_words[2] == 1 && state.push_words[3] == 1);
    linea_gpu_submission_drop((unsigned long)job);
    image.kind = LINEA_GPU_KERNEL_F64 | LINEA_GPU_KERNEL_F64_DIRECT |
        LINEA_GPU_KERNEL_BINDING_WIDTHS | narrow_wide_narrow | 2u;
    REQUIRE(linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)output, (uintptr_t)&image, 2, 1, 1) == -EINVAL);
    image.kind = LINEA_GPU_KERNEL_F64 | LINEA_GPU_KERNEL_BINDING_WIDTHS | LINEA_GPU_KERNEL_F64_DIRECT | narrow_narrow_wide | 1u;
    REQUIRE(linea_gpu_reduce((unsigned long)a, (unsigned long)small, (uintptr_t)&image, 2, seed) == -EINVAL);
    job = linea_gpu_reduce((unsigned long)a, (unsigned long)output, (uintptr_t)&image, 4, seed);
    uint64_t direct_seed;
    memcpy(&direct_seed, &state.push_words[2], sizeof(direct_seed));
    REQUIRE(job > 0 && state.push_bytes == 16 && state.push_words[0] == 4 && state.push_words[1] == 0 &&
        direct_seed == seed);
    linea_gpu_submission_drop((unsigned long)job);
    image.kind = (typed & ~LINEA_GPU_KERNEL_I64) | narrow_narrow_wide;
    REQUIRE(linea_gpu_map((unsigned long)b, (unsigned long)output, (uintptr_t)&image, 2) == -EINVAL);
    linea_gpu_buffer_drop((unsigned long)small);
    owners(d, a, b, output);
    clean();
}

static void joint_float_controls(void) {
    const VkShaderFloatControlsIndependence independence[] = {
        VK_SHADER_FLOAT_CONTROLS_INDEPENDENCE_NONE,
        VK_SHADER_FLOAT_CONTROLS_INDEPENDENCE_32_BIT_ONLY,
        VK_SHADER_FLOAT_CONTROLS_INDEPENDENCE_ALL,
    };
    for (size_t denorm = 0; denorm < 3; ++denorm) {
        for (size_t rounding = 0; rounding < 3; ++rounding) {
            for (unsigned preserving = 0; preserving < 2; ++preserving) {
                reset();
                state.device_version = state.loader_version = VK_API_VERSION_1_2;
                state.float64 = state.rte64 = state.preserve_special64 = state.preserve_denorm64 = VK_TRUE;
                state.rte = state.preserve_special = VK_TRUE;
                state.preserve_denorm = preserving != 0;
                state.denorm_independence = independence[denorm];
                state.rounding_independence = independence[rounding];
                const long d = device(), input = buffer(d), output = buffer(d);
                const struct linea_gpu_kernel mixed = {
                    image_words, sizeof(image_words), LINEA_GPU_KERNEL_F64 |
                    LINEA_GPU_KERNEL_BINDING_WIDTHS | LINEA_GPU_KERNEL_F64_DIRECT |
                    LINEA_GPU_KERNEL_MIXED_CONVERSION | UINT64_C(0x0008040400000000),
                };
                long job = linea_gpu_map((unsigned long)input, (unsigned long)output, (uintptr_t)&mixed, 1);
                if (preserving) {
                    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
                    linea_gpu_submission_drop((unsigned long)job);
                } else REQUIRE(job == -ENODEV && state.queue_submits == 0);
                const struct linea_gpu_kernel wide = {
                    image_words, sizeof(image_words), LINEA_GPU_KERNEL_F64 | LINEA_GPU_KERNEL_F64_DIRECT | 1u,
                };
                job = linea_gpu_reduce((unsigned long)input, (unsigned long)output, (uintptr_t)&wide, 1, 0);
                REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
                linea_gpu_submission_drop((unsigned long)job);
                owners(d, input, output, 0);
                clean();
            }
        }
    }
}

static void empty_wide_arena(void) {
    reset();
    state.int64 = VK_TRUE;
    state.descriptor_align = 4; state.atom = 4;
    state.allow_completion = 0;
    long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 256);
    REQUIRE(arena > 0);
    long narrow = linea_gpu_arena_buffer_new((unsigned long)arena, 4);
    long empty = linea_gpu_arena_buffer_new((unsigned long)arena, 0);
    long output = linea_gpu_result_buffer_sized_like((unsigned long)empty, 8);
    REQUIRE(narrow > 0 && empty > 0 && output > 0);
    const struct gpu_buffer *view = (const struct gpu_buffer *)(uintptr_t)empty;
    const struct gpu_buffer *result = (const struct gpu_buffer *)(uintptr_t)output;
    REQUIRE(view->offset == 8 && result->offset == 16);
    struct linea_gpu_kernel image = {image_words, sizeof(image_words), LINEA_GPU_KERNEL_I64 | 1u};
    long job = linea_gpu_reduce((unsigned long)empty, (unsigned long)output, (uintptr_t)&image, 0, UINT64_MAX);
    REQUIRE(job > 0 && state.push_bytes == 16 && state.push_words[0] == 0 &&
        state.push_words[2] == UINT32_MAX && state.push_words[3] == UINT32_MAX);
    const struct gpu_submission *pending = (const struct gpu_submission *)(uintptr_t)job;
    lock_state();
    const struct object *set = &state.objects[ID(pending->recording.sets[0])];
    REQUIRE(set->bindings[0].offset == 8 && set->bindings[0].range == 8);
    REQUIRE(set->bindings[1].offset == 16 && set->bindings[1].range == 8);
    state.allow_completion = 1;
    changed();
    unlock_state();
    linea_gpu_submission_drop((unsigned long)job);
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

static void loader_policy(void) {
    /* An installed loader works even after the build host's store is gone. */
    reset(); state.standard_only = 1; long d = device();
    REQUIRE(state.loader_calls == 1); linea_gpu_close((unsigned long)d); clean();
    /* Nix development retains its configured path as a second choice. */
    reset(); state.pinned_only = 1; d = device();
    REQUIRE(state.loader_calls == 2); linea_gpu_close((unsigned long)d); clean();
    /* A present but incomplete loader is an error, not a fallback trigger. */
    reset(); state.standard_only = 1; state.fail_symbol = 1;
    REQUIRE(linea_gpu_open() == -ENODEV); REQUIRE(state.loader_calls == 1); clean();
}
static void loader_api_version(void) {
    reset();
    state.loader_version = VK_API_VERSION_1_1;
    state.device_version = VK_API_VERSION_1_2;
    state.rte = state.preserve_special = VK_TRUE;
    long d = device();
    REQUIRE(state.application_version == VK_API_VERSION_1_1);
    REQUIRE(state.controls_queries == 0 && state.enabled_float_extension == 0);
    linea_gpu_close((unsigned long)d);
    clean();

    reset();
    state.loader_version = VK_API_VERSION_1_1;
    state.float_extension = 1;
    state.rte = state.preserve_special = VK_TRUE;
    d = device();
    REQUIRE(state.application_version == VK_API_VERSION_1_1);
    REQUIRE(state.controls_queries == 1 && state.enabled_float_extension == 1);
    linea_gpu_close((unsigned long)d);
    clean();

    reset();
    state.loader_version = VK_API_VERSION_1_4;
    d = device();
    REQUIRE(state.application_version == VK_API_VERSION_1_2);
    linea_gpu_close((unsigned long)d);
    clean();

    reset();
    state.loader_version = VK_API_VERSION_1_0;
    REQUIRE(linea_gpu_open() == -ENODEV);
    REQUIRE(state.application_version == 0);
    clean();

    reset();
    inject("EnumerateInstanceVersion", 1);
    REQUIRE(linea_gpu_open() == -ENOMEM);
    REQUIRE(state.application_version == 0);
    clean();
}
static void constructors(void) {
    reset(); long d = device(); unsigned cpu_allocs = state.cpu_calls; linea_gpu_close((unsigned long)d); clean();
    for (unsigned i = 1; i <= cpu_allocs; ++i) { reset(); state.fail_cpu = i; REQUIRE(linea_gpu_open() == -ENOMEM); clean(); }
    for (unsigned i = 1; i <= 3; ++i) { reset(); state.fail_mutex = i; REQUIRE(linea_gpu_open() == -EAGAIN); clean(); }
    reset(); state.fail_loader = 1; REQUIRE(linea_gpu_open() == -ENODEV); clean();
    /* Every function lookup can fail without leaving a loaded library. */
    reset(); d = device(); unsigned symbols = state.dlsym_calls; linea_gpu_close((unsigned long)d); clean();
    for (unsigned i = 1; i <= symbols; ++i) { reset(); state.fail_symbol = i; REQUIRE(linea_gpu_open() == -ENODEV); clean(); }
    const char *discovery[] = {"EnumerateInstanceExtensionProperties", "CreateInstance", "EnumeratePhysicalDevices", "EnumerateDeviceExtensionProperties", "CreateDevice"};
    for (unsigned i = 0; i < sizeof(discovery)/sizeof(*discovery); ++i)
        for (unsigned nth = 1; nth <= (i == 1 || i == 4 ? 1u : 2u); ++nth) {
            reset(); inject(discovery[i], nth); REQUIRE(linea_gpu_open() == -ENOMEM); clean();
        }
    for (unsigned shape = 0; shape < 3; ++shape) {
        reset(); if (shape == 0) state.no_devices = 1; else if (shape == 1) state.unsuitable_device = 1; else state.no_queues = 1;
        REQUIRE(linea_gpu_open() == -ENODEV); clean();
    }
    const char *stages[] = {"CreateBuffer", "AllocateMemory", "BindBufferMemory", "MapMemory"};
    for (unsigned i = 0; i < sizeof(stages)/sizeof(*stages); ++i) {
        reset(); d = device(); inject(stages[i], 1); REQUIRE(linea_gpu_buffer_new((unsigned long)d, 64) == -ENOMEM);
        linea_gpu_close((unsigned long)d); clean();
    }
    reset(); d = device(); state.fail_cpu = state.cpu_calls + 1; REQUIRE(linea_gpu_buffer_new((unsigned long)d, 64) == -ENOMEM); linea_gpu_close((unsigned long)d); clean();
    reset(); state.no_host_memory = 1; d = device(); REQUIRE(linea_gpu_buffer_new((unsigned long)d, 64) == -ENODEV); linea_gpu_close((unsigned long)d); clean();
}
static void dispatch_failures(void) {
    const char *stages[] = {"CreateShaderModule", "CreateDescriptorSetLayout", "CreatePipelineLayout", "CreateComputePipelines", "CreateDescriptorPool", "AllocateDescriptorSets", "CreateCommandPool", "AllocateCommandBuffers", "BeginCommandBuffer", "EndCommandBuffer", "CreateFence", "QueueSubmit"};
    for (unsigned i = 0; i < sizeof(stages)/sizeof(*stages); ++i) {
        reset(); long d = device(), a = buffer(d), b = buffer(d), c = buffer(d);
        unsigned cpu = state.cpu_live, handles = state.live;
        inject(stages[i], 1); state.partial_pipeline = 1;
        struct linea_gpu_kernel kernel = { image_words, sizeof(image_words), 2 };
        REQUIRE(linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, 2, 2, 2) == -ENOMEM);
        /* Once creation succeeds the device retains one cache entry and
         * the pipeline and its two layouts, even if recording fails. */
        unsigned cached = i >= 4 ? 1u : 0u;
        dispatch_clean(cpu + cached, handles + 3 * cached); accessible(a); accessible(b); accessible(c);
        owners(d, a, b, c); clean(); REQUIRE(!state.wait_entered);
    }
    reset(); long d = device(), a = buffer(d), c = buffer(d); inject("CreateComputePipelines", 1);
    REQUIRE(linea_gpu_submit((unsigned long)a, (unsigned long)c, image_words, sizeof(image_words), 1) == -ENOMEM); owners(d, a, c, 0); clean();
    const char *host[] = {"pthread_attr_init", "pthread_attr_setdetachstate", "pthread_create"};
    for (unsigned i = 0; i < sizeof(host)/sizeof(*host); ++i) {
        reset(); d = device(); a = buffer(d); c = buffer(d); state.fail_host = host[i];
        REQUIRE(linea_gpu_submit((unsigned long)a, (unsigned long)c, image_words, sizeof(image_words), 1) == -EAGAIN); accessible(a); accessible(c); owners(d, a, c, 0); clean();
    }
    reset(); d = device(); a = buffer(d); c = buffer(d); state.fail_cpu = state.cpu_calls + 1;
    REQUIRE(linea_gpu_submit((unsigned long)a, (unsigned long)c, image_words, sizeof(image_words), 1) == -ENOMEM); owners(d, a, c, 0); clean();
}
static const uint32_t fma_matrix_words[] = {0x07230203, 0x00010300, 0, 4, 0};
enum { matrix_fixture_minimum = 0x26800000 };
static const struct linea_gpu_kernel_fma_variants matrix_images = {
    {{image_words, sizeof(image_words), 2 | LINEA_GPU_KERNEL_VARIANTS | LINEA_GPU_KERNEL_FMA_VARIANTS |
      LINEA_GPU_KERNEL_LINEAR_GRID | LINEA_GPU_KERNEL_CLASSIFIED_MATRIX |
      ((uint64_t)matrix_fixture_minimum << 32)},
     {image_words, sizeof(image_words)}, {image_words, sizeof(image_words)}},
    {fma_matrix_words, sizeof(fma_matrix_words)}, {fma_matrix_words, sizeof(fma_matrix_words)}
};

static void enable_classified_image(void) {
    state.device_version = VK_API_VERSION_1_2;
    state.controls2_extension = state.fma_extension = 1;
    state.controls2 = state.fma32 = state.rte = state.preserve_special = VK_TRUE;
}

static unsigned run_matrix_job(long left, long right, long output, unsigned rows, unsigned inner,
                               unsigned columns) {
    const unsigned submits = state.queue_submits;
    const unsigned previous = state.indirect_calls;
    long job = linea_gpu_matmul((unsigned long)left, (unsigned long)right, (unsigned long)output,
        (uintptr_t)&matrix_images, rows, inner, columns);
    REQUIRE(job > 0 && state.queue_submits == submits + 1);
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    return state.indirect_calls - previous;
}

static void measured_matrix(long left, long right, long output, unsigned rows, unsigned inner,
                            unsigned columns, unsigned indirect) {
    const unsigned long left_words = (unsigned long)rows * inner;
    const unsigned long right_words = (unsigned long)inner * columns;
    const unsigned long scan = left_words > right_words ? left_words : right_words;
    state.dispatched_x = (unsigned)ceil_div(indirect ? scan : (unsigned long)rows * columns, gpu_workgroup_width);
    REQUIRE(run_matrix_job(left, right, output, rows, inner, columns) == indirect);
}

static void release_completion(void);

static void fresh_matrix_training(void) {
    reset();
    enable_classified_image();
    state.plan_clock = 1;
    state.regular_ns = 100; state.classified_ns = 50;
    /* Classifier observation qualifies a sample but contributes no production
     * time. Charging this 100 ns read would incorrectly select regular. */
    state.matrix_observation_ns = 100;
    const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
    long d = device();
    const long output = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(output > 0);
    for (unsigned trial = 0; trial <= matrix_plan_trials; ++trial) {
        long a = linea_gpu_buffer_new((unsigned long)d, bytes);
        long b = linea_gpu_buffer_new((unsigned long)d, bytes);
        REQUIRE(a > 0 && b > 0);
        uint32_t input[16 * 16];
        for (unsigned i = 0; i < 16 * 16; ++i) input[i] = UINT32_C(0x3f800000) + trial + i;
        REQUIRE(linea_gpu_buffer_write((unsigned long)a, input, sizeof(input)) == 0);
        REQUIRE(linea_gpu_buffer_write((unsigned long)b, input, sizeof(input)) == 0);
        measured_matrix(a, b, output, 16, 16, 16, trial == matrix_plan_trials ? 2 : (trial % 2) * 2);
        linea_gpu_buffer_drop((unsigned long)a);
        linea_gpu_buffer_drop((unsigned long)b);
    }
    owners(d, output, 0, 0);
    clean();
}

static void matrix_exploration_earns_setup(void) {
    reset();
    enable_classified_image();
    state.plan_clock = 1;
    state.regular_ns = 10; state.classified_ns = 5; state.matrix_pipeline_ns = 40;
    const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
    long d = device();
    long input = linea_gpu_buffer_new((unsigned long)d, bytes);
    long output = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(input > 0 && output > 0);
    /* Two optional entries cost one ordinary pipeline acquisition each.
     * A sequence of small submissions should defer that exploration. */
    for (unsigned i = 0; i < 8; ++i)
        measured_matrix(input, input, output, 16, 16, 16, 0);
    measured_matrix(input, input, output, 16, 16, 16, 2);
    owners(d, input, output, 0);
    clean();
}

static void matrix_screens_unrecoverable_exploration_cost(void) {
    reset();
    enable_classified_image();
    state.plan_clock = 1;
    state.regular_ns = 10; state.classified_ns = 5; state.matrix_pipeline_ns = 100;
    const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
    long d = device();
    long input = linea_gpu_buffer_new((unsigned long)d, bytes);
    long output = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(input > 0 && output > 0);
    /* More than enough total regular time has accumulated to pay the
     * startup cost, but a full sampling window cannot recover it. */
    for (unsigned i = 0; i < 25; ++i)
        measured_matrix(input, input, output, 16, 16, 16, 0);
    state.regular_ns = 40;
    measured_matrix(input, input, output, 16, 16, 16, 0);
    measured_matrix(input, input, output, 16, 16, 16, 0);
    measured_matrix(input, input, output, 16, 16, 16, 2);
    owners(d, input, output, 0);
    clean();
}

static void matrix_ready_policy_expires_on_observed_change(void) {
    reset();
    enable_classified_image();
    state.plan_clock = 1;
    state.regular_ns = 100; state.classified_ns = 50;
    const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
    long d = device();
    long input = linea_gpu_buffer_new((unsigned long)d, bytes);
    long output = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(input > 0 && output > 0);
    for (unsigned trial = 0; trial < matrix_plan_trials; ++trial)
        measured_matrix(input, input, output, 16, 16, 16, (trial % 2) * 2);
    struct gpu_device *device_state = (struct gpu_device *)(uintptr_t)d;
    struct gpu_matrix_plan *plan = &device_state->matrix_plans[0];
    for (unsigned ready = 0; ready < matrix_plan_trials; ++ready)
        measured_matrix(input, input, output, 16, 16, 16, 2);
    REQUIRE(plan->policy.validations == 1 && plan->policy.winner);
    for (unsigned repeat = 1; repeat < execution_samples; ++repeat) {
        plan->policy.until_validation = matrix_plan_trials - 1;
        measured_matrix(input, input, output, 16, 16, 16, 2);
    }
    REQUIRE(plan->policy.validations == 0 && plan->policy.winner);
    /* Ordinary timing variation can leave the narrow original range
     * while the selected recording still has a measured advantage. */
    state.classified_ns = 60;
    for (unsigned repeat = 0; repeat < execution_samples; ++repeat) {
        plan->policy.until_validation = matrix_plan_trials - 1;
        measured_matrix(input, input, output, 16, 16, 16, 2);
    }
    REQUIRE(plan->policy.trials == matrix_plan_trials && plan->policy.winner);
    state.classified_ns = 150;
    for (unsigned repeat = 0; repeat < execution_samples; ++repeat) {
        plan->policy.until_validation = matrix_plan_trials - 1;
        measured_matrix(input, input, output, 16, 16, 16, 2);
    }
    REQUIRE(plan->policy.trials == 0);
    for (unsigned trial = 0; trial < matrix_plan_trials; ++trial)
        measured_matrix(input, input, output, 16, 16, 16, (trial % 2) * 2);
    measured_matrix(input, input, output, 16, 16, 16, 0);
    owners(d, input, output, 0);
    clean();
}

static void matrix_revisits_a_faster_classified_path(void) {
    reset();
    enable_classified_image();
    state.plan_clock = 1;
    state.regular_ns = 100; state.classified_ns = 150;
    const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
    long d = device();
    long input = linea_gpu_buffer_new((unsigned long)d, bytes);
    long output = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(input > 0 && output > 0);
    for (unsigned trial = 0; trial < matrix_plan_trials; ++trial)
        measured_matrix(input, input, output, 16, 16, 16, (trial % 2) * 2);
    unsigned tiled = 0;
    for (unsigned i = 0; i < 128; ++i)
        tiled += run_matrix_job(input, input, output, 16, 16, 16) != 0;
    REQUIRE(tiled <= 8);
    state.classified_ns = 50;
    tiled = 0;
    for (unsigned i = 0; i < 384; ++i)
        tiled += run_matrix_job(input, input, output, 16, 16, 16) != 0;
    REQUIRE(tiled > 200);
    owners(d, input, output, 0);
    clean();
}

static void matrix_backs_off_failed_preparation(void) {
    reset();
    enable_classified_image();
    state.plan_clock = 1;
    state.regular_ns = 100; state.classified_ns = 50;
    const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
    long d = device();
    long input = linea_gpu_buffer_new((unsigned long)d, bytes);
    long output = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(input > 0 && output > 0);
    for (unsigned trial = 0; trial < matrix_plan_trials; ++trial)
        measured_matrix(input, input, output, 16, 16, 16, (trial % 2) * 2);
    inject("AllocateMemory", 0);
    for (unsigned i = 0; i < 64; ++i)
        measured_matrix(input, input, output, 16, 16, 16, 0);
    REQUIRE(state.named_calls > 1 && state.named_calls <= 8);
    state.fail_name = NULL;
    unsigned tiled = 0;
    for (unsigned i = 0; i < 80; ++i)
        tiled += run_matrix_job(input, input, output, 16, 16, 16) != 0;
    REQUIRE(tiled > 16);
    owners(d, input, output, 0);
    clean();
}

static void matrix_overlapping_preparation_recovers(void) {
    reset();
    enable_classified_image();
    state.plan_clock = 1;
    state.regular_ns = 100; state.classified_ns = 50;
    const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
    long d = device(), scratch = buffer(d);
    long input = linea_gpu_buffer_new((unsigned long)d, bytes);
    long output = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(input > 0 && output > 0);
    for (unsigned trial = 0; trial < matrix_plan_trials; ++trial)
        measured_matrix(input, input, output, 16, 16, 16, (trial % 2) * 2);

    state.selective_completion = 1;
    state.dispatched_x = 1;
    long pending = linea_gpu_submit((unsigned long)input, (unsigned long)scratch,
        image_words, sizeof(image_words), 1);
    REQUIRE(pending > 0);
    const unsigned pending_fence = ID(((struct gpu_submission *)(uintptr_t)pending)->recording.fence);
    inject("AllocateMemory", 0);
    state.dispatched_x = 4;
    unsigned tiled = 0;
    for (unsigned i = 0; i < 144; ++i) {
        if (i == 64) {
            REQUIRE(state.named_calls <= 8);
            state.fail_name = NULL;
        }
        const unsigned indirect = state.indirect_calls;
        long job = linea_gpu_matmul((unsigned long)input, (unsigned long)input, (unsigned long)output,
            (uintptr_t)&matrix_images, 16, 16, 16);
        REQUIRE(job > 0);
        struct gpu_submission *submission = (struct gpu_submission *)(uintptr_t)job;
        REQUIRE(!submission->timing.started);
        tiled += state.indirect_calls > indirect;
        lock_state();
        state.fence_allowed[ID(submission->recording.fence)] = 1;
        changed();
        unlock_state();
        REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
        linea_gpu_submission_drop((unsigned long)job);
    }
    REQUIRE(tiled > 16);
    REQUIRE(state.named_calls > 1);
    lock_state();
    state.fence_allowed[pending_fence] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)pending) == 0);
    linea_gpu_submission_drop((unsigned long)pending);
    linea_gpu_buffer_drop((unsigned long)scratch);
    owners(d, input, output, 0);
    clean();
}

static void matrix_rejection_does_not_train_shape(void) {
    reset();
    enable_classified_image();
    state.plan_clock = 1;
    state.regular_ns = 100; state.classified_ns = 150;
    const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
    long d = device();
    long a = linea_gpu_buffer_new((unsigned long)d, bytes);
    long rejected = linea_gpu_buffer_new((unsigned long)d, bytes);
    long output = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(a > 0 && rejected > 0 && output > 0);
    uint32_t value = 1;
    REQUIRE(linea_gpu_buffer_write((unsigned long)rejected, &value, sizeof(value)) == 0);
    measured_matrix(a, a, output, 16, 16, 16, 0);
    state.classifier_reject = 1;
    state.classified_ns = 1; /* Misleading speed if rejected timings were accepted. */
    measured_matrix(rejected, a, output, 16, 16, 16, 2);
    measured_matrix(rejected, a, output, 16, 16, 16, 0);
    state.classifier_reject = 0;
    state.classified_ns = 150;
    /* The shape still needs its first successful classified sample. Its
     * accepted sample set then favors the regular path. */
    for (unsigned trial = 1; trial < matrix_plan_trials; ++trial)
        measured_matrix(a, a, output, 16, 16, 16, (trial % 2) * 2);
    measured_matrix(a, a, output, 16, 16, 16, 0);
    owners(d, a, rejected, output);
    clean();
}

static void matrix_training_recovers_after_rejections(void) {
    reset();
    enable_classified_image();
    state.plan_clock = 1;
    state.regular_ns = 100; state.classified_ns = 50;
    const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
    const long d = device();
    const long output = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(output > 0);
    struct gpu_device *device_state = (struct gpu_device *)(uintptr_t)d;
    struct gpu_matrix_plan *plan = &device_state->matrix_plans[0];
    uint32_t rejected = 1;
    for (unsigned trial = 0; trial < 2 * matrix_plan_trials; ++trial) {
        long input = linea_gpu_buffer_new((unsigned long)d, bytes);
        REQUIRE(input > 0);
        REQUIRE(linea_gpu_buffer_write((unsigned long)input, &rejected, sizeof(rejected)) == 0);
        measured_matrix(input, input, output, 16, 16, 16, 0);
        linea_gpu_buffer_drop((unsigned long)input);
    }
    REQUIRE(plan->policy.trials == 0 && plan->skip > 0);
    const unsigned skipped = plan->skip;
    for (unsigned trial = 0; trial < skipped + matrix_plan_trials; ++trial) {
        long input = linea_gpu_buffer_new((unsigned long)d, bytes);
        REQUIRE(input > 0);
        const unsigned indirect = trial < skipped ? 0 : ((trial - skipped) % 2) * 2;
        measured_matrix(input, input, output, 16, 16, 16, indirect);
        linea_gpu_buffer_drop((unsigned long)input);
    }
    REQUIRE(plan->policy.trials == matrix_plan_trials && plan->policy.winner);
    /* A calibrated shape also backs off after a sustained stream with
     * newly rejected inputs, then retries without forgetting its timing. */
    state.classifier_reject = 1;
    for (unsigned trial = 0; trial < matrix_plan_trials; ++trial) {
        long input = linea_gpu_buffer_new((unsigned long)d, bytes);
        REQUIRE(input > 0);
        REQUIRE(linea_gpu_buffer_write((unsigned long)input, &rejected, sizeof(rejected)) == 0);
        measured_matrix(input, input, output, 16, 16, 16, 2);
        linea_gpu_buffer_drop((unsigned long)input);
    }
    REQUIRE(plan->policy.trials == matrix_plan_trials && plan->policy.winner && plan->skip > 0);
    const unsigned cooling = plan->skip;
    state.classifier_reject = 0;
    for (unsigned trial = 0; trial <= cooling; ++trial) {
        long input = linea_gpu_buffer_new((unsigned long)d, bytes);
        REQUIRE(input > 0);
        measured_matrix(input, input, output, 16, 16, 16, trial == cooling ? 2 : 0);
        linea_gpu_buffer_drop((unsigned long)input);
    }
    REQUIRE(plan->policy.trials == matrix_plan_trials && plan->policy.winner && plan->misses == 0);
    owners(d, output, 0, 0);
    clean();
}

struct blocked_matrix {
    long left, right, output, job;
};

static void *submit_blocked_matrix(void *opaque) {
    struct blocked_matrix *work = opaque;
    work->job = linea_gpu_matmul((unsigned long)work->left, (unsigned long)work->right,
        (unsigned long)work->output, (uintptr_t)&matrix_images, 16, 16, 16);
    return NULL;
}

static void matrix_evidence_across_submissions(void) {
    for (unsigned written = 0; written < 3; ++written) {
        reset();
        enable_classified_image();
        state.plan_clock = 1;
        state.regular_ns = 100; state.classified_ns = 50;
        const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
        const long d = device();
        struct blocked_matrix work = {
            .left = linea_gpu_buffer_new((unsigned long)d, bytes),
            .right = linea_gpu_buffer_new((unsigned long)d, bytes),
            .output = linea_gpu_buffer_new((unsigned long)d, bytes),
        };
        long scratch = buffer(d);
        REQUIRE(work.left > 0 && work.right > 0 && work.output > 0 && scratch > 0);
        struct gpu_device *device_state = (struct gpu_device *)(uintptr_t)d;
        measured_matrix(work.left, work.right, work.output, 16, 16, 16, 0);
        struct gpu_matrix_plan *plan = &device_state->matrix_plans[0];
        REQUIRE(plan->policy.trials == 1);
        struct gpu_matrix_contents observed = {
            .key = plan->key,
            .left = ((struct gpu_buffer *)(uintptr_t)work.left)->content_identity,
            .right = ((struct gpu_buffer *)(uintptr_t)work.right)->content_identity,
        };

        state.hold_matrix_recording = 1;
        state.classifier_reject = 1;
        state.dispatched_x = 4;
        pthread_t matrix_thread;
        REQUIRE(pthread_create(&matrix_thread, NULL, submit_blocked_matrix, &work) == 0);
        struct timespec end = deadline();
        lock_state();
        while (!state.matrix_recorded) wait_changed(&end);
        REQUIRE(state.indirect_calls == 2);
        state.dispatched_x = 1;
        unlock_state();

        /* Queue another request ahead of the classified recording. Its
         * timing interferes in all cases, but read-only overlap preserves
         * the operand generations. */
        long input = written ? scratch : work.left;
        long output = written == 1 ? work.left : (written == 2 ? work.right : scratch);
        long concurrent = linea_gpu_submit((unsigned long)input, (unsigned long)output,
            image_words, sizeof(image_words), 1);
        REQUIRE(concurrent > 0);
        REQUIRE(linea_gpu_wait((unsigned long)concurrent) == 0);
        linea_gpu_submission_drop((unsigned long)concurrent);
        lock_state();
        state.resume_matrix_recording = 1;
        changed();
        unlock_state();
        REQUIRE(pthread_join(matrix_thread, NULL) == 0 && work.job > 0);
        REQUIRE(linea_gpu_wait((unsigned long)work.job) == 0);
        linea_gpu_submission_drop((unsigned long)work.job);
        REQUIRE(plan->policy.trials == 1);
        const struct gpu_matrix_contents *known = matrix_find_contents(device_state, observed);
        if (written) REQUIRE(!known);
        else REQUIRE(known && known->evidence == matrix_rejected);
        linea_gpu_buffer_drop((unsigned long)scratch);
        owners(d, work.left, work.right, work.output);
        clean();
    }
}

static void matrix_planning(void) {
    reset();
    enable_classified_image();
    state.plan_clock = 1;
    state.regular_ns = 100; state.classified_ns = 50;
    const unsigned long bytes = 528 * 528 * sizeof(uint32_t);
    state.storage_limit = (uint32_t)bytes;
    long d = device();
    long a = linea_gpu_buffer_new((unsigned long)d, bytes);
    long b = linea_gpu_buffer_new((unsigned long)d, bytes);
    long c = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(a > 0 && b > 0 && c > 0);
    /* The complete 512 cube starts on the regular path. Choose classification
     * only after paired samples favor it for this shape. */
    for (unsigned trial = 0; trial < matrix_plan_trials; ++trial)
        measured_matrix(a, b, c, 512, 512, 512, (trial % 2) * 2);
    measured_matrix(a, b, c, 512, 512, 512, 2);
    /* An overlapping real submission invalidates calibration even if both
     * fences subsequently succeed. Neither trial consumes the sample slot. */
    long scratch = buffer(d);
    lock_state(); state.allow_completion = 0; unlock_state();
    state.dispatched_x = 8;
    long overlap = linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c,
        (uintptr_t)&matrix_images, 16, 7, 32);
    REQUIRE(overlap > 0);
    state.dispatched_x = 1;
    long concurrent = linea_gpu_submit((unsigned long)a, (unsigned long)scratch,
        image_words, sizeof(image_words), 1);
    REQUIRE(concurrent > 0);
    release_completion();
    REQUIRE(linea_gpu_wait((unsigned long)overlap) == 0 && linea_gpu_wait((unsigned long)concurrent) == 0);
    linea_gpu_submission_drop((unsigned long)overlap);
    linea_gpu_submission_drop((unsigned long)concurrent);
    /* Calibrated shapes remain useful with independent work queued. */
    lock_state(); state.allow_completion = 0; unlock_state();
    state.dispatched_x = 1;
    concurrent = linea_gpu_submit((unsigned long)a, (unsigned long)scratch, image_words, sizeof(image_words), 1);
    REQUIRE(concurrent > 0);
    const unsigned before_indirect = state.indirect_calls;
    state.dispatched_x = 4096;
    overlap = linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c,
        (uintptr_t)&matrix_images, 512, 512, 512);
    REQUIRE(overlap > 0 && state.indirect_calls == before_indirect + 2);
    release_completion();
    REQUIRE(linea_gpu_wait((unsigned long)overlap) == 0 && linea_gpu_wait((unsigned long)concurrent) == 0);
    linea_gpu_submission_drop((unsigned long)overlap);
    linea_gpu_submission_drop((unsigned long)concurrent);
    linea_gpu_buffer_drop((unsigned long)scratch);
    /* Legal rectangular shapes get their own trials. No fixed size cutoff. */
    for (unsigned trial = 0; trial < matrix_plan_trials; ++trial)
        measured_matrix(a, b, c, 16, 7, 32, (trial % 2) * 2);
    measured_matrix(a, b, c, 16, 7, 32, 2);
    /* Partial output tiles are ineligible regardless of timing. */
    for (unsigned trial = 0; trial < matrix_plan_trials; ++trial)
        measured_matrix(a, b, c, 511, 512, 528, 0);

    uint32_t replacement = 1;
    REQUIRE(linea_gpu_buffer_write((unsigned long)a, &replacement, sizeof(replacement)) == 0);
    state.classifier_reject = 1;
    /* The new generation inherits the learned shape policy. The classifier
     * rejects this content once and subsequent requests use the regular path. */
    state.classified_ns = 10;
    measured_matrix(a, b, c, 512, 512, 512, 2);
    for (unsigned trial = 0; trial < matrix_plan_trials; ++trial)
        measured_matrix(a, b, c, 512, 512, 512, 0);

    /* A scheduled GPU write invalidates the generation-specific rejection. */
    state.dispatched_x = 1;
    long job = linea_gpu_submit((unsigned long)c, (unsigned long)a, image_words, sizeof(image_words), 1);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    measured_matrix(a, b, c, 512, 512, 512, 2);
    measured_matrix(a, b, c, 512, 512, 512, 0);
    state.classifier_reject = 0;
    measured_matrix(b, b, c, 512, 512, 512, 2);
    owners(d, a, b, c);
    clean();
}
static void classified_matrix(void) {
    const struct { const char *fail; unsigned nth; } failures[] = {
        { NULL, 0 }, { NULL, 0 }, { "CreateComputePipelines", 2 }, { "CreateComputePipelines", 3 },
        { "AllocateMemory", 1 }, { "BindBufferMemory", 1 }, { "MapMemory", 1 },
        { "AllocateDescriptorSets", 1 }, { "EndCommandBuffer", 1 }, { "QueueSubmit", 1 },
    };
    const unsigned long bytes = 512 * 512 * 4;
    for (unsigned i = 0; i < sizeof(failures)/sizeof(*failures); ++i) {
        reset();
        enable_classified_image();
        state.classifier_reject = i == 1;
        state.dispatched_x = 4096;
        long d = device();
        long a = linea_gpu_buffer_new((unsigned long)d, bytes);
        long c = linea_gpu_buffer_new((unsigned long)d, bytes);
        REQUIRE(a > 0 && c > 0);
        struct gpu_device *device_state = (struct gpu_device *)(uintptr_t)d;
        /* Seed a calibrated shape to isolate the production classifier's
         * resource construction and settlement. */
        device_state->matrix_plans[0] = (struct gpu_matrix_plan){
            .key = { .pipeline = 1, .rows = 512, .inner = 512, .columns = 512,
                     .minimum = matrix_fixture_minimum },
            .policy = { .trials = matrix_plan_trials, .winner = 1, .regular_budget = UINT64_MAX },
        };
        unsigned cpu = state.cpu_live, handles = state.live;
        if (failures[i].fail) inject(failures[i].fail, failures[i].nth);
        long job = linea_gpu_matmul((unsigned long)a, (unsigned long)a, (unsigned long)c, (uintptr_t)&matrix_images, 512, 512, 512);
        if (failures[i].fail && !strcmp(failures[i].fail, "QueueSubmit")) {
            REQUIRE(job == -ENOMEM && state.queue_submits == 0);
            dispatch_clean(cpu + 3, handles + 9);
            accessible(a); accessible(c);
        } else {
            REQUIRE(job > 0 && state.queue_submits == 1 && state.shader_bound == 4);
            REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
            linea_gpu_submission_drop((unsigned long)job);
            if (!failures[i].fail) REQUIRE(state.indirect_calls == 2);
            else {
                unsigned cached = i == 2 ? 1 : (i == 3 ? 2 : 3);
                dispatch_clean(cpu + cached + 1, handles + 3 * cached + 5);
                REQUIRE(device_state->matrix_plans[0].policy.winner);
            }
        }
        owners(d, a, c, 0); clean();
    }
}
static void pipeline_reuse(void) {
    reset();
    long d = device(), a = buffer(d), b = buffer(d);
    uint32_t words[5];
    memcpy(words, image_words, sizeof(words));
    struct linea_gpu_kernel kernel = {words, sizeof(words), 1};
    /* Fail the cache entry allocation after allocating the submission. */
    state.fail_cpu = state.cpu_calls + 2;
    REQUIRE(linea_gpu_zip((unsigned long)a, (unsigned long)a, (unsigned long)b, (uintptr_t)&kernel, 1) == -ENOMEM);
    accessible(a);
    accessible(b);
    inject("CreateComputePipelines", 2);
    long job = linea_gpu_zip((unsigned long)a, (unsigned long)a, (unsigned long)b, (uintptr_t)&kernel, 1);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    job = linea_gpu_zip((unsigned long)a, (unsigned long)a, (unsigned long)b, (uintptr_t)&kernel, 2);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    /* A distinct entry point must miss, and a failed creation is retryable. */
    REQUIRE(linea_gpu_reduce((unsigned long)a, (unsigned long)b, (uintptr_t)&kernel, 1, 0) == -ENOMEM);
    job = linea_gpu_reduce((unsigned long)a, (unsigned long)b, (uintptr_t)&kernel, 1, 0);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    ++words[3];
    job = linea_gpu_zip((unsigned long)a, (unsigned long)a, (unsigned long)b, (uintptr_t)&kernel, 1);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    REQUIRE(state.named_calls == 4);
    owners(d, a, b, 0);
    clean();
}
static void submission_reuse(void) {
    reset();
    long d = device(), input = buffer(d), a = buffer(d), b = buffer(d);
    long job = linea_gpu_submit((unsigned long)input, (unsigned long)a, image_words, sizeof(image_words), 1);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    state.fail_host = "pthread_create";
    inject("CreateCommandPool", 1);
    job = linea_gpu_submit((unsigned long)input, (unsigned long)b, image_words, sizeof(image_words), 2);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    REQUIRE(state.thread_calls == 1 && state.named_calls == 0);
    state.fail_host = NULL;
    inject("ResetFences", 1);
    REQUIRE(linea_gpu_submit((unsigned long)input, (unsigned long)a, image_words, sizeof(image_words), 1) == -ENOMEM);
    accessible(input); accessible(a); accessible(b);
    job = linea_gpu_submit((unsigned long)input, (unsigned long)a, image_words, sizeof(image_words), 1);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    REQUIRE(state.thread_calls == 1 && state.named_calls == 1);
    owners(d, input, a, b);
    clean();
}

static void mailbox_before_previous_release(void) {
    reset();
    long d = device(), input = buffer(d), first = buffer(d), second = buffer(d);
    lock_state(); state.allow_completion = 0; unlock_state();
    long previous = linea_gpu_submit((unsigned long)input, (unsigned long)first,
        image_words, sizeof(image_words), 1);
    REQUIRE(previous > 0);
    struct gpu_submission *old_job = (struct gpu_submission *)(uintptr_t)previous;
    lock_state();
    struct timespec end = deadline();
    while (!state.wait_entered) wait_changed(&end);
    state.paused_free = old_job;
    unlock_state();
    /* The public waiter can release its reference immediately after done
     * is published. Arrange for the worker to own the final release. */
    submission_release(old_job);
    release_completion();
    lock_state();
    end = deadline();
    while (!state.entered_free) wait_changed(&end);
    unlock_state();

    long pending = linea_gpu_submit((unsigned long)input, (unsigned long)second,
        image_words, sizeof(image_words), 1);
    REQUIRE(pending > 0);
    struct gpu_submission *next_job = (struct gpu_submission *)(uintptr_t)pending;
    unsigned fence = ID(next_job->recording.fence);
    lock_state();
    REQUIRE(state.thread_calls == 1 && !state.fence_entered[fence]);
    unlock_state();
    owners(d, input, first, second);
    lock_state();
    state.release_free = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)pending) == 0);
    linea_gpu_submission_drop((unsigned long)pending);
    clean();
}

static void reused_worker_submit_failure(void) {
    reset();
    long d = device(), input = buffer(d), output = buffer(d);
    const unsigned cpu = state.cpu_live, resources = state.live;
    long job = linea_gpu_submit((unsigned long)input, (unsigned long)output,
        image_words, sizeof(image_words), 1);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    dispatch_clean(cpu + 2, resources + 8);

    /* The queue refuses work after the previous recording and worker have
     * been removed from the idle cache. Both must be released once. */
    inject("QueueSubmit", 1);
    REQUIRE(linea_gpu_submit((unsigned long)input, (unsigned long)output,
        image_words, sizeof(image_words), 1) == -ENOMEM);
    dispatch_clean(cpu + 1, resources + 3);
    REQUIRE(state.thread_calls == 1);
    accessible(input);
    accessible(output);
    job = linea_gpu_submit((unsigned long)input, (unsigned long)output,
        image_words, sizeof(image_words), 1);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    REQUIRE(state.thread_calls == 2);
    owners(d, input, output, 0);
    clean();
}

static void alternating_recordings(void) {
    reset();
    long d = device(), input = buffer(d), output = buffer(d);
    uint32_t alternate[sizeof(image_words) / sizeof(*image_words)];
    memcpy(alternate, image_words, sizeof(alternate));
    ++alternate[3];
    const uint32_t *images[] = {image_words, alternate};
    for (unsigned i = 0; i < 4; ++i) {
        if (i == 2) inject("CreateCommandPool", 1);
        long job = linea_gpu_submit((unsigned long)input, (unsigned long)output,
            images[i % 2], sizeof(image_words), 1);
        REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
        linea_gpu_submission_drop((unsigned long)job);
    }
    REQUIRE(state.named_calls == 0);

    /* Losing one recording on a fence reset must leave the other reusable. */
    inject("ResetFences", 1);
    REQUIRE(linea_gpu_submit((unsigned long)input, (unsigned long)output,
        image_words, sizeof(image_words), 1) == -ENOMEM);
    inject("CreateCommandPool", 1);
    long job = linea_gpu_submit((unsigned long)input, (unsigned long)output,
        alternate, sizeof(alternate), 1);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    REQUIRE(state.named_calls == 0);

    inject(NULL, 0);
    uint32_t third[sizeof(alternate) / sizeof(*alternate)];
    memcpy(third, alternate, sizeof(third));
    ++third[3];
    const uint32_t *fresh[] = {image_words, third};
    for (unsigned i = 0; i < 2; ++i) {
        job = linea_gpu_submit((unsigned long)input, (unsigned long)output, fresh[i], sizeof(third), 1);
        REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
        linea_gpu_submission_drop((unsigned long)job);
    }
    /* The third pipeline evicted the least recently completed recording. */
    inject("CreateCommandPool", 1);
    job = linea_gpu_submit((unsigned long)input, (unsigned long)output, image_words, sizeof(image_words), 1);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    REQUIRE(state.named_calls == 0);
    REQUIRE(linea_gpu_submit((unsigned long)input, (unsigned long)output, alternate, sizeof(alternate), 1) == -ENOMEM);
    REQUIRE(state.named_calls == 1);
    accessible(input);
    accessible(output);
    owners(d, input, output, 0);
    clean();
}

static void transfers(void) {
    reset(); long d = device(), a = buffer(d); uint32_t value = 0x12345678;
    REQUIRE(linea_gpu_upload((unsigned long)a, (unsigned long)(uintptr_t)&value, sizeof(value)) == 0);
    long downloaded = linea_gpu_download_owned((unsigned long)a, sizeof(value));
    REQUIRE(downloaded > 0);
    uint32_t *snapshot = (uint32_t *)(uintptr_t)downloaded;
    REQUIRE(*snapshot == 0x12345678);
    *snapshot = 0x87654321;
    REQUIRE(linea_gpu_download_into((unsigned long)a, (unsigned long)(uintptr_t)&value, sizeof(value)) == 0);
    REQUIRE(value == 0x12345678); /* Host mutation must not change the device buffer. */
    long empty = linea_gpu_download_owned((unsigned long)a, 0);
    REQUIRE(empty > 0);
    linea_free((unsigned long)empty, 1, 8);
    REQUIRE(linea_gpu_download_owned((unsigned long)a, 65) == -EINVAL);
    REQUIRE(linea_gpu_buffer_read((unsigned long)a, NULL, 0) == 0);
    REQUIRE(linea_gpu_buffer_write((unsigned long)a, NULL, 0) == 0);
    REQUIRE(linea_gpu_buffer_read((unsigned long)a, NULL, 65) == -EINVAL);
    REQUIRE(linea_gpu_buffer_write((unsigned long)a, NULL, 65) == -EINVAL);
    inject("FlushMappedMemoryRanges", 1); state.fail_result = VK_ERROR_MEMORY_MAP_FAILED;
    REQUIRE(linea_gpu_buffer_write((unsigned long)a, &value, sizeof(value)) == -EIO);
    inject("InvalidateMappedMemoryRanges", 1); value = 0xfeedface;
    REQUIRE(linea_gpu_download_into((unsigned long)a, (unsigned long)(uintptr_t)&value, sizeof(value)) == -EIO);
    REQUIRE(value == 0xfeedface);
    inject("InvalidateMappedMemoryRanges", 1);
    REQUIRE(linea_gpu_download_owned((unsigned long)a, sizeof(value)) == -EIO);
    owners(d, a, 0, 0); clean();
    REQUIRE(*snapshot == 0x87654321); /* Download keeps no device owner alive. */
    linea_free((unsigned long)downloaded, sizeof(value), 8);
}
static void boolean_transfers(void) {
    reset();
    long d = device(), a = buffer(d);
    unsigned long handle = (unsigned long)a;
    unsigned char values[] = {1, 0, 1};
    REQUIRE(linea_gpu_upload_bool(handle, (unsigned long)(uintptr_t)values, 3) == 0);
    uint32_t words[3] = {0};
    REQUIRE(linea_gpu_buffer_read(handle, words, sizeof(words)) == 0);
    REQUIRE(words[0] == 1 && words[1] == 0 && words[2] == 1);

    words[2] = UINT32_MAX;
    REQUIRE(linea_gpu_buffer_write(handle, words, sizeof(words)) == 0);
    long snapshot = linea_gpu_download_bool_owned(handle, 3);
    REQUIRE(snapshot > 0);
    REQUIRE(memcmp((const void *)(uintptr_t)snapshot, values, sizeof(values)) == 0);
    linea_free((unsigned long)snapshot, sizeof(values), 8);

    unsigned char destination[] = {0, 1, 0, 42};
    unsigned long at = (unsigned long)(uintptr_t)destination;
    inject("InvalidateMappedMemoryRanges", 1);
    state.fail_result = VK_ERROR_MEMORY_MAP_FAILED;
    REQUIRE(linea_gpu_download_bool_into(handle, at, 3) == -EIO);
    REQUIRE(destination[0] == 0 && destination[1] == 1 && destination[2] == 0);
    inject(NULL, 0);
    REQUIRE(linea_gpu_download_bool_into(handle, at, 3) == 0);
    REQUIRE(memcmp(destination, values, sizeof(values)) == 0 && destination[3] == 42);
    REQUIRE(linea_gpu_download_bool_into(handle, at, 17) == -EINVAL);
    REQUIRE(linea_gpu_download_bool_into(handle, at, ULONG_MAX) == -EOVERFLOW);
    REQUIRE(linea_gpu_download_bool_owned(handle, ULONG_MAX) == -EOVERFLOW);
    REQUIRE(linea_gpu_upload_bool(handle, at, ULONG_MAX) == -EOVERFLOW);
    owners(d, a, 0, 0);
    clean();
}

static void arena_geometry(void) {
    reset(); long d = device();
    long arena = linea_gpu_arena_new((unsigned long)d, 0); REQUIRE(arena > 0);
    REQUIRE(linea_gpu_arena_buffer_new((unsigned long)arena, 0) == -ENOMEM);
    REQUIRE(state.memory_calls == 0); REQUIRE(linea_gpu_arena_reset((unsigned long)arena) == 0);
    linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d); clean();
    for (unsigned cap = 255; cap <= 256; ++cap) {
        reset(); d = device(); arena = linea_gpu_arena_new((unsigned long)d, cap); REQUIRE(arena > 0);
        long a = linea_gpu_arena_buffer_new((unsigned long)arena, 4);
        if (cap == 255) { REQUIRE(a == -ENOMEM); REQUIRE(!state.memory_calls); }
        else {
            REQUIRE(a > 0); long b = linea_gpu_buffer_sized_like((unsigned long)a, 4); REQUIRE(b > 0);
            uint32_t x = 0xfeed1234, y = 0x1234feed, got = 0;
            REQUIRE(linea_gpu_buffer_write((unsigned long)a, &x, 4) == 0);
            REQUIRE(linea_gpu_buffer_write((unsigned long)b, &y, 4) == 0);
            REQUIRE(state.last_flush.offset == 64 && state.last_flush.size == 64);
            REQUIRE(linea_gpu_buffer_read((unsigned long)a, &got, 4) == 0 && got == x);
            REQUIRE(linea_gpu_buffer_read((unsigned long)b, &got, 4) == 0 && got == y);
            unsigned calls = state.memory_calls;
            REQUIRE(linea_gpu_arena_reset((unsigned long)arena) == 0);
            REQUIRE(linea_gpu_arena_buffer_new((unsigned long)arena, 4) > 0);
            REQUIRE(state.memory_calls == calls);
        }
        linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d); clean();
    }
    reset(); state.descriptor_align = 24; state.atom = 40; state.requirement_round = 1;
    d = device(); arena = linea_gpu_arena_new((unsigned long)d, 512); REQUIRE(arena > 0);
    long first = linea_gpu_arena_buffer_new((unsigned long)arena, 4), second = linea_gpu_buffer_sized_like((unsigned long)first, 4);
    REQUIRE(first > 0 && second > 0);
    REQUIRE(((struct gpu_buffer *)(uintptr_t)second)->offset == 120);
    struct gpu_buffer overlapping = *(struct gpu_buffer *)(uintptr_t)first;
    REQUIRE(linea_gpu_submit((unsigned long)first, (unsigned long)(uintptr_t)&overlapping, image_words, sizeof(image_words), 1) == -EINVAL);
    linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d); clean();
}
static void system_buffer_independence(void) {
    reset(); long d = device(), a = buffer(d); linea_gpu_close((unsigned long)d);
    long sibling = linea_gpu_buffer_sized_like((unsigned long)a, 4); REQUIRE(sibling > 0);
    uint32_t word = 0x7fc12345, got = 0;
    REQUIRE(linea_gpu_buffer_write((unsigned long)sibling, &word, 4) == 0);
    linea_gpu_buffer_drop((unsigned long)a);
    REQUIRE(linea_gpu_buffer_read((unsigned long)sibling, &got, 4) == 0 && got == word);
    linea_gpu_buffer_drop((unsigned long)sibling); clean();
}
static void result_buffer_reuse(void) {
    reset(); long d = device(), input = buffer(d);
    long first = linea_gpu_result_buffer_sized_like((unsigned long)input, 64); REQUIRE(first > 0);
    linea_gpu_buffer_drop((unsigned long)first);
    inject("CreateBuffer", 1);
    long reused = linea_gpu_result_buffer_sized_like((unsigned long)input, 64); REQUIRE(reused > 0);
    REQUIRE(linea_gpu_result_buffer_sized_like((unsigned long)input, 64) == -ENOMEM);
    linea_gpu_buffer_drop((unsigned long)reused);
    linea_gpu_close((unsigned long)d);
    linea_gpu_buffer_drop((unsigned long)input); clean();
}
static void arena_allocation_fallback(void) {
    const char *stages[] = {"CreateBuffer", "AllocateMemory", "BindBufferMemory", "MapMemory"};
    const VkResult recoverable[] = {VK_ERROR_OUT_OF_HOST_MEMORY, VK_ERROR_OUT_OF_DEVICE_MEMORY};
    for (unsigned stage = 0; stage < sizeof(stages) / sizeof(*stages); ++stage) {
        for (unsigned kind = 0; kind < sizeof(recoverable) / sizeof(*recoverable); ++kind) {
            reset(); long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 131072); REQUIRE(arena > 0);
            inject(stages[stage], 1); state.fail_result = recoverable[kind];
            long view = linea_gpu_arena_buffer_new((unsigned long)arena, 4); REQUIRE(view > 0);
            struct gpu_arena *a = (struct gpu_arena *)(uintptr_t)arena;
            REQUIRE(state.named_calls == 2 && a->blocks == a->current && !a->blocks->next);
            REQUIRE(a->blocks->capacity == 4 && a->blocks->cursor == 4);
            REQUIRE(a->committed == 256 && a->blocks->allocated == 256);
            uint32_t word = 0x5aabc123, got = 0;
            REQUIRE(linea_gpu_buffer_write((unsigned long)view, &word, 4) == 0);
            REQUIRE(linea_gpu_buffer_read((unsigned long)view, &got, 4) == 0 && got == word);
            linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d); clean();
        }
    }
    /* A failed preferred-block metadata allocation is recoverable too. The
     * already allocated view is published only after the smaller block works. */
    reset(); long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 131072); REQUIRE(arena > 0);
    state.fail_cpu = state.cpu_calls + 2;
    long view = linea_gpu_arena_buffer_new((unsigned long)arena, 4); REQUIRE(view > 0);
    struct gpu_arena *a = (struct gpu_arena *)(uintptr_t)arena;
    REQUIRE(a->blocks->capacity == 4 && a->committed == 256);
    linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d); clean();
    /* If the exact retry also fails, neither attempt commits arena state. */
    reset(); d = device(); arena = linea_gpu_arena_new((unsigned long)d, 131072); REQUIRE(arena > 0);
    a = (struct gpu_arena *)(uintptr_t)arena;
    inject("AllocateMemory", 1); state.fail_cpu = state.cpu_calls + 3;
    REQUIRE(linea_gpu_arena_buffer_new((unsigned long)arena, 4) == -ENOMEM);
    REQUIRE(!a->blocks && !a->current && !a->views && !a->committed);
    state.fail_name = NULL; state.fail_cpu = 0;
    REQUIRE(linea_gpu_arena_buffer_new((unsigned long)arena, 4) > 0);
    linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d); clean();
    /* A smaller allocation cannot recover device loss or other API errors. */
    const VkResult refused[] = {VK_ERROR_DEVICE_LOST, VK_ERROR_INITIALIZATION_FAILED, VK_ERROR_FEATURE_NOT_PRESENT};
    for (unsigned kind = 0; kind < sizeof(refused) / sizeof(*refused); ++kind) {
        reset(); d = device(); arena = linea_gpu_arena_new((unsigned long)d, 131072); REQUIRE(arena > 0);
        a = (struct gpu_arena *)(uintptr_t)arena;
        inject("CreateBuffer", 1); state.fail_result = refused[kind];
        REQUIRE(linea_gpu_arena_buffer_new((unsigned long)arena, 4) == (kind == 2 ? -ENODEV : -EIO));
        REQUIRE(state.named_calls == 1 && !a->blocks && !a->views && !a->committed);
        if (kind == 0) REQUIRE(linea_gpu_arena_buffer_new((unsigned long)arena, 4) == -EIO && state.named_calls == 1);
        linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d); clean();
    }
    reset(); d = device(); arena = linea_gpu_arena_new((unsigned long)d, 131072); REQUIRE(arena > 0);
    unsigned calls = state.cpu_calls;
    inject("CreateBuffer", 1); state.fail_result = VK_ERROR_DEVICE_LOST;
    REQUIRE(linea_gpu_arena_buffer_new((unsigned long)arena, ULONG_MAX) == -EOVERFLOW);
    REQUIRE(!state.named_calls && state.cpu_calls == calls && !((struct gpu_device *)(uintptr_t)d)->terminal);
    linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d); clean();
}
static void arena_failures(void) {
    const char *stages[] = {"CreateBuffer", "AllocateMemory", "BindBufferMemory", "MapMemory"};
    for (unsigned stage = 0; stage < 6; ++stage) {
        reset(); long d = device(); long arena = linea_gpu_arena_new((unsigned long)d, 131072); REQUIRE(arena > 0);
        long first = linea_gpu_arena_buffer_new((unsigned long)arena, 65536); REQUIRE(first > 0);
        uint32_t sentinel = 0xabcddcba, got = 0;
        REQUIRE(linea_gpu_buffer_write((unsigned long)first, &sentinel, 4) == 0);
        struct gpu_arena *a = (struct gpu_arena *)(uintptr_t)arena;
        unsigned long cursor = a->blocks->cursor, committed = a->committed;
        if (stage < 4) inject(stages[stage], 1); else state.fail_cpu = state.cpu_calls + (stage == 4 ? 1u : 2u);
        /* Fill retained capacity before forcing transactional growth failure. */
        long fail = linea_gpu_arena_buffer_new((unsigned long)arena, 65536);
        REQUIRE(fail == -ENOMEM); REQUIRE(a->committed == committed && a->blocks->cursor == cursor);
        REQUIRE(linea_gpu_buffer_read((unsigned long)first, &got, 4) == 0 && got == sentinel);
        state.fail_name = NULL; state.fail_cpu = 0;
        REQUIRE(linea_gpu_arena_buffer_new((unsigned long)arena, 4) > 0);
        linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d); clean();
    }
    /* Preferred 273 rounds to 401, rejected without AllocateMemory. The
     * minimum four-byte buffer commits 145 including a partial final atom. */
    reset(); state.requirement_round = 128; state.requirement_extra = 17;
    long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 273); REQUIRE(arena > 0);
    long empty = linea_gpu_arena_buffer_new((unsigned long)arena, 0); REQUIRE(empty > 0);
    REQUIRE(state.memory_calls == 1); REQUIRE(((struct gpu_arena *)(uintptr_t)arena)->committed == 145);
    REQUIRE(linea_gpu_buffer_read((unsigned long)empty, NULL, 0) == 0);
    REQUIRE(linea_gpu_buffer_write((unsigned long)empty, NULL, 0) == 0);
    REQUIRE(state.last_flush.memory == VK_NULL_HANDLE && state.last_invalidate.memory == VK_NULL_HANDLE);
    linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d); clean();
    reset(); state.requirement_round = 1; state.requirement_extra = 13;
    d = device(); arena = linea_gpu_arena_new((unsigned long)d, 145); REQUIRE(arena > 0);
    long a = linea_gpu_arena_buffer_new((unsigned long)arena, 132); REQUIRE(a > 0);
    unsigned char data[132]; memset(data, 0xa5, sizeof(data));
    REQUIRE(linea_gpu_buffer_write((unsigned long)a, data, sizeof(data)) == 0);
    REQUIRE(state.last_flush.offset == 0 && state.last_flush.size == 145);
    REQUIRE(linea_gpu_arena_reset((unsigned long)arena) == 0);
    a = linea_gpu_arena_buffer_new((unsigned long)arena, 4); REQUIRE(a > 0);
    long tail = linea_gpu_buffer_sized_like((unsigned long)a, 68); REQUIRE(tail > 0);
    REQUIRE(linea_gpu_buffer_write((unsigned long)tail, data, 68) == 0);
    REQUIRE(state.last_flush.offset == 64 && state.last_flush.size == 81);
    REQUIRE(linea_gpu_buffer_read((unsigned long)tail, data, 68) == 0);
    REQUIRE(state.last_invalidate.offset == 64 && state.last_invalidate.size == 81);
    linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d); clean();
}
static void release_completion(void);
static void wait_started(void);
struct host_work { long buffer, output, result; int write, submit; uint32_t word; };
static void *host_worker(void *raw) {
    struct host_work *work = raw;
    lock_state(); ++state.host_workers; changed(); unlock_state();
    if (work->submit) work->result = linea_gpu_submit((unsigned long)work->buffer,
        (unsigned long)work->output, image_words, sizeof(image_words), 1);
    else if (work->write) work->result = linea_gpu_buffer_write((unsigned long)work->buffer, &work->word, 4);
    else work->result = linea_gpu_buffer_read((unsigned long)work->buffer, &work->word, 4);
    return NULL;
}
static void concurrent_host_access(void) {
    /* Two shared downloads; then each host direction versus a real submission.
     * The latter holds the fake fence pending until host access is tested. */
    for (unsigned step = 0; step < 3; ++step) {
        unsigned variant = (step + 1) % 3;
        reset(); state.allow_completion = 0;
        long d = device(), a = buffer(d), output = buffer(d);
        state.monitor_host = 1;
        state.host_reference_lock = &((struct gpu_device *)(uintptr_t)d)->references_lock;
        struct host_work first = { .buffer = a, .write = variant == 2, .word = 0x3f800000 };
        struct host_work second = { .buffer = a, .output = output, .submit = variant != 0 };
        pthread_t first_thread, second_thread;
        REQUIRE(pthread_create(&first_thread, NULL, host_worker, &first) == 0);
        struct timespec end = deadline(); lock_state();
        while (!state.host_entries) wait_changed(&end);
        unlock_state();
        REQUIRE(pthread_create(&second_thread, NULL, host_worker, &second) == 0);
        lock_state(); while (state.host_workers != 2) wait_changed(&end);
        if (!state.host_guarded) {
            while (variant == 0 ? state.host_entries != 2 : !state.gpu_pending) wait_changed(&end);
        }
        state.allow_host = 1; changed(); unlock_state();
        REQUIRE(pthread_join(first_thread, NULL) == 0);
        REQUIRE(pthread_join(second_thread, NULL) == 0);
        REQUIRE(first.result == 0);
        if (variant == 0) REQUIRE(second.result == 0);
        else {
            REQUIRE(second.result > 0); wait_started();
            uint32_t word = 0;
            REQUIRE(linea_gpu_buffer_read((unsigned long)a, &word, 4) == -EBUSY);
            release_completion();
            REQUIRE(linea_gpu_wait((unsigned long)second.result) == 0);
            linea_gpu_submission_drop((unsigned long)second.result);
        }
        REQUIRE(state.host_peak == 1);
        REQUIRE(!state.submit_host_overlap);
        state.monitor_host = 0;
        owners(d, a, output, 0); clean();
    }
}
static void linear_dispatch_grid(void) {
    uint32_t x, y;
    const unsigned long max_groups = ceil_div(UINT32_MAX, gpu_workgroup_width);
    REQUIRE(dispatch_grid(max_groups, 65535, 65535, 1, gpu_workgroup_width, &x, &y));
    REQUIRE((uint64_t)x * y == max_groups);
    REQUIRE(x <= 65535 && y <= 65535);

    reset();
    state.group_limit_x = state.group_limit_y = 3;
    const unsigned long count = 257, bytes = count * 4;
    long d = device();
    long a = linea_gpu_buffer_new((unsigned long)d, bytes);
    long b = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(a > 0 && b > 0);
    const struct linea_gpu_kernel grid = {image_words, sizeof(image_words), LINEA_GPU_KERNEL_LINEAR_GRID};
    const struct linea_gpu_kernel legacy = {image_words, sizeof(image_words), 0};
    REQUIRE(linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&legacy, count) == -EOVERFLOW);
    state.dispatched_x = 3;
    state.dispatched_y = 2;
    long job = linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&grid, count);
    REQUIRE(job > 0);
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    owners(d, a, b, 0);
    clean();

    reset();
    state.group_limit_x = 3;
    state.group_limit_y = 1;
    d = device();
    a = linea_gpu_buffer_new((unsigned long)d, bytes);
    b = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(a > 0 && b > 0);
    REQUIRE(linea_gpu_map((unsigned long)a, (unsigned long)b, (uintptr_t)&grid, count) == -EOVERFLOW);
    owners(d, a, b, 0);
    clean();
}

static void narrowing(void) {
    reset(); long d = device(), a = buffer(d), b = buffer(d), c = buffer(d);
    const unsigned long wide = (unsigned long)UINT32_MAX + 1;
    struct linea_gpu_kernel kernel = { image_words, sizeof(image_words), 1 };
    REQUIRE(linea_gpu_submit((unsigned long)a, (unsigned long)c, image_words, sizeof(image_words), wide) == -EINVAL);
    REQUIRE(linea_gpu_reduce((unsigned long)a, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, wide, 0) == -EINVAL);
    REQUIRE(linea_gpu_reduce((unsigned long)a, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, 0, wide) == -EINVAL);
    REQUIRE(linea_gpu_map_uniform((unsigned long)a, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, wide, 0) == -EINVAL);
    REQUIRE(linea_gpu_map_uniform((unsigned long)a, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, 0, wide) == -EINVAL);
    REQUIRE(linea_gpu_zip((unsigned long)a, (unsigned long)b, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, wide) == -EINVAL);
    REQUIRE(linea_gpu_zip((unsigned long)a, (unsigned long)b, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, 17) == -EINVAL);
    kernel.kind = LINEA_GPU_KERNEL_ZIP_WORDS;
    REQUIRE(linea_gpu_reduce((unsigned long)a, (unsigned long)c, (uintptr_t)&kernel, 1, 0) == -EINVAL);
    REQUIRE(linea_gpu_map_uniform((unsigned long)a, (unsigned long)c, (uintptr_t)&kernel, 1, 0) == -EINVAL);
    long words = linea_gpu_zip((unsigned long)a, (unsigned long)b, (unsigned long)c, (uintptr_t)&kernel, 1);
    REQUIRE(words > 0 && linea_gpu_wait((unsigned long)words) == 0);
    linea_gpu_submission_drop((unsigned long)words);
    REQUIRE(linea_gpu_outer_words((unsigned long)a, (unsigned long)b, (unsigned long)c, (uintptr_t)&kernel, wide, 1) == -EOVERFLOW);
    REQUIRE(linea_gpu_outer_words((unsigned long)a, (unsigned long)b, (unsigned long)c, (uintptr_t)&kernel, UINT32_MAX, 2) == -EOVERFLOW);
    REQUIRE(linea_gpu_outer_words((unsigned long)a, (unsigned long)b, (unsigned long)c, (uintptr_t)&kernel, 1, 17) == -EINVAL);
    REQUIRE(linea_gpu_outer_words((unsigned long)a, (unsigned long)b, (unsigned long)c, (uintptr_t)&kernel, 5, 5) == -EINVAL);
    kernel.kind = 2;
    REQUIRE(linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, wide, 0, 0) == -EOVERFLOW);
    REQUIRE(linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, 0, wide, 0) == -EOVERFLOW);
    REQUIRE(linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, 0, 0, wide) == -EOVERFLOW);
    REQUIRE(linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, UINT32_MAX, 2, 1) == -EOVERFLOW);
    REQUIRE(linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, 1, UINT32_MAX, 2) == -EOVERFLOW);
    REQUIRE(linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, UINT32_MAX, 1, 2) == -EOVERFLOW);
    const unsigned long batched = (uintptr_t)&kernel;
    REQUIRE(linea_gpu_batched_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, 0, 1, 1, 1, 1) == -EINVAL);
    REQUIRE(linea_gpu_batched_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, batched, wide, 1, 1, 1) == -EOVERFLOW);
    REQUIRE(linea_gpu_batched_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, batched, 2, UINT32_MAX, 0, 1) == -EOVERFLOW);
    REQUIRE(linea_gpu_batched_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, batched, 2, 1, UINT32_MAX, 1) == -EOVERFLOW);
    REQUIRE(linea_gpu_batched_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, batched, 5, 2, 2, 2) == -EINVAL);
    long product = linea_gpu_batched_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, batched, 2, 2, 2, 2);
    REQUIRE(product > 0 && linea_gpu_wait((unsigned long)product) == 0);
    linea_gpu_submission_drop((unsigned long)product);
    long empty = linea_gpu_batched_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, batched, wide, 0, wide, 0);
    REQUIRE(empty > 0 && linea_gpu_wait((unsigned long)empty) == 0);
    linea_gpu_submission_drop((unsigned long)empty);
    owners(d, a, b, c); clean();
}

static void strided_copy_checks_geometry_before_dispatch(void) {
    reset();
    const long d = device(), input = buffer(d), output = buffer(d);
    const uint64_t extent[] = {4, 4}, strides[] = {4, 1};
    const uint64_t bad_stride[] = {8, 1}, short_extent[] = {1, 4}, zero_extent[] = {0, 4};
    const unsigned long at = (uintptr_t)extent, index = (uintptr_t)strides;
    REQUIRE(linea_gpu_copy_strided((unsigned long)input, (unsigned long)output, at, index, 2, 2, 0) == -EINVAL);
    REQUIRE(linea_gpu_copy_strided((unsigned long)input, (unsigned long)output, (uintptr_t)short_extent, index, 2, 4, 0) == -EINVAL);
    REQUIRE(linea_gpu_copy_strided((unsigned long)input, (unsigned long)output, (uintptr_t)zero_extent, index, 2, 4, 0) == -EINVAL);
    REQUIRE(linea_gpu_copy_strided((unsigned long)input, (unsigned long)output, at, (uintptr_t)bad_stride, 2, 4, 0) == -EINVAL);
    REQUIRE(linea_gpu_copy_strided((unsigned long)input, (unsigned long)output, at, index, UINT32_MAX, 4, 0) == -EOVERFLOW);
    REQUIRE(linea_gpu_copy_strided((unsigned long)input, (unsigned long)output, 0, 0, 2, 4, 0) == -EINVAL);
    REQUIRE(linea_gpu_copy_strided((unsigned long)input, (unsigned long)output, at, index, 2, 4, 1) == -EINVAL);
    REQUIRE(linea_gpu_copy_strided((unsigned long)input, (unsigned long)output, at, index, 2, 4, 16) == -EINVAL);
    state.fail_cpu = state.cpu_calls + 1;
    REQUIRE(linea_gpu_copy_strided((unsigned long)input, (unsigned long)output, at, index, 2, 4, 0) == -ENOMEM);
    state.fail_cpu = 0;
    const long job = linea_gpu_copy_strided((unsigned long)input, (unsigned long)output, at, index, 2, 4, 0);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    const uint64_t slice_extent[] = {2, 2};
    const long slice = linea_gpu_buffer_new((unsigned long)d, 16);
    REQUIRE(slice > 0);
    const long cropped = linea_gpu_copy_strided((unsigned long)input, (unsigned long)slice, (uintptr_t)slice_extent, index, 2, 4, 5);
    REQUIRE(cropped > 0 && linea_gpu_wait((unsigned long)cropped) == 0);
    linea_gpu_submission_drop((unsigned long)cropped);
    linea_gpu_buffer_drop((unsigned long)slice);
    owners(d, input, output, 0);
    clean();
}

static void axis_reduce_checks_geometry_before_dispatch(void) {
    reset();
    const long d = device(), input = buffer(d);
    const long output = linea_gpu_buffer_new((unsigned long)d, 16);
    REQUIRE(output > 0);
    const struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 1};
    const unsigned long handle = (uintptr_t)&kernel;
    const uint64_t source[] = {4, 4}, output_shape[] = {4, 1};
    const uint64_t short_source[] = {4, 2}, impossible_output[] = {2, 2}, empty_source[] = {4, 0};
    const unsigned long from = (uintptr_t)source, kept = (uintptr_t)output_shape;
    REQUIRE(linea_gpu_reduce_axes((unsigned long)input, (unsigned long)output, handle, (uintptr_t)short_source, kept, 2, 0) == -EINVAL);
    REQUIRE(linea_gpu_reduce_axes((unsigned long)input, (unsigned long)output, handle, from, (uintptr_t)impossible_output, 2, 0) == -EINVAL);
    REQUIRE(linea_gpu_reduce_axes((unsigned long)input, (unsigned long)output, handle, (uintptr_t)empty_source, kept, 2, 0) == -EINVAL);
    REQUIRE(linea_gpu_reduce_axes((unsigned long)input, (unsigned long)output, handle, from, kept, UINT32_MAX, 0) == -EOVERFLOW);
    REQUIRE(linea_gpu_reduce_axes((unsigned long)input, (unsigned long)output, handle, 0, kept, 2, 0) == -EINVAL);
    state.fail_cpu = state.cpu_calls + 1;
    REQUIRE(linea_gpu_reduce_axes((unsigned long)input, (unsigned long)output, handle, from, kept, 2, 0) == -ENOMEM);
    state.fail_cpu = 0;
    const long folded = linea_gpu_reduce_axes((unsigned long)input, (unsigned long)output, handle, from, kept, 2, 0);
    REQUIRE(folded > 0 && linea_gpu_wait((unsigned long)folded) == 0);
    linea_gpu_submission_drop((unsigned long)folded);
    const long scan_output = buffer(d);
    REQUIRE(linea_gpu_scan_axis((unsigned long)input, (unsigned long)output, handle, 4, 4, 0, 0) == -EINVAL);
    REQUIRE(linea_gpu_scan_axis((unsigned long)input, (unsigned long)scan_output, handle, 0, 4, 0, 0) == -EINVAL);
    REQUIRE(linea_gpu_scan_axis((unsigned long)input, (unsigned long)scan_output, handle, 4, 0, 0, 0) == -EINVAL);
    REQUIRE(linea_gpu_scan_axis((unsigned long)input, (unsigned long)scan_output, handle, 3, 4, 0, 0) == -EINVAL);
    REQUIRE(linea_gpu_scan_axis((unsigned long)input, (unsigned long)scan_output, handle, 4, ULONG_MAX, 0, 0) == -EINVAL);
    REQUIRE(linea_gpu_scan_axis((unsigned long)input, (unsigned long)input, handle, 4, 4, 0, 0) == -EINVAL);
    REQUIRE(linea_gpu_scan_axis((unsigned long)input, (unsigned long)scan_output, handle, 4, 4, 0, 2) == -EINVAL);
    const long scanned = linea_gpu_scan_axis((unsigned long)input, (unsigned long)scan_output, handle, 4, 4, 0, 1);
    REQUIRE(scanned > 0 && linea_gpu_wait((unsigned long)scanned) == 0);
    linea_gpu_submission_drop((unsigned long)scanned);
    linea_gpu_buffer_drop((unsigned long)scan_output);
    const unsigned submits = state.queue_submits;
    const long empty_input = linea_gpu_buffer_new((unsigned long)d, 0);
    const long empty_output = linea_gpu_buffer_new((unsigned long)d, 0);
    REQUIRE(empty_input > 0 && empty_output > 0);
    const long empty_scan = linea_gpu_scan_axis((unsigned long)empty_input, (unsigned long)empty_output, handle, ULONG_MAX, 1, 0, 0);
    REQUIRE(empty_scan > 0 && linea_gpu_wait((unsigned long)empty_scan) == 0);
    REQUIRE(state.queue_submits == submits);
    linea_gpu_submission_drop((unsigned long)empty_scan);
    linea_gpu_buffer_drop((unsigned long)empty_input);
    linea_gpu_buffer_drop((unsigned long)empty_output);
    owners(d, input, output, 0);
    clean();
}

static void gather_checks_rows_before_staging(void) {
    reset();
    const long d = device(), source = buffer(d), target = buffer(d);
    const unsigned long input = (unsigned long)source, output = (unsigned long)target;
    const uint32_t good[] = {3, 0, 3, 1}, bad[] = {3, 0, 4, 1};
    REQUIRE(linea_gpu_gather_rows(input, output, (uintptr_t)bad, 4, 4, 4, 4) == -EINVAL);
    REQUIRE(linea_gpu_gather_rows(input, output, (uintptr_t)good, ULONG_MAX, 4, 4, 4) == -EOVERFLOW);
    REQUIRE(linea_gpu_gather_rows(input, output, (uintptr_t)good, 4, 5, 4, 4) == -EINVAL);
    REQUIRE(linea_gpu_gather_rows(input, output, (uintptr_t)good, 3, 4, 4, 4) == -EINVAL);
    REQUIRE(linea_gpu_gather_rows(input, output, 0, 4, 4, 4, 4) == -EINVAL);
    REQUIRE(state.queue_submits == 0);

    inject("CreateBuffer", 1);
    REQUIRE(linea_gpu_gather_rows(input, output, (uintptr_t)good, 4, 4, 4, 4) == -ENOMEM);
    inject("QueueSubmit", 1);
    REQUIRE(linea_gpu_gather_rows(input, output, (uintptr_t)good, 4, 4, 4, 4) == -ENOMEM);
    const long job = linea_gpu_gather_rows(input, output, (uintptr_t)good, 4, 4, 4, 4);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    owners(d, source, target, 0);
    clean();
}

static void scatter_stages_row_groups_and_accepts_pending_updates(void) {
    const struct linea_gpu_kernel unary = {image_words, sizeof(image_words), 0};
    reset();
    state.selective_completion = 1;
    const long d = device(), original = buffer(d), source = buffer(d), target = buffer(d);
    const unsigned long input = (unsigned long)source, output = (unsigned long)target;
    uint32_t ids[] = {3, 0, 3, 1};
    const uint32_t bad[] = {3, 0, 4, 1};
    REQUIRE(linea_gpu_scatter_add_rows(0, input, output, (uintptr_t)bad, 4, 4, 4) == -EINVAL);
    REQUIRE(linea_gpu_scatter_add_rows(0, input, output, (uintptr_t)ids, 3, 4, 4) == -EINVAL);
    REQUIRE(state.queue_submits == 0);
    const long prior = linea_gpu_map((unsigned long)original, input, (uintptr_t)&unary, 16);
    REQUIRE(prior > 0);
    const unsigned before = ID(((struct gpu_submission *)(uintptr_t)prior)->recording.fence);
    inject("CreateBuffer", 1);
    REQUIRE(linea_gpu_scatter_add_rows((unsigned long)prior, input, output, (uintptr_t)ids, 4, 4, 4) == -ENOMEM);
    inject("QueueSubmit", 1);
    REQUIRE(linea_gpu_scatter_add_rows((unsigned long)prior, input, output, (uintptr_t)ids, 4, 4, 4) == -ENOMEM);
    const long job = linea_gpu_scatter_add_rows((unsigned long)prior, input, output, (uintptr_t)ids, 4, 4, 4);
    REQUIRE(job > 0);
    const struct gpu_submission *submission = (const struct gpu_submission *)(uintptr_t)job;
    const unsigned after = ID(submission->recording.fence);
    ids[0] = 0;
    const uint32_t groups[] = {0, 1, 2, 2, 4, 1, 3, 0, 2};
    REQUIRE(submission->right->in_flight == 1 && submission->right->bytes == sizeof(groups));
    REQUIRE(memcmp(submission->right->mapped, groups, sizeof(groups)) == 0);
    lock_state();
    REQUIRE(state.thread_calls == 1 && state.queue_submits == 2);
    state.fence_allowed[before] = 1;
    state.fence_allowed[after] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    owners(d, original, source, target);
    clean();
}

static void argmax_checks_geometry_before_dispatch(void) {
    reset();
    const long d = device(), input = buffer(d), output = buffer(d);
    REQUIRE(linea_gpu_argmax((unsigned long)input, (unsigned long)output, 2, 0, 0) == -EINVAL);
    REQUIRE(linea_gpu_argmax((unsigned long)input, (unsigned long)output, 2, 3, 0) == -EINVAL);
    REQUIRE(linea_gpu_argmax((unsigned long)input, (unsigned long)output, 3, 4, 0) == -EINVAL);
    REQUIRE(linea_gpu_argmax((unsigned long)input, (unsigned long)output, 2, 4, 3) == -EINVAL);
    REQUIRE(linea_gpu_argmax((unsigned long)input, (unsigned long)input, 2, 4, 0) == -EINVAL);
    REQUIRE(state.queue_submits == 0);
    state.fail_cpu = state.cpu_calls + 1;
    REQUIRE(linea_gpu_argmax((unsigned long)input, (unsigned long)output, 2, 4, 0) == -ENOMEM);
    state.fail_cpu = 0;
    const long job = linea_gpu_argmax((unsigned long)input, (unsigned long)output, 2, 4, 1);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    REQUIRE(state.push_bytes == 16 && state.push_words[3] == 1);
    REQUIRE(state.queue_submits == 1);
    linea_gpu_submission_drop((unsigned long)job);

    const long empty = linea_gpu_buffer_new((unsigned long)d, 0);
    const long no_indices = linea_gpu_buffer_new((unsigned long)d, 0);
    REQUIRE(empty > 0 && no_indices > 0);
    REQUIRE(linea_gpu_argmax((unsigned long)input, (unsigned long)no_indices, 2, 4, 0) == -EINVAL);
    const long no_work = linea_gpu_argmax((unsigned long)empty, (unsigned long)no_indices, ULONG_MAX, 0, 0);
    REQUIRE(no_work > 0 && linea_gpu_wait((unsigned long)no_work) == 0);
    REQUIRE(state.queue_submits == 1);
    linea_gpu_submission_drop((unsigned long)no_work);
    linea_gpu_buffer_drop((unsigned long)empty);
    linea_gpu_buffer_drop((unsigned long)no_indices);
    owners(d, input, output, 0);
    clean();
}

static void random_uniform_uses_only_output_storage(void) {
    reset();
    state.group_limit_x = 1;
    state.group_limit_y = 2;
    state.dispatched_x = 1;
    state.dispatched_y = 2;
    const long d = device();
    const long output = linea_gpu_buffer_new((unsigned long)d, 259 * sizeof(uint32_t));
    const long malformed = linea_gpu_buffer_new((unsigned long)d, 3);
    const long empty = linea_gpu_buffer_new((unsigned long)d, 0);
    REQUIRE(output > 0 && malformed > 0 && empty > 0);
    REQUIRE(linea_gpu_random_uniform((unsigned long)malformed, 0, 0) == -EINVAL);
    REQUIRE(linea_gpu_random_uniform((unsigned long)output, 0, UINT64_C(4294967296)) == -EINVAL);
    const long no_work = linea_gpu_random_uniform((unsigned long)empty, UINT64_MAX, UINT32_MAX);
    REQUIRE(no_work > 0 && linea_gpu_wait((unsigned long)no_work) == 0);
    REQUIRE(state.queue_submits == 0);
    linea_gpu_submission_drop((unsigned long)no_work);

    state.selective_completion = 1;
    const unsigned allocations = state.memory_calls;
    const long job = linea_gpu_random_uniform((unsigned long)output, UINT64_MAX, UINT32_MAX);
    REQUIRE(job > 0);
    const struct gpu_submission *submission = (const struct gpu_submission *)(uintptr_t)job;
    const unsigned fence = ID(submission->recording.fence);
    struct timespec end = deadline();
    lock_state();
    while (!state.fence_entered[fence]) wait_changed(&end);
    REQUIRE(submission->input == submission->output && submission->right == submission->output);
    REQUIRE(submission->output == (const struct gpu_buffer *)(uintptr_t)output);
    REQUIRE(state.memory_calls == allocations && state.queue_submits == 1);
    unlock_state();
    uint32_t word;
    REQUIRE(linea_gpu_buffer_read((unsigned long)output, &word, sizeof(word)) == -EBUSY);
    lock_state();
    state.fence_allowed[fence] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    owners(d, output, malformed, empty);
    clean();
}

static void argmax_accepts_word_aligned_coordinates(void) {
    reset();
    state.descriptor_align = state.atom = 4;
    state.requirement_round = 1;
    const long d = device();
    const long arena = linea_gpu_arena_new((unsigned long)d, 256);
    REQUIRE(arena > 0);
    const long input = linea_gpu_arena_buffer_new((unsigned long)arena, 4);
    REQUIRE(input > 0);
    const long output = linea_gpu_buffer_sized_like((unsigned long)input, 8);
    REQUIRE(output > 0);
    REQUIRE(((struct gpu_buffer *)(uintptr_t)output)->offset == 4);
    const long job = linea_gpu_argmax((unsigned long)input, (unsigned long)output, 1, 1, 0);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    REQUIRE(state.queue_submits == 1);
    linea_gpu_submission_drop((unsigned long)job);
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

static void axis_sort_checks_geometry_and_scratch(void) {
    reset();
    const long d = device(), input = buffer(d), output = buffer(d);
    REQUIRE(linea_gpu_axis_sort((unsigned long)input, (unsigned long)output, 0, 4, 0) == -EINVAL);
    REQUIRE(linea_gpu_axis_sort((unsigned long)input, (unsigned long)output, 3, 4, 0) == -EINVAL);
    REQUIRE(linea_gpu_axis_sort((unsigned long)input, (unsigned long)output, 2, 3, 0) == -EINVAL);
    REQUIRE(linea_gpu_axis_sort((unsigned long)input, (unsigned long)output, 2, 4, 2) == -EINVAL);
    REQUIRE(linea_gpu_axis_sort((unsigned long)input, (unsigned long)input, 2, 4, 0) == -EINVAL);
    REQUIRE(state.queue_submits == 0);
    state.fail_cpu = state.cpu_calls + 1;
    REQUIRE(linea_gpu_axis_sort((unsigned long)input, (unsigned long)output, 2, 4, 1) == -ENOMEM);
    state.fail_cpu = 0;
    state.selective_completion = 1;
    const long job = linea_gpu_axis_sort((unsigned long)input, (unsigned long)output, 2, 4, 1);
    REQUIRE(job > 0);
    struct gpu_submission *submission = (struct gpu_submission *)(uintptr_t)job;
    const unsigned fence = ID(submission->recording.fence);
    struct timespec end = deadline();
    lock_state();
    while (!state.fence_entered[fence]) wait_changed(&end);
    REQUIRE(submission->right != submission->input && submission->right != submission->output);
    REQUIRE(submission->right->references == 1 && submission->right->in_flight == 1);
    REQUIRE(state.queue_submits == 1);
    state.fence_allowed[fence] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);

    const long empty = linea_gpu_buffer_new((unsigned long)d, 0);
    const long empty_output = linea_gpu_buffer_new((unsigned long)d, 0);
    REQUIRE(empty > 0 && empty_output > 0);
    const long no_work = linea_gpu_axis_sort((unsigned long)empty, (unsigned long)empty_output, ULONG_MAX, 0, 0);
    REQUIRE(no_work > 0 && linea_gpu_wait((unsigned long)no_work) == 0);
    REQUIRE(state.queue_submits == 1);
    linea_gpu_submission_drop((unsigned long)no_work);
    linea_gpu_buffer_drop((unsigned long)empty);
    linea_gpu_buffer_drop((unsigned long)empty_output);
    owners(d, input, output, 0);
    clean();
}

static void top_k_checks_both_outputs(void) {
    reset();
    const long d = device(), input = buffer(d), values = buffer(d);
    const long indices = linea_gpu_buffer_new((unsigned long)d, 128);
    REQUIRE(indices > 0);
    REQUIRE(linea_gpu_top_k((unsigned long)input, (unsigned long)values, (unsigned long)indices, 2, 4, 3) == -EINVAL);
    REQUIRE(linea_gpu_top_k((unsigned long)input, (unsigned long)values, (unsigned long)indices, 2, 3, 2) == -EINVAL);
    REQUIRE(linea_gpu_top_k((unsigned long)input, (unsigned long)values, (unsigned long)indices, 2, 4, 1) == -EINVAL);
    REQUIRE(linea_gpu_top_k((unsigned long)input, (unsigned long)values, (unsigned long)input, 2, 4, 2) == -EINVAL);
    REQUIRE(state.queue_submits == 0);

    struct gpu_buffer *index_buffer = (struct gpu_buffer *)(uintptr_t)indices;
    REQUIRE(buffer_content_identity(index_buffer->device, index_buffer) != 0);
    state.selective_completion = 1;
    const long job = linea_gpu_top_k((unsigned long)input, (unsigned long)values, (unsigned long)indices, 2, 4, 2);
    REQUIRE(job > 0);
    const struct gpu_submission *submission = (const struct gpu_submission *)(uintptr_t)job;
    const unsigned fence = ID(submission->recording.fence);
    struct timespec end = deadline();
    lock_state();
    while (!state.fence_entered[fence]) wait_changed(&end);
    REQUIRE(submission->right == index_buffer && index_buffer->content_identity == 0);
    REQUIRE(submission->output->in_flight == 1 && submission->right->in_flight == 1);
    REQUIRE(state.queue_submits == 1);
    state.fence_allowed[fence] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);

    const long empty_values = linea_gpu_buffer_new((unsigned long)d, 0);
    const long empty_indices = linea_gpu_buffer_new((unsigned long)d, 0);
    REQUIRE(empty_values > 0 && empty_indices > 0);
    const long empty = linea_gpu_top_k((unsigned long)input, (unsigned long)empty_values, (unsigned long)empty_indices, 2, 4, 0);
    REQUIRE(empty > 0 && linea_gpu_wait((unsigned long)empty) == 0);
    REQUIRE(state.queue_submits == 1);
    linea_gpu_submission_drop((unsigned long)empty);
    linea_gpu_buffer_drop((unsigned long)empty_values);
    linea_gpu_buffer_drop((unsigned long)empty_indices);
    owners(d, input, values, indices);
    clean();
}

static void top_k_accepts_word_aligned_coordinates(void) {
    reset();
    state.descriptor_align = state.atom = 4;
    state.requirement_round = 1;
    const long d = device();
    const long arena = linea_gpu_arena_new((unsigned long)d, 256);
    REQUIRE(arena > 0);
    const long input = linea_gpu_arena_buffer_new((unsigned long)arena, 4);
    REQUIRE(input > 0);
    const long indices = linea_gpu_buffer_sized_like((unsigned long)input, 8);
    const long values = linea_gpu_buffer_sized_like((unsigned long)input, 4);
    REQUIRE(indices > 0 && values > 0);
    REQUIRE(((struct gpu_buffer *)(uintptr_t)indices)->offset == 4);
    const long job = linea_gpu_top_k((unsigned long)input, (unsigned long)values, (unsigned long)indices, 1, 1, 1);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

static void concat_checks_geometry_before_dispatch(void) {
    reset();
    const long d = device(), left = buffer(d), right = buffer(d);
    const long output = linea_gpu_buffer_new((unsigned long)d, 128);
    REQUIRE(output > 0);
    REQUIRE(linea_gpu_concat((unsigned long)left, (unsigned long)right, (unsigned long)output, 0, 0) == -EINVAL);
    REQUIRE(linea_gpu_concat((unsigned long)left, (unsigned long)right, (unsigned long)output, 7, 8) == -EINVAL);
    REQUIRE(linea_gpu_concat((unsigned long)left, (unsigned long)right, (unsigned long)output, 4, 12) == -EINVAL);
    REQUIRE(linea_gpu_concat((unsigned long)left, (unsigned long)right, (unsigned long)output, ULONG_MAX, 1) == -EINVAL);
    REQUIRE(state.queue_submits == 0);
    state.fail_cpu = state.cpu_calls + 1;
    REQUIRE(linea_gpu_concat((unsigned long)left, (unsigned long)right, (unsigned long)output, 8, 8) == -ENOMEM);
    state.fail_cpu = 0;
    const long job = linea_gpu_concat((unsigned long)left, (unsigned long)right, (unsigned long)output, 8, 8);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    REQUIRE(state.queue_submits == 1);
    linea_gpu_submission_drop((unsigned long)job);
    const long empty = linea_gpu_buffer_new((unsigned long)d, 0);
    const long empty_result = linea_gpu_buffer_new((unsigned long)d, 0);
    REQUIRE(empty > 0 && empty_result > 0);
    const long no_work = linea_gpu_concat((unsigned long)empty, (unsigned long)empty, (unsigned long)empty_result, 0, 0);
    REQUIRE(no_work > 0 && linea_gpu_wait((unsigned long)no_work) == 0);
    REQUIRE(state.queue_submits == 1);
    linea_gpu_submission_drop((unsigned long)no_work);
    linea_gpu_buffer_drop((unsigned long)empty);
    linea_gpu_buffer_drop((unsigned long)empty_result);
    owners(d, left, right, output);
    clean();
}

static void pad_checks_geometry_before_dispatch(void) {
    reset();
    const long d = device(), input = buffer(d);
    const long output = linea_gpu_buffer_new((unsigned long)d, 96);
    REQUIRE(output > 0);
    const uint64_t input_shape[] = {4, 4}, output_shape[] = {4, 6}, low[] = {0, 1};
    const uint64_t bad_input[] = {4, 3}, bad_output[] = {4, 7}, outside[] = {0, 3};
    const unsigned long a = (uintptr_t)input_shape, b = (uintptr_t)output_shape, c = (uintptr_t)low;
    REQUIRE(linea_gpu_pad((unsigned long)input, (unsigned long)output, 0, b, c, 2, 4, 0) == -EINVAL);
    REQUIRE(linea_gpu_pad((unsigned long)input, (unsigned long)output, (uintptr_t)bad_input, b, c, 2, 4, 0) == -EINVAL);
    REQUIRE(linea_gpu_pad((unsigned long)input, (unsigned long)output, a, (uintptr_t)bad_output, c, 2, 4, 0) == -EINVAL);
    REQUIRE(linea_gpu_pad((unsigned long)input, (unsigned long)output, a, b, (uintptr_t)outside, 2, 4, 0) == -EINVAL);
    REQUIRE(linea_gpu_pad((unsigned long)input, (unsigned long)output, a, b, c, UINT32_MAX, 4, 0) == -EOVERFLOW);
    REQUIRE(state.queue_submits == 0);
    state.fail_cpu = state.cpu_calls + 1;
    REQUIRE(linea_gpu_pad((unsigned long)input, (unsigned long)output, a, b, c, 2, 4, 0) == -ENOMEM);
    state.fail_cpu = 0;
    inject("QueueSubmit", 1);
    REQUIRE(linea_gpu_pad((unsigned long)input, (unsigned long)output, a, b, c, 2, 4, 0) == -ENOMEM);
    state.fail_name = NULL;
    REQUIRE(state.queue_submits == 0);
    const long job = linea_gpu_pad((unsigned long)input, (unsigned long)output, a, b, c, 2, 4, 0);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    const long empty = linea_gpu_buffer_new((unsigned long)d, 0);
    const long empty_result = linea_gpu_buffer_new((unsigned long)d, 0);
    REQUIRE(empty > 0 && empty_result > 0);
    REQUIRE(linea_gpu_pad((unsigned long)empty, (unsigned long)output, a, b, c, 2, 4, 0) == -EINVAL);
    const long no_work = linea_gpu_pad((unsigned long)empty, (unsigned long)empty_result, 0, 0, 0, 2, 4, 0);
    REQUIRE(no_work > 0 && linea_gpu_wait((unsigned long)no_work) == 0);
    REQUIRE(state.queue_submits == 1);
    linea_gpu_submission_drop((unsigned long)no_work);
    linea_gpu_buffer_drop((unsigned long)empty);
    linea_gpu_buffer_drop((unsigned long)empty_result);
    owners(d, input, output, 0);
    clean();
}

static void max_pool_checks_geometry_before_dispatch(void) {
    reset();
    const long d = device(), input = buffer(d);
    const long output = linea_gpu_buffer_new((unsigned long)d, 36);
    REQUIRE(output > 0);
    const uint64_t shape[] = {4, 4}, window[] = {2, 2}, steps[] = {1, 1};
    const uint64_t bad_shape[] = {3, 4}, zero_steps[] = {0, 1}, too_large[] = {5, 2};
    const unsigned long a = (uintptr_t)shape, b = (uintptr_t)window, c = (uintptr_t)steps;
    REQUIRE(linea_gpu_window((unsigned long)input, (unsigned long)output, 0, b, c, 2, 0) == -EINVAL);
    REQUIRE(linea_gpu_window((unsigned long)input, (unsigned long)output, (uintptr_t)bad_shape, b, c, 2, 0) == -EINVAL);
    REQUIRE(linea_gpu_window((unsigned long)input, (unsigned long)output, a, b, (uintptr_t)zero_steps, 2, 0) == -EINVAL);
    REQUIRE(linea_gpu_window((unsigned long)input, (unsigned long)output, a, (uintptr_t)too_large, c, 2, 0) == -EINVAL);
    REQUIRE(linea_gpu_window((unsigned long)input, (unsigned long)output, a, b, c, UINT32_MAX, 0) == -EOVERFLOW);
    REQUIRE(linea_gpu_window((unsigned long)input, (unsigned long)output, a, b, c, 2, 3) == -EINVAL);
    REQUIRE(linea_gpu_window((unsigned long)input, (unsigned long)output, a, b, c, 2, 2) == -EINVAL);
    REQUIRE(state.queue_submits == 0);
    state.fail_cpu = state.cpu_calls + 1;
    REQUIRE(linea_gpu_window((unsigned long)input, (unsigned long)output, a, b, c, 2, 0) == -ENOMEM);
    state.fail_cpu = 0;
    const long job = linea_gpu_window((unsigned long)input, (unsigned long)output, a, b, c, 2, 0);
    REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    const long empty = linea_gpu_buffer_new((unsigned long)d, 0);
    REQUIRE(empty > 0);
    REQUIRE(linea_gpu_window((unsigned long)input, (unsigned long)empty, a, b, c, 2, 0) == -EINVAL);
    const long no_work = linea_gpu_window((unsigned long)input, (unsigned long)empty, a, (uintptr_t)too_large, c, 2, 0);
    REQUIRE(no_work > 0 && linea_gpu_wait((unsigned long)no_work) == 0);
    REQUIRE(state.queue_submits == 1);
    linea_gpu_submission_drop((unsigned long)no_work);
    const long mean = linea_gpu_window((unsigned long)input, (unsigned long)output, a, b, c, 2, 1);
    REQUIRE(mean > 0 && linea_gpu_wait((unsigned long)mean) == 0);
    REQUIRE(state.queue_submits == 2);
    linea_gpu_submission_drop((unsigned long)mean);
    const struct linea_gpu_kernel matrix = {image_words, sizeof(image_words), 2};
    const long windows = linea_gpu_buffer_new((unsigned long)d, 144), weights = buffer(d);
    REQUIRE(windows > 0);
    lock_state();
    state.selective_completion = 1;
    unlock_state();
    const long reversed = linea_gpu_window((unsigned long)input, (unsigned long)windows, a, b, c, 2, 2);
    REQUIRE(reversed > 0);
    const unsigned before = ID(((struct gpu_submission *)(uintptr_t)reversed)->recording.fence);
    const long contracted = linea_gpu_matmul_after((unsigned long)reversed, (unsigned long)windows, (unsigned long)weights,
        (unsigned long)output, (uintptr_t)&matrix, 9, 4, 1);
    REQUIRE(contracted > 0);
    const unsigned after = ID(((struct gpu_submission *)(uintptr_t)contracted)->recording.fence);
    struct timespec end = deadline();
    lock_state();
    while (!state.fence_entered[before]) wait_changed(&end);
    REQUIRE(state.queue_submits == 4 && !state.fence_entered[after] && state.objects[after].pending);
    state.fence_allowed[before] = state.fence_allowed[after] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)contracted) == 0);
    linea_gpu_submission_drop((unsigned long)contracted);
    linea_gpu_buffer_drop((unsigned long)windows);
    linea_gpu_buffer_drop((unsigned long)weights);
    owners(d, input, output, empty);
    clean();
}

static void outer_dispatch_grid(void) {
    const struct linea_gpu_kernel kernel = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_ZIP_WORDS | LINEA_GPU_KERNEL_LINEAR_GRID};
    for (unsigned rectangular = 0; rectangular <= 1; ++rectangular) {
        reset();
        state.group_limit_y = rectangular ? 2 : 1;
        state.dispatched_x = rectangular ? 2 : 3;
        state.dispatched_y = rectangular ? 2 : 1;
        const unsigned long width = 65, height = 2;
        long d = device();
        long columns = linea_gpu_buffer_new((unsigned long)d, width * 4);
        long rows = linea_gpu_buffer_new((unsigned long)d, height * 4);
        long output = linea_gpu_buffer_new((unsigned long)d, width * height * 4);
        REQUIRE(columns > 0 && rows > 0 && output > 0);
        long job = linea_gpu_outer_words((unsigned long)columns, (unsigned long)rows,
            (unsigned long)output, (uintptr_t)&kernel, width, height);
        REQUIRE(job > 0 && linea_gpu_wait((unsigned long)job) == 0);
        linea_gpu_submission_drop((unsigned long)job);
        owners(d, columns, rows, output);
        clean();
    }
}
static void release_completion(void) { lock_state(); state.allow_completion = 1; changed(); unlock_state(); }
static void wait_started(void) {
    struct timespec end = deadline(); lock_state(); while (!state.wait_entered) wait_changed(&end); unlock_state();
}
static void pending_result_buffer(void) {
    reset(); state.allow_completion = 0;
    long d = device(), input = buffer(d);
    long output = linea_gpu_result_buffer_sized_like((unsigned long)input, 4); REQUIRE(output > 0);
    long job = linea_gpu_submit((unsigned long)input, (unsigned long)output, image_words, sizeof(image_words), 1);
    REQUIRE(job > 0); wait_started();
    linea_gpu_buffer_drop((unsigned long)output);
    inject("CreateBuffer", 1);
    REQUIRE(linea_gpu_result_buffer_sized_like((unsigned long)input, 4) == -ENOMEM);
    release_completion(); REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    inject("CreateBuffer", 1);
    long reused = linea_gpu_result_buffer_sized_like((unsigned long)input, 4); REQUIRE(reused > 0);
    linea_gpu_buffer_drop((unsigned long)reused);
    owners(d, input, 0, 0); clean();
}
static void pending_and_aliases(void) {
    for (unsigned kind = 0; kind < 6; ++kind) {
        reset(); state.allow_completion = 0; if (kind == 3) state.wait_result = VK_ERROR_DEVICE_LOST;
        long d = device(), a = buffer(d), b = kind == 3 ? buffer(d) : a, c = buffer(d), job;
        struct linea_gpu_kernel kernel = { image_words, sizeof(image_words), kind == 0 ? 0 : kind == 1 || kind >= 4 ? 1 : 2 };
        if (kind == 0) job = linea_gpu_map((unsigned long)a, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, 1);
        else if (kind == 1) job = linea_gpu_reduce((unsigned long)a, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, 1, 0);
        else if (kind < 4) job = linea_gpu_matmul((unsigned long)a, (unsigned long)b, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, 2, 2, 2);
        else if (kind == 4) job = linea_gpu_map_uniform((unsigned long)a, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, 1, 0x3f800000);
        else job = linea_gpu_zip((unsigned long)a, (unsigned long)b, (unsigned long)c, (unsigned long)(uintptr_t)&kernel, 1);
        REQUIRE(job > 0); wait_started();
        uint32_t word = 0;
        REQUIRE(linea_gpu_buffer_read((unsigned long)a, &word, 4) == -EBUSY);
        REQUIRE(linea_gpu_buffer_write((unsigned long)c, &word, 4) == -EBUSY);
        if (kind >= 2) REQUIRE(linea_gpu_buffer_write((unsigned long)b, &word, 4) == -EBUSY);
        owners(d, a, b, c); /* Only the pending submission now owns resources. */
        release_completion(); REQUIRE(linea_gpu_wait((unsigned long)job) == (kind == 3 ? -EIO : 0)); linea_gpu_submission_drop((unsigned long)job); clean();
    }
    /* A zero map produces a settled job without creating GPU execution. */
    reset(); long d = device(), a = buffer(d), c = buffer(d);
    long job = linea_gpu_submit((unsigned long)a, (unsigned long)c, image_words, sizeof(image_words), 0); REQUIRE(job > 0);
    owners(d, a, c, 0); REQUIRE(linea_gpu_wait((unsigned long)job) == 0); linea_gpu_submission_drop((unsigned long)job); clean(); REQUIRE(!state.wait_entered);
}
static void arena_submission_paths(void) {
    const char *stages[] = {"CreateShaderModule", "CreateDescriptorSetLayout", "CreatePipelineLayout", "CreateComputePipelines", "CreateDescriptorPool", "AllocateDescriptorSets", "CreateCommandPool", "AllocateCommandBuffers", "BeginCommandBuffer", "EndCommandBuffer", "CreateFence", "QueueSubmit", "pthread_create"};
    for (unsigned i = 0; i < sizeof(stages)/sizeof(*stages); ++i) {
        reset(); long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 256); REQUIRE(arena > 0);
        long a = linea_gpu_arena_buffer_new((unsigned long)arena, 4), b = linea_gpu_buffer_sized_like((unsigned long)a, 4); REQUIRE(a > 0 && b > 0);
        if (i == 12) state.fail_host = stages[i]; else inject(stages[i], 1);
        REQUIRE(linea_gpu_submit((unsigned long)a, (unsigned long)b, image_words, sizeof(image_words), 1) == (i == 12 ? -EAGAIN : -ENOMEM));
        REQUIRE(linea_gpu_arena_reset((unsigned long)arena) == 0);
        REQUIRE(((struct gpu_arena *)(uintptr_t)arena)->pending == 0);
        linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d); clean();
    }
    for (unsigned kind = 0; kind < 3; ++kind) {
        reset(); long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 256); REQUIRE(arena > 0);
        long a = linea_gpu_arena_buffer_new((unsigned long)arena, 4), b = linea_gpu_buffer_sized_like((unsigned long)a, 4); REQUIRE(a > 0 && b > 0);
        if (kind == 1) { inject("QueueSubmit", 1); state.fail_result = VK_ERROR_DEVICE_LOST; }
        if (kind == 2) state.wait_result = VK_ERROR_DEVICE_LOST;
        long job = linea_gpu_submit((unsigned long)a, (unsigned long)b, image_words, sizeof(image_words), kind ? 1 : 0);
        if (kind == 1) REQUIRE(job == -EIO); else { REQUIRE(job > 0); REQUIRE(linea_gpu_wait((unsigned long)job) == (kind ? -EIO : 0)); }
        REQUIRE(linea_gpu_arena_reset((unsigned long)arena) == (kind ? -EIO : 0));
        if (kind) {
            REQUIRE(linea_gpu_arena_buffer_new((unsigned long)arena, 4) == -EIO);
            REQUIRE(linea_gpu_buffer_new((unsigned long)d, 4) == -EIO);
        } else REQUIRE(linea_gpu_arena_buffer_new((unsigned long)arena, 4) > 0);
        linea_gpu_arena_drop((unsigned long)arena); linea_gpu_close((unsigned long)d);
        if (job > 0) linea_gpu_submission_drop((unsigned long)job); clean();
    }
    reset(); state.allow_completion = 0; long d = device();
    long arenas[2], jobs[2];
    for (unsigned i = 0; i < 2; ++i) { arenas[i] = linea_gpu_arena_new((unsigned long)d, 256); REQUIRE(arenas[i] > 0); }
    long a = linea_gpu_arena_buffer_new((unsigned long)arenas[0], 4);
    long b = linea_gpu_arena_buffer_new((unsigned long)arenas[1], 4);
    for (unsigned i = 0; i < 2; ++i) {
        long output = linea_gpu_arena_buffer_new((unsigned long)arenas[i], 4); REQUIRE(output > 0);
        struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 1};
        jobs[i] = linea_gpu_zip((unsigned long)a, (unsigned long)b, (unsigned long)output, (unsigned long)(uintptr_t)&kernel, 1); REQUIRE(jobs[i] > 0);
    }
    release_completion();
    for (unsigned i = 0; i < 2; ++i) REQUIRE(linea_gpu_arena_reset((unsigned long)arenas[i]) == 0);
    for (unsigned i = 0; i < 2; ++i) linea_gpu_arena_drop((unsigned long)arenas[i]);
    linea_gpu_close((unsigned long)d);
    for (unsigned i = 0; i < 2; ++i) { REQUIRE(linea_gpu_wait((unsigned long)jobs[i]) == 0); linea_gpu_submission_drop((unsigned long)jobs[i]); }
    clean();
}
static void concurrent_device_loss(void) {
    reset();
    state.selective_completion = 1;
    long d = device(), input = buffer(d), first = buffer(d), second = buffer(d);
    struct gpu_device *device_state = (struct gpu_device *)(uintptr_t)d;
    long lost = linea_gpu_submit((unsigned long)input, (unsigned long)first,
        image_words, sizeof(image_words), 1);
    long completed = linea_gpu_submit((unsigned long)input, (unsigned long)second,
        image_words, sizeof(image_words), 1);
    REQUIRE(lost > 0 && completed > 0);
    unsigned lost_fence = ID(((struct gpu_submission *)(uintptr_t)lost)->recording.fence);
    unsigned completed_fence = ID(((struct gpu_submission *)(uintptr_t)completed)->recording.fence);
    struct timespec end = deadline();
    lock_state();
    while (!state.fence_entered[lost_fence] || !state.fence_entered[completed_fence]) wait_changed(&end);
    state.wait_result = VK_ERROR_DEVICE_LOST;
    state.fence_allowed[lost_fence] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)lost) == -EIO);

    /* Work already on the queue can still report a successful fence. It
     * settles once and does not recycle resources after device loss. */
    lock_state();
    state.wait_result = VK_SUCCESS;
    state.fence_allowed[completed_fence] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)completed) == 0);
    REQUIRE(pthread_mutex_lock(&device_state->references_lock) == 0);
    REQUIRE(!device_state->idle_worker && !device_state->idle_recordings[0].fence);
    REQUIRE(pthread_mutex_unlock(&device_state->references_lock) == 0);
    REQUIRE(linea_gpu_submit((unsigned long)input, (unsigned long)first,
        image_words, sizeof(image_words), 1) == -EIO);
    owners(d, input, first, second);
    linea_gpu_submission_drop((unsigned long)lost);
    linea_gpu_submission_drop((unsigned long)completed);
    clean();
}
static void calibrated_workgroup_width(void) {
    const struct linea_gpu_kernel kernel = { image_words, sizeof(image_words), LINEA_GPU_KERNEL_WORKGROUP_VARIANTS | LINEA_GPU_KERNEL_LINEAR_GRID };
    const unsigned widths[] = {64, 32, 128};
    for (unsigned capped = 0; capped < 2; ++capped) {
        reset();
        state.plan_clock = 1;
        state.local_ns[0] = 90; state.local_ns[1] = 60; state.local_ns[2] = 15;
        state.max_local_width = capped ? 32 : 128;
        long d = device();
        long input = linea_gpu_buffer_new((unsigned long)d, 161 * sizeof(uint32_t));
        long output = linea_gpu_buffer_new((unsigned long)d, 161 * sizeof(uint32_t));
        REQUIRE(input > 0 && output > 0);
        for (unsigned trial = 0; trial < 14; ++trial) {
            const unsigned count = trial == 13 ? 160 : 161;
            const unsigned normal_width = trial < 12 ? widths[trial % 3] : (trial == 12 ? 128 : 64);
            const unsigned width = capped ? 32 : normal_width;
            state.dispatched_x = count / width + (count % width != 0);
            long job = linea_gpu_map((unsigned long)input, (unsigned long)output, (uintptr_t)&kernel, count);
            REQUIRE(job > 0 && state.launched_width == width);
            REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
            linea_gpu_submission_drop((unsigned long)job);
        }
        owners(d, input, output, 0);
        clean();
    }
}

static unsigned run_workgroup_job(long input, long output) {
    const struct linea_gpu_kernel kernel = {
        image_words, sizeof(image_words), LINEA_GPU_KERNEL_WORKGROUP_VARIANTS | LINEA_GPU_KERNEL_LINEAR_GRID
    };
    const unsigned submits = state.queue_submits;
    long job = linea_gpu_map((unsigned long)input, (unsigned long)output, (uintptr_t)&kernel, 1);
    REQUIRE(job > 0 && state.queue_submits == submits + 1);
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    return state.launched_width;
}

static void workgroup_reconsiders_measured_changes(void) {
    reset();
    state.plan_clock = 1;
    state.max_local_width = 128;
    state.local_ns[0] = 100; state.local_ns[1] = 4; state.local_ns[2] = 2;
    state.matrix_pipeline_ns = 40;
    long d = device(), input = buffer(d), output = buffer(d);
    const unsigned widths[] = {64, 32, 128};
    for (unsigned i = 0; i < 12; ++i) {
        /* Ordinary saves too little to justify fresh setup after warmup. */
        if (i == 3) state.local_ns[0] = 5;
        REQUIRE(run_workgroup_job(input, output) == widths[i % 3]);
    }
    state.local_ns[2] = 70;
    for (unsigned i = 0; i < 36; ++i) REQUIRE(run_workgroup_job(input, output) == 128);
    for (unsigned i = 0; i < 12; ++i) REQUIRE(run_workgroup_job(input, output) == widths[i % 3]);
    REQUIRE(run_workgroup_job(input, output) == 32);
    owners(d, input, output, 0);
    clean();
}

static void workgroup_revisits_a_faster_rival(void) {
    reset();
    state.plan_clock = 1;
    state.max_local_width = 128;
    state.local_ns[0] = 90; state.local_ns[1] = 60; state.local_ns[2] = 15;
    long d = device(), input = buffer(d), output = buffer(d);
    const unsigned widths[] = {64, 32, 128};
    for (unsigned i = 0; i < 12; ++i) REQUIRE(run_workgroup_job(input, output) == widths[i % 3]);
    unsigned incumbent = 0;
    for (unsigned i = 0; i < 128; ++i) incumbent += run_workgroup_job(input, output) == 128;
    REQUIRE(incumbent >= 120);
    state.local_ns[1] = 5;
    unsigned faster = 0;
    for (unsigned i = 0; i < 512; ++i) faster += run_workgroup_job(input, output) == 32;
    REQUIRE(faster > 175);
    owners(d, input, output, 0);
    clean();
}

static void workgroup_backs_off_one_failed_width(void) {
    reset();
    state.plan_clock = 1;
    state.max_local_width = 128;
    state.local_ns[0] = 90; state.local_ns[1] = 5; state.local_ns[2] = 15;
    state.refused_width = 32;
    long d = device(), input = buffer(d), output = buffer(d);
    unsigned wide = 0;
    for (unsigned i = 0; i < 64; ++i) wide += run_workgroup_job(input, output) == 128;
    REQUIRE(state.refused_width_attempts > 1 && state.refused_width_attempts <= 8);
    REQUIRE(wide > 32);
    state.refused_width = 0;
    unsigned recovered = 0;
    for (unsigned i = 0; i < 80; ++i) recovered += run_workgroup_job(input, output) == 32;
    REQUIRE(recovered > 32);
    owners(d, input, output, 0);
    clean();
}

static void workgroup_screens_unrecoverable_preparation(void) {
    reset();
    state.plan_clock = 1;
    state.max_local_width = 128;
    state.local_ns[0] = 10; state.local_ns[1] = 5; state.local_ns[2] = 1;
    state.matrix_pipeline_ns = 240;
    long d = device(), input = buffer(d), output = buffer(d);
    inject("CreateComputePipelines", UINT_MAX);
    for (unsigned i = 0; i < 64; ++i) REQUIRE(run_workgroup_job(input, output) == 64);
    REQUIRE(state.named_calls == 1);
    state.local_ns[0] = 90;
    for (unsigned i = 0; i < 3; ++i) (void)run_workgroup_job(input, output);
    REQUIRE(state.named_calls > 1);
    owners(d, input, output, 0);
    clean();
}

static void workgroup_screens_a_late_first_preparation(void) {
    reset();
    state.plan_clock = 1;
    state.max_local_width = 128;
    state.local_ns[0] = 100; state.local_ns[1] = 5; state.local_ns[2] = 15;
    state.matrix_pipeline_ns = 40;
    state.refused_width = 32;
    long d = device(), input = buffer(d), output = buffer(d);
    REQUIRE(run_workgroup_job(input, output) == 64);
    REQUIRE(run_workgroup_job(input, output) == 64);
    REQUIRE(state.refused_width_attempts == 1);

    /* The refused width is skipped while its rival trains. By its first
     * possible successful trial, ordinary work no longer repays setup. */
    state.local_ns[0] = 1;
    REQUIRE(run_workgroup_job(input, output) == 128);
    REQUIRE(run_workgroup_job(input, output) == 64);
    for (unsigned i = 0; i < 20; ++i) (void)run_workgroup_job(input, output);
    REQUIRE(state.refused_width_attempts == 1);

    state.local_ns[0] = 100;
    state.refused_width = 0;
    unsigned recovered = 0;
    /* An incumbent keeps running between budget checks. Allow a full
     * median refresh and the outstanding rival's calibration window. */
    for (unsigned i = 0; i < 5 * execution_trials(3) + execution_trials(3); ++i)
        recovered += run_workgroup_job(input, output) == 32;
    REQUIRE(recovered > 4);
    owners(d, input, output, 0);
    clean();
}

static void workgroup_funds_a_rebuilt_pipeline(void) {
    reset();
    state.plan_clock = 1;
    state.max_local_width = 64;
    state.local_ns[0] = 30; state.local_ns[1] = 5;
    state.matrix_pipeline_ns = 100;
    long d = device(), input = buffer(d), output = buffer(d);
    struct gpu_device *device_state = (struct gpu_device *)(uintptr_t)d;
    struct gpu_execution_plan *plan = &device_state->workgroups[0].policy;
    for (unsigned i = 0; i < 32 && plan->trials < execution_trials(2); ++i)
        (void)run_workgroup_job(input, output);
    REQUIRE(plan->trials == execution_trials(2) && plan->winner == 1);

    REQUIRE(pthread_mutex_lock(&device_state->pipeline_lock) == 0);
    struct gpu_pipeline *evicted = find_pipeline(device_state, image_words, sizeof(image_words), "linea_map_32");
    REQUIRE(evicted != NULL);
    for (unsigned i = 0; i < pipeline_cache_slots; ++i)
        if (device_state->pipelines[i] == evicted) device_state->pipelines[i] = NULL;
    REQUIRE(pthread_mutex_unlock(&device_state->pipeline_lock) == 0);
    pipeline_release(device_state, evicted);
    plan->regular_budget = 0;
    inject("CreateComputePipelines", UINT_MAX);
    for (unsigned i = 0; i < 4; ++i) REQUIRE(run_workgroup_job(input, output) == 64);
    REQUIRE(state.named_calls == 0 && plan->regular_budget == 120);
    REQUIRE(run_workgroup_job(input, output) == 32);
    REQUIRE(state.named_calls == 1 && plan->regular_budget == 20);
    REQUIRE(run_workgroup_job(input, output) == 32 && state.named_calls == 1);
    owners(d, input, output, 0);
    clean();
}

static void workgroup_overlap_discards_timing(void) {
    const struct linea_gpu_kernel kernel = {
        image_words, sizeof(image_words), LINEA_GPU_KERNEL_WORKGROUP_VARIANTS | LINEA_GPU_KERNEL_LINEAR_GRID
    };
    reset();
    state.plan_clock = 1;
    state.max_local_width = 128;
    state.local_ns[0] = 90; state.local_ns[1] = 60; state.local_ns[2] = 15;
    long d = device(), input = buffer(d), output = buffer(d), separate = buffer(d);
    REQUIRE(run_workgroup_job(input, output) == 64);
    lock_state();
    state.allow_completion = 0;
    unlock_state();
    long measured = linea_gpu_map((unsigned long)input, (unsigned long)output, (uintptr_t)&kernel, 1);
    REQUIRE(measured > 0 && state.launched_width == 32);
    long overlap = linea_gpu_submit((unsigned long)input, (unsigned long)separate,
        image_words, sizeof(image_words), 1);
    REQUIRE(overlap > 0);
    lock_state();
    state.allow_completion = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)measured) == 0);
    REQUIRE(linea_gpu_wait((unsigned long)overlap) == 0);
    linea_gpu_submission_drop((unsigned long)measured);
    linea_gpu_submission_drop((unsigned long)overlap);
    REQUIRE(run_workgroup_job(input, output) == 32);
    owners(d, input, output, separate);
    clean();
}

static void workgroup_optional_preparation(void) {
    const struct linea_gpu_kernel kernel = {
        image_words, sizeof(image_words), LINEA_GPU_KERNEL_WORKGROUP_VARIANTS | LINEA_GPU_KERNEL_LINEAR_GRID
    };
    const char *stages[] = {"CreateComputePipelines", "AllocateDescriptorSets", "BeginCommandBuffer",
                           "EndCommandBuffer", "CreateFence", "QueueSubmit", "EndCommandBuffer"};
    for (unsigned i = 0; i < sizeof(stages) / sizeof(stages[0]); ++i) {
        reset();
        state.plan_clock = 1;
        state.max_local_width = 128;
        state.local_ns[0] = 90; state.local_ns[1] = 60; state.local_ns[2] = 15;
        long d = device(), input = buffer(d), output = buffer(d);
        REQUIRE(run_workgroup_job(input, output) == 64);
        const unsigned submits = state.queue_submits;
        inject(stages[i], 1);
        if (i == 6) state.fail_result = VK_ERROR_DEVICE_LOST;
        long job = linea_gpu_map((unsigned long)input, (unsigned long)output, (uintptr_t)&kernel, 1);
        if (i >= 5) {
            REQUIRE(job == (i == 5 ? -ENOMEM : -EIO));
            REQUIRE(state.named_calls == 1 && state.queue_submits == submits);
        } else {
            REQUIRE(job > 0 && state.launched_width == 64);
            REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
            REQUIRE(state.queue_submits == submits + 1);
            linea_gpu_submission_drop((unsigned long)job);
            REQUIRE(run_workgroup_job(input, output) != 32);
            unsigned recovered = 0;
            for (unsigned repeat = 0; repeat < 8; ++repeat)
                recovered += run_workgroup_job(input, output) == 32;
            REQUIRE(recovered);
        }
        owners(d, input, output, 0);
        clean();
    }
}

static void dependent_submission(void) {
    const struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 0};
    for (unsigned loss = 0; loss < 2; ++loss) {
        reset();
        state.selective_completion = 1;
        long d = device(), input = buffer(d), middle = buffer(d), output = buffer(d);
        long first = linea_gpu_map((unsigned long)input, (unsigned long)middle, (uintptr_t)&kernel, 1);
        REQUIRE(first > 0);
        unsigned before = ID(((struct gpu_submission *)(uintptr_t)first)->recording.fence);
        REQUIRE(linea_gpu_map_after((unsigned long)first, (unsigned long)input,
            (unsigned long)output, (uintptr_t)&kernel, 1, 0, 0) == -EINVAL);
        long second = linea_gpu_map_after((unsigned long)first, (unsigned long)middle,
            (unsigned long)output, (uintptr_t)&kernel, 1, 0, 0);
        REQUIRE(second > 0);
        unsigned after = ID(((struct gpu_submission *)(uintptr_t)second)->recording.fence);
        linea_gpu_buffer_drop((unsigned long)middle);

        struct timespec end = deadline();
        lock_state();
        while (!state.fence_entered[before]) wait_changed(&end);
        REQUIRE(state.queue_submits == 2 && state.thread_calls == 1 && !state.fence_entered[after]);
        REQUIRE(state.objects[after].pending);
        state.fence_allowed[after] = 1;
        if (loss) state.fence_results[before] = VK_ERROR_DEVICE_LOST;
        state.fence_allowed[before] = 1;
        changed();
        unlock_state();

        REQUIRE(linea_gpu_wait((unsigned long)second) == (loss ? -EIO : 0));
        linea_gpu_submission_drop((unsigned long)second);
        owners(d, input, output, 0);
        clean();
    }
}

static uint64_t dependent_test_time(void) {
    struct timespec now;
    REQUIRE(clock_gettime(CLOCK_MONOTONIC, &now) == 0);
    return (uint64_t)now.tv_sec * UINT64_C(1000000000) + (uint64_t)now.tv_nsec;
}

static void recorded_map_batch(void) {
    reset();
    const struct linea_gpu_kernel widen = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_I64 | LINEA_GPU_KERNEL_BINDING_WIDTHS | UINT64_C(0x0008040400000000)};
    const struct linea_gpu_kernel narrow = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_I64 | LINEA_GPU_KERNEL_BINDING_WIDTHS | 1 | UINT64_C(0x0004080800000000)};
    enum { length = 6 };
    unsigned long stages[length][9] = {0};
    for (unsigned i = 0; i < length; ++i) {
        stages[i][0] = i % 2;
        stages[i][1] = (uintptr_t)(i % 2 ? &narrow : &widen);
        stages[i][2] = UINT64_C(0x100000002);
    }
    state.int64 = VK_TRUE;
    state.map_batch = 1;
    state.selective_completion = 1;
    long d = device(), input = buffer(d);
    unsigned long output = 0;
    long job = submit_test_pipeline(0, (unsigned long)input, &output, (uintptr_t)stages, length, 1);
    REQUIRE(job > 0 && state.queue_submits == 1);
    REQUIRE(state.push_bytes == 16 && state.push_words[2] == 2 && state.push_words[3] == 1);
    const struct gpu_submission *submission = (const struct gpu_submission *)(uintptr_t)job;
    const struct object *command = &state.objects[ID(submission->recording.command)];
    REQUIRE(command->dispatch_count == length && command->barriers == length + 1);
    const VkBuffer first = ((struct gpu_buffer *)(uintptr_t)input)->buffer;
    const VkBuffer last = ((struct gpu_buffer *)(uintptr_t)output)->buffer;
    const VkBuffer scratch_a = state.objects[command->dispatch_sets[0]].bindings[1].buffer;
    const VkBuffer scratch_b = state.objects[command->dispatch_sets[1]].bindings[1].buffer;
    REQUIRE(scratch_a != scratch_b && scratch_a != first && scratch_a != last && scratch_b != first && scratch_b != last);
    REQUIRE(state.objects[ID(scratch_a)].size == 8 && state.objects[ID(scratch_b)].size == 4);
    VkBuffer previous = first;
    for (unsigned i = 0; i < length; ++i) {
        const struct object *set = &state.objects[command->dispatch_sets[i]];
        REQUIRE(set->bindings[0].buffer == previous && set->bindings[2].buffer == previous);
        REQUIRE(set->bindings[0].range == (i % 2 ? 8u : 4u));
        previous = i == length - 1 ? last : (i % 2 ? scratch_b : scratch_a);
        REQUIRE(set->bindings[1].buffer == previous);
        REQUIRE(set->bindings[1].range == (i % 2 ? 4u : 8u));
    }
    unsigned long separate = 0;
    long independent = submit_test_pipeline(0, (unsigned long)input, &separate, (uintptr_t)stages, 1, 1);
    REQUIRE(independent > 0 && state.queue_submits == 2 && state.thread_calls == 2);
    const struct gpu_submission *single = (const struct gpu_submission *)(uintptr_t)independent;
    REQUIRE(single->kernel && !single->batch);
    lock_state();
    state.fence_allowed[ID(single->recording.fence)] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)independent) == 0);
    linea_gpu_submission_drop((unsigned long)independent);
    uint32_t readback;
    REQUIRE(linea_gpu_buffer_read((unsigned long)output, &readback, sizeof(readback)) == -EBUSY);
    lock_state();
    state.fence_allowed[ID(submission->recording.fence)] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    linea_gpu_buffer_drop(output);
    linea_gpu_buffer_drop(separate);
    owners(d, input, 0, 0);
    clean();
}

static void *drop_dependent_chain(void *argument) {
    linea_gpu_submission_drop((unsigned long)(uintptr_t)argument);
    return NULL;
}

static void pipeline_records_shape_changes(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel reduce = {image_words, sizeof(image_words), 1};
    const struct linea_gpu_kernel unavailable = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_I64 | LINEA_GPU_KERNEL_BINDING_WIDTHS | 1 | UINT64_C(0x0004040400000000)};
    unsigned long stages[][9] = {
        {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
        {2, (uintptr_t)&reduce, UINT32_C(0x3f800000), 0, 0, 0, 0, 0, 0},
        {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
    };
    for (unsigned scenario = 0; scenario < 4; ++scenario) {
        const int empty = scenario == 1;
        const int materialized = scenario >= 2;
        if (materialized) {
            stages[1][1] = scenario == 2 ? (uintptr_t)&unavailable : 0;
            stages[1][7] = (uintptr_t)&map;
            stages[1][8] = (uintptr_t)&reduce;
        }
        reset();
        state.map_batch = state.inspect_pipeline = 1;
        state.allow_completion = 0;
        const unsigned long count = empty ? 0 : 65;
        const long d = device();
        const long input = linea_gpu_buffer_new((unsigned long)d, count * sizeof(uint32_t));
        REQUIRE(input > 0);
        unsigned long output = 0;
        long job = submit_test_pipeline(0, (unsigned long)input, &output, (uintptr_t)stages, 3, count);
        REQUIRE(job > 0 && output && ((struct gpu_buffer *)(uintptr_t)output)->bytes == sizeof(uint32_t));
        REQUIRE(state.queue_submits == 1 && state.thread_calls == 1);
        const struct gpu_submission *submission = (const struct gpu_submission *)(uintptr_t)job;
        const struct object *command = &state.objects[ID(submission->recording.command)];
        const unsigned reduction = empty ? 0 : (materialized ? 2 : 1);
        REQUIRE(command->dispatch_count == reduction + 2);
        if (materialized) REQUIRE(command->dispatch_groups[1] == 2 && command->dispatch_elements[1] == 65);
        if (!empty) REQUIRE(command->dispatch_groups[0] == 2 && command->dispatch_elements[0] == 65);
        REQUIRE(command->dispatch_groups[reduction] == 1 && command->dispatch_elements[reduction] == count);
        REQUIRE(command->dispatch_groups[reduction + 1] == 1 && command->dispatch_elements[reduction + 1] == 1);
        const struct object *reduce_set = &state.objects[command->dispatch_sets[reduction]];
        const struct object *tail_set = &state.objects[command->dispatch_sets[reduction + 1]];
        REQUIRE(reduce_set->bindings[1].range == 4 && tail_set->bindings[0].range == 4);
        REQUIRE(reduce_set->bindings[1].buffer == tail_set->bindings[0].buffer);
        REQUIRE(tail_set->bindings[1].buffer == ((struct gpu_buffer *)(uintptr_t)output)->buffer);
        release_completion();
        REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
        linea_gpu_submission_drop((unsigned long)job);
        linea_gpu_buffer_drop(output);
        owners(d, input, 0, 0);
        clean();
    }
}

struct pipeline_reset_work { unsigned long arena; long result; };

static void *reset_pipeline_rhs(void *argument) {
    struct pipeline_reset_work *work = argument;
    lock_state();
    state.credit_caller = pthread_self();
    state.watch_credit = 1;
    unlock_state();
    work->result = linea_gpu_arena_reset(work->arena);
    lock_state();
    state.watch_credit = 0;
    state.reset_done = 1;
    changed();
    unlock_state();
    return NULL;
}

static void pipeline_zip_retains_rhs(void) {
    const struct linea_gpu_kernel homogeneous = {image_words, sizeof(image_words), 1};
    const struct linea_gpu_kernel wide_right = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_I64 | LINEA_GPU_KERNEL_BINDING_WIDTHS | 1 | UINT64_C(0x0004080400000000)};
    for (unsigned aliased = 0; aliased < 2; ++aliased) {
        reset();
        state.map_batch = state.inspect_pipeline = 1;
        state.int64 = VK_TRUE;
        state.allow_completion = 0;
        long d = device(), left_arena = linea_gpu_arena_new((unsigned long)d, 1024);
        long right_arena = linea_gpu_arena_new((unsigned long)d, 1024);
        REQUIRE(left_arena > 0 && right_arena > 0);
        const long lhs = linea_gpu_arena_buffer_new((unsigned long)left_arena, 4);
        REQUIRE(linea_gpu_arena_buffer_new((unsigned long)right_arena, 4) > 0);
        const long rhs = aliased ? lhs : linea_gpu_arena_buffer_new((unsigned long)right_arena, 8);
        REQUIRE(lhs > 0 && rhs > 0);
        const uintptr_t kernel = (uintptr_t)(aliased ? &homogeneous : &wide_right);
        const unsigned long stages[][9] = {
            {3, kernel, 0, (unsigned long)rhs, 0, 0, 0, 0, 0},
            {3, kernel, 0, (unsigned long)rhs, 0, 0, 0, 0, 0},
        };
        unsigned long output = 0;
        long job = submit_test_pipeline(0, (unsigned long)lhs, &output, (uintptr_t)stages, 2, 1);
        REQUIRE(job > 0 && output && state.queue_submits == 1);
        struct gpu_buffer *right = (struct gpu_buffer *)(uintptr_t)rhs;
        struct gpu_arena *left = (struct gpu_arena *)(uintptr_t)left_arena;
        struct gpu_submission *submission = (struct gpu_submission *)(uintptr_t)job;
        const struct object *command = &state.objects[ID(submission->recording.command)];
        REQUIRE(command->dispatch_count == 2);
        for (unsigned i = 0; i < 2; ++i) {
            const struct object *set = &state.objects[command->dispatch_sets[i]];
            REQUIRE(set->bindings[2].buffer == right->buffer && set->bindings[2].offset == right->offset);
            REQUIRE(set->bindings[2].range == (aliased ? 4u : 8u));
        }
        REQUIRE(right->in_flight == (aliased ? 3u : 2u));
        REQUIRE(left->pending == (aliased ? 4u : 2u));
        REQUIRE(((struct gpu_buffer *)(uintptr_t)output)->arena == left);
        if (aliased) release_completion();
        else {
            struct timespec end = deadline();
            lock_state();
            state.teardown_gate = 1;
            state.allow_completion = 1;
            changed();
            while (!state.teardown_entered) wait_changed(&end);
            unlock_state();
            struct pipeline_reset_work work = { .arena = (unsigned long)right_arena, .result = LONG_MIN };
            pthread_t resetter;
            REQUIRE(pthread_create(&resetter, NULL, reset_pipeline_rhs, &work) == 0);
            lock_state();
            while (!state.credit_parked && !state.reset_done) wait_changed(&end);
            REQUIRE(state.credit_parked && !state.reset_done);
            unlock_state();
            struct gpu_device *dev = (struct gpu_device *)(uintptr_t)d;
            linea_park_lock(&dev->storage_changed);
            REQUIRE(right->arena->draining && right->arena->pending == 2 && right->in_flight == 2);
            linea_park_unlock(&dev->storage_changed);
            lock_state();
            state.allow_teardown = 1;
            changed();
            unlock_state();
            REQUIRE(pthread_join(resetter, NULL) == 0 && work.result == 0);
            REQUIRE(linea_gpu_arena_buffer_new((unsigned long)right_arena, 4) > 0);
        }
        REQUIRE(linea_gpu_wait((unsigned long)job) == 0 && left->pending == 0);
        linea_gpu_submission_drop((unsigned long)job);
        linea_gpu_arena_drop((unsigned long)right_arena);
        linea_gpu_arena_drop((unsigned long)left_arena);
        linea_gpu_close((unsigned long)d);
        clean();
    }
}

static void pipeline_matrix_rhs_shape(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel matrix = {image_words, sizeof(image_words), 2};
    for (unsigned empty = 0; empty < 2; ++empty) {
        reset();
        state.map_batch = state.inspect_pipeline = 1;
        state.allow_completion = 0;
        long d = device();
        const unsigned long inner = empty ? 0 : 3;
        const unsigned long count = 2 * inner;
        const long lhs = linea_gpu_buffer_new((unsigned long)d, count * sizeof(uint32_t));
        const long rhs = linea_gpu_buffer_new((unsigned long)d, 4 * inner * sizeof(uint32_t));
        REQUIRE(lhs > 0 && rhs > 0);
        unsigned long stages[][9] = {
            {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
            {4, (uintptr_t)&matrix, 0, (unsigned long)rhs, 2, inner, 4, 0, 0},
            {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
        };
        unsigned long output = 0;
        stages[1][4] = (unsigned long)UINT32_MAX + 1;
        REQUIRE(submit_test_pipeline(0, (unsigned long)lhs, &output, (uintptr_t)stages, 3, count) == -EOVERFLOW);
        stages[1][4] = 2;
        if (!empty) {
            stages[1][3] = (unsigned long)lhs;
            REQUIRE(submit_test_pipeline(0, (unsigned long)lhs, &output, (uintptr_t)stages, 3, count) == -EINVAL);
            stages[1][3] = (unsigned long)rhs;
        }
        REQUIRE(!output && !state.queue_submits);
        long job = submit_test_pipeline(0, (unsigned long)lhs, &output, (uintptr_t)stages, 3, count);
        REQUIRE(job > 0 && state.queue_submits == 1 && output);
        REQUIRE(((struct gpu_buffer *)(uintptr_t)output)->bytes == 8 * sizeof(uint32_t));
        const struct gpu_submission *submission = (const struct gpu_submission *)(uintptr_t)job;
        const struct object *command = &state.objects[ID(submission->recording.command)];
        REQUIRE(command->dispatch_count == (empty ? 2u : 3u));
        const unsigned product = empty ? 0 : 1;
        REQUIRE(command->dispatch_elements[product] == 8 && command->dispatch_elements[product + 1] == 8);
        const struct gpu_buffer *right = (const struct gpu_buffer *)(uintptr_t)rhs;
        const struct object *matrix_set = &state.objects[command->dispatch_sets[product]];
        REQUIRE(matrix_set->bindings[2].buffer == right->buffer);
        REQUIRE(matrix_set->bindings[2].range == (empty ? storage_extent(right->device, 0) : 48u));
        owners(d, lhs, rhs, 0);
        release_completion();
        REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
        linea_gpu_submission_drop((unsigned long)job);
        linea_gpu_buffer_drop(output);
        clean();
    }
}

static void pipeline_outer_records_rectangular_and_flat_grids(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel outer = {image_words, sizeof(image_words), 1};
    for (unsigned flat = 0; flat < 2; ++flat) {
        reset();
        state.map_batch = state.inspect_pipeline = 1;
        state.allow_completion = 0;
        if (flat) state.group_limit_y = 1;
        const long d = device();
        const long columns = linea_gpu_buffer_new((unsigned long)d, 65 * sizeof(uint32_t));
        const long rows = linea_gpu_buffer_new((unsigned long)d, 3 * sizeof(uint32_t));
        REQUIRE(columns > 0 && rows > 0);
        unsigned long stages[][9] = {
            {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
            {5, (uintptr_t)&outer, 0, (unsigned long)rows, 3, 0, 64, 0, 0},
            {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
        };
        unsigned long output = ULONG_MAX;
        REQUIRE(submit_test_pipeline(0, (unsigned long)columns, &output, (uintptr_t)stages, 3, 65) == -EINVAL);
        stages[1][6] = 65;
        stages[1][4] = 4;
        REQUIRE(submit_test_pipeline(0, (unsigned long)columns, &output, (uintptr_t)stages, 3, 65) == -EINVAL);
        REQUIRE(output == ULONG_MAX && state.queue_submits == 0);
        stages[1][4] = 3;
        const long job = submit_test_pipeline(0, (unsigned long)columns, &output, (uintptr_t)stages, 3, 65);
        REQUIRE(job > 0 && output != ULONG_MAX && state.queue_submits == 1);
        REQUIRE(((struct gpu_buffer *)(uintptr_t)output)->bytes == 195 * sizeof(uint32_t));
        const struct gpu_submission *s = (const struct gpu_submission *)(uintptr_t)job;
        const struct object *command = &state.objects[ID(s->recording.command)];
        REQUIRE(command->dispatch_count == 3 && command->dispatch_elements[2] == 195);
        REQUIRE(command->dispatch_groups[1] == (flat ? 4u : 2u) && command->dispatch_rows[1] == (flat ? 1u : 3u));
        const struct object *sets = state.objects;
        const struct object *first = &sets[command->dispatch_sets[0]];
        const struct object *middle = &sets[command->dispatch_sets[1]];
        const struct object *last = &sets[command->dispatch_sets[2]];
        REQUIRE(first->bindings[1].buffer == middle->bindings[0].buffer);
        REQUIRE(middle->bindings[2].buffer == ((struct gpu_buffer *)(uintptr_t)rows)->buffer);
        REQUIRE(middle->bindings[2].range == 3 * sizeof(uint32_t));
        REQUIRE(middle->bindings[1].buffer == last->bindings[0].buffer);
        owners(d, columns, rows, 0);
        release_completion();
        REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
        linea_gpu_submission_drop((unsigned long)job);
        linea_gpu_buffer_drop(output);
        clean();
    }
}

static void pipeline_empty_outer_keeps_prefix_output_sized(int exhausted) {
    reset();
    state.map_batch = state.inspect_pipeline = 1;
    state.allow_completion = 0;
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel outer = {image_words, sizeof(image_words), 1};
    const long d = device();
    const unsigned long column_count = 65;
    const unsigned long column_bytes = column_count * sizeof(uint32_t);
    const long arena = exhausted ? linea_gpu_arena_new((unsigned long)d, 4096) : 0;
    if (exhausted) REQUIRE(arena > 0);
    const long columns = exhausted ? linea_gpu_arena_buffer_new((unsigned long)arena, column_bytes) :
        linea_gpu_buffer_new((unsigned long)d, column_bytes);
    const long rows = linea_gpu_buffer_new((unsigned long)d, 0);
    REQUIRE(columns > 0 && rows > 0);
    const unsigned long stages[][9] = {
        {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
        {5, (uintptr_t)&outer, 0, (unsigned long)rows, 0, 0, column_count, 0, 0},
        {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
    };
    unsigned long output = 0, bytes = ULONG_MAX, offered = 3;
    if (exhausted) state.requirement_extra = batch_scratch_limit;
    long job = linea_gpu_pipeline_batch(0, (unsigned long)columns, &output, &bytes,
        (uintptr_t)stages, &offered, column_count);
    REQUIRE(job > 0 && output && state.queue_submits == 1);
    if (exhausted) {
        REQUIRE(offered == 1 && bytes == column_bytes);
        const unsigned long prefix = output;
        state.requirement_extra = 0;
        offered = 2;
        job = linea_gpu_pipeline_batch((unsigned long)job, prefix, &output, &bytes,
            (uintptr_t)(stages + 1), &offered, column_count);
        REQUIRE(job > 0 && output && offered == 2 && state.queue_submits == 1);
        linea_gpu_buffer_drop(prefix);
    } else {
        REQUIRE(offered == 3);
        const struct gpu_submission *s = (const struct gpu_submission *)(uintptr_t)job;
        const struct object *command = &state.objects[ID(s->recording.command)];
        REQUIRE(command->dispatch_count == 1);
        const VkDescriptorBufferInfo binding = state.objects[command->dispatch_sets[0]].bindings[1];
        REQUIRE(binding.buffer != ((struct gpu_buffer *)(uintptr_t)output)->buffer && binding.range == column_bytes);
    }
    REQUIRE(bytes == 0);
    const struct gpu_buffer *empty = (const struct gpu_buffer *)(uintptr_t)output;
    REQUIRE(empty->bytes == 0);
    if (exhausted) owners(d, rows, 0, 0);
    else owners(d, columns, rows, 0);
    release_completion();
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    if (exhausted) linea_gpu_arena_drop((unsigned long)arena);
    else linea_gpu_buffer_drop(output);
    clean();
}

static void pipeline_reduce_after_empty_outer_respects_binding_extent(void) {
    reset();
    state.int64 = VK_TRUE;
    state.map_batch = state.inspect_pipeline = 1;
    state.allow_completion = 0;
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel binary = {image_words, sizeof(image_words), 1};
    const long d = device();
    const long columns = linea_gpu_buffer_new((unsigned long)d, sizeof(uint32_t));
    const long rows = linea_gpu_buffer_new((unsigned long)d, 0);
    REQUIRE(columns > 0 && rows > 0);
    const unsigned long stages[][9] = {
        {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
        {5, (uintptr_t)&binary, 0, (unsigned long)rows, 0, 0, 1, 0, 0},
        {2, (uintptr_t)&binary, UINT32_C(0x80000000), 0, 0, 0, 0, 0, 0},
    };
    unsigned long output = 0;
    const long job = submit_test_pipeline(0, (unsigned long)columns, &output, (uintptr_t)stages, 3, 1);
    REQUIRE(job > 0 && output && state.queue_submits == 1);
    const struct gpu_submission *s = (const struct gpu_submission *)(uintptr_t)job;
    const struct object *command = &state.objects[ID(s->recording.command)];
    REQUIRE(command->dispatch_count == 2 && command->dispatch_elements[1] == 0);
    const VkDescriptorBufferInfo written = state.objects[command->dispatch_sets[0]].bindings[1];
    const VkDescriptorBufferInfo read = state.objects[command->dispatch_sets[1]].bindings[0];
    REQUIRE(written.buffer == read.buffer && read.range == sizeof(uint32_t));
    owners(d, columns, rows, 0);
    release_completion();
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    linea_gpu_buffer_drop(output);
    clean();
}

static void pipeline_rhs_rejection_preserves_prefix(void) {
    const struct linea_gpu_kernel zip = {image_words, sizeof(image_words), 1};
    reset();
    state.map_batch = state.inspect_pipeline = 1;
    state.allow_completion = 0;
    long d = device(), lhs = buffer(d);
    long first_arena = linea_gpu_arena_new((unsigned long)d, 1024);
    long second_arena = linea_gpu_arena_new((unsigned long)d, 1024);
    REQUIRE(first_arena > 0 && second_arena > 0);
    long first_rhs = linea_gpu_arena_buffer_new((unsigned long)first_arena, 4);
    long second_rhs = linea_gpu_arena_buffer_new((unsigned long)second_arena, 4);
    REQUIRE(first_rhs > 0 && second_rhs > 0);
    unsigned long stages[][9] = {
        {3, (uintptr_t)&zip, 0, (unsigned long)first_rhs, 0, 0, 0, 0, 0},
        {3, (uintptr_t)&zip, 0, (unsigned long)first_rhs, 0, 0, 0, 0, 0},
    };
    unsigned long previous = 0;
    long first = submit_test_pipeline(0, (unsigned long)lhs, &previous, (uintptr_t)stages, 2, 1);
    REQUIRE(first > 0 && previous);
    stages[0][3] = stages[1][3] = (unsigned long)second_rhs;
    unsigned long output = ULONG_MAX;
    inject("QueueSubmit", 1);
    REQUIRE(submit_test_pipeline((unsigned long)first, previous, &output, (uintptr_t)stages, 2, 1) == -ENOMEM);
    REQUIRE(output == ULONG_MAX && state.queue_submits == 1);
    REQUIRE(((struct gpu_buffer *)(uintptr_t)first_rhs)->in_flight == 2);
    REQUIRE(((struct gpu_buffer *)(uintptr_t)second_rhs)->in_flight == 0);
    REQUIRE(linea_gpu_arena_reset((unsigned long)second_arena) == 0);
    release_completion();
    REQUIRE(linea_gpu_wait((unsigned long)first) == 0);
    linea_gpu_submission_drop((unsigned long)first);
    REQUIRE(linea_gpu_arena_reset((unsigned long)first_arena) == 0);
    linea_gpu_buffer_drop(previous);
    linea_gpu_arena_drop((unsigned long)first_arena);
    linea_gpu_arena_drop((unsigned long)second_arena);
    owners(d, lhs, 0, 0);
    clean();
}

static void pipeline_standalone_matrix_reuses_classifier(void) {
    reset();
    enable_classified_image();
    state.plan_clock = 1;
    state.regular_ns = 100; state.classified_ns = 50;
    const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
    long d = device(), lhs = linea_gpu_buffer_new((unsigned long)d, bytes);
    long rhs = linea_gpu_buffer_new((unsigned long)d, bytes);
    long warm_output = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(lhs > 0 && rhs > 0 && warm_output > 0);
    for (unsigned i = 0; i < matrix_plan_trials; ++i)
        measured_matrix(lhs, rhs, warm_output, 16, 16, 16, (i % 2) * 2);
    const unsigned long stages[][9] = {{4, (uintptr_t)&matrix_images, 0, (unsigned long)rhs, 16, 16, 16, 0, 0}};
    unsigned long output = 0;
    const unsigned submits = state.queue_submits, indirect = state.indirect_calls;
    long job = submit_test_pipeline(0, (unsigned long)lhs, &output, (uintptr_t)stages, 1, 16 * 16);
    REQUIRE(job > 0 && output && state.queue_submits == submits + 1 && state.indirect_calls == indirect + 2);
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    linea_gpu_buffer_drop(output);
    owners(d, lhs, rhs, warm_output);
    clean();
}

static unsigned measured_pipeline(long input, const unsigned long stages[][9], unsigned long count) {
    unsigned long output = 0;
    long job = submit_test_pipeline(0, (unsigned long)input, &output, (uintptr_t)stages, 1, count);
    REQUIRE(job > 0 && output);
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    linea_gpu_buffer_drop(output);
    return state.pipeline_dispatches;
}

static unsigned measure_classified_batch(long input, const unsigned long *stages, unsigned stage_count) {
    unsigned long output = 0;
    long job = submit_test_pipeline(0, (unsigned long)input, &output, (uintptr_t)stages, stage_count, 16 * 16);
    REQUIRE(job > 0 && output && linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    linea_gpu_buffer_drop(output);
    return state.pipeline_dispatches;
}

static void pipeline_classifies_only_after_mixed_measurements(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    for (unsigned faster = 0; faster < 2; ++faster) {
        reset();
        enable_classified_image();
        state.plan_clock = 1;
        state.regular_ns = 100;
        state.classified_ns = faster ? 45 : 160;
        long d = device(), left_arena = linea_gpu_arena_new((unsigned long)d, 128 * 1024);
        long right_arena = linea_gpu_arena_new((unsigned long)d, 4096);
        REQUIRE(left_arena > 0 && right_arena > 0);
        const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
        long lhs = linea_gpu_arena_buffer_new((unsigned long)left_arena, bytes);
        long rhs = linea_gpu_arena_buffer_new((unsigned long)right_arena, bytes);
        REQUIRE(lhs > 0 && rhs > 0);
        const unsigned long stages[][9] = {
            {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
            {4, (uintptr_t)&matrix_images, 0, (unsigned long)rhs, 16, 16, 16, 0, 0},
            {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
        };
        state.map_batch = state.inspect_pipeline = state.mixed_classification = 1;
        /* This device has never submitted a standalone matrix. Only mixed
         * recordings establish whether the candidate is profitable. */
        state.matrix_observation_ns = 500;
        for (unsigned trial = 0; trial < 8; ++trial)
            REQUIRE(measure_classified_batch(lhs, &stages[0][0], 3) == 3 + 2 * (trial % 2));
        REQUIRE(state.classifier_host_barriers == 4);
        REQUIRE(measure_classified_batch(lhs, &stages[0][0], 3) == (faster ? 5u : 3u));
        if (faster) {
            const struct linea_gpu_kernel reduce = {image_words, sizeof(image_words), 1};
            const unsigned long mixed[][9] = {
                {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
                {4, (uintptr_t)&matrix_images, 0, (unsigned long)rhs, 16, 16, 16, 0, 0},
                {2, (uintptr_t)&reduce, 0, 0, 0, 0, 0, (uintptr_t)&map, (uintptr_t)&reduce},
            };
            state.combined_ns = 20;
            for (unsigned trial = 0; trial < 16; ++trial)
                REQUIRE(measure_classified_batch(lhs, &mixed[0][0], 3) == 3 + trial % 4);
            REQUIRE(measure_classified_batch(lhs, &mixed[0][0], 3) == 6);
            const unsigned combined_submits = state.queue_submits;
            inject("BeginCommandBuffer", 1);
            REQUIRE(measure_classified_batch(lhs, &mixed[0][0], 3) == 3);
            REQUIRE(state.queue_submits == combined_submits + 1 && state.named_calls == 2);
            state.fail_name = NULL;

            enum { combined_limit = LINEA_GPU_PIPELINE_BATCH_LIMIT - 2 };
            unsigned long limited[combined_limit][9];
            for (unsigned i = 0; i < combined_limit; ++i)
                memcpy(limited[i], mixed[i == combined_limit - 1 ? 2 : (i == 1 ? 1 : 0)], sizeof(limited[i]));
            for (unsigned trial = 0; trial < 12; ++trial)
                REQUIRE(measure_classified_batch(lhs, &limited[0][0], combined_limit) == combined_limit + trial % 3);

            enum { capped_length = LINEA_GPU_PIPELINE_BATCH_LIMIT - 1 };
            unsigned long capped[capped_length][9];
            for (unsigned i = 0; i < capped_length; ++i) memcpy(capped[i], stages[i == 1 ? 1 : 0], sizeof(capped[i]));
            for (unsigned trial = 0; trial < 2; ++trial)
                REQUIRE(measure_classified_batch(lhs, &capped[0][0], capped_length) == capped_length);

            lock_state();
            state.allow_completion = 0;
            state.classifier_reject = 1;
            unlock_state();
            unsigned long output = 0;
            const unsigned submits = state.queue_submits;
            long job = submit_test_pipeline(0, (unsigned long)lhs, &output, (uintptr_t)stages, 3, 16 * 16);
            REQUIRE(job > 0 && output && state.queue_submits == submits + 1 && state.pipeline_dispatches == 5);
            const struct gpu_submission *s = (const struct gpu_submission *)(uintptr_t)job;
            const struct object *command = &state.objects[ID(s->recording.command)];
            REQUIRE(command->classifier_pass == 1 && command->indirect_buffer && command->barriers == 6);
            const struct object *map_set = &state.objects[command->dispatch_sets[0]];
            const struct object *classifier = &state.objects[command->dispatch_sets[1]];
            const struct object *matrix = &state.objects[command->dispatch_sets[2]];
            const struct object *next = &state.objects[command->dispatch_sets[4]];
            const struct gpu_buffer *right = (const struct gpu_buffer *)(uintptr_t)rhs;
            REQUIRE(right->in_flight == 1 && right->arena->pending == 1);
            REQUIRE(classifier->bindings[0].buffer == map_set->bindings[1].buffer);
            REQUIRE(classifier->bindings[2].buffer == right->buffer && classifier->bindings[2].offset == right->offset);
            REQUIRE(matrix->bindings[0].buffer == classifier->bindings[0].buffer &&
                    matrix->bindings[2].buffer == classifier->bindings[2].buffer);
            REQUIRE(command->dispatch_sets[2] == command->dispatch_sets[3]);
            REQUIRE(matrix->bindings[1].buffer == next->bindings[0].buffer);
            const struct object *arguments = &state.objects[command->indirect_buffer];
            const uint32_t *grid = (const uint32_t *)state.objects[arguments->bound].bytes;
            REQUIRE(grid[0] == 0 && grid[3] == 4);
            release_completion();
            REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
            linea_gpu_submission_drop((unsigned long)job);
            state.classifier_reject = 0;

            struct gpu_arena *arena = (struct gpu_arena *)(uintptr_t)left_arena;
            unsigned long cursor = arena->current->cursor;
            unsigned queued = state.queue_submits;
            inject("CreateBuffer", 1);
            REQUIRE(measure_classified_batch(lhs, &stages[0][0], 3) == 3);
            REQUIRE(state.queue_submits == queued + 1 && arena->current->cursor == cursor + bytes);
            state.fail_name = NULL;
            REQUIRE(measure_classified_batch(lhs, &stages[0][0], 3) == 3);
            REQUIRE(measure_classified_batch(lhs, &stages[0][0], 3) == 5);
            cursor = arena->current->cursor;
            queued = state.queue_submits;
            inject("EndCommandBuffer", 1);
            REQUIRE(measure_classified_batch(lhs, &stages[0][0], 3) == 3);
            REQUIRE(state.queue_submits == queued + 1 && arena->current->cursor == cursor + bytes);
            state.fail_name = NULL;
        }
        linea_gpu_arena_drop((unsigned long)right_arena);
        linea_gpu_arena_drop((unsigned long)left_arena);
        linea_gpu_close((unsigned long)d);
        clean();
    }
}

static void execution_calibrates_affordable_alternatives(void) {
    reset();
    state.plan_clock = 1;
    struct gpu_device device = {0};
    struct gpu_execution_plan plan = { .regular_budget = 1000, .next_trial = 1 };
    plan.trained[0] = 1 + execution_samples;
    plan.trials = plan.trained[0];
    for (unsigned i = 0; i < execution_samples; ++i)
        plan.elapsed[0][i] = plan.recent_regular[i] = 10;

    for (unsigned trial = 0; trial < 1 + execution_samples; ++trial) {
        struct gpu_submission s = { .device = &device, .batch_creation_ns = 80 };
        REQUIRE(execution_select(&s, &plan, 3, (const unsigned[]){0, 2, 0}, 1, 0) == 2);
        REQUIRE(s.timing.choice == 2 && s.timing.mode == execution_calibration);
        execution_finish_measurement(&s, s.timing.started + 5);
    }
    REQUIRE(plan.winner == 2 && !plan.trained[1] && plan.regular_budget == 1000);
    unsigned ordinary_checks = 0;
    for (unsigned i = 0; i < 4 * execution_trials(3); ++i) {
        struct gpu_submission s = { .device = &device, .batch_creation_ns = 80 };
        const unsigned choice = execution_select(&s, &plan, 3, (const unsigned[]){0, 2, 0}, 1, 0);
        if (choice == 1) {
            REQUIRE(ordinary_checks == 2 && plan.regular_budget == 1000 + 200 - 160);
            REQUIRE(s.timing.mode == execution_calibration);
            break;
        }
        if (!s.timing.started) {
            REQUIRE(choice == 2);
            continue;
        }
        REQUIRE(s.timing.mode == (choice ? execution_validation : execution_budget));
        ordinary_checks += choice == 0;
        execution_finish_measurement(&s, s.timing.started + (choice ? 5 : 100));
    }
    REQUIRE(ordinary_checks == 2 && plan.regular_budget == 1040);
    clean();
}

static void execution_revisits_a_faster_ordinary_recording(void) {
    reset();
    state.plan_clock = 1;
    struct gpu_device device = {0};
    struct gpu_execution_plan plan = { .winner = 2, .regular_budget = 1000, .next_trial = 1 };
    plan.trained[0] = plan.trained[2] = 1 + execution_samples;
    plan.trials = plan.trained[0] + plan.trained[2];
    for (unsigned i = 0; i < execution_samples; ++i) {
        plan.recent_regular[i] = plan.elapsed[0][i] = 10;
        plan.elapsed[2][i] = 5;
    }
    for (unsigned i = 0; i < 3 * execution_trials(3); ++i) {
        struct gpu_submission s = { .device = &device, .batch_creation_ns = 80 };
        const unsigned choice = execution_select(&s, &plan, 3, (const unsigned[]){0, 2, 0}, 1, 0);
        if (s.timing.started) execution_finish_measurement(&s, s.timing.started + (choice ? 5 : 1));
    }
    REQUIRE(plan.winner == 0 && plan.trials == 0);
    clean();
}

static void execution_funds_an_evicted_incumbent(void) {
    reset();
    state.plan_clock = 1;
    struct gpu_device device = {0};
    struct gpu_execution_plan plan = { .winner = 1, .trials = matrix_plan_trials };
    plan.trained[0] = plan.trained[1] = 1 + execution_samples;
    for (unsigned i = 0; i < execution_samples; ++i) {
        plan.elapsed[0][i] = plan.recent_regular[i] = 20;
        plan.elapsed[1][i] = 5;
    }
    const unsigned warm[] = {0, 0}, evicted[] = {0, 1};
    struct gpu_submission s = { .device = &device, .batch_creation_ns = 80 };
    REQUIRE(execution_select(&s, &plan, 2, warm, 0, 0) == 1);
    REQUIRE(execution_select(&s, &plan, 2, evicted, 0, 0) == 0);
    REQUIRE(!s.timing.started && plan.regular_budget == 0);
    for (unsigned i = 0; i < 4; ++i) {
        s = (struct gpu_submission){ .device = &device, .batch_creation_ns = 80 };
        REQUIRE(execution_select(&s, &plan, 2, evicted, 1, 0) == 0);
        REQUIRE(s.timing.mode == execution_budget && s.timing.started);
        execution_finish_measurement(&s, s.timing.started + 20);
    }
    s = (struct gpu_submission){ .device = &device, .batch_creation_ns = 80 };
    REQUIRE(execution_select(&s, &plan, 2, evicted, 1, 0) == 1);
    REQUIRE(plan.regular_budget == 0 && plan.winner == 1);
    REQUIRE(execution_select(&s, &plan, 2, warm, 0, 0) == 1);
    clean();
}

static void deferred_classifier_rejection_is_not_a_tiled_timing(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    reset();
    enable_classified_image();
    state.map_batch = state.inspect_pipeline = state.mixed_classification = 1;
    state.plan_clock = 1;
    state.regular_ns = 100;
    state.classified_ns = 20;
    state.classifier_reject = 1;
    long d = device(), input = linea_gpu_buffer_new((unsigned long)d, 16 * 16 * sizeof(uint32_t));
    REQUIRE(input > 0);
    const unsigned long stages[][9] = {
        {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
        {4, (uintptr_t)&matrix_images, 0, (unsigned long)input, 16, 16, 16, 0, 0},
    };
    unsigned attempted = 0;
    for (unsigned i = 0; i < 16; ++i)
        attempted += measure_classified_batch(input, &stages[0][0], 2) == 4;
    REQUIRE(attempted > 0);
    const struct gpu_device *device_state = (const struct gpu_device *)(uintptr_t)d;
    const struct gpu_execution_plan *plan = &device_state->pipeline_policies[0].policy;
    REQUIRE(plan->trained[1] == 0 && plan->winner == 0);
    state.classifier_reject = 0;
    for (unsigned i = 0; i < 128 && plan->winner == 0; ++i)
        measure_classified_batch(input, &stages[0][0], 2);
    REQUIRE(plan->winner == 1);
    owners(d, input, 0, 0);
    clean();
}

static void deferred_classifier_reuses_resident_generation_evidence(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    reset();
    enable_classified_image();
    state.plan_clock = 1;
    state.regular_ns = 100;
    state.classified_ns = 25;
    const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
    const long d = device(), good = linea_gpu_buffer_new((unsigned long)d, bytes);
    const long rejected = linea_gpu_buffer_new((unsigned long)d, bytes);
    const long output = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(good > 0 && rejected > 0 && output > 0);
    const uint32_t subnormal = 1;
    REQUIRE(linea_gpu_buffer_write((unsigned long)rejected, &subnormal, sizeof(subnormal)) == 0);
    measured_matrix(good, good, output, 16, 16, 16, 0);
    state.classifier_reject = 1;
    measured_matrix(rejected, good, output, 16, 16, 16, 2);
    state.classifier_reject = 0;
    const unsigned long stages[][9] = {
        {4, (uintptr_t)&matrix_images, 0, (unsigned long)good, 16, 16, 16, 0, 0},
        {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
    };
    state.map_batch = state.inspect_pipeline = state.mixed_classification = 1;
    for (unsigned i = 0; i < 8; ++i)
        REQUIRE(measure_classified_batch(good, &stages[0][0], 2) == 2 + 2 * (i % 2));
    REQUIRE(measure_classified_batch(good, &stages[0][0], 2) == 4);
    state.classifier_reject = 1;
    state.regular_ns = 10;
    for (unsigned i = 0; i < 3; ++i)
        REQUIRE(measure_classified_batch(rejected, &stages[0][0], 2) == 2);
    state.classifier_reject = 0;
    state.regular_ns = 100;
    REQUIRE(measure_classified_batch(good, &stages[0][0], 2) == 4);
    const uint32_t normal = UINT32_C(0x3f800000);
    REQUIRE(linea_gpu_buffer_write((unsigned long)rejected, &normal, sizeof(normal)) == 0);
    REQUIRE(measure_classified_batch(rejected, &stages[0][0], 2) == 4);
    owners(d, good, rejected, output);
    clean();
}

static void deferred_workgroup_trials_reuse_width_evidence(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_WORKGROUP_VARIANTS | LINEA_GPU_KERNEL_LINEAR_GRID};
    reset();
    enable_classified_image();
    state.map_batch = state.inspect_pipeline = state.mixed_classification = 1;
    state.max_local_width = 128;
    state.plan_clock = 1;
    state.regular_ns = 100;
    state.classified_ns = 60;
    const unsigned long bytes = 16 * 16 * sizeof(uint32_t);
    const long d = device(), input = linea_gpu_buffer_new((unsigned long)d, bytes);
    REQUIRE(input > 0);
    const unsigned long stages[][9] = {
        {4, (uintptr_t)&matrix_images, 0, (unsigned long)input, 16, 16, 16, 0, 0},
        {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
    };
    for (unsigned i = 0; i < 32; ++i)
        measure_classified_batch(input, &stages[0][0], 2);

    const struct gpu_device *device_state = (const struct gpu_device *)(uintptr_t)d;
    const struct gpu_execution_plan *plan = &device_state->pipeline_policies[0].policy;
    REQUIRE(plan->trials == 16 && plan->winner == 3);
    REQUIRE(plan->trained[1] == 4 && plan->trained[2] == 4);
    REQUIRE(!plan->trained[4] && !plan->trained[5]);

    const struct gpu_pipeline_recording recording = {0};
    const struct gpu_batch_classification classifier = {0};
    struct gpu_batch_choice choices[6];
    for (unsigned i = 0; i < 6; ++i)
        choices[i] = (struct gpu_batch_choice){ .recording = &recording,
            .workgroup = i % 3, .classified = i < 3 ? NULL : &classifier };
    struct gpu_execution_plan observed = *plan;
    observed.elapsed[1][0] = 99;
    REQUIRE(pipeline_exploration_candidates(choices, 6, &observed) == 0x0f);
    for (unsigned i = 0; i < execution_samples; ++i) observed.elapsed[1][i] = 84 + i;
    REQUIRE(pipeline_exploration_candidates(choices, 6, &observed) == 0x1f);
    owners(d, input, 0, 0);
    clean();
}

static void cold_classification_earns_pipeline_preparation(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    reset();
    enable_classified_image();
    state.map_batch = state.inspect_pipeline = state.mixed_classification = 1;
    state.plan_clock = 1;
    state.regular_ns = 10;
    state.classified_ns = 5;
    state.matrix_pipeline_ns = 160;
    long d = device(), lhs = linea_gpu_buffer_new((unsigned long)d, 16 * 16 * sizeof(uint32_t));
    REQUIRE(lhs > 0);
    const unsigned long stages[][9] = {
        {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
        {4, (uintptr_t)&matrix_images, 0, (unsigned long)lhs, 16, 16, 16, 0, 0},
        {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
    };
    enum { capped_length = LINEA_GPU_PIPELINE_BATCH_LIMIT - 1 };
    unsigned long capped[capped_length][9];
    for (unsigned i = 0; i < capped_length; ++i) memcpy(capped[i], stages[i == 1 ? 1 : 0], sizeof(capped[i]));
    /* Warm the ordinary pipelines in a batch whose physical cap rules out
     * classification. Their measured creation cost is still available. */
    REQUIRE(measure_classified_batch(lhs, &capped[0][0], capped_length) == capped_length);
    for (unsigned trial = 0; trial < 48; ++trial)
        REQUIRE(measure_classified_batch(lhs, &stages[0][0], 3) == 3);
    REQUIRE(!state.indirect_calls);
    state.regular_ns = 100;
    unsigned classified = 0;
    for (unsigned trial = 0; trial < 8; ++trial)
        classified += measure_classified_batch(lhs, &stages[0][0], 3) == 5;
    REQUIRE(classified > 0);
    owners(d, lhs, 0, 0);
    clean();
}

static long submit_scratch_batch(long input, unsigned long *output, unsigned length, unsigned long count);

static void pipeline_chooses_measured_materialization(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel reduce = {image_words, sizeof(image_words), 1};
    const unsigned long stages[][9] = {
        {2, (uintptr_t)&reduce, UINT32_C(0x3f800000), 0, 0, 0, 0, (uintptr_t)&map, (uintptr_t)&reduce},
    };
    unsigned long different_seed[][9] = {
        {2, (uintptr_t)&reduce, UINT32_C(0x40000000), 0, 0, 0, 0, (uintptr_t)&map, (uintptr_t)&reduce},
    };
    reset();
    state.map_batch = state.inspect_pipeline = 1;
    state.plan_clock = 1;
    state.regular_ns = 100;
    state.classified_ns = 25;
    state.matrix_pipeline_ns = 10000;
    long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 16 * 1024);
    REQUIRE(arena > 0);
    struct gpu_device *device_state = (struct gpu_device *)(uintptr_t)d;
    struct gpu_pipeline *cached = NULL;
    REQUIRE(acquire_pipeline(device_state, map.image, map.bytes, "linea_map", &cached) == VK_SUCCESS);
    pipeline_release(device_state, cached);
    REQUIRE(acquire_pipeline(device_state, reduce.image, reduce.bytes, "linea_reduce", &cached) == VK_SUCCESS);
    pipeline_release(device_state, cached);
    const long input = linea_gpu_arena_buffer_new((unsigned long)arena, 65 * sizeof(uint32_t));
    REQUIRE(input > 0);
    /* Train on a stream in which every invocation uses a different seed. */
    for (unsigned trial = 0; trial < 8; ++trial) {
        different_seed[0][2] = UINT32_C(0x40000000) + trial;
        REQUIRE(measured_pipeline(input, different_seed, 65) == 1 + trial % 2);
        REQUIRE(state.push_words[1] == different_seed[0][2]);
    }
    REQUIRE(measured_pipeline(input, stages, 65) == 2);
    REQUIRE(state.push_words[1] == stages[0][2]);

    /* Replace the matching materialized scratch with two other capacities
     * before making a new allocation attempt fail. */
    unsigned long filler_output = 0;
    long filler = submit_scratch_batch(input, &filler_output, 3, 64);
    REQUIRE(filler > 0 && linea_gpu_wait((unsigned long)filler) == 0);
    linea_gpu_submission_drop((unsigned long)filler);
    linea_gpu_buffer_drop(filler_output);
    state.requirement_extra = batch_scratch_limit;
    REQUIRE(measured_pipeline(input, stages, 65) == 1);
    state.requirement_extra = 0;
    REQUIRE(measured_pipeline(input, stages, 65) == 1);
    REQUIRE(measured_pipeline(input, stages, 65) == 2);
    struct gpu_arena *owner = (struct gpu_arena *)(uintptr_t)arena;
    const unsigned long cursor = owner->current->cursor;
    inject("EndCommandBuffer", 1);
    REQUIRE(measured_pipeline(input, stages, 65) == 1);
    REQUIRE(owner->current->cursor == cursor + 64);
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

static void pipeline_calibrates_workgroup_width(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_WORKGROUP_VARIANTS | LINEA_GPU_KERNEL_LINEAR_GRID};
    const unsigned long stages[][9] = {
        {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
        {0, (uintptr_t)&map, 0, 0, 0, 0, 0, 0, 0},
    };
    reset();
    state.map_batch = state.inspect_pipeline = 1;
    state.plan_clock = 1;
    state.max_local_width = 128;
    state.local_ns[0] = 90; state.local_ns[1] = 60; state.local_ns[2] = 15;
    const long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 16 * 1024);
    REQUIRE(arena > 0);
    const long input = linea_gpu_arena_buffer_new((unsigned long)arena, 65 * sizeof(uint32_t));
    REQUIRE(input > 0);
    const unsigned widths[] = {64, 32, 128};
    for (unsigned trial = 0; trial < 13; ++trial) {
        unsigned long output = 0;
        const long job = submit_test_pipeline(0, (unsigned long)input, &output, (uintptr_t)stages, 2, 65);
        const unsigned width = trial < 12 ? widths[trial % 3] : 128;
        REQUIRE(job > 0 && output && state.launched_width == width);
        const struct gpu_submission *s = (const struct gpu_submission *)(uintptr_t)job;
        const struct object *command = &state.objects[ID(s->recording.command)];
        const unsigned groups = (65 + width - 1) / width;
        REQUIRE(command->dispatch_count == 2 && command->dispatch_groups[0] == groups && command->dispatch_groups[1] == groups);
        REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
        linea_gpu_submission_drop((unsigned long)job);
        linea_gpu_buffer_drop(output);
    }
    const struct gpu_arena *owner = (const struct gpu_arena *)(uintptr_t)arena;
    const unsigned long cursor = owner->current->cursor;
    const unsigned queued = state.queue_submits;
    inject("EndCommandBuffer", 1);
    unsigned long output = 0;
    const long job = submit_test_pipeline(0, (unsigned long)input, &output, (uintptr_t)stages, 2, 65);
    REQUIRE(job > 0 && output && state.launched_width == 64 && state.queue_submits == queued + 1);
    REQUIRE(owner->current->cursor == cursor + 320);
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    linea_gpu_buffer_drop(output);
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

static void pipeline_calibrates_materialized_workgroup_width(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_WORKGROUP_VARIANTS | LINEA_GPU_KERNEL_LINEAR_GRID};
    const struct linea_gpu_kernel reduce = {image_words, sizeof(image_words), 1};
    const unsigned long stages[][9] = {
        {2, (uintptr_t)&reduce, 0, 0, 0, 0, 0, (uintptr_t)&map, (uintptr_t)&reduce},
    };
    reset();
    state.map_batch = state.inspect_pipeline = 1;
    state.plan_clock = 1;
    state.max_local_width = 128;
    state.regular_ns = 90;
    state.materialized_local_ns[0] = 100;
    state.materialized_local_ns[1] = 80;
    state.materialized_local_ns[2] = 15;
    const long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 16 * 1024);
    REQUIRE(arena > 0);
    const long input = linea_gpu_arena_buffer_new((unsigned long)arena, 65 * sizeof(uint32_t));
    REQUIRE(input > 0);
    const unsigned widths[] = {0, 64, 32, 128};
    for (unsigned trial = 0; trial < 17; ++trial) {
        unsigned long output = 0;
        const long job = submit_test_pipeline(0, (unsigned long)input, &output, (uintptr_t)stages, 1, 65);
        REQUIRE(job > 0 && output);
        const unsigned width = trial < 16 ? widths[trial % 4] : 128;
        const struct gpu_submission *s = (const struct gpu_submission *)(uintptr_t)job;
        const struct object *command = &state.objects[ID(s->recording.command)];
        REQUIRE(command->dispatch_count == (width ? 2u : 1u));
        if (width) {
            REQUIRE(state.objects[command->dispatch_pipelines[0]].local_width == width);
            REQUIRE(command->dispatch_groups[0] == (65 + width - 1) / width);
        }
        REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
        linea_gpu_submission_drop((unsigned long)job);
        linea_gpu_buffer_drop(output);
    }
    const struct gpu_arena *owner = (const struct gpu_arena *)(uintptr_t)arena;
    const unsigned long cursor = owner->current->cursor;
    const unsigned queued = state.queue_submits;
    inject("EndCommandBuffer", 1);
    REQUIRE(measured_pipeline(input, stages, 65) == 1);
    REQUIRE(state.queue_submits == queued + 1 && owner->current->cursor == cursor + 64);
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

static void pipeline_caps_physical_dispatches(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel reduce = {image_words, sizeof(image_words), 1};
    const struct linea_gpu_kernel widen = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_I64 | LINEA_GPU_KERNEL_BINDING_WIDTHS | UINT64_C(0x0008040400000000)};
    const struct linea_gpu_kernel narrow = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_I64 | LINEA_GPU_KERNEL_BINDING_WIDTHS | UINT64_C(0x0004080800000000)};
    unsigned long stages[LINEA_GPU_PIPELINE_BATCH_LIMIT][9] = {0};
    for (unsigned i = 0; i < LINEA_GPU_PIPELINE_BATCH_LIMIT; ++i) {
        stages[i][0] = 2;
        stages[i][1] = (uintptr_t)&reduce;
        stages[i][7] = (uintptr_t)&map;
        stages[i][8] = (uintptr_t)&reduce;
    }
    reset();
    state.int64 = VK_TRUE;
    state.map_batch = state.inspect_pipeline = 1;
    state.plan_clock = 1;
    state.regular_ns = 100;
    long d = device(), input = buffer(d);
    /* The fused batch fits. Its materialized rival needs more dispatch slots
     * and must never become an execution sample or reach the queue. */
    for (unsigned i = 0; i < 3; ++i) {
        unsigned long output = 0;
        long job = submit_test_pipeline(0, (unsigned long)input, &output, (uintptr_t)stages, LINEA_GPU_PIPELINE_BATCH_LIMIT, 1);
        REQUIRE(job > 0 && output && state.pipeline_dispatches == LINEA_GPU_PIPELINE_BATCH_LIMIT);
        REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
        linea_gpu_submission_drop((unsigned long)job);
        linea_gpu_buffer_drop(output);
    }
    /* A required final materialization needs two dispatches. The maximum
     * fitting prefix leaves one physical slot free instead of losing half
     * the logical stages or recording just one half of the reduction. */
    const unsigned prefix = LINEA_GPU_PIPELINE_BATCH_LIMIT - 1;
    for (unsigned i = 0; i < prefix; ++i) {
        stages[i][0] = 0;
        stages[i][1] = (uintptr_t)&map;
        stages[i][7] = stages[i][8] = 0;
    }
    stages[prefix - 1][1] = (uintptr_t)&widen;
    stages[prefix][1] = 0;
    stages[prefix][7] = (uintptr_t)&narrow;
    unsigned long output = ULONG_MAX, output_bytes = ULONG_MAX, offered = LINEA_GPU_PIPELINE_BATCH_LIMIT;
    inject("QueueSubmit", 1);
    REQUIRE(linea_gpu_pipeline_batch(0, (unsigned long)input, &output, &output_bytes, (uintptr_t)stages, &offered, 1) == -ENOMEM);
    REQUIRE(state.queue_submits == 3 && offered == LINEA_GPU_PIPELINE_BATCH_LIMIT &&
            output == ULONG_MAX && output_bytes == ULONG_MAX);
    state.fail_name = NULL;
    long job = linea_gpu_pipeline_batch(0, (unsigned long)input, &output, &output_bytes, (uintptr_t)stages, &offered, 1);
    REQUIRE(job > 0 && output && state.queue_submits == 4 && state.pipeline_dispatches == prefix);
    REQUIRE(offered == prefix && output_bytes == sizeof(uint64_t));
    unsigned long reduced = 0, reduced_bytes = 0, remainder = LINEA_GPU_PIPELINE_BATCH_LIMIT - offered;
    long tail = linea_gpu_pipeline_batch((unsigned long)job, output, &reduced, &reduced_bytes,
        (uintptr_t)&stages[offered], &remainder, 1);
    REQUIRE(tail > 0 && reduced && state.queue_submits == 5 && state.pipeline_dispatches == 2);
    REQUIRE(remainder == 1 && reduced_bytes == sizeof(uint32_t));
    REQUIRE(linea_gpu_wait((unsigned long)tail) == 0);
    linea_gpu_submission_drop((unsigned long)tail);
    linea_gpu_buffer_drop(output);
    linea_gpu_buffer_drop(reduced);
    owners(d, input, 0, 0);
    clean();
}

static void pipeline_output_refusal_releases_measurement(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel reduce = {image_words, sizeof(image_words), 1};
    const unsigned long stages[][9] = {
        {2, (uintptr_t)&reduce, 0, 0, 0, 0, 0, (uintptr_t)&map, (uintptr_t)&reduce},
    };
    reset();
    state.plan_clock = 1;
    state.requirement_round = 64;
    long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 64);
    REQUIRE(arena > 0);
    long input = linea_gpu_arena_buffer_new((unsigned long)arena, sizeof(uint32_t));
    REQUIRE(input > 0);
    unsigned long output = ULONG_MAX;
    REQUIRE(submit_test_pipeline(0, (unsigned long)input, &output, (uintptr_t)stages, 1, 1) == -ENOMEM);
    REQUIRE(output == ULONG_MAX && state.queue_submits == 0);
    REQUIRE(!((struct gpu_device *)(uintptr_t)d)->execution_sample);
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

static long submit_scratch_batch(long input, unsigned long *output, unsigned length, unsigned long count) {
    const struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 0};
    const unsigned long stages[][9] = {
        {0, (uintptr_t)&kernel, 0, 0, 0, 0, 0, 0, 0},
        {0, (uintptr_t)&kernel, 0, 0, 0, 0, 0, 0, 0},
        {0, (uintptr_t)&kernel, 0, 0, 0, 0, 0, 0, 0},
    };
    REQUIRE(length == 2 || length == 3);
    return submit_test_pipeline(0, (unsigned long)input, output, (uintptr_t)stages, length, count);
}

static void scratch_pool_does_not_reuse_pending_buffers(void) {
    reset();
    state.map_batch = state.selective_completion = 1;
    long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 4096);
    REQUIRE(arena > 0);
    long input = linea_gpu_arena_buffer_new((unsigned long)arena, 4);
    REQUIRE(input > 0);
    struct gpu_device *device_state = (struct gpu_device *)(uintptr_t)d;
    unsigned long outputs[3] = {0};
    long jobs[3];
    unsigned fences[3], scratch[2][2];
    for (unsigned i = 0; i < 2; ++i) {
        jobs[i] = submit_scratch_batch(input, &outputs[i], 3, 1);
        REQUIRE(jobs[i] > 0 && outputs[i] > 0);
        struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)jobs[i];
        fences[i] = ID(s->recording.fence);
        for (unsigned side = 0; side < 2; ++side) scratch[i][side] = ID(s->batch->scratch[side]->buffer);
        REQUIRE(scratch[i][0] != scratch[i][1]);
    }
    for (unsigned side = 0; side < 2; ++side)
        REQUIRE(scratch[0][side] != scratch[1][0] && scratch[0][side] != scratch[1][1]);
    REQUIRE(device_state->batch_scratch_bytes == 4 * state.requirement_round);
    const unsigned allocations = state.memory_calls;
    lock_state();
    state.fence_allowed[fences[0]] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)jobs[0]) == 0);
    REQUIRE(device_state->batch_scratch_bytes == 4 * state.requirement_round);
    jobs[2] = submit_scratch_batch(input, &outputs[2], 3, 1);
    REQUIRE(jobs[2] > 0 && outputs[2] > 0 && state.memory_calls == allocations);
    const struct gpu_submission *third = (const struct gpu_submission *)(uintptr_t)jobs[2];
    fences[2] = ID(third->recording.fence);
    const unsigned a = ID(third->batch->scratch[0]->buffer), b = ID(third->batch->scratch[1]->buffer);
    REQUIRE((a == scratch[0][0] && b == scratch[0][1]) || (a == scratch[0][1] && b == scratch[0][0]));
    REQUIRE(device_state->batch_scratch_bytes == 4 * state.requirement_round);
    lock_state();
    state.fence_allowed[fences[1]] = state.fence_allowed[fences[2]] = 1;
    changed();
    unlock_state();
    for (unsigned i = 0; i < 3; ++i) {
        REQUIRE(linea_gpu_wait((unsigned long)jobs[i]) == 0);
        linea_gpu_submission_drop((unsigned long)jobs[i]);
    }
    REQUIRE(device_state->batch_scratch_bytes == 2 * state.requirement_round);
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

struct scratch_request {
    long input, result;
    unsigned long output;
    int two_regions;
};

static void *submit_contended_scratch(void *context) {
    struct scratch_request *request = context;
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel reduce = {image_words, sizeof(image_words), 1};
    const unsigned long stages[][9] = {{2, 0, 0, 0, 0, 0, 0, (uintptr_t)&map, (uintptr_t)&reduce}};
    lock_state();
    state.credit_caller = pthread_self();
    state.watch_credit = 1;
    unlock_state();
    request->result = request->two_regions ?
        submit_scratch_batch(request->input, &request->output, 3, 1) :
        submit_test_pipeline(0, (unsigned long)request->input, &request->output, (uintptr_t)stages, 1, 1);
    lock_state();
    state.watch_credit = 0;
    state.credit_returned = 1;
    changed();
    unlock_state();
    return NULL;
}

static void scratch_contention_retries_after_retirement(void) {
    for (unsigned scenario = 0; scenario < 3; ++scenario) {
        const int lose = scenario == 1, two_regions = scenario == 2;
        reset();
        state.map_batch = state.selective_completion = 1;
        long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 1024);
        REQUIRE(arena > 0);
        long input = linea_gpu_arena_buffer_new((unsigned long)arena, 4);
        REQUIRE(input > 0);
        state.requirement_extra = two_regions ? batch_scratch_limit / 3 : batch_scratch_limit / 4 * 3;
        unsigned long output = 0;
        long first = submit_scratch_batch(input, &output, 2, 1);
        REQUIRE(first > 0 && output);
        const struct gpu_submission *prior = (const struct gpu_submission *)(uintptr_t)first;
        const unsigned first_fence = ID(prior->recording.fence);
        const unsigned long prior_charge = prior->batch->scratch[0]->allocated;
        struct scratch_request request = {.input = input, .two_regions = two_regions};
        pthread_t caller;
        REQUIRE(pthread_create(&caller, NULL, submit_contended_scratch, &request) == 0);
        struct timespec end = deadline();
        lock_state();
        while (!state.credit_parked && !state.credit_returned) wait_changed(&end);
        REQUIRE(state.credit_parked && !state.credit_returned && state.queue_submits == 1);
        unlock_state();

        struct gpu_device *device_state = (struct gpu_device *)(uintptr_t)d;
        linea_park_lock(&device_state->storage_changed);
        REQUIRE(device_state->batch_scratch_bytes == prior_charge);
        linea_park_unlock(&device_state->storage_changed);

        if (lose) device_mark_lost(device_state);
        else {
            lock_state();
            state.fence_allowed[first_fence] = 1;
            changed();
            unlock_state();
        }
        REQUIRE(pthread_join(caller, NULL) == 0);
        if (lose) REQUIRE(request.result == -EIO && !request.output);
        else REQUIRE(request.result > 0 && request.output);
        lock_state();
        state.fence_allowed[first_fence] = 1;
        if (!lose) {
            const struct gpu_submission *next = (const struct gpu_submission *)(uintptr_t)request.result;
            state.fence_allowed[ID(next->recording.fence)] = 1;
        }
        changed();
        unlock_state();
        (void)linea_gpu_wait((unsigned long)first);
        linea_gpu_submission_drop((unsigned long)first);
        if (!lose) {
            REQUIRE(linea_gpu_wait((unsigned long)request.result) == 0);
            linea_gpu_submission_drop((unsigned long)request.result);
        }
        linea_gpu_arena_drop((unsigned long)arena);
        linea_gpu_close((unsigned long)d);
        clean();
    }
}

static void scratch_admission_prevents_overtaking(void) {
    reset();
    state.map_batch = state.selective_completion = 1;
    const long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 1024);
    REQUIRE(arena > 0);
    const long input = linea_gpu_arena_buffer_new((unsigned long)arena, 4);
    REQUIRE(input > 0);
    state.requirement_extra = batch_scratch_limit / 4;
    unsigned long output = 0;
    const long first = submit_scratch_batch(input, &output, 3, 1);
    REQUIRE(first > 0 && output);
    const struct gpu_submission *prior = (const struct gpu_submission *)(uintptr_t)first;
    const unsigned fence = ID(prior->recording.fence);
    struct scratch_request requests[2] = {{.input = input, .two_regions = 1}, {.input = input}};
    pthread_t callers[2];
    for (unsigned i = 0; i < 2; ++i) {
        lock_state();
        state.credit_parked = state.credit_returned = 0;
        unlock_state();
        REQUIRE(pthread_create(&callers[i], NULL, submit_contended_scratch, &requests[i]) == 0);
        const struct timespec end = deadline();
        lock_state();
        while (!state.credit_parked && !state.credit_returned) wait_changed(&end);
        REQUIRE(state.credit_parked && !state.credit_returned && state.queue_submits == 1);
        unlock_state();
    }

    lock_state();
    state.fence_allowed[fence] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)first) == 0);
    linea_gpu_submission_drop((unsigned long)first);
    for (unsigned i = 0; i < 2; ++i) {
        REQUIRE(pthread_join(callers[i], NULL) == 0 && requests[i].result > 0);
        const struct gpu_submission *next = (const struct gpu_submission *)(uintptr_t)requests[i].result;
        lock_state();
        state.fence_allowed[ID(next->recording.fence)] = 1;
        changed();
        unlock_state();
        REQUIRE(linea_gpu_wait((unsigned long)requests[i].result) == 0);
        linea_gpu_submission_drop((unsigned long)requests[i].result);
    }
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

static void scratch_pool_evicts_before_rounded_refusal(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel reduce = {image_words, sizeof(image_words), 1};
    const unsigned long required[][9] = {{2, 0, 0, 0, 0, 0, 0, (uintptr_t)&map, (uintptr_t)&reduce}};
    reset();
    state.map_batch = state.selective_completion = 1;
    long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 1024);
    REQUIRE(arena > 0);
    long input = linea_gpu_arena_buffer_new((unsigned long)arena, 8);
    REQUIRE(input > 0);
    struct gpu_device *device_state = (struct gpu_device *)(uintptr_t)d;
    state.requirement_extra = batch_scratch_limit / 4 * 3;
    unsigned long output = 0;
    long first = submit_scratch_batch(input, &output, 2, 1);
    REQUIRE(first > 0);
    const struct gpu_submission *prior = (const struct gpu_submission *)(uintptr_t)first;
    const unsigned old = ID(prior->batch->scratch[0]->buffer);
    const unsigned long old_charge = prior->batch->scratch[0]->allocated;
    lock_state();
    state.fence_allowed[ID(prior->recording.fence)] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)first) == 0);
    linea_gpu_submission_drop((unsigned long)first);
    REQUIRE(device_state->batch_scratch_bytes == old_charge && state.objects[old].alive);

    state.requirement_extra = batch_scratch_limit / 2;
    long second = submit_scratch_batch(input, &output, 2, 2);
    REQUIRE(second > 0 && !state.objects[old].alive);
    const struct gpu_submission *next = (const struct gpu_submission *)(uintptr_t)second;
    REQUIRE(device_state->batch_scratch_bytes == next->batch->scratch[0]->allocated);
    const unsigned long cursor = ((struct gpu_arena *)(uintptr_t)arena)->current->cursor;
    output = ULONG_MAX;
    state.requirement_extra = batch_scratch_limit;
    REQUIRE(submit_test_pipeline(0, (unsigned long)input, &output, (uintptr_t)required, 1, 1) == -EAGAIN);
    REQUIRE(output == ULONG_MAX && ((struct gpu_arena *)(uintptr_t)arena)->current->cursor == cursor);
    lock_state();
    state.fence_allowed[ID(next->recording.fence)] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)second) == 0);
    linea_gpu_submission_drop((unsigned long)second);
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

static void scratch_pool_stops_recycling_on_device_loss(void) {
    reset();
    state.map_batch = state.selective_completion = 1;
    long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 4096);
    REQUIRE(arena > 0);
    long input = linea_gpu_arena_buffer_new((unsigned long)arena, 12);
    REQUIRE(input > 0);
    struct gpu_device *device_state = (struct gpu_device *)(uintptr_t)d;
    long jobs[3];
    unsigned fences[3], scratch[3];
    for (unsigned i = 0; i < 3; ++i) {
        unsigned long output = 0;
        jobs[i] = submit_scratch_batch(input, &output, 2, i + 1);
        REQUIRE(jobs[i] > 0 && output > 0);
        struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)jobs[i];
        fences[i] = ID(s->recording.fence);
        scratch[i] = ID(s->batch->scratch[0]->buffer);
        if (i == 0) {
            lock_state();
            state.fence_allowed[fences[0]] = 1;
            changed();
            unlock_state();
            REQUIRE(linea_gpu_wait((unsigned long)jobs[0]) == 0);
        }
    }
    REQUIRE(device_state->batch_scratch_bytes == 3 * state.requirement_round);
    lock_state();
    state.fence_results[fences[1]] = VK_ERROR_DEVICE_LOST;
    state.fence_allowed[fences[1]] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)jobs[1]) == -EIO);
    REQUIRE(!state.objects[scratch[1]].alive && state.objects[scratch[2]].pending);
    lock_state();
    state.fence_allowed[fences[2]] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)jobs[2]) == 0);
    REQUIRE(!state.objects[scratch[2]].alive && state.objects[scratch[0]].alive);
    REQUIRE(device_state->batch_scratch_bytes == state.requirement_round);
    unsigned long output = ULONG_MAX;
    REQUIRE(submit_scratch_batch(input, &output, 2, 1) == -EIO && output == ULONG_MAX);
    for (unsigned i = 0; i < 3; ++i) linea_gpu_submission_drop((unsigned long)jobs[i]);
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

static void scratch_pool_does_not_keep_device_alive(void) {
    reset();
    state.map_batch = 1;
    state.allow_completion = 0;
    long d = device(), input = buffer(d);
    unsigned long output = 0;
    long job = submit_scratch_batch(input, &output, 3, 1);
    REQUIRE(job > 0 && output > 0);
    struct gpu_submission *s = (struct gpu_submission *)(uintptr_t)job;
    linea_gpu_buffer_drop(output);
    owners(d, input, 0, 0);
    /* Leave the completion worker with the final submission reference. */
    submission_release(s);
    release_completion();
    clean();
}

static void scratch_refusal_preserves_tight_arena(void) {
    const struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel reduce = {image_words, sizeof(image_words), 1};
    const unsigned long required[][9] = {{2, 0, 0, 0, 0, 0, 0, (uintptr_t)&kernel, (uintptr_t)&reduce}};
    const unsigned long stages[][9] = {{0, (uintptr_t)&kernel}};
    reset();
    state.requirement_round = 64;
    long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 128);
    REQUIRE(arena > 0);
    long input = linea_gpu_arena_buffer_new((unsigned long)arena, sizeof(uint32_t));
    REQUIRE(input > 0);
    struct gpu_arena *owner = (struct gpu_arena *)(uintptr_t)arena;
    const unsigned long cursor = owner->current->cursor;
    unsigned long output = ULONG_MAX;
    state.requirement_extra = batch_scratch_limit;
    REQUIRE(submit_test_pipeline(0, (unsigned long)input, &output, (uintptr_t)required, 1, 1) == -EAGAIN);
    REQUIRE(output == ULONG_MAX && state.queue_submits == 0);
    REQUIRE(owner->current->cursor == cursor);
    state.requirement_extra = 0;

    long job = submit_test_pipeline(0, (unsigned long)input, &output, (uintptr_t)stages, 1, 1);
    REQUIRE(job > 0 && output != ULONG_MAX);
    REQUIRE(((struct gpu_buffer *)(uintptr_t)output)->arena == owner);
    REQUIRE(owner->current->cursor == cursor + 64);
    REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
    linea_gpu_submission_drop((unsigned long)job);
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

static void pipeline_keeps_longest_scratch_prefix(void) {
    const struct linea_gpu_kernel map = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel widen = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_I64 | LINEA_GPU_KERNEL_BINDING_WIDTHS | UINT64_C(0x0008040400000000)};
    const struct linea_gpu_kernel narrow = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_I64 | LINEA_GPU_KERNEL_BINDING_WIDTHS | UINT64_C(0x0004080800000000)};
    unsigned long stages[8][9] = {0};
    for (unsigned i = 0; i < 8; ++i) stages[i][1] = (uintptr_t)&map;
    stages[6][1] = (uintptr_t)&widen;
    stages[7][1] = (uintptr_t)&narrow;
    reset();
    state.int64 = VK_TRUE;
    state.map_batch = state.inspect_pipeline = 1;
    state.requirement_round = 1;
    const long d = device(), arena = linea_gpu_arena_new((unsigned long)d, 4096);
    REQUIRE(arena > 0);
    const long input = linea_gpu_arena_buffer_new((unsigned long)arena, sizeof(uint32_t));
    REQUIRE(input > 0);
    /* Two four-byte ranges fit once Vulkan's extra allocation charge is
     * included. The eighth stage would also make the widened value scratch. */
    state.requirement_extra = (batch_scratch_limit - 2 * sizeof(uint32_t)) / 2;
    const struct gpu_arena *owner = (const struct gpu_arena *)(uintptr_t)arena;
    const unsigned long cursor = owner->current->cursor;
    unsigned long prefix = 8, output = ULONG_MAX, bytes = ULONG_MAX;
    const long first = linea_gpu_pipeline_batch(0, (unsigned long)input, &output, &bytes,
        (uintptr_t)stages, &prefix, 1);
    REQUIRE(first > 0 && prefix == 7 && bytes == sizeof(uint64_t));
    REQUIRE(state.queue_submits == 1 && state.pipeline_dispatches == prefix);
    REQUIRE(cursor == sizeof(uint32_t) && owner->current->cursor == state.atom + sizeof(uint64_t));
    unsigned long rest = 1, answer = ULONG_MAX, answer_bytes = ULONG_MAX;
    const long tail = linea_gpu_pipeline_batch((unsigned long)first, output, &answer, &answer_bytes,
        (uintptr_t)&stages[prefix], &rest, 1);
    REQUIRE(tail > 0 && rest == 1 && answer_bytes == sizeof(uint32_t) && state.queue_submits == 2);
    REQUIRE(linea_gpu_wait((unsigned long)tail) == 0);
    linea_gpu_submission_drop((unsigned long)tail);
    linea_gpu_arena_drop((unsigned long)arena);
    linea_gpu_close((unsigned long)d);
    clean();
}

static void map_batch_rejection_preserves_predecessor(void) {
    const struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel reduce = {image_words, sizeof(image_words), 1};
    const unsigned long required[][9] = {{2, 0, 0, 0, 0, 0, 0, (uintptr_t)&kernel, (uintptr_t)&reduce}};
    const unsigned long stages[][9] = { {0, (uintptr_t)&kernel}, {0, (uintptr_t)&kernel}, {0, (uintptr_t)&kernel} };
    for (unsigned scenario = 0; scenario < 4; ++scenario) {
        reset();
        state.selective_completion = 1;
        long d = device(), input = buffer(d), middle = buffer(d);
        unsigned long output = ULONG_MAX;
        long first = linea_gpu_map((unsigned long)input, (unsigned long)middle, (uintptr_t)&kernel, 1);
        REQUIRE(first > 0);
        const unsigned first_fence = ID(((struct gpu_submission *)(uintptr_t)first)->recording.fence);
        state.map_batch = 1;
        state.requirement_extra = batch_scratch_limit;
        REQUIRE(submit_test_pipeline((unsigned long)first, (unsigned long)middle, &output,
            (uintptr_t)required, 1, 1) == -EAGAIN);
        REQUIRE(state.queue_submits == 1 && ((struct gpu_device *)(uintptr_t)d)->batch_scratch_bytes == 0);
        state.requirement_extra = 0;
        inject("AllocateMemory", 2);
        REQUIRE(submit_test_pipeline((unsigned long)first, (unsigned long)middle, &output,
            (uintptr_t)stages, 3, 1) == -ENOMEM);
        REQUIRE(((struct gpu_device *)(uintptr_t)d)->batch_scratch_bytes == 0);
        inject("QueueSubmit", 1);
        REQUIRE(submit_test_pipeline((unsigned long)first, (unsigned long)middle, &output,
            (uintptr_t)stages, 3, 1) == -ENOMEM);
        REQUIRE(state.queue_submits == 1 && ((struct gpu_device *)(uintptr_t)d)->batch_scratch_bytes == 0);
        REQUIRE(output == ULONG_MAX);
        state.fail_name = NULL;
        long batch = submit_test_pipeline((unsigned long)first, (unsigned long)middle, &output,
            (uintptr_t)stages, 3, 1);
        REQUIRE(batch > 0 && output != ULONG_MAX && state.queue_submits == 2 && state.thread_calls == 1);
        const unsigned batch_fence = ID(((struct gpu_submission *)(uintptr_t)batch)->recording.fence);
        unsigned long empty = 0;
        long tail = submit_test_pipeline((unsigned long)batch, output, &empty,
            (uintptr_t)stages, 3, 0);
        REQUIRE(tail > 0 && empty && state.queue_submits == 2 && state.thread_calls == 1);
        linea_gpu_buffer_drop(output);
        owners(d, input, middle, 0);
        pthread_t abandon;
        if (scenario == 3)
            REQUIRE(pthread_create(&abandon, NULL, drop_dependent_chain, (void *)(uintptr_t)tail) == 0);
        lock_state();
        REQUIRE(state.gpu_pending == 2);
        if (scenario == 1) state.fence_results[first_fence] = VK_ERROR_DEVICE_LOST;
        if (scenario == 2) state.fence_results[batch_fence] = VK_ERROR_DEVICE_LOST;
        state.fence_allowed[first_fence] = state.fence_allowed[batch_fence] = 1;
        changed();
        unlock_state();
        if (scenario == 3) REQUIRE(pthread_join(abandon, NULL) == 0);
        else {
            REQUIRE(linea_gpu_wait((unsigned long)tail) == (scenario ? -EIO : 0));
            linea_gpu_submission_drop((unsigned long)tail);
        }
        linea_gpu_buffer_drop((unsigned long)empty);
        clean();
    }
}

struct credit_append {
    long previous, input, output, result;
};

static void *append_at_capacity(void *context) {
    struct credit_append *append = context;
    const struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 0};
    lock_state();
    state.credit_caller = pthread_self();
    state.watch_credit = 1;
    unlock_state();
    append->result = append->previous ?
        linea_gpu_map_after((unsigned long)append->previous, (unsigned long)append->input,
            (unsigned long)append->output, (uintptr_t)&kernel, 1, 0, 0) :
        linea_gpu_map((unsigned long)append->input, (unsigned long)append->output, (uintptr_t)&kernel, 1);
    lock_state();
    state.watch_credit = 0;
    state.credit_returned = 1;
    changed();
    unlock_state();
    return NULL;
}

static pthread_t wait_for_blocked_append(struct credit_append *append, unsigned submitted) {
    lock_state();
    const unsigned allocations = state.cpu_calls;
    state.credit_parked = state.credit_returned = 0;
    unlock_state();
    pthread_t caller;
    REQUIRE(pthread_create(&caller, NULL, append_at_capacity, append) == 0);
    struct timespec end = deadline();
    lock_state();
    while (!state.credit_parked && !state.credit_returned) wait_changed(&end);
    REQUIRE(state.credit_parked && !state.credit_returned);
    REQUIRE(state.cpu_calls == allocations && state.queue_submits == submitted);
    unlock_state();
    REQUIRE(((struct gpu_buffer *)(uintptr_t)append->output)->in_flight == 0);
    return caller;
}

struct credit_request {
    struct gpu_device *device;
    struct gpu_submission *head;
    unsigned order;
};

static void *acquire_ordered_credit(void *context) {
    struct credit_request *request = context;
    if (!request->order) {
        lock_state();
        state.older_credit_caller = pthread_self();
        unlock_state();
    }
    const enum gpu_credit credit = submission_acquire_credit(request->device, request->head);
    REQUIRE(credit == shared_credit);
    lock_state();
    REQUIRE(state.admission_count < 2);
    state.admitted[state.admission_count++] = request->order;
    changed();
    unlock_state();
    submission_return_credit(request->device, request->head, credit);
    return NULL;
}

static void submission_credits_prevent_overtaking(void) {
    reset();
    const long handle = device();
    struct gpu_device *d = (struct gpu_device *)(uintptr_t)handle;
    struct gpu_submission heads[2] = {0};
    struct credit_request requests[2] = {{d, &heads[0], 0}, {d, &heads[1], 1}};
    d->submission_credits = d->shared_submission_credits = submission_credit_limit - independent_credit_reserve;
    state.admission_park = &d->credits_changed;
    state.delay_older_credit = 1;

    pthread_t callers[2];
    for (unsigned i = 0; i < 2; ++i) {
        REQUIRE(pthread_create(&callers[i], NULL, acquire_ordered_credit, &requests[i]) == 0);
        const struct timespec end = deadline();
        lock_state();
        while (state.admission_parks <= i) wait_changed(&end);
        unlock_state();
    }

    const enum gpu_credit reserve = submission_acquire_credit(d, NULL);
    REQUIRE(reserve == reserved_credit);
    submission_return_credit(d, NULL, shared_credit);
    const struct timespec end = deadline();
    lock_state();
    while (!state.older_credit_delayed || (state.admission_parks < 3 && state.admission_count == 0))
        wait_changed(&end);
    REQUIRE(state.admission_count == 0);
    state.delay_older_credit = 0;
    changed();
    unlock_state();
    for (unsigned i = 0; i < 2; ++i) REQUIRE(pthread_join(callers[i], NULL) == 0);
    REQUIRE(state.admission_count == 2 && state.admitted[0] == 0 && state.admitted[1] == 1);
    REQUIRE(!heads[0].chain_credits && !heads[1].chain_credits);
    submission_return_credit(d, NULL, reserve);
    d->submission_credits = d->shared_submission_credits = 0;
    linea_gpu_close((unsigned long)handle);
    clean();
}

static void dependent_recording_backpressure(void) {
    enum { held = 16 };
    const struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 0};
    for (unsigned lose = 0; lose < 2; ++lose) {
        reset();
        state.selective_completion = 1;
        long d = device(), original = buffer(d), input = original, job = 0;
        unsigned fences[held];
        for (unsigned i = 0; i < held; ++i) {
            long output = buffer(d);
            job = i ? linea_gpu_map_after((unsigned long)job, (unsigned long)input, (unsigned long)output,
                (uintptr_t)&kernel, 1, 0, 0) : linea_gpu_map((unsigned long)input, (unsigned long)output, (uintptr_t)&kernel, 1);
            REQUIRE(job > 0);
            fences[i] = ID(((struct gpu_submission *)(uintptr_t)job)->recording.fence);
            if (input != original) linea_gpu_buffer_drop((unsigned long)input);
            input = output;
        }
        struct credit_append append = { .previous = job, .input = input, .output = buffer(d) };
        pthread_t caller = wait_for_blocked_append(&append, held);
        struct timespec end = deadline();

        long out = buffer(d);
        long independent = linea_gpu_map((unsigned long)original, (unsigned long)out, (uintptr_t)&kernel, 1);
        REQUIRE(independent > 0);
        const unsigned fence = ID(((struct gpu_submission *)(uintptr_t)independent)->recording.fence);
        lock_state();
        REQUIRE(state.thread_calls == 2 && !state.credit_returned);
        if (lose) state.fence_results[fence] = VK_ERROR_DEVICE_LOST;
        state.fence_allowed[fence] = 1;
        changed();
        unlock_state();
        REQUIRE(linea_gpu_wait((unsigned long)independent) == (lose ? -EIO : 0));
        linea_gpu_submission_drop((unsigned long)independent);
        if (!lose) {
            lock_state();
            REQUIRE(!state.credit_returned);
            state.teardown_gate = 1;
            state.fence_allowed[fences[0]] = 1;
            changed();
            while (!state.teardown_entered) wait_changed(&end);
            REQUIRE(!state.credit_returned);
            state.allow_teardown = 1;
            changed();
            unlock_state();
        }
        REQUIRE(pthread_join(caller, NULL) == 0);
        REQUIRE(lose ? append.result == -EIO : append.result > 0);
        if (!lose) job = append.result;
        lock_state();
        if (!lose) state.fence_allowed[ID(((struct gpu_submission *)(uintptr_t)job)->recording.fence)] = 1;
        for (unsigned i = 0; i < held; ++i) state.fence_allowed[fences[i]] = 1;
        changed();
        unlock_state();
        REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
        linea_gpu_submission_drop((unsigned long)job);
        linea_gpu_buffer_drop((unsigned long)append.output);
        linea_gpu_buffer_drop((unsigned long)input);
        owners(d, original, out, 0);
        clean();
    }
}

static void device_recording_backpressure(void) {
    enum { chain_count = 4, shared = 56, total = 64 };
    const struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 0};
    reset();
    state.selective_completion = 1;
    long d = device(), original = buffer(d);
    long jobs[chain_count] = {0}, inputs[chain_count];
    unsigned fences[total + 2];
    for (unsigned i = 0; i < shared; ++i) {
        unsigned chain = i % chain_count;
        long output = buffer(d);
        if (jobs[chain]) {
            jobs[chain] = linea_gpu_map_after((unsigned long)jobs[chain], (unsigned long)inputs[chain], (unsigned long)output,
                (uintptr_t)&kernel, 1, 0, 0);
            linea_gpu_buffer_drop((unsigned long)inputs[chain]);
        } else jobs[chain] = linea_gpu_map((unsigned long)original, (unsigned long)output, (uintptr_t)&kernel, 1);
        REQUIRE(jobs[chain] > 0);
        fences[i] = ID(((struct gpu_submission *)(uintptr_t)jobs[chain])->recording.fence);
        inputs[chain] = output;
    }
    struct credit_append dependent = { .previous = jobs[0], .input = inputs[0], .output = buffer(d) };
    pthread_t caller = wait_for_blocked_append(&dependent, shared);
    long out = buffer(d);
    long independent = linea_gpu_map((unsigned long)original, (unsigned long)out, (uintptr_t)&kernel, 1);
    REQUIRE(independent > 0);
    const unsigned fence = ID(((struct gpu_submission *)(uintptr_t)independent)->recording.fence);
    lock_state();
    state.fence_allowed[fence] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)independent) == 0);
    linea_gpu_submission_drop((unsigned long)independent);
    linea_gpu_buffer_drop((unsigned long)out);
    lock_state();
    REQUIRE(!state.credit_returned);
    state.fence_allowed[fences[0]] = 1;
    changed();
    unlock_state();
    REQUIRE(pthread_join(caller, NULL) == 0 && dependent.result > 0);
    jobs[0] = dependent.result;
    fences[total] = ID(((struct gpu_submission *)(uintptr_t)jobs[0])->recording.fence);

    long reserved[total - shared], outputs[total - shared];
    for (unsigned i = 0; i < total - shared; ++i) {
        outputs[i] = buffer(d);
        reserved[i] = linea_gpu_map((unsigned long)original, (unsigned long)outputs[i], (uintptr_t)&kernel, 1);
        REQUIRE(reserved[i] > 0);
        fences[shared + i] = ID(((struct gpu_submission *)(uintptr_t)reserved[i])->recording.fence);
    }
    struct credit_append head = { .input = original, .output = buffer(d) };
    caller = wait_for_blocked_append(&head, total + 2);
    lock_state();
    state.fence_allowed[fences[shared]] = 1;
    changed();
    unlock_state();
    REQUIRE(pthread_join(caller, NULL) == 0 && head.result > 0);
    fences[total + 1] = ID(((struct gpu_submission *)(uintptr_t)head.result)->recording.fence);
    lock_state();
    for (unsigned i = 0; i < total + 2; ++i) state.fence_allowed[fences[i]] = 1;
    changed();
    unlock_state();
    linea_gpu_submission_drop((unsigned long)head.result);
    linea_gpu_buffer_drop((unsigned long)head.output);
    for (unsigned i = 0; i < total - shared; ++i) {
        linea_gpu_submission_drop((unsigned long)reserved[i]);
        linea_gpu_buffer_drop((unsigned long)outputs[i]);
    }
    for (unsigned chain = 0; chain < chain_count; ++chain) {
        linea_gpu_submission_drop((unsigned long)jobs[chain]);
        linea_gpu_buffer_drop((unsigned long)inputs[chain]);
    }
    owners(d, original, dependent.output, 0);
    clean();
}

static void long_dependent_chains(int report) {
    const struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 0};
    const unsigned lengths[] = {2, 16, 128, 1024};
    for (unsigned size = 0; size < sizeof(lengths) / sizeof(*lengths); ++size) {
        const unsigned count = lengths[size];
        const int running = count > submission_chain_limit;
        for (unsigned scenario = 0; scenario < 5; ++scenario) {
            reset();
            state.selective_completion = 1;
            long d = device();
            long arena = linea_gpu_arena_new((unsigned long)d, 512 * 1024);
            REQUIRE(arena > 0);
            long input = linea_gpu_arena_buffer_new((unsigned long)arena, 4);
            REQUIRE(input > 0);
            long job = 0;
            unsigned fences[1024];
            const uint64_t started = dependent_test_time();
            const unsigned submitted = scenario == 4 ? count - 1 : count;
            for (unsigned stage = 0; stage < count; ++stage) {
                long output = linea_gpu_buffer_sized_like((unsigned long)input, 4);
                REQUIRE(output > 0);
                if (scenario == 4 && stage == count - 1) {
                    inject("QueueSubmit", 1);
                    REQUIRE(linea_gpu_map_after((unsigned long)job, (unsigned long)input, (unsigned long)output,
                        (uintptr_t)&kernel, 1, 0, 0) == -ENOMEM);
                    break;
                }
                job = stage == 0 ? linea_gpu_map((unsigned long)input, (unsigned long)output,
                    (uintptr_t)&kernel, 1) : linea_gpu_map_after((unsigned long)job, (unsigned long)input,
                    (unsigned long)output, (uintptr_t)&kernel, 1, 0, 0);
                REQUIRE(job > 0);
                fences[stage] = ID(((struct gpu_submission *)(uintptr_t)job)->recording.fence);
                if (running && stage + 2 < submitted) {
                    lock_state();
                    state.fence_allowed[fences[stage]] = 1;
                    changed();
                    unlock_state();
                }
                linea_gpu_buffer_drop((unsigned long)input);
                input = output;
            }
            const uint64_t prepared = dependent_test_time();
            lock_state();
            REQUIRE(state.thread_calls == 1);
            REQUIRE(state.queue_submits == submitted);
            REQUIRE(state.gpu_pending > 0 && state.gpu_pending <= (int)submission_chain_limit);
            if (!running) REQUIRE(state.gpu_pending == (int)submitted);
            unsigned resources = state.live, allocations = state.cpu_live;
            unlock_state();

            /* An unrelated fence must remain waitable with the chain head held. */
            long other_input = buffer(d), other_output = buffer(d);
            long independent = linea_gpu_map((unsigned long)other_input, (unsigned long)other_output, (uintptr_t)&kernel, 1);
            REQUIRE(independent > 0);
            const unsigned other_fence = ID(((struct gpu_submission *)(uintptr_t)independent)->recording.fence);
            lock_state();
            REQUIRE(state.thread_calls == 2);
            state.fence_allowed[other_fence] = 1;
            changed();
            unlock_state();
            REQUIRE(linea_gpu_wait((unsigned long)independent) == 0);
            linea_gpu_submission_drop((unsigned long)independent);
            owners(d, other_input, other_output, 0);
            uint32_t contents = 0;
            REQUIRE(linea_gpu_buffer_read((unsigned long)input, &contents, sizeof(contents)) == -EBUSY);
            linea_gpu_buffer_drop((unsigned long)input);

            pthread_t abandon;
            if (scenario == 3)
                REQUIRE(pthread_create(&abandon, NULL, drop_dependent_chain, (void *)(uintptr_t)job) == 0);
            lock_state();
            if (scenario == 1 || scenario == 2) {
                const unsigned lost = scenario == 2 ? submitted - 1 : (running ? submitted - 2 : 0);
                state.fence_results[fences[lost]] = VK_ERROR_DEVICE_LOST;
            }
            for (unsigned stage = 0; stage < submitted; ++stage) state.fence_allowed[fences[stage]] = 1;
            changed();
            unlock_state();
            if (scenario == 3) {
                linea_gpu_arena_drop((unsigned long)arena);
                REQUIRE(pthread_join(abandon, NULL) == 0);
            } else {
                long expected = scenario == 1 || scenario == 2 ? -EIO : 0;
                REQUIRE(linea_gpu_wait((unsigned long)job) == expected);
                REQUIRE(linea_gpu_arena_reset((unsigned long)arena) == expected);
                linea_gpu_arena_drop((unsigned long)arena);
                linea_gpu_submission_drop((unsigned long)job);
            }
            clean();
            if (report && scenario == 0)
                printf("Dependent stages %u: 1 chain worker, %u live Vulkan objects, %u live host allocations after enqueue, %.3f ms enqueue, %.3f ms settlement\n",
                    count, resources, allocations, (double)(prepared - started) / 1e6,
                    (double)(dependent_test_time() - prepared) / 1e6);
        }
    }
}

enum dependent_join_kind { dependent_zip_join, dependent_matmul_join, dependent_batched_matmul_join, dependent_outer_join };

static long submit_binary_join(enum dependent_join_kind kind, unsigned long a, unsigned long b,
                               unsigned long left, unsigned long right, unsigned long output,
                               unsigned long kernel) {
    switch (kind) {
        case dependent_zip_join: return linea_gpu_zip_join(a, b, left, right, output, kernel, 1);
        case dependent_matmul_join: return linea_gpu_matmul_join(a, b, left, right, output, kernel, 1, 1, 1);
        case dependent_batched_matmul_join: return linea_gpu_batched_matmul_join(a, b, left, right, output, kernel, 2, 1, 1, 1);
        case dependent_outer_join: return linea_gpu_outer_join(a, b, left, right, output, kernel, 1, 1);
    }
    abort();
}

static void dependent_binary_join(enum dependent_join_kind kind) {
    const struct linea_gpu_kernel unary = {image_words, sizeof(image_words), 0};
    const int matrix = kind == dependent_matmul_join || kind == dependent_batched_matmul_join;
    const struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), matrix ? 2u : 1u};
    const unsigned long count = kind == dependent_batched_matmul_join ? 2 : 1;
    for (unsigned scenario = 0; scenario < 3; ++scenario) {
        reset();
        state.selective_completion = 1;
        const unsigned long d = (unsigned long)device();
        const unsigned long input = (unsigned long)buffer((long)d);
        const unsigned long left = (unsigned long)buffer((long)d);
        const unsigned long right = (unsigned long)buffer((long)d);
        const unsigned long output = (unsigned long)buffer((long)d);
        const long a = linea_gpu_map(input, left, (uintptr_t)&unary, count);
        const long b = linea_gpu_map(input, right, (uintptr_t)&unary, count);
        REQUIRE(a > 0 && b > 0);
        const unsigned left_fence = ID(((struct gpu_submission *)(uintptr_t)a)->recording.fence);
        const unsigned right_fence = ID(((struct gpu_submission *)(uintptr_t)b)->recording.fence);
        REQUIRE(submit_binary_join(kind, (unsigned long)a, (unsigned long)b, left, input, output,
            (uintptr_t)&kernel) == -EINVAL);
        REQUIRE(submit_binary_join(kind, (unsigned long)a, (unsigned long)a, left, left, output,
            (uintptr_t)&kernel) == -EINVAL);
        if (scenario == 2) inject("QueueSubmit", 1);
        const long joined = submit_binary_join(kind, (unsigned long)a, (unsigned long)b, left, right, output,
            (uintptr_t)&kernel);
        REQUIRE(scenario == 2 ? joined == -ENOMEM : joined > 0);
        const unsigned fence = joined > 0 ? ID(((struct gpu_submission *)(uintptr_t)joined)->recording.fence) : 0;
        lock_state();
        REQUIRE(state.thread_calls == 2 && state.queue_submits == (fence ? 3u : 2u));
        state.fence_allowed[left_fence] = 1;
        if (fence) state.fence_allowed[fence] = 1;
        changed();
        if (fence) {
            struct timespec until = deadline();
            while (!state.objects[fence].signaled) wait_changed(&until);
        }
        unlock_state();
        if (fence) {
            uint32_t word;
            REQUIRE(linea_gpu_buffer_read(output, &word, sizeof(word)) == -EBUSY);
        }
        lock_state();
        if (scenario == 1) state.fence_results[right_fence] = VK_ERROR_DEVICE_LOST;
        state.fence_allowed[right_fence] = 1;
        changed();
        unlock_state();
        if (fence) {
            REQUIRE(linea_gpu_wait((unsigned long)joined) == (scenario == 1 ? -EIO : 0));
            linea_gpu_submission_drop((unsigned long)joined);
        } else {
            REQUIRE(linea_gpu_wait((unsigned long)a) == 0 && linea_gpu_wait((unsigned long)b) == 0);
            linea_gpu_submission_drop((unsigned long)a);
            linea_gpu_submission_drop((unsigned long)b);
        }
        linea_gpu_buffer_drop(output);
        owners((long)d, (long)input, (long)left, (long)right);
        clean();
    }
}

static void empty_batched_join_reports_predecessor_failure(void) {
    const struct linea_gpu_kernel unary = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel matrix = {image_words, sizeof(image_words), 2};
    reset();
    state.selective_completion = 1;
    const unsigned long d = (unsigned long)device();
    const unsigned long input = (unsigned long)buffer((long)d);
    const unsigned long left = (unsigned long)buffer((long)d);
    const unsigned long right = (unsigned long)buffer((long)d);
    const unsigned long output = (unsigned long)buffer((long)d);
    const long a = linea_gpu_map(input, left, (uintptr_t)&unary, 2);
    const long b = linea_gpu_map(input, right, (uintptr_t)&unary, 2);
    REQUIRE(a > 0 && b > 0);
    const unsigned left_fence = ID(((struct gpu_submission *)(uintptr_t)a)->recording.fence);
    const unsigned right_fence = ID(((struct gpu_submission *)(uintptr_t)b)->recording.fence);
    submission_retain((struct gpu_submission *)(uintptr_t)a);
    const long joined = linea_gpu_batched_matmul_join((unsigned long)a, (unsigned long)b, left, right,
        output, (uintptr_t)&matrix, 2, 1, 1, 0);
    REQUIRE(joined > 0);
    const struct gpu_submission *join = (struct gpu_submission *)(uintptr_t)joined;
    REQUIRE(!join->recording.fence && join->right_predecessor == (struct gpu_submission *)(uintptr_t)b);
    uint32_t word;
    REQUIRE(linea_gpu_buffer_read(output, &word, sizeof(word)) == -EBUSY);
    lock_state();
    REQUIRE(state.queue_submits == 2);
    state.fence_allowed[left_fence] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)a) == 0);
    linea_gpu_submission_drop((unsigned long)a);
    REQUIRE(linea_gpu_buffer_read(output, &word, sizeof(word)) == -EBUSY);
    lock_state();
    state.fence_results[right_fence] = VK_ERROR_DEVICE_LOST;
    state.fence_allowed[right_fence] = 1;
    changed();
    unlock_state();
    REQUIRE(linea_gpu_wait((unsigned long)joined) == -EIO);
    linea_gpu_submission_drop((unsigned long)joined);
    linea_gpu_buffer_drop(output);
    owners((long)d, (long)input, (long)left, (long)right);
    clean();
}

static void dependent_zip(void) {
    const struct linea_gpu_kernel unary = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel binary = {image_words, sizeof(image_words),
        LINEA_GPU_KERNEL_I64 | LINEA_GPU_KERNEL_BINDING_WIDTHS | LINEA_GPU_KERNEL_ZIP_WORDS |
        UINT64_C(0x0008080400000000)};
    for (unsigned scenario = 0; scenario < 3; ++scenario) {
        reset();
        state.int64 = VK_TRUE;
        state.selective_completion = 1;
        long d = device();
        long input = linea_gpu_buffer_new((unsigned long)d, 8);
        long middle = linea_gpu_buffer_new((unsigned long)d, 8);
        long right = linea_gpu_buffer_new((unsigned long)d, 16);
        long output = linea_gpu_buffer_new((unsigned long)d, 16);
        REQUIRE(input > 0 && middle > 0 && right > 0 && output > 0);
        long prior = linea_gpu_map((unsigned long)input, (unsigned long)middle, (uintptr_t)&unary, 2);
        REQUIRE(prior > 0);
        unsigned before = ID(((struct gpu_submission *)(uintptr_t)prior)->recording.fence);

        REQUIRE(linea_gpu_zip_after((unsigned long)prior, (unsigned long)middle, (unsigned long)input,
            (unsigned long)output, (uintptr_t)&binary, 2) == -EINVAL);
        REQUIRE(linea_gpu_zip_after((unsigned long)prior, (unsigned long)middle, (unsigned long)right,
            (unsigned long)input, (uintptr_t)&binary, 2) == -EINVAL);
        REQUIRE(linea_gpu_zip_after((unsigned long)prior, (unsigned long)input, (unsigned long)right,
            (unsigned long)output, (uintptr_t)&binary, 2) == -EINVAL);
        if (scenario == 2) inject("QueueSubmit", 1);
        long zipped = linea_gpu_zip_after((unsigned long)prior, (unsigned long)middle,
            (unsigned long)right, (unsigned long)output, (uintptr_t)&binary, 2);

        unsigned after = 0;
        if (scenario == 2) REQUIRE(zipped == -ENOMEM);
        else {
            REQUIRE(zipped > 0);
            after = ID(((struct gpu_submission *)(uintptr_t)zipped)->recording.fence);
            uint32_t word = 0;
            REQUIRE(linea_gpu_buffer_read((unsigned long)right, &word, sizeof(word)) == -EBUSY);
        }
        linea_gpu_buffer_drop((unsigned long)right);
        lock_state();
        REQUIRE(state.thread_calls == 1);
        REQUIRE(state.queue_submits == (after ? 2u : 1u));
        if (after) state.fence_allowed[after] = 1;
        if (scenario == 1) state.fence_results[before] = VK_ERROR_DEVICE_LOST;
        state.fence_allowed[before] = 1;
        changed();
        unlock_state();

        const unsigned long final = (unsigned long)(after ? zipped : prior);
        REQUIRE(linea_gpu_wait(final) == (scenario == 1 ? -EIO : 0));
        linea_gpu_submission_drop(final);
        linea_gpu_buffer_drop((unsigned long)output);
        owners(d, input, middle, 0);
        clean();
    }
}

static void dependent_matrix_reduction(void) {
    const struct linea_gpu_kernel unary = {image_words, sizeof(image_words), 0};
    const struct linea_gpu_kernel reduction = {image_words, sizeof(image_words), 1};
    const struct linea_gpu_kernel matrix = {image_words, sizeof(image_words), 2};
    for (unsigned scenario = 0; scenario < 4; ++scenario) {
        reset();
        state.selective_completion = 1;
        long d = device(), input = buffer(d), middle = buffer(d), right = buffer(d);
        long product = buffer(d), scalar = buffer(d);
        long map = linea_gpu_map((unsigned long)input, (unsigned long)middle, (uintptr_t)&unary, 1);
        REQUIRE(map > 0);
        unsigned map_fence = ID(((struct gpu_submission *)(uintptr_t)map)->recording.fence);
        REQUIRE(linea_gpu_matmul_after((unsigned long)map, (unsigned long)input, (unsigned long)right,
            (unsigned long)product, (uintptr_t)&matrix, 1, 1, 1) == -EINVAL);
        if (scenario == 2) inject("QueueSubmit", 1);
        long multiplied = linea_gpu_matmul_after((unsigned long)map, (unsigned long)middle,
            (unsigned long)right, (unsigned long)product, (uintptr_t)&matrix, 1, 1, 1);
        long last = map;
        unsigned product_fence = 0, scalar_fence = 0;
        if (scenario == 2) REQUIRE(multiplied == -ENOMEM);
        else {
            REQUIRE(multiplied > 0);
            last = multiplied;
            product_fence = ID(((struct gpu_submission *)(uintptr_t)multiplied)->recording.fence);
            REQUIRE(linea_gpu_reduce_after((unsigned long)multiplied, (unsigned long)middle,
                (unsigned long)scalar, (uintptr_t)&reduction, 1, 0) == -EINVAL);
            if (scenario == 3) inject("QueueSubmit", 1);
            long reduced = linea_gpu_reduce_after((unsigned long)multiplied, (unsigned long)product,
                (unsigned long)scalar, (uintptr_t)&reduction, 1, 0);
            if (scenario == 3) REQUIRE(reduced == -ENOMEM);
            else {
                REQUIRE(reduced > 0);
                last = reduced;
                scalar_fence = ID(((struct gpu_submission *)(uintptr_t)reduced)->recording.fence);
            }
        }
        lock_state();
        REQUIRE(state.thread_calls == 1);
        REQUIRE(state.queue_submits == 1u + (product_fence ? 1u : 0u) + (scalar_fence ? 1u : 0u));
        if (scalar_fence) state.fence_allowed[scalar_fence] = 1;
        if (product_fence) state.fence_allowed[product_fence] = 1;
        if (scenario == 1) state.fence_results[map_fence] = VK_ERROR_DEVICE_LOST;
        state.fence_allowed[map_fence] = 1;
        changed();
        unlock_state();

        REQUIRE(linea_gpu_wait((unsigned long)last) == (scenario == 1 ? -EIO : 0));
        linea_gpu_submission_drop((unsigned long)last);
        linea_gpu_buffer_drop((unsigned long)right);
        linea_gpu_buffer_drop((unsigned long)scalar);
        owners(d, input, middle, product);
        clean();
    }
}

static void dependent_submission_empty_and_refused(void) {
    const struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 0};
    for (unsigned kind = 0; kind < 3; ++kind) {
        reset();
        const int empty = kind == 2;
        const unsigned long bytes = empty ? 0u : sizeof(uint32_t);
        const unsigned long count = empty ? 0u : 1u;
        long d = device();
        long input = linea_gpu_buffer_new((unsigned long)d, bytes);
        long middle = linea_gpu_buffer_new((unsigned long)d, bytes);
        long output = linea_gpu_buffer_new((unsigned long)d, bytes);
        REQUIRE(input > 0 && middle > 0 && output > 0);
        long first = linea_gpu_map((unsigned long)input, (unsigned long)middle, (uintptr_t)&kernel, count);
        REQUIRE(first > 0 && linea_gpu_wait((unsigned long)first) == 0);
        if (kind == 0) {
            inject("QueueSubmit", 1);
            REQUIRE(linea_gpu_map_after((unsigned long)first, (unsigned long)middle, (unsigned long)output,
                (uintptr_t)&kernel, count, 0, 0) == -ENOMEM);
            REQUIRE(linea_gpu_wait((unsigned long)first) == 0);
            linea_gpu_submission_drop((unsigned long)first);
        } else if (kind == 1) {
            uint32_t replacement = 0;
            REQUIRE(linea_gpu_buffer_write((unsigned long)middle, &replacement, sizeof(replacement)) == 0);
            REQUIRE(linea_gpu_map_after((unsigned long)first, (unsigned long)middle, (unsigned long)output,
                (uintptr_t)&kernel, count, 0, 0) == -EINVAL);
            linea_gpu_submission_drop((unsigned long)first);
        } else {
            long second = linea_gpu_map_after((unsigned long)first, (unsigned long)middle, (unsigned long)output,
                (uintptr_t)&kernel, count, 0, 0);
            REQUIRE(second > 0 && linea_gpu_wait((unsigned long)second) == 0 && !state.queue_submits);
            linea_gpu_submission_drop((unsigned long)second);
        }
        owners(d, input, middle, output);
        clean();
    }
}

static void host_transfer_device_loss(void) {
    for (int write = 0; write <= 1; ++write) {
        reset();
        state.allow_completion = 0;
        long d = device(), input = buffer(d), output = buffer(d), independent = buffer(d);
        struct gpu_device *dev = (struct gpu_device *)(uintptr_t)d;
        long job = linea_gpu_submit((unsigned long)input, (unsigned long)output,
            image_words, sizeof(image_words), 1);
        REQUIRE(job > 0);
        wait_started();

        lock_state();
        state.monitor_host = 1;
        state.host_reference_lock = &dev->references_lock;
        inject(write ? "FlushMappedMemoryRanges" : "InvalidateMappedMemoryRanges", 1);
        state.fail_result = VK_ERROR_DEVICE_LOST;
        unlock_state();
        struct host_work work = { .buffer = independent, .write = write, .word = UINT32_C(0xdecafbad) };
        pthread_t transfer;
        REQUIRE(pthread_create(&transfer, NULL, host_worker, &work) == 0);
        struct timespec end = deadline();
        lock_state();
        while (!state.host_active) wait_changed(&end);
        REQUIRE(state.host_guarded);

        /* Allow the unrelated successful fence to retire while the transfer
         * holds the lock that protects the idle worker and recording slots. */
        state.allow_completion = 1;
        changed();
        while (state.gpu_pending) wait_changed(&end);
        state.allow_host = 1;
        changed();
        unlock_state();
        REQUIRE(pthread_join(transfer, NULL) == 0);
        REQUIRE(work.result == -EIO && work.word == UINT32_C(0xdecafbad));
        REQUIRE(linea_gpu_wait((unsigned long)job) == 0);
        REQUIRE(pthread_mutex_lock(&dev->references_lock) == 0);
        REQUIRE(atomic_load(&dev->terminal) && !dev->idle_worker && !dev->idle_recordings[0].fence);
        REQUIRE(pthread_mutex_unlock(&dev->references_lock) == 0);
        REQUIRE(linea_gpu_buffer_new((unsigned long)d, 64) == -EIO);
        REQUIRE(linea_gpu_submit((unsigned long)input, (unsigned long)output,
            image_words, sizeof(image_words), 1) == -EIO);
        owners(d, input, output, independent);
        linea_gpu_submission_drop((unsigned long)job);
        clean();
    }
}

static void evict_in_flight_pipeline(void) {
    reset();
    state.allow_completion = 0;
    long d = device(), a = buffer(d), b = buffer(d);
    unsigned long jobs[pipeline_cache_slots + 1];
    uint32_t words[5];
    memcpy(words, image_words, sizeof(words));
    for (unsigned i = 0; i <= pipeline_cache_slots; ++i) {
        ++words[3];
        long job = linea_gpu_submit((unsigned long)a, (unsigned long)b, words, sizeof(words), 1);
        REQUIRE(job > 0);
        jobs[i] = (unsigned long)job;
    }
    owners(d, a, b, 0);
    release_completion();
    for (unsigned i = 0; i <= pipeline_cache_slots; ++i) {
        REQUIRE(linea_gpu_wait(jobs[i]) == 0);
        linea_gpu_submission_drop(jobs[i]);
    }
    clean();
}
/* Each argument occurrence owns a pin, including repeated read inputs. */
static void arena_alias_pins(void) {
    reset(); state.allow_completion = 0;
    long d = device(), owner = linea_gpu_arena_new((unsigned long)d, 256); REQUIRE(owner > 0);
    long input = linea_gpu_arena_buffer_new((unsigned long)owner, 4);
    long output = linea_gpu_buffer_sized_like((unsigned long)input, 4); REQUIRE(input > 0 && output > 0);
    struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 1};
    long handle = linea_gpu_zip((unsigned long)input, (unsigned long)input, (unsigned long)output,
        (unsigned long)(uintptr_t)&kernel, 1); REQUIRE(handle > 0); wait_started();
    struct gpu_arena *arena = (struct gpu_arena *)(uintptr_t)owner;
    struct gpu_buffer *a = (struct gpu_buffer *)(uintptr_t)input, *b = (struct gpu_buffer *)(uintptr_t)output;
    struct gpu_device *dev = arena->device;
    linea_park_lock(&dev->storage_changed);
    REQUIRE(pthread_mutex_lock(&dev->references_lock) == 0);
    REQUIRE(a->in_flight == 2 && b->in_flight == 1 && arena->pending == 3);
    REQUIRE(pthread_mutex_unlock(&dev->references_lock) == 0);
    linea_park_unlock(&dev->storage_changed);
    release_completion(); REQUIRE(linea_gpu_wait((unsigned long)handle) == 0);
    linea_park_lock(&dev->storage_changed);
    REQUIRE(!a->in_flight && !b->in_flight && !arena->pending);
    struct gpu_submission *job = (struct gpu_submission *)(uintptr_t)handle;
    REQUIRE(!job->input && !job->right && !job->output);
    linea_park_unlock(&dev->storage_changed);
    REQUIRE(linea_gpu_arena_reset((unsigned long)owner) == 0);
    REQUIRE(linea_gpu_arena_buffer_new((unsigned long)owner, 4) > 0);
    linea_gpu_arena_drop((unsigned long)owner); linea_gpu_close((unsigned long)d);
    linea_gpu_submission_drop((unsigned long)handle); clean();
}
/* Complete the cross-arena job first while a second job still owns three
 * occurrences in the other arena. Run both physical arena orderings. */
static void arena_independent_completion(void) {
    for (unsigned first = 0; first < 2; ++first) {
        reset();
        long d = device(), owners_[2], inputs[2], outputs[2];
        for (unsigned i = 0; i < 2; ++i) {
            owners_[i] = linea_gpu_arena_new((unsigned long)d, 256); REQUIRE(owners_[i] > 0);
            inputs[i] = linea_gpu_arena_buffer_new((unsigned long)owners_[i], 4);
            outputs[i] = linea_gpu_buffer_sized_like((unsigned long)inputs[i], 4);
            REQUIRE(inputs[i] > 0 && outputs[i] > 0);
        }
        struct linea_gpu_kernel kernel = {image_words, sizeof(image_words), 1};
        long warm = linea_gpu_zip((unsigned long)inputs[first], (unsigned long)inputs[first],
            (unsigned long)outputs[first], (unsigned long)(uintptr_t)&kernel, 1);
        REQUIRE(warm > 0 && linea_gpu_wait((unsigned long)warm) == 0);
        linea_gpu_submission_drop((unsigned long)warm);
        lock_state(); state.selective_completion = 1; unlock_state();
        /* The arenas, not the original public handle, must retain the device. */
        linea_gpu_close((unsigned long)d);
        unsigned held = 1 - first;
        long cross = linea_gpu_zip((unsigned long)inputs[first], (unsigned long)inputs[held],
            (unsigned long)outputs[first], (unsigned long)(uintptr_t)&kernel, 1);
        long other = linea_gpu_zip((unsigned long)inputs[held], (unsigned long)inputs[held],
            (unsigned long)outputs[held], (unsigned long)(uintptr_t)&kernel, 1);
        REQUIRE(cross > 0 && other > 0);
        struct gpu_submission *jobs[2] = {(struct gpu_submission *)(uintptr_t)cross, (struct gpu_submission *)(uintptr_t)other};
        unsigned fences[2] = {ID(jobs[0]->recording.fence), ID(jobs[1]->recording.fence)};
        struct timespec end = deadline(); lock_state();
        REQUIRE(fences[0] != fences[1] && state.thread_calls == 2);
        while (!state.fence_entered[fences[0]] || !state.fence_entered[fences[1]]) wait_changed(&end);
        state.fence_allowed[fences[0]] = 1; changed(); unlock_state();
        REQUIRE(linea_gpu_wait((unsigned long)cross) == 0);
        struct gpu_arena *done = (struct gpu_arena *)(uintptr_t)owners_[first];
        struct gpu_arena *pending = (struct gpu_arena *)(uintptr_t)owners_[held];
        struct gpu_buffer *input = (struct gpu_buffer *)(uintptr_t)inputs[held];
        struct gpu_buffer *output = (struct gpu_buffer *)(uintptr_t)outputs[held];
        struct gpu_device *dev = pending->device;
        linea_park_lock(&dev->storage_changed);
        REQUIRE(pthread_mutex_lock(&dev->references_lock) == 0);
        REQUIRE(!done->pending && pending->pending == 3 && input->in_flight == 2 && output->in_flight == 1);
        REQUIRE(!jobs[0]->input && !jobs[0]->right && !jobs[0]->output);
        REQUIRE(jobs[1]->input == input && jobs[1]->right == input && jobs[1]->output == output);
        REQUIRE(pthread_mutex_unlock(&dev->references_lock) == 0);
        linea_park_unlock(&dev->storage_changed);
        REQUIRE(linea_gpu_arena_reset((unsigned long)owners_[first]) == 0);
        REQUIRE(linea_gpu_arena_buffer_new((unsigned long)owners_[first], 4) > 0);
        linea_gpu_arena_drop((unsigned long)owners_[first]);
        lock_state(); REQUIRE(state.objects[fences[1]].pending && state.gpu_pending == 1);
        state.fence_allowed[fences[1]] = 1; changed(); unlock_state();
        REQUIRE(linea_gpu_wait((unsigned long)other) == 0);
        REQUIRE(linea_gpu_arena_reset((unsigned long)owners_[held]) == 0);
        linea_gpu_arena_drop((unsigned long)owners_[held]);
        linea_gpu_submission_drop((unsigned long)cross); linea_gpu_submission_drop((unsigned long)other); clean();
    }
}

static void *watchdog(void *unused) {
    (void)unused; struct timespec end = deadline(); end.tv_sec += 20;
    REQUIRE(pthread_mutex_lock(&watchdog_lock) == 0);
    while (!watchdog_finished) {
        int result = pthread_cond_timedwait(&watchdog_changed, &watchdog_lock, &end);
        if (result == ETIMEDOUT) { fprintf(stderr, "GPU fault: watchdog detected a stuck constructor, completion or carrier\n"); _Exit(1); }
        REQUIRE(result == 0);
    }
    REQUIRE(pthread_mutex_unlock(&watchdog_lock) == 0); return NULL;
}
static void release_body(unsigned long at, unsigned long len) { REQUIRE(!at && !len); }
static void gpu_task(unsigned long endpoint, unsigned long at, unsigned long len) {
    REQUIRE(!len && linea_io_current() == expected_loop);
    lock_state(); state.about_wait = 1; state.gpu_carrier = pthread_self(); changed(); unlock_state();
    REQUIRE(linea_gpu_wait(at) == 0);
    lock_state(); REQUIRE(state.cpu_progress); state.gpu_done = 1; changed(); unlock_state();
    linea_chan_close(endpoint);
}
static void cpu_task(unsigned long endpoint, unsigned long at, unsigned long len) {
    REQUIRE(!at && !len && linea_io_current() == expected_loop);
    lock_state(); REQUIRE(state.about_wait && state.wait_entered && !state.allow_completion);
    state.cpu_carrier = pthread_self(); REQUIRE(pthread_equal(state.cpu_carrier, state.gpu_carrier));
    state.cpu_progress = 1; state.allow_completion = 1; changed(); unlock_state(); linea_chan_close(endpoint);
}
static void single_carrier(void) {
    reset(); state.allow_completion = 0; long d = device(), a = buffer(d), c = buffer(d);
    long job = linea_gpu_submit((unsigned long)a, (unsigned long)c, image_words, sizeof(image_words), 1); REQUIRE(job > 0); wait_started();
    long loop = linea_loop_open(1); REQUIRE(loop > 0); expected_loop = (unsigned long)loop;
    long waiting = linea_task_prepare_on(256 * 1024, expected_loop); REQUIRE(waiting > 0);
    unsigned long gpu_handle = linea_task_start((unsigned long)waiting, gpu_task, release_body, (unsigned long)job, 0, 0);
    struct timespec end = deadline(); lock_state(); while (!state.about_wait) wait_changed(&end); unlock_state();
    long runnable = linea_task_prepare_on(256 * 1024, expected_loop); REQUIRE(runnable > 0);
    unsigned long cpu_handle = linea_task_start((unsigned long)runnable, cpu_task, release_body, 0, 0, 0);
    /* A carrier blocked in GPU wait would prevent the CPU task from opening
     * the only completion gate. Main and the fake worker both have deadlines. */
    end = deadline(); lock_state(); while (!state.cpu_progress || !state.gpu_done) wait_changed(&end); unlock_state();
    linea_chan_close(cpu_handle); linea_chan_close(gpu_handle); linea_gpu_submission_drop((unsigned long)job); owners(d, a, c, 0); clean();
}
struct arena_teardown_work {
    unsigned long arena, other, job;
    struct gpu_buffer *views, *block, *first, *second;
    unsigned long cursor, committed, pending, first_pins, second_pins;
    int drop;
};
static void reset_task(unsigned long endpoint, unsigned long at, unsigned long len) {
    REQUIRE(!len); struct arena_teardown_work *work = (struct arena_teardown_work *)(uintptr_t)at;
    struct gpu_device *d = ((struct gpu_arena *)(uintptr_t)work->arena)->device;
    lock_state(); state.reset_entered = 1; state.gpu_carrier = pthread_self(); changed(); unlock_state();
    if (work->drop) linea_gpu_arena_drop(work->arena);
    else {
        REQUIRE(linea_gpu_arena_reset(work->arena) == 0);
        struct gpu_arena *a = (struct gpu_arena *)(uintptr_t)work->arena;
        REQUIRE(!a->views && !a->pending && !a->draining && a->blocks->cursor == 0);
    }
    /* Pending pins must be detached before reset/drop can return, even if the
     * completion worker has not yet published the public job's done flag. */
    linea_park_lock(&d->storage_changed);
    struct gpu_submission *job = (struct gpu_submission *)(uintptr_t)work->job;
    REQUIRE(!job->input && !job->output && !job->right);
    linea_park_unlock(&d->storage_changed);
    lock_state(); state.reset_done = 1; changed(); unlock_state(); linea_chan_close(endpoint);
}
static void teardown_task(unsigned long endpoint, unsigned long at, unsigned long len) {
    REQUIRE(!len); struct arena_teardown_work *work = (struct arena_teardown_work *)(uintptr_t)at;
    lock_state(); REQUIRE(state.reset_entered && !state.reset_done);
    REQUIRE(pthread_equal(state.gpu_carrier, pthread_self())); unlock_state();
    struct gpu_arena *a = (struct gpu_arena *)(uintptr_t)work->arena;
    struct gpu_device *d = a->device;
    linea_park_lock(&d->storage_changed);
    REQUIRE(a->draining && a->pending == work->pending && a->pending > 0);
    REQUIRE(a->views == work->views && a->blocks == work->block && a->current == work->block);
    REQUIRE(a->committed == work->committed && a->blocks->cursor == work->cursor);
    if (pthread_mutex_lock(&d->references_lock) != 0) abort();
    REQUIRE(work->first->in_flight == work->first_pins && work->second->in_flight == work->second_pins);
    if (pthread_mutex_unlock(&d->references_lock) != 0) abort();
    linea_park_unlock(&d->storage_changed);
    /* The arena is still alive while draining: same-domain work is refused,
     * while an independent arena on this device can allocate on this carrier. */
    REQUIRE(linea_gpu_arena_buffer_new(work->arena, 4) == -EBUSY);
    REQUIRE(linea_gpu_submit((unsigned long)(uintptr_t)work->first, (unsigned long)(uintptr_t)work->second,
        image_words, sizeof(image_words), 1) == -EBUSY);
    REQUIRE(linea_gpu_arena_buffer_new(work->other, 4) > 0);
    lock_state(); state.allow_teardown = 1; changed(); unlock_state(); linea_chan_close(endpoint);
}
static void arena_teardown(void) {
    for (unsigned drop = 0; drop < 2; ++drop) {
        reset(); state.selective_completion = 1; long d = device();
        long arena = linea_gpu_arena_new((unsigned long)d, 256); REQUIRE(arena > 0);
        long other = linea_gpu_arena_new((unsigned long)d, 256); REQUIRE(other > 0);
        long first = linea_gpu_arena_buffer_new((unsigned long)arena, 4), second = linea_gpu_buffer_sized_like((unsigned long)first, 4);
        REQUIRE(first > 0 && second > 0);
        long job = linea_gpu_submit((unsigned long)first, (unsigned long)second, image_words, sizeof(image_words), 1); REQUIRE(job > 0);
        /* Fill the idle recording slot while the arena submission is still
         * pending, so the arena job must actually destroy its command pool. */
        long input = buffer(d), output = buffer(d);
        long spare = linea_gpu_submit((unsigned long)input, (unsigned long)output, image_words, sizeof(image_words), 1);
        REQUIRE(spare > 0);
        unsigned spare_fence = ID(((struct gpu_submission *)(uintptr_t)spare)->recording.fence);
        unsigned arena_fence = ID(((struct gpu_submission *)(uintptr_t)job)->recording.fence);
        lock_state(); state.fence_allowed[spare_fence] = 1; changed(); unlock_state();
        REQUIRE(linea_gpu_wait((unsigned long)spare) == 0);
        linea_gpu_submission_drop((unsigned long)spare);
        linea_gpu_buffer_drop((unsigned long)input);
        linea_gpu_buffer_drop((unsigned long)output);
        struct timespec end = deadline();
        lock_state();
        state.teardown_gate = 1; state.fence_allowed[arena_fence] = 1; changed();
        while (!state.teardown_entered) wait_changed(&end);
        unlock_state();
        struct gpu_arena *a = (struct gpu_arena *)(uintptr_t)arena;
        struct arena_teardown_work work = {
            .arena = (unsigned long)arena, .other = (unsigned long)other, .job = (unsigned long)job,
            .views = a->views, .block = a->blocks, .first = (struct gpu_buffer *)(uintptr_t)first,
            .second = (struct gpu_buffer *)(uintptr_t)second, .cursor = a->blocks->cursor,
            .committed = a->committed, .pending = a->pending,
            .first_pins = ((struct gpu_buffer *)(uintptr_t)first)->in_flight,
            .second_pins = ((struct gpu_buffer *)(uintptr_t)second)->in_flight, .drop = drop != 0,
        };
        REQUIRE(work.pending && work.first_pins && work.second_pins);
        long loop = linea_loop_open(1); REQUIRE(loop > 0);
        long prepared = linea_task_prepare_on(256 * 1024, (unsigned long)loop); REQUIRE(prepared > 0);
        unsigned long waiting = linea_task_start((unsigned long)prepared, reset_task, release_body, (unsigned long)(uintptr_t)&work, 0, 0);
        end = deadline(); lock_state(); while (!state.reset_entered) wait_changed(&end); unlock_state();
        prepared = linea_task_prepare_on(256 * 1024, (unsigned long)loop); REQUIRE(prepared > 0);
        unsigned long release = linea_task_start((unsigned long)prepared, teardown_task, release_body, (unsigned long)(uintptr_t)&work, 0, 0);
        end = deadline(); lock_state(); while (!state.reset_done) wait_changed(&end); unlock_state();
        if (!drop) {
            REQUIRE(linea_gpu_arena_buffer_new((unsigned long)arena, 4) > 0);
            linea_gpu_arena_drop((unsigned long)arena);
        }
        linea_gpu_arena_drop((unsigned long)other); linea_gpu_close((unsigned long)d);
        REQUIRE(linea_gpu_wait((unsigned long)job) == 0); linea_gpu_submission_drop((unsigned long)job);
        linea_chan_close(waiting); linea_chan_close(release); clean();
    }
}
static struct gpu_arena *fatal_arena;
static struct gpu_submission *fatal_job;
static struct gpu_buffer *fatal_views, *fatal_input, *fatal_output;
static unsigned long fatal_cursor;
static void test_abort(void) {
    /* Observe the actual production fatal boundary in ordinary thread context,
     * then invoke the real abort. No signal handler reads mutable C objects.
     * This child has no concurrent reset or owner mutation. */
    if (fatal_arena) {
        REQUIRE(fatal_arena->views == fatal_views && fatal_arena->pending == 3);
        REQUIRE(fatal_arena->blocks->cursor == fatal_cursor);
        REQUIRE(fatal_input->in_flight == 2 && fatal_output->in_flight == 1);
        REQUIRE(fatal_job->input == fatal_input && fatal_job->right == fatal_input && fatal_job->output == fatal_output);
        REQUIRE(fatal_job->recording.fence && state.objects[ID(fatal_job->recording.fence)].pending && state.gpu_pending == 1);
    }
    abort();
}
static void fatal_fence_policy(const char *self, int arena_only) {
    const char *results[] = { "allocation", "timeout", "arena-allocation", "arena-timeout" };
    for (unsigned i = arena_only ? 2u : 0u; i < sizeof(results) / sizeof(*results); ++i) {
        pid_t child = fork(); REQUIRE(child >= 0);
        if (child == 0) { execl(self, self, "--indeterminate-wait", results[i], (char *)NULL); _Exit(127); }
        int status = 0; REQUIRE(waitpid(child, &status, 0) == child);
        REQUIRE(WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT);
        ++cases;
    }
}
/* Each case gates Vulkan fence completion independently. Starting a fresh
 * device each iteration exercises ownership teardown as well as idle reuse. */
static void reuse_stress(void) {
    for (unsigned repeat = 0; repeat < 16; ++repeat) {
        submission_reuse();
        mailbox_before_previous_release();
        reused_worker_submit_failure();
        alternating_recordings();
        evict_in_flight_pipeline();
        concurrent_device_loss();
        host_transfer_device_loss();
        arena_independent_completion();
    }
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "--joint-float-controls")) { joint_float_controls(); return 0; }
    if (argc == 2 && !strcmp(argv[1], "--dependent-chains")) { long_dependent_chains(1); return 0; }
    if (argc == 2 && !strcmp(argv[1], "--arena-alias")) { arena_alias_pins(); return 0; }
    if (argc == 2 && !strcmp(argv[1], "--arena-orders")) { arena_independent_completion(); return 0; }
    if (argc == 2 && !strcmp(argv[1], "--arena-fatal")) { fatal_fence_policy(argv[0], 1); return 0; }
    if (argc == 3 && !strcmp(argv[1], "--indeterminate-wait")) {
        struct rlimit core = {0, 0}; REQUIRE(setrlimit(RLIMIT_CORE, &core) == 0);
        alarm(10);
        reset();
        int arena_case = !strncmp(argv[2], "arena-", 6);
        const char *failure = arena_case ? argv[2] + 6 : argv[2];
        state.wait_result = !strcmp(failure, "allocation") ? VK_ERROR_OUT_OF_HOST_MEMORY : VK_TIMEOUT;
        long d = device(), a, output, owner = 0;
        if (arena_case) {
            state.allow_completion = 0;
            owner = linea_gpu_arena_new((unsigned long)d, 256); REQUIRE(owner > 0);
            a = linea_gpu_arena_buffer_new((unsigned long)owner, 4);
            output = linea_gpu_buffer_sized_like((unsigned long)a, 4); REQUIRE(a > 0 && output > 0);
            fatal_arena = (struct gpu_arena *)(uintptr_t)owner;
            fatal_views = fatal_arena->views; fatal_cursor = fatal_arena->blocks->cursor;
            fatal_input = (struct gpu_buffer *)(uintptr_t)a; fatal_output = (struct gpu_buffer *)(uintptr_t)output;
        } else { a = buffer(d); output = buffer(d); }
        long job = linea_gpu_submit((unsigned long)a, (unsigned long)output, image_words, sizeof(image_words), 1);
        REQUIRE(job > 0);
        if (arena_case) { fatal_job = (struct gpu_submission *)(uintptr_t)job; wait_started(); release_completion(); }
        (void)linea_gpu_wait((unsigned long)job);
        return 91; /* Indeterminate completion must abort, never settle. */
    }
    const int stress_only = argc == 2 && !strcmp(argv[1], "--reuse-stress");
    if (!stress_only) fatal_fence_policy(argv[0], 0);
    pthread_t watcher; REQUIRE(pthread_create(&watcher, NULL, watchdog, NULL) == 0);
    fresh_matrix_training();
    matrix_exploration_earns_setup();
    matrix_screens_unrecoverable_exploration_cost();
    matrix_ready_policy_expires_on_observed_change();
    matrix_revisits_a_faster_classified_path();
    matrix_backs_off_failed_preparation();
    matrix_overlapping_preparation_recovers();
    matrix_rejection_does_not_train_shape();
    matrix_training_recovers_after_rejections();
    matrix_planning();
    matrix_evidence_across_submissions();
    calibrated_workgroup_width();
    workgroup_screens_unrecoverable_preparation();
    workgroup_screens_a_late_first_preparation();
    workgroup_funds_a_rebuilt_pipeline();
    workgroup_reconsiders_measured_changes();
    workgroup_revisits_a_faster_rival();
    workgroup_backs_off_one_failed_width();
    workgroup_optional_preparation();
    workgroup_overlap_discards_timing();
    dependent_submission();
    dependent_submission_empty_and_refused();
    dependent_zip();
    dependent_binary_join(dependent_zip_join);
    dependent_binary_join(dependent_matmul_join);
    dependent_binary_join(dependent_batched_matmul_join);
    empty_batched_join_reports_predecessor_failure();
    dependent_binary_join(dependent_outer_join);
    dependent_matrix_reduction();
    submission_credits_prevent_overtaking();
    dependent_recording_backpressure();
    recorded_map_batch();
    pipeline_records_shape_changes();
    pipeline_zip_retains_rhs();
    pipeline_matrix_rhs_shape();
    pipeline_outer_records_rectangular_and_flat_grids();
    pipeline_empty_outer_keeps_prefix_output_sized(0);
    pipeline_empty_outer_keeps_prefix_output_sized(1);
    pipeline_reduce_after_empty_outer_respects_binding_extent();
    pipeline_rhs_rejection_preserves_prefix();
    pipeline_standalone_matrix_reuses_classifier();
    pipeline_classifies_only_after_mixed_measurements();
    deferred_classifier_rejection_is_not_a_tiled_timing();
    deferred_classifier_reuses_resident_generation_evidence();
    deferred_workgroup_trials_reuse_width_evidence();
    cold_classification_earns_pipeline_preparation();
    execution_calibrates_affordable_alternatives();
    execution_revisits_a_faster_ordinary_recording();
    execution_funds_an_evicted_incumbent();
    pipeline_chooses_measured_materialization();
    pipeline_calibrates_workgroup_width();
    pipeline_calibrates_materialized_workgroup_width();
    pipeline_caps_physical_dispatches();
    pipeline_output_refusal_releases_measurement();
    scratch_refusal_preserves_tight_arena();
    pipeline_keeps_longest_scratch_prefix();
    scratch_pool_does_not_reuse_pending_buffers();
    scratch_contention_retries_after_retirement();
    scratch_admission_prevents_overtaking();
    scratch_pool_evicts_before_rounded_refusal();
    scratch_pool_stops_recycling_on_device_loss();
    scratch_pool_does_not_keep_device_alive();
    map_batch_rejection_preserves_predecessor();
    device_recording_backpressure();
    long_dependent_chains(0);
    reuse_stress();
    if (!stress_only) {
        float_images(); fma_images(); wide_images(); wide_dispatch(); joint_float_controls(); empty_wide_arena(); classified_matrix();
        pipeline_reuse();
        result_buffer_reuse();
        pending_result_buffer();
        system_buffer_independence(); arena_geometry(); arena_allocation_fallback(); arena_failures(); arena_teardown();
        arena_submission_paths(); arena_alias_pins(); loader_policy(); loader_api_version(); constructors(); dispatch_failures();
        transfers(); boolean_transfers(); concurrent_host_access(); linear_dispatch_grid(); outer_dispatch_grid(); narrowing();
        strided_copy_checks_geometry_before_dispatch(); axis_reduce_checks_geometry_before_dispatch(); gather_checks_rows_before_staging();
        scatter_stages_row_groups_and_accepts_pending_updates();
        argmax_checks_geometry_before_dispatch(); argmax_accepts_word_aligned_coordinates();
        axis_sort_checks_geometry_and_scratch();
        top_k_checks_both_outputs();
        top_k_accepts_word_aligned_coordinates();
        random_uniform_uses_only_output_storage();
        concat_checks_geometry_before_dispatch(); pad_checks_geometry_before_dispatch();
        max_pool_checks_geometry_before_dispatch(); pending_and_aliases();
        single_carrier();
    }
    REQUIRE(pthread_mutex_lock(&watchdog_lock) == 0); watchdog_finished = 1;
    REQUIRE(pthread_cond_broadcast(&watchdog_changed) == 0); REQUIRE(pthread_mutex_unlock(&watchdog_lock) == 0);
    REQUIRE(pthread_join(watcher, NULL) == 0);
    if (stress_only) printf("GPU recording and worker stress: %u isolated cases\n", cases);
    else printf("production GPU failure/lifetime tests: %u isolated cases; same-carrier CPU progress passed\n", cases);
    return 0;
}
