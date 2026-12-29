/* The explicit CPU-only build implements the canonical GPU ABI without
 * acquiring resources or substituting CPU execution. */
#include "gpu.h"
#include <errno.h>

long linea_gpu_open(void) {
    return -ENODEV;
}

long linea_gpu_open_backend(unsigned long request) {
    if (request > LINEA_GPU_BACKEND_VULKAN) return -EINVAL;
    return -ENODEV;
}

void linea_gpu_close(unsigned long device) {
    (void)device;
}

/* No physical identity can be established without a device. */
uint64_t linea_gpu_execution_identity(unsigned long device, unsigned long field) {
    (void)device;
    (void)field;
    return 0;
}

long linea_gpu_storage_observation(unsigned long device, unsigned long words_at, unsigned long count) {
    (void)device;
    (void)words_at;
    (void)count;
    return -ENODEV;
}

int linea_gpu_supports_int64(unsigned long device) {
    (void)device;
    return 0;
}

long linea_gpu_buffer_new(unsigned long device, unsigned long bytes) {
    (void)device;
    (void)bytes;
    return -ENODEV;
}

void linea_gpu_buffer_drop(unsigned long buffer) {
    (void)buffer;
}

unsigned long linea_gpu_buffers_share_device(unsigned long first, unsigned long second) {
    (void)first;
    (void)second;
    return 0;
}

unsigned long linea_gpu_buffer_matches_device(unsigned long buffer, unsigned long device) {
    (void)buffer;
    (void)device;
    return 0;
}

long linea_gpu_buffer_write(unsigned long buffer, const void *source, unsigned long bytes) {
    (void)buffer;
    (void)source;
    (void)bytes;
    return -ENODEV;
}

long linea_gpu_buffer_read(unsigned long buffer, void *destination, unsigned long bytes) {
    (void)buffer;
    (void)destination;
    (void)bytes;
    return -ENODEV;
}

long linea_gpu_submit(unsigned long input, unsigned long output, const void *image, unsigned long image_bytes, unsigned long count) {
    (void)input;
    (void)output;
    (void)image;
    (void)image_bytes;
    (void)count;
    return -ENODEV;
}

long linea_gpu_submission_retain_output(unsigned long submission, unsigned long buffer) {
    (void)submission;
    (void)buffer;
    return -ENODEV;
}

long linea_gpu_ready(unsigned long buffer) {
    (void)buffer;
    return -ENODEV;
}

long linea_gpu_wait(unsigned long submission) {
    (void)submission;
    return -ENODEV;
}

void linea_gpu_submission_drop(unsigned long submission) {
    (void)submission;
}

long linea_gpu_buffer_like(unsigned long buffer) {
    (void)buffer;
    return -ENODEV;
}

unsigned long linea_gpu_matrix_padding(unsigned long buffer, unsigned long kernel, unsigned long batches,
                                     unsigned long rows, unsigned long inner, unsigned long columns) {
    (void)buffer;
    (void)kernel;
    (void)batches;
    (void)rows;
    (void)inner;
    (void)columns;
    return 0;
}

long linea_gpu_buffer_sized_like(unsigned long input, unsigned long bytes) {
    (void)input;
    (void)bytes;
    return -ENODEV;
}

long linea_gpu_result_buffer_sized_like(unsigned long input, unsigned long bytes) {
    (void)input;
    (void)bytes;
    return -ENODEV;
}

long linea_gpu_upload(unsigned long buffer, unsigned long at, unsigned long bytes) {
    (void)buffer;
    (void)at;
    (void)bytes;
    return -ENODEV;
}

long linea_gpu_download_owned(unsigned long buffer, unsigned long bytes) {
    (void)buffer;
    (void)bytes;
    return -ENODEV;
}

long linea_gpu_download_into(unsigned long buffer, unsigned long at, unsigned long bytes) {
    (void)buffer;
    (void)at;
    (void)bytes;
    return -ENODEV;
}

long linea_gpu_upload_bool(unsigned long buffer, unsigned long at, unsigned long count) {
    (void)buffer;
    (void)at;
    (void)count;
    return -ENODEV;
}

long linea_gpu_download_bool_into(unsigned long buffer, unsigned long at, unsigned long count) {
    (void)buffer;
    (void)at;
    (void)count;
    return -ENODEV;
}

