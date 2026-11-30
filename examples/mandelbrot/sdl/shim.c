#include <SDL3/SDL.h>
#define SDL_MAIN_HANDLED
#include <SDL3/SDL_main.h>

#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

enum { WINDOW = 0, ONCE = 1, HEADLESS = 2 };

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
    if (!pixels || !width || !height || width > INT_MAX / 4 || height > INT_MAX ||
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
                                        SDL_WINDOW_RESIZABLE, &window, &renderer) &&
             SDL_SetRenderLogicalPresentation(renderer, (int)width, (int)height,
                                              SDL_LOGICAL_PRESENTATION_LETTERBOX);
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

    while (ok && presentation == WINDOW) {
        SDL_Event event;
        ok = SDL_WaitEvent(&event);
        if (!ok || event.type == SDL_EVENT_QUIT || event.type == SDL_EVENT_WINDOW_CLOSE_REQUESTED ||
            (event.type == SDL_EVENT_KEY_DOWN && event.key.key == SDLK_ESCAPE)) break;
        if (event.type == SDL_EVENT_WINDOW_EXPOSED || event.type == SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED) {
            ok = present(renderer, texture);
        }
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
