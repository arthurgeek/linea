#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

struct outcome {
    char text[1024];
    int status;
};

static struct outcome execute(const char *binary, unsigned arguments) {
    int channel[2];
    if (pipe(channel) != 0) abort();
    pid_t child = fork();
    if (child < 0) abort();
    if (child == 0) {
        struct rlimit core = {0, 0};
        if (setrlimit(RLIMIT_CORE, &core) != 0 ||
            dup2(channel[1], STDOUT_FILENO) < 0 ||
            dup2(channel[1], STDERR_FILENO) < 0) _Exit(120);
        close(channel[0]);
        close(channel[1]);
        /* A regressed callback must not leave the fixture or its parent
         * waiting forever. SIGALRM is a test failure, never an accepted trap. */
        alarm(10);
        char *argv[6];
        argv[0] = (char *)binary;
        for (unsigned i = 0; i < arguments; ++i) argv[i + 1] = (char *)"runtime-case";
        argv[arguments + 1] = NULL;
        execv(binary, argv);
        _Exit(121);
    }
    close(channel[1]);
    struct outcome result;
    size_t used = 0;
    for (;;) {
        ssize_t count = read(channel[0], result.text + used, sizeof(result.text) - used - 1);
        if (count < 0 && errno == EINTR) continue;
        if (count < 0) abort();
        if (count == 0) break;
        used += (size_t)count;
        if (used == sizeof(result.text) - 1) {
            if (kill(child, SIGKILL) != 0) abort();
            if (waitpid(child, &result.status, 0) != child) abort();
            fputs("effect-order child produced too much output\n", stderr);
            exit(1);
        }
    }
    close(channel[0]);
    result.text[used] = 0;
    while (waitpid(child, &result.status, 0) != child) {
        if (errno != EINTR) abort();
    }
    return result;
}

static int accepted(const struct outcome *result, int failing, const char *source) {
    if (!failing) {
        return WIFEXITED(result->status) && WEXITSTATUS(result->status) == 0 &&
            strcmp(result->text, "visit 0\nvisit 1\nvisit 2\nvisit 3\nvisit 4\n") == 0;
    }
    char absolute[1024];
    int length = snprintf(absolute, sizeof(absolute),
        "visit 0\nvisit 1\nvisit 255\nlinea: integer overflow at %s:15:11\n", source);
    if (length < 0 || (size_t)length >= sizeof(absolute)) abort();
    return WIFSIGNALED(result->status) && WTERMSIG(result->status) == SIGABRT &&
        (strcmp(result->text, absolute) == 0 ||
         strcmp(result->text,
            "visit 0\nvisit 1\nvisit 255\nlinea: integer overflow at tests/simd/array_map_effect_order/main.lin:15:11\n") == 0);
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    struct outcome results[4];
    for (unsigned i = 0; i < 4; ++i) {
        results[i] = execute(argv[1], i + 1);
        if (!accepted(&results[i], i >= 2, argv[2])) {
            fprintf(stderr, "effect-order case%u failed (status%d):\n%s", i, results[i].status, results[i].text);
            return 1;
        }
    }
    puts("ordinary map source paths: five ordered visits and complete results; first overflow retains only its three earlier visits");

    /* Mutate actual captured outcomes while keeping the process status and
     * unrelated visits/diagnostic intact. These controls test the oracle. */
    struct outcome wrong_order = results[0];
    wrong_order.text[6] = '1';
    wrong_order.text[14] = '0';
    struct outcome extra_call = results[1];
    strcat(extra_call.text, "visit 5\n");
    struct outcome after_failure = results[2];
    const char *failure = strstr(results[2].text, "linea: ");
    if (failure == NULL) abort();
    int length = snprintf(after_failure.text, sizeof(after_failure.text),
        "visit 0\nvisit 1\nvisit 255\nvisit 3\n%s", failure);
    if (length < 0 || (size_t)length >= sizeof(after_failure.text)) abort();
    if (accepted(&wrong_order, 0, argv[2]) || accepted(&extra_call, 0, argv[2]) ||
        accepted(&after_failure, 1, argv[2])) {
        fputs("effect-order oracle accepted a mutated visit trace\n", stderr);
        return 1;
    }
    puts("wrong-order, extra-call and post-failure-visit controls rejected");
    return 0;
}
