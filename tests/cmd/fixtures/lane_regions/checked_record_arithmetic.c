#define _POSIX_C_SOURCE 200809L
#include "../unoptimized_c.h"
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

enum { extent = 33, row_bytes = 16, operation = ARITHMETIC };

#ifdef MASKED_ARITHMETIC
static const bool masked = true;
#else
static const bool masked = false;
#endif

typedef struct {
    unsigned commits;
    _Alignas(uint64_t) unsigned char data[extent * row_bytes];
} Shared;

extern uint64_t test_record_aos_width(void);
extern uint64_t test_record_soa_width(void);
extern void test_record_aos(void *);
extern void test_record_soa(void *);

static Shared *shared;

void test_record_commit(void) {
    ++shared->commits;
}

static uint64_t failing_input(void) {
#ifdef SIGNED_ARITHMETIC
    return operation == 1 ? (uint64_t)INT64_MIN : (uint64_t)INT64_MAX;
#else
    return operation == 1 ? 0 : UINT64_MAX;
#endif
}

static void write_row(unsigned char *data, bool columnar, unsigned i,
                      float before, float after, uint64_t quantity) {
    const size_t before_at = columnar ? i * 4 : i * row_bytes;
    const size_t after_at = columnar ? (extent + i) * 4 : i * row_bytes + 4;
    const size_t quantity_at = columnar ? (extent + i) * 8 : i * row_bytes + 8;
    memcpy(data + before_at, &before, sizeof(before));
    memcpy(data + after_at, &after, sizeof(after));
    memcpy(data + quantity_at, &quantity, sizeof(quantity));
}

static float float_bits(uint32_t bits) {
    float value;
    memcpy(&value, &bits, sizeof(value));
    return value;
}

static int check(bool columnar, unsigned width, unsigned failure, bool nan_before_failure) {
    unsigned char expected[sizeof(shared->data)];
    const uint64_t good_result = operation == 0 ? 13 : operation == 1 ? 7 : 30;
    shared->commits = 0;
    for (unsigned i = 0; i < extent; ++i) {
        const bool inactive = masked && i == width - 1;
        const uint64_t input = i == failure || inactive ? failing_input() : 10;
        const bool nan = nan_before_failure && i == failure;
        const float before = nan ? float_bits(UINT32_C(0xffc12345)) : inactive ? 4.0f : 5.0f;
        write_row(shared->data, columnar, i, before, 7.0f, input);
        write_row(expected, columnar, i,
                  nan ? float_bits(UINT32_C(0x7fc00000)) : i <= failure ? before + 1.0f : before,
                  i < failure ? 9.0f : 7.0f,
                  i < failure && !inactive ? good_result : input);
    }
    const pid_t child = fork();
    if (child == 0) {
        if (columnar) test_record_soa(shared->data);
        else test_record_aos(shared->data);
        _Exit(0);
    }
    int status;
    if (child < 0 || waitpid(child, &status, 0) != child)
        return 2;
    const bool stopped = failure == extent
        ? WIFEXITED(status) && WEXITSTATUS(status) == 0
        : WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT;
    if (stopped && shared->commits == failure / width &&
        memcmp(shared->data, expected, sizeof(expected)) == 0)
        return 0;
    fprintf(stderr, "%s operation %d width %u failure %u status %d commits %u (expected %u)\n",
            columnar ? "SoA" : "AoS", operation, width, failure, status,
            shared->commits, failure / width);
    for (unsigned i = 0; i < sizeof(expected); ++i) {
        if (shared->data[i] == expected[i])
            continue;
        fprintf(stderr, "first differing byte %u: %u (expected %u)\n", i, shared->data[i], expected[i]);
        break;
    }
    return 91;
}

int main(void) {
    char path[] = "checked-record.XXXXXX";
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
    for (unsigned layout = 0; layout < 2; ++layout) {
        const uint64_t width = layout ? test_record_soa_width() : test_record_aos_width();
        if (width < 2 || width > (extent - 1) / 2)
            return 2;
        const unsigned lanes[] = {0, (unsigned)width + 1, 2 * (unsigned)width - 1, extent - 1, extent};
        for (unsigned i = 0; i < sizeof(lanes) / sizeof(lanes[0]); ++i) {
            const int result = check(layout != 0, (unsigned)width, lanes[i], false);
            if (result != 0)
                return result;
        }
        if (!masked) {
            const int result = check(layout != 0, (unsigned)width, (unsigned)width + 1, true);
            if (result != 0)
                return result;
        }
    }
    munmap(memory, sizeof(Shared));
    return 0;
}
