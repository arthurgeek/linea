#define _GNU_SOURCE
#undef NDEBUG
#include <assert.h>
#include <stdlib.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <sys/sysctl.h>
#include <string.h>
static int simulated_cpu_count = -1;
static int parallelism_sysctl(const char *name, void *out, size_t *bytes, void *input, size_t input_bytes) {
    if (simulated_cpu_count < 0) return sysctlbyname(name, out, bytes, input, input_bytes);
    assert(strcmp(name, "hw.activecpu") == 0);
    assert(*bytes == sizeof(int));
    *(int *)out = simulated_cpu_count;
    return 0;
}
#define sysctlbyname parallelism_sysctl
#endif
#include "parallelism.c"

int main(void) {
    assert(linea_available_parallelism() >= 1);
    assert(linea_available_parallelism() >= 1);
#if defined(__linux__)
    cpu_set_t original;
    if (sched_getaffinity(0, sizeof original, &original) == 0) {
        cpu_set_t single;
        CPU_ZERO(&single);
        for (int i = 0; i < CPU_SETSIZE; ++i) {
            if (CPU_ISSET(i, &original)) {
                CPU_SET(i, &single);
                break;
            }
        }
        assert(sched_setaffinity(0, sizeof single, &single) == 0);
        assert(linea_available_parallelism() == 1);
        assert(sched_setaffinity(0, sizeof original, &original) == 0);
    }
#endif
#if defined(__APPLE__)
    simulated_cpu_count = 7;
    assert(linea_available_parallelism() == 7);
    simulated_cpu_count = 2;
    assert(linea_available_parallelism() == 2);
    simulated_cpu_count = 0;
    assert(linea_available_parallelism() == 1);
#endif
    return 0;
}
