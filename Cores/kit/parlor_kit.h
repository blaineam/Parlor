/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Parlor Arcade kit: shared primitives for the small original Parlor games
 * (integer-only maths, software rasteriser, 5x7 font, chip-style synth, particles).
 * Copyright (C) Parlor contributors. Original work; extracted from the Bumper Bash core.
 *
 * Contract used by tools and tests: int32 #0 of the state = magic, #1 = game state.
 * The state struct must begin with `Kit k;`, contain only 32-bit integers and no padding.
 */
#ifndef PARLOR_KIT_H
#define PARLOR_KIT_H

#include <stdint.h>
#include <string.h>

#include "libretro_min.h"

#ifndef RETRO_API
#define RETRO_API __attribute__((visibility("default")))
#endif
#define K static __attribute__((unused))

#define SCR_W 320
#define SCR_H 240
#define NPART 96
#define NVOICE 6
#define AUDIO_SPF 735 /* 44100 / 60 */
#define STEP_SAMPLES 4725 /* one 16th note at 140 BPM */

#define PAD(id) (1 << (id))
#define M_UP PAD(RETRO_DEVICE_ID_JOYPAD_UP)
#define M_DOWN PAD(RETRO_DEVICE_ID_JOYPAD_DOWN)
#define M_LEFT PAD(RETRO_DEVICE_ID_JOYPAD_LEFT)
#define M_RIGHT PAD(RETRO_DEVICE_ID_JOYPAD_RIGHT)
#define M_START PAD(RETRO_DEVICE_ID_JOYPAD_START)
#define M_SELECT PAD(RETRO_DEVICE_ID_JOYPAD_SELECT)
#define M_ACT (PAD(0) | PAD(1) | PAD(8) | PAD(9) | PAD(10) | PAD(11))

typedef struct { int32_t life, kind, x, y, vx, vy, col, size; } Part;
typedef struct {
    int32_t active, type, inc, slide, vol, decay;
    uint32_t phase, duty, lfsr;
} Voice;

typedef struct {
    int32_t magic, state, timer, frame;
    uint32_t rng;
    int32_t shk, shx, shy;
    int32_t jingle, jingleT;
    int32_t musVol, mStep, mSamp, leadAmp, bassAmp, kickAmp, hatAmp, snrAmp, tense;
    uint32_t leadPhase, leadInc, bassPhase, bassInc, kickPhase, noiseLfsr;
    Part part[NPART];
    Voice voice[NVOICE];
} Kit;

static uint16_t fb[SCR_W * SCR_H];

/* ---- integer helpers ---- */
K uint32_t isqrt64(uint64_t n) {
    uint64_t r = 0, b = (uint64_t)1 << 62;
    while (b > n) b >>= 2;
    while (b) {
        if (n >= r + b) {
            n -= r + b;
            r = (r >> 1) + b;
        } else {
            r >>= 1;
        }
        b >>= 2;
    }
    return (uint32_t)r;
}

K int iabs(int v) { return v < 0 ? -v : v; }
K int imin(int a, int b) { return a < b ? a : b; }
K int imax(int a, int b) { return a > b ? a : b; }
K int iclamp(int v, int lo, int hi) { return v < lo ? lo : (v > hi ? hi : v); }
K int isign(int v) { return v > 0 ? 1 : (v < 0 ? -1 : 0); }
/* triangle wave 0..period/2 */
K int tri(int t, int period) {
    int h = period / 2;
    t %= period;
    if (t < 0) t += period;
    return t < h ? t : period - t;
}

K uint32_t krnd(Kit *k) {
    uint32_t x = k->rng;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    k->rng = x;
    return x;
}
K int krndr(Kit *k, int n) { return (int)(krnd(k) % (uint32_t)n); }

/* 16-direction unit vectors, 8.8 fixed point */
static const int dir_cos[16] = {256, 237, 181, 98, 0, -98, -181, -237, -256, -237, -181, -98, 0, 98, 181, 237};
K int dcos(int k) { return dir_cos[k & 15]; }
K int dsin(int k) { return dir_cos[(k + 12) & 15]; }

#define RGB(r, g, b) ((uint16_t)((((r) >> 3) << 11) | (((g) >> 2) << 5) | ((b) >> 3)))
K uint16_t mix565(uint16_t a, uint16_t b, int t) { /* t 0..32 */
    uint32_t A = ((uint32_t)a | ((uint32_t)a << 16)) & 0x07E0F81Fu;
    uint32_t B = ((uint32_t)b | ((uint32_t)b << 16)) & 0x07E0F81Fu;
    uint32_t r = (A + (((B - A) * (uint32_t)t) >> 5)) & 0x07E0F81Fu;
    return (uint16_t)(r | (r >> 16));
}

