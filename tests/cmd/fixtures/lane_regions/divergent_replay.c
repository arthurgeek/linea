#include "../unoptimized_c.h"
#include <stdint.h>
#include <stdlib.h>

enum { extent = 7, budget = 16384 };
static uint64_t steps, commits, traversals;

void test_divergent_step(void) { ++steps; }
void test_divergent_commit(void) { ++commits; }

void test_divergent_cleanup(uint64_t first_scalar, uint64_t width) {
#ifdef TEST_LATER_PACKET
    const uint64_t completed = 32;
    if (width < 2 || width > completed || completed % width != 0 ||
        traversals != 0 || first_scalar != completed ||
        commits != completed / width || steps != commits * 2 + 8194)
        exit(91);
#else
    static const unsigned round_counts[extent] = {2, 1, 0, 3, 4, 2, 0};
    if (traversals > 2 || width < 2 || width > extent)
        exit(91);

    const uint64_t packets = extent / width;
    uint64_t expected_steps = budget;
    if (traversals != 2) {
        expected_steps = 0;
        for (uint64_t packet = 0; packet < packets; ++packet) {
            uint64_t longest = 0;
            for (uint64_t lane = 0; lane < width; ++lane) {
                const uint64_t index = packet * width + lane;
                const uint64_t rounds = traversals == 1 && index == 0
                    ? budget / 2 - 1 : round_counts[index];
                if (longest < rounds)
                    longest = rounds;
            }
            // Each of the two helper calls also tests the eventual exit.
            expected_steps += 2 * (longest + 1);
        }
    }
    const uint64_t expected_commits = traversals == 2 ? 0 : packets;
    if (steps != expected_steps || commits != expected_commits ||
        first_scalar != expected_commits * width)
        exit(91);
#endif
    ++traversals;
    steps = commits = 0;
}
