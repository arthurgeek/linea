#define _GNU_SOURCE
/* Assertions execute test setup, checks, and cleanup in every build mode. */
#undef NDEBUG
#include "io.h"

#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define ADDRESS(p) ((unsigned long)(uintptr_t)(p))
#define EXTENT(s) ((unsigned long)strlen(s) + 1UL)

static void transfers(void) {
    int pipe_fds[2];
    char bytes[16] = {0};
    assert(pipe(pipe_fds) == 0);
    assert(linea_read_some(-1, 0, 0) == 0);
    assert(linea_write_some(-1, 0, 0) == 0);
    assert(linea_read_some(pipe_fds[0], 0, 1) == -EFAULT);
    assert(linea_write_some(pipe_fds[1], ULONG_MAX, 2) == -EOVERFLOW);
    assert(linea_write_some(pipe_fds[1], ADDRESS("abc"), 3) == 3);
    assert(linea_read_some(pipe_fds[0], ADDRESS(bytes), sizeof(bytes)) == 3);
    assert(memcmp(bytes, "abc", 3) == 0);
    assert(linea_close(pipe_fds[1]) == 0);
    assert(linea_read_some(pipe_fds[0], ADDRESS(bytes), sizeof(bytes)) == 0);
    assert(linea_close(pipe_fds[0]) == 0);
    assert(linea_close(-1) == -EBADF);
    assert(linea_read_some(-1, ADDRESS(bytes), sizeof(bytes)) == -EBADF);
    assert(linea_write_some(-1, ADDRESS(bytes), sizeof(bytes)) == -EBADF);
}

static void broken_pipe(void) {
    int pipe_fds[2];
    sigset_t before, after, blocked, pending;
    struct sigaction action, after_action;
    assert(sigaction(SIGPIPE, NULL, &action) == 0);
    assert(pthread_sigmask(SIG_SETMASK, NULL, &before) == 0);
    assert(pipe(pipe_fds) == 0);
    assert(close(pipe_fds[0]) == 0);
    assert(linea_write_some(pipe_fds[1], ADDRESS("x"), 1) == -EPIPE);
    assert(pthread_sigmask(SIG_SETMASK, NULL, &after) == 0);
    assert(sigismember(&before, SIGPIPE) == sigismember(&after, SIGPIPE));
    assert(sigaction(SIGPIPE, NULL, &after_action) == 0);
    assert(action.sa_handler == after_action.sa_handler);
    assert(sigpending(&pending) == 0);
    assert(sigismember(&pending, SIGPIPE) == 0);

    assert(sigemptyset(&blocked) == 0);
    assert(sigaddset(&blocked, SIGPIPE) == 0);
    assert(pthread_sigmask(SIG_BLOCK, &blocked, &before) == 0);
    assert(raise(SIGPIPE) == 0);
    assert(linea_write_some(pipe_fds[1], ADDRESS("x"), 1) == -EPIPE);
    assert(sigpending(&pending) == 0);
    assert(sigismember(&pending, SIGPIPE) == 1);
    int received = 0;
    assert(sigwait(&blocked, &received) == 0 && received == SIGPIPE);
    assert(pthread_sigmask(SIG_SETMASK, &before, NULL) == 0);
    assert(close(pipe_fds[1]) == 0);
}

struct broken_pipe_arg {
    int fd;
    long result;
};

static void *broken_pipe_worker(void *ptr) {
    struct broken_pipe_arg *arg = ptr;
    arg->result = linea_write_some(arg->fd, ADDRESS("x"), 1);
    return NULL;
}

static void concurrent_broken_pipe(void) {
    enum { num_threads = 16 };
    struct sigaction sa, old_sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = SIG_IGN;
    assert(sigaction(SIGPIPE, &sa, &old_sa) == 0);

    int pipe_fds[2];
    assert(pipe(pipe_fds) == 0);
    assert(close(pipe_fds[0]) == 0);

    pthread_t threads[num_threads];
    struct broken_pipe_arg args[num_threads];
    for (int i = 0; i < num_threads; i++) {
        args[i].fd = pipe_fds[1];
        args[i].result = 0;
        assert(pthread_create(&threads[i], NULL, broken_pipe_worker, &args[i]) == 0);
    }
    for (int i = 0; i < num_threads; i++) {
        assert(pthread_join(threads[i], NULL) == 0);
        assert(args[i].result == -EPIPE);
    }
    assert(close(pipe_fds[1]) == 0);
    assert(sigaction(SIGPIPE, &old_sa, NULL) == 0);
}