long linea_gpu_download_bool_owned(unsigned long buffer, unsigned long count) {
    (void)buffer;
    (void)count;
    return -ENODEV;
}

long linea_gpu_map(unsigned long input, unsigned long output, unsigned long kernel, unsigned long count) {
    (void)input;
    (void)output;
    (void)kernel;
    (void)count;
    return -ENODEV;
}

long linea_gpu_pipeline_batch(unsigned long predecessor, unsigned long input, unsigned long *output,
                              unsigned long *output_bytes, unsigned long stages_at, unsigned long *offered,
                              unsigned long count) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)output_bytes;
    (void)stages_at;
    (void)offered;
    (void)count;
    return -ENODEV;
}

long linea_gpu_map_after(unsigned long predecessor, unsigned long input, unsigned long output,
                         unsigned long kernel, unsigned long count, unsigned long use_uniform,
                         unsigned long uniform_bits) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)kernel;
    (void)count;
    (void)use_uniform;
    (void)uniform_bits;
    return -ENODEV;
}
int linea_gpu_row_softmax_available(unsigned long input, unsigned long width) {
    (void)input; (void)width;
    return 0;
}
long linea_gpu_row_softmax_retained(unsigned long predecessor, unsigned long mask_predecessor,
                                  unsigned long input, unsigned long mask, unsigned long output, unsigned long kernel, unsigned long width, unsigned long explicit_mask) {
    (void)predecessor; (void)mask_predecessor; (void)input; (void)mask; (void)output; (void)kernel; (void)width; (void)explicit_mask;
    return -ENODEV;
}
long linea_gpu_uniform_zip_program(unsigned long inputs_at, unsigned long input_count,
        unsigned long destinations_at, unsigned long destination_count,
        unsigned long stages_at, unsigned long stage_count) {
    (void)inputs_at; (void)input_count; (void)destinations_at; (void)destination_count;
    (void)stages_at; (void)stage_count;
    return -ENODEV;
}

long linea_gpu_uniform_map_group(unsigned long descriptors_at, unsigned long count) {
    (void)descriptors_at; (void)count;
    return -ENODEV;
}

long linea_gpu_finite_accumulate_group(unsigned long flag, unsigned long descriptors_at, unsigned long pairs) {
    (void)flag; (void)descriptors_at; (void)pairs;
    return -ENODEV;
}

long linea_gpu_row_softmax_adjoint_retained(unsigned long predecessor, unsigned long probability_predecessor,
        unsigned long input, unsigned long probability, unsigned long output, unsigned long kernel, unsigned long width) {
    (void)predecessor; (void)probability_predecessor; (void)input; (void)probability;
    (void)output; (void)kernel; (void)width;
    return -ENODEV;
}
int linea_gpu_finite_pair_available(unsigned long left, unsigned long right, unsigned long count, unsigned long lanes) {
    (void)left; (void)right; (void)count; (void)lanes;
    return 0;
}
int linea_gpu_finite_accumulate_available(unsigned long left, unsigned long right, unsigned long count, unsigned long lanes) {
    (void)left; (void)right; (void)count; (void)lanes;
    return 0;
}
long linea_gpu_finite_pair_retained(unsigned long predecessor, unsigned long right_predecessor,
        unsigned long input, unsigned long right, unsigned long output, unsigned long count, unsigned long lanes) {
    (void)predecessor; (void)right_predecessor; (void)input; (void)right; (void)output; (void)count; (void)lanes;
    return -ENODEV;
}
long linea_gpu_finite_accumulate_retained(unsigned long predecessor, unsigned long right_predecessor,
        unsigned long input, unsigned long right, unsigned long output, unsigned long count, unsigned long lanes) {
    (void)predecessor; (void)right_predecessor; (void)input; (void)right; (void)output; (void)count; (void)lanes;
    return -ENODEV;
}
int linea_gpu_gradient_peak_available(unsigned long input, unsigned long count, unsigned long columns) {
    (void)input; (void)count; (void)columns;
    return 0;
}
long linea_gpu_gradient_peak_retained(unsigned long predecessor, unsigned long input, unsigned long output,
        unsigned long count, unsigned long columns, unsigned long stage) {
    (void)predecessor; (void)input; (void)output; (void)count; (void)columns; (void)stage;
    return -ENODEV;
}
int linea_gpu_row_layer_norm_available(unsigned long input, unsigned long kernel,
                                      unsigned long rows, unsigned long width, unsigned long epsilon) {
    (void)input; (void)kernel; (void)rows; (void)width; (void)epsilon;
    return 0;
}
long linea_gpu_row_layer_norm_retained(unsigned long predecessor, unsigned long right_predecessor,
        unsigned long input, unsigned long right, unsigned long output, unsigned long kernel,
        unsigned long rows, unsigned long width, unsigned long scalar, unsigned long stage) {
    (void)predecessor; (void)right_predecessor; (void)input; (void)right; (void)output; (void)kernel;
    (void)rows; (void)width; (void)scalar; (void)stage;
    return -ENODEV;
}
long linea_gpu_map_split_retained(unsigned long predecessor, unsigned long input,
                                  unsigned long output, unsigned long second,
                                  unsigned long kernel, unsigned long count) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)second;
    (void)kernel;
    (void)count;
    return -ENODEV;
}
long linea_gpu_map_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                         unsigned long kernel, unsigned long count, unsigned long use_uniform,
                         unsigned long uniform_bits) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)kernel;
    (void)count;
    (void)use_uniform;
    (void)uniform_bits;
    return -ENODEV;
}

