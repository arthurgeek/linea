#include <SDL3/SDL.h>
#define SDL_MAIN_HANDLED
#include <SDL3/SDL_main.h>

#include <inttypes.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

enum { ONCE = 1, HEADLESS = 2 };

static bool present(SDL_Renderer *renderer, SDL_Texture *texture) {
    return SDL_RenderClear(renderer) &&
           SDL_RenderTexture(renderer, texture, NULL, NULL) &&
           SDL_RenderPresent(renderer);
}

static bool matches_frame(const SDL_Surface *surface, const uint8_t *pixels, size_t pitch) {
    const uint8_t *rendered = surface->pixels;
    for (int y = 0; y < surface->h; y++) {
        if (memcmp(rendered, pixels, pitch) != 0) return false;
        rendered += (size_t)surface->pitch;
        pixels += pitch;
    }
    return true;
}

int32_t mandelbrot_sdl_show_rgba(const uint8_t *pixels, uint64_t length, uint64_t width, uint64_t height, uint8_t presentation) {
    if ((presentation != ONCE && presentation != HEADLESS) || !pixels || !width || !height || width > INT_MAX / 4 || height > INT_MAX ||
        length != width * height * 4) return 2;

    const bool headless = presentation == HEADLESS;
    SDL_SetMainReady();
    if (!SDL_Init(headless ? 0 : SDL_INIT_VIDEO)) {
        fprintf(stderr, "SDL3 video unavailable: %s\n", SDL_GetError());
        SDL_Quit();
        return 1;
    }

    SDL_Window *window = NULL;
    SDL_Renderer *renderer = NULL;
    SDL_Texture *texture = NULL;
    SDL_Surface *surface = NULL;
    bool ok;
    if (headless) {
        surface = SDL_CreateSurface((int)width, (int)height, SDL_PIXELFORMAT_RGBA32);
        if (surface) renderer = SDL_CreateSoftwareRenderer(surface);
        ok = renderer != NULL;
    } else {
        ok = SDL_CreateWindowAndRenderer("Mandelbrot | Linea GPU", (int)width, (int)height,
                                        0, &window, &renderer);
    }

    if (ok) {
        texture = SDL_CreateTexture(renderer, SDL_PIXELFORMAT_RGBA32, SDL_TEXTUREACCESS_STATIC,
                                    (int)width, (int)height);
        ok = texture && SDL_SetTextureBlendMode(texture, SDL_BLENDMODE_NONE) &&
             SDL_UpdateTexture(texture, NULL, pixels, (int)(width * 4)) &&
             present(renderer, texture);
    }

    if (ok && headless && !matches_frame(surface, pixels, (size_t)width * 4)) {
        ok = SDL_SetError("offscreen RGBA pixels did not match the input frame");
    }

    if (!ok) fprintf(stderr, "SDL3 presentation failed: %s\n", SDL_GetError());
    if (ok && presentation == ONCE) printf("Presented one frame with SDL3 (%s)\n", SDL_GetCurrentVideoDriver());
    if (texture) SDL_DestroyTexture(texture);
    if (renderer) SDL_DestroyRenderer(renderer);
    if (window) SDL_DestroyWindow(window);
    if (surface) SDL_DestroySurface(surface);
    SDL_Quit();
    return ok ? 0 : 2;
}

typedef struct {
    SDL_Window *window;
    SDL_Renderer *renderer;
    SDL_Texture *texture;
    uint64_t texture_width;
    uint64_t texture_height;
    uint64_t last_frame_finished;
    SDL_WindowID id;
    uint8_t mode;
    bool watched;
    bool presenting;
    bool hud_dirty;
    char overlay[144];
    char detail[144];
} MandelbrotWindow;

