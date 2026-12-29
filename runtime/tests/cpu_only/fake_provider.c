#include "../../gpu.h"
#include <assert.h>
int main(void) {
    long device = linea_gpu_open();
    assert(device == 42);
    linea_gpu_close((unsigned long)device);
    device = linea_gpu_open_backend(LINEA_GPU_BACKEND_METAL);
    assert(device == 42);
    linea_gpu_close((unsigned long)device);
    device = linea_gpu_open_backend(LINEA_GPU_BACKEND_VULKAN);
    assert(device == 42);
    linea_gpu_close((unsigned long)device);
    return 0;
}