long linea_gpu_reduce(unsigned long input, unsigned long output, unsigned long kernel, unsigned long count, unsigned long initial_bits) {
    (void)input;
    (void)output;
    (void)kernel;
    (void)count;
    (void)initial_bits;
    return -ENODEV;
}

long linea_gpu_matmul(unsigned long left, unsigned long right, unsigned long output, unsigned long kernel, unsigned long rows, unsigned long inner, unsigned long columns) {
    (void)left;
    (void)right;
    (void)output;
    (void)kernel;
    (void)rows;
    (void)inner;
    (void)columns;
    return -ENODEV;
}

long linea_gpu_reduce_after(unsigned long predecessor, unsigned long input, unsigned long output,
                            unsigned long kernel, unsigned long count, unsigned long initial_bits) {
    (void)predecessor;
    return linea_gpu_reduce(input, output, kernel, count, initial_bits);
}

long linea_gpu_batched_matmul(unsigned long left, unsigned long right, unsigned long output,
                              unsigned long kernel, unsigned long batches, unsigned long rows,
                              unsigned long inner, unsigned long columns) {
    (void)batches;
    return linea_gpu_matmul(left, right, output, kernel, rows, inner, columns);
}

long linea_gpu_batched_matmul_join(unsigned long left_pending, unsigned long right_pending,
                                  unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns) {
    (void)left_pending;
    (void)right_pending;
    return linea_gpu_batched_matmul(left, right, output, kernel, batches, rows, inner, columns);
}

long linea_gpu_batched_matmul_retained_pair(unsigned long left_pending, unsigned long right_pending,
                                  unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns) {
    (void)left_pending;
    (void)right_pending;
    return linea_gpu_batched_matmul(left, right, output, kernel, batches, rows, inner, columns);
}
long linea_gpu_batched_matmul_rhs_transposed_join(unsigned long left_pending, unsigned long right_pending,
                                  unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns, unsigned long retained_pair) {
    (void)retained_pair;
    return linea_gpu_batched_matmul_join(left_pending, right_pending, left, right, output, kernel, batches, rows, inner, columns);
}


long linea_gpu_batched_matmul_policy(unsigned long left_pending, unsigned long right_pending,
                                  unsigned long left, unsigned long right, unsigned long output,
                                  unsigned long kernel, unsigned long batches, unsigned long rows,
                                  unsigned long inner, unsigned long columns, unsigned long flags) {
    (void)left_pending; (void)right_pending; (void)flags;
    return linea_gpu_batched_matmul(left, right, output, kernel, batches, rows, inner, columns);
}

long linea_gpu_matmul_after(unsigned long predecessor, unsigned long left, unsigned long right,
                            unsigned long output, unsigned long kernel, unsigned long rows,
                            unsigned long inner, unsigned long columns) {
    (void)predecessor;
    return linea_gpu_matmul(left, right, output, kernel, rows, inner, columns);
}

