// LeleRetro - minimal libretro host (original code).
#define _GNU_SOURCE
#include "LeleHost.h"
#include "libretro.h"

#include <dlfcn.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// ---------------------------------------------------------------- state
#define AUDIO_CAP  (1u << 16)          // frames, power of two
#define AUDIO_MASK (AUDIO_CAP - 1)
#define MAX_VARS   512

typedef struct { char key[96]; char val[160]; } Var;

static void *g_handle;
static int   g_open;
static char  g_err[256];
static char  g_system_dir[1024];
static char  g_save_dir[1024];
static char  g_save_path[1100];
static char  g_exts[256];

static LeleGLHooks g_gl;
static int   g_have_gl;

static struct retro_system_av_info g_av;
static struct retro_hw_render_callback *g_hw;
static int   g_hw_active;
static int   g_hw_ready;
static unsigned g_pixfmt = RETRO_PIXEL_FORMAT_0RGB1555;
static int   g_rotation;
static int   g_shutdown;

static Var   g_vars[MAX_VARS];
static int   g_nvars;

static volatile uint32_t g_input;
static double g_speed = 1.0;

static pthread_mutex_t g_vlock = PTHREAD_MUTEX_INITIALIZER;
static uint32_t *g_fb;
static uint32_t  g_fb_cap;
static uint8_t  *g_tmp;
static size_t    g_tmp_cap;
static unsigned  g_fw, g_fh;
static uint64_t  g_serial, g_seen;

static int16_t  g_ring[AUDIO_CAP * 2];
static volatile uint32_t g_wr, g_rd;
static int      g_audio_playing;

static uint64_t g_next_ns;
static unsigned g_frames;

static uint8_t *g_sram_copy;
static size_t   g_sram_copy_size;

// core entry points
static void   (*p_set_environment)(retro_environment_t);
static void   (*p_set_video_refresh)(retro_video_refresh_t);
static void   (*p_set_audio_sample)(retro_audio_sample_t);
static void   (*p_set_audio_sample_batch)(retro_audio_sample_batch_t);
static void   (*p_set_input_poll)(retro_input_poll_t);
static void   (*p_set_input_state)(retro_input_state_t);
static void   (*p_init)(void);
static void   (*p_deinit)(void);
static unsigned (*p_api_version)(void);
static void   (*p_get_system_info)(struct retro_system_info *);
static void   (*p_get_system_av_info)(struct retro_system_av_info *);
static void   (*p_set_controller_port_device)(unsigned, unsigned);
static void   (*p_run)(void);
static size_t (*p_serialize_size)(void);
static bool   (*p_serialize)(void *, size_t);
static bool   (*p_unserialize)(const void *, size_t);
static bool   (*p_load_game)(const struct retro_game_info *);
static void   (*p_unload_game)(void);
static void  *(*p_get_memory_data)(unsigned);
static size_t (*p_get_memory_size)(unsigned);

static void set_err(const char *fmt, ...)
{
    va_list ap; va_start(ap, fmt);
    vsnprintf(g_err, sizeof g_err, fmt, ap);
    va_end(ap);
    fprintf(stderr, "[LeleHost] %s\n", g_err);
}

const char *lele_last_error(void) { return g_err; }
void lele_set_gl_hooks(const LeleGLHooks *h) { if (h) { g_gl = *h; g_have_gl = (h->create && h->setup && h->fbo && h->readback); } }
const char *lele_core_extensions(void) { return g_exts; }
int  lele_core_uses_hw(void) { return g_hw_active; }
int  lele_rotation(void) { return g_rotation; }
int  lele_shutdown_requested(void) { return g_shutdown; }
void lele_set_input(uint32_t mask) { g_input = mask; }
double lele_fps(void) { return g_av.timing.fps > 1.0 ? g_av.timing.fps : 60.0; }
double lele_sample_rate(void) { return g_av.timing.sample_rate > 1000.0 ? g_av.timing.sample_rate : 44100.0; }
uint32_t lele_max_pixels(void)
{
    uint32_t w = g_av.geometry.max_width ? g_av.geometry.max_width : 1024;
    uint32_t h = g_av.geometry.max_height ? g_av.geometry.max_height : 1024;
    return w * h;
}
float lele_aspect(void)
{
    if (g_av.geometry.aspect_ratio > 0.1f) return g_av.geometry.aspect_ratio;
    if (g_av.geometry.base_height) return (float)g_av.geometry.base_width / (float)g_av.geometry.base_height;
    return 4.0f / 3.0f;
}