/* A write to a pipe or a socket with no reader answers EPIPE while another
 * thread, which does not block SIGPIPE, waits for it: the process is not
 * ended by the signal, whichever thread the system would deliver it to. */
static void *write_to_broken_pipe(void *ptr) {
    struct broken_pipe_arg *arg = ptr;
    arg->result = linea_write_some(arg->fd, ADDRESS("x"), 1);
    return NULL;
}

/* Fills `fds` with a pipe's two ends, reading end first. */
static int open_pipe(int fds[2]) { return pipe(fds); }

/* Fills `fds` with a connected pair of sockets, as a parent process hands a
 * child for its standard streams. */
static int open_socket_pair(int fds[2]) { return socketpair(AF_UNIX, SOCK_STREAM, 0, fds); }

void linea_set_args(int argc, char **argv);

/* Starts the runtime as a Linea program's entry does, before the program
 * starts any thread. */
static void start_as_a_program(void) {
    char name[] = "io_test";
    char *argv[] = {name, NULL};
    linea_set_args(1, argv);
}

/* A write to a pipe with no reader changes nothing another writer of that
 * pipe sees: a child process sharing the pipe, with SIGPIPE at its default
 * action and unblocked, is still ended by SIGPIPE when it writes. */
static void broken_pipe_still_signals_other_writers(void) {
    int fds[2];
    assert(pipe(fds) == 0);
    assert(close(fds[0]) == 0);
    assert(linea_write_some(fds[1], ADDRESS("x"), 1) == -EPIPE);
    const pid_t pid = fork();
    assert(pid >= 0);
    if (pid == 0) {
        struct sigaction action;
        memset(&action, 0, sizeof action);
        action.sa_handler = SIG_DFL;
        assert(sigemptyset(&action.sa_mask) == 0);
        assert(sigaction(SIGPIPE, &action, NULL) == 0);
        sigset_t none;
        assert(sigemptyset(&none) == 0);
        assert(sigprocmask(SIG_SETMASK, &none, NULL) == 0);
        if (write(fds[1], "y", 1) < 0) _exit(errno == EPIPE ? 1 : 2);
        _exit(3);
    }
    int status = 0;
    assert(waitpid(pid, &status, 0) == pid);
    if (!WIFSIGNALED(status)) fprintf(stderr, "the other writer exited with %d\n", WEXITSTATUS(status));
    assert(WIFSIGNALED(status) && WTERMSIG(status) == SIGPIPE);
    assert(close(fds[1]) == 0);
}

static void broken_channel_beside_another_thread(int (*open_channel)(int fds[2])) {
    const pid_t pid = fork();
    assert(pid >= 0);
    if (pid == 0) {
        struct sigaction action;
        memset(&action, 0, sizeof action);
        action.sa_handler = SIG_DFL;
        assert(sigemptyset(&action.sa_mask) == 0);
        assert(sigaction(SIGPIPE, &action, NULL) == 0);
        start_as_a_program();
        int fds[2];
        assert(open_channel(fds) == 0);
        assert(close(fds[0]) == 0);
        struct broken_pipe_arg arg = {fds[1], 0};
        pthread_t writer;
        assert(pthread_create(&writer, NULL, write_to_broken_pipe, &arg) == 0);
        assert(pthread_join(writer, NULL) == 0);
        if (arg.result != -EPIPE) fprintf(stderr, "the write answered %ld\n", arg.result);
        _exit(arg.result == -EPIPE ? 0 : 1);
    }
    int status = 0;
    assert(waitpid(pid, &status, 0) == pid);
    if (WIFSIGNALED(status)) fprintf(stderr, "the writing process ended by signal %d\n", WTERMSIG(status));
    assert(WIFEXITED(status) && WEXITSTATUS(status) == 0);
}

static void broken_pipe_beside_another_thread(void) { broken_channel_beside_another_thread(open_pipe); }
static void broken_socket_beside_another_thread(void) { broken_channel_beside_another_thread(open_socket_pair); }

/* Two processes share a full pipe, as a parent and the child it forked
 * share their standard output, and each blocks in a write to it: the child's
 * started first. The reader frees one byte at a time until the child's write
 * finishes, then goes while the parent's write is still waiting. Neither
 * process is ended by SIGPIPE: the parent's write answers EPIPE. */
struct small_writes {
    int fd;
    long result;
};

static void *write_until_refused(void *ptr) {
    struct small_writes *w = ptr;
    do {
        w->result = linea_write_some(w->fd, ADDRESS("p"), 1);
    } while (w->result > 0);
    return NULL;
}

