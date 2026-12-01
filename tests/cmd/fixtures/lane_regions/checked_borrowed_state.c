#define _POSIX_C_SOURCE 200809L
#include "../unoptimized_c.h"
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

enum { extent = 33, first = 3, shift = 2 };

typedef struct {
    uint64_t base;
    uint64_t length;
} View;

typedef struct {
    unsigned commits;
    int32_t elements[extent];
} Shared;

extern uint64_t test_checked_width(void);
extern void test_checked_update(View *, const int32_t *, uint64_t);

static Shared *shared;

void test_checked_commit(void) {
    ++shared->commits;
}

int main(void) {
    const uint64_t width = test_checked_width();
    if (width < 2 || first + 2 * width >= extent)
        return 2;

    char path[] = "checked-state.XXXXXX";
    const int fd = mkstemp(path);
    if (fd < 0) {
        perror("mkstemp");
        return 2;
    }
    unlink(path);
    if (ftruncate(fd, sizeof(Shared)) != 0) {
        perror("ftruncate");
        close(fd);
        return 2;
    }
    void *memory = mmap(NULL, sizeof(Shared), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    if (memory == MAP_FAILED) {
        perror("mmap");
        return 2;
    }
    shared = memory;

    const uint64_t failure = first + width + 1;
    int32_t source[extent];
    for (unsigned i = 0; i < extent; ++i) {
        source[i] = 3;
        shared->elements[i] = -1;
    }
    source[failure] = -1;
    View view = {(uint64_t)(uintptr_t)shared->elements, extent};

    const pid_t child = fork();
    if (child == 0) {
        test_checked_update(&view, source, extent);
        _Exit(0);
    }
    int status;
    if (child < 0 || waitpid(child, &status, 0) != child) {
        perror(child < 0 ? "fork" : "waitpid");
        return 2;
    }

    int matches = WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT && shared->commits == 1;
    for (unsigned i = 0; i < extent; ++i) {
        const uint64_t iteration = i + shift;
        const int32_t expected = iteration == failure ? 0
            : iteration >= first && iteration < failure ? 30 : -1;
        if (shared->elements[i] != expected)
            matches = 0;
    }
    munmap(memory, sizeof(Shared));
    return matches ? 0 : 91;
}
