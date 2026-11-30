#include <stdint.h>
#include <stdlib.h>

static unsigned attempts, commits, reservations;
static uint64_t budget[2], exhausted[2];

void test_replay_reservation(uint64_t available, uint64_t over_budget) {
    if (reservations < 2) {
        budget[reservations] = available;
        exhausted[reservations] = over_budget;
    }
    ++reservations;
}

void test_replay_attempt(void) {
    ++attempts;
}

void test_replay_commit(void) {
    ++commits;
}

void test_replay_cleanup(uint64_t first_scalar) {
    if (attempts != 1 || commits != 0 || reservations != 2 ||
        budget[0] != 16384 || exhausted[0] != 0 ||
        budget[1] != 8191 || exhausted[1] != 1 || first_scalar != 0)
        exit(91);
}
