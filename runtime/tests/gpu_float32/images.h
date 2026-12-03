#ifndef LINEA_GPU_TEST_IMAGES_H
#define LINEA_GPU_TEST_IMAGES_H

#include "../../gpu.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* The selected shader reports its arithmetic profile just after its results.
 * This distinguishes executing a preserving image from validating or offering it. */
static const char *check_test_profile(uint32_t witness, int selecting, unsigned *failures) {
    static const char *const names[] = {"software", "guarded", "preserve"};
    const char *required = getenv("LINEA_GPU_REQUIRE_FLOAT32_PROFILE");
    if (witness >= sizeof(names) / sizeof(*names) || (!selecting && witness != 0)) {
        fprintf(stderr, "unexpected Float32 profile witness: %u\n", witness);
        ++*failures;
        return "invalid";
    }
    const char *profile = names[witness];
    if (selecting && required && strcmp(required, profile) != 0) {
        fprintf(stderr, "required Float32 profile %s, executed %s\n", required, profile);
        ++*failures;
    }
    return profile;
}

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
                               char **paths, int select_profile, int select_fma) {
    struct linea_gpu_image fallback = read_test_image(paths[0]);
    struct linea_gpu_kernel_fma_variants kernel = {
        .variants.base = {fallback.image, fallback.bytes, select_profile ? LINEA_GPU_KERNEL_VARIANTS : 0ul},
    };
    if (select_profile) {
        kernel.variants.guarded = read_test_image(paths[1]);
        kernel.variants.native = read_test_image(paths[2]);
    }
    if (select_fma) {
        kernel.variants.base.kind |= LINEA_GPU_KERNEL_FMA_VARIANTS;
        kernel.guarded_fma = read_test_image(paths[3]);
        kernel.native_fma = read_test_image(paths[4]);
    }
    long job = linea_gpu_map(input, output, (unsigned long)(uintptr_t)&kernel, count);
    free((void *)kernel.native_fma.image);
    free((void *)kernel.guarded_fma.image);
    free((void *)kernel.variants.native.image);
    free((void *)kernel.variants.guarded.image);
    free((void *)fallback.image);
    return job;
}
#endif
