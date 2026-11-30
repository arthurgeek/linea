#include <SDL3/SDL.h>
#define SDL_MAIN_HANDLED
#include <SDL3/SDL_main.h>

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
    SDL_WindowID id;
    uint64_t started_at;
    uint64_t sample_at;
    uint64_t frame_count;
    uint64_t texture_width;
    uint64_t texture_height;
    double fps;
    double frame_ms;
    uint8_t mode;
    bool watched;
    bool presenting;
    char overlay[96];
} MandelbrotWindow;

static bool draw_window(MandelbrotWindow *view) {
    if (!view->texture || view->presenting) return true;
    view->presenting = true;
    const float density = SDL_GetWindowPixelDensity(view->window);
    const float scale = density > 1.0f ? density : 1.0f;
    const float label_width = 12.0f + 8.0f * strlen(view->overlay);
    bool ok = SDL_RenderTexture(view->renderer, view->texture, NULL, NULL) &&
              SDL_SetRenderScale(view->renderer, scale, scale) &&
              SDL_SetRenderDrawColor(view->renderer, 9, 7, 28, 255) &&
              SDL_RenderFillRect(view->renderer, &(SDL_FRect){ 8, 8, label_width, 22 }) &&
              SDL_SetRenderDrawColor(view->renderer, 255, 255, 255, 255) &&
              SDL_RenderDebugText(view->renderer, 14, 15, view->overlay);
    ok = SDL_SetRenderScale(view->renderer, 1.0f, 1.0f) && ok && SDL_RenderPresent(view->renderer);
    view->presenting = false;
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

int32_t mandelbrot_sdl_begin(uint64_t handle, uint64_t *width, uint64_t *height, uint8_t *supersample) {
    MandelbrotWindow *view = (MandelbrotWindow *)(uintptr_t)handle;
    int w, h;
    if (!SDL_GetRenderOutputSize(view->renderer, &w, &h) || w < 0 || h < 0) return 2;
    if (SDL_GetWindowFlags(view->window) & SDL_WINDOW_MINIMIZED) {
        SDL_Delay(20);
        w = h = 0;
    }
    view->started_at = SDL_GetTicksNS();
    *width = (uint64_t)w;
    *height = (uint64_t)h;
    *supersample = SDL_GetWindowPixelDensity(view->window) < 1.5f;
    return 0;
}

int32_t mandelbrot_sdl_draw(uint64_t handle, const uint8_t *pixels, uint64_t length,
                            uint64_t width, uint64_t height, uint8_t mode) {
    static const char *modes[] = { "CPU", "Vulkan", "CPU SIMD" };
    MandelbrotWindow *view = (MandelbrotWindow *)(uintptr_t)handle;
    if (!pixels || !width || !height || width > INT_MAX / 4 || height > INT_MAX ||
        length != width * height * 4 || mode >= SDL_arraysize(modes)) return 2;

    // Keep the previous completed frame until a new texture is ready.
    if (!view->texture || width != view->texture_width || height != view->texture_height) {
        SDL_Texture *texture = SDL_CreateTexture(view->renderer, SDL_PIXELFORMAT_RGBA32,
                                                SDL_TEXTUREACCESS_STREAMING, (int)width, (int)height);
        if (!texture) return 2;
        if (!SDL_SetTextureBlendMode(texture, SDL_BLENDMODE_NONE) ||
            !SDL_UpdateTexture(texture, NULL, pixels, (int)(width * 4))) {
            SDL_DestroyTexture(texture);
            return 2;
        }
        SDL_Texture *previous = view->texture;
        view->texture = texture;
        view->texture_width = width;
        view->texture_height = height;
        if (previous) SDL_DestroyTexture(previous);
    } else if (!SDL_UpdateTexture(view->texture, NULL, pixels, (int)(width * 4))) {
        return 2;
    }

    uint64_t now = SDL_GetTicksNS();
    if (!view->sample_at || view->mode != mode) {
        view->mode = mode;
        view->sample_at = view->started_at;
        view->frame_count = 0;
        view->fps = view->frame_ms = 0.0;
    }
    if (now - view->sample_at >= 500 * SDL_NS_PER_MS) {
        view->fps = (double)view->frame_count * 1e9 / (double)(now - view->sample_at);
        view->sample_at = now;
        view->frame_count = 0;
    }
    SDL_snprintf(view->overlay, sizeof(view->overlay), "%s | %.1f FPS | %.1f ms | 1 CPU  2 GPU  3 SIMD",
                 modes[mode], view->fps, view->frame_ms);
    if (!draw_window(view)) return 2;
    view->frame_count++;
    view->frame_ms = (double)(SDL_GetTicksNS() - view->started_at) / 1e6;
    return 0;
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

int32_t mandelbrot_sdl_event(uint64_t handle, uint32_t *x, uint32_t *y) {
    MandelbrotWindow *view = (MandelbrotWindow *)(uintptr_t)handle;
    SDL_Event event;
    while (SDL_PollEvent(&event)) {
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
    }
    return 9;
}
