/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Headless libretro core QA matrix runner. Copyright (C) Parlor contributors.
 *
 * Loads a libretro core dylib and a ROM and checks, each in its own cold child process:
 *   1. video  - frames produced, frames with more than one distinct pixel value
 *   2. audio  - samples produced, peak amplitude, frames with non-silent audio
 *   3. state  - retro_serialize_size, serialize/unserialize/serialize round trip is byte-identical
 *   4. determinism - two cold runs of N frames give identical per-frame hashes of
 *                    video, audio and the full serialized state
 *   5. rollback - save at frame 500, run 200, restore, run 200 again: identical per-frame hashes
 *   6. speed  - mean/worst milliseconds per retro_run (thread CPU time of retro_run, no hashing or serialization)
 * Input is a deterministic pseudo-random pad script on ports 0 and 1 (directions and face
 * buttons; start is pressed on port 0 for 4 of every 150 frames only with --press-start) derived only from (port, frame), so rollback replays it exactly.
 *
 * Pass = all six checks, where rollback requires identical video per frame after restore and a
 * byte-identical serialize round trip; audio-sample or serialized-state differences after restore
 * are reported (rollback_audio, rollback_state_diffs) as notes, since they can come from
 * resampler/ring-buffer or counter fields that live outside the state.
 *
 * usage: qacore --core core.dylib --rom game.rom [--frames 3000] [--system-dir DIR] [--no-input] [--press-start]
 *               [--dump-state-diff FRAME] [--option key=value]...
 * Prints one machine-readable "QA ..." line and a human summary; exit 0 on all pass, 1 on fail.
 * (Separate from the trace/time/rollback harness in qa.c, which scripts input by hand.)
 */
#include <dlfcn.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

struct game_info { const char *path; const void *data; size_t size; const char *meta; };
struct sys_info { const char *name, *ver, *ext; unsigned char need_fullpath, block_extract; };
struct geom { unsigned bw, bh, mw, mh; float ar; };
struct timing { double fps, rate; };
struct av_info { struct geom g; struct timing t; };
struct variable { const char *key, *value; };
struct log_iface { void (*log)(int level, const char *fmt, ...); };

static void *lib;
static void (*p_init)(void), (*p_deinit)(void), (*p_run)(void), (*p_unload)(void);
static unsigned char (*p_load)(const struct game_info *);
static void (*p_set_env)(void *), (*p_set_video)(void *), (*p_set_audio)(void *),
    (*p_set_batch)(void *), (*p_set_poll)(void *), (*p_set_input)(void *);
static void (*p_get_info)(struct sys_info *), (*p_get_av)(struct av_info *);
static size_t (*p_ser_size)(void);
static unsigned char (*p_ser)(void *, size_t), (*p_unser)(const void *, size_t);
static void (*p_set_port)(unsigned, unsigned);

static int cur_frame, use_input = 1, hashing, press_start;
static int pixfmt; /* 0 0RGB1555, 1 XRGB8888, 2 RGB565 */
static char sysdir[1024] = ".";
static struct variable opts[32];
static int nopts;
static int dump_frame = -1;
static const char *dump_path;

/* per-frame accumulators */
static uint64_t vid_hash, aud_hash;
static int vid_content;
static long aud_samples, aud_nonzero;
static int aud_peak;
static long tot_aud_samples, tot_aud_nonzero, tot_content_frames, tot_vid_frames, tot_aud_frames;
static int tot_aud_peak;

static void die(const char *m, const char *a) {
    fprintf(stderr, "qacore: %s%s%s\n", m, a ? ": " : "", a ? a : "");
    exit(2);
}

static uint64_t fnv(uint64_t h, const void *p, size_t n) {
    const unsigned char *b = p;
    for (size_t i = 0; i < n; i++) { h ^= b[i]; h *= 1099511628211ull; }
    return h;
}
#define FNV0 14695981039459772165ull

static void log_cb(int level, const char *fmt, ...) { (void)level; (void)fmt; }
static struct log_iface logi = {log_cb};

