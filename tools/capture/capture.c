/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Headless libretro screenshot capture. Copyright (C) Parlor contributors.
 *
 * Loads a libretro core dylib and a ROM, runs N frames with a scripted input
 * timeline on up to four ports, and saves chosen frames as integer-upscaled PNGs.
 *
 * usage: capture --core core.dylib --rom game.rom --out prefix
 *          [--frames N] [--shots f1,f2,...] [--every K] [--scale S]
 *          [--p1 "120:start:5,300:right+a:20"] [--p2 "..."] [--p3 ..] [--p4 ..]
 *          [--no-aspect] [--option key=value]...
 *
 * Script entry: frame:button[+button...]:duration  (duration in frames, default 1).
 * Buttons: b y select start up down left right a x l r l2 r2.
 * Output: <prefix>-<frame>.png. Without --shots, only the last frame is saved.
 * Frames are scaled by S (default 3) with nearest neighbour, then stretched
 * horizontally (nearest) to the core's reported display aspect unless --no-aspect.
 */
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

struct game_info { const char *path; const void *data; size_t size; const char *meta; };
struct sys_info { const char *name, *ver, *ext; unsigned char need_fullpath, block_extract; };
struct geom { unsigned bw, bh, mw, mh; float ar; };
struct timing { double fps, rate; };
struct av_info { struct geom g; struct timing t; };
struct variable { const char *key, *value; };

#define MAXEV 512
struct ev { int start, end; unsigned mask; };
static struct ev evs[4][MAXEV];
static int nev[4];

static void *lib;
static void (*p_init)(void), (*p_deinit)(void), (*p_run)(void), (*p_unload)(void);
static unsigned char (*p_load)(const struct game_info *);
static void (*p_set_env)(void *), (*p_set_video)(void *), (*p_set_audio)(void *),
    (*p_set_batch)(void *), (*p_set_poll)(void *), (*p_set_input)(void *);
static void (*p_get_info)(struct sys_info *), (*p_get_av)(struct av_info *);

static int cur_frame;
static int pixfmt; /* 0 0RGB1555, 1 XRGB8888, 2 RGB565 */
static uint8_t *rgb;       /* last converted frame, 3 bytes per pixel */
static unsigned fw, fh;
static struct variable opts[32];
static int nopts;
static char sysdir[1024] = ".";

static void die(const char *m, const char *a) {
    fprintf(stderr, "capture: %s%s%s\n", m, a ? ": " : "", a ? a : "");
    exit(1);
}

static void log_cb(int level, const char *fmt, ...) { (void)level; (void)fmt; }
static void *logif = (void *)log_cb;

static unsigned char env_cb(unsigned cmd, void *data) {
    switch (cmd & 0xffff) {
    case 3: *(unsigned char *)data = 1; return 1;               /* GET_CAN_DUPE */
    case 9: case 31: *(const char **)data = sysdir; return 1;   /* system / save dir */
    case 10: pixfmt = *(int *)data; return 1;                   /* SET_PIXEL_FORMAT */
    case 11: case 14: case 18: case 35: case 36: return 1;       /* descriptors etc. */
    case 27: memcpy(data, &logif, sizeof logif); return 1;       /* GET_LOG_INTERFACE (Handy needs it) */
    case 15: {                                                  /* GET_VARIABLE */
        struct variable *v = data;
        for (int i = 0; i < nopts; i++)
            if (!strcmp(opts[i].key, v->key)) { v->value = opts[i].value; return 1; }
        return 0;
    }
    default: return 0;
    }
}

static void video_cb(const void *data, unsigned w, unsigned h, size_t pitch) {
    if (!data) return; /* duped frame */
    if (w != fw || h != fh) { free(rgb); rgb = malloc((size_t)w * h * 3); fw = w; fh = h; }
    for (unsigned y = 0; y < h; y++) {
        const uint8_t *row = (const uint8_t *)data + y * pitch;
        uint8_t *o = rgb + (size_t)y * w * 3;
        for (unsigned x = 0; x < w; x++) {
            unsigned r, g, b;
            if (pixfmt == 1) {
                uint32_t p = ((const uint32_t *)row)[x];
                r = (p >> 16) & 255; g = (p >> 8) & 255; b = p & 255;
            } else {
                uint16_t p = ((const uint16_t *)row)[x];
                if (pixfmt == 2) {
                    r = (p >> 11) & 31; g = (p >> 5) & 63; b = p & 31;
                    r = (r << 3) | (r >> 2); g = (g << 2) | (g >> 4); b = (b << 3) | (b >> 2);
                } else {
                    r = (p >> 10) & 31; g = (p >> 5) & 31; b = p & 31;
                    r = (r << 3) | (r >> 2); g = (g << 3) | (g >> 2); b = (b << 3) | (b >> 2);
                }
            }
            o[x * 3] = (uint8_t)r; o[x * 3 + 1] = (uint8_t)g; o[x * 3 + 2] = (uint8_t)b;
        }
    }
}
static void audio_cb(int16_t l, int16_t r) { (void)l; (void)r; }
static size_t batch_cb(const int16_t *d, size_t n) { (void)d; return n; }
static void poll_cb(void) {}
static int16_t input_cb(unsigned port, unsigned dev, unsigned idx, unsigned id) {
    (void)idx;
    if (port > 3 || (dev & 0xff) != 1) return 0;
    if (id == 256) { /* RETRO_DEVICE_ID_JOYPAD_MASK */
        unsigned m = 0;
        for (int i = 0; i < nev[port]; i++)
            if (cur_frame >= evs[port][i].start && cur_frame < evs[port][i].end) m |= evs[port][i].mask;
        return (int16_t)m;
    }
    for (int i = 0; i < nev[port]; i++)
        if (cur_frame >= evs[port][i].start && cur_frame < evs[port][i].end && (evs[port][i].mask >> id & 1))
            return 1;
    return 0;
}