static void pipe_shared_with_a_child(void) {
    const pid_t pid = fork();
    assert(pid >= 0);
    if (pid == 0) {
        struct sigaction action;
        memset(&action, 0, sizeof action);
        action.sa_handler = SIG_DFL;
        assert(sigemptyset(&action.sa_mask) == 0);
        assert(sigaction(SIGPIPE, &action, NULL) == 0);
        start_as_a_program();
        int fds[2];
        assert(pipe(fds) == 0);
        const int flags = fcntl(fds[1], F_GETFL);
        assert(fcntl(fds[1], F_SETFL, flags | O_NONBLOCK) == 0);
        char fill[4096];
        memset(fill, 'f', sizeof fill);
        while (write(fds[1], fill, sizeof fill) > 0) {
        }
        assert(fcntl(fds[1], F_SETFL, flags) == 0);
        const pid_t child = fork();
        assert(child >= 0);
        if (child == 0) {
            assert(close(fds[0]) == 0);
            _exit(linea_write_some(fds[1], ADDRESS("c"), 1) == 1 ? 0 : 1);
        }
        struct timespec pause_for = {0, 100000000};
        nanosleep(&pause_for, 0);
        struct small_writes w = {fds[1], 0};
        pthread_t writer;
        assert(pthread_create(&writer, NULL, write_until_refused, &w) == 0);
        nanosleep(&pause_for, 0);
        int status = 0;
        char drained;
        struct timespec between = {0, 10000000};
        while (waitpid(child, &status, WNOHANG) == 0) {
            if (read(fds[0], &drained, 1) != 1) _exit(2);
            nanosleep(&between, 0);
        }
        assert(WIFEXITED(status) && WEXITSTATUS(status) == 0);
        assert(close(fds[0]) == 0);
        assert(pthread_join(writer, NULL) == 0);
        if (w.result != -EPIPE) fprintf(stderr, "the parent's write answered %ld\n", w.result);
        _exit(w.result == -EPIPE ? 0 : 1);
    }
    int status = 0;
    assert(waitpid(pid, &status, 0) == pid);
    if (WIFSIGNALED(status)) fprintf(stderr, "the parent writing beside its child ended by signal %d\n", WTERMSIG(status));
    assert(WIFEXITED(status) && WEXITSTATUS(status) == 0);
}

static void random_bytes(void) {
    unsigned char bytes[300];
    memset(bytes, 0x55, sizeof(bytes));
    assert(linea_random_bytes(0, 0) == 0);
    assert(linea_random_bytes(0, 1) == -EFAULT);
    assert(linea_random_bytes(ULONG_MAX, 2) == -EOVERFLOW);
    assert(linea_random_bytes(ADDRESS(bytes), sizeof(bytes)) == 256);
    for (size_t i = 256; i < sizeof(bytes); ++i) assert(bytes[i] == 0x55);
    assert(linea_random_bytes(ADDRESS(bytes + 256), 44) == 44);
    unsigned long first[2] = {0, 0};
    unsigned long second[2] = {0, 0};
    assert(linea_random_words(&first[0], &first[1]) == 0);
    assert(linea_random_words(&second[0], &second[1]) == 0);
    /* Two reads of 128 random bits agree with probability 2^-128. */
    assert(first[0] != second[0] || first[1] != second[1]);
}

static void short_write(void) {
    int pipe_fds[2];
    assert(pipe(pipe_fds) == 0);
    assert(fcntl(pipe_fds[1], F_SETFL, O_NONBLOCK) == 0);
    const size_t size = 1024U * 1024U;
    char *bytes = malloc(size);
    assert(bytes != NULL);
    memset(bytes, 'x', size);
    const long count = linea_write_some(pipe_fds[1], ADDRESS(bytes), (unsigned long)size);
    assert(count > 0 && (unsigned long)count < size);
    while (linea_write_some(pipe_fds[1], ADDRESS(bytes), (unsigned long)size) > 0) {}
    assert(linea_write_some(pipe_fds[1], ADDRESS(bytes), (unsigned long)size) == -EAGAIN);
    free(bytes);
    assert(close(pipe_fds[0]) == 0);
    assert(close(pipe_fds[1]) == 0);
}

static void check_contents(int parent, const char *name, const char *expected) {
    const long result = linea_open_at(parent, ADDRESS(name), EXTENT(name), 0, 0);
    assert(result >= 0 && result <= INT_MAX);
    char bytes[32] = {0};
    assert(linea_read_some((int)result, ADDRESS(bytes), sizeof(bytes)) == (long)strlen(expected));
    assert(memcmp(bytes, expected, strlen(expected)) == 0);
    assert(linea_close((int)result) == 0);
}

