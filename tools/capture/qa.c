/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Headless libretro QA harness. Copyright (C) Parlor contributors.
 *
 * Loads a core dylib and a ROM, drives scripted input on up to four ports and checks the
 * things a netplay/rollback-capable core must get right:
 *   trace     run N frames; per-frame hashes of video, audio and the serialized state
 *             (written to --trace FILE); summary of video/audio liveness and state size.
 *             Run it twice in two cold processes and cmp the trace files for determinism.
 *   time      run N frames with no hashing and report ms per retro_run (wall clock).
 *   rollback  run to frame --at, serialize, run --span frames recording hashes, restore the
 *             state, rerun the same span and compare hashes; also checks that
 *             serialize(unserialize(S)) == S.
 *
 * usage: qa --core core.dylib --rom game.rom --mode trace|time|rollback
 *           [--frames 3000] [--trace file] [--at 500] [--span 200]
 *           [--p1 "120:start:5,300:right+a:20"] [--p2 ...] [--p3 ...] [--p4 ...]
 *           [--option key=value]... [--system-dir dir]
 * Script entries are the same as tools/capture (frame:button[+button]:duration).
 * Output: one "RESULT key=value ..." line, exit status 0 on PASS and 1 on FAIL.
 */
#include <dlfcn.h>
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
struct variable { const char *key, *value; };
struct log_iface { void *log; };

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
static size_t (*p_ser_size)(void);
static unsigned char (*p_ser)(void *, size_t), (*p_unser)(const void *, size_t);

static int cur_frame, fast;
static int pixfmt;
static struct variable opts[32];
static int nopts;
static char sysdir[1024] = ".";
static struct variable opts[32];
static int nopts;

/* per-frame observations, reset before each retro_run */
static uint64_t vhash, ahash;
static int got_video;
static uint64_t asamples, anz;
static int apeak;
static double asumsq;
static int frame_audio;
static uint64_t frames_with_video, frames_dup;
static unsigned maxcolors, vw, vh;
static uint64_t nonblank_frames;
static uint64_t last_vhash;

static void die(const char *m, const char *a) {
    fprintf(stderr, "qa: %s%s%s\n", m, a ? ": " : "", a ? a : "");
    exit(2);
}
static uint64_t fnv(uint64_t h, const void *d, size_t n) {
    const uint8_t *p = d;
    for (size_t i = 0; i < n; i++) { h ^= p[i]; h *= 1099511628211ULL; }
    return h;
}
#define FNV0 14695981039346656037ULL

static void log_cb(int level, const char *fmt, ...) { (void)level; (void)fmt; }
static struct log_iface logif = { (void *)log_cb };

static unsigned char env_cb(unsigned cmd, void *data) {
    switch (cmd & 0xffff) {
    case 3: *(unsigned char *)data = 1; return 1;               /* GET_CAN_DUPE */
    case 9: case 31: *(const char **)data = sysdir; return 1;   /* system / save dir */
    case 10: pixfmt = *(int *)data; return 1;                   /* SET_PIXEL_FORMAT */
    case 11: case 18: case 35: case 36: return 1;               /* descriptors, no-game, ctrl info, maps */
    case 15: {                                                  /* GET_VARIABLE */
        struct variable *v = data;
        for (int i = 0; i < nopts; i++)
            if (!strcmp(opts[i].key, v->key)) { v->value = opts[i].value; return 1; }
        return 0;
    }
    case 27: memcpy(data, &logif, sizeof logif); return 1;      /* GET_LOG_INTERFACE */
    default: return 0;
    }
}

