#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

static void run(const char *binary, const char *source, unsigned count,
                unsigned line, unsigned column, const char *kind) {
    int channel[2];
    if (pipe(channel)) exit(2);
    pid_t child = fork();
    if (child < 0) exit(2);
    if (!child) {
        struct rlimit core = {0, 0};
        if (setrlimit(RLIMIT_CORE, &core) || dup2(channel[1], 1) < 0 ||
            dup2(channel[1], 2) < 0) _Exit(120);
        close(channel[0]); close(channel[1]);
        alarm(20);
        char *args[9]; args[0] = (char *)binary;
        for (unsigned i = 1; i < count; ++i) args[i] = (char *)"runtime-input";
        args[count] = NULL;
        execv(binary, args); _Exit(121);
    }
    close(channel[1]);
    char actual[2048]; size_t used = 0;
    for (;;) {
        ssize_t got = read(channel[0], actual + used, sizeof(actual) - used - 1);
        if (got < 0 && errno == EINTR) continue;
        if (got < 0 || used == sizeof(actual) - 1) {
            kill(child, SIGKILL); waitpid(child, NULL, 0); exit(2);
        }
        if (!got) break;
        used += (size_t)got;
    }
    close(channel[0]); actual[used] = 0;
    int status;
    while (waitpid(child, &status, 0) < 0) if (errno != EINTR) exit(2);
    if (count == 8) {
        if (WIFEXITED(status) && !WEXITSTATUS(status) && !used) return;
    } else {
        char relative[256], absolute[1536];
        snprintf(relative, sizeof(relative), "linea: %s at tests/preconditions/count_receiver_evaluation.lin:%u:%u\n", kind, line, column);
        int length = snprintf(absolute, sizeof(absolute), "linea: %s at %s:%u:%u\n", kind, source, line, column);
        if (length < 0 || (size_t)length >= sizeof(absolute)) exit(2);
        if (WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT &&
            (!strcmp(actual, relative) || !strcmp(actual, absolute))) return;
    }
    fprintf(stderr, "runtime input %u: wrong status or receiver evaluation site (status=%d): %s", count, status, actual);
    exit(1);
}
int main(int argc, char **argv) {
    if (argc != 3) return 2;
    alarm(30);
    static const unsigned lines[] = {4, 9, 4, 4, 4, 4, 13, 0};
    static const unsigned columns[] = {29, 18, 29, 16, 29, 16, 29, 0};
    static const char *const kinds[] = {"division by zero", "division by zero", "division by zero", "precondition failed", "division by zero", "precondition failed", "division by zero", ""};
    for (unsigned count = 1; count <= 8; ++count)
        run(argv[1], argv[2], count, lines[count - 1], columns[count - 1], kinds[count - 1]);
    puts("8 runtime inputs preserve count receiver evaluation before entry checks");
    return 0;
}
