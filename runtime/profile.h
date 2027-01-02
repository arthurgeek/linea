#ifndef LINEA_PROFILE_H
#define LINEA_PROFILE_H

#include <stdint.h>

/* The compiler calls these only in a profiling executable. Strings have
 * static lifetime. Begin returns an invocation identity (zero if omitted),
 * which end settles on the same logical continuation. */
int linea_profile_open(const char *path, int gpu, const char *shader_manifest);
unsigned long linea_profile_begin(const char *file, const char *caller, const char *callee,
    unsigned long line, unsigned long column, unsigned long instruction);
void linea_profile_end(unsigned long identity, const char *file, const char *caller,
    const char *callee, unsigned long line, unsigned long column, unsigned long instruction);
int linea_profile_close(void);
int linea_profile_finish_runtime(int status);
unsigned long linea_profile_enabled(void);
uint64_t linea_profile_record_executable(uint64_t first, uint64_t second, uint64_t third, uint64_t fourth);
unsigned long linea_profile_capture_origin(void);
unsigned long linea_profile_link_origin(unsigned long origin);

/* Internal runtime interface; each producer captures its own source before
 * it may wait or hand work to a worker. No worker reads the caller's TLS. */
struct profile_source {
    const char *file, *caller, *callee;
    unsigned long line, column, instruction, call_started, call_id, parent_call_id, origin_call_id;
    unsigned long lane, start_carrier;
};
struct profile_credit_observation {
    unsigned long started, finished, park_ns;
    uint32_t park_count, initial_count, initial_shared, initial_chain, limit;
};
/* Captured only for mixed-provider submissions. These host-clock
 * observations describe preparation and handoff, not device execution. */
struct profile_metal_observation {
    unsigned long indirect_alloc_ns, buffer_export_ns, classifier_resources_ns;
    unsigned long generated_prepare_ns, mps_prepare_ns, classifier_submit_ns, final_submit_ns;
    unsigned long classifier_ready_at, admission_readback_ns, commit_at, commit_returned_at, metal_completed_at;
    int mps_cache_hit;
};
struct profile_gpu_event {
    struct profile_source source;
    const char *entry;
    unsigned long device, submission, command, pipeline, shader_hash;
    unsigned long queued_at, reserved_at, recording_started_at, recorded_at;
    unsigned long queue_entered_at, queue_locked_at, accepted_at, fence_wait_started_at, completed_at;
    struct profile_credit_observation credit;
    struct profile_metal_observation metal;
    unsigned long first_tick, last_tick;
    uint64_t metal_gpu_start_ns, metal_gpu_end_ns;
    uint64_t metal_command_start_ns, metal_command_end_ns;
    uint32_t metal_command_stage_count, classifier_elements_per_thread;
    uint32_t stage, timestamp_bits, groups_x, groups_y, workgroup_width, push[4];
    double timestamp_period;
    int valid_ticks, indirect, classifier_outcome, debug_labeled, command_named, native_metal, metal_right_transposed, metal_left_transposed;
    int matrix_cache_hit, matrix_cache_inserted, matrix_cache_evicted, matrix_calibration, matrix_stale;
};
/* Device metadata is copied once at open. The process-local identity joins
 * it to dispatches; physical identifiers remain separate from that key. */
struct profile_device_storage {
    uint64_t allocated_bytes, live_bytes, peak_allocated_bytes, peak_live_bytes;
    uint64_t allocations, reuses, reused_bytes, peak_active_submissions;
    uint64_t host_reads, host_read_bytes, host_writes, host_write_bytes;
    int overflow;
};
/* Compact provenance counts preserve the actual provider-stage outcomes
 * without retaining the per-command timeline. Unknown admission is distinct
 * from strict fallback and disqualifies a complete classified count. */
enum profile_provider_stage {
    profile_classify_ordered, profile_classify_accelerated,
    profile_product_mps, profile_metal_barrier, profile_product_tiled,
    profile_product_portable, profile_product_row, profile_product_seeded,
    profile_provider_stage_count,
};
struct profile_provider_summary {
    uint64_t stage[profile_provider_stage_count][3];
    uint64_t observed_events;
};
struct profile_device_identity {
    unsigned long device;
    uint64_t metal_registry_id;
    uint32_t vulkan_physical_count, vulkan_vendor_id, vulkan_device_id;
    unsigned char vulkan_uuid[16];
    char name[256], metal_name[256];
    int native_metal;
    int requested_matrix_provider; /* 0 auto, 1 MPS, 2 Vulkan, 3 generated Metal */
    int resolved_matrix_provider; /* same codes; actual enabled provider preference */
    int float32_mode; /* 0 software, 1 guarded, 2 native */
    int requested_float32_mode; /* 0 auto, 1 software, 2 guarded */
    int storage_complete;
    struct profile_device_storage storage;
    struct profile_provider_summary provider;
};
/* A raw cross-clock observation, not an aligned dispatch interval. The host
 * bracket conservatively bounds the time of the device/host sample. */
struct profile_clock_sample {
    unsigned long device, host_before, host_after, device_tick, host_tick, max_deviation;
    uint32_t host_domain, timestamp_bits;
    double timestamp_period;
    int result;
};
/* Optional GPU-only capture of an ordinary executable, without compiler call hooks. */
int profile_runtime_gpu_open(void);
int profile_gpu_enabled(void);
int profile_timestamps_enabled(void);
uint32_t profile_submission_credit_limit(void);
int profile_labels_enabled(void);
int profile_classifier_enabled(void);
unsigned long profile_clock(void);
unsigned long profile_identity(void);
struct profile_source profile_source_capture(void);
void profile_gpu_record(const struct profile_gpu_event *event);
void profile_device_record(const struct profile_device_identity *device);
void profile_device_metal(unsigned long device, uint64_t registry_id, const char *name);
void profile_device_storage_final(unsigned long device, const struct profile_device_storage *storage);
void profile_clock_record(const struct profile_clock_sample *sample);
void profile_omit(unsigned long count);

#endif
