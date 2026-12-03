/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Headless determinism / rollback harness for the Parlor Arcade libretro cores (kit games).
 * Copyright (C) Parlor contributors. Original work.
 *
 * usage: harness <core_libretro.dylib> [--shots <dir> f1,f2,...] [--nstates N]
 *
 *  1. Runs 10,000 frames of scripted 4-player input twice from a cold start and
 *     requires identical per-frame hashes (state image + video + audio).
 *  2. Rollback proof: run to frame 500, save, run 200 more, restore, re-run the
 *     same 200 -> identical hashes (and identical to the straight-through run).
 *  3. Serialisation is canonical: serialize twice -> equal; unserialize ->
 *     serialize round-trips byte for byte.
 *  4. Reports how many frames were spent in each game state.
 * Exit code 0 on pass, 1 on failure.
 */
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define NFRAMES 10000
#define W 320
#define H 240

struct info { const char *name, *ver, *ext; unsigned char need_fullpath, block_extract; };
struct geom { unsigned bw, bh, mw, mh; float ar; };
struct timing { double fps, rate; };
struct av { struct geom g; struct timing t; };

static void *lib;
static void (*p_init)(void), (*p_deinit)(void), (*p_run)(void), (*p_unload)(void);
static unsigned char (*p_load)(const void *);
static void (*p_set_env)(void *), (*p_set_video)(void *), (*p_set_audio)(void *), (*p_set_batch)(void *),
    (*p_set_poll)(void *), (*p_set_input)(void *);
static size_t (*p_ser_size)(void);
static unsigned char (*p_ser)(void *, size_t), (*p_unser)(const void *, size_t);
static void (*p_get_info)(struct info *), (*p_get_av)(struct av *);

static int cur_frame;
static uint64_t vhash, ahash;
static int16_t peak;
static long audio_frames, video_frames;
static uint16_t lastfb[W * H];
static int bad_format;

