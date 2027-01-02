#define _GNU_SOURCE
#define _DARWIN_C_SOURCE
#include "profile.h"
#include "fiber.h"
#include "io.h"
#include <errno.h>

#include <fcntl.h>
#include <inttypes.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

/* A bounded event buffer avoids file I/O in command recording and completion
 * workers. A long trace reports omissions explicitly instead of silently
 * misrepresenting a partial recording as a complete timeline. */
enum { profile_default_capacity = 262144, profile_max_capacity = 1048576, profile_clock_capacity = 4096, profile_device_capacity = 64 };
struct profile_host_event {
    struct profile_source source;
    unsigned long end, carrier;
};
static pthread_mutex_t trace_lock = PTHREAD_MUTEX_INITIALIZER;
static FILE *trace_file;
static char trace_executable[65];
static int trace_parent = -1;
static char *trace_path;
static char trace_staging[64];
static atomic_ulong trace_serial;
static const char *trace_shaders;
static struct profile_host_event *trace_events;
static struct profile_gpu_event *trace_gpu_events;
static struct profile_clock_sample *trace_clocks;
static struct profile_device_identity *trace_devices;
static unsigned long trace_device_count, trace_device_capacity;
static unsigned long trace_origin, trace_count, trace_dropped, trace_capacity;
static unsigned long trace_gpu_count, trace_gpu_dropped;
static unsigned long trace_clock_count, trace_clock_valid, trace_clock_dropped, trace_clock_capacity;
static atomic_int trace_gpu, trace_classifier, trace_labels, trace_timestamps, trace_host_scopes;
static atomic_uint trace_credit_limit;
static int trace_runtime_gpu_only;
static int trace_summary_only;
static pthread_once_t runtime_profile_once = PTHREAD_ONCE_INIT;
static int runtime_profile_error;
static atomic_ulong trace_identity;
/* Lanes 0 and 1 are reserved for the whole program and GPU observations.
 * A logical continuation keeps its lane across calls and carrier transfers.
 * IDs are process-local and never reused between recordings. */
static atomic_ulong trace_lane = 1;
/* The stack belongs to the logical continuation, including across a carrier
 * transfer. Native threads outside a fiber use their own stack. The one
 * allocation grows only with nesting depth, never with the event count. */
struct profile_context {
    size_t depth, capacity, suppressed;
    struct profile_source frames[];
};
static __thread struct profile_context *thread_context;
static __thread unsigned long thread_origin;
static __thread unsigned long thread_lane;

static struct profile_context **profile_context_slot(void) {
    struct profile_context **slot = fiber_profile_slot();
    return slot ? slot : &thread_context;
}

static unsigned long *profile_origin_slot(void) {
    unsigned long *slot = fiber_profile_origin_slot();
    return slot ? slot : &thread_origin;
}

static unsigned long profile_lane(void) {
    unsigned long *slot = fiber_profile_lane_slot();
    if (!slot) slot = &thread_lane;
    if (!*slot) *slot = atomic_fetch_add(&trace_lane, 1) + 1;
    return *slot;
}

static void omit_host_scope(void) {
    pthread_mutex_lock(&trace_lock);
    if (trace_file && atomic_load(&trace_host_scopes)) ++trace_dropped;
    pthread_mutex_unlock(&trace_lock);
}

/* Escape control characters and preserve well-formed UTF-8 paths. Invalid
 * filesystem bytes are escaped individually so the trace remains valid JSON. */
static void trace_string(FILE *file, const char *value) {
    fputc('"', file);
    if (!value) value = "";
    const unsigned char *p = (const unsigned char *)value;
    while (*p) {
        const unsigned char c = *p++;
        if (c == '"' || c == '\\') { fputc('\\', file); fputc(c, file); }
        else if (c < 32) fprintf(file, "\\u%04x", (unsigned int)c);
        else if (c < 127) fputc(c, file);
        else {
            unsigned length = c >= 0xc2 && c <= 0xdf ? 1u : c >= 0xe0 && c <= 0xef ? 2u : c >= 0xf0 && c <= 0xf4 ? 3u : 0u;
            unsigned valid = 0;
            while (valid < length && (p[valid] & 0xc0) == 0x80) ++valid;
            if (length && valid == length && !(c == 0xe0 && p[0] < 0xa0) && !(c == 0xed && p[0] >= 0xa0) &&
                !(c == 0xf0 && p[0] < 0x90) && !(c == 0xf4 && p[0] >= 0x90)) {
                fputc(c, file); fwrite(p, 1, length, file); p += length;
            } else fprintf(file, "\\u%04x", (unsigned int)c);
        }
    }
    fputc('"', file);
}

unsigned long profile_clock(void) {
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) != 0 || now.tv_sec < 0) return 0;
    const unsigned long scale = 1000000000UL;
    if ((unsigned long)now.tv_sec > (UINT64_MAX - (unsigned long)now.tv_nsec) / scale) return 0;
    return (unsigned long)now.tv_sec * scale + (unsigned long)now.tv_nsec;
}

/* Resolve the directory once. A rename or a change in the process cwd
 * cannot redirect publication or strand a staging file. */
