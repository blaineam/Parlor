/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Headless determinism / rollback harness for the Bumper Bash libretro core.
 * Copyright (C) Parlor contributors. Original work.
 *
 * usage: harness <path/to/bumperbash_libretro.dylib> [--shots <dir>]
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

static int cur_frame, calm, solo;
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

/* scripted pad for (port, frame) */
static uint32_t mix32(uint32_t x) {
    x ^= x >> 16; x *= 0x7feb352dU; x ^= x >> 15; x *= 0x846ca68bU; x ^= x >> 16;
    return x;
}
static int script_bit(unsigned port, unsigned id, int f) {
    if (solo) /* one player who presses Start twice and then does nothing */
        return port == 0 && id == 3 && ((f >= 60 && f < 63) || (f >= 140 && f < 143));
    /* start pulses: join then start, repeated */
    int m = f % 600;
    if (id == 3 && ((m >= 60 && m < 63) || (m >= 140 && m < 143))) return 1;
    if (id == 2 && port == 3 && f == 5000) return 1; /* one SELECT leave */
    if (calm) { /* orbiting pads: bots stay near the middle and keep colliding (for screenshots) */
        unsigned dirc = 1 + ((unsigned)f / 9 + port * 2) % 8;
        switch (id) {
        case 4: return dirc == 1 || dirc == 2 || dirc == 8;
        case 5: return dirc == 4 || dirc == 5 || dirc == 6;
        case 6: return dirc == 6 || dirc == 7 || dirc == 8;
        case 7: return dirc == 2 || dirc == 3 || dirc == 4;
        case 0: return (unsigned)f % 90 == port * 21;
        default: return 0;
        }
    }
    unsigned seg = (unsigned)f / 22;
    uint32_t h = mix32(seg * 4 + port + 77);
    unsigned dir = h % 9; /* 0 none, 1..8 compass */
    switch (id) {
    case 4: return dir == 1 || dir == 2 || dir == 8;
    case 5: return dir == 4 || dir == 5 || dir == 6;
    case 6: return dir == 6 || dir == 7 || dir == 8;
    case 7: return dir == 2 || dir == 3 || dir == 4;
    case 0: return ((h >> 9) % 4 == 0) && (f % 22) >= 3 && (f % 22) < 5;
    case 8: return ((h >> 13) % 7 == 0) && (f % 22) == 9;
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

/* ---- PPM shots ---- */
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

struct shot { const char *name; int state, delay, done; };
static struct shot shots[] = {
    {"01_title_empty", 0, 45, 0},    {"02_title_joined", 0, 130, 0}, {"03_countdown", 1, 100, 0},
    {"04_play_start", 2, 70, 0},     {"04b_play_action", 2, 45, 0},     {"05_play_mid", 2, 130, 0},     {"06_play_late", 2, 200, 0},
    {"07_roundend", 3, 50, 0},       {"08_winner", 4, 160, 0},
};

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: %s core.dylib [--shots dir]\n", argv[0]); return 2; }
    if (argc >= 4 && !strcmp(argv[2], "--shots")) shotdir = argv[3];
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
    long stateFrames[5] = {0};
    int prevState = -1, rounds = 0;

    /* run A (also collects stats and shots) */
    core_boot();
    for (cur_frame = 0; cur_frame < NFRAMES; cur_frame++) {
        hA[cur_frame] = frame_hash();
        int st = state_of();
        if (st != prevState) {
            if (st == 3) rounds++;
            prevState = st;
        }
        if (st >= 0 && st < 5) stateFrames[st]++;
    }
    core_shutdown();

    /* run B: cold start again */
    core_boot();
    for (cur_frame = 0; cur_frame < NFRAMES; cur_frame++) hB[cur_frame] = frame_hash();
    core_shutdown();
    int mismatch = -1;
    for (int i = 0; i < NFRAMES; i++)
        if (hA[i] != hB[i]) { mismatch = i; break; }
    printf("[1] determinism, 2 cold runs x %d frames: %s", NFRAMES, mismatch < 0 ? "PASS" : "FAIL");
    if (mismatch >= 0) { printf(" (first diff at frame %d)", mismatch); fail = 1; }
    uint64_t chain = 1469598103934665603ULL;
    for (int i = 0; i < NFRAMES; i++) chain = fnv(chain, &hA[i], 8);
    printf("\n    chained hash of all %d per-frame hashes: %016llx\n", NFRAMES, (unsigned long long)chain);

    /* screenshot run: calm orbiting pads, separate from the determinism runs */
    if (shotdir) {
        calm = 1;
        core_boot();
        int sEntry = 0, sPrev = -1;
        for (cur_frame = 0; cur_frame < 9000; cur_frame++) {
            (void)frame_hash();
            int st = state_of();
            if (st != sPrev) { sPrev = st; sEntry = cur_frame; if (getenv("BB_TRACE")) printf("  [calm] f=%d -> state %d\n", cur_frame, st); }
            for (size_t k = 0; k < sizeof shots / sizeof shots[0]; k++)
                if (!shots[k].done && st == shots[k].state && cur_frame - sEntry == shots[k].delay) {
                    dump(shots[k].name);
                    shots[k].done = 1;
                }
        }
        core_shutdown();
        calm = 0;
    }

    /* rollback proof */
    core_boot();
    for (cur_frame = 0; cur_frame < 500; cur_frame++) (void)frame_hash();
    unsigned char *save = malloc(ssize);
    if (!p_ser(save, ssize)) { fprintf(stderr, "save failed\n"); return 2; }
    uint64_t h1[200], h2[200];
    for (int i = 0; i < 200; i++) { cur_frame = 500 + i; h1[i] = frame_hash(); }
    /* wander further so the live state is far from the snapshot */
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

    /* canonical serialisation */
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

    printf("[4] coverage over %d frames: title=%ld countdown=%ld play=%ld roundend=%ld winner=%ld, rounds ended=%d\n",
           NFRAMES, stateFrames[0], stateFrames[1], stateFrames[2], stateFrames[3], stateFrames[4], rounds);
    for (int i = 0; i < 5; i++)
        if (!stateFrames[i]) { printf("    FAIL: state %d never visited\n", i); fail = 1; }
    printf("    audio: %ld sample-frames, peak |sample| = %d (%s), video frames %ld, format %s\n", audio_frames, peak,
           peak > 1000 && peak < 32000 ? "audible, no hard clip" : "CHECK", video_frames, bad_format ? "BAD" : "RGB565 320x240 ok");
    if (bad_format) fail = 1;
    /* one player, as on a PC with only a keyboard: the CPU takes a seat and the match plays to the end */
    solo = 1;
    core_boot();
    int started = -1, won = -1;
    for (cur_frame = 0; cur_frame < 20000 && won < 0; cur_frame++) {
        (void)frame_hash();
        if (started < 0 && state_of() == 1) started = cur_frame;
        if (state_of() == 4) won = cur_frame;
    }
    core_shutdown();
    solo = 0;
    int soloOk = started >= 140 && started < 150 && won > 0;
    printf("[5] one player vs CPU: %s (countdown at frame %d, match won at frame %d)\n", soloOk ? "PASS" : "FAIL", started, won);
    if (!soloOk) fail = 1;
    printf("RESULT: %s\n", fail ? "FAIL" : "PASS");
    return fail ? 1 : 0;
}
