#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

/* Execute the actual built source program. Capturing signals in the parent
 * avoids a shell-specific abort message and forbids a normal error return. */
static void run(const char *binary, unsigned selector, const char *kind,
                unsigned line, const char *absolute_source) {
    if (selector + 2 >= 48) abort();
    int channel[2];
    if (pipe(channel) != 0) abort();
    pid_t child = fork();
    if (child < 0) abort();
    if (child == 0) {
        struct rlimit core = {0, 0};
        if (setrlimit(RLIMIT_CORE, &core) != 0 ||
            dup2(channel[1], STDOUT_FILENO) < 0 || dup2(channel[1], STDERR_FILENO) < 0) _Exit(120);
        close(channel[0]); close(channel[1]);
        char *args[48]; args[0] = (char *)binary;
        /* Source argc==2 selects case0/plain; the last argument toggles P/Q. */
        for (unsigned i = 0; i <= selector; ++i) args[i + 1] = (char *)"runtime-case";
        args[selector + 2] = NULL;
        execv(binary, args); _Exit(121);
    }
    close(channel[1]);
    char actual[1024]; size_t used = 0;
    for (;;) {
        ssize_t got = read(channel[0], actual + used, sizeof(actual) - used - 1);
        if (got < 0 && errno == EINTR) continue;
        if (got < 0) abort();
        if (!got) break;
        used += (size_t)got;
        if (used == sizeof(actual) - 1) abort();
    }
    close(channel[0]); actual[used] = 0;
    int status;
    if (waitpid(child, &status, 0) != child) abort();
    char relative[512], absolute[768];
    const char *message = !strcmp(kind, "overflow") ? "integer overflow" : "division by zero";
    snprintf(relative, sizeof(relative), "linea: %s at tests/cmd/fixtures/simd_integer_failures/arithmetic/library.lin:%u:12\n", message, line);
    snprintf(absolute, sizeof(absolute), "linea: %s at %s:%u:12\n", message, absolute_source, line);
    if (!WIFSIGNALED(status) || WTERMSIG(status) != SIGABRT ||
        (strcmp(actual, relative) && strcmp(actual, absolute))) {
        fprintf(stderr, "integer source failure case%u: expected SIGABRT and %sactual(status%d): %s", selector, relative, status, actual);
        exit(1);
    }
}
int main(int argc, char **argv) {
    if (argc != 4) return 2;
    FILE *table = fopen(argv[2], "r");
    if (!table) return 2;
    char text[256]; unsigned domains = 0, scenario = 0, runs = 0;
    while (fgets(text, sizeof(text), table)) {
        if (text[0] == '#') continue;
        char key[8], source_type[16]; unsigned bits, lanes, is_signed, add_line, div_line;
        if (sscanf(text, "%7s %15s %u %u %u %u %u", key, source_type, &bits, &lanes, &is_signed, &add_line, &div_line) != 7) return 2;
        if ((bits != 8 && bits != 16 && bits != 32 && bits != 64) || is_signed > 1 || lanes != 128 / bits + 1) return 2;
        ++domains;
        for (unsigned kind = 0; kind < (is_signed ? 3u : 2u); ++kind, ++scenario) {
            const char *failure = !kind || (is_signed && kind == 1) ? "overflow" : "zero";
            for (unsigned q = 0; q < 2; ++q) {
                run(argv[1], scenario * 2 + q, failure, kind ? div_line : add_line, argv[3]);
                ++runs;
            }
        }
    }
    if (fclose(table) != 0 || domains != 8 || scenario != 20 || runs != 40) return 2;
    puts("8 integer domains: 40 plain/qualified runtime failures preserve exact scalar diagnostic and lane order");
    return 0;
}
