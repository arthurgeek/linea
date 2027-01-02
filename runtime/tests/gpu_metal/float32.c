/* Native Metal capability probe must exercise the same precise pipeline path
 * as translated arithmetic, including RTE tie and signed-zero witnesses. */
#include "gpu_metal.h"
#include <stdio.h>

int main(void) {
    int failure;
    struct linea_metal_device *device = linea_metal_open_default(&failure);
    if (!device) return 1;
    int passed = linea_metal_guarded_float32_supported(device);
    linea_metal_close(device);
    if (passed == 1) puts("native_guarded_float32=passed");
    return passed == 1 ? 0 : 1;
}