static void searchable_parent(void) {
    if (geteuid() == 0) {
        puts("native I/O: search-only directory permissions skipped for root");
        return;
    }
    char directory[] = "/tmp/linea-native-search-XXXXXX";
    assert(mkdtemp(directory) != NULL);
    assert(chmod(directory, 0300) == 0);
    errno = 0;
    assert(open(directory, O_RDONLY | O_DIRECTORY | O_CLOEXEC) == -1);
    assert(errno == EACCES);

    const long opened = linea_open_parent(ADDRESS(directory), EXTENT(directory));
    if (opened < 0) {
        assert(chmod(directory, 0700) == 0);
        assert(rmdir(directory) == 0);
    }
    assert(opened >= 0 && opened <= INT_MAX);
    const int parent = (int)opened;
    assert((fcntl(parent, F_GETFD) & FD_CLOEXEC) != 0);
    const long created = linea_open_at(parent, ADDRESS("before"), EXTENT("before"), 1, 0600);
    assert(created >= 0 && created <= INT_MAX);
    assert(linea_write_some((int)created, ADDRESS("saved"), 5) == 5);
    const long held = linea_duplicate_fd((int)created);
    assert(held >= 0 && held <= INT_MAX);
    assert((fcntl((int)held, F_GETFD) & FD_CLOEXEC) != 0);
    assert(linea_same_file_at((int)held, parent, ADDRESS("before"), EXTENT("before")) == 1);
    assert(linea_sync_fd((int)created) == 0);
    assert(linea_close((int)created) == 0);
    assert(linea_mode_at(parent, ADDRESS("before"), EXTENT("before")) == 0600);
    assert(linea_publish_at(parent, ADDRESS("before"), EXTENT("before"),
                            ADDRESS("after"), EXTENT("after"), 0) == 0);
    assert(linea_same_file_at((int)held, parent, ADDRESS("before"), EXTENT("before")) == -ENOENT);
    assert(linea_same_file_at((int)held, parent, ADDRESS("after"), EXTENT("after")) == 1);
    assert(symlinkat("after", parent, "before") == 0);
    assert(linea_same_file_at((int)held, parent, ADDRESS("before"), EXTENT("before")) == 0);
    assert(linea_unlink_at(parent, ADDRESS("before"), EXTENT("before")) == 0);
    assert(linea_close((int)held) == 0);
    check_contents(parent, "after", "saved");
    assert(linea_unlink_at(parent, ADDRESS("after"), EXTENT("after")) == 0);
    assert(linea_close(parent) == 0);
    assert(chmod(directory, 0700) == 0);
    assert(rmdir(directory) == 0);
}

