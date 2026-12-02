#ifndef LINEA_GPU_TEST_IMAGES_H
#define LINEA_GPU_TEST_IMAGES_H

#include "../../gpu.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static struct linea_gpu_image read_test_image(const char *path) {
    FILE *file = fopen(path, "rb");
    if (!file || fseek(file, 0, SEEK_END)) exit(1);
    long bytes = ftell(file);
    if (bytes <= 0 || fseek(file, 0, SEEK_SET)) exit(1);
    void *data = malloc((size_t)bytes);
    if (!data || fread(data, 1, (size_t)bytes, file) != (size_t)bytes || fclose(file)) exit(1);
    return (struct linea_gpu_image){data, (unsigned long)bytes};
}

/* Test the portable image on every device, then use the production selector
 * on exactly the same input pairs. Submission borrows the image bytes. */
static long submit_test_images(unsigned long input, unsigned long output, unsigned long count,
                               char **paths, int select_profile) {
    struct linea_gpu_image fallback = read_test_image(paths[0]);
    struct linea_gpu_kernel_variants kernel = {
        .base = {fallback.image, fallback.bytes, select_profile ? LINEA_GPU_KERNEL_VARIANTS : 0ul},
    };
    if (select_profile) {
        kernel.guarded = read_test_image(paths[1]);
        kernel.native = read_test_image(paths[2]);
    }
    long job = linea_gpu_map(input, output, (unsigned long)(uintptr_t)&kernel, count);
    free((void *)kernel.native.image);
    free((void *)kernel.guarded.image);
    free((void *)fallback.image);
    return job;
}
#endif