static int profile_parent(const char *path, char **name) {
    if (!path || !*path) return -1;
    const char *separator = (strrchr)(path, '/');
    const char *leaf = separator ? separator + 1 : path;
    if (!*leaf) return -1;
    char *directory = separator ? strndup(path, (size_t)(leaf - path)) : strdup(".");
    if (!directory) return -1;
    const long parent = linea_open_parent((unsigned long)(uintptr_t)directory, strlen(directory) + 1);
    free(directory);
    if (parent < 0) return -1;
    *name = strdup(leaf);
    if (!*name || linea_mode_at((int)parent, (unsigned long)(uintptr_t)*name, strlen(*name) + 1) != -ENOENT) {
        free(*name);
        close((int)parent);
        return -1;
    }
    return (int)parent;
}

static int profile_stage(int parent, const char *destination, char *staging, size_t capacity) {
    for (unsigned int attempt = 0; attempt < 128; ++attempt) {
        const unsigned long serial = atomic_fetch_add(&trace_serial, 1);
        const int length = snprintf(staging, capacity, ".linea-profile-%lu-%lu",
            (unsigned long)getpid(), serial);
        if (length < 0 || (size_t)length >= capacity) return -1;
        if (strcmp(staging, destination) == 0) continue;
        const long opened = linea_open_at(parent, (unsigned long)(uintptr_t)staging,
            (unsigned long)length + 1, 1, 0600);
        if (opened != -EEXIST) return (int)opened;
    }
    return -1;
}

static void profile_discard(FILE *file, int parent, const char *staging, char *destination) {
    if (file) fclose(file);
    unlinkat(parent, staging, 0);
    close(parent);
    free(destination);
}

static int profile_open(const char *path, int gpu, const char *shader_manifest, int summary, int runtime_only) {
    char *destination = NULL;
    const int parent = profile_parent(path, &destination);
    if (parent < 0) {
        fputs("linea profile: cannot create trace\n", stderr);
        return 1;
    }
    char staging[sizeof(trace_staging)];
    const int fd = profile_stage(parent, destination, staging, sizeof(staging));
    if (fd < 0) {
        close(parent);
        free(destination);
        fputs("linea profile: cannot create trace\n", stderr);
        return 1;
    }
    FILE *file = fdopen(fd, "w");
    if (!file) {
        close(fd);
        profile_discard(NULL, parent, staging, destination);
        fputs("linea profile: cannot open trace stream\n", stderr);
        return 1;
    }
    trace_capacity = profile_default_capacity;
    const char *capacity = getenv("LINEA_PROFILE_CAPACITY");
    if (capacity) {
        char *end = NULL;
        unsigned long requested = strtoul(capacity, &end, 10);
        if (end != capacity && *end == 0 && requested > 0 && requested <= profile_max_capacity)
            trace_capacity = requested;
        else {
            profile_discard(file, parent, staging, destination);
            fputs("linea profile: invalid LINEA_PROFILE_CAPACITY\n", stderr);
            return 1;
        }
    }
    const char *timestamps = gpu ? getenv("LINEA_PROFILE_TIMESTAMPS") : NULL;
    if (timestamps && strcmp(timestamps, "0") != 0 && strcmp(timestamps, "1") != 0) {
        profile_discard(file, parent, staging, destination);
        fputs("linea profile: invalid LINEA_PROFILE_TIMESTAMPS (0 or 1)\n", stderr);
        return 1;
    }
    unsigned long credits = 0;
    const char *credit_limit = gpu ? getenv("LINEA_PROFILE_SUBMISSION_CREDITS") : NULL;
    if (credit_limit) {
        char *end = NULL;
        credits = strtoul(credit_limit, &end, 10);
        if (end == credit_limit || *end || credits < 16 || credits > 128) {
            profile_discard(file, parent, staging, destination);
            fputs("linea profile: invalid LINEA_PROFILE_SUBMISSION_CREDITS (16 through 128)\n", stderr);
            return 1;
        }
    }
    trace_events = summary ? NULL : calloc(trace_capacity, sizeof(*trace_events));
    trace_gpu_events = gpu && !summary ? calloc(trace_capacity, sizeof(*trace_gpu_events)) : NULL;
    trace_clock_capacity = summary ? 0 : (trace_capacity < profile_clock_capacity ? trace_capacity : profile_clock_capacity);
    trace_clocks = gpu && !summary ? calloc(trace_clock_capacity, sizeof(*trace_clocks)) : NULL;
    trace_device_capacity = trace_capacity < profile_device_capacity ? trace_capacity : profile_device_capacity;
    trace_devices = gpu ? calloc(trace_device_capacity, sizeof(*trace_devices)) : NULL;
    trace_device_count = 0;
    trace_origin = profile_clock();
    if ((!summary && (!trace_events || (gpu && (!trace_gpu_events || !trace_clocks)))) ||
            (gpu && !trace_devices) || !trace_origin) {
        free(trace_events); trace_events = NULL;
        free(trace_gpu_events); trace_gpu_events = NULL;
        free(trace_clocks); trace_clocks = NULL;
        free(trace_devices); trace_devices = NULL;
        profile_discard(file, parent, staging, destination); return 1;
    }
    trace_count = trace_dropped = trace_gpu_count = trace_gpu_dropped = 0;
    trace_clock_count = trace_clock_valid = trace_clock_dropped = 0;
    atomic_store(&trace_gpu, gpu != 0);
    atomic_store(&trace_timestamps, gpu && !summary && (!timestamps || strcmp(timestamps, "1") == 0));
    atomic_store(&trace_credit_limit, (unsigned)credits);
    const char *classifier = getenv("LINEA_PROFILE_CLASSIFIER");
    atomic_store(&trace_classifier, gpu && (summary || (classifier && strcmp(classifier, "1") == 0)));
    const char *labels = getenv("LINEA_PROFILE_LABELS");
    atomic_store(&trace_labels, gpu && !summary && labels && strcmp(labels, "1") == 0);
    atomic_store(&trace_identity, 0);
    trace_runtime_gpu_only = runtime_only;
    trace_executable[0] = 0;
    trace_summary_only = summary;
    trace_shaders = shader_manifest;
    trace_path = destination;
    trace_parent = parent;
    strcpy(trace_staging, staging);
    trace_file = file;
    atomic_store(&trace_host_scopes, !runtime_only);
    return 0;
}