static void filesystem(void) {
    char directory[] = "/tmp/linea-native-io-XXXXXX";
    assert(mkdtemp(directory) != NULL);
    const long opened = linea_open_parent(ADDRESS(directory), EXTENT(directory));
    assert(opened >= 0 && opened <= INT_MAX);
    const int parent = (int)opened;
    assert((fcntl(parent, F_GETFD) & FD_CLOEXEC) != 0);
    char moved[sizeof(directory) + 8];
    const int moved_length = snprintf(moved, sizeof(moved), "%s-moved", directory);
    assert(moved_length > 0 && (size_t)moved_length < sizeof(moved));
    assert(rename(directory, moved) == 0);
    const char bad[] = {'a', 0, 'b', 0};
    assert(linea_open_at(parent, ADDRESS(bad), sizeof(bad), 1, 0600) == -EINVAL);
    assert(linea_open_at(parent, ADDRESS("../x"), 5, 1, 0600) == -EINVAL);
    assert(linea_open_at(parent, ADDRESS("."), 2, 1, 0600) == -EINVAL);
    assert(linea_open_at(parent, ADDRESS("x"), 1, 1, 0600) == -EINVAL);
    assert(linea_open_at(parent, ADDRESS("x"), 2, 3, 0600) == -EINVAL);
    assert(linea_open_at(parent, ADDRESS("x"), 2, 1, 01000) == -EINVAL);
    assert(linea_mode_at(parent, ADDRESS("missing"), 8) == -ENOENT);

    const mode_t previous_mask = umask(0077);
    long fd = linea_open_at(parent, ADDRESS("masked"), 7, 1, 0666);
    umask(previous_mask);
    assert(fd >= 0 && fd <= INT_MAX);
    assert(linea_close((int)fd) == 0);
    assert(linea_mode_at(parent, ADDRESS("masked"), 7) == 0600);
    assert(linea_unlink_at(parent, ADDRESS("masked"), 7) == 0);
    const char raw_name[] = {(char)0xff, 0};
    const int raw_expected = openat(parent, raw_name, O_WRONLY | O_CREAT | O_EXCL, 0600);
    const int raw_error = raw_expected < 0 ? errno : 0;
    if (raw_expected >= 0) {
        assert(close(raw_expected) == 0);
        assert(unlinkat(parent, raw_name, 0) == 0);
    }
    fd = linea_open_at(parent, ADDRESS(raw_name), sizeof(raw_name), 1, 0600);
    if (raw_expected < 0) {
        assert(fd == -(long)raw_error);
    } else {
        assert(fd >= 0 && fd <= INT_MAX);
        assert(linea_close((int)fd) == 0);
        assert(linea_unlink_at(parent, ADDRESS(raw_name), sizeof(raw_name)) == 0);
    }

    fd = linea_open_at(parent, ADDRESS("old"), 4, 1, 0600);
    assert(fd >= 0 && fd <= INT_MAX);
    assert((fcntl((int)fd, F_GETFD) & FD_CLOEXEC) != 0);
    assert(linea_write_some((int)fd, ADDRESS("old"), 3) == 3);
    assert(linea_close((int)fd) == 0);
    assert(linea_open_at(parent, ADDRESS("old"), 4, 1, 0600) == -EEXIST);
    fd = linea_open_at(parent, ADDRESS("temp"), 5, 1, 0600);
    assert(fd >= 0 && fd <= INT_MAX);
    assert(linea_write_some((int)fd, ADDRESS("new"), 3) == 3);
    assert(linea_set_mode((int)fd, 0640) == 0);
    assert(linea_close((int)fd) == 0);
    assert(linea_mode_at(parent, ADDRESS("temp"), 5) == 0640);
    assert(linea_publish_at(parent, ADDRESS("temp"), 5, ADDRESS("old"), 4, 0) == -EEXIST);
    check_contents(parent, "old", "old");
    check_contents(parent, "temp", "new");
    assert(linea_publish_at(parent, ADDRESS("temp"), 5, ADDRESS("new"), 4, 0) == 0);
    assert(linea_mode_at(parent, ADDRESS("temp"), 5) == -ENOENT);
    assert(linea_publish_at(parent, ADDRESS("new"), 4, ADDRESS("old"), 4, 1) == 0);
    check_contents(parent, "old", "new");
    assert(linea_mode_at(parent, ADDRESS("old"), 4) == 0640);

    assert(symlinkat("old", parent, "link") == 0);
    check_contents(parent, "link", "new");
    assert(symlink(moved, directory) == 0);
    const long linked_parent = linea_open_parent(ADDRESS(directory), EXTENT(directory));
    assert(linked_parent >= 0 && linked_parent <= INT_MAX);
    check_contents((int)linked_parent, "link", "new");
    assert(linea_close((int)linked_parent) == 0);
    assert(unlink(directory) == 0);
    assert(linea_mode_at(parent, ADDRESS("link"), 5) == -ELOOP);
    assert(linea_open_at(parent, ADDRESS("link"), 5, 1, 0600) == -EEXIST);
    assert(linea_open_at(parent, ADDRESS("link"), 5, 2, 0600) == -ELOOP);
    check_contents(parent, "old", "new");
    assert(linea_unlink_at(parent, ADDRESS("link"), 5) == 0);
    assert(linea_unlink_at(parent, ADDRESS("old"), 4) == 0);
    assert(linea_unlink_at(parent, ADDRESS("old"), 4) == -ENOENT);
    assert(linea_close(parent) == 0);
    assert(rmdir(moved) == 0);
}

