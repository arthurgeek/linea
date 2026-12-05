/* Offscreen reference for the CPU traversal experiment. Linea provides
 * the exact Float32 axis bits and packed palette before timing. */
#include <arm_neon.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#pragma clang fp contract(off)

enum { workers = 8, limit = 64 };

static struct {
    pthread_mutex_t lock;
    pthread_cond_t submitted, finished;
    pthread_t threads[workers - 1];
    unsigned generation, pending;
    int stopping;
    size_t width, height, batches;
    atomic_size_t next;
    float *xs, *ys;
    uint32_t *pixels;
    uint32_t palette[limit + 1];
} frame;

static float32x4_t splat(float value) { return vdupq_n_f32(value); }

static uint32x4_t escape4(float32x4_t cr, float32x4_t ci) {
    const float32x4_t a = vsubq_f32(cr, splat(0.25f));
    const float32x4_t b = vaddq_f32(cr, splat(1.0f));
    const float32x4_t yy = vmulq_f32(ci, ci);
    const float32x4_t q = vaddq_f32(vmulq_f32(a, a), yy);
    const uint32x4_t cardioid = vcltq_f32(vmulq_f32(q, vaddq_f32(q, a)),
        vsubq_f32(vmulq_f32(splat(0.25f), yy), splat(0.0000001f)));
    const uint32x4_t bulb = vcltq_f32(vaddq_f32(vmulq_f32(b, b), yy),
        splat(0.0625f - 0.0000001f));
    uint32x4_t active = vmvnq_u32(vorrq_u32(cardioid, bulb));
    uint32x4_t counts = vbicq_u32(vdupq_n_u32(limit), active);
    float32x4_t zr = splat(0.0f), zi = zr;
    for (unsigned round = 0; round < limit && vmaxvq_u32(active); ++round) {
        const float32x4_t rr = vmulq_f32(zr, zr), ii = vmulq_f32(zi, zi);
        active = vbicq_u32(active, vcgtq_f32(vaddq_f32(rr, ii), splat(4.0f)));
        counts = vaddq_u32(counts, vandq_u32(active, vdupq_n_u32(1)));
        zi = vaddq_f32(vmulq_f32(vmulq_f32(splat(2.0f), zr), zi), ci);
        zr = vaddq_f32(vsubq_f32(rr, ii), cr);
    }
    return counts;
}

static void render_rows(size_t first, size_t end) {
    for (size_t y = first; y < end; ++y) {
        const float32x4_t ci = splat(frame.ys[y]);
        uint32_t *out = frame.pixels + y * frame.width;
        for (size_t x = 0; x < frame.width; x += 4) {
            uint32_t counts[4];
            vst1q_u32(counts, escape4(vld1q_f32(frame.xs + x), ci));
            for (unsigned lane = 0; lane < 4; ++lane)
                out[x + lane] = frame.palette[counts[lane]];
        }
    }
}

static void render_jobs(void) {
    for (;;) {
        const size_t job = atomic_fetch_add_explicit(&frame.next, 1, memory_order_relaxed);
        if (job >= frame.batches) return;
        render_rows(job * frame.height / frame.batches, (job + 1) * frame.height / frame.batches);
    }
}

static void *render_worker(void *unused) {
    (void)unused;
    unsigned generation = 0;
    pthread_mutex_lock(&frame.lock);
    for (;;) {
        while (frame.generation == generation && !frame.stopping)
            pthread_cond_wait(&frame.submitted, &frame.lock);
        if (frame.stopping) break;
        generation = frame.generation;
        pthread_mutex_unlock(&frame.lock);
        render_jobs();
        pthread_mutex_lock(&frame.lock);
        if (!--frame.pending) pthread_cond_signal(&frame.finished);
    }
    pthread_mutex_unlock(&frame.lock);
    return NULL;
}

int32_t mandelbrot_neon_open(const uint8_t *xs, const uint8_t *ys, const uint8_t *palette,
                             uint64_t width, uint64_t height) {
    if (!width || width % 4 || !height || width > SIZE_MAX / sizeof(uint32_t) / height) return 0;
    frame.width = (size_t)width;
    frame.height = (size_t)height;
    frame.xs = malloc(width * sizeof(float));
    frame.ys = malloc(height * sizeof(float));
    frame.pixels = malloc(width * height * sizeof(uint32_t));
    if (!frame.xs || !frame.ys || !frame.pixels) abort();
    memcpy(frame.xs, xs, width * sizeof(float));
    memcpy(frame.ys, ys, height * sizeof(float));
    memcpy(frame.palette, palette, sizeof(frame.palette));
    frame.generation = 0;
    frame.stopping = 0;
    if (pthread_mutex_init(&frame.lock, NULL) ||
        pthread_cond_init(&frame.submitted, NULL) || pthread_cond_init(&frame.finished, NULL)) abort();
    for (unsigned i = 0; i < workers - 1; ++i)
        if (pthread_create(&frame.threads[i], NULL, render_worker, NULL)) abort();
    return 1;
}

void mandelbrot_neon_draw(uint64_t batches) {
    if (!batches || batches > frame.height) abort();
    pthread_mutex_lock(&frame.lock);
    frame.batches = (size_t)batches;
    frame.pending = workers - 1;
    atomic_store_explicit(&frame.next, 0, memory_order_relaxed);
    ++frame.generation;
    pthread_cond_broadcast(&frame.submitted);
    pthread_mutex_unlock(&frame.lock);
    render_jobs();
    pthread_mutex_lock(&frame.lock);
    while (frame.pending) pthread_cond_wait(&frame.finished, &frame.lock);
    pthread_mutex_unlock(&frame.lock);
}

int32_t mandelbrot_neon_matches(const uint8_t *reference, uint64_t length) {
    return length == frame.width * frame.height &&
        memcmp(reference, frame.pixels, length * sizeof(uint32_t)) == 0;
}

void mandelbrot_neon_close(void) {
    pthread_mutex_lock(&frame.lock);
    frame.stopping = 1;
    pthread_cond_broadcast(&frame.submitted);
    pthread_mutex_unlock(&frame.lock);
    for (unsigned i = 0; i < workers - 1; ++i) pthread_join(frame.threads[i], NULL);
    pthread_cond_destroy(&frame.finished);
    pthread_cond_destroy(&frame.submitted);
    pthread_mutex_destroy(&frame.lock);
    free(frame.pixels);
    free(frame.ys);
    free(frame.xs);
}
