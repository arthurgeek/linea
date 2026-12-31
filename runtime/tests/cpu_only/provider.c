#include "../../gpu.h"
#include <assert.h>
#include <errno.h>
#include <stdint.h>

unsigned long linea_claim_identity(void);

int main(void) {
    const uint64_t identity = linea_claim_identity();
    assert(identity != 0 && linea_claim_identity() > identity);
    assert(linea_gpu_open() == -ENODEV);
    assert(linea_gpu_open_backend(LINEA_GPU_BACKEND_ENVIRONMENT) == -ENODEV);
    assert(linea_gpu_open_backend(LINEA_GPU_BACKEND_METAL) == -ENODEV);
    assert(linea_gpu_open_backend(LINEA_GPU_BACKEND_VULKAN) == -ENODEV);
    assert(linea_gpu_open_backend(3) == -EINVAL);
    assert(linea_gpu_supports_int64(0) == 0);
    for (unsigned long field = 0; field < 9; ++field)
        assert(linea_gpu_execution_identity(0, field) == 0);
    uint64_t observation[13] = {17};
    assert(linea_gpu_storage_observation(0, (uintptr_t)observation, 13) == -ENODEV);
    assert(observation[0] == 17);
    for (unsigned long field = 1; field < 13; ++field)
        assert(observation[field] == 0);
    assert(linea_gpu_arena_new(0, 0) == -ENODEV);
    assert(linea_gpu_arena_buffer_new(0, 0) == -ENODEV);
    assert(linea_gpu_arena_reset(0) == -ENODEV);
    linea_gpu_arena_drop(0);
    assert(linea_gpu_buffer_new(0, 4) == -ENODEV);
    assert(linea_gpu_buffer_matches_device(0, 0) == 0);
    assert(linea_gpu_buffer_write(0, 0, 0) == -ENODEV);
    assert(linea_gpu_buffer_read(0, 0, 0) == -ENODEV);
    assert(linea_gpu_submit(0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_ready(0) == -ENODEV);
    assert(linea_gpu_zip_uniform_chain(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip_uniform_shared(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_uniform_map_group(0, 0) == -ENODEV);
    assert(linea_gpu_uniform_zip_program(0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_wait(0) == -ENODEV);
    assert(linea_gpu_submission_retain_output(0, 0) == -ENODEV);
    assert(linea_gpu_buffer_like(0) == -ENODEV);
    assert(linea_gpu_buffer_sized_like(0, 0) == -ENODEV);
    assert(linea_gpu_matrix_padding(0, 0, 1, 8192, 384, 65) == 0);
    assert(linea_gpu_result_buffer_sized_like(0, 0) == -ENODEV);
    assert(linea_gpu_copy_strided(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_store_words(0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_store_scalar_after(0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_broadcast_after(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_broadcast_retained(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_gather_rows(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_gather_rows_after(0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_gather_rows_retained(0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_indexed_columns(0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_scatter_add_rows(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_scatter_add_rows_retained(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_upload(0, 0, 0) == -ENODEV);
    assert(linea_gpu_download_owned(0, 0) == -ENODEV);
    assert(linea_gpu_download_into(0, 0, 0) == -ENODEV);
    assert(linea_gpu_upload_bool(0, 0, 0) == -ENODEV);
    assert(linea_gpu_download_bool_owned(0, 0) == -ENODEV);
    assert(linea_gpu_download_bool_into(0, 0, 0) == -ENODEV);
    assert(linea_gpu_map(0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_random_uniform(0, 0, 0) == -ENODEV);
    assert(linea_gpu_random_uniform_at(0, 0, 0, UINT64_MAX) == -ENODEV);
    assert(linea_gpu_random_dropout_mask(0, 0, 0, UINT64_MAX, 1, 0x3f800000) == -ENODEV);
    unsigned long output = 37;
    unsigned long output_bytes = 21, offered = 3;
    assert(linea_gpu_pipeline_batch(0, 0, &output, &output_bytes, 0, &offered, 0) == -ENODEV);
    assert(output_bytes == 21 && offered == 3);
    assert(output == 37);
    assert(linea_gpu_reduce(0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_reduce_axes(0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_reduce_axes_after(0, 0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_reduce_axes_retained(0, 0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_scan_axis(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_window(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_argmax(0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_concat(0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_pad(0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_axis_sort(0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_top_k(0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_matmul(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_batched_matmul(0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_map_after(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_map_retained(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_map_split_retained(0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_map_uniform(0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip(0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip_after(0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip_join(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip_retained_pair(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip_columns_join(0, 0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip_rows_join(0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip_rows_retained_pair(0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_concat_retained_pair(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip_uniform_join(0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip_uniforms_join(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_reduce_after(0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_matmul_after(0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_matmul_join(0, 0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_matmul_retained_pair(0, 0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_batched_matmul_join(0, 0, 0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_outer_words(0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_outer_join(0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    linea_gpu_close(0);
    linea_gpu_buffer_drop(0);
    linea_gpu_submission_drop(0);
    return 0;
}