static void error_categories(void) {
    assert(linea_io_category(ENOENT) == LINEA_IO_NOT_FOUND);
    assert(linea_io_category(EACCES) == LINEA_IO_PERMISSION_DENIED);
    assert(linea_io_category(EPERM) == LINEA_IO_PERMISSION_DENIED);
    assert(linea_io_category(EEXIST) == LINEA_IO_ALREADY_EXISTS);
    assert(linea_io_category(EAGAIN) == LINEA_IO_WOULD_BLOCK);
    assert(linea_io_category(EWOULDBLOCK) == LINEA_IO_WOULD_BLOCK);
    assert(linea_io_category(EPIPE) == LINEA_IO_BROKEN_PIPE);
    assert(linea_io_category(EINTR) == LINEA_IO_INTERRUPTED);
    assert(linea_io_category(EINVAL) == LINEA_IO_INVALID_INPUT);
    assert(linea_io_category(ENOTDIR) == LINEA_IO_NOT_DIRECTORY);
    assert(linea_io_category(EISDIR) == LINEA_IO_IS_DIRECTORY);
    assert(linea_io_category(ENOSYS) == LINEA_IO_UNSUPPORTED);
    assert(linea_io_category(ENOTSUP) == LINEA_IO_UNSUPPORTED);
    assert(linea_io_category(ENOSPC) == LINEA_IO_NO_SPACE);
    assert(linea_io_category(ENOMEM) == LINEA_IO_RESOURCE_EXHAUSTED);
    assert(linea_io_category(EMFILE) == LINEA_IO_RESOURCE_EXHAUSTED);
    assert(linea_io_category(ENFILE) == LINEA_IO_RESOURCE_EXHAUSTED);
    assert(linea_io_category(ELOOP) == LINEA_IO_SYMLINK);
    assert(linea_io_category(EBADF) == LINEA_IO_INVALID_DESCRIPTOR);
    assert(linea_io_category(ETIMEDOUT) == LINEA_IO_TIMED_OUT);
    assert(linea_io_category(ECONNRESET) == LINEA_IO_CONNECTION_RESET);
    assert(linea_io_category(ECONNABORTED) == LINEA_IO_CONNECTION_RESET);
    assert(linea_io_category(ECONNREFUSED) == LINEA_IO_CONNECTION_REFUSED);
    assert(linea_io_category(EADDRINUSE) == LINEA_IO_ADDRESS_IN_USE);
    assert(linea_io_category(INT_MAX) == LINEA_IO_OTHER);
}

static void positional_io(void) {
    char template[] = "/tmp/linea_pos_XXXXXX";
    int fd = mkstemp(template);
    assert(fd >= 0);
    unlink(template);

    assert(linea_read_at(fd, 0, 0, 0) == 0);
    assert(linea_write_at(fd, 0, 0, 0) == 0);
    assert(linea_read_at(fd, 0, 1, 0) == -EFAULT);
    assert(linea_write_at(fd, 0, 1, 0) == -EFAULT);

    assert(linea_write_at(fd, ADDRESS("hello world"), 11, 0) == 11);
    assert(linea_write_at(fd, ADDRESS("linea"), 5, 6) == 5);

    char buf[16] = {0};
    assert(linea_read_at(fd, ADDRESS(buf), 5, 0) == 5);
    assert(memcmp(buf, "hello", 5) == 0);

    memset(buf, 0, sizeof(buf));
    assert(linea_read_at(fd, ADDRESS(buf), 5, 6) == 5);
    assert(memcmp(buf, "linea", 5) == 0);

    assert(linea_close(fd) == 0);
}

/* Read one record from `stream`, answering the name length, and copy the name
 * into `name` NUL-terminated. */
static long next_entry(unsigned long stream, uint64_t *record, uint8_t follow, char *name) {
    const long length = linea_dir_next(stream, ADDRESS(record), LINEA_DIR_RECORD_BYTES, follow);
    if (length > 0) {
        memcpy(name, (const char *)record + LINEA_DIR_RECORD_HEADER, (size_t)length);
        name[length] = '\0';
    }
    return length;
}

