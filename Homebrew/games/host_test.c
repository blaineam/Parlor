// SPDX-License-Identifier: AGPL-3.0-or-later
// Host-side preview: cc -O2 -o /tmp/pgtest host_test.c <game>.c synth.c && /tmp/pgtest <w> <h> <outprefix>
// Writes PPM frames of the title, play, later and game-over screens, plus a WAV of the music loop.
#include "pg.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static uint16_t fb[512 * 288];
static int W, H;
static void ppm(const char *prefix, const char *name) {
    char path[512]; snprintf(path, sizeof path, "%s_%s.ppm", prefix, name);
    FILE *f = fopen(path, "wb"); fprintf(f, "P6\n%d %d\n255\n", W, H);
    for (int i = 0; i < W * H; i++) { unsigned c = fb[i]; unsigned char px[3] = { (c & 31) << 3, ((c >> 5) & 31) << 3, ((c >> 10) & 31) << 3 }; fwrite(px, 1, 3, f); }
    fclose(f);
}
#ifdef PG_TOP
static void top(const char *prefix, const char *name) { static uint16_t keep[512 * 288]; memcpy(keep, fb, sizeof fb); pg_draw_top(fb, W); char n2[64]; snprintf(n2, sizeof n2, "top_%s", name); ppm(prefix, n2); memcpy(fb, keep, sizeof fb); }
#else
static void top(const char *a, const char *b) { (void)a; (void)b; }
#endif
static unsigned held_prev;
static void tick(unsigned held, int tx, int ty, int td) { PgIn in = { held & ~held_prev, held, tx, ty, td }; held_prev = held; pg_update(&in); }
int main(int argc, char **argv) {
    W = argc > 1 ? atoi(argv[1]) : 320; H = argc > 2 ? atoi(argv[2]) : 240;
    const char *prefix = argc > 3 ? argv[3] : "/tmp/pg";
    pg_init(W, H);
    pg_draw(fb, W); ppm(prefix, "title"); top(prefix, "title");
    tick(PG_START, 0, 0, 0); tick(0, 0, 0, 0);
    for (int i = 0; i < 400; i++) {
        unsigned p = 0; int tx = 0, ty = 0, td = 0;
        if (i % 37 < 2) p = (i / 37) & 1 ? PG_UP | PG_LEFT : PG_DOWN | PG_RIGHT | PG_A;
        if ((i / 20) & 1) { td = 1; tx = (i * 7) % W; ty = (i * 5) % H; }
        tick(p, tx, ty, td);
    }
    pg_draw(fb, W); ppm(prefix, "play"); top(prefix, "play");
    for (int i = 0; i < 1200; i++) tick(0, 0, 0, 0);
    pg_draw(fb, W); ppm(prefix, "later");
    for (int i = 0; i < 4000; i++) tick(0, 0, 0, 0);
    pg_draw(fb, W); ppm(prefix, "over");
    static PgSynth s; static int16_t buf[44100 * 20]; pg_synth_reset(&s, 22050);
    int n = pg_synth_loop_samples(&s); pg_synth_mix(&s, buf, n, 1);
    int mx = 0; for (int i = 0; i < n; i++) { int v = buf[i] < 0 ? -buf[i] : buf[i]; if (v > mx) mx = v; }
    char path[512]; snprintf(path, sizeof path, "%s_music.wav", prefix);
    FILE *f = fopen(path, "wb"); unsigned dl = n * 2, rate = 22050, br = rate * 2; short one = 1, bps = 16, ba = 2, fmt = 1;
    fwrite("RIFF", 1, 4, f); unsigned rl = 36 + dl; fwrite(&rl, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); unsigned fl = 16; fwrite(&fl, 4, 1, f);
    fwrite(&fmt, 2, 1, f); fwrite(&one, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&br, 4, 1, f); fwrite(&ba, 2, 1, f); fwrite(&bps, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&dl, 4, 1, f); fwrite(buf, 2, n, f); fclose(f);
    printf("music loop %d samples, peak %d\n", n, mx);
    return 0;
}