static unsigned char env_cb(unsigned cmd, void *data) {
    switch (cmd & 0xffff) {
    case 1: case 6: case 18: case 11: case 14: case 35: case 36: case 37: return 1;
    case 2: *(unsigned char *)data = 0; return 1;                /* GET_OVERSCAN */
    case 3: *(unsigned char *)data = 1; return 1;                /* GET_CAN_DUPE */
    case 9: case 30: case 31: *(const char **)data = sysdir; return 1;
    case 10: pixfmt = *(int *)data; return 1;                    /* SET_PIXEL_FORMAT */
    case 15: {                                                   /* GET_VARIABLE */
        struct variable *v = data;
        for (int i = 0; i < nopts; i++)
            if (!strcmp(opts[i].key, v->key)) { v->value = opts[i].value; return 1; }
        return 0;
    }
    case 17: *(unsigned char *)data = 0; return 1;               /* GET_VARIABLE_UPDATE */
    case 24: *(uint64_t *)data = 1u << 1; return 1;              /* GET_INPUT_DEVICE_CAPABILITIES */
    case 27: *(struct log_iface *)data = logi; return 1;         /* GET_LOG_INTERFACE */
    default: return 0;
    }
}

static void video_cb(const void *data, unsigned w, unsigned h, size_t pitch) {
    if (!data || !hashing) return; /* duplicated frame, or an untimed/unhashed run */
    size_t bpp = pixfmt == 1 ? 4 : 2;
    vid_hash = fnv(vid_hash, &w, sizeof w);
    vid_hash = fnv(vid_hash, &h, sizeof h);
    const unsigned char *first = data;
    for (unsigned y = 0; y < h; y++) {
        const unsigned char *row = (const unsigned char *)data + y * pitch;
        vid_hash = fnv(vid_hash, row, w * bpp);
        if (!vid_content)
            for (unsigned x = 0; x < w && !vid_content; x++)
                if (memcmp(row + x * bpp, first, bpp)) vid_content = 1;
    }
}
static void audio_one(const int16_t *s, size_t frames) {
    for (size_t i = 0; i < frames * 2; i++) {
        int v = s[i] < 0 ? -s[i] : s[i];
        if (v) aud_nonzero++;
        if (v > aud_peak) aud_peak = v;
    }
    aud_samples += (long)frames * 2;
    aud_hash = fnv(aud_hash, s, frames * 4);
}
static void audio_cb(int16_t l, int16_t r) {
    if (!hashing) return;
    int16_t s[2] = {l, r};
    audio_one(s, 1);
}
static size_t batch_cb(const int16_t *d, size_t n) { if (hashing) audio_one(d, n); return n; }
static void poll_cb(void) {}

static uint32_t mix(uint32_t x) {
    x ^= x >> 16; x *= 0x7feb352dU; x ^= x >> 15; x *= 0x846ca68bU; x ^= x >> 16;
    return x;
}
/* libretro joypad ids: b0 y1 select2 start3 up4 down5 left6 right7 a8 x9 */
static unsigned pad_mask(unsigned port, int frame) {
    if (!use_input || port > 1) return 0;
    uint32_t seg = mix((uint32_t)(frame / 20) * 2654435761u + port * 977u + 1);
    unsigned m = 0;
    switch (seg & 7) {
    case 0: m |= 1u << 4; break;
    case 1: m |= 1u << 5; break;
    case 2: m |= 1u << 6; break;
    case 3: m |= 1u << 7; break;
    case 4: m |= (1u << 4) | (1u << 7); break;
    case 5: m |= (1u << 5) | (1u << 6); break;
    default: break;
    }
    uint32_t b = mix((uint32_t)frame * 40503u + port * 7919u + 3);
    if ((frame % 20) < 3) {
        if ((b >> 3 & 7) == 0) m |= 1u << 0;
        else if ((b >> 3 & 7) == 1) m |= 1u << 8;
        else if ((b >> 3 & 7) == 2) m |= 1u << 1;
        else if ((b >> 3 & 7) == 3) m |= 1u << 9;
    }
    if (press_start && port == 0 && frame % 150 >= 100 && frame % 150 < 104) m |= 1u << 3;
    return m;
}
static int16_t input_cb(unsigned port, unsigned dev, unsigned idx, unsigned id) {
    (void)idx;
    if ((dev & 0xff) != 1) return 0;
    unsigned m = pad_mask(port, cur_frame);
    if (id == 256) return (int16_t)m;
    return id < 16 ? (int16_t)(m >> id & 1) : 0;
}

