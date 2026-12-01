#include "../unoptimized_c.h"
#include <stdint.h>
#include <stdlib.h>

#ifndef TEST_ROUNDS
#define TEST_ROUNDS 8193
#endif

enum { extent = 5, speculation_limit = 16384 };

static unsigned attempts, commits, reservations;
static int mismatched_reservation;

void test_replay_reservation(uint64_t available, uint64_t over_budget) {
#if TEST_NESTED
    const uint64_t expected[] = {speculation_limit, speculation_limit - 2, speculation_limit - 2 - TEST_ROUNDS};
    if (reservations >= 3 || available != expected[reservations] ||
        over_budget != (uint64_t)(reservations == 2))
        mismatched_reservation = 1;
#else
    const uint64_t rounds = TEST_ROUNDS;
    const uint64_t expected = speculation_limit - (reservations % 2) * rounds;
    if (available != expected || over_budget != (uint64_t)(rounds > expected))
        mismatched_reservation = 1;
#endif
    ++reservations;
}

void test_replay_attempt(void) {
    ++attempts;
}

void test_replay_commit(void) {
    ++commits;
}

void test_replay_cleanup(uint64_t first_scalar, uint64_t width) {
    const int exhausts = TEST_NESTED || 2 * TEST_ROUNDS > speculation_limit;
    const uint64_t expected_attempts = exhausts ? 1 : extent / width;
    const uint64_t expected_commits = exhausts ? 0 : expected_attempts;
    if (attempts != expected_attempts || commits != expected_commits ||
        reservations != (TEST_NESTED ? 3 : 2) * expected_attempts || mismatched_reservation ||
        first_scalar != expected_commits * width)
        exit(91);
}