/* The runtime trace is deliberately GPU-only and can be collected from the
 * exact executable used for uninstrumented timing. It supplies no authored
 * call scopes or compiler shader manifest. Normal executions allocate nothing. */
int linea_profile_open(const char *path, int gpu, const char *shader_manifest) {
    return profile_open(path, gpu, shader_manifest, 0, 0);
}

int linea_profile_finish_runtime(int status) {
    if (trace_file && trace_runtime_gpu_only && linea_profile_close() != 0)
        runtime_profile_error = 1;
    return status != 0 ? status : runtime_profile_error;
}

/* Native clients without a generated entry wrapper still get best-effort
 * finalization. Linea programs finish explicitly while status is available. */
static void close_runtime_gpu_profile(void) {
    (void)linea_profile_finish_runtime(0);
}

static void open_runtime_gpu_profile(void) {
    const char *path = getenv("LINEA_PROFILE_RUNTIME_TRACE");
    const char *summary = getenv("LINEA_PROFILE_RUNTIME_SUMMARY");
    if (path && summary) {
        runtime_profile_error = 1;
        return;
    }
    if (summary) path = summary;
    if (!path || !*path) return;
    if (trace_file || profile_open(path, 1, "[]", summary != NULL, 1) != 0) {
        runtime_profile_error = 1;
        return;
    }
    if (atexit(close_runtime_gpu_profile) != 0) {
        runtime_profile_error = 1;
        (void)linea_profile_close();
    }
}

int profile_runtime_gpu_open(void) {
    if (!getenv("LINEA_PROFILE_RUNTIME_TRACE") && !getenv("LINEA_PROFILE_RUNTIME_SUMMARY")) return 0;
    if (pthread_once(&runtime_profile_once, open_runtime_gpu_profile) != 0) return 1;
    return runtime_profile_error;
}

uint32_t profile_submission_credit_limit(void) { return atomic_load(&trace_credit_limit); }
int profile_gpu_enabled(void) { return atomic_load(&trace_gpu); }
int profile_timestamps_enabled(void) { return atomic_load(&trace_timestamps); }
int profile_labels_enabled(void) { return atomic_load(&trace_labels); }
int profile_classifier_enabled(void) { return atomic_load(&trace_classifier); }
unsigned long profile_identity(void) { return atomic_fetch_add(&trace_identity, 1) + 1; }

unsigned long linea_profile_begin(const char *file, const char *caller, const char *callee,
    unsigned long line, unsigned long column, unsigned long instruction) {
    if (!atomic_load(&trace_host_scopes)) return 0;
    const int error = errno;
    struct profile_context **slot = profile_context_slot();
    struct profile_context *context = *slot;
    if (context && context->suppressed) {
        ++context->suppressed;
        omit_host_scope();
        errno = error;
        return 0;
    }
    const unsigned long start = profile_clock();
    if (!start) {
        if (context) ++context->suppressed;
        omit_host_scope();
        errno = error;
        return 0;
    }
    if (!context || context->depth == context->capacity) {
        const int initial = context == NULL;
        const size_t limit = (SIZE_MAX - sizeof(struct profile_context)) / sizeof(struct profile_source);
        const size_t capacity = initial ? 16 : context->capacity <= limit / 2 ? context->capacity * 2 : 0;
        struct profile_context *grown = capacity ? realloc(context,
            sizeof(struct profile_context) + capacity * sizeof(struct profile_source)) : NULL;
        if (!grown) {
            if (context) ++context->suppressed;
            omit_host_scope();
            errno = error;
            return 0;
        }
        if (initial) { grown->depth = 0; grown->suppressed = 0; }
        grown->capacity = capacity;
        context = *slot = grown;
    }
    const unsigned long parent = context->depth ? context->frames[context->depth - 1].call_id : 0;
    const unsigned long identity = profile_identity();
    context->frames[context->depth++] = (struct profile_source){
        file, caller, callee, line, column, instruction, start, identity, parent, *profile_origin_slot(),
        profile_lane(), (unsigned long)(uintptr_t)pthread_self() };
    errno = error;
    return identity;
}