static uint64_t fnv(uint64_t h, const void *d, size_t n) {
    const unsigned char *p = d;
    for (size_t i = 0; i < n; i++) {
        h ^= p[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static unsigned char env_cb(unsigned cmd, void *data) {
    switch (cmd) {
    case 10: /* SET_PIXEL_FORMAT */
        if (*(int *)data != 2) bad_format = 1;
        return 1;
    case 11: /* SET_INPUT_DESCRIPTORS */
    case 18: /* SET_SUPPORT_NO_GAME */
        return 1;
    default: return 0;
    }
}
static void video_cb(const void *data, unsigned w, unsigned h, size_t pitch) {
    if (w != W || h != H || pitch != W * 2) bad_format = 1;
    for (unsigned y = 0; y < h; y++) {
        memcpy(lastfb + y * W, (const char *)data + y * pitch, W * 2);
        vhash = fnv(vhash, (const char *)data + y * pitch, W * 2);
    }
    video_frames++;
}
static size_t audio_cb(const int16_t *d, size_t frames) {
    ahash = fnv(ahash, d, frames * 4);
    for (size_t i = 0; i < frames * 2; i++) {
        int16_t a = d[i] < 0 ? (int16_t)-d[i] : d[i];
        if (a > peak) peak = a;
    }
    audio_frames += (long)frames;
    return frames;
}
static void poll_cb(void) {}

/* scripted pad for (port, frame): everyone joins and starts, then plays pseudo-randomly */
static uint32_t mix32(uint32_t x) {
    x ^= x >> 16; x *= 0x7feb352dU; x ^= x >> 15; x *= 0x846ca68bU; x ^= x >> 16;
    return x;
}
static int script_bit(unsigned port, unsigned id, int f) {
    int m = f % 900;
    if (id == 3 && ((m >= 40 && m < 43) || (m >= 100 && m < 103))) return 1;
    if (id == 3 && f > 100 && mix32((unsigned)f * 7 + port) % 700 == 0) return 1; /* restarts */
    unsigned seg = (unsigned)f / 17;
    uint32_t h = mix32(seg * 4 + port + 77);
    unsigned dir = h % 9;
    switch (id) {
    case 4: return dir == 1 || dir == 2 || dir == 8;
    case 5: return dir == 4 || dir == 5 || dir == 6;
    case 6: return dir == 6 || dir == 7 || dir == 8;
    case 7: return dir == 2 || dir == 3 || dir == 4;
    case 0: return ((h >> 9) % 3 == 0) && (f % 17) >= 3 && (f % 17) < 6;
    case 8: return ((h >> 13) % 5 == 0) && (f % 17) == 9;
    default: return 0;
    }
}
static int16_t input_cb(unsigned port, unsigned dev, unsigned idx, unsigned id) {
    (void)idx;
    if (dev != 1) return 0;
    return (int16_t)script_bit(port, id, cur_frame);
}

static void *sym(const char *n) {
    void *p = dlsym(lib, n);
    if (!p) { fprintf(stderr, "missing symbol %s\n", n); exit(2); }
    return p;
}

static void core_boot(void) {
    p_set_env((void *)env_cb);
    p_set_video((void *)video_cb);
    p_set_audio((void *)0);
    p_set_batch((void *)audio_cb);
    p_set_poll((void *)poll_cb);
    p_set_input((void *)input_cb);
    p_init();
    if (!p_load(NULL)) { fprintf(stderr, "no-game load failed\n"); exit(2); }
}
static void core_shutdown(void) { p_unload(); p_deinit(); }

static unsigned char *sbuf;
static size_t ssize;
static uint64_t frame_hash(void) {
    vhash = 1469598103934665603ULL;
    ahash = 1469598103934665603ULL;
    p_run();
    if (!p_ser(sbuf, ssize)) { fprintf(stderr, "serialize failed\n"); exit(2); }
    uint64_t h = fnv(1469598103934665603ULL, sbuf, ssize);
    h = fnv(h, &vhash, sizeof vhash);
    h = fnv(h, &ahash, sizeof ahash);
    return h;
}
static int32_t state_of(void) { return ((int32_t *)sbuf)[1]; }

static const char *shotdir;
static void dump(const char *name) {
    if (!shotdir) return;
    char path[1024];
    snprintf(path, sizeof path, "%s/%s.ppm", shotdir, name);
    FILE *f = fopen(path, "wb");
    if (!f) return;
    fprintf(f, "P6\n%d %d\n255\n", W, H);
    for (int i = 0; i < W * H; i++) {
        uint16_t p = lastfb[i];
        unsigned char rgb[3] = {(unsigned char)(((p >> 11) & 31) * 255 / 31), (unsigned char)(((p >> 5) & 63) * 255 / 63),
                                (unsigned char)((p & 31) * 255 / 31)};
        fwrite(rgb, 1, 3, f);
    }
    fclose(f);
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: %s core.dylib [--shots dir f1,f2,..] [--nstates N]\n", argv[0]); return 2; }
    int shotframes[64], nshots = 0, needStates = 3;
    for (int a = 2; a < argc; a++) {
        if (!strcmp(argv[a], "--shots") && a + 2 < argc) {
            shotdir = argv[++a];
            char *s = strdup(argv[++a]);
            for (char *t = strtok(s, ","); t && nshots < 64; t = strtok(NULL, ",")) shotframes[nshots++] = atoi(t);
        } else if (!strcmp(argv[a], "--nstates") && a + 1 < argc) needStates = atoi(argv[++a]);
    }
    lib = dlopen(argv[1], RTLD_NOW);
    if (!lib) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 2; }
    p_init = sym("retro_init"); p_deinit = sym("retro_deinit"); p_run = sym("retro_run");
    p_unload = sym("retro_unload_game"); p_load = sym("retro_load_game");
    p_set_env = sym("retro_set_environment"); p_set_video = sym("retro_set_video_refresh");
    p_set_audio = sym("retro_set_audio_sample"); p_set_batch = sym("retro_set_audio_sample_batch");
    p_set_poll = sym("retro_set_input_poll"); p_set_input = sym("retro_set_input_state");
    p_ser_size = sym("retro_serialize_size"); p_ser = sym("retro_serialize"); p_unser = sym("retro_unserialize");
    p_get_info = sym("retro_get_system_info"); p_get_av = sym("retro_get_system_av_info");

    struct info si; p_get_info(&si);
    struct av av; p_get_av(&av);
    printf("core: %s %s  need_fullpath=%d ext='%s'  %ux%u @ %.1f fps, %.0f Hz\n", si.name, si.ver, si.need_fullpath,
           si.ext, av.g.bw, av.g.bh, av.t.fps, av.t.rate);
    ssize = p_ser_size();
    sbuf = calloc(1, ssize);
    unsigned char *sbuf2 = calloc(1, ssize);
    printf("serialize size: %zu bytes\n", ssize);
    int fail = 0;

    static uint64_t hA[NFRAMES], hB[NFRAMES];
    long stateFrames[16] = {0};
    int firstAt[16];
    for (int i = 0; i < 16; i++) firstAt[i] = -1;

    core_boot();
    for (cur_frame = 0; cur_frame < NFRAMES; cur_frame++) {
        hA[cur_frame] = frame_hash();
        int st = state_of();
        if (st >= 0 && st < 16) { stateFrames[st]++; if (firstAt[st] < 0) firstAt[st] = cur_frame; }
        for (int s = 0; s < nshots; s++) if (shotframes[s] == cur_frame) { char nm[32]; snprintf(nm, sizeof nm, "f%05d", cur_frame); dump(nm); }
    }
    core_shutdown();
    core_boot();
    for (cur_frame = 0; cur_frame < NFRAMES; cur_frame++) hB[cur_frame] = frame_hash();
    core_shutdown();
    int mismatch = -1;
    for (int i = 0; i < NFRAMES; i++) if (hA[i] != hB[i]) { mismatch = i; break; }
    printf("[1] determinism, 2 cold runs x %d frames: %s", NFRAMES, mismatch < 0 ? "PASS" : "FAIL");
    if (mismatch >= 0) { printf(" (first diff at frame %d)", mismatch); fail = 1; }
    uint64_t chain = 1469598103934665603ULL;
    for (int i = 0; i < NFRAMES; i++) chain = fnv(chain, &hA[i], 8);
    printf("\n    chained hash of all %d per-frame hashes: %016llx\n", NFRAMES, (unsigned long long)chain);

    core_boot();
    for (cur_frame = 0; cur_frame < 500; cur_frame++) (void)frame_hash();
    unsigned char *save = malloc(ssize);
    if (!p_ser(save, ssize)) { fprintf(stderr, "save failed\n"); return 2; }
    uint64_t h1[200], h2[200];
    for (int i = 0; i < 200; i++) { cur_frame = 500 + i; h1[i] = frame_hash(); }
    for (cur_frame = 700; cur_frame < 1300; cur_frame++) (void)frame_hash();
    if (!p_unser(save, ssize)) { fprintf(stderr, "restore failed\n"); return 2; }
    for (int i = 0; i < 200; i++) { cur_frame = 500 + i; h2[i] = frame_hash(); }
    int rb = -1, rbA = -1;
    for (int i = 0; i < 200; i++) {
        if (h1[i] != h2[i] && rb < 0) rb = i;
        if (h2[i] != hA[500 + i] && rbA < 0) rbA = i;
    }
    printf("[2] rollback (save@500, +200, restore, re-run 200): %s", rb < 0 ? "PASS" : "FAIL");
    if (rb >= 0) { printf(" (diff at +%d)", rb); fail = 1; }
    printf("\n    restored run equals straight-through run: %s\n", rbA < 0 ? "PASS" : "FAIL");
    if (rbA >= 0) fail = 1;

    p_ser(sbuf, ssize);
    p_ser(sbuf2, ssize);
    int canon = memcmp(sbuf, sbuf2, ssize) == 0;
    p_unser(sbuf, ssize);
    p_ser(sbuf2, ssize);
    canon = canon && memcmp(sbuf, sbuf2, ssize) == 0;
    printf("[3] serialization canonical (twice-equal + roundtrip): %s\n", canon ? "PASS" : "FAIL");
    if (!canon) fail = 1;
    int shortok = !p_unser(sbuf, ssize - 1);
    printf("    short buffer rejected: %s\n", shortok ? "PASS" : "FAIL");
    if (!shortok) fail = 1;
    core_shutdown();

    int visited = 0;
    printf("[4] frames per game state over %d frames:", NFRAMES);
    for (int i = 0; i < 16; i++) if (stateFrames[i]) { printf(" s%d=%ld(@%d)", i, stateFrames[i], firstAt[i]); visited++; }
    printf("\n");
    if (visited < needStates) { printf("    FAIL: only %d states visited, wanted %d\n", visited, needStates); fail = 1; }
    printf("    audio: %ld sample-frames, peak |sample| = %d (%s), video frames %ld, format %s\n", audio_frames, peak,
           peak > 1000 && peak < 32000 ? "audible, no hard clip" : "CHECK", video_frames, bad_format ? "BAD" : "RGB565 320x240 ok");
    if (bad_format) fail = 1;
    printf("RESULT: %s\n", fail ? "FAIL" : "PASS");
    return fail ? 1 : 0;
}