static void video_cb(const void *data, unsigned w, unsigned h, size_t pitch) {
    if (!data) { frames_dup++; return; }
    got_video = 1;
    if (fast) return;
    size_t bpp = pixfmt == 1 ? 4 : 2, row = (size_t)w * bpp;
    uint64_t hh = FNV0;
    uint32_t first = 0, diff = 0;
    memcpy(&first, data, bpp);
    for (unsigned y = 0; y < h; y++) {
        const uint8_t *r = (const uint8_t *)data + y * pitch;
        hh = fnv(hh, r, row);
        for (unsigned x = 0; x < w; x++) { uint32_t p = 0; memcpy(&p, r + x * bpp, bpp); if (p != first) diff++; }
    }
    vhash = hh; vw = w; vh = h;
    if (diff * 100 > (uint64_t)w * h) nonblank_frames++;
    if (cur_frame % 97 == 0) {                 /* distinct colours, sampled */
        uint32_t seen[64]; unsigned n = 0;
        for (unsigned y = 0; y < h && n < 64; y += 2)
            for (unsigned x = 0; x < w && n < 64; x += 2) {
                uint32_t p = 0; memcpy(&p, (const uint8_t *)data + y * pitch + x * bpp, bpp);
                unsigned i; for (i = 0; i < n; i++) if (seen[i] == p) break;
                if (i == n) seen[n++] = p;
            }
        if (n > maxcolors) maxcolors = n;
    }
}
static void audio_feed(const int16_t *d, size_t n) {
    if (fast) return;
    ahash = fnv(ahash, d, n * sizeof(int16_t));
    int nz = 0;
    for (size_t i = 0; i < n; i++) {
        int v = d[i] < 0 ? -d[i] : d[i];
        if (v > apeak) apeak = v;
        if (v) nz = 1;
        asumsq += (double)d[i] * d[i];
    }
    asamples += n;
    if (nz) frame_audio = 1;
}
static void audio_cb(int16_t l, int16_t r) { int16_t b[2] = {l, r}; audio_feed(b, 2); }
static size_t batch_cb(const int16_t *d, size_t n) { audio_feed(d, n * 2); return n; }
static void poll_cb(void) {}
static int16_t input_cb(unsigned port, unsigned dev, unsigned idx, unsigned id) {
    (void)idx;
    if (port > 3 || (dev & 0xff) != 1) return 0;
    unsigned m = 0;
    for (int i = 0; i < nev[port]; i++)
        if (cur_frame >= evs[port][i].start && cur_frame < evs[port][i].end) m |= evs[port][i].mask;
    if (id == 256) return (int16_t)m;
    return (int16_t)((m >> id) & 1);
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
        int f, dur = 1; char b[128];
        int n = sscanf(tok, "%d:%127[^:]:%d", &f, b, &dur);
        if (n < 2 || nev[port] >= MAXEV) die("bad script entry", tok);
        unsigned mask = 0; const char *p = b;
        while (*p) {
            const char *e = strchr(p, '+'); size_t len = e ? (size_t)(e - p) : strlen(p);
            int id = btn_id(p, len); if (id < 0) die("unknown button", b);
            mask |= 1u << id; p += len + (e ? 1 : 0);
        }
        evs[port][nev[port]++] = (struct ev){f, f + dur, mask};
    }
    free(buf);
}

#define SYM(var, name) do { void *p_ = dlsym(lib, name); if (!p_) die("missing symbol", name); memcpy(&(var), &p_, sizeof p_); } while (0)

static double now_ms(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000.0 + t.tv_nsec / 1e6;
}

static uint8_t *sbuf; static size_t scap, ssize;
static uint64_t state_hash(void) {
    size_t n = p_ser_size();
    if (n > scap) { sbuf = realloc(sbuf, n); scap = n; }
    memset(sbuf, 0, n);
    if (!p_ser(sbuf, n)) return 0;
    ssize = n;
    return fnv(FNV0, sbuf, n);
}
static void run_frame(void) {
    vhash = last_vhash; ahash = FNV0; got_video = 0; frame_audio = 0;
    p_run();
    if (frame_audio) anz++;
    if (got_video) frames_with_video++;
    last_vhash = vhash;
}

