#define _POSIX_C_SOURCE 200809L
#include "../unoptimized_c.h"
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

enum { capacity = 41, origin = 2, length = 34, first = 3, end = 32 };
enum Field { signal_field, guard_field, next_field, fields };

typedef struct {
    unsigned commits;
    int32_t backing[capacity * fields];
} Shared;

typedef struct {
    uint64_t base;
#if TEST_COLUMNAR
    uint64_t capacity;
    uint64_t start;
#endif
    uint64_t count;
} View;

extern uint64_t test_checked_width(void);
extern void test_checked_update(View *, uint64_t);
static Shared *shared;

static int32_t *cell(unsigned row, enum Field field) {
#if TEST_COLUMNAR
    return &shared->backing[field * capacity + row];
#else
    return &shared->backing[row * fields + field];
#endif
}

void test_checked_commit(void) {
    ++shared->commits;
}

int main(void) {
    const uint64_t width = test_checked_width();
    if (width < 2 || first + 2 * width > end)
        return 2;

    char path[] = "checked-record-state.XXXXXX";
    const int fd = mkstemp(path);
    if (fd < 0)
        return 2;
    unlink(path);
    if (ftruncate(fd, sizeof(Shared)) != 0) {
        close(fd);
        return 2;
    }
    void *memory = mmap(NULL, sizeof(Shared), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    if (memory == MAP_FAILED)
        return 2;
    shared = memory;

    const unsigned failing_row = origin + first + (unsigned)width + 1;
    for (unsigned row = 0; row < capacity; ++row) {
        *cell(row, signal_field) = -1;
        *cell(row, guard_field) = row == failing_row ? -1 : 3;
        *cell(row, next_field) = -2;
    }
#if TEST_COLUMNAR
    View view = {(uint64_t)(uintptr_t)shared->backing, capacity, origin, length};
#else
    View view = {(uint64_t)(uintptr_t)cell(origin, signal_field), length};
#endif
    const pid_t child = fork();
    if (child == 0) {
        test_checked_update(&view, end);
        _Exit(0);
    }
    int status;
    if (child < 0 || waitpid(child, &status, 0) != child) {
        perror(child < 0 ? "fork" : "waitpid");
        return 2;
    }

    int matches = WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT && shared->commits == 1;
    for (unsigned row = 0; row < capacity; ++row) {
        const int finished = row >= origin + first && row < failing_row;
        const int32_t signal_value = finished ? 30 : row == failing_row ? 0 : -1;
        if (*cell(row, signal_field) != signal_value ||
            *cell(row, guard_field) != (row == failing_row ? -1 : 3) ||
            *cell(row, next_field) != (finished ? 37 : -2))
            matches = 0;
    }
    munmap(memory, sizeof(Shared));
    return matches ? 0 : 91;
}