long linea_gpu_matmul_join(unsigned long left_pending, unsigned long right_pending,
                           unsigned long left, unsigned long right, unsigned long output,
                           unsigned long kernel, unsigned long rows, unsigned long inner,
                           unsigned long columns) {
    (void)left_pending;
    (void)right_pending;
    return linea_gpu_matmul(left, right, output, kernel, rows, inner, columns);
}
long linea_gpu_matmul_retained_pair(unsigned long left_pending, unsigned long right_pending,
                           unsigned long left, unsigned long right, unsigned long output,
                           unsigned long kernel, unsigned long rows, unsigned long inner,
                           unsigned long columns) {
    (void)left_pending;
    (void)right_pending;
    return linea_gpu_matmul(left, right, output, kernel, rows, inner, columns);
}

long linea_gpu_map_uniform(unsigned long input, unsigned long output, unsigned long kernel, unsigned long count, unsigned long uniform_bits) {
    (void)input;
    (void)output;
    (void)kernel;
    (void)count;
    (void)uniform_bits;
    return -ENODEV;
}

long linea_gpu_zip(unsigned long left, unsigned long right, unsigned long output, unsigned long kernel, unsigned long count) {
    (void)left;
    (void)right;
    (void)output;
    (void)kernel;
    (void)count;
    return -ENODEV;
}

long linea_gpu_zip_after(unsigned long predecessor, unsigned long left, unsigned long right,
                         unsigned long output, unsigned long kernel, unsigned long count) {
    (void)predecessor;
    return linea_gpu_zip(left, right, output, kernel, count);
}

long linea_gpu_zip_rows_join(unsigned long left_pending, unsigned long right_pending,
                             unsigned long left, unsigned long right, unsigned long output,
                             unsigned long kernel, unsigned long count, unsigned long width) {
    (void)width;
    return linea_gpu_zip_join(left_pending, right_pending, left, right, output, kernel, count);
}

long linea_gpu_zip_rows_retained_pair(unsigned long left_pending, unsigned long right_pending,
                             unsigned long left, unsigned long right, unsigned long output,
                             unsigned long kernel, unsigned long count, unsigned long width) {
    return linea_gpu_zip_rows_join(left_pending, right_pending, left, right, output, kernel, count, width);
}

long linea_gpu_zip_columns_join(unsigned long left_pending, unsigned long right_pending,
                                unsigned long left, unsigned long right, unsigned long output,
                                unsigned long kernel, unsigned long count, unsigned long width, unsigned long retained) {
    (void)retained;
    return linea_gpu_zip_rows_join(left_pending, right_pending, left, right, output, kernel, count, width);
}

long linea_gpu_zip_uniform_shared(unsigned long common_pending, unsigned long first_pending,
        unsigned long second_pending, unsigned long common, unsigned long first, unsigned long second,
        unsigned long first_output, unsigned long second_output, unsigned long first_kernel,
        unsigned long second_kernel, unsigned long count, unsigned long first_scalar, unsigned long second_scalar) {
    (void)common_pending; (void)first_pending; (void)second_pending; (void)common; (void)first; (void)second;
    (void)first_output; (void)second_output; (void)first_kernel; (void)second_kernel;
    (void)count; (void)first_scalar; (void)second_scalar;
    return -ENODEV;
}

long linea_gpu_zip_uniform_chain(unsigned long first_pending, unsigned long second_pending,
        unsigned long late_pending, unsigned long first, unsigned long second, unsigned long late,
        unsigned long scratch, unsigned long output, unsigned long first_kernel, unsigned long second_kernel,
        unsigned long count, unsigned long first_scalar, unsigned long first_remaining, unsigned long second_scalars) {
    (void)first_pending; (void)second_pending; (void)late_pending; (void)first; (void)second; (void)late;
    (void)scratch; (void)output; (void)first_kernel; (void)second_kernel;
    (void)count; (void)first_scalar; (void)first_remaining; (void)second_scalars;
    return -ENODEV;
}

long linea_gpu_zip_uniform_join(unsigned long left_pending, unsigned long right_pending,
                                unsigned long left, unsigned long right, unsigned long output,
                                unsigned long kernel, unsigned long count, unsigned long scalar_bits) {
    (void)scalar_bits;
    return linea_gpu_zip_join(left_pending, right_pending, left, right, output, kernel, count);
}

long linea_gpu_zip_uniforms_join(unsigned long left_pending, unsigned long right_pending,
                                 unsigned long left, unsigned long right, unsigned long output,
                                 unsigned long kernel, unsigned long count, unsigned long uniform_count,
                                 unsigned long first_bits, unsigned long remaining_bits, unsigned long retained) {
    (void)uniform_count;
    (void)first_bits;
    (void)remaining_bits;
    (void)retained;
    return linea_gpu_zip_join(left_pending, right_pending, left, right, output, kernel, count);
}

