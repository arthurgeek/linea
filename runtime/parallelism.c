#define _GNU_SOURCE
#include "parallelism.h"

#include <errno.h>
#include <stdlib.h>
#if defined(__linux__)
#include <sched.h>
#include <unistd.h>
#elif defined(__APPLE__)
#include <sys/sysctl.h>
#endif

#if defined(__linux__)
static unsigned long affinity_count(void) {
    /* The kernel's affinity mask may exceed libc's fixed CPU_SETSIZE. */
    for (size_t cpus = 128; cpus <= 1048576; cpus *= 2) {
        size_t bytes = CPU_ALLOC_SIZE(cpus);
        cpu_set_t *mask = CPU_ALLOC(cpus);
        if (!mask) return 1;
        CPU_ZERO_S(bytes, mask);
        int result = sched_getaffinity(0, bytes, mask);
        int failure = errno;
        unsigned long count = result == 0 ? (unsigned long)CPU_COUNT_S(bytes, mask) : 0;
        CPU_FREE(mask);
        if (result == 0) return count ? count : 1;
        if (failure != EINVAL) return 1;
    }
    return 1;
}

#endif

unsigned long linea_available_parallelism(void) {
#if defined(__linux__)
    return affinity_count();
#elif defined(__APPLE__)
    int count = 0;
    size_t bytes = sizeof count;
    if (sysctlbyname("hw.activecpu", &count, &bytes, NULL, 0) == 0 && count > 0)
        return (unsigned long)count;
    return 1;
#else
    return 1;
#endif
}
