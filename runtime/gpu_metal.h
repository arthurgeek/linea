#ifndef LINEA_GPU_METAL_H
#define LINEA_GPU_METAL_H

#include <stdint.h>
#include <stddef.h>

/* Optional native matrix provider. Metal objects are exported by the Vulkan
 * device; this provider neither allocates tensor storage nor observes it on
 * the host. The caller owns buffer pins, eligibility and queue ordering. */
struct linea_metal_device;
struct linea_metal_command;

struct linea_metal_device *linea_metal_open(void *device, void *event, int *failure);
void linea_metal_close(struct linea_metal_device *device);

/* Standalone native backend primitives. The shared GPU runtime owns device,
 * buffer, pipeline and command lifetimes and checks graph dependencies. The
 * native device never imports Vulkan storage. All transfers are explicit,
 * and only legal once the shared runtime has settled conflicting work. */
struct linea_metal_device *linea_metal_open_default(int *failure);
uint64_t linea_metal_max_buffer_length(struct linea_metal_device *device);
int linea_metal_memory_observation(struct linea_metal_device *device, uint64_t *allocated, uint64_t *recommended);
/* Physical identity of the actual retained Metal device, sampled outside dispatch. */
uint64_t linea_metal_device_identity(struct linea_metal_device *device, char *name, size_t capacity);
/* Return one for a qualified profile, zero for an unsupported profile, or
 * a negative error if the probe itself could not complete. */
int linea_metal_guarded_float32_supported(struct linea_metal_device *device);
void *linea_metal_buffer_contents(struct linea_metal_device *device, void *buffer);
void *linea_metal_buffer_new(struct linea_metal_device *device, uint64_t bytes);
void linea_metal_native_object_drop(struct linea_metal_device *device, void *object);
int linea_metal_buffer_write(struct linea_metal_device *device, void *buffer,
    uint64_t offset, const void *data, uint64_t bytes);
int linea_metal_buffer_read(struct linea_metal_device *device, void *buffer,
    uint64_t offset, void *data, uint64_t bytes);
/* Borrow the qualified SIMD-group product pipeline; the device owns it.
 * The caller serializes the first request. */
/* On refusal, failure distinguishes unavailable capability from a host
 * allocation failure. Only an unavailable capability permits another plan. */
void *linea_metal_matrix_pipeline(struct linea_metal_device *device, int *failure);
void *linea_metal_pipeline_new(struct linea_metal_device *device, const char *source,
    uint64_t source_bytes, const char *entry, int *failure);
struct linea_metal_binding {
    void *buffer;
    uint64_t offset, bytes;
    uint32_t index;
};
/* Each dispatch names its own pipeline and resource bindings. A batch is
 * encoded in one retained command buffer, with distinct ordered encoders
 * so shared-buffer dependencies are tracked by Metal. An optional indirect
 * argument range is written by an earlier qualified device dispatch. */
struct linea_metal_dispatch {
    void *pipeline;
    const struct linea_metal_binding *bindings;
    uint32_t binding_count;
    const void *push;
    uint32_t push_bytes, push_index;
    uint32_t groups[3], width;
    void *indirect_buffer;
    uint64_t indirect_offset;
    const char *label;
};
struct linea_metal_command *linea_metal_batch_prepare(struct linea_metal_device *device,
    const struct linea_metal_dispatch *dispatches, uint32_t count, const char *label);
struct linea_metal_command *linea_metal_dispatch_prepare(struct linea_metal_device *device,
    void *pipeline, const struct linea_metal_binding *bindings, uint32_t binding_count,
    const void *push, uint32_t push_bytes, uint32_t push_index,
    const uint32_t groups[3], uint32_t width, const char *label);

/* Optional resident MPS product plan. The shared runtime must establish
 * numerical eligibility under the accelerated binary32 contract before
 * publishing a result. Serialize use of a plan while encoding. The
 * plan describes dense row-major independent planes with optional input
 * transposes. A refused plan leaves the portable provider available. */
struct linea_metal_mps_plan;
int linea_metal_enable_mps(struct linea_metal_device *device);
struct linea_metal_mps_plan *linea_metal_mps_plan_new(struct linea_metal_device *device,
    uint32_t batches, uint32_t rows, uint32_t inner, uint32_t columns,
    uint32_t transpose_left, uint32_t transpose_right, int *failure);
void linea_metal_mps_plan_drop(struct linea_metal_mps_plan *plan);
struct linea_metal_command *linea_metal_mps_prepare(struct linea_metal_mps_plan *plan,
    void *left, uint64_t left_offset, void *right, uint64_t right_offset,
    void *output, uint64_t output_offset, const char *label);
/* Encode classifier, provisional MPS product and conditional ordered
 * fallback as one unpublished command. Rejected products are overwritten. */
struct linea_metal_command *linea_metal_mps_classified_prepare(struct linea_metal_mps_plan *plan,
    void *left, uint64_t left_offset, void *right, uint64_t right_offset,
    void *output, uint64_t output_offset, const struct linea_metal_dispatch *classifier,
    const struct linea_metal_dispatch *fallback, const char *label);
struct linea_metal_command *linea_metal_mps_prepare_timeline(struct linea_metal_mps_plan *plan,
    void *left, uint64_t left_offset, void *right, uint64_t right_offset,
    void *output, uint64_t output_offset, uint64_t wait_value, uint64_t signal_value,
    const char *label, int *named);

struct linea_metal_command *linea_metal_matrix_prepare(struct linea_metal_device *device,
    void *left, uint64_t left_offset, void *right, uint64_t right_offset,
    void *output, uint64_t output_offset, void *arguments, uint64_t arguments_offset,
    const uint32_t dimensions[5], uint64_t wait_value, uint64_t signal_value,
    const char *label, int *named);
void linea_metal_command_commit(struct linea_metal_command *command);
/* Observe terminal completion before releasing tensor pins. A missing
 * timeline signal is advanced so a dependent Vulkan wait can settle, and
 * the command reports failure regardless of the Metal status. */
int linea_metal_command_wait(struct linea_metal_command *command);
/* Metal command-buffer GPU times are raw system-time observations, not
 * timestamps in the Vulkan query clock domain. Zero denotes unavailable. */
void linea_metal_command_times(struct linea_metal_command *command, uint64_t *start, uint64_t *end);
uint64_t linea_metal_shader_hash(void);
void linea_metal_command_drop(struct linea_metal_command *command);

#endif
