/* Exercise the terminal Metal observation contract without depending on a
 * driver being able to inject a lost timeline signal on demand. */
#include <stdlib.h>
#include <dlfcn.h>
#include <string.h>

enum refusal { available, host_memory, framework, symbol_missing, no_device, no_queue,
    no_class, no_capacity, descriptor_failure, product_memory, product_failure };
static enum refusal injected;
static void *test_calloc(size_t n, size_t size) {
    return injected == host_memory ? NULL : calloc(n, size);
}
static void *test_dlopen(const char *name, int flags) {
    return injected == framework ? NULL : dlopen(name, flags);
}
static void *test_dlsym(void *handle, const char *name) {
    if (injected == symbol_missing && !strcmp(name, "MTLCreateSystemDefaultDevice")) return NULL;
    return dlsym(handle, name);
}
#define calloc test_calloc
#define dlopen test_dlopen
#define dlsym test_dlsym
#include "../../gpu_metal.c"
#undef calloc
#undef dlopen
#undef dlsym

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

static metal_object fixture_device(void) {
    return injected == no_device ? NULL : &injected;
}

static metal_object fixture_class(const char *name) {
    return injected == no_class && !strcmp(name, "MPSMatrix") ? NULL : &injected;
}

static metal_object fixture_object(metal_object object, metal_selector selector) {
    if (injected == no_queue && !strcmp(selector, "newCommandQueue")) return NULL;
    if (injected == product_memory && !strcmp(selector, "alloc")) return NULL;
    return object;
}

static unsigned long fixture_capacity(metal_object object, metal_selector selector) {
    (void)object; (void)selector;
    return injected == no_capacity ? 0 : 4096;
}

static metal_object fixture_descriptor(metal_object object, metal_selector selector,
        unsigned long rows, unsigned long columns, unsigned long batches,
        unsigned long stride, unsigned long plane, uint32_t type) {
    (void)selector; (void)rows; (void)columns; (void)batches; (void)stride; (void)plane; (void)type;
    return injected == descriptor_failure ? NULL : object;
}

static metal_object fixture_product(metal_object object, metal_selector selector, metal_object device,
        signed char left, signed char right, unsigned long rows, unsigned long columns,
        unsigned long inner, double alpha, double beta) {
    (void)selector; (void)device; (void)left; (void)right; (void)rows; (void)columns;
    (void)inner; (void)alpha; (void)beta;
    return injected == product_failure ? NULL : object;
}

static int admission_failures(void) {
    const int opening[] = { 0, -ENOMEM, -EIO, -EIO, -ENODEV, -EIO };
    for (injected = host_memory; injected <= symbol_missing; ++injected) {
        int failure = 0;
        if (linea_metal_open_default(&failure) || failure != opening[injected]) return 0;
    }
    struct linea_metal_device device = { .mps = &injected, .api = {
        .get_class = fixture_class, .selector = test_selector, .object = fixture_object,
        .pool_push = test_pool_push, .pool_pop = test_pool_pop, .action = test_action,
        .number = fixture_capacity, .matrix_descriptor = fixture_descriptor, .matrix_product = fixture_product,
    } };
    for (injected = no_device; injected <= no_queue; ++injected)
        if (default_device_queue(&device, fixture_device) != opening[injected]) return 0;
    const int planning[] = { 0, -ENOMEM, 0, 0, 0, 0, -ENODEV, -EIO, -EIO, -ENOMEM, -EIO };
    for (injected = host_memory; injected <= product_failure; ++injected) {
        if (!planning[injected]) continue;
        int failure = 0;
        if (linea_metal_mps_plan_new(&device, 1, 4, 4, 4, 0, 0, &failure) || failure != planning[injected]) return 0;
    }
    injected = available;
    int failure = 0;
    return !linea_metal_mps_plan_new(&device, 1, 64, 64, 64, 0, 0, &failure) && failure == -ENODEV;
}

int main(void) {
    if (!admission_failures()) return 1;
    if (!terminal_case(4, 20, 1, 0) || !terminal_case(4, 19, 0, 1) ||
            !terminal_case(5, 19, 0, 1) || !terminal_case(5, 20, 0, 0)) return 1;
    if (!ordinary_case(4, 1) || !ordinary_case(5, 1) || !ordinary_case(4, 0) ||
            !ordinary_case(5, 0) || !row_width_admission()) return 1;
    puts("metal_terminal_signal=passed,cases=4");
    return 0;
}