static int btn_id(const char *s, size_t n) {
    static const char *names[] = {"b", "y", "select", "start", "up", "down", "left", "right",
                                  "a", "x", "l", "r", "l2", "r2"};
    for (int i = 0; i < 14; i++)
        if (strlen(names[i]) == n && !strncmp(names[i], s, n)) return i;
    return -1;
}

static void parse_script(int port, const char *s) {
    char *buf = strdup(s), *save = NULL;
    for (char *tok = strtok_r(buf, ",", &save); tok; tok = strtok_r(NULL, ",", &save)) {
        int f, dur = 1;
        char b[128];
        int n = sscanf(tok, "%d:%127[^:]:%d", &f, b, &dur);
        if (n < 2 || nev[port] >= MAXEV) die("bad script entry", tok);
        unsigned mask = 0;
        const char *p = b;
        while (*p) {
            const char *e = strchr(p, '+');
            size_t len = e ? (size_t)(e - p) : strlen(p);
            int id = btn_id(p, len);
            if (id < 0) die("unknown button", b);
            mask |= 1u << id;
            p += len + (e ? 1 : 0);
        }
        evs[port][nev[port]++] = (struct ev){f, f + dur, mask};
    }
    free(buf);
}

static void put32(uint8_t *p, uint32_t v) { p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = v; }
static void chunk(FILE *f, const char *t, const uint8_t *d, uint32_t n) {
    uint8_t h[8];
    put32(h, n); memcpy(h + 4, t, 4);
    fwrite(h, 1, 8, f);
    uLong c = crc32(0, (const Bytef *)t, 4);
    if (n) { fwrite(d, 1, n, f); c = crc32(c, d, n); }
    uint8_t cb[4]; put32(cb, (uint32_t)c); fwrite(cb, 1, 4, f);
}
static void write_png(const char *path, const uint8_t *px, unsigned w, unsigned h) {
    size_t rl = (size_t)w * 3 + 1, rawn = rl * h;
    uint8_t *raw = malloc(rawn);
    for (unsigned y = 0; y < h; y++) { raw[y * rl] = 0; memcpy(raw + y * rl + 1, px + (size_t)y * w * 3, (size_t)w * 3); }
    uLongf zn = compressBound((uLong)rawn);
    uint8_t *z = malloc(zn);
    if (compress2(z, &zn, raw, (uLong)rawn, 9) != Z_OK) die("zlib failed", NULL);
    FILE *f = fopen(path, "wb");
    if (!f) die("cannot write", path);
    static const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10};
    fwrite(sig, 1, 8, f);
    uint8_t ihdr[13] = {0};
    put32(ihdr, w); put32(ihdr + 4, h); ihdr[8] = 8; ihdr[9] = 2;
    chunk(f, "IHDR", ihdr, 13); chunk(f, "IDAT", z, (uint32_t)zn); chunk(f, "IEND", NULL, 0);
    fclose(f); free(raw); free(z);
}

static int scale = 3, fix_aspect = 1;
static float aspect;

static void save_shot(const char *prefix, int frame) {
    if (!rgb) { fprintf(stderr, "capture: no video yet at frame %d\n", frame); return; }
    unsigned sw = fw * (unsigned)scale, sh = fh * (unsigned)scale;
    unsigned ow = sw;
    if (fix_aspect && aspect > 0.5f) ow = (unsigned)(sh * aspect + 0.5f);
    uint8_t *out = malloc((size_t)ow * sh * 3);
    for (unsigned y = 0; y < sh; y++)
        for (unsigned x = 0; x < ow; x++) {
            unsigned sx = (unsigned)((unsigned long)x * sw / ow) / (unsigned)scale;
            memcpy(out + ((size_t)y * ow + x) * 3, rgb + ((size_t)(y / (unsigned)scale) * fw + sx) * 3, 3);
        }
    char path[2048];
    snprintf(path, sizeof path, "%s-%d.png", prefix, frame);
    write_png(path, out, ow, sh);
    printf("%s %ux%u (core %ux%u)\n", path, ow, sh, fw, fh);
    free(out);
}