long linea_gpu_zip_join(unsigned long left_pending, unsigned long right_pending,
                        unsigned long left, unsigned long right, unsigned long output,
                        unsigned long kernel, unsigned long count) {
    (void)left_pending;
    (void)right_pending;
    return linea_gpu_zip(left, right, output, kernel, count);
}
long linea_gpu_zip_retained_pair(unsigned long left_pending, unsigned long right_pending,
                        unsigned long left, unsigned long right, unsigned long output,
                        unsigned long kernel, unsigned long count) {
    (void)left_pending;
    (void)right_pending;
    return linea_gpu_zip(left, right, output, kernel, count);
}

long linea_gpu_outer_words(unsigned long columns, unsigned long rows, unsigned long output,
                           unsigned long kernel, unsigned long width, unsigned long height) {
    (void)columns;
    (void)rows;
    (void)output;
    (void)kernel;
    (void)width;
    (void)height;
    return -ENODEV;
}

long linea_gpu_gather_rows(unsigned long input, unsigned long output, unsigned long indices_at,
                           unsigned long index_count, unsigned long rows, unsigned long columns,
                           unsigned long element_bytes) {
    (void)input;
    (void)output;
    (void)indices_at;
    (void)index_count;
    (void)rows;
    (void)columns;
    (void)element_bytes;
    return -ENODEV;
}

long linea_gpu_gather_rows_after(unsigned long predecessor, unsigned long input, unsigned long output,
                                 unsigned long indices_at, unsigned long index_count, unsigned long rows,
                                 unsigned long columns, unsigned long element_bytes) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)indices_at;
    (void)index_count;
    (void)rows;
    (void)columns;
    (void)element_bytes;
    return -ENODEV;
}

long linea_gpu_gather_rows_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                                 unsigned long indices_at, unsigned long index_count, unsigned long rows,
                                 unsigned long columns, unsigned long element_bytes) {
    return linea_gpu_gather_rows_after(predecessor, input, output, indices_at, index_count, rows, columns, element_bytes);
}

long linea_gpu_indexed_columns(unsigned long predecessor, unsigned long input, unsigned long output,
                                unsigned long indices, unsigned long columns, unsigned long mode) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)indices;
    (void)columns;
    (void)mode;
    return -ENODEV;
}

long linea_gpu_scatter_add_rows(unsigned long predecessor, unsigned long input, unsigned long output,
                                unsigned long indices_at, unsigned long index_count, unsigned long rows,
                                unsigned long columns) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)indices_at;
    (void)index_count;
    (void)rows;
    (void)columns;
    return -ENODEV;
}
long linea_gpu_scatter_add_rows_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                                unsigned long indices_at, unsigned long index_count, unsigned long rows,
                                unsigned long columns) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)indices_at;
    (void)index_count;
    (void)rows;
    (void)columns;
    return -ENODEV;
}

long linea_gpu_store_words(unsigned long predecessor, unsigned long input,
                           unsigned long output, unsigned long first) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)first;
    return -ENODEV;
}

long linea_gpu_store_scalar_after(unsigned long predecessor, unsigned long input,
                                  unsigned long output, unsigned long index) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)index;
    return -ENODEV;
}

long linea_gpu_copy_strided(unsigned long input, unsigned long output, unsigned long shape_at,
                         unsigned long strides_at, unsigned long rank, unsigned long element_bytes, unsigned long first) {
    (void)input;
    (void)output;
    (void)shape_at;
    (void)strides_at;
    (void)rank;
    (void)element_bytes;
    (void)first;
    return -ENODEV;
}

long linea_gpu_broadcast_after(unsigned long predecessor, unsigned long input, unsigned long output,
                               unsigned long shape_at, unsigned long strides_at, unsigned long rank,
                               unsigned long element_bytes) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)shape_at;
    (void)strides_at;
    (void)rank;
    (void)element_bytes;
    return -ENODEV;
}
long linea_gpu_broadcast_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                               unsigned long shape_at, unsigned long strides_at, unsigned long rank,
                               unsigned long element_bytes) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)shape_at;
    (void)strides_at;
    (void)rank;
    (void)element_bytes;
    return -ENODEV;
}

