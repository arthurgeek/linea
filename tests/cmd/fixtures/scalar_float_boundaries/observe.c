#include <stdint.h>
#include <string.h>

uint64_t observe_float_bits(double value);

uint64_t observe_float_bits(double value) {
    uint64_t bits;
    memcpy(&bits, &value, sizeof(bits));
    return bits;
}