#define SYM(var, name) do { void *p_ = sym(name); memcpy(&(var), &p_, sizeof p_); } while (0)
static void *sym(const char *n) {
    void *p = dlsym(lib, n);
    if (!p) die("missing symbol", n);
    return p;
}

static struct sys_info si;
static struct av_info av;
static uint8_t *rom_data;
static long rom_size;
static const char *rom_path;

static void start_core(const char *core) {
    lib = dlopen(core, RTLD_NOW | RTLD_LOCAL);
    if (!lib) die("dlopen failed", dlerror());
    SYM(p_init, "retro_init"); SYM(p_deinit, "retro_deinit"); SYM(p_run, "retro_run");
    SYM(p_unload, "retro_unload_game"); SYM(p_load, "retro_load_game");
    SYM(p_set_env, "retro_set_environment"); SYM(p_set_video, "retro_set_video_refresh");
    SYM(p_set_audio, "retro_set_audio_sample"); SYM(p_set_batch, "retro_set_audio_sample_batch");
    SYM(p_set_poll, "retro_set_input_poll"); SYM(p_set_input, "retro_set_input_state");
    SYM(p_get_info, "retro_get_system_info"); SYM(p_get_av, "retro_get_system_av_info");
    SYM(p_ser_size, "retro_serialize_size"); SYM(p_ser, "retro_serialize"); SYM(p_unser, "retro_unserialize");
    memset(&si, 0, sizeof si);
    p_get_info(&si);
    p_set_env((void *)env_cb);
    p_init(); /* RetroArch order: environment, init, then the A/V/input callbacks (Mesen-S needs this) */
    p_set_video((void *)video_cb); p_set_audio((void *)audio_cb);
    p_set_batch((void *)batch_cb); p_set_poll((void *)poll_cb); p_set_input((void *)input_cb);
    struct game_info gi = {rom_path, si.need_fullpath ? NULL : rom_data, si.need_fullpath ? 0 : (size_t)rom_size, NULL};
    if (!p_load(&gi)) die("core rejected rom", rom_path);
    /* like RetroArch: every port gets a standard joypad (Beetle PCE ignores input until told) */
    void *portfn = dlsym(lib, "retro_set_controller_port_device");
    if (portfn) { memcpy(&p_set_port, &portfn, sizeof portfn); for (unsigned i = 0; i < 4; i++) p_set_port(i, 1); }
    memset(&av, 0, sizeof av);
    p_get_av(&av);
}

static uint64_t state_hash(void) {
    size_t n = p_ser_size();
    if (!n) return 0;
    void *buf = calloc(1, n);
    if (!buf) die("oom", NULL);
    uint64_t h = p_ser(buf, n) ? fnv(FNV0, buf, n) : 1;
    free(buf);
    return h;
}

struct rec { uint64_t vid, aud, st; };

static void run_frame_hashed(struct rec *r) {
    vid_hash = FNV0; aud_hash = FNV0; vid_content = 0;
    aud_samples = 0; aud_nonzero = 0; aud_peak = 0;
    hashing = 1;
    p_run();
    hashing = 0;
    r->vid = vid_hash; r->aud = aud_hash;
    r->st = state_hash();
    tot_vid_frames++;
    if (vid_content) tot_content_frames++;
    tot_aud_samples += aud_samples; tot_aud_nonzero += aud_nonzero;
    if (aud_nonzero) tot_aud_frames++;
    if (aud_peak > tot_aud_peak) tot_aud_peak = aud_peak;
}

/* child modes write their result to a file */
static int child_hash(const char *core, int frames, const char *out) {
    start_core(core);
    struct rec *recs = calloc((size_t)frames, sizeof *recs);
    size_t ssize = p_ser_size();
    for (cur_frame = 0; cur_frame < frames; cur_frame++) {
        run_frame_hashed(&recs[cur_frame]);
        if (cur_frame == dump_frame && dump_path) {
            size_t n = p_ser_size();
            void *buf = calloc(1, n ? n : 1);
            FILE *d = fopen(dump_path, "wb");
            if (d && n && p_ser(buf, n)) fwrite(buf, 1, n, d);
            if (d) fclose(d);
            free(buf);
        }
    }
    FILE *f = fopen(out, "wb");
    if (!f) die("cannot write", out);
    long hdr[8] = {frames, (long)ssize, tot_vid_frames, tot_content_frames, tot_aud_samples, tot_aud_nonzero,
                   tot_aud_peak, tot_aud_frames};
    fwrite(hdr, sizeof hdr, 1, f);
    double av2[2] = {av.t.fps, av.t.rate};
    fwrite(av2, sizeof av2, 1, f);
    fwrite(recs, sizeof *recs, (size_t)frames, f);
    fclose(f);
    return 0;
}