long linea_gpu_reduce_axes(unsigned long input, unsigned long output, unsigned long kernel,
                           unsigned long input_shape_at, unsigned long kept_shape_at,
                           unsigned long rank, unsigned long initial_bits) {
    (void)input;
    (void)output;
    (void)kernel;
    (void)input_shape_at;
    (void)kept_shape_at;
    (void)rank;
    (void)initial_bits;
    return -ENODEV;
}

long linea_gpu_reduce_axes_after(unsigned long predecessor, unsigned long input, unsigned long output,
                                 unsigned long kernel, unsigned long input_shape_at, unsigned long kept_shape_at,
                                 unsigned long rank, unsigned long initial_bits) {
    (void)predecessor;
    return linea_gpu_reduce_axes(input, output, kernel, input_shape_at, kept_shape_at, rank, initial_bits);
}
long linea_gpu_reduce_axes_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                                 unsigned long kernel, unsigned long input_shape_at, unsigned long kept_shape_at,
                                 unsigned long rank, unsigned long initial_bits) {
    (void)predecessor;
    return linea_gpu_reduce_axes(input, output, kernel, input_shape_at, kept_shape_at, rank, initial_bits);
}

long linea_gpu_sum_softmax_weights(unsigned long input, unsigned long output, unsigned long kernel,
                                    unsigned long input_shape_at, unsigned long kept_shape_at, unsigned long rank) {
    return linea_gpu_reduce_axes(input, output, kernel, input_shape_at, kept_shape_at, rank, 0);
}

long linea_gpu_sum_softmax_weights_after(unsigned long predecessor, unsigned long input, unsigned long output, unsigned long kernel,
                                    unsigned long input_shape_at, unsigned long kept_shape_at, unsigned long rank) {
    (void)predecessor;
    return linea_gpu_reduce_axes(input, output, kernel, input_shape_at, kept_shape_at, rank, 0);
}

long linea_gpu_sum_masked_softmax_weights_after(unsigned long predecessor, unsigned long input, unsigned long output, unsigned long kernel,
                                    unsigned long input_shape_at, unsigned long kept_shape_at, unsigned long rank) {
    return linea_gpu_sum_softmax_weights_after(predecessor, input, output, kernel, input_shape_at, kept_shape_at, rank);
}

long linea_gpu_compact_pending(unsigned long input, unsigned long mask, unsigned long output,
                               unsigned long count, unsigned long map, unsigned long scan) {
    (void)input;
    (void)mask;
    (void)output;
    (void)count;
    (void)map;
    (void)scan;
    return -ENODEV;
}

long linea_gpu_compact_words(unsigned long input, unsigned long ranks, unsigned long output) {
    (void)input;
    (void)ranks;
    (void)output;
    return -ENODEV;
}

long linea_gpu_scan_words(unsigned long input, unsigned long output, unsigned long kernel,
                          unsigned long initial, unsigned long exclusive) {
    (void)input;
    (void)output;
    (void)kernel;
    (void)initial;
    (void)exclusive;
    return -ENODEV;
}

long linea_gpu_scan_axis(unsigned long input, unsigned long output, unsigned long kernel,
                         unsigned long width, unsigned long stride, unsigned long initial_bits,
                         unsigned long exclusive) {
    (void)input;
    (void)output;
    (void)kernel;
    (void)width;
    (void)stride;
    (void)initial_bits;
    (void)exclusive;
    return -ENODEV;
}

long linea_gpu_top_k(unsigned long input, unsigned long output, unsigned long coordinates,
                     unsigned long width, unsigned long stride, unsigned long selected) {
    (void)input;
    (void)output;
    (void)coordinates;
    (void)width;
    (void)stride;
    (void)selected;
    return -ENODEV;
}

long linea_gpu_axis_sort(unsigned long input, unsigned long output, unsigned long width,
                         unsigned long stride, unsigned long descending) {
    (void)input;
    (void)output;
    (void)width;
    (void)stride;
    (void)descending;
    return -ENODEV;
}

long linea_gpu_random_uniform(unsigned long output, unsigned long seed, unsigned long stream) {
    return linea_gpu_random_uniform_at(output, seed, stream, 0);
}

