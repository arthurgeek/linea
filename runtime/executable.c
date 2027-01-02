#define _GNU_SOURCE
#include "io.h"
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <libproc.h>
#include <sys/proc_info.h>
/* The Darwin linker defines this symbol at the main image header. The
 * cross-compilation headers need only its address, not the header layout. */
extern const struct mach_header _mh_execute_header;
#endif

#if defined(__APPLE__)
/* Darwin permits in-place changes to a mapped executable. Record its
 * vnode identity and metadata in the image's startup constructor, before
 * application code runs. This also works across exec from an old process. */
static struct stat executable_at_start;
static int executable_start_error = ENOTSUP;

static int mapped_executable(struct proc_regionwithpathinfo *region) {
    /* An inserted library can precede the executable in dyld image order. */
    const uint64_t address = (uint64_t)(uintptr_t)&_mh_execute_header;
    if (!address || proc_pidinfo(getpid(), PROC_PIDREGIONPATHINFO, address, region, sizeof(*region)) != sizeof(*region)) return ENOTSUP;
    if (!memchr(region->prp_vip.vip_path, '\0', sizeof(region->prp_vip.vip_path))) return ENOTSUP;
    return 0;
}

__attribute__((constructor)) static void record_executable_start(void) {
    struct proc_regionwithpathinfo region;
    executable_start_error = mapped_executable(&region);
    if (executable_start_error) return;
    if (stat(region.prp_vip.vip_path, &executable_at_start) < 0) {
        executable_start_error = errno;
        return;
    }
    const struct vinfo_stat *mapped = &region.prp_vip.vip_vi.vi_stat;
    if (!S_ISREG(executable_at_start.st_mode) || (uint64_t)executable_at_start.st_ino != mapped->vst_ino || (uint32_t)executable_at_start.st_dev != mapped->vst_dev)
        executable_start_error = ESTALE;
}
#endif

/* Validate the originally mapped image before and after streaming. Linux
 * refuses writable opens of an executing inode; Darwin compares the
 * immutable startup snapshot as well as the file identity. */
long linea_executable_validate(int fd) {
    struct stat current;
    if (fstat(fd, &current) < 0) return -errno;
    if (!S_ISREG(current.st_mode)) return -EINVAL;
#if defined(__linux__)
    struct stat mapped;
    if (stat("/proc/self/exe", &mapped) < 0) return -errno;
    return current.st_dev == mapped.st_dev && current.st_ino == mapped.st_ino ? 0 : -ESTALE;
#elif defined(__APPLE__)
    if (executable_start_error) return -executable_start_error;
    if (current.st_dev != executable_at_start.st_dev || current.st_ino != executable_at_start.st_ino ||
        current.st_size != executable_at_start.st_size || current.st_mtimespec.tv_sec != executable_at_start.st_mtimespec.tv_sec ||
        current.st_mtimespec.tv_nsec != executable_at_start.st_mtimespec.tv_nsec || current.st_ctimespec.tv_sec != executable_at_start.st_ctimespec.tv_sec ||
        current.st_ctimespec.tv_nsec != executable_at_start.st_ctimespec.tv_nsec) return -ESTALE;
    return 0;
#else
    return -ENOTSUP;
#endif
}

/* Open the process's mapped image without interpreting argv[0]. */
long linea_executable_open(void) {
#if defined(__linux__)
    const int fd = open("/proc/self/exe", O_RDONLY | O_CLOEXEC);
#elif defined(__APPLE__)
    struct proc_regionwithpathinfo region;
    const int error = mapped_executable(&region);
    if (error) return -error;
    const int fd = open(region.prp_vip.vip_path, O_RDONLY | O_CLOEXEC);
#else
    return -ENOTSUP;
#endif
#if defined(__linux__) || defined(__APPLE__)
    if (fd < 0) return -errno;
    const long valid = linea_executable_validate(fd);
    if (valid < 0) {
        close(fd);
        return valid;
    }
    return fd;
#endif
}
