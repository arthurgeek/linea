/* Exercise the terminal Metal observation contract without depending on a
 * driver being able to inject a lost timeline signal on demand. */
#include "../../gpu_metal.c"

#if !defined(__APPLE__)
#error This fixture exercises the Apple Metal message boundary.
#endif

struct observation {
    unsigned long status, signaled;
    unsigned waits, repairs;
};

static void *test_pool_push(void) { return NULL; }
static void test_pool_pop(void *pool) { (void)pool; }
static metal_selector test_selector(const char *name) { return (metal_selector)name; }

static unsigned long test_number(metal_object object, metal_selector selector) {
    struct observation *o = object;
    if (!o->waits) abort();
    if (!strcmp(selector, "status")) return o->status;
    if (!strcmp(selector, "signaledValue")) return o->signaled;
    abort();
}

static void test_action(metal_object object, metal_selector selector) {
    struct observation *o = object;
    if (strcmp(selector, "waitUntilCompleted")) abort();
    ++o->waits;
}

static void test_set_number(metal_object object, metal_selector selector, unsigned long value) {
    struct observation *o = object;
    if (!o->waits || strcmp(selector, "setSignaledValue:") || value <= o->signaled) abort();
    ++o->repairs;
    o->signaled = value;
}

static int terminal_case(unsigned long status, unsigned long signal, int result, unsigned repairs) {
    struct observation o = { .status = status, .signaled = signal };
    struct linea_metal_device device = { .event = &o, .api = {
        .selector = test_selector, .pool_push = test_pool_push, .pool_pop = test_pool_pop,
        .number = test_number, .action = test_action, .set_number = test_set_number,
    } };
    struct linea_metal_command command = { .device = &device, .command = &o, .committed = 1, .signal_value = 20 };
    return linea_metal_command_wait(&command) == result && o.waits == 1 && o.repairs == repairs && o.signaled == 20;
}

int main(void) {
    if (!terminal_case(4, 20, 1, 0) || !terminal_case(4, 19, 0, 1) ||
            !terminal_case(5, 19, 0, 1) || !terminal_case(5, 20, 0, 0)) return 1;
    puts("metal_terminal_signal=passed,cases=4");
    return 0;
}