static void directory_streams(void) {
    /* The modes below are what the test asks for under the common umask. */
    const mode_t previous_mask = umask(022);
    char directory[] = "/tmp/linea-native-walk-XXXXXX";
    assert(mkdtemp(directory) != NULL);
    const long opened = linea_open_parent(ADDRESS(directory), EXTENT(directory));
    assert(opened >= 0 && opened <= INT_MAX);
    const int parent = (int)opened;
    assert(linea_make_dir_at(parent, ADDRESS("sub"), 4, 0700) == 0);
    assert(linea_make_dir_at(parent, ADDRESS("sub"), 4, 0700) == -EEXIST);
    assert(linea_make_dir_at(parent, ADDRESS("bad"), 4, 01000) == -EINVAL);
    const long file = linea_open_at(parent, ADDRESS("data"), 5, 1, 0640);
    assert(file >= 0 && file <= INT_MAX);
    assert(linea_write_some((int)file, ADDRESS("12345"), 5) == 5);
    assert(linea_close((int)file) == 0);
    assert(linea_symlink_at(parent, ADDRESS("link"), 5, ADDRESS("sub"), 4) == 0);
    assert(linea_symlink_at(parent, ADDRESS("gone"), 5, ADDRESS("missing"), 8) == 0);

    unsigned long stream = 0;
    assert(linea_dir_open(ADDRESS("/no/such/linea"), EXTENT("/no/such/linea"), 1, &stream) == -ENOENT);
    assert(linea_dir_open(ADDRESS(directory), EXTENT(directory), 1, &stream) == 0);
    uint64_t record[LINEA_DIR_RECORD_BYTES / sizeof(uint64_t) + 1];
    assert(linea_dir_next(stream, ADDRESS(record), LINEA_DIR_RECORD_BYTES - 1, 0) == -EINVAL);
    char name[LINEA_DIR_RECORD_BYTES];
    int seen = 0;
    long length;
    while ((length = next_entry(stream, record, 0, name)) > 0) {
        if (strcmp(name, "sub") == 0) {
            assert(record[0] == 1 && record[1] == 0700 && record[5] == 0);
            seen |= 1;
        } else if (strcmp(name, "data") == 0) {
            assert(record[0] == 0 && record[2] == 5 && record[1] == 0640 && record[5] == 0);
            assert(record[3] > 1700000000ULL && record[4] < 1000000000ULL);
            seen |= 2;
        } else if (strcmp(name, "link") == 0) {
            assert(record[0] == 2 && record[5] == 0);
            seen |= 4;
        } else {
            /* The directory holds nothing but these four entries. */
            assert(strcmp(name, "gone") == 0);
            assert(record[0] == 2 && record[5] == 0);
            seen |= 8;
        }
    }
    assert(length == 0 && seen == 15);
    assert(next_entry(stream, record, 0, name) == 0);
    unsigned long device = 0;
    unsigned long inode = 0;
    unsigned long born = 7;
    unsigned long born_nanoseconds = 7;
    struct stat info;
    assert(stat(directory, &info) == 0);
    const long identified = linea_dir_identity(stream, &device, &inode, &born, &born_nanoseconds);
    assert(identified == 0 || identified == 1);
    assert(device == (unsigned long)info.st_dev && inode == (unsigned long)info.st_ino);
#if defined(__APPLE__)
    /* macOS keeps a birth time on every directory. */
    assert(identified == 0);
    assert(born == (unsigned long)(long)info.st_birthtimespec.tv_sec);
    assert(born_nanoseconds == (unsigned long)info.st_birthtimespec.tv_nsec);
#endif
    if (identified == 1) assert(born == 0 && born_nanoseconds == 0);
#if defined(__APPLE__)
    /* devfs keeps no create time and reports it as zero, which is not a birth
     * time two directories could be told apart by. */
    unsigned long dev_stream = 0;
    assert(linea_dir_open(ADDRESS("/dev"), EXTENT("/dev"), 1, &dev_stream) == 0);
    unsigned long dev_device = 0;
    unsigned long dev_inode = 0;
    unsigned long dev_born = 7;
    unsigned long dev_born_nanoseconds = 7;
    assert(linea_dir_identity(dev_stream, &dev_device, &dev_inode, &dev_born, &dev_born_nanoseconds) == 1);
    assert(dev_born == 0 && dev_born_nanoseconds == 0);
    assert(linea_dir_close(dev_stream) == 0);
#endif

    /* Opening a link to a directory without following it is refused; with
     * following, it lists the directory it names. */
    unsigned long child = 0;
    const long refused = linea_dir_open_at(stream, ADDRESS("link"), 5, 0, &child);
    assert(refused == -ELOOP || refused == -ENOTDIR);
    assert(linea_dir_open_at(stream, ADDRESS("sub"), 4, 0, &child) == 0);
    assert(next_entry(child, record, 0, name) == 0);
    assert(linea_dir_close(child) == 0);
    assert(linea_dir_open_at(stream, ADDRESS("link"), 5, 1, &child) == 0);
    assert(linea_dir_close(child) == 0);
    assert(linea_dir_open_at(stream, ADDRESS("data"), 5, 1, &child) == -ENOTDIR);
    assert(linea_dir_open_at(stream, ADDRESS("a/b"), 4, 1, &child) == -EINVAL);

    /* Reopening a chain holds each directory but the last to its identity. */
    assert(linea_make_dir_at(parent, ADDRESS("sub/inner"), 10, 0700) == -EINVAL);
    char inner[sizeof(directory) + 16];
    assert(snprintf(inner, sizeof(inner), "%s/sub/inner", directory) > 0);
    assert(mkdir(inner, 0700) == 0);
    struct stat sub_info;
    char sub[sizeof(directory) + 8];
    assert(snprintf(sub, sizeof(sub), "%s/sub", directory) > 0);
    assert(stat(sub, &sub_info) == 0);
    uint64_t identity[2] = {(unsigned long)sub_info.st_dev, (unsigned long)sub_info.st_ino};
    const char chain[] = "sub\0inner";
    unsigned long failed = 99;
    assert(linea_dir_reopen(stream, ADDRESS(chain), sizeof(chain), ADDRESS(identity), sizeof(identity), 0, &failed, &child) == 0);
    assert(next_entry(child, record, 0, name) == 0);
    assert(linea_dir_close(child) == 0);
    identity[1] += 1;
    assert(linea_dir_reopen(stream, ADDRESS(chain), sizeof(chain), ADDRESS(identity), sizeof(identity), 0, &failed, &child) == 1);
    assert(failed == 0);
    identity[1] -= 1;
    const char missing[] = "sub\0none";
    assert(linea_dir_reopen(stream, ADDRESS(missing), sizeof(missing), ADDRESS(identity), sizeof(identity), 0, &failed, &child) == -ENOENT);
    assert(failed == 1);
    const char through_link[] = "link\0inner";
    const long refused_link = linea_dir_reopen(stream, ADDRESS(through_link), sizeof(through_link), ADDRESS(identity), sizeof(identity), 0, &failed, &child);
    assert((refused_link == -ELOOP || refused_link == -ENOTDIR) && failed == 0);
    assert(linea_dir_reopen(stream, ADDRESS(chain), sizeof(chain), ADDRESS(identity), 8, 0, &failed, &child) == -EINVAL);
    /* The parent of `sub` is the directory the test made. */
    unsigned long up = 0;
    assert(linea_dir_reopen(stream, ADDRESS(chain), sizeof(chain), ADDRESS(identity), sizeof(identity), 0, &failed, &child) == 0);
    assert(linea_dir_open_up(child, &up) == 0);
    unsigned long up_device = 0;
    unsigned long up_inode = 0;
    unsigned long up_born = 0;
    unsigned long up_born_nanoseconds = 0;
    assert(linea_dir_identity(up, &up_device, &up_inode, &up_born, &up_born_nanoseconds) >= 0);
    assert(up_device == identity[0] && up_inode == identity[1]);
    assert(linea_dir_close(up) == 0);
    assert(linea_dir_close(child) == 0);
    assert(rmdir(inner) == 0);
    assert(linea_dir_close(stream) == 0);

    /* Following links describes what each names, and a dangling link reports
     * the errno of reading it. */
    assert(linea_dir_open(ADDRESS(directory), EXTENT(directory), 1, &stream) == 0);
    seen = 0;
    while ((length = next_entry(stream, record, 1, name)) > 0) {
        if (strcmp(name, "link") == 0) {
            assert(record[0] == 1 && record[5] == 0);
            seen |= 1;
        } else if (strcmp(name, "gone") == 0) {
            assert(record[5] == ENOENT && record[2] == 0);
            seen |= 2;
        }
    }
    assert(length == 0 && seen == 3);
    assert(linea_dir_close(stream) == 0);

    assert(linea_remove_dir_at(parent, ADDRESS("data"), 5) == -ENOTDIR);
    assert(linea_unlink_at(parent, ADDRESS("gone"), 5) == 0);
    assert(linea_unlink_at(parent, ADDRESS("link"), 5) == 0);
    assert(linea_unlink_at(parent, ADDRESS("data"), 5) == 0);
    assert(linea_remove_dir_at(parent, ADDRESS("sub"), 4) == 0);
    assert(linea_remove_dir_at(parent, ADDRESS("sub"), 4) == -ENOENT);
    assert(linea_close(parent) == 0);
    assert(rmdir(directory) == 0);
    umask(previous_mask);
}

