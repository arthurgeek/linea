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
    unsigned generation, pending, packets;
    int stopping;
    size_t width, height, batches;
    atomic_size_t next;
    float *xs, *ys;
    uint32_t *pixels;
    uint32_t palette[limit + 1];
} frame;

static float32x4_t splat(float value) { return vdupq_n_f32(value); }

typedef struct {
    float32x4_t cr, zr, zi;
    uint32x4_t active, counts;
} EscapePacket;

static inline EscapePacket start_packet(const float *xs, float32x4_t ci) {
    const float32x4_t cr = vld1q_f32(xs);
    const float32x4_t a = vsubq_f32(cr, splat(0.25f));
    const float32x4_t b = vaddq_f32(cr, splat(1.0f));
    const float32x4_t yy = vmulq_f32(ci, ci);
    const float32x4_t q = vaddq_f32(vmulq_f32(a, a), yy);
    const uint32x4_t cardioid = vcltq_f32(vmulq_f32(q, vaddq_f32(q, a)),
        vsubq_f32(vmulq_f32(splat(0.25f), yy), splat(0.0000001f)));
    const uint32x4_t bulb = vcltq_f32(vaddq_f32(vmulq_f32(b, b), yy),
        splat(0.0625f - 0.0000001f));
    const uint32x4_t active = vmvnq_u32(vorrq_u32(cardioid, bulb));
    return (EscapePacket){
        .cr = cr,
        .zr = splat(0.0f),
        .zi = splat(0.0f),
        .active = active,
        .counts = vbicq_u32(vdupq_n_u32(limit), active),
    };
}

static inline void step_packet(EscapePacket *packet, float32x4_t ci) {
    const float32x4_t rr = vmulq_f32(packet->zr, packet->zr);
    const float32x4_t ii = vmulq_f32(packet->zi, packet->zi);
    packet->active = vbicq_u32(packet->active, vcgtq_f32(vaddq_f32(rr, ii), splat(4.0f)));
    packet->counts = vaddq_u32(packet->counts, vandq_u32(packet->active, vdupq_n_u32(1)));
    packet->zi = vaddq_f32(vmulq_f32(vmulq_f32(splat(2.0f), packet->zr), packet->zi), ci);
    packet->zr = vaddq_f32(vsubq_f32(rr, ii), packet->cr);
}

static inline void store_packet(uint32_t *out, uint32x4_t packet_counts) {
    uint32_t counts[4];
    vst1q_u32(counts, packet_counts);
    for (unsigned lane = 0; lane < 4; ++lane)
        out[lane] = frame.palette[counts[lane]];
}

static inline void draw_one(uint32_t *out, const float *xs, float32x4_t ci) {
    EscapePacket a = start_packet(xs, ci);
    for (unsigned round = 0; round < limit && vmaxvq_u32(a.active); ++round)
        step_packet(&a, ci);
    store_packet(out, a.counts);
}

static inline void draw_two(uint32_t *out, const float *xs, float32x4_t ci) {
    EscapePacket a = start_packet(xs, ci);
    EscapePacket b = start_packet(xs + 4, ci);
    for (unsigned round = 0; round < limit && vmaxvq_u32(vorrq_u32(a.active, b.active)); ++round) {
        step_packet(&a, ci);
        step_packet(&b, ci);
    }
    store_packet(out, a.counts);
    store_packet(out + 4, b.counts);
}

static inline void draw_four(uint32_t *out, const float *xs, float32x4_t ci) {
    EscapePacket a = start_packet(xs, ci);
    EscapePacket b = start_packet(xs + 4, ci);
    EscapePacket c = start_packet(xs + 8, ci);
    EscapePacket d = start_packet(xs + 12, ci);
    for (unsigned round = 0; round < limit; ++round) {
        const uint32x4_t active = vorrq_u32(vorrq_u32(a.active, b.active), vorrq_u32(c.active, d.active));
        if (!vmaxvq_u32(active)) break;
        step_packet(&a, ci);
        step_packet(&b, ci);
        step_packet(&c, ci);
        step_packet(&d, ci);
    }
    store_packet(out, a.counts);
    store_packet(out + 4, b.counts);
    store_packet(out + 8, c.counts);
    store_packet(out + 12, d.counts);
}

static void render_rows(size_t first, size_t end, unsigned packets) {
    const size_t width = frame.width;
    for (size_t y = first; y < end; ++y) {
        const float32x4_t ci = splat(frame.ys[y]);
        uint32_t *out = frame.pixels + y * width;
        size_t x = 0;
        if (packets == 4)
            for (; x < width - width % 16; x += 16) draw_four(out + x, frame.xs + x, ci);
        if (packets >= 2)
            for (; x < width - width % 8; x += 8) draw_two(out + x, frame.xs + x, ci);
        for (; x < width; x += 4) draw_one(out + x, frame.xs + x, ci);
    }
}

static void render_jobs(void) {
    for (;;) {
        const size_t job = atomic_fetch_add_explicit(&frame.next, 1, memory_order_relaxed);
        if (job >= frame.batches) return;
        render_rows(job * frame.height / frame.batches, (job + 1) * frame.height / frame.batches, frame.packets);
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

void mandelbrot_neon_draw(uint64_t batches, uint64_t packets) {
    if (!batches || batches > frame.height || (packets != 1 && packets != 2 && packets != 4)) abort();
    pthread_mutex_lock(&frame.lock);
    frame.batches = (size_t)batches;
    frame.packets = (unsigned)packets;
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