#define SYM(var, name) do { void *p_ = sym(name); memcpy(&(var), &p_, sizeof p_); } while (0)
static void *sym(const char *n) {
    void *p = dlsym(lib, n);
    if (!p) die("missing symbol", n);
    return p;
}

int main(int argc, char **argv) {
    const char *core = NULL, *rom = NULL, *out = "shot";
    int frames = 600, every = 0;
    int shots[256], nshots = 0;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        const char *v = i + 1 < argc ? argv[i + 1] : NULL;
        if (!strcmp(a, "--no-aspect")) { fix_aspect = 0; continue; }
        if (!v) die("missing value for", a);
        if (!strcmp(a, "--core")) core = v;
        else if (!strcmp(a, "--rom")) rom = v;
        else if (!strcmp(a, "--out")) out = v;
        else if (!strcmp(a, "--frames")) frames = atoi(v);
        else if (!strcmp(a, "--every")) every = atoi(v);
        else if (!strcmp(a, "--scale")) scale = atoi(v);
        else if (!strcmp(a, "--system-dir")) snprintf(sysdir, sizeof sysdir, "%s", v);
        else if (!strncmp(a, "--p", 3) && a[3] >= '1' && a[3] <= '4' && !a[4]) parse_script(a[3] - '1', v);
        else if (!strcmp(a, "--option")) {
            char *eq = strchr(v, '=');
            if (!eq || nopts >= 32) die("bad --option", v);
            *eq = 0; opts[nopts].key = v; opts[nopts++].value = eq + 1;
        } else if (!strcmp(a, "--shots")) {
            char *b = strdup(v), *sv = NULL;
            for (char *t = strtok_r(b, ",", &sv); t && nshots < 256; t = strtok_r(NULL, ",", &sv)) shots[nshots++] = atoi(t);
        } else die("unknown argument", a);
        i++;
    }
    if (!core || !rom || scale < 1) die("usage: capture --core X --rom Y --out prefix [options]", NULL);

    lib = dlopen(core, RTLD_NOW | RTLD_LOCAL);
    if (!lib) die("dlopen failed", dlerror());
    SYM(p_init, "retro_init"); SYM(p_deinit, "retro_deinit"); SYM(p_run, "retro_run");
    SYM(p_unload, "retro_unload_game"); SYM(p_load, "retro_load_game");
    SYM(p_set_env, "retro_set_environment"); SYM(p_set_video, "retro_set_video_refresh");
    SYM(p_set_audio, "retro_set_audio_sample"); SYM(p_set_batch, "retro_set_audio_sample_batch");
    SYM(p_set_poll, "retro_set_input_poll"); SYM(p_set_input, "retro_set_input_state");
    SYM(p_get_info, "retro_get_system_info"); SYM(p_get_av, "retro_get_system_av_info");

    struct sys_info si; memset(&si, 0, sizeof si);
    p_get_info(&si);
    FILE *f = fopen(rom, "rb");
    if (!f) die("cannot open rom", rom);
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    uint8_t *data = malloc((size_t)sz);
    if (fread(data, 1, (size_t)sz, f) != (size_t)sz) die("short read", rom);
    fclose(f);

    p_set_env((void *)env_cb); p_set_video((void *)video_cb); p_set_audio((void *)audio_cb);
    p_set_batch((void *)batch_cb); p_set_poll((void *)poll_cb); p_set_input((void *)input_cb);
    p_init();
    struct game_info gi = {rom, si.need_fullpath ? NULL : data, si.need_fullpath ? 0 : (size_t)sz, NULL};
    if (!p_load(&gi)) die("core rejected rom", rom);
    struct av_info av; memset(&av, 0, sizeof av);
    p_get_av(&av);
    aspect = av.g.ar > 0 ? av.g.ar : (av.g.bh ? (float)av.g.bw / av.g.bh : 0);
    printf("core: %s %s, %ux%u, aspect %.3f, fmt %d\n", si.name, si.ver, av.g.bw, av.g.bh, aspect, pixfmt);

    for (cur_frame = 0; cur_frame < frames; cur_frame++) {
        p_run();
        int hit = (every > 0 && cur_frame % every == 0 && cur_frame > 0) || cur_frame == frames - 1;
        for (int i = 0; i < nshots; i++) if (shots[i] == cur_frame) hit = 1;
        if (hit) { /* aspect may change after load; refresh */
            p_get_av(&av);
            if (av.g.ar > 0) aspect = av.g.ar;
            save_shot(out, cur_frame);
        }
    }
    p_unload(); p_deinit();
    return 0;
}
