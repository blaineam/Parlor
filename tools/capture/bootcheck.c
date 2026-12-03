/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Headless "does it boot" check for the import QA (docs/IMPORT.md). Loads one libretro core and one piece of content the way
 * the Parlor host does (full path for need_fullpath cores, the bytes otherwise; no VFS, no HW render, no log interface),
 * runs N frames with no input and prints ONE machine-readable line:
 *   BOOT load=ok|FAIL frames=N content_frames=K audio_peak=P cpu_ms=M budget_ms=B size=WxH discs=D swap=ok|fail|na reason=...
 * Exit 0 when the core loaded and produced at least one frame with picture content.
 *
 * usage: bootcheck --core core.dylib --content PATH [--frames 600] [--system-dir DIR] [--option key=value]... [--swap-disc]
 */
#include <dlfcn.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

struct game_info { const char *path; const void *data; size_t size; const char *meta; };
struct sys_info { const char *name, *ver, *ext; unsigned char need_fullpath, block_extract; };
struct geom { unsigned bw, bh, mw, mh; float ar; };
struct timing { double fps, rate; };
struct av_info { struct geom g; struct timing t; };
struct var { const char *key, *value; };
struct disk { int (*eject)(int); int (*get_eject)(void); unsigned (*get_index)(void); int (*set_index)(unsigned); unsigned (*count)(void); };

static int fmt = 0;
static unsigned fw, fh, content_frames, frames_seen;
static int peak;
static const char *sysdir = "/tmp";
static struct var opts[64];
static int nopts;
struct defaults { char *key; char *value; } static defs[512];
static int ndefs;
struct opt_value { const char *value, *label; };
struct opt_def { const char *key, *desc, *info; struct opt_value values[128]; const char *default_value; };
static void add_default(const char *key, const char *value) { if (ndefs < 512 && key && value) { defs[ndefs].key = strdup(key); defs[ndefs++].value = strdup(value); } }
static struct disk disk;
static int have_disk;
static uint32_t last_hash;
static const char *dump_path;
static void dump(const void *d, unsigned w, unsigned h, size_t pitch) {
    FILE *f = fopen(dump_path, "wb"); if (!f) return;
    fprintf(f, "P6\n%u %u\n255\n", w, h);
    for (unsigned y = 0; y < h; y++) for (unsigned x = 0; x < w; x++) {
        const uint8_t *p = (const uint8_t *)d + y * pitch + x * (fmt == 1 ? 4 : 2); uint8_t px[3];
        if (fmt == 1) { px[0] = p[2]; px[1] = p[1]; px[2] = p[0]; }
        else { unsigned v = p[0] | (p[1] << 8); if (fmt == 2) { px[0] = (uint8_t)(((v >> 11) & 31) << 3); px[1] = (uint8_t)(((v >> 5) & 63) << 2); px[2] = (uint8_t)((v & 31) << 3); } else { px[0] = (uint8_t)(((v >> 10) & 31) << 3); px[1] = (uint8_t)(((v >> 5) & 31) << 3); px[2] = (uint8_t)((v & 31) << 3); } }
        fwrite(px, 1, 3, f);
    }
    fclose(f);
}