long linea_gpu_random_uniform_at(unsigned long output, unsigned long seed, unsigned long stream, unsigned long offset) {
    (void)output;
    (void)seed;
    (void)stream;
    (void)offset;
    return -ENODEV;
}

long linea_gpu_random_dropout_mask(unsigned long output, unsigned long seed, unsigned long stream, unsigned long offset,
                                   unsigned long threshold, unsigned long multiplier) {
    (void)output;
    (void)seed;
    (void)stream;
    (void)offset;
    (void)threshold;
    (void)multiplier;
    return -ENODEV;
}

long linea_gpu_classify_rows(unsigned long input, unsigned long output, unsigned long width, unsigned long last) {
    (void)input;
    (void)output;
    (void)width;
    (void)last;
    return -ENODEV;
}

long linea_gpu_argmax(unsigned long input, unsigned long output, unsigned long width, unsigned long stride, unsigned long order) {
    (void)input;
    (void)output;
    (void)width;
    (void)stride;
    (void)order;
    return -ENODEV;
}

long linea_gpu_window(unsigned long input, unsigned long output, unsigned long shape_at,
                           unsigned long window_at, unsigned long strides_at, unsigned long rank,
                           unsigned long operation) {
    (void)input;
    (void)output;
    (void)shape_at;
    (void)window_at;
    (void)strides_at;
    (void)rank;
    (void)operation;
    return -ENODEV;
}

long linea_gpu_copy_strided_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                                     unsigned long shape_at, unsigned long strides_at, unsigned long rank,
                                     unsigned long element_bytes, unsigned long first) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)shape_at;
    (void)strides_at;
    (void)rank;
    (void)element_bytes;
    (void)first;
    return -ENODEV;
}

long linea_gpu_concat_join(unsigned long left_pending, unsigned long right_pending, unsigned long left,
                           unsigned long right, unsigned long output, unsigned long left_words,
                           unsigned long right_words) {
    (void)left_pending;
    (void)right_pending;
    (void)left;
    (void)right;
    (void)output;
    (void)left_words;
    (void)right_words;
    return -ENODEV;
}

long linea_gpu_concat_retained_pair(unsigned long left_pending, unsigned long right_pending, unsigned long left,
                           unsigned long right, unsigned long output, unsigned long left_words,
                           unsigned long right_words) {
    return linea_gpu_concat_join(left_pending, right_pending, left, right, output, left_words, right_words);
}

long linea_gpu_pad_retained(unsigned long predecessor, unsigned long input, unsigned long output,
                            unsigned long input_at, unsigned long output_at, unsigned long low_at,
                            unsigned long rank, unsigned long element_bytes, unsigned long fill_bits) {
    (void)predecessor;
    (void)input;
    (void)output;
    (void)input_at;
    (void)output_at;
    (void)low_at;
    (void)rank;
    (void)element_bytes;
    (void)fill_bits;
    return -ENODEV;
}

long linea_gpu_concat(unsigned long left, unsigned long right, unsigned long output,
                      unsigned long left_words, unsigned long right_words) {
    (void)left;
    (void)right;
    (void)output;
    (void)left_words;
    (void)right_words;
    return -ENODEV;
}

long linea_gpu_pad(unsigned long input, unsigned long output, unsigned long input_at,
                   unsigned long output_at, unsigned long low_at, unsigned long rank,
                   unsigned long element_bytes, unsigned long fill_bits) {
    (void)input;
    (void)output;
    (void)input_at;
    (void)output_at;
    (void)low_at;
    (void)rank;
    (void)element_bytes;
    (void)fill_bits;
    return -ENODEV;
}

long linea_gpu_outer_join(unsigned long column_pending, unsigned long row_pending,
                          unsigned long columns, unsigned long rows, unsigned long output,
                          unsigned long kernel, unsigned long width, unsigned long height) {
    (void)column_pending;
    (void)row_pending;
    return linea_gpu_outer_words(columns, rows, output, kernel, width, height);
}

long linea_gpu_arena_new(unsigned long device, unsigned long limit) {
    (void)device; (void)limit; return -ENODEV;
}
long linea_gpu_arena_buffer_new(unsigned long arena, unsigned long bytes) {
    (void)arena; (void)bytes; return -ENODEV;
}
long linea_gpu_arena_reset(unsigned long arena) { (void)arena; return -ENODEV; }
void linea_gpu_arena_drop(unsigned long arena) { (void)arena; }