static uint64_t now_ns(void)
{
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

// ---------------------------------------------------------------- variables
static void vars_clear(void) { g_nvars = 0; }

static void var_set(const char *key, const char *val)
{
    for (int i = 0; i < g_nvars; i++)
        if (!strcmp(g_vars[i].key, key)) { snprintf(g_vars[i].val, sizeof g_vars[i].val, "%s", val); return; }
    if (g_nvars >= MAX_VARS) return;
    snprintf(g_vars[g_nvars].key, sizeof g_vars[g_nvars].key, "%s", key);
    snprintf(g_vars[g_nvars].val, sizeof g_vars[g_nvars].val, "%s", val);
    g_nvars++;
}

static const char *var_get(const char *key)
{
    for (int i = 0; i < g_nvars; i++)
        if (!strcmp(g_vars[i].key, key)) return g_vars[i].val;
    return NULL;
}

static void vars_from_legacy(const struct retro_variable *v)
{
    for (; v && v->key && v->value; v++) {
        const char *semi = strstr(v->value, "; ");
        const char *def = semi ? semi + 2 : v->value;
        char buf[160];
        size_t n = 0;
        while (def[n] && def[n] != '|' && n < sizeof buf - 1) { buf[n] = def[n]; n++; }
        buf[n] = 0;
        var_set(v->key, buf);
    }
}

// ---------------------------------------------------------------- callbacks
static void log_cb(enum retro_log_level level, const char *fmt, ...)
{
    if (level < RETRO_LOG_WARN) return;
    va_list ap; va_start(ap, fmt);
    fprintf(stderr, "[core] ");
    vfprintf(stderr, fmt, ap);
    va_end(ap);
}

static retro_time_t perf_time(void) { return (retro_time_t)(now_ns() / 1000ull); }
static uint64_t perf_features(void) { return 0; }
static retro_perf_tick_t perf_counter(void) { return (retro_perf_tick_t)now_ns(); }
static void perf_register(struct retro_perf_counter *c) { if (c) c->registered = true; }
static void perf_start(struct retro_perf_counter *c) { if (c) { c->call_cnt++; c->start = perf_counter(); } }
static void perf_stop(struct retro_perf_counter *c) { if (c) c->total += perf_counter() - c->start; }
static void perf_log(void) {}

static uintptr_t hw_fbo(void) { return g_have_gl ? (uintptr_t)g_gl.fbo() : 0; }
static retro_proc_address_t hw_proc(const char *name)
{
    return (g_have_gl && g_gl.proc) ? (retro_proc_address_t)g_gl.proc(name) : NULL;
}

static bool env_cb(unsigned cmd, void *data)
{
    cmd &= 0xFFFF;   // strip EXPERIMENTAL / PRIVATE flags
    switch (cmd) {
    case 1:  g_rotation = data ? (int)(*(const unsigned *)data & 3) : 0; return true;
    case 2:  return false;
    case 3:  if (data) *(bool *)data = true; return true;
    case 6:  { const struct retro_message *m = data; if (m && m->msg) fprintf(stderr, "[core msg] %s\n", m->msg); return true; }
    case 7:  g_shutdown = 1; return true;
    case 8:  return true;
    case 9:  if (data) *(const char **)data = g_system_dir; return true;
    case 10: {
        if (!data) return false;
        unsigned f = *(const unsigned *)data;
        if (f > RETRO_PIXEL_FORMAT_RGB565) return false;
        g_pixfmt = f; return true;
    }
    case 11: return true;
    case 12: return true;
    case 13: return false;
    case 14: {
        if (!data || !g_have_gl) return false;
        struct retro_hw_render_callback *hw = data;
        int major;
        switch (hw->context_type) {
        case RETRO_HW_CONTEXT_OPENGLES2: major = 2; break;
        case RETRO_HW_CONTEXT_OPENGLES3: major = 3; break;
        case RETRO_HW_CONTEXT_OPENGLES_VERSION: major = hw->version_major >= 3 ? 3 : 2; break;
        default: return false;
        }
        if (!g_gl.create(major)) return false;
        hw->get_current_framebuffer = hw_fbo;
        hw->get_proc_address = hw_proc;
        g_hw = hw; g_hw_active = 1;
        return true;
    }
    case 15: {
        struct retro_variable *v = data;
        if (!v || !v->key) return false;
        const char *val = var_get(v->key);
        if (!val) return false;
        v->value = val; return true;
    }
    case 16: vars_from_legacy(data); return true;
    case 17: if (data) *(bool *)data = false; return true;
    case 18: return true;
    case 19: return false;
    case 23: return false;
    case 24: if (data) *(uint64_t *)data = (1ull << RETRO_DEVICE_JOYPAD) | (1ull << RETRO_DEVICE_ANALOG); return true;
    case 27: if (data) ((struct retro_log_callback *)data)->log = log_cb; return true;
    case 28: {
        struct retro_perf_callback *p = data;
        if (!p) return false;
        p->get_time_usec = perf_time; p->get_cpu_features = perf_features; p->get_perf_counter = perf_counter;
        p->perf_register = perf_register; p->perf_start = perf_start; p->perf_stop = perf_stop; p->perf_log = perf_log;
        return true;
    }
    case 30: if (data) *(const char **)data = g_save_dir; return true;
    case 31: if (data) *(const char **)data = g_save_dir; return true;
    case 32: if (data) { g_av = *(const struct retro_system_av_info *)data; } return true;
    case 34: return true;
    case 35: return true;
    case 36: return true;
    case 37: if (data) g_av.geometry = *(const struct retro_game_geometry *)data; return true;
    case 39: if (data) *(unsigned *)data = RETRO_LANGUAGE_ENGLISH; return true;
    case 43: return true;
    case 44: return true;
    case 47: if (data) *(int *)data = 3; return true;
    case 49: if (data) *(bool *)data = g_speed > 1.01; return true;
    case 50: if (data) *(float *)data = 60.0f; return true;
    case 51: return true;
    case 52: if (data) *(unsigned *)data = 0; return true;   // legacy SET_VARIABLES options
    case 53: case 54: case 55: return false;
    case 56:
        if (!g_have_gl) return false;
        if (data) *(unsigned *)data = RETRO_HW_CONTEXT_OPENGLES3;
        return true;
    case 59: if (data) *(unsigned *)data = 0; return true;
    case 60: return true;
    case 61: if (data) *(unsigned *)data = 1; return true;
    case 63: return true;
    case 65: return true;
    case 70: { const struct retro_variable *v = data; if (v && v->key && v->value) var_set(v->key, v->value); return true; }
    case 74: if (data) *(bool *)data = true; return true;
    case 87: return true;
    default: return false;
    }
}

static void fb_reserve(unsigned w, unsigned h)
{
    uint32_t need = w * h;
    if (need > g_fb_cap) {
        free(g_fb);
        g_fb = (uint32_t *)calloc(need, sizeof(uint32_t));
        g_fb_cap = g_fb ? need : 0;
    }
}

static void video_cb(const void *data, unsigned w, unsigned h, size_t pitch)
{
    if (!data || !w || !h) return;
    pthread_mutex_lock(&g_vlock);
    fb_reserve(w, h);
    if (!g_fb) { pthread_mutex_unlock(&g_vlock); return; }

    if (data == RETRO_HW_FRAME_BUFFER_VALID) {
        if (g_hw_ready && g_have_gl) {
            size_t need = (size_t)w * h * 4;
            if (need > g_tmp_cap) { free(g_tmp); g_tmp = (uint8_t *)malloc(need); g_tmp_cap = g_tmp ? need : 0; }
            if (g_tmp) {
                g_gl.readback(g_tmp, w, h);
                int flip = (g_hw && g_hw->bottom_left_origin);
                for (unsigned y = 0; y < h; y++) {
                    const uint8_t *s = g_tmp + (size_t)(flip ? (h - 1 - y) : y) * w * 4;
                    uint32_t *d = g_fb + (size_t)y * w;
                    for (unsigned x = 0; x < w; x++)
                        d[x] = ((uint32_t)s[x * 4] << 16) | ((uint32_t)s[x * 4 + 1] << 8) | s[x * 4 + 2];
                }
            }
        }
    } else if (g_pixfmt == RETRO_PIXEL_FORMAT_XRGB8888) {
        for (unsigned y = 0; y < h; y++)
            memcpy(g_fb + (size_t)y * w, (const uint8_t *)data + y * pitch, (size_t)w * 4);
    } else if (g_pixfmt == RETRO_PIXEL_FORMAT_RGB565) {
        for (unsigned y = 0; y < h; y++) {
            const uint16_t *s = (const uint16_t *)((const uint8_t *)data + y * pitch);
            uint32_t *d = g_fb + (size_t)y * w;
            for (unsigned x = 0; x < w; x++) {
                uint32_t p = s[x];
                uint32_t r = (p >> 11) & 31, g = (p >> 5) & 63, b = p & 31;
                d[x] = (((r << 3) | (r >> 2)) << 16) | (((g << 2) | (g >> 4)) << 8) | ((b << 3) | (b >> 2));
            }
        }
    } else {   // 0RGB1555
        for (unsigned y = 0; y < h; y++) {
            const uint16_t *s = (const uint16_t *)((const uint8_t *)data + y * pitch);
            uint32_t *d = g_fb + (size_t)y * w;
            for (unsigned x = 0; x < w; x++) {
                uint32_t p = s[x];
                uint32_t r = (p >> 10) & 31, g = (p >> 5) & 31, b = p & 31;
                d[x] = (((r << 3) | (r >> 2)) << 16) | (((g << 3) | (g >> 2)) << 8) | ((b << 3) | (b >> 2));
            }
        }
    }
    g_fw = w; g_fh = h; g_serial++;
    pthread_mutex_unlock(&g_vlock);
}

static void audio_push(int16_t l, int16_t r)
{
    uint32_t wr = __atomic_load_n(&g_wr, __ATOMIC_RELAXED);
    uint32_t rd = __atomic_load_n(&g_rd, __ATOMIC_ACQUIRE);
    if (wr - rd >= AUDIO_CAP) return;   // full: drop
    g_ring[(wr & AUDIO_MASK) * 2] = l;
    g_ring[(wr & AUDIO_MASK) * 2 + 1] = r;
    __atomic_store_n(&g_wr, wr + 1, __ATOMIC_RELEASE);
}

static void audio_sample_cb(int16_t l, int16_t r) { if (g_speed <= 1.01) audio_push(l, r); }

static size_t audio_batch_cb(const int16_t *d, size_t frames)
{
    if (g_speed <= 1.01) for (size_t i = 0; i < frames; i++) audio_push(d[i * 2], d[i * 2 + 1]);
    return frames;
}

unsigned lele_audio_read(int16_t *dst, unsigned frames)
{
    uint32_t wr = __atomic_load_n(&g_wr, __ATOMIC_ACQUIRE);
    uint32_t rd = __atomic_load_n(&g_rd, __ATOMIC_RELAXED);
    uint32_t avail = wr - rd;
    if (!g_audio_playing) {
        if (avail < 2048) { memset(dst, 0, (size_t)frames * 4); return 0; }
        g_audio_playing = 1;
    }
    unsigned n = avail < frames ? avail : frames;
    for (unsigned i = 0; i < n; i++) {
        dst[i * 2] = g_ring[((rd + i) & AUDIO_MASK) * 2];
        dst[i * 2 + 1] = g_ring[((rd + i) & AUDIO_MASK) * 2 + 1];
    }
    if (n < frames) { memset(dst + (size_t)n * 2, 0, (size_t)(frames - n) * 4); g_audio_playing = 0; }
    __atomic_store_n(&g_rd, rd + n, __ATOMIC_RELEASE);
    return n;
}

static void input_poll_cb(void) {}

static int16_t input_cb(unsigned port, unsigned device, unsigned index, unsigned id)
{
    if (port != 0) return 0;
    uint32_t m = g_input;
    switch (device & RETRO_DEVICE_MASK) {
    case RETRO_DEVICE_JOYPAD:
        if (id == RETRO_DEVICE_ID_JOYPAD_MASK) return (int16_t)(m & 0xFFFF);
        return id < 16 ? (int16_t)((m >> id) & 1) : 0;
    case RETRO_DEVICE_ANALOG: {
        if (index == RETRO_DEVICE_INDEX_ANALOG_LEFT) {   // the on-screen d-pad doubles as the left stick
            int up = (m >> RETRO_DEVICE_ID_JOYPAD_UP) & 1, down = (m >> RETRO_DEVICE_ID_JOYPAD_DOWN) & 1;
            int left = (m >> RETRO_DEVICE_ID_JOYPAD_LEFT) & 1, right = (m >> RETRO_DEVICE_ID_JOYPAD_RIGHT) & 1;
            if (id == RETRO_DEVICE_ID_ANALOG_X) return (int16_t)((right - left) * 0x7FFF);
            if (id == RETRO_DEVICE_ID_ANALOG_Y) return (int16_t)((down - up) * 0x7FFF);
        } else if (index == RETRO_DEVICE_INDEX_ANALOG_BUTTON && id < 16) {
            return ((m >> id) & 1) ? 0x7FFF : 0;
        }
        return 0;
    }
    default: return 0;
    }
}

// ---------------------------------------------------------------- loading
#define LOAD(field, name) do { *(void **)(&field) = dlsym(g_handle, name); if (!field) { set_err("Il core non e' valido: manca %s", name); goto fail; } } while (0)

static void cleanup(void)
{
    if (g_handle) { dlclose(g_handle); g_handle = NULL; }
    g_open = 0; g_hw = NULL; g_hw_active = 0; g_hw_ready = 0;
}

static uint8_t *read_file(const char *path, size_t *size)
{
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    if (n <= 0) { fclose(f); return NULL; }
    uint8_t *buf = (uint8_t *)malloc((size_t)n);
    if (!buf) { fclose(f); return NULL; }
    if (fread(buf, 1, (size_t)n, f) != (size_t)n) { free(buf); fclose(f); return NULL; }
    fclose(f);
    *size = (size_t)n;
    return buf;
}

static void sram_load(void)
{
    if (!p_get_memory_size || !p_get_memory_data) return;
    size_t n = p_get_memory_size(RETRO_MEMORY_SAVE_RAM);
    void *mem = p_get_memory_data(RETRO_MEMORY_SAVE_RAM);
    if (!n || !mem) return;
    size_t sz = 0;
    uint8_t *buf = read_file(g_save_path, &sz);
    if (buf) { memcpy(mem, buf, sz < n ? sz : n); free(buf); }
    free(g_sram_copy);
    g_sram_copy = (uint8_t *)malloc(n);
    if (g_sram_copy) { memcpy(g_sram_copy, mem, n); g_sram_copy_size = n; }
}

void lele_flush_sram(void)
{
    if (!g_open || !p_get_memory_size || !p_get_memory_data || !g_save_path[0]) return;
    size_t n = p_get_memory_size(RETRO_MEMORY_SAVE_RAM);
    void *mem = p_get_memory_data(RETRO_MEMORY_SAVE_RAM);
    if (!n || !mem) return;
    if (g_sram_copy && g_sram_copy_size == n && !memcmp(g_sram_copy, mem, n)) return;
    FILE *f = fopen(g_save_path, "wb");
    if (!f) return;
    fwrite(mem, 1, n, f);
    fclose(f);
    free(g_sram_copy);
    g_sram_copy = (uint8_t *)malloc(n);
    if (g_sram_copy) { memcpy(g_sram_copy, mem, n); g_sram_copy_size = n; }
}

int lele_open(const char *core_path, const char *game_path, const char *system_dir, const char *save_dir, const char *save_name)
{
    if (g_open) lele_close();
    g_err[0] = 0;
    snprintf(g_system_dir, sizeof g_system_dir, "%s", system_dir ? system_dir : "");
    snprintf(g_save_dir, sizeof g_save_dir, "%s", save_dir ? save_dir : "");
    snprintf(g_save_path, sizeof g_save_path, "%s/%s.srm", g_save_dir, save_name ? save_name : "game");
    vars_clear();
    g_pixfmt = RETRO_PIXEL_FORMAT_0RGB1555; g_rotation = 0; g_shutdown = 0; g_input = 0;
    g_wr = g_rd = 0; g_audio_playing = 0; g_serial = g_seen = 0; g_fw = g_fh = 0;
    g_next_ns = 0; g_frames = 0; g_speed = 1.0; g_exts[0] = 0;
    memset(&g_av, 0, sizeof g_av);

    g_handle = dlopen(core_path, RTLD_LAZY | RTLD_LOCAL);
    if (!g_handle) { const char *e = dlerror(); set_err("Impossibile aprire il core: %s", e ? e : "?"); return 1; }

    LOAD(p_set_environment, "retro_set_environment");
    LOAD(p_set_video_refresh, "retro_set_video_refresh");
    LOAD(p_set_audio_sample, "retro_set_audio_sample");
    LOAD(p_set_audio_sample_batch, "retro_set_audio_sample_batch");
    LOAD(p_set_input_poll, "retro_set_input_poll");
    LOAD(p_set_input_state, "retro_set_input_state");
    LOAD(p_init, "retro_init");
    LOAD(p_deinit, "retro_deinit");
    LOAD(p_api_version, "retro_api_version");
    LOAD(p_get_system_info, "retro_get_system_info");
    LOAD(p_get_system_av_info, "retro_get_system_av_info");
    LOAD(p_set_controller_port_device, "retro_set_controller_port_device");
    LOAD(p_run, "retro_run");
    LOAD(p_serialize_size, "retro_serialize_size");
    LOAD(p_serialize, "retro_serialize");
    LOAD(p_unserialize, "retro_unserialize");
    LOAD(p_load_game, "retro_load_game");
    LOAD(p_unload_game, "retro_unload_game");
    LOAD(p_get_memory_data, "retro_get_memory_data");
    LOAD(p_get_memory_size, "retro_get_memory_size");

    if (p_api_version() != RETRO_API_VERSION) { set_err("Versione del core non compatibile"); goto fail; }

    p_set_environment(env_cb);
    p_init();
    p_set_video_refresh(video_cb);
    p_set_audio_sample(audio_sample_cb);
    p_set_audio_sample_batch(audio_batch_cb);
    p_set_input_poll(input_poll_cb);
    p_set_input_state(input_cb);

    struct retro_system_info si;
    memset(&si, 0, sizeof si);
    p_get_system_info(&si);
    if (si.valid_extensions) snprintf(g_exts, sizeof g_exts, "%s", si.valid_extensions);

    struct retro_game_info gi;
    memset(&gi, 0, sizeof gi);
    uint8_t *data = NULL;
    if (game_path) {
        gi.path = game_path;
        if (!si.need_fullpath) {
            size_t sz = 0;
            data = read_file(game_path, &sz);
            if (!data) { set_err("Impossibile leggere il gioco"); p_deinit(); goto fail; }
            gi.data = data; gi.size = sz;
        }
    }
    g_open = 1;   // lets lele_close() work from here on
    if (!p_load_game(game_path ? &gi : NULL)) {
        free(data);
        set_err("Il core non riesce ad avviare questo gioco (file non valido o BIOS mancante)");
        p_deinit();
        cleanup();
        return 2;
    }
    free(data);

    p_get_system_av_info(&g_av);
    if (g_hw_active && g_hw) {
        unsigned mw = g_av.geometry.max_width ? g_av.geometry.max_width : 1024;
        unsigned mh = g_av.geometry.max_height ? g_av.geometry.max_height : 1024;
        if (!g_gl.setup(mw, mh, g_hw->depth, g_hw->stencil)) {
            set_err("Impossibile creare la grafica 3D per questo gioco");
            p_unload_game(); p_deinit(); cleanup();
            return 3;
        }
        g_hw_ready = 1;
        if (g_hw->context_reset) g_hw->context_reset();
    }
    p_set_controller_port_device(0, RETRO_DEVICE_JOYPAD);
    sram_load();
    return 0;

fail:
    cleanup();
    return 1;
}

void lele_run_frame(double speed)
{
    if (!g_open) return;
    g_speed = speed < 0.1 ? 1.0 : speed;
    p_run();
    if (++g_frames % 600 == 0) lele_flush_sram();

    uint64_t period = (uint64_t)(1e9 / (lele_fps() * g_speed));
    uint64_t n = now_ns();
    if (!g_next_ns || n > g_next_ns + 250000000ull) g_next_ns = n;
    g_next_ns += period;
    if (g_next_ns > n) {
        uint64_t d = g_next_ns - n;
        struct timespec ts = { (time_t)(d / 1000000000ull), (long)(d % 1000000000ull) };
        nanosleep(&ts, NULL);
    }
}

void lele_close(void)
{
    if (!g_open) return;
    lele_flush_sram();
    if (g_hw && g_hw->context_destroy) g_hw->context_destroy();
    p_unload_game();
    p_deinit();
    if (g_hw_active && g_have_gl && g_gl.destroy) g_gl.destroy();
    cleanup();
    free(g_sram_copy); g_sram_copy = NULL; g_sram_copy_size = 0;
}

int lele_copy_frame(uint32_t *dst, uint32_t cap_pixels, unsigned *w, unsigned *h)
{
    int got = 0;
    pthread_mutex_lock(&g_vlock);
    if (g_serial != g_seen && g_fb && g_fw && g_fh && (uint64_t)g_fw * g_fh <= cap_pixels) {
        memcpy(dst, g_fb, (size_t)g_fw * g_fh * 4);
        *w = g_fw; *h = g_fh; g_seen = g_serial; got = 1;
    }
    pthread_mutex_unlock(&g_vlock);
    return got;
}

int lele_save_state(const char *path)
{
    if (!g_open) return 0;
    size_t n = p_serialize_size();
    if (!n) return 0;
    void *buf = malloc(n);
    if (!buf) return 0;
    int ok = 0;
    if (p_serialize(buf, n)) {
        FILE *f = fopen(path, "wb");
        if (f) { ok = fwrite(buf, 1, n, f) == n; fclose(f); }
    }
    free(buf);
    return ok;
}

int lele_load_state(const char *path)
{
    if (!g_open) return 0;
    size_t sz = 0;
    uint8_t *buf = read_file(path, &sz);
    if (!buf) return 0;
    int ok = p_unserialize(buf, sz);
    free(buf);
    return ok;
}