static void executable_image(void) {
    const long opened = linea_executable_open();
    assert(opened >= 0);
    const int fd = (int)opened;
    struct stat st;
    assert(fstat(fd, &st) == 0 && S_ISREG(st.st_mode));
    unsigned char magic[4];
    assert(read(fd, magic, sizeof(magic)) == sizeof(magic));
#if defined(__APPLE__)
    assert(magic[0] == 0xcf && magic[1] == 0xfa && magic[2] == 0xed && magic[3] == 0xfe);
#elif defined(__linux__)
    assert(magic[0] == 0x7f && magic[1] == 'E' && magic[2] == 'L' && magic[3] == 'F');
#endif
    assert(linea_executable_validate(fd) == 0);
    assert(close(fd) == 0);
    assert(linea_executable_validate(fd) == -EBADF);
}

int main(void) {
    error_categories();
    executable_image();
    transfers();
    random_bytes();
    broken_pipe();
    concurrent_broken_pipe();
    broken_pipe_still_signals_other_writers();
    broken_pipe_beside_another_thread();
    broken_socket_beside_another_thread();
    pipe_shared_with_a_child();
    positional_io();
    short_write();
    searchable_parent();
    filesystem();
    directory_streams();
    puts("native I/O: transfers, short writes, SIGPIPE, atomic files and directory streams passed");
    return 0;
}