struct profile_source profile_source_capture(void) {
    struct profile_context *context = *profile_context_slot();
    const unsigned long origin = *profile_origin_slot();
    if (!context || !context->depth || context->suppressed) return (struct profile_source){ .origin_call_id = origin };
    struct profile_source source = context->frames[context->depth - 1];
    source.origin_call_id = origin;
    return source;
}

unsigned long linea_profile_enabled(void) { return 1; }

uint64_t linea_profile_record_executable(uint64_t first, uint64_t second, uint64_t third, uint64_t fourth) {
    char image[sizeof(trace_executable)];
    snprintf(image, sizeof(image), "%016" PRIx64 "%016" PRIx64 "%016" PRIx64 "%016" PRIx64,
             first, second, third, fourth);
    pthread_mutex_lock(&trace_lock);
    const int accepted = trace_file && trace_runtime_gpu_only &&
        (!trace_executable[0] || strcmp(trace_executable, image) == 0);
    if (accepted) memcpy(trace_executable, image, sizeof(image));
    pthread_mutex_unlock(&trace_lock);
    return accepted ? 1 : 0;
}
unsigned long linea_profile_capture_origin(void) { return profile_source_capture().call_id; }
unsigned long linea_profile_link_origin(unsigned long origin) {
    unsigned long *slot = profile_origin_slot();
    const unsigned long previous = *slot;
    *slot = origin;
    return previous;
}

static void append_host_event(struct profile_host_event event) {
    pthread_mutex_lock(&trace_lock);
    if (trace_file && !trace_summary_only && trace_events && atomic_load(&trace_host_scopes)) {
        if (trace_count < trace_capacity) trace_events[trace_count++] = event;
        else ++trace_dropped;
    }
    pthread_mutex_unlock(&trace_lock);
}

void linea_profile_end(unsigned long identity, const char *file, const char *caller,
    const char *callee, unsigned long line, unsigned long column, unsigned long instruction) {
    if (!identity && !atomic_load(&trace_host_scopes)) return;
    const int error = errno;
    const unsigned long end = profile_clock();
    struct profile_context **slot = profile_context_slot();
    struct profile_context *context = *slot;
    if (!identity) {
        if (context && context->suppressed) --context->suppressed;
        errno = error;
        return;
    }
    if (!context || context->suppressed || !context->depth || context->frames[context->depth - 1].call_id != identity) {
        omit_host_scope();
        errno = error;
        return;
    }
    const struct profile_source source = context->frames[--context->depth];
    if (!context->depth) { free(context); *slot = NULL; }
    const unsigned long start = source.call_started;
    if (start >= trace_origin && end >= start) {
        append_host_event((struct profile_host_event){
            .source = { file, caller, callee, line, column, instruction, start, identity, source.parent_call_id, source.origin_call_id, source.lane, source.start_carrier },
            .end = end, .carrier = (unsigned long)(uintptr_t)pthread_self() });
    } else omit_host_scope();
    errno = error;
}

void profile_omit(unsigned long count) {
    pthread_mutex_lock(&trace_lock);
    trace_gpu_dropped += count;
    pthread_mutex_unlock(&trace_lock);
}

static const char *provider_stage_names[profile_provider_stage_count] = {
    "ordered_classifier", "accelerated_classifier", "mps_product",
    "metal_barrier", "tiled_product", "portable_product",
    "row_product", "seeded_product",
};

static int provider_stage(const char *entry) {
    if (!strcmp(entry, "linea_matmul_classify")) return profile_classify_ordered;
    if (!strcmp(entry, "linea_matmul_classify_accelerated")) return profile_classify_accelerated;
    if (!strcmp(entry, "linea_mps_matrix_product")) return profile_product_mps;
    if (!strcmp(entry, "linea_metal_barrier")) return profile_metal_barrier;
    // Standalone products have no classifier. Count them separately so the
    // classified portable stage still pairs with its provisional product.
    if (!strcmp(entry, "linea_matmul_rows")) return profile_product_row;
    if (!strcmp(entry, "linea_batched_matmul_seeded")) return profile_product_seeded;
    if (!strncmp(entry, "linea_matmul_tiled", sizeof("linea_matmul_tiled") - 1)) return profile_product_tiled;
    if (!strcmp(entry, "linea_matmul") || !strcmp(entry, "linea_batched_matmul") ||
            !strcmp(entry, "linea_batched_matmul_rhs_transposed") || !strcmp(entry, "linea_batched_matmul_lhs_transposed") ||
            !strcmp(entry, "linea_batched_matmul_both_transposed")) return profile_product_portable;
    return -1;
}

/* The trace lock serializes event and identity publication. Keep the evidence
 * bounded by the number of devices, not the duration of a training run. */
