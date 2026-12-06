/* Include the window implementation under alternate names so the test can
 * drive its actual SDL queue and observe accepted frames. */
#define mandelbrot_sdl_open interaction_open
#define mandelbrot_sdl_event interaction_event
#define mandelbrot_sdl_draw interaction_draw
#define mandelbrot_sdl_close interaction_close
#include "shim.c"
#undef mandelbrot_sdl_open
#undef mandelbrot_sdl_event
#undef mandelbrot_sdl_draw
#undef mandelbrot_sdl_close

enum { CPU_MODE, GPU_MODE, SIMD_MODE, SEQUENTIAL_MODE };
enum { FRAMES_PER_ACTION = 6, MIN_ACTIONS = 32 };
static const uint64_t duration_ns = UINT64_C(120) * SDL_NS_PER_SECOND;
static unsigned presentations[4], actions, resized;
static unsigned frames_since_action;
static uint64_t started, last_width, last_height;
static uint8_t expected_mode = SIMD_MODE;

static bool push_key(SDL_WindowID id, SDL_Keycode key) {
    SDL_Event event = { .key = { .type = SDL_EVENT_KEY_DOWN, .windowID = id, .key = key } };
    return SDL_PushEvent(&event);
}

static bool change_view(MandelbrotWindow *view) {
    static const struct {
        SDL_Keycode key;
        uint8_t mode;
        int width, height;
    } states[] = {
        { SDLK_2, GPU_MODE, 960, 768 },
        { SDLK_3, CPU_MODE, 801, 477 },
        { SDLK_1, SIMD_MODE, 507, 533 },
        { SDLK_4, SEQUENTIAL_MODE, 293, 311 },
    };
    const unsigned step = actions % SDL_arraysize(states);
    const unsigned cycle = actions / SDL_arraysize(states);
    if (!SDL_SetWindowSize(view->window, states[step].width, states[step].height) ||
        !SDL_SyncWindow(view->window) || !push_key(view->id, states[step].key)) return false;
    expected_mode = states[step].mode;
    if (step == 0 && !push_key(view->id, SDLK_R)) return false;

    SDL_Event wheel = { .wheel = {
        .type = SDL_EVENT_MOUSE_WHEEL, .windowID = view->id,
        .y = step == 3 ? -1.0f : 1.0f,
        .mouse_x = states[step].width * (0.25f + 0.1f * (float)(cycle % 5)),
        .mouse_y = states[step].height * 0.37f,
    } };
    const unsigned scrolls = step == 0 ? 46 : 3;
    for (unsigned i = 0; i < scrolls; ++i)
        if (!SDL_PushEvent(&wheel)) return false;

    SDL_Event pan = { .motion = {
        .type = SDL_EVENT_MOUSE_MOTION, .windowID = view->id,
        .state = SDL_BUTTON_LMASK, .xrel = 19.0f, .yrel = -7.0f,
    } };
    return SDL_PushEvent(&pan);
}

int32_t mandelbrot_sdl_open(uint64_t *handle) {
    const int32_t status = interaction_open(handle);
    if (status == 0) started = SDL_GetTicksNS();
    return status;
}

int32_t mandelbrot_sdl_event(uint64_t handle, uint32_t *x, uint32_t *y, uint32_t wait_ms) {
    if (frames_since_action >= FRAMES_PER_ACTION) {
        if (actions >= MIN_ACTIONS && SDL_GetTicksNS() - started >= duration_ns) {
            SDL_Event quit = { .type = SDL_EVENT_QUIT };
            if (!SDL_PushEvent(&quit)) return -1;
        } else {
            if (!change_view((MandelbrotWindow *)(uintptr_t)handle)) return -1;
            ++actions;
        }
        frames_since_action = 0;
    }
    return interaction_event(handle, x, y, wait_ms);
}

int32_t mandelbrot_sdl_draw(uint64_t handle, const uint8_t *pixels, uint64_t length,
                            uint64_t width, uint64_t height, uint8_t mode,
                            uint64_t samples, uint64_t generation_ns, uint64_t worker_limit,
                            uint8_t profile) {
    MandelbrotWindow *view = (MandelbrotWindow *)(uintptr_t)handle;
    const uint64_t previous_frame = view->last_frame_finished;
    const int32_t status = interaction_draw(handle, pixels, length, width, height, mode,
                                           samples, generation_ns, worker_limit, profile);
    if (status != 0 || view->last_frame_finished == previous_frame) return status;
    if (mode >= SDL_arraysize(presentations) || mode != expected_mode) {
        fprintf(stderr, "interaction: presented mode %u, expected %u\n", mode, expected_mode);
        return 2;
    }
    if (width != last_width || height != last_height) {
        last_width = width;
        last_height = height;
        ++resized;
    }
    ++presentations[mode];
    ++frames_since_action;
    return 0;
}

int32_t mandelbrot_sdl_close(uint64_t handle) {
    const uint64_t elapsed = (SDL_GetTicksNS() - started) / SDL_NS_PER_SECOND;
    bool passed = actions >= MIN_ACTIONS && resized >= MIN_ACTIONS && elapsed >= 120;
    for (unsigned mode = 0; mode < SDL_arraysize(presentations); ++mode)
        passed = passed && presentations[mode] >= MIN_ACTIONS * FRAMES_PER_ACTION / 4;
    if (passed)
        printf("interaction: passed after %" PRIu64 " s, %u view changes, %u resize presentations; "
               "CPU %u GPU %u SIMD %u sequential %u\n", elapsed, actions, resized,
               presentations[CPU_MODE], presentations[GPU_MODE],
               presentations[SIMD_MODE], presentations[SEQUENTIAL_MODE]);
    return interaction_close(handle);
}
