/* Exercise the terminal Metal observation contract without depending on a
 * driver being able to inject a lost timeline signal on demand. */
#include "../../gpu_metal.c"

#if !defined(__APPLE__)
#error This fixture exercises the Apple Metal message boundary.
#endif

struct observation {
    unsigned long status, signaled;
    unsigned waits, repairs;
    unsigned long width, capacity;
};

static void *test_pool_push(void) { return NULL; }
static void test_pool_pop(void *pool) { (void)pool; }
static metal_selector test_selector(const char *name) { return (metal_selector)name; }

static unsigned long test_number(metal_object object, metal_selector selector) {
    struct observation *o = object;
    if (!strcmp(selector, "threadExecutionWidth")) return o->width;
    if (!strcmp(selector, "maxTotalThreadsPerThreadgroup")) return o->capacity;
    if (!o->waits) abort();
    if (!strcmp(selector, "status")) return o->status;
    if (!strcmp(selector, "signaledValue")) return o->signaled;
    abort();
}

static void test_action(metal_object object, metal_selector selector) {
    struct observation *o = object;
    if (!strcmp(selector, "release")) return;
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
    return linea_metal_command_wait(&command) == result && linea_metal_command_wait(&command) == result &&
        o.waits == 1 && o.repairs == repairs && o.signaled == 20;
}

static int ordinary_case(unsigned long status, int observe) {
    struct observation o = { .status = status };
    struct linea_metal_device device = { .api = {
        .selector = test_selector, .pool_push = test_pool_push, .pool_pop = test_pool_pop,
        .number = test_number, .action = test_action,
    } };
    struct linea_metal_command *command = calloc(1, sizeof(*command));
    if (!command) return 0;
    command->device = &device;
    command->command = &o;
    command->committed = 1;
    int valid = !observe || (linea_metal_command_wait(command) == (status == 4) &&
        linea_metal_command_wait(command) == (status == 4));
    linea_metal_command_drop(command);
    return valid && o.waits == 1;
}

static int row_width_admission(void) {
    struct metal_api api = { .number = test_number, .selector = test_selector };
    struct observation o = { .capacity = 64 };
    for (o.width = 16; o.width <= 64; o.width *= 2) {
        if (metal_pipeline_compatible(&api, &o, "linea_matmul_rows") != (o.width == 32)) return 0;
        if (!metal_pipeline_compatible(&api, &o, "linea_matmul")) return 0;
    }
    o.width = 32;
    o.capacity = 32;
    return !metal_pipeline_compatible(&api, &o, "linea_matmul_rows");
}

int main(void) {
    if (!terminal_case(4, 20, 1, 0) || !terminal_case(4, 19, 0, 1) ||
            !terminal_case(5, 19, 0, 1) || !terminal_case(5, 20, 0, 0)) return 1;
    if (!ordinary_case(4, 1) || !ordinary_case(5, 1) || !ordinary_case(4, 0) ||
            !ordinary_case(5, 0) || !row_width_admission()) return 1;
    puts("metal_terminal_signal=passed,cases=4");
    return 0;
}
