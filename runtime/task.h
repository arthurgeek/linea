#ifndef LINEA_TASK_H
#define LINEA_TASK_H

#include <stdint.h>

/* A task runs on a thread or fiber, with one session to its creator. A task
 * and an endpoint are named by an unsigned long the runtime hands out. Each
 * session queues at most two values one end has sent and the other has not
 * received: a send copies its value in and returns, waiting only while two
 * are queued, and a choice is a send of its branch number.
 *
 * Happens-before: everything the creator did before `linea_task_start` is
 * visible to the body; everything a task did before a send is visible to its
 * peer once the matching receive returns; everything the body did is visible
 * once `linea_chan_close` on the handle returns. The start latch or carrier
 * queue publishes the body. Session and close edges use the lock of the
 * session's park (`park.h`). */

/* What a started task calls: the task's own endpoint, then the
 * address and length of the bytes its body is kept in. */
typedef void (*linea_task_entry)(unsigned long endpoint, unsigned long at, unsigned long len);

/* What the task that joins another calls with the address `linea_task_start`
 * was given for it and the bytes' length, to release those bytes. */
typedef void (*linea_task_release)(unsigned long at, unsigned long len);

/* Prepare a task with a stack of `stack_bytes`, without running its body.
 * Identity zero selects a system thread; a loop selects a fiber.
 * The result is the task or a negated errno. A failure leaves no record,
 * stack or execution resource behind. */
long linea_task_prepare_on(unsigned long stack_bytes, unsigned long identity);

/* Make a prepared task runnable: it calls `entry` with `at` and `len`,
 * and returns, and the task that joins it calls `release` with
 * `release_at` and `len`. The call cannot fail. The result is the creator's
 * endpoint, the task's handle. */
unsigned long linea_task_start(unsigned long task, linea_task_entry entry, linea_task_release release, unsigned long at,
                               unsigned long len, unsigned long release_at);

/* Compiler-only body proof; it applies to the prepared task, not its caller. */
unsigned long linea_task_start_migratable(unsigned long task, linea_task_entry entry, linea_task_release release, unsigned long at,
                                          unsigned long len, unsigned long release_at);

/* Cancel prepared execution without running its body and
 * free what `linea_task_prepare_on` made. */
void linea_task_cancel(unsigned long task);

/* Consume the creator's final receive and close in one wait. The peer
 * sends one result of exactly len bytes and then closes its end. */
void linea_task_join_result(unsigned long endpoint, unsigned long at, unsigned long len);

/* Queue a copy of the `len` bytes at `at` for the peer of `endpoint`, and
 * return; wait first while two values are queued. The bytes at `at` may be
 * reused as soon as the call returns. */
void linea_chan_send(unsigned long endpoint, unsigned long at, unsigned long len);

/* Wait until the peer of `endpoint` has queued a value, and copy the oldest
 * one's `len` bytes to `at`. */
void linea_chan_recv(unsigned long endpoint, unsigned long at, unsigned long len);

/* Send the branch a choice takes, 0 for the left one and 1 for the right
 * one, as `linea_chan_send` does. */
void linea_chan_choose(unsigned long endpoint, uint8_t branch);

/* Wait until the peer of `endpoint` chooses, and return its branch. */
uint8_t linea_chan_offer(unsigned long endpoint);

/* Finish one end of a session at its end state. The task's own end returns
 * at once, wherever its body sent it. The handle's returns only once the body
 * has returned and the execution has retired, and it then releases the bytes
 * the body was kept in, in the calling task. The session is freed by the
 * second of the two ends to close, and a session freed with a value still
 * queued stops the program. */
void linea_chan_close(unsigned long endpoint);

struct linea_registration;

/* Watch `endpoint` for a wait set: `r` is signalled once a value the peer
 * sent or chose is queued for it, or, with `returned` set on a handle, once the task's body
 * has returned. Whichever happened before the call signals it at once. */
void linea_chan_watch(unsigned long endpoint, struct linea_registration *r, int returned);

/* Stop watching `endpoint`. Once this returns no source of it signals the
 * registration it was watched for. */
void linea_chan_unwatch(unsigned long endpoint);

/* Wait until the peer of `endpoint` has queued a value or timeout elapses.
 * Returns 1 if received, 0 on timeout, leaving the queue as it was. */
uint8_t linea_chan_recv_until(unsigned long endpoint, unsigned long at, unsigned long len, unsigned long timeout_ns);

/* An owning task's call queue: many callers, one owner. A call hands the
 * owner the `len` bytes at `at` and returns once the owner has answered it
 * with `answer_len` bytes, copied to `answer_at`, so everything the caller did
 * before the call happens before the owner's work on it, and that work
 * happens before the call returns. Calls are served one at a time. Opening
 * answers the queue, or zero where its record cannot be allocated or its lock
 * initialised. */
unsigned long linea_owner_open(void);
void linea_owner_call(unsigned long queue, unsigned long at, unsigned long len, unsigned long answer_at,
                      unsigned long answer_len);
/* Wait for the next call and copy its `len` bytes to `at`, answering 1, or
 * answer 0 once the queue is closed and no call waits. */
uint8_t linea_owner_next(unsigned long queue, unsigned long at, unsigned long len);
/* Answer the call `linea_owner_next` answered with the `len` bytes at `at`,
 * copied to the caller's answer bytes. */
void linea_owner_answer(unsigned long queue, unsigned long at, unsigned long len);
/* Finish the call `linea_owner_answer` answered, releasing its caller. */
void linea_owner_done(unsigned long queue);
/* Accept no further calls; the owner's next wait answers 0. */
void linea_owner_close(unsigned long queue);
void linea_owner_free(unsigned long queue);

#endif