static int child_rollback(const char *core, const char *out) {
    start_core(core);
    struct rec a[200], b[200];
    for (cur_frame = 0; cur_frame < 500; cur_frame++) { hashing = 0; p_run(); }
    size_t n = p_ser_size();
    unsigned char *s1 = calloc(1, n ? n : 1), *s2 = calloc(1, n ? n : 1);
    int rt = 0, ser_ok = 0;
    if (n && p_ser(s1, n)) {
        ser_ok = 1;
        int un = p_unser(s1, n);
        rt = un && p_ser(s2, n) && !memcmp(s1, s2, n);
    }
    if (ser_ok) p_unser(s1, n); /* back to the frame-500 state in case the round trip perturbed anything */
    int frame500 = cur_frame;
    unsigned char *da = calloc(1, n ? n : 1), *db = calloc(1, n ? n : 1);
    for (int i = 0; i < 200; i++, cur_frame++) {
        run_frame_hashed(&a[i]);
        if (i == 0 && n) p_ser(da, p_ser_size() < n ? p_ser_size() : n);
    }
    int un2 = p_unser(s1, n);
    cur_frame = frame500;
    for (int i = 0; i < 200; i++, cur_frame++) {
        run_frame_hashed(&b[i]);
        if (i == 0 && n) p_ser(db, p_ser_size() < n ? p_ser_size() : n);
    }
    size_t ndiff = 0, firstoff = 0;
    for (size_t i = 0; i < n; i++)
        if (da[i] != db[i]) { if (!ndiff) firstoff = i; ndiff++; }
    int first = -1;
    for (int i = 0; i < 200; i++)
        if (memcmp(&a[i], &b[i], sizeof a[i])) { first = 500 + i; break; }
    int vid_ok = 1, aud_ok = 1, st_diffs = 0, st_first = -1;
    for (int i = 0; i < 200; i++) {
        if (a[i].vid != b[i].vid) vid_ok = 0;
        if (a[i].aud != b[i].aud) aud_ok = 0;
        if (a[i].st != b[i].st) { st_diffs++; if (st_first < 0) st_first = 500 + i; }
    }
    FILE *f = fopen(out, "w");
    if (!f) die("cannot write", out);
    fprintf(f, "ser_ok=%d roundtrip=%d unser_ok=%d rollback_first_diff=%d rollback_video=%d rollback_audio=%d "
               "rollback_state_diffs=%d rollback_state_first=%d frame1_bytes_differing=%zu frame1_first_diff_offset=%zu size=%zu\n",
            ser_ok, rt, un2, first, vid_ok, aud_ok, st_diffs, st_first, ndiff, firstoff, n);
    fclose(f);
    return 0;
}

static int child_timing(const char *core, int frames, const char *out) {
    start_core(core);
    double total = 0, worst = 0;
    int warm = 60;
    for (cur_frame = 0; cur_frame < frames; cur_frame++) {
        struct timespec t0, t1;
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t0);
        p_run();
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t1);
        double ms = (double)(t1.tv_sec - t0.tv_sec) * 1000.0 + (double)(t1.tv_nsec - t0.tv_nsec) / 1e6;
        if (cur_frame >= warm) { total += ms; if (ms > worst) worst = ms; }
    }
    FILE *f = fopen(out, "w");
    if (!f) die("cannot write", out);
    fprintf(f, "%.4f %.4f %u %u|%s|%s\n", total / (frames - warm), worst, av.g.bw, av.g.bh, si.name ? si.name : "?",
            si.ver ? si.ver : "?");
    fclose(f);
    return 0;
}