static void profile_summary_record(const struct profile_gpu_event *event) {
    struct profile_provider_summary *record = NULL;
    for (unsigned long i = 0; i < trace_device_count; ++i) {
        if (trace_devices[i].device == event->device) { record = &trace_devices[i].provider; break; }
    }
    if (!record || !event->entry || record->observed_events == UINT64_MAX) {
        ++trace_gpu_dropped;
        return;
    }
    ++record->observed_events;
    int stage = provider_stage(event->entry);
    if (stage < 0) return;
    if (event->classifier_outcome < -1 || event->classifier_outcome > 1) {
        ++trace_gpu_dropped;
        return;
    }
    uint64_t *count = &record->stage[stage][event->classifier_outcome + 1];
    if (*count == UINT64_MAX) ++trace_gpu_dropped;
    else ++*count;
}

void profile_gpu_record(const struct profile_gpu_event *event) {
    pthread_mutex_lock(&trace_lock);
    if (trace_file) {
        if (trace_summary_only) profile_summary_record(event);
        else if (trace_gpu_events && trace_gpu_count < trace_capacity) trace_gpu_events[trace_gpu_count++] = *event;
        else ++trace_gpu_dropped;
    }
    pthread_mutex_unlock(&trace_lock);
}

void profile_device_record(const struct profile_device_identity *device) {
    pthread_mutex_lock(&trace_lock);
    if (trace_file) {
        int duplicate = 0;
        for (unsigned long i = 0; i < trace_device_count; ++i) duplicate |= trace_devices[i].device == device->device;
        if (!duplicate && device->device && trace_devices && trace_device_count < trace_device_capacity)
            trace_devices[trace_device_count++] = *device;
        else ++trace_gpu_dropped;
    }
    pthread_mutex_unlock(&trace_lock);
}

/* Vulkan can discover its exported Metal device after the first accelerated
 * command is requested. Attach that evidence to the original device ID. */
void profile_device_metal(unsigned long device, uint64_t registry_id, const char *name) {
    pthread_mutex_lock(&trace_lock);
    if (trace_file) {
        struct profile_device_identity *record = NULL;
        for (unsigned long i = 0; i < trace_device_count; ++i) {
            if (trace_devices[i].device == device) { record = &trace_devices[i]; break; }
        }
        if (record && registry_id && name && *name && strlen(name) < sizeof(record->metal_name) &&
                (!record->metal_registry_id || (record->metal_registry_id == registry_id && !strcmp(record->metal_name, name)))) {
            record->metal_registry_id = registry_id;
            snprintf(record->metal_name, sizeof(record->metal_name), "%s", name);
        } else ++trace_gpu_dropped;
    }
    pthread_mutex_unlock(&trace_lock);
}

void profile_device_storage_final(unsigned long device, const struct profile_device_storage *storage) {
    pthread_mutex_lock(&trace_lock);
    if (trace_file) {
        struct profile_device_identity *record = NULL;
        for (unsigned long i = 0; i < trace_device_count; ++i) {
            if (trace_devices[i].device == device) { record = &trace_devices[i]; break; }
        }
        if (record && !record->storage_complete && !storage->overflow && !storage->allocated_bytes && !storage->live_bytes) {
            record->storage = *storage;
            record->storage_complete = 1;
        } else ++trace_gpu_dropped;
    }
    pthread_mutex_unlock(&trace_lock);
}

void profile_clock_record(const struct profile_clock_sample *sample) {
    pthread_mutex_lock(&trace_lock);
    if (trace_file) {
        if (trace_clocks && trace_clock_count < trace_clock_capacity) {
            trace_clocks[trace_clock_count++] = *sample;
            if (sample->result == 0) ++trace_clock_valid;
        } else ++trace_clock_dropped;
    }
    pthread_mutex_unlock(&trace_lock);
}

static const char *matrix_provider_name(int provider) {
    switch (provider) {
        case 1: return "mps";
        case 2: return "vulkan";
        case 3: return "generated";
        default: return "auto";
    }
}