static bool draw_window(MandelbrotWindow *view) {
    static const char controls[] = "Drag pan | Scroll zoom | R reset | 1 CPU | 2 GPU | 3 SIMD";
    if (!view->texture || view->presenting) return true;
    int w, h;
    if (!SDL_GetRenderOutputSize(view->renderer, &w, &h)) return false;
    if ((uint64_t)w != view->texture_width || (uint64_t)h != view->texture_height) return true;
    view->presenting = true;
    const float density = SDL_GetWindowPixelDensity(view->window);
    const float scale = density > 1.0f ? density : 1.0f;
    const size_t columns = SDL_max(strlen(controls), SDL_max(strlen(view->overlay), strlen(view->detail)));
    const float label_width = 16.0f + 8.0f * columns;
    bool ok = SDL_SetRenderDrawColor(view->renderer, 9, 7, 28, 255) &&
              SDL_RenderClear(view->renderer) &&
              SDL_RenderTexture(view->renderer, view->texture, NULL, NULL) &&
              SDL_SetRenderScale(view->renderer, scale, scale) &&
              SDL_RenderFillRect(view->renderer, &(SDL_FRect){ 8, 8, label_width, 64 }) &&
              SDL_SetRenderDrawColor(view->renderer, 255, 255, 255, 255) &&
              SDL_RenderDebugText(view->renderer, 16, 16, view->overlay) &&
              SDL_RenderDebugText(view->renderer, 16, 32, view->detail) &&
              SDL_RenderDebugText(view->renderer, 16, 48, controls);
    ok = SDL_SetRenderScale(view->renderer, 1.0f, 1.0f) && ok && SDL_RenderPresent(view->renderer);
    view->presenting = false;
    if (ok) view->hud_dirty = false;
    return ok;
}

static bool repaint_exposed(void *context, SDL_Event *event) {
    if (event->type == SDL_EVENT_WINDOW_EXPOSED && SDL_IsMainThread()) {
        MandelbrotWindow *view = context;
        if (event->window.windowID == view->id) draw_window(view);
    }
    return true;
}

int32_t mandelbrot_sdl_close(uint64_t handle) {
    MandelbrotWindow *view = (MandelbrotWindow *)(uintptr_t)handle;
    if (view->watched) SDL_RemoveEventWatch(repaint_exposed, view);
    if (view->texture) SDL_DestroyTexture(view->texture);
    if (view->renderer) SDL_DestroyRenderer(view->renderer);
    if (view->window) SDL_DestroyWindow(view->window);
    SDL_free(view);
    SDL_Quit();
    return 0;
}

int32_t mandelbrot_sdl_open(uint64_t *handle) {
    SDL_SetMainReady();
    if (!SDL_Init(SDL_INIT_VIDEO)) {
        fprintf(stderr, "SDL3 video unavailable: %s\n", SDL_GetError());
        SDL_Quit();
        return 1;
    }
    MandelbrotWindow *view = SDL_calloc(1, sizeof(*view));
    if (!view) {
        SDL_Quit();
        return 2;
    }
    if (!SDL_CreateWindowAndRenderer("Mandelbrot | Linea", 960, 768,
                                    SDL_WINDOW_RESIZABLE | SDL_WINDOW_HIGH_PIXEL_DENSITY,
                                    &view->window, &view->renderer)) {
        fprintf(stderr, "SDL3 window creation failed: %s\n", SDL_GetError());
        mandelbrot_sdl_close((uint64_t)(uintptr_t)view);
        return 2;
    }
    view->id = SDL_GetWindowID(view->window);
    view->watched = SDL_AddEventWatch(repaint_exposed, view);
    if (!view->watched) {
        mandelbrot_sdl_close((uint64_t)(uintptr_t)view);
        return 2;
    }
    *handle = (uint64_t)(uintptr_t)view;
    return 0;
}

int32_t mandelbrot_sdl_dimensions(uint64_t handle, uint64_t *width, uint64_t *height) {
    MandelbrotWindow *view = (MandelbrotWindow *)(uintptr_t)handle;
    int w, h;
    if (!SDL_GetRenderOutputSize(view->renderer, &w, &h) || w < 0 || h < 0) return 2;
    if (SDL_GetWindowFlags(view->window) & SDL_WINDOW_MINIMIZED) w = h = 0;
    *width = (uint64_t)w;
    *height = (uint64_t)h;
    return 0;
}

