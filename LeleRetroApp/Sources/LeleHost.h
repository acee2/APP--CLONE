// LeleRetro - minimal libretro host (original code, MIT-style). Talks to libretro cores via dlopen.
#ifndef LELE_HOST_H
#define LELE_HOST_H
#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// Hooks provided by the OpenGL ES layer (LeleGL.m). All run on the emulation thread.
typedef struct {
    int      (*create)(int major);                                   // create + make current a GLES context
    int      (*setup)(unsigned w, unsigned h, int depth, int stencil);// create FBO
    uint32_t (*fbo)(void);
    void*    (*proc)(const char *name);
    void     (*readback)(uint8_t *rgba, unsigned w, unsigned h);
    void     (*destroy)(void);
} LeleGLHooks;

void lele_set_gl_hooks(const LeleGLHooks *hooks);

// Load a core (path to its dylib/framework binary) and a game. Returns 0 on success, else an error code.
// game_path may be NULL for cores that support running without content.
int  lele_open(const char *core_path, const char *game_path,
               const char *system_dir, const char *save_dir, const char *save_name);
const char *lele_last_error(void);

// Run one frame; sleeps to keep real-time speed. speed: 1.0 normal, 2.0 fast-forward.
void lele_run_frame(double speed);
void lele_close(void);

// Input: bitmask of RETRO_DEVICE_ID_JOYPAD_* (bit n = button id n).
void lele_set_input(uint32_t mask);

// Video: copies the latest frame (XRGB8888) into dst. Returns 1 if a new frame was copied, 0 otherwise.
int  lele_copy_frame(uint32_t *dst, uint32_t cap_pixels, unsigned *w, unsigned *h);
uint32_t lele_max_pixels(void);
float lele_aspect(void);
double lele_fps(void);
double lele_sample_rate(void);

// Audio: pulls up to frames stereo frames (interleaved int16). Returns frames written; fills rest with silence.
unsigned lele_audio_read(int16_t *dst, unsigned frames);

// Core info
const char *lele_core_extensions(void);   // "nes|fds|zip" style
int  lele_core_uses_hw(void);
int  lele_rotation(void);                 // 0..3 = 0, 90, 180, 270 degrees counter-clockwise
int  lele_shutdown_requested(void);

// Save states / SRAM
int  lele_save_state(const char *path);
int  lele_load_state(const char *path);
void lele_flush_sram(void);

#ifdef __cplusplus
}
#endif
#endif