static void trace_device(FILE *file, const struct profile_device_identity *device) {
    fprintf(file, "{\"device_id\":%lu,\"backend\":\"%s\",\"metal_registry_id\":\"%016llx\",\"vulkan_uuid\":\"",
        device->device, device->native_metal ? "metal" : "vulkan", (unsigned long long)device->metal_registry_id);
    for (unsigned i = 0; i < sizeof(device->vulkan_uuid); ++i) fprintf(file, "%02x", (unsigned)device->vulkan_uuid[i]);
    fprintf(file, "\",\"vulkan_physical_count\":%u,\"vulkan_vendor_id\":%u,\"vulkan_device_id\":%u,\"name\":",
        device->vulkan_physical_count, device->vulkan_vendor_id, device->vulkan_device_id);
    trace_string(file, device->name);
    fputs(",\"metal_name\":", file);
    trace_string(file, device->metal_name);
    fprintf(file, ",\"requested_matrix_provider\":\"%s\",\"resolved_matrix_provider\":\"%s\",\"float32_mode\":\"%s\"",
        matrix_provider_name(device->requested_matrix_provider), matrix_provider_name(device->resolved_matrix_provider),
        device->float32_mode == 1 ? "guarded" : device->float32_mode == 2 ? "native" : "software");
    fprintf(file, ",\"requested_float32_mode\":\"%s\"",
        device->requested_float32_mode == 1 ? "software" : device->requested_float32_mode == 2 ? "guarded" : "auto");
    const struct profile_device_storage *storage = &device->storage;
    fprintf(file, ",\"storage\":{\"complete\":%s,\"allocated_bytes\":\"%llu\",\"live_bytes\":\"%llu\",\"peak_allocated_bytes\":\"%llu\",\"peak_live_bytes\":\"%llu\",\"allocations\":\"%llu\",\"reuses\":\"%llu\",\"reused_bytes\":\"%llu\",\"peak_active_submissions\":\"%llu\"}",
        device->storage_complete ? "true" : "false", (unsigned long long)storage->allocated_bytes, (unsigned long long)storage->live_bytes,
        (unsigned long long)storage->peak_allocated_bytes, (unsigned long long)storage->peak_live_bytes,
        (unsigned long long)storage->allocations, (unsigned long long)storage->reuses,
        (unsigned long long)storage->reused_bytes, (unsigned long long)storage->peak_active_submissions);
    fprintf(file, ",\"host_access\":{\"reads\":\"%llu\",\"read_bytes\":\"%llu\",\"writes\":\"%llu\",\"write_bytes\":\"%llu\"}",
        (unsigned long long)storage->host_reads, (unsigned long long)storage->host_read_bytes,
        (unsigned long long)storage->host_writes, (unsigned long long)storage->host_write_bytes);
    if (trace_summary_only) {
        const struct profile_provider_summary *provider = &device->provider;
        fprintf(file, ",\"observed_events\":\"%llu\",\"provider_stages\":{", (unsigned long long)provider->observed_events);
        for (unsigned i = 0; i < profile_provider_stage_count; ++i) {
            if (i) fputc(',', file);
            fprintf(file, "\"%s\":{\"unknown\":\"%llu\",\"rejected\":\"%llu\",\"admitted\":\"%llu\"}",
                provider_stage_names[i], (unsigned long long)provider->stage[i][0],
                (unsigned long long)provider->stage[i][1], (unsigned long long)provider->stage[i][2]);
        }
        fputc('}', file);
    }
    fputc('}', file);
}

static void trace_clock_sample(FILE *file, const struct profile_clock_sample *sample) {
    fprintf(file, "{\"name\":\"clock sample\",\"cat\":\"gpu.calibration\",\"ph\":\"i\",\"s\":\"t\",\"pid\":%ld,\"tid\":2,\"ts\":%.3f,\"args\":{"
        "\"device_id\":%lu,\"host_before_ns\":\"%lu\",\"host_after_ns\":\"%lu\",\"device_tick\":\"%lu\",\"host_tick_ns\":\"%lu\",\"max_deviation_ns\":\"%lu\","
        "\"host_domain\":%u,\"timestamp_bits\":%u,\"timestamp_period_ns\":%.9g,\"result\":%d,\"valid\":%s}}",
        (long)getpid(), (double)(sample->host_after >= trace_origin ? sample->host_after - trace_origin : 0) / 1000.0,
        sample->device, sample->host_before, sample->host_after, sample->device_tick, sample->host_tick,
        sample->max_deviation, sample->host_domain, sample->timestamp_bits, sample->timestamp_period,
        sample->result, sample->result == 0 ? "true" : "false");
}

static void trace_source(FILE *file, const struct profile_source *source) {
    fputs("\"file\":", file); trace_string(file, source->file);
    fputs(",\"caller\":", file); trace_string(file, source->caller);
    fputs(",\"callee\":", file); trace_string(file, source->callee);
    fprintf(file, ",\"line\":%lu,\"column\":%lu,\"instruction\":%lu,\"call_started_ns\":\"%lu\",\"call_id\":%lu,\"parent_call_id\":%lu,\"origin_call_id\":%lu",
        source->line, source->column, source->instruction, source->call_started, source->call_id, source->parent_call_id, source->origin_call_id);
    fprintf(file, ",\"logical_lane\":%lu,\"start_carrier\":\"%lu\"", source->lane, source->start_carrier);
}

static void trace_host(FILE *file, const struct profile_host_event *event) {
    const unsigned long start = event->source.call_started;
    fputs("{\"name\":", file); trace_string(file, event->source.callee);
    fprintf(file, ",\"cat\":\"host.call\",\"ph\":\"X\",\"pid\":%ld,\"tid\":%lu,\"ts\":%.3f,\"dur\":%.3f,\"args\":{",
        (long)getpid(), event->source.lane, (double)(start - trace_origin) / 1000.0, (double)(event->end - start) / 1000.0);
    trace_source(file, &event->source);
    fprintf(file, ",\"end_carrier\":\"%lu\",\"host_end_ns\":\"%lu\"}}", event->carrier, event->end);
}

