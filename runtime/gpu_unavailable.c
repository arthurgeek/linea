/* The explicit CPU-only build implements the canonical GPU ABI without
 * acquiring resources or substituting CPU execution. */
#include "gpu.h"
#include <errno.h>

long linea_gpu_open(void) {
    return -ENODEV;
}

void linea_gpu_close(unsigned long device) {
    (void)device;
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

long linea_gpu_zip_join(unsigned long left_pending, unsigned long right_pending,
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
    (void)output;
    (void)seed;
    (void)stream;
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