int32_t mandelbrot_sdl_draw(uint64_t handle, const uint8_t *pixels, uint64_t length,
                            uint64_t width, uint64_t height, uint8_t mode,
                            uint64_t samples, uint64_t generation_ns, uint64_t worker_limit,
                            uint8_t flags) {
    static const char *modes[] = { "CPU", "Vulkan", "CPU SIMD" };
    MandelbrotWindow *view = (MandelbrotWindow *)(uintptr_t)handle;
    if (!pixels || !width || !height || width > INT_MAX / 4 || height > INT_MAX ||
        length != width * height * 4 || mode >= SDL_arraysize(modes)) return 2;
    int drawable_width, drawable_height;
    if (!SDL_GetRenderOutputSize(view->renderer, &drawable_width, &drawable_height)) return 2;
    if (width != (uint64_t)drawable_width || height != (uint64_t)drawable_height) return 0;

    const bool resized = !view->texture || width != view->texture_width || height != view->texture_height;
    uint64_t upload_started = SDL_GetTicksNS();
    if (resized) {
        SDL_Texture *texture = SDL_CreateTexture(view->renderer, SDL_PIXELFORMAT_RGBA32,
                                                SDL_TEXTUREACCESS_STREAMING, (int)width, (int)height);
        if (!texture) return 2;
        if (!SDL_SetTextureBlendMode(texture, SDL_BLENDMODE_NONE) ||
            !SDL_SetTextureScaleMode(texture, SDL_SCALEMODE_LINEAR) ||
            !SDL_UpdateTexture(texture, NULL, pixels, (int)(width * 4))) {
            SDL_DestroyTexture(texture);
            return 2;
        }
        if (view->texture) SDL_DestroyTexture(view->texture);
        view->texture = texture;
        view->texture_width = width;
        view->texture_height = height;
    } else if (!SDL_UpdateTexture(view->texture, NULL, pixels, (int)(width * 4))) {
        return 2;
    }

    uint64_t upload_ns = SDL_GetTicksNS() - upload_started;
    char renderer[64];
    if (mode == 1) {
        SDL_snprintf(renderer, sizeof(renderer), "%s", modes[mode]);
    } else {
        SDL_snprintf(renderer, sizeof(renderer), "%s | up to %" PRIu64 " workers", modes[mode], worker_limit);
    }
    if (resized || view->mode != mode) {
        SDL_snprintf(view->overlay, sizeof(view->overlay), "%s | %dx%d", renderer, drawable_width, drawable_height);
        view->detail[0] = '\0';
    }
    view->mode = mode;
    uint64_t present_started = SDL_GetTicksNS();
    if (!draw_window(view)) return 2;
    uint64_t finished = SDL_GetTicksNS();
    uint64_t present_ns = finished - present_started;
    uint64_t frame_ns = generation_ns + upload_ns + present_ns;
    uint64_t cadence_ns = view->last_frame_finished ? finished - view->last_frame_finished : frame_ns;
    view->last_frame_finished = finished;
    SDL_snprintf(view->overlay, sizeof(view->overlay), "%s | %.1f render FPS | %.2f ms | %dx%d",
                 renderer, cadence_ns ? 1e9 / (double)cadence_ns : 0.0, (double)cadence_ns / 1e6,
                 drawable_width, drawable_height);
    SDL_snprintf(view->detail, sizeof(view->detail), "Generate %.2f ms | Upload %.2f ms | %" PRIu64 " samples%s",
                 (double)generation_ns / 1e6, (double)upload_ns / 1e6, samples,
                 flags & 1 ? " (4x SSAA)" : "");
    view->hud_dirty = true;
    if (flags & 2) {
        fprintf(stderr, "SDL profile ns: upload %" PRIu64 ", present %" PRIu64 ", total frame %" PRIu64
                " | %dx%d drawable | %" PRIu64 " samples\n",
                upload_ns, present_ns, frame_ns, drawable_width, drawable_height, samples);
    }
    return 0;
}

/* A worker locks the row bands it will write, including any reflected rows.
   Full-frame readers lock all bands. Every acquisition visits the bands in
   the same order. SDL graphics calls stay on the window thread. */
enum { frame_stripes = 8, all_frame_stripes = (1u << frame_stripes) - 1 };

typedef struct {
    SDL_AtomicInt references;
    SDL_Mutex *stripes[frame_stripes];
    size_t width, height, pitch;
    uint8_t *pixels;
} MandelbrotFrame;