static void trace_gpu_dispatch(FILE *file, const struct profile_gpu_event *g) {
    fputs("{\"name\":", file); trace_string(file, g->entry);
    /* Device ticks are not calibrated to the host clock. Show the completion
     * observation as an instant on a separate host lane, and preserve exact
     * device ticks for a reconciler rather than inventing a device interval. */
    fprintf(file, ",\"cat\":\"%s\",\"ph\":\"i\",\"s\":\"t\",\"pid\":%ld,\"tid\":1,\"ts\":%.3f,\"args\":{",
        g->native_metal ? "gpu.metal.command" : "gpu.dispatch", (long)getpid(), (double)(g->completed_at >= trace_origin ? g->completed_at - trace_origin : 0) / 1000.0);
    trace_source(file, &g->source);
    fprintf(file, ",\"device_id\":%lu,\"stage\":%u,\"submission_id\":%lu,\"command_id\":%lu,\"pipeline_id\":%lu,\"shader_hash\":\"%016lx\",\"queued_ns\":\"%lu\",\"credit_started_ns\":\"%lu\",\"credit_finished_ns\":\"%lu\",\"credit_park_ns\":\"%lu\",\"credit_park_count\":%u,\"credit_initial_count\":%u,\"credit_initial_shared\":%u,\"credit_initial_chain\":%u,\"credit_limit\":%u,\"reserved_ns\":\"%lu\",\"recording_started_ns\":\"%lu\",\"recorded_ns\":\"%lu\",\"queue_entered_ns\":\"%lu\",\"queue_locked_ns\":\"%lu\",\"accepted_ns\":\"%lu\",\"fence_wait_started_ns\":\"%lu\",\"completed_ns\":\"%lu\",\"groups_x\":%u,\"groups_y\":%u,\"workgroup_width\":%u,\"push\":[%u,%u,%u,%u],\"indirect\":%s,\"classifier_outcome\":%d,\"debug_labeled\":%s,\"command_named\":%s,\"matrix_cache_hit\":%d,\"matrix_cache_inserted\":%d,\"matrix_cache_evicted\":%d,\"matrix_calibration\":%d,\"matrix_stale\":%d,\"valid_ticks\":%s,\"first_tick\":\"%lu\",\"last_tick\":\"%lu\",\"timestamp_bits\":%u,\"timestamp_period_ns\":%.9g,\"metal_gpu_start_ns\":\"%llu\",\"metal_gpu_end_ns\":\"%llu\",\"metal_right_transposed\":%s,\"metal_left_transposed\":%s",
        g->device, g->stage, g->submission, g->command, g->pipeline, g->shader_hash,
        g->queued_at, g->credit.started, g->credit.finished, g->credit.park_ns,
        g->credit.park_count, g->credit.initial_count, g->credit.initial_shared, g->credit.initial_chain, g->credit.limit,
        g->reserved_at, g->recording_started_at, g->recorded_at,
        g->queue_entered_at, g->queue_locked_at, g->accepted_at, g->fence_wait_started_at, g->completed_at,
        g->groups_x, g->groups_y, g->workgroup_width, g->push[0], g->push[1], g->push[2], g->push[3],
        g->indirect ? "true" : "false", g->classifier_outcome, g->debug_labeled ? "true" : "false", g->command_named ? "true" : "false", g->matrix_cache_hit, g->matrix_cache_inserted, g->matrix_cache_evicted, g->matrix_calibration, g->matrix_stale, g->valid_ticks ? "true" : "false", g->first_tick, g->last_tick, g->timestamp_bits, g->timestamp_period,
        (unsigned long long)g->metal_gpu_start_ns, (unsigned long long)g->metal_gpu_end_ns,
        g->metal_right_transposed ? "true" : "false", g->metal_left_transposed ? "true" : "false");
    if (g->classifier_elements_per_thread) {
        fprintf(file, ",\"classifier_algorithm\":\"%s\",\"elements_per_thread\":%u",
            g->classifier_elements_per_thread == 4 ? "packed_uint4" : "scalar", g->classifier_elements_per_thread);
    }
    if (g->native_metal) {
        fprintf(file, ",\"metal_command_start_ns\":\"%llu\",\"metal_command_end_ns\":\"%llu\",\"metal_command_stage_count\":%u",
            (unsigned long long)g->metal_command_start_ns, (unsigned long long)g->metal_command_end_ns, g->metal_command_stage_count);
        const struct profile_metal_observation *m = &g->metal;
        fprintf(file, ",\"metal_host\":{\"indirect_alloc_ns\":\"%lu\",\"buffer_export_ns\":\"%lu\","
            "\"classifier_resources_ns\":\"%lu\",\"generated_prepare_ns\":\"%lu\",\"mps_prepare_ns\":\"%lu\","
            "\"classifier_submit_ns\":\"%lu\",\"final_submit_ns\":\"%lu\",\"classifier_ready_ns\":\"%lu\","
            "\"admission_readback_ns\":\"%lu\",\"commit_ns\":\"%lu\",\"commit_returned_ns\":\"%lu\","
            "\"metal_completed_ns\":\"%lu\",\"mps_cache_hit\":%d}",
            m->indirect_alloc_ns, m->buffer_export_ns, m->classifier_resources_ns, m->generated_prepare_ns,
            m->mps_prepare_ns, m->classifier_submit_ns, m->final_submit_ns, m->classifier_ready_at,
            m->admission_readback_ns, m->commit_at, m->commit_returned_at, m->metal_completed_at, m->mps_cache_hit);
    }
    fputs("}}", file);
}