int main(int argc, char **argv) {
    const char *core = NULL, *rom = NULL, *mode = "trace", *trace = NULL;
    int frames = 3000, at = 500, span = 200, dump_at = -1;
    const char *dump_file = NULL;
    for (int i = 1; i < argc; i += 2) {
        const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : NULL;
        if (!v) die("missing value for", a);
        if (!strcmp(a, "--core")) core = v;
        else if (!strcmp(a, "--rom")) rom = v;
        else if (!strcmp(a, "--mode")) mode = v;
        else if (!strcmp(a, "--trace")) trace = v;
        else if (!strcmp(a, "--frames")) frames = atoi(v);
        else if (!strcmp(a, "--at")) at = atoi(v);
        else if (!strcmp(a, "--span")) span = atoi(v);
        else if (!strcmp(a, "--dump-at")) dump_at = atoi(v);
        else if (!strcmp(a, "--dump-file")) dump_file = v;
        else if (!strcmp(a, "--option")) {
            char *eq = strchr(v, '=');
            if (!eq || nopts >= 32) die("bad --option", v);
            *eq = 0; opts[nopts].key = v; opts[nopts++].value = eq + 1;
        } else if (!strcmp(a, "--system-dir")) snprintf(sysdir, sizeof sysdir, "%s", v);
        else if (!strncmp(a, "--p", 3) && a[3] >= '1' && a[3] <= '4' && !a[4]) parse_script(a[3] - '1', v);
        else if (!strcmp(a, "--option")) {
            char *eq = strchr(v, '='); if (!eq || nopts >= 32) die("bad --option", v);
            *eq = 0; opts[nopts].key = v; opts[nopts++].value = eq + 1;
        } else die("unknown argument", a);
    }
    if (!core || !rom) die("usage: qa --core X --rom Y --mode trace|time|rollback [options]", NULL);
    lib = dlopen(core, RTLD_NOW | RTLD_LOCAL);
    if (!lib) die("dlopen failed", dlerror());
    SYM(p_init, "retro_init"); SYM(p_deinit, "retro_deinit"); SYM(p_run, "retro_run");
    SYM(p_unload, "retro_unload_game"); SYM(p_load, "retro_load_game");
    SYM(p_set_env, "retro_set_environment"); SYM(p_set_video, "retro_set_video_refresh");
    SYM(p_set_audio, "retro_set_audio_sample"); SYM(p_set_batch, "retro_set_audio_sample_batch");
    SYM(p_set_poll, "retro_set_input_poll"); SYM(p_set_input, "retro_set_input_state");
    SYM(p_get_info, "retro_get_system_info"); SYM(p_get_av, "retro_get_system_av_info");
    SYM(p_ser_size, "retro_serialize_size"); SYM(p_ser, "retro_serialize"); SYM(p_unser, "retro_unserialize");

    struct sys_info si; memset(&si, 0, sizeof si); p_get_info(&si);
    FILE *f = fopen(rom, "rb"); if (!f) die("cannot open rom", rom);
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    uint8_t *data = malloc((size_t)sz);
    if (fread(data, 1, (size_t)sz, f) != (size_t)sz) die("short read", rom);
    fclose(f);
    p_set_env((void *)env_cb); p_set_video((void *)video_cb); p_set_audio((void *)audio_cb);
    p_set_batch((void *)batch_cb); p_set_poll((void *)poll_cb); p_set_input((void *)input_cb);
    p_init();
    struct game_info gi = {rom, si.need_fullpath ? NULL : data, si.need_fullpath ? 0 : (size_t)sz, NULL};
    if (!p_load(&gi)) { printf("RESULT status=FAIL reason=load\n"); return 1; }
    struct av_info av; memset(&av, 0, sizeof av); p_get_av(&av);
    size_t ser0 = p_ser_size();
    int pass = 1;

    if (!strcmp(mode, "time")) {
        fast = 1;
        double t0 = now_ms(), worst = 0;
        for (cur_frame = 0; cur_frame < frames; cur_frame++) {
            double a = now_ms(); p_run(); double d = now_ms() - a;
            if (d > worst) worst = d;
        }
        double tot = now_ms() - t0;
        printf("RESULT mode=time core=\"%s %s\" frames=%d ms_per_frame=%.4f worst_ms=%.3f fps=%.2f\n",
               si.name, si.ver, frames, tot / frames, worst, av.t.fps);
    } else if (!strcmp(mode, "trace")) {
        FILE *tf = trace ? fopen(trace, "w") : NULL;
        for (cur_frame = 0; cur_frame < frames; cur_frame++) {
            run_frame();
            uint64_t sh = state_hash();
            if (cur_frame == dump_at && dump_file) { FILE *df = fopen(dump_file, "wb"); if (df) { fwrite(sbuf, 1, ssize, df); fclose(df); } }
            if (tf) fprintf(tf, "%d %016llx %016llx %016llx\n", cur_frame, (unsigned long long)vhash,
                            (unsigned long long)ahash, (unsigned long long)sh);
        }
        if (tf) fclose(tf);
        double rms = asamples ? __builtin_sqrt(asumsq / (double)asamples) : 0;
        int video_ok = maxcolors >= 2 && nonblank_frames > 0;
        int audio_ok = apeak > 0 && anz > 0;
        printf("RESULT mode=trace core=\"%s %s\" frames=%d video=%ux%u fps=%.3f rate=%.0f maxcolors=%u nonblank_frames=%llu "
               "video_ok=%s audio_peak=%d audio_rms=%.1f audio_active_frames=%llu audio_ok=%s ser_init=%zu ser_final=%zu\n",
               si.name, si.ver, frames, vw, vh, av.t.fps, av.t.rate, maxcolors, (unsigned long long)nonblank_frames,
               video_ok ? "PASS" : "FAIL", apeak, rms, (unsigned long long)anz, audio_ok ? "PASS" : "FAIL", ser0, ssize);
        pass = video_ok;
    } else if (!strcmp(mode, "rollback")) {
        uint64_t *A = calloc((size_t)span * 3, sizeof(uint64_t));
        for (cur_frame = 0; cur_frame < at; cur_frame++) run_frame();
        size_t n = p_ser_size();
        uint8_t *s1 = malloc(n), *s2 = malloc(n), *stA = malloc(n * (size_t)span);
        memset(s1, 0, n); memset(s2, 0, n);
        int ok1 = p_ser(s1, n);
        for (int k = 0; k < span; k++, cur_frame++) {
            run_frame(); uint64_t sh = state_hash();
            A[k * 3] = vhash; A[k * 3 + 1] = ahash; A[k * 3 + 2] = sh;
            memcpy(stA + (size_t)k * n, sbuf, n < ssize ? n : ssize);
        }
        int ok2 = p_unser(s1, n);
        p_ser(s2, n);
        size_t rtdiff = 0, rtfirst = 0;
        for (size_t i = 0; i < n; i++) if (s1[i] != s2[i]) { if (!rtdiff) rtfirst = i; rtdiff++; }
        int nv = 0, na = 0, ns = 0, first_va = -1, first_s = -1;
        size_t sdiff = 0, sfirst = 0;
        for (int k = 0; k < span; k++) {
            cur_frame = at + k;
            run_frame(); uint64_t sh = state_hash();
            int bv = A[k * 3] != vhash, ba = A[k * 3 + 1] != ahash, bs = A[k * 3 + 2] != sh;
            nv += bv; na += ba; ns += bs;
            if ((bv || ba) && first_va < 0) first_va = at + k;
            if (bs && first_s < 0) {
                first_s = at + k;
                for (size_t i = 0; i < n && i < ssize; i++) if (stA[(size_t)k * n + i] != sbuf[i]) { if (!sdiff) sfirst = i; sdiff++; }
            }
        }
        int va_ok = ok1 && ok2 && nv == 0 && na == 0;
        pass = va_ok;
        printf("RESULT mode=rollback core=\"%s %s\" at=%d span=%d serialize=%s unserialize=%s ser_size=%zu "
               "replay_video_audio=%s video_frames_differ=%d audio_frames_differ=%d first_va_mismatch=%d "
               "replay_state_bytes=%s state_frames_differ=%d first_state_mismatch=%d state_bytes_differ=%zu first_state_byte=%zu "
               "roundtrip_bytes=%s roundtrip_bytes_differ=%zu roundtrip_first_byte=%zu\n",
               si.name, si.ver, at, span, ok1 ? "ok" : "FAIL", ok2 ? "ok" : "FAIL", n,
               va_ok ? "PASS" : "FAIL", nv, na, first_va, ns ? "FAIL" : "PASS", ns, first_s, sdiff, sfirst,
               rtdiff ? "FAIL" : "PASS", rtdiff, rtfirst);
    } else die("unknown mode", mode);
    p_unload(); p_deinit();
    return pass ? 0 : 1;
}
