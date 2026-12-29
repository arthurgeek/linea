#include "../../gpu.h"
#include <assert.h>
#include <errno.h>
#include <stdint.h>

unsigned long linea_claim_identity(void);

int main(void) {
    const uint64_t identity = linea_claim_identity();
    assert(identity != 0 && linea_claim_identity() > identity);
    assert(linea_gpu_open() == -ENODEV);
    assert(linea_gpu_supports_int64(0) == 0);
    assert(linea_gpu_arena_new(0, 0) == -ENODEV);
    assert(linea_gpu_arena_buffer_new(0, 0) == -ENODEV);
    assert(linea_gpu_arena_reset(0) == -ENODEV);
    linea_gpu_arena_drop(0);
    assert(linea_gpu_buffer_new(0, 4) == -ENODEV);
    assert(linea_gpu_buffer_write(0, 0, 0) == -ENODEV);
    assert(linea_gpu_buffer_read(0, 0, 0) == -ENODEV);
    assert(linea_gpu_submit(0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_wait(0) == -ENODEV);
    assert(linea_gpu_buffer_like(0) == -ENODEV);
    assert(linea_gpu_buffer_sized_like(0, 0) == -ENODEV);
    assert(linea_gpu_result_buffer_sized_like(0, 0) == -ENODEV);
    assert(linea_gpu_copy_strided(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_gather_rows(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_scatter_add_rows(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_upload(0, 0, 0) == -ENODEV);
    assert(linea_gpu_download_owned(0, 0) == -ENODEV);
    assert(linea_gpu_download_into(0, 0, 0) == -ENODEV);
    assert(linea_gpu_upload_bool(0, 0, 0) == -ENODEV);
    assert(linea_gpu_download_bool_owned(0, 0) == -ENODEV);
    assert(linea_gpu_download_bool_into(0, 0, 0) == -ENODEV);
    assert(linea_gpu_map(0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_random_uniform(0, 0, 0) == -ENODEV);
    unsigned long output = 37;
    unsigned long output_bytes = 21, offered = 3;
    assert(linea_gpu_pipeline_batch(0, 0, &output, &output_bytes, 0, &offered, 0) == -ENODEV);
    assert(output_bytes == 21 && offered == 3);
    assert(output == 37);
    assert(linea_gpu_reduce(0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_reduce_axes(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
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
    assert(linea_gpu_map_uniform(0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip(0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip_after(0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_zip_join(0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_reduce_after(0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_matmul_after(0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_matmul_join(0, 0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_batched_matmul_join(0, 0, 0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_outer_words(0, 0, 0, 0, 0, 0) == -ENODEV);
    assert(linea_gpu_outer_join(0, 0, 0, 0, 0, 0, 0, 0) == -ENODEV);
    linea_gpu_close(0);
    linea_gpu_buffer_drop(0);
    linea_gpu_submission_drop(0);
    return 0;
}