int linea_profile_close(void) {
    const unsigned long end = profile_clock();
    pthread_mutex_lock(&trace_lock);
    FILE *file = trace_file;
    trace_file = NULL;
    atomic_store(&trace_host_scopes, 0);
    if (!file) { pthread_mutex_unlock(&trace_lock); return 1; }
    fputs("{\"traceEvents\":[\n", file);
    for (unsigned long i = 0; i < trace_count; ++i) {
        if (i) fputs(",\n", file);
        trace_host(file, &trace_events[i]);
    }
    for (unsigned long i = 0; i < trace_gpu_count; ++i) {
        if (trace_count || i) fputs(",\n", file);
        trace_gpu_dispatch(file, &trace_gpu_events[i]);
    }
    for (unsigned long i = 0; i < trace_clock_count; ++i) {
        if (trace_count || trace_gpu_count || i) fputs(",\n", file);
        trace_clock_sample(file, &trace_clocks[i]);
    }
    if (trace_count || trace_gpu_count || trace_clock_count) fputs(",\n", file);
    const struct profile_host_event whole = { .source = { .callee = "program", .call_started = trace_origin },
        .end = end >= trace_origin ? end : trace_origin, .carrier = (unsigned long)(uintptr_t)pthread_self() };
    trace_host(file, &whole);
    const size_t event_storage = (trace_events ? trace_capacity * sizeof(*trace_events) : 0) +
        (trace_gpu_events ? trace_capacity * sizeof(*trace_gpu_events) : 0) +
        (trace_clocks ? trace_clock_capacity * sizeof(*trace_clocks) : 0) +
        (trace_devices ? trace_device_capacity * sizeof(*trace_devices) : 0);
    const size_t populated_storage = trace_count * sizeof(*trace_events) +
        trace_gpu_count * sizeof(*trace_gpu_events) + trace_clock_count * sizeof(*trace_clocks) +
        trace_device_count * sizeof(*trace_devices);
    fprintf(file, "\n],\"displayTimeUnit\":\"ns\",\"linea\":{\"schema\":2,\"runtime_gpu_only\":%s,\"runtime_summary_only\":%s,\"gpu_requested\":%s,\"gpu_timestamps_requested\":%s,\"host_clock\":\"monotonic\",\"device_clock_calibrated\":false,\"classifier_readback\":%s,\"clock_calibration_samples\":%lu,\"clock_calibration_failures\":%lu,\"dropped_clock_samples\":%lu,\"dropped_events\":%lu,\"dropped_host_events\":%lu,\"dropped_gpu_events\":%lu,\"capacity\":%lu,\"event_storage_bytes\":%zu,\"populated_event_bytes\":%zu,\"shader_images\":%s,\"gpu_devices\":[", trace_runtime_gpu_only ? "true" : "false", trace_summary_only ? "true" : "false", profile_gpu_enabled() ? "true" : "false", profile_timestamps_enabled() ? "true" : "false", profile_classifier_enabled() ? "true" : "false", trace_clock_valid, trace_clock_count - trace_clock_valid, trace_clock_dropped, trace_dropped + trace_gpu_dropped, trace_dropped, trace_gpu_dropped, trace_capacity, event_storage, populated_storage, trace_shaders);
    for (unsigned long i = 0; i < trace_device_count; ++i) {
        if (i) fputc(',', file);
        trace_device(file, &trace_devices[i]);
    }
    fputc(']', file);
    if (trace_executable[0]) fprintf(file, ",\"executable_sha256\":\"%s\"", trace_executable);
    fputs("}}\n", file);
    int failed = ferror(file);
    if (fclose(file) != 0) failed = 1;
    // Publish a complete file once. A competing writer keeps its destination.
    if (trace_runtime_gpu_only && runtime_profile_error) failed = 1;
    if (!failed && linea_publish_at(trace_parent,
            (unsigned long)(uintptr_t)trace_staging, strlen(trace_staging) + 1,
            (unsigned long)(uintptr_t)trace_path, strlen(trace_path) + 1, 0) != 0) failed = 1;
    if (failed) unlinkat(trace_parent, trace_staging, 0);
    if (close(trace_parent) != 0) failed = 1;
    trace_parent = -1;
    free(trace_path); trace_path = NULL;
    trace_staging[0] = 0;
    free(trace_events); trace_events = NULL;
    free(trace_gpu_events); trace_gpu_events = NULL;
    free(trace_clocks); trace_clocks = NULL;
    free(trace_devices); trace_devices = NULL;
    atomic_store(&trace_gpu, 0);
    atomic_store(&trace_timestamps, 0);
    atomic_store(&trace_credit_limit, 0);
    atomic_store(&trace_classifier, 0);
    atomic_store(&trace_labels, 0);
    pthread_mutex_unlock(&trace_lock);
    if (failed) fputs("linea profile: cannot finish trace\n", stderr);
    return failed != 0;
}