struct perf { int64_t (*usec)(void); uint64_t (*features)(void); uint64_t (*counter)(void); void (*reg)(void *); void (*start)(void *); void (*stop)(void *); void (*log)(void); };
static int64_t p_usec(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (int64_t)t.tv_sec * 1000000 + t.tv_nsec / 1000; }
static uint64_t p_features(void) { return 0; }
static uint64_t p_counter(void) { return (uint64_t)p_usec(); }
static void p_ptr(void *p) { (void)p; }
static void p_none(void) {}
static void logf_(int level, const char *fmt, ...) { if (!getenv("BOOT_LOG")) return; va_list a; va_start(a, fmt); fprintf(stderr, "[core %d] ", level); vfprintf(stderr, fmt, a); va_end(a); }
static int env(unsigned cmd, void *data) {
    if (getenv("BOOT_TRACE")) fprintf(stderr, "env %u\n", cmd);
    switch (cmd & 0xFFFF) {
    case 3: *(unsigned char *)data = 1; return 1;            /* CAN_DUPE */
    case 9: case 31: *(const char **)data = sysdir; return 1; /* SYSTEM / SAVE dir */
    case 10: fmt = *(int *)data; return 1;
    case 13: case 58: memcpy(&disk, data, sizeof disk); have_disk = 1; return 1;
    case 15: { struct var *v = data; for (int i = 0; i < nopts; i++) if (!strcmp(opts[i].key, v->key)) { v->value = opts[i].value; return 1; }
               for (int i = 0; i < ndefs; i++) if (!strcmp(defs[i].key, v->key)) { v->value = defs[i].value; return 1; } return 0; }
    case 16: for (struct var *v = data; v && v->key; v++) { /* "Description; a|b|c": the first value is the default */
                 const char *semi = v->value ? strstr(v->value, "; ") : NULL; if (!semi) continue;
                 char tmp[256]; strncpy(tmp, semi + 2, 255); tmp[255] = 0; char *bar = strchr(tmp, '|'); if (bar) *bar = 0; add_default(v->key, tmp); }
             return 1;
    case 53: for (struct opt_def *d = data; d && d->key; d++) add_default(d->key, d->default_value ? d->default_value : d->values[0].value); return 1;
    case 27: if (!getenv("BOOT_LOG")) return 0; *(void (**)(int, const char *, ...))data = logf_; return 1; /* only when asked: the app drops core logs */
    case 28: { struct perf pf = { p_usec, p_features, p_counter, p_ptr, p_ptr, p_ptr, p_none }; memcpy(data, &pf, sizeof pf); return 1; } /* same as the app */
    case 17: *(unsigned char *)data = 0; return 1;
    case 8: case 11: case 35: case 36: case 55: case 63: case 1: case 6: case 18: return 1;
    default: return 0; /* log, VFS, HW render, rumble, ... not offered (same as the app) */
    }
}
static void video(const void *d, unsigned w, unsigned h, size_t pitch) {
    frames_seen++;
    if (!d) return;
    fw = w; fh = h;
    const uint8_t *p = d;
    uint32_t first = 0, hash = 2166136261u; int differ = 0;
    size_t bpp = fmt == 1 ? 4 : 2;
    for (unsigned y = 0; y < h; y += 4) for (unsigned x = 0; x < w; x += 4) {
        uint32_t v = 0; memcpy(&v, p + y * pitch + x * bpp, bpp);
        if (x == 0 && y == 0) first = v; else if (v != first) differ = 1;
        hash = (hash ^ v) * 16777619u;
    }
    if (differ) content_frames++;
    if (dump_path) dump(d, w, h, pitch);
    last_hash = hash;
}
static void audio1(int16_t l, int16_t r) { (void)l; (void)r; }
static size_t audio(const int16_t *s, size_t n) { for (size_t i = 0; i < n * 2; i++) { int v = s[i] < 0 ? -s[i] : s[i]; if (v > peak) peak = v; } return n; }
static void poll(void) {}
static int16_t input(unsigned a, unsigned b, unsigned c, unsigned d) { (void)a; (void)b; (void)c; (void)d; return 0; }
static double cpu_ms(void) { struct timespec t; clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
static int fail(const char *why) { printf("BOOT load=FAIL frames=0 content_frames=0 audio_peak=0 cpu_ms=0 budget_ms=0 size=0x0 discs=0 swap=na reason=%s\n", why); return 1; }

int main(int argc, char **argv) {
    const char *core = NULL, *content = NULL; int frames = 600, swap = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--core") && i + 1 < argc) core = argv[++i];
        else if (!strcmp(argv[i], "--content") && i + 1 < argc) content = argv[++i];
        else if (!strcmp(argv[i], "--frames") && i + 1 < argc) frames = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--system-dir") && i + 1 < argc) sysdir = argv[++i];
        else if (!strcmp(argv[i], "--swap-disc")) swap = 1;
        else if (!strcmp(argv[i], "--dump-frame") && i + 1 < argc) dump_path = argv[++i];
        else if (!strcmp(argv[i], "--option") && i + 1 < argc && nopts < 64) { char *kv = strdup(argv[++i]); char *eq = strchr(kv, '='); if (eq) { *eq = 0; opts[nopts].key = kv; opts[nopts++].value = eq + 1; } }
    }
    if (!core || !content) return fail("usage");
    void *h = dlopen(core, RTLD_NOW | RTLD_LOCAL);
    if (!h) return fail("dlopen");
#define SYM(ret, n, args) ret (*n) args = (ret (*) args)dlsym(h, #n); if (!n) return fail("missing " #n);
    SYM(void, retro_set_environment, (int (*)(unsigned, void *)))
    SYM(void, retro_set_video_refresh, (void (*)(const void *, unsigned, unsigned, size_t)))
    SYM(void, retro_set_audio_sample, (void (*)(int16_t, int16_t)))
    SYM(void, retro_set_audio_sample_batch, (size_t (*)(const int16_t *, size_t)))
    SYM(void, retro_set_input_poll, (void (*)(void)))
    SYM(void, retro_set_input_state, (int16_t (*)(unsigned, unsigned, unsigned, unsigned)))
    SYM(void, retro_init, (void))
    SYM(void, retro_run, (void))
    SYM(void, retro_get_system_info, (struct sys_info *))
    SYM(int, retro_load_game, (const struct game_info *))
    SYM(void, retro_get_system_av_info, (struct av_info *))
    retro_set_environment((int (*)(unsigned, void *))env);
    retro_init();
    retro_set_video_refresh(video); retro_set_audio_sample(audio1); retro_set_audio_sample_batch(audio);
    retro_set_input_poll(poll); retro_set_input_state(input);
    struct sys_info si; memset(&si, 0, sizeof si); retro_get_system_info(&si);
    struct game_info gi = { content, NULL, 0, NULL };
    void *buf = NULL;
    if (!si.need_fullpath) {
        FILE *f = fopen(content, "rb"); if (!f) return fail("cannot open content");
        fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
        buf = malloc((size_t)n); if (!buf || fread(buf, 1, (size_t)n, f) != (size_t)n) return fail("read");
        fclose(f); gi.data = buf; gi.size = (size_t)n;
    }
    if (!retro_load_game(&gi)) return fail("retro_load_game refused the content");
    struct av_info av; memset(&av, 0, sizeof av); retro_get_system_av_info(&av);
    double t0 = cpu_ms();
    int swapped = -1;
    for (int i = 0; i < frames; i++) {
        retro_run();
        if (swap && have_disk && i == frames / 2) {
            unsigned n = disk.count();
            swapped = n > 1 && disk.eject(1) && disk.set_index((disk.get_index() + 1) % n) && disk.eject(0);
        }
    }
    double per = (cpu_ms() - t0) / frames;
    int ok = content_frames > 0;
    printf("BOOT load=ok frames=%u content_frames=%u audio_peak=%d cpu_ms=%.2f budget_ms=%.2f size=%ux%u discs=%u swap=%s reason=%s\n",
           frames_seen, content_frames, peak, per, av.t.fps > 0 ? 1000.0 / av.t.fps : 0.0, fw, fh, have_disk ? disk.count() : 0,
           swapped < 0 ? "na" : swapped ? "ok" : "fail", ok ? "ok" : "no picture content in the run");
    return ok ? 0 : 1;
}
