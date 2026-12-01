#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <stdint.h>
#include <stdlib.h>
#include <unistd.h>

static uint64_t visits;
static int correct;
static int visible;

void observer_reset(uint8_t show) {
    visits = 0;
    correct = 1;
    visible = show != 0;
}

void observe_visit(uint8_t value) {
    /* Success requires increasing visits; failure's 255 is validated by the
     * parent before the arithmetic trap prevents observer_finished. */
    if (value != (uint8_t)(visits % 5)) correct = 0;
    ++visits;
    if (visible) {
        char text[12];
        size_t length = 0;
        const char prefix[] = "visit ";
        for (size_t i = 0; i < sizeof(prefix) - 1; ++i) text[length++] = prefix[i];
        if (value >= 100) text[length++] = (char)('0' + value / 100);
        if (value >= 10) text[length++] = (char)('0' + (value / 10) % 10);
        text[length++] = (char)('0' + value % 10);
        text[length++] = '\n';
        /* Unbuffered and complete before returning to checked arithmetic. */
        size_t written = 0;
        while (written < length) {
            ssize_t count = write(STDOUT_FILENO, text + written, length - written);
            if (count < 0 && errno == EINTR) continue;
            if (count <= 0) _Exit(117);
            written += (size_t)count;
        }
    }
}

uint8_t observer_finished(uint64_t expected) {
    return (uint8_t)(correct && visits == expected);
}