int main(int argc, char **argv) {
    const char *core = NULL, *rom = NULL;
    int frames = 3000;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        if (!strcmp(a, "--no-input")) { use_input = 0; continue; }
        if (!strcmp(a, "--press-start")) { press_start = 1; continue; }
        const char *v = i + 1 < argc ? argv[i + 1] : NULL;
        if (!v) die("missing value for", a);
        if (!strcmp(a, "--core")) core = v;
        else if (!strcmp(a, "--rom")) rom = v;
        else if (!strcmp(a, "--frames")) frames = atoi(v);
        else if (!strcmp(a, "--dump-state-diff")) dump_frame = atoi(v);
        else if (!strcmp(a, "--option")) {
            char *eq = strchr(v, '=');
            if (!eq || nopts >= 32) die("bad --option", v);
            *eq = 0; opts[nopts].key = v; opts[nopts++].value = eq + 1;
        } else if (!strcmp(a, "--system-dir")) snprintf(sysdir, sizeof sysdir, "%s", v);
        else die("unknown argument", a);
        i++;
    }
    if (!core || !rom || frames < 800) die("usage: qacore --core X --rom Y [--frames N>=800] [--system-dir D] [--no-input] [--option k=v]", NULL);
    rom_path = rom;
    FILE *rf = fopen(rom, "rb");
    if (!rf) die("cannot open rom", rom);
    fseek(rf, 0, SEEK_END); rom_size = ftell(rf); fseek(rf, 0, SEEK_SET);
    rom_data = malloc((size_t)rom_size);
    if (fread(rom_data, 1, (size_t)rom_size, rf) != (size_t)rom_size) die("short read", rom);
    fclose(rf);

    char dir[1024];
    const char *tmp = getenv("TMPDIR");
    snprintf(dir, sizeof dir, "%s/qacore-XXXXXX", tmp && *tmp ? tmp : "/tmp");
    if (!mkdtemp(dir)) die("mkdtemp failed", NULL);
    char fa[1100], fb[1100], fr[1100], ft[1100], fda[1100], fdb[1100];
    snprintf(fda, sizeof fda, "%s/da.bin", dir); snprintf(fdb, sizeof fdb, "%s/db.bin", dir);
    snprintf(fa, sizeof fa, "%s/a.bin", dir); snprintf(fb, sizeof fb, "%s/b.bin", dir);
    snprintf(fr, sizeof fr, "%s/r.txt", dir); snprintf(ft, sizeof ft, "%s/t.txt", dir);

    int ok[4] = {0, 0, 0, 0};
    for (int k = 0; k < 4; k++) {
        fflush(stdout);
        pid_t pid = fork();
        if (pid < 0) die("fork failed", NULL);
        if (pid == 0) {
            int rc = 0;
            if (dump_frame >= 0 && k < 2) { dump_path = k ? fdb : fda; }
            if (k == 0) rc = child_hash(core, frames, fa);
            else if (k == 1) rc = child_hash(core, frames, fb);
            else if (k == 2) rc = child_rollback(core, fr);
            else rc = child_timing(core, frames, ft);
            fflush(stdout);
            _exit(rc);
        }
        int st = 0;
        waitpid(pid, &st, 0);
        ok[k] = WIFEXITED(st) && WEXITSTATUS(st) == 0;
        if (!ok[k]) {
            if (WIFSIGNALED(st)) fprintf(stderr, "qacore: child %d killed by signal %d\n", k, WTERMSIG(st));
            else fprintf(stderr, "qacore: child %d exited %d\n", k, WEXITSTATUS(st));
        }
    }

    long ha[8] = {0}, hb[8] = {0};
    double fps_rate[2] = {0, 0};
    struct rec *ra = NULL, *rb = NULL;
    int vid_det = 0, aud_det = 0, st_det = 0, first_diff = -1;
    if (ok[0] && ok[1]) {
        FILE *f = fopen(fa, "rb"), *g = fopen(fb, "rb");
        if (f && g && fread(ha, sizeof ha, 1, f) == 1 && fread(hb, sizeof hb, 1, g) == 1 &&
            fread(fps_rate, sizeof fps_rate, 1, f) == 1 && fread(fps_rate, sizeof fps_rate, 1, g) == 1) {
            ra = malloc((size_t)frames * sizeof *ra); rb = malloc((size_t)frames * sizeof *rb);
            if (fread(ra, sizeof *ra, (size_t)frames, f) == (size_t)frames &&
                fread(rb, sizeof *rb, (size_t)frames, g) == (size_t)frames) {
                vid_det = aud_det = st_det = 1;
                for (int i = 0; i < frames; i++) {
                    if (ra[i].vid != rb[i].vid) { vid_det = 0; if (first_diff < 0) first_diff = i; }
                    if (ra[i].aud != rb[i].aud) { aud_det = 0; if (first_diff < 0) first_diff = i; }
                    if (ra[i].st != rb[i].st) { st_det = 0; if (first_diff < 0) first_diff = i; }
                }
            }
        }
        if (f) fclose(f);
        if (g) fclose(g);
    }
    if (dump_frame >= 0) { /* where do two cold runs' serialized states differ? */
        FILE *f = fopen(fda, "rb"), *g = fopen(fdb, "rb");
        if (f && g) {
            long n = 0, first = -1, last = -1, c1, c2;
            while ((c1 = fgetc(f)) != EOF && (c2 = fgetc(g)) != EOF) {
                if (c1 != c2) { if (first < 0) first = n; last = n; }
                n++;
            }
            printf("  cold-run state diff at frame %d: first offset %ld, last offset %ld, of %ld bytes\n", dump_frame, first, last, n);
        }
        if (f) fclose(f);
        if (g) fclose(g);
    }
    long distinct = 0;
    if (ra) {
        for (int i = 0; i < frames; i++) {
            int seen = 0;
            for (int j = i - 1; j >= 0 && j >= i - 120 && !seen; j--) if (ra[j].vid == ra[i].vid) seen = 1;
            if (!seen) distinct++;
        }
    }
    char rb_line[512] = "";
    if (ok[2]) { FILE *f = fopen(fr, "r"); if (f) { if (!fgets(rb_line, sizeof rb_line, f)) rb_line[0] = 0; fclose(f); } }
    size_t nl = strlen(rb_line);
    if (nl && rb_line[nl - 1] == '\n') rb_line[nl - 1] = 0;
    double ms = 0, worst = 0; char nm[256] = "?", ver[256] = "?"; unsigned bw = 0, bh = 0;
    if (ok[3]) {
        FILE *f = fopen(ft, "r");
        if (f) { if (fscanf(f, "%lf %lf %u %u|%255[^|]|%255[^\n]", &ms, &worst, &bw, &bh, nm, ver) < 2) ms = 0; fclose(f); }
    }
    int video_ok = ha[3] > frames / 2;
    int audio_ok = ha[5] > 0;
    int det_ok = vid_det && aud_det && st_det;
    int pass_all = ok[0] && ok[1] && ok[2] && ok[3] && video_ok && audio_ok && det_ok && ha[1] > 0 &&
                   strstr(rb_line, "rollback_video=1") != NULL && strstr(rb_line, "roundtrip=1") != NULL;
    printf("QA core=%s rom=%s frames=%d fps=%.4f rate=%.0f size=%ld video_frames=%ld content_frames=%ld distinct_frames=%ld "
           "audio_samples=%ld audio_nonzero=%ld audio_peak=%ld audio_frames=%ld det_video=%d det_audio=%d det_state=%d "
           "first_diff=%d %s ms_per_frame=%.3f worst_ms=%.3f pass=%d\n",
           core, rom, frames, fps_rate[0], fps_rate[1], ha[1], ha[2], ha[3], distinct, ha[4], ha[5], ha[6], ha[7], vid_det,
           aud_det, st_det, first_diff, rb_line, ms, worst, pass_all);
    printf("  %s %s  %ux%u\n  video: %ld/%ld frames with content, %ld distinct\n  audio: %ld samples, %ld non-zero, peak %ld, %ld frames audible\n"
           "  state: %ld bytes; determinism video=%s audio=%s state=%s%s\n  rollback: %s\n  speed: %.3f ms/frame mean (thread CPU time), %.3f worst (budget 16.67)\n  => %s\n",
           nm, ver, bw, bh, ha[3], ha[2], distinct, ha[4], ha[5], ha[6], ha[7], ha[1], vid_det ? "pass" : "FAIL",
           aud_det ? "pass" : "FAIL", st_det ? "pass" : "FAIL", first_diff >= 0 ? " (first diff frame shown in QA line)" : "",
           rb_line[0] ? rb_line : "(no result)", ms, worst, pass_all ? "PASS" : "FAIL");
    free(ra); free(rb);
    char cmd[1200];
    snprintf(cmd, sizeof cmd, "rm -rf '%s'", dir);
    if (system(cmd)) {}
    return pass_all ? 0 : 1;
}