/* ------------------------------------------------------------------ */
/* Rasteriser                                                          */
/* ------------------------------------------------------------------ */

K void putpx(int x, int y, uint16_t c) {
    if ((unsigned)x < SCR_W && (unsigned)y < SCR_H) fb[y * SCR_W + x] = c;
}
K void putpx_mix(int x, int y, uint16_t c, int t) {
    if ((unsigned)x < SCR_W && (unsigned)y < SCR_H) fb[y * SCR_W + x] = mix565(fb[y * SCR_W + x], c, t);
}

K void rect(int x, int y, int w, int h, uint16_t c) {
    int x0 = imax(x, 0), y0 = imax(y, 0), x1 = imin(x + w, SCR_W), y1 = imin(y + h, SCR_H);
    for (int yy = y0; yy < y1; yy++)
        for (int xx = x0; xx < x1; xx++) fb[yy * SCR_W + xx] = c;
}
K void rect_mix(int x, int y, int w, int h, uint16_t c, int t) {
    int x0 = imax(x, 0), y0 = imax(y, 0), x1 = imin(x + w, SCR_W), y1 = imin(y + h, SCR_H);
    for (int yy = y0; yy < y1; yy++)
        for (int xx = x0; xx < x1; xx++) fb[yy * SCR_W + xx] = mix565(fb[yy * SCR_W + xx], c, t);
}

K int span_w(int r, int dy) {
    int v = r * r + r - dy * dy;
    return v < 0 ? -1 : (int)isqrt64((uint64_t)v);
}

K void disc(int cx, int cy, int r, uint16_t c) {
    for (int dy = -r; dy <= r; dy++) {
        int w = span_w(r, dy);
        if (w >= 0) rect(cx - w, cy + dy, 2 * w + 1, 1, c);
    }
}
K void disc_mix(int cx, int cy, int r, uint16_t c, int t) {
    for (int dy = -r; dy <= r; dy++) {
        int w = span_w(r, dy);
        if (w >= 0) rect_mix(cx - w, cy + dy, 2 * w + 1, 1, c, t);
    }
}
K void ring_mix(int cx, int cy, int r, int thick, uint16_t c, int t) {
    int ro = r * r + r, ri = (r - thick) * (r - thick) + (r - thick);
    if (r - thick < 0) ri = -1;
    for (int dy = -r; dy <= r; dy++)
        for (int dx = -r; dx <= r; dx++) {
            int d = dx * dx + dy * dy;
            if (d <= ro && d > ri) putpx_mix(cx + dx, cy + dy, c, t);
        }
}

/* shaded disc: light from upper-left */
K void disc_shaded(int cx, int cy, int r, uint16_t base, uint16_t lite, uint16_t dark) {
    for (int dy = -r; dy <= r; dy++) {
        int w = span_w(r, dy);
        if (w < 0) continue;
        for (int dx = -w; dx <= w; dx++) {
            int s = dx + dy;
            uint16_t c = base;
            if (s > (r * 6) / 10) c = dark;
            else if (s < -((r * 8) / 10)) c = lite;
            putpx(cx + dx, cy + dy, c);
        }
    }
}