static unsigned frame_stripe_mask(const MandelbrotFrame *frame, size_t first, size_t rows) {
    const size_t stripe_height = (frame->height + frame_stripes - 1) / frame_stripes;
    const unsigned begin = first / stripe_height;
    const unsigned end = (first + rows - 1) / stripe_height;
    return ((1u << (end - begin + 1)) - 1) << begin;
}

static void frame_lock(MandelbrotFrame *frame, unsigned mask) {
    while (mask) {
        const unsigned stripe = SDL_MostSignificantBitIndex32(mask);
        SDL_LockMutex(frame->stripes[stripe]);
        mask &= ~(1u << stripe);
    }
}

static void frame_unlock(MandelbrotFrame *frame, unsigned mask) {
    while (mask) {
        const unsigned stripe = SDL_MostSignificantBitIndex32(mask);
        SDL_UnlockMutex(frame->stripes[stripe]);
        mask &= ~(1u << stripe);
    }
}

uint64_t mandelbrot_frame_open(uint64_t width, uint64_t height) {
    if (!width || width > INT_MAX / 4 || !height || height > INT_MAX ||
        height > SIZE_MAX / (width * 4)) return 0;
    MandelbrotFrame *frame = SDL_calloc(1, sizeof(*frame));
    if (!frame) return 0;
    frame->width = (size_t)width;
    frame->height = (size_t)height;
    frame->pitch = (size_t)width * 4;
    frame->pixels = SDL_calloc(frame->height, frame->pitch);
    if (!frame->pixels) {
        SDL_free(frame);
        return 0;
    }
    for (unsigned stripe = 0; stripe < frame_stripes; ++stripe) {
        frame->stripes[stripe] = SDL_CreateMutex();
        if (!frame->stripes[stripe]) {
            while (stripe) SDL_DestroyMutex(frame->stripes[--stripe]);
            SDL_free(frame->pixels);
            SDL_free(frame);
            return 0;
        }
    }
    SDL_SetAtomicInt(&frame->references, 1);
    return (uint64_t)(uintptr_t)frame;
}

uint64_t mandelbrot_frame_retain(uint64_t handle) {
    MandelbrotFrame *frame = (MandelbrotFrame *)(uintptr_t)handle;
    int references = SDL_GetAtomicInt(&frame->references);
    while (references < INT_MAX) {
        if (SDL_CompareAndSwapAtomicInt(&frame->references, references, references + 1)) return handle;
        references = SDL_GetAtomicInt(&frame->references);
    }
    return 0;
}

void mandelbrot_frame_release(uint64_t handle) {
    MandelbrotFrame *frame = (MandelbrotFrame *)(uintptr_t)handle;
    if (SDL_AtomicDecRef(&frame->references)) {
        for (unsigned stripe = 0; stripe < frame_stripes; ++stripe) SDL_DestroyMutex(frame->stripes[stripe]);
        SDL_free(frame->pixels);
        SDL_free(frame);
    }
}

int32_t mandelbrot_frame_write(uint64_t handle, uint64_t x, uint64_t y, uint64_t columns,
                              uint64_t rows, const uint8_t *source, uint64_t length, uint64_t pitch,
                              uint8_t reflect) {
    MandelbrotFrame *frame = (MandelbrotFrame *)(uintptr_t)handle;
    if (!source || !rows || !columns || x >= frame->width || y >= frame->height ||
        columns > frame->width - x || rows > frame->height - y) return 2;
    const size_t bytes = (size_t)columns * 4;
    if (pitch < bytes || length < bytes || (rows - 1) > (length - bytes) / pitch) return 2;
    if (reflect && (y + rows > (frame->height + 1) / 2)) return 2;
    unsigned stripes = frame_stripe_mask(frame, y, rows);
    if (reflect) stripes |= frame_stripe_mask(frame, frame->height - y - rows, rows);
    frame_lock(frame, stripes);
    for (uint64_t row = 0; row < rows; ++row) {
        memcpy(frame->pixels + (y + row) * frame->pitch + x * 4, source + row * pitch, bytes);
        if (reflect && y + row != frame->height - 1 - y - row) {
            memcpy(frame->pixels + (frame->height - 1 - y - row) * frame->pitch + x * 4,
                   source + row * pitch, bytes);
        }
    }
    frame_unlock(frame, stripes);
    return 0;
}