/* ---- 5x7 bitmap font (original glyph design) ---- */
static const char font_chars[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!.-:/+>'? ";
static const uint8_t font_rows[][7] = {
    {0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11}, {0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E},
    {0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E}, {0x1E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x1E},
    {0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F}, {0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10},
    {0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F}, {0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11},
    {0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E}, {0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0C},
    {0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11}, {0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F},
    {0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11}, {0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11},
    {0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E}, {0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10},
    {0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D}, {0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11},
    {0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E}, {0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04},
    {0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E}, {0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04},
    {0x11, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11}, {0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11},
    {0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04}, {0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F},
    {0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E}, {0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E},
    {0x0E, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1F}, {0x1E, 0x01, 0x01, 0x0E, 0x01, 0x01, 0x1E},
    {0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02}, {0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E},
    {0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E}, {0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08},
    {0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E}, {0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C},
    {0x04, 0x04, 0x04, 0x04, 0x04, 0x00, 0x04}, {0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C},
    {0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00}, {0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x0C, 0x00},
    {0x01, 0x01, 0x02, 0x04, 0x08, 0x10, 0x10}, {0x00, 0x04, 0x04, 0x1F, 0x04, 0x04, 0x00},
    {0x10, 0x08, 0x04, 0x02, 0x04, 0x08, 0x10}, {0x04, 0x04, 0x08, 0x00, 0x00, 0x00, 0x00},
    {0x0E, 0x11, 0x01, 0x02, 0x04, 0x00, 0x04}, {0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00},
};

K void glyph(int x, int y, char ch, int s, uint16_t c) {
    if (ch >= 'a' && ch <= 'z') ch = (char)(ch - 32);
    int idx = 0;
    while (font_chars[idx] && font_chars[idx] != ch) idx++;
    if (!font_chars[idx]) idx = 44;
    for (int r = 0; r < 7; r++)
        for (int b = 0; b < 5; b++)
            if (font_rows[idx][r] & (0x10 >> b)) rect(x + b * s, y + r * s, s, s, c);
}
K int text_w(const char *t, int s) {
    int n = (int)strlen(t);
    return n ? n * 6 * s - s : 0;
}
K void text(int x, int y, const char *t, int s, uint16_t c) {
    for (; *t; t++, x += 6 * s) glyph(x, y, *t, s, c);
}
K void text_o(int x, int y, const char *t, int s, uint16_t c, uint16_t o) {
    int d = s > 2 ? 2 : 1;
    for (int oy = -d; oy <= d; oy++)
        for (int ox = -d; ox <= d; ox++)
            if (ox || oy) text(x + ox, y + oy, t, s, o);
    text(x, y, t, s, c);
}
K void text_c(int cx, int y, const char *t, int s, uint16_t c, uint16_t o) {
    text_o(cx - text_w(t, s) / 2, y, t, s, c, o);
}
K void bits(int x, int y, const uint8_t *rows, int nrows, int w, uint16_t c) {
    for (int r = 0; r < nrows; r++)
        for (int b = 0; b < w; b++)
            if (rows[r] & (1 << (w - 1 - b))) putpx(x + b, y + r, c);
}

K void darken(int num) { /* keep num/4 of the brightness, 0..4 */
    for (int i = 0; i < SCR_W * SCR_H; i++) {
        uint16_t c = fb[i];
        int r = (c >> 11) & 31, g = (c >> 5) & 63, b = c & 31;
        fb[i] = (uint16_t)((((r * num) >> 2) << 11) | (((g * num) >> 2) << 5) | ((b * num) >> 2));
    }
}
K void panel(int x, int y, int w, int h, uint16_t border, uint16_t fill) {
    rect(x, y, w, h, border);
    rect(x + 2, y + 2, w - 4, h - 4, fill);
}

/* ------------------------------------------------------------------ */
/* Synth                                                               */
/* ------------------------------------------------------------------ */

static const uint32_t note_base[12] = {25480122u, 26995249u, 28600470u, 30301143u, 32102943u, 34011883u,
                                       36034335u, 38177048u, 40447173u, 42852287u, 45400417u, 48100066u};
K uint32_t note_inc(int n) { /* MIDI note number */
    int o = n / 12 - 5;
    uint32_t b = note_base[n % 12];
    return o >= 0 ? (b << o) : (b >> (-o));
}

/* type 0 = pulse (duty is a 32-bit phase threshold), type 1 = noise */
K void voice_start(Kit *k, int type, int inc, int slide, int vol, int decay, uint32_t duty) {
    int pick = 0, best = 0x7fffffff;
    for (int i = 0; i < NVOICE; i++) {
        if (!k->voice[i].active) {
            pick = i;
            break;
        }
        if (k->voice[i].vol < best) {
            best = k->voice[i].vol;
            pick = i;
        }
    }
    Voice *v = &k->voice[pick];
    v->active = 1;
    v->type = type;
    v->inc = inc;
    v->slide = slide;
    v->vol = vol;
    v->decay = decay;
    v->phase = 0;
    v->duty = duty;
    v->lfsr = 0xACE1u + (uint32_t)pick;
}
K void note(Kit *k, int midi, int vol, int decay) { voice_start(k, 0, (int)note_inc(midi), 0, vol, decay, 0x40000000u); }
K void blip(Kit *k, int midi, int slide) { voice_start(k, 0, (int)note_inc(midi), slide, 480, 20, 0x80000000u); }
K void thud(Kit *k, int power) {
    voice_start(k, 1, 292000000, -6000000, 420 + iclamp(power, 1, 16) * 55, 60, 0);
    voice_start(k, 0, 15000000, -500000, 520, 38, 0x80000000u);
}
K void zap(Kit *k) {
    voice_start(k, 0, 39000000, 7000000, 380, 22, 0x40000000u);
    voice_start(k, 1, 390000000, 2000000, 300, 24, 0);
}
K void voices_tick(Kit *k) {
    for (int i = 0; i < NVOICE; i++) {
        Voice *v = &k->voice[i];
        if (!v->active) continue;
        v->inc += v->slide;
        v->inc = iclamp(v->inc, 500000, 1200000000);
        v->vol -= v->decay;
        if (v->vol <= 0) {
            v->vol = 0;
            v->active = 0;
        }
    }
}

/* fanfares */
static const uint8_t jingle_score[5] = {72, 76, 79, 84, 0};
static const uint8_t jingle_win[12] = {72, 76, 79, 84, 79, 84, 88, 0, 91, 88, 91, 96};
K void jingle_start(Kit *k, int which) {
    k->jingle = which;
    k->jingleT = 0;
}
K void jingle_tick(Kit *k) {
    if (!k->jingle) return;
    const uint8_t *seq = k->jingle == 1 ? jingle_score : jingle_win;
    int n = k->jingle == 1 ? 5 : 12, gap = k->jingle == 1 ? 6 : 7;
    if (k->jingleT % gap == 0) {
        int i = k->jingleT / gap;
        if (i >= n) {
            k->jingle = 0;
            return;
        }
        if (seq[i]) note(k, seq[i], 430, 12);
    }
    k->jingleT++;
}

/* A song: 64 sixteenth-note lead steps, 4 bar roots, a 16-step bass pattern (-1 = rest). */
typedef struct {
    const uint8_t *lead;
    const uint8_t *root;
    const int8_t *bass;
} Song;

K void music_step(Kit *k, const Song *s) {
    int st = k->mStep & 63, bar = st >> 4, beat = st & 15;
    int ln = s->lead[st];
    if (ln) {
        k->leadInc = note_inc(ln);
        k->leadAmp = 1000;
    }
    if (s->bass[beat] >= 0) {
        k->bassInc = note_inc(s->root[bar] + s->bass[beat]);
        k->bassAmp = 1500;
    }
    if ((st & 3) == 0) {
        k->kickAmp = 1900;
        k->kickPhase = 0;
    }
    if ((st & 7) == 4) k->snrAmp = 900;
    if ((st & 1) || k->tense) k->hatAmp = 380;
}

/* One frame of audio (735 stereo-identical samples). musTarget: 0 = silent music bed. */
K void audio_frame(Kit *k, const Song *song, int musTarget, int16_t *out) {
    if (k->musVol < musTarget) k->musVol = imin(k->musVol + 8, musTarget);
    else if (k->musVol > musTarget) k->musVol = imax(k->musVol - 12, musTarget);
    for (int n = 0; n < AUDIO_SPF; n++) {
        if (k->mSamp == 0) music_step(k, song);
        int32_t mus = 0;
        int env = 96 + ((STEP_SAMPLES - k->mSamp) * 160) / STEP_SAMPLES;
        k->leadPhase += k->leadInc;
        mus += (k->leadPhase < 0x60000000u ? 1 : -1) * ((k->leadAmp * env) >> 8);
        k->bassPhase += k->bassInc;
        {
            int t = (int)(k->bassPhase >> 23);
            int tw = (t < 256 ? t : 511 - t) - 128;
            mus += (tw * k->bassAmp) >> 7;
        }
        if (k->kickAmp > 0) {
            int f = 46 + (k->mSamp < 4000 ? ((4000 - k->mSamp) * 110) / 4000 : 0);
            k->kickPhase += (uint32_t)f * 97392u;
            int t = (int)(k->kickPhase >> 23);
            int tw = (t < 256 ? t : 511 - t) - 128;
            mus += (tw * k->kickAmp) >> 7;
            if ((n & 7) == 0) k->kickAmp = (k->kickAmp * 4094) >> 12;
            if (k->mSamp > 7000) k->kickAmp = 0;
        }
        k->noiseLfsr ^= k->noiseLfsr << 13;
        k->noiseLfsr ^= k->noiseLfsr >> 17;
        k->noiseLfsr ^= k->noiseLfsr << 5;
        {
            int nz = (int)((k->noiseLfsr >> 16) & 0xFF) - 128;
            mus += (nz * k->hatAmp) >> 8;
            mus += (nz * k->snrAmp) >> 8;
        }
        if ((n & 15) == 0) {
            k->leadAmp = (k->leadAmp * 4080) >> 12;
            k->bassAmp = (k->bassAmp * 4084) >> 12;
            k->hatAmp = (k->hatAmp * 3900) >> 12;
            k->snrAmp = (k->snrAmp * 4040) >> 12;
        }
        mus = (mus * k->musVol) >> 8;
        int32_t sf = 0;
        for (int i = 0; i < NVOICE; i++) {
            Voice *v = &k->voice[i];
            if (!v->active) continue;
            uint32_t old = v->phase;
            v->phase += (uint32_t)v->inc;
            if (v->type == 0) {
                sf += v->phase < v->duty ? v->vol : -v->vol;
            } else {
                if (v->phase < old) {
                    v->lfsr ^= v->lfsr << 13;
                    v->lfsr ^= v->lfsr >> 17;
                    v->lfsr ^= v->lfsr << 5;
                }
                sf += (v->lfsr & 1) ? v->vol : -v->vol;
            }
        }
        int32_t s = iclamp((mus + sf) * 2, -32000, 32000);
        out[n * 2] = (int16_t)s;
        out[n * 2 + 1] = (int16_t)s;
        if (++k->mSamp >= STEP_SAMPLES) {
            k->mSamp = 0;
            k->mStep = (k->mStep + 1) & 63;
        }
    }
}

/* ---- particles (positions in 1/256 px) ---- */
enum { PK_DOT = 0, PK_RING, PK_CONFETTI, PK_PUFF };

K void spawn(Kit *k, int kind, int x, int y, int vx, int vy, int life, uint16_t col, int size) {
    for (int i = 0; i < NPART; i++) {
        Part *p = &k->part[i];
        if (p->life <= 0) {
            p->life = life; p->kind = kind; p->x = x; p->y = y;
            p->vx = vx; p->vy = vy; p->col = col; p->size = size;
            return;
        }
    }
}
K void burst(Kit *k, int x, int y, int n, int speed, uint16_t c1, uint16_t c2, int life) {
    for (int i = 0; i < n; i++) {
        int d = krndr(k, 16), sp = speed / 2 + krndr(k, speed);
        spawn(k, PK_DOT, x, y, dcos(d) * sp / 256, dsin(d) * sp / 256, life / 2 + krndr(k, life), (i & 1) ? c1 : c2, 1 + krndr(k, 2));
    }
}
K void confetti(Kit *k, int n, uint16_t c1, uint16_t c2, uint16_t c3) {
    for (int i = 0; i < n; i++) {
        uint16_t c = (i % 3 == 0) ? c1 : ((i % 3 == 1) ? c2 : c3);
        spawn(k, PK_CONFETTI, (krndr(k, SCR_W)) * 256, -8 * 256, (krndr(k, 400)) - 200, 80 + krndr(k, 200), 120 + krndr(k, 80), c, 1 + krndr(k, 2));
    }
}
K void particles_tick(Kit *k) {
    for (int i = 0; i < NPART; i++) {
        Part *p = &k->part[i];
        if (p->life <= 0) continue;
        p->life--;
        p->x += p->vx;
        p->y += p->vy;
        switch (p->kind) {
        case PK_DOT: p->vx = p->vx * 244 / 256; p->vy = p->vy * 244 / 256; break;
        case PK_RING: p->size += p->vy; break;
        case PK_CONFETTI:
            p->vy += 16;
            p->vx = p->vx * 252 / 256;
            if (p->vy > 500) p->vy = 500;
            break;
        default:
            p->vx = p->vx * 240 / 256; p->vy = p->vy * 240 / 256; p->size = p->size * 250 / 256;
            break;
        }
    }
}
K void particles_draw(const Kit *k, int ox, int oy) {
    for (int i = 0; i < NPART; i++) {
        const Part *p = &k->part[i];
        if (p->life <= 0) continue;
        int x = (p->x >> 8) + ox, y = (p->y >> 8) + oy;
        int t = p->life > 12 ? 32 : (p->life * 32) / 12;
        switch (p->kind) {
        case PK_RING: ring_mix(x, y, imax(1, p->size >> 8), 2, p->col, t); break;
        case PK_PUFF: disc_mix(x, y, imax(1, p->size >> 8), p->col, t / 2); break;
        default: rect_mix(x, y, p->size, p->size, p->col, t); break;
        }
    }
}
K void shake(Kit *k, int amt) { if (amt > k->shk) k->shk = amt; }
K void shake_tick(Kit *k) {
    if (k->shk > 0) {
        k->shx = krndr(k, 2 * k->shk + 1) - k->shk;
        k->shy = krndr(k, 2 * k->shk + 1) - k->shk;
        k->shk--;
    } else {
        k->shx = k->shy = 0;
    }
}

K void kit_init(Kit *k, int32_t magic, uint32_t seed) {
    memset(k, 0, sizeof(*k));
    k->magic = magic;
    k->rng = seed;
    k->noiseLfsr = 0xBEEF1234u;
}

#endif