uint8_t mandelbrot_frame_matches(uint64_t handle, const uint8_t *source, uint64_t length) {
    MandelbrotFrame *frame = (MandelbrotFrame *)(uintptr_t)handle;
    if (!source || length != frame->pitch * frame->height) return 0;
    frame_lock(frame, all_frame_stripes);
    const bool equal = memcmp(frame->pixels, source, (size_t)length) == 0;
    frame_unlock(frame, all_frame_stripes);
    return equal;
}

int32_t mandelbrot_sdl_draw_frame(uint64_t window, uint64_t handle, uint8_t mode,
                                  uint64_t samples, uint64_t generation_ns, uint64_t worker_limit,
                                  uint8_t flags) {
    MandelbrotFrame *frame = (MandelbrotFrame *)(uintptr_t)handle;
    frame_lock(frame, all_frame_stripes);
    int32_t result = mandelbrot_sdl_draw(window, frame->pixels, frame->pitch * frame->height,
                                         frame->width, frame->height, mode, samples, generation_ns,
                                         worker_limit, flags);
    frame_unlock(frame, all_frame_stripes);
    return result;
}

static int32_t pointer_event(MandelbrotWindow *view, float x, float y, bool position,
                             uint32_t *out_x, uint32_t *out_y, int32_t code) {
    int w, h;
    if (!SDL_GetWindowSize(view->window, &w, &h)) return -1;
    if (w <= 0 || h <= 0) return 9;
    float u = x / (float)w;
    float v = y / (float)h;
    if (position) {
        u = SDL_clamp(u, 0.0f, 1.0f);
        v = SDL_clamp(v, 0.0f, 1.0f);
    }
    memcpy(out_x, &u, sizeof(*out_x));
    memcpy(out_y, &v, sizeof(*out_y));
    return code;
}

int32_t mandelbrot_sdl_event(uint64_t handle, uint32_t *x, uint32_t *y, uint32_t wait_ms) {
    MandelbrotWindow *view = (MandelbrotWindow *)(uintptr_t)handle;
    SDL_Event event;
    bool pending = SDL_PollEvent(&event);
    if (!pending && wait_ms) {
        if (view->hud_dirty && !draw_window(view)) return -1;
        pending = SDL_WaitEventTimeout(&event, (int)SDL_min(wait_ms, (uint32_t)INT_MAX));
    }
    while (pending) {
        switch (event.type) {
        case SDL_EVENT_QUIT:
            return 0;
        case SDL_EVENT_WINDOW_CLOSE_REQUESTED:
            if (event.window.windowID == view->id) return 0;
            break;
        case SDL_EVENT_WINDOW_EXPOSED:
            if (event.window.windowID == view->id && !draw_window(view)) return -1;
            break;
        case SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED:
        case SDL_EVENT_WINDOW_RESTORED:
            if (event.window.windowID == view->id) return 1;
            break;
        case SDL_EVENT_KEY_DOWN:
            if (event.key.windowID != view->id || event.key.repeat) break;
            switch (event.key.key) {
            case SDLK_ESCAPE: return 0;
            case SDLK_R: return 2;
            case SDLK_1: return 5;
            case SDLK_2: return 6;
            case SDLK_3: return 7;
            }
            break;
        case SDL_EVENT_MOUSE_WHEEL: {
            if (event.wheel.windowID != view->id || event.wheel.y == 0) break;
            bool inward = (event.wheel.y > 0) != (event.wheel.direction == SDL_MOUSEWHEEL_FLIPPED);
            return pointer_event(view, event.wheel.mouse_x, event.wheel.mouse_y, true, x, y, inward ? 3 : 4);
        }
        case SDL_EVENT_MOUSE_MOTION:
            if (event.motion.windowID == view->id && (event.motion.state & SDL_BUTTON_LMASK) &&
                (event.motion.xrel != 0 || event.motion.yrel != 0)) {
                return pointer_event(view, event.motion.xrel, event.motion.yrel, false, x, y, 8);
            }
            break;
        }
        pending = SDL_PollEvent(&event);
    }
    return 9;
}
