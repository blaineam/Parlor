/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Bumper Bash - a 2-4 player couch arena game, written as a libretro core.
 * Copyright (C) Parlor contributors.
 *
 * ORIGINAL WORK: every line of code, every sprite, every sound and the music
 * in this file were written from scratch for Parlor. All art is drawn in code
 * (rectangles, discs, a 5x7 bitmap font) and all audio is synthesised in code.
 * There are no external assets and no third-party content of any kind.
 *
 * Design goals:
 *   - Portable C99, no C++, no libm, no floats, no time, no rand().
 *   - The whole simulation (including audio synth state and cosmetic particles)
 *     lives in one plain struct `Game` made only of 32-bit integers, so it has
 *     no padding and serialises as a canonical byte image. That makes the core
 *     deterministic and ideal for rollback netplay: same inputs, same state,
 *     same pixels, same samples.
 *   - Layout contract used by tools/tests: int32 #0 = magic, #1 = game state.
 *
 * Controls (each port 0..3, RETRO_DEVICE_JOYPAD):
 *   D-pad  push your bumper-bot around      B / A / Y / X / L / R  dash
 *   START  join (title) / START again to begin / play again
 * With only one player in the lobby, a computer-controlled bot takes a second
 * seat (joined[] == 2), so the game is always playable alone.
 *   SELECT leave the lobby (title)
 * Last bot on the platform wins the round. First to 3 round wins takes the
 * match. The platform shrinks; power-ups drop in: shield, speed, shockwave.
 */

#include <stdint.h>
#include <string.h>

#include "libretro_min.h"

#ifndef RETRO_API
#define RETRO_API __attribute__((visibility("default")))
#endif

/* ------------------------------------------------------------------ */
/* Constants                                                           */
/* ------------------------------------------------------------------ */

#define SCR_W 320
#define SCR_H 240
#define ARENA_CX 160
#define ARENA_CY 134
#define ARENA_R0 100
#define BOT_R 9
#define SUB 256 /* sub-pixel units per pixel */

#define NBOT 4
#define NPART 128
#define NVOICE 6

#define MAGIC 0x42424153 /* 'BBAS' */
#define WINS_NEEDED 3
#define FALL_MAX 50
#define GRACE_FRAMES 330
#define COUNTDOWN_FRAMES 180
#define ROUNDEND_FRAMES 170
#define AUDIO_SPF 735 /* 44100 / 60 */
#define STEP_SAMPLES 4725 /* one 16th note at 140 BPM */

enum { ST_TITLE = 0, ST_COUNTDOWN, ST_PLAY, ST_ROUNDEND, ST_WINNER };

#define PAD(id) (1 << (id))
#define M_UP PAD(RETRO_DEVICE_ID_JOYPAD_UP)
#define M_DOWN PAD(RETRO_DEVICE_ID_JOYPAD_DOWN)
#define M_LEFT PAD(RETRO_DEVICE_ID_JOYPAD_LEFT)
#define M_RIGHT PAD(RETRO_DEVICE_ID_JOYPAD_RIGHT)
#define M_START PAD(RETRO_DEVICE_ID_JOYPAD_START)
#define M_SELECT PAD(RETRO_DEVICE_ID_JOYPAD_SELECT)
#define M_DASH (PAD(0) | PAD(1) | PAD(8) | PAD(9) | PAD(10) | PAD(11))

/* ------------------------------------------------------------------ */
/* State (all int32 / uint32: no padding, canonical serialisation)     */
/* ------------------------------------------------------------------ */

typedef struct {
    int32_t present, x, y, vx, vy, fx, fy;
    int32_t fall, dashT, cool, hit, shield, speed, wins, cheer;
} Bot;

typedef struct {
    int32_t life, kind, x, y, vx, vy, col, size;
} Part;

typedef struct {
    int32_t active, type, inc, slide, vol, decay;
    uint32_t phase, duty, lfsr;
} Voice;

typedef struct {
    int32_t magic, state, timer, frame;
    int32_t round, playT, radius, shk, shx, shy;
    int32_t demoT, goT, roundWinner, matchWinner;
    int32_t puActive, puType, puX, puY, puT, puNext;
    int32_t jingle, jingleT;
    uint32_t rng;
    int32_t joined[NBOT];
    int32_t prevRaw[NBOT], prevEff[NBOT];
    Bot bot[NBOT];
    Part part[NPART];
    Voice voice[NVOICE];
    /* music synth */
    int32_t mStep, mSamp, musVol, leadAmp, bassAmp, kickAmp, hatAmp, snrAmp;
    uint32_t leadPhase, leadInc, bassPhase, bassInc, kickPhase, noiseLfsr;
} Game;

typedef char game_has_no_padding[(sizeof(Game) % 4 == 0) ? 1 : -1];

static Game G;
static uint16_t fb[SCR_W * SCR_H];

/* ------------------------------------------------------------------ */
/* Integer helpers                                                     */
/* ------------------------------------------------------------------ */

static uint32_t isqrt64(uint64_t n) {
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

static int iabs(int v) { return v < 0 ? -v : v; }
static int imin(int a, int b) { return a < b ? a : b; }
static int imax(int a, int b) { return a > b ? a : b; }
static int iclamp(int v, int lo, int hi) { return v < lo ? lo : (v > hi ? hi : v); }
static int isign(int v) { return v > 0 ? 1 : (v < 0 ? -1 : 0); }

/* triangle wave 0..period/2 */
static int tri(int t, int period) {
    int h = period / 2;
    t %= period;
    if (t < 0) t += period;
    return t < h ? t : period - t;
}

static uint32_t rnd(Game *g) {
    uint32_t x = g->rng;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    g->rng = x;
    return x;
}
static int rndr(Game *g, int n) { return (int)(rnd(g) % (uint32_t)n); }

/* 16-direction unit vectors, 8.8 fixed point */
static const int dir_cos[16] = {256, 237, 181, 98, 0, -98, -181, -237, -256, -237, -181, -98, 0, 98, 181, 237};
static int dcos(int k) { return dir_cos[k & 15]; }
static int dsin(int k) { return dir_cos[(k + 12) & 15]; }

/* ------------------------------------------------------------------ */
/* Palette (RGB565). No yellow / gold / amber anywhere.                */
/* ------------------------------------------------------------------ */

#define RGB(r, g, b) ((uint16_t)((((r) >> 3) << 11) | (((g) >> 2) << 5) | ((b) >> 3)))

static const uint16_t pal_base[NBOT] = {RGB(255, 84, 100), RGB(64, 156, 255), RGB(52, 214, 140), RGB(184, 112, 255)};
static const uint16_t pal_lite[NBOT] = {RGB(255, 156, 168), RGB(154, 208, 255), RGB(150, 246, 200), RGB(220, 176, 255)};
static const uint16_t pal_dark[NBOT] = {RGB(170, 30, 66), RGB(30, 78, 196), RGB(16, 130, 92), RGB(106, 52, 188)};

#define COL_NAVY RGB(24, 16, 58)
#define COL_WHITE RGB(255, 255, 255)
#define COL_BLACK RGB(6, 4, 20)
#define COL_CYAN RGB(90, 230, 255)
#define COL_PINK RGB(255, 110, 200)
#define COL_ICE_A RGB(168, 214, 238)
#define COL_ICE_B RGB(146, 198, 230)
#define COL_ICE_LINE RGB(112, 166, 214)
#define COL_RIM_LITE RGB(236, 248, 255)
#define COL_RIM_MID RGB(150, 204, 238)
#define COL_SIDE RGB(70, 108, 176)
#define COL_SIDE_DK RGB(40, 64, 128)

static uint16_t mix565(uint16_t a, uint16_t b, int t) { /* t 0..32 */
    uint32_t A = ((uint32_t)a | ((uint32_t)a << 16)) & 0x07E0F81Fu;
    uint32_t B = ((uint32_t)b | ((uint32_t)b << 16)) & 0x07E0F81Fu;
    uint32_t r = (A + (((B - A) * (uint32_t)t) >> 5)) & 0x07E0F81Fu;
    return (uint16_t)(r | (r >> 16));
}

/* ------------------------------------------------------------------ */
/* Rasteriser                                                          */
/* ------------------------------------------------------------------ */

static void putpx(int x, int y, uint16_t c) {
    if ((unsigned)x < SCR_W && (unsigned)y < SCR_H) fb[y * SCR_W + x] = c;
}
static void putpx_mix(int x, int y, uint16_t c, int t) {
    if ((unsigned)x < SCR_W && (unsigned)y < SCR_H) fb[y * SCR_W + x] = mix565(fb[y * SCR_W + x], c, t);
}

static void rect(int x, int y, int w, int h, uint16_t c) {
    int x0 = imax(x, 0), y0 = imax(y, 0), x1 = imin(x + w, SCR_W), y1 = imin(y + h, SCR_H);
    for (int yy = y0; yy < y1; yy++)
        for (int xx = x0; xx < x1; xx++) fb[yy * SCR_W + xx] = c;
}
static void rect_mix(int x, int y, int w, int h, uint16_t c, int t) {
    int x0 = imax(x, 0), y0 = imax(y, 0), x1 = imin(x + w, SCR_W), y1 = imin(y + h, SCR_H);
    for (int yy = y0; yy < y1; yy++)
        for (int xx = x0; xx < x1; xx++) fb[yy * SCR_W + xx] = mix565(fb[yy * SCR_W + xx], c, t);
}

static int span_w(int r, int dy) {
    int v = r * r + r - dy * dy;
    return v < 0 ? -1 : (int)isqrt64((uint64_t)v);
}

static void disc(int cx, int cy, int r, uint16_t c) {
    for (int dy = -r; dy <= r; dy++) {
        int w = span_w(r, dy);
        if (w >= 0) rect(cx - w, cy + dy, 2 * w + 1, 1, c);
    }
}
static void disc_mix(int cx, int cy, int r, uint16_t c, int t) {
    for (int dy = -r; dy <= r; dy++) {
        int w = span_w(r, dy);
        if (w >= 0) rect_mix(cx - w, cy + dy, 2 * w + 1, 1, c, t);
    }
}
static void ring_mix(int cx, int cy, int r, int thick, uint16_t c, int t) {
    int ro = r * r + r, ri = (r - thick) * (r - thick) + (r - thick);
    if (r - thick < 0) ri = -1;
    for (int dy = -r; dy <= r; dy++)
        for (int dx = -r; dx <= r; dx++) {
            int d = dx * dx + dy * dy;
            if (d <= ro && d > ri) putpx_mix(cx + dx, cy + dy, c, t);
        }
}

/* shaded disc: light from upper-left */
static void disc_shaded(int cx, int cy, int r, uint16_t base, uint16_t lite, uint16_t dark) {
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

static void glyph(int x, int y, char ch, int s, uint16_t c) {
    if (ch >= 'a' && ch <= 'z') ch = (char)(ch - 32);
    int idx = 0;
    while (font_chars[idx] && font_chars[idx] != ch) idx++;
    if (!font_chars[idx]) idx = 44;
    for (int r = 0; r < 7; r++)
        for (int b = 0; b < 5; b++)
            if (font_rows[idx][r] & (0x10 >> b)) rect(x + b * s, y + r * s, s, s, c);
}
static int text_w(const char *t, int s) {
    int n = (int)strlen(t);
    return n ? n * 6 * s - s : 0;
}
static void text(int x, int y, const char *t, int s, uint16_t c) {
    for (; *t; t++, x += 6 * s) glyph(x, y, *t, s, c);
}
static void text_o(int x, int y, const char *t, int s, uint16_t c, uint16_t o) {
    int d = s > 2 ? 2 : 1;
    for (int oy = -d; oy <= d; oy++)
        for (int ox = -d; ox <= d; ox++)
            if (ox || oy) text(x + ox, y + oy, t, s, o);
    text(x, y, t, s, c);
}
static void text_c(int cx, int y, const char *t, int s, uint16_t c, uint16_t o) {
    text_o(cx - text_w(t, s) / 2, y, t, s, c, o);
}

static void bits(int x, int y, const uint8_t *rows, int nrows, int w, uint16_t c) {
    for (int r = 0; r < nrows; r++)
        for (int b = 0; b < w; b++)
            if (rows[r] & (1 << (w - 1 - b))) putpx(x + b, y + r, c);
}

static const uint8_t spr_shield[6] = {0x1F, 0x1F, 0x1F, 0x1F, 0x0E, 0x04};
static const uint8_t spr_star[7] = {0x04, 0x15, 0x0E, 0x1F, 0x0E, 0x15, 0x04};
static const uint8_t spr_bolt[7] = {0x0C, 0x18, 0x30, 0x3C, 0x0C, 0x18, 0x10}; /* 6 wide lightning-ish chevron */

/* ------------------------------------------------------------------ */
/* Audio: SFX voices                                                   */
/* ------------------------------------------------------------------ */

enum { SFX_BUMP, SFX_DASH, SFX_FALL, SFX_PICK, SFX_BEEP, SFX_GO, SFX_JOIN, SFX_SHOCK, SFX_NOTE };

static const uint32_t note_base[12] = {25480122u, 26995249u, 28600470u, 30301143u, 32102943u, 34011883u,
                                       36034335u, 38177048u, 40447173u, 42852287u, 45400417u, 48100066u};

static uint32_t note_inc(int n) { /* MIDI note number */
    int o = n / 12 - 5;
    uint32_t b = note_base[n % 12];
    return o >= 0 ? (b << o) : (b >> (-o));
}

static void voice_start(Game *g, int type, int inc, int slide, int vol, int decay, uint32_t duty) {
    int pick = 0, best = 0x7fffffff;
    for (int i = 0; i < NVOICE; i++) {
        if (!g->voice[i].active) {
            pick = i;
            break;
        }
        if (g->voice[i].vol < best) {
            best = g->voice[i].vol;
            pick = i;
        }
    }
    Voice *v = &g->voice[pick];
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

static void sfx(Game *g, int kind, int arg) {
    switch (kind) {
    case SFX_BUMP: {
        int s = iclamp(arg, 1, 16);
        voice_start(g, 1, 292000000, -6000000, 420 + s * 55, 60, 0);
        voice_start(g, 0, 15000000, -500000, 520, 38, 0x80000000u);
        break;
    }
    case SFX_DASH:
        voice_start(g, 0, 39000000, 7000000, 380, 22, 0x40000000u);
        voice_start(g, 1, 390000000, 2000000, 300, 24, 0);
        break;
    case SFX_FALL: voice_start(g, 0, 58000000, -2000000, 520, 9, 0x80000000u); break;
    case SFX_PICK:
        voice_start(g, 0, 85000000, 9000000, 430, 30, 0x40000000u);
        break;
    case SFX_BEEP: voice_start(g, 0, 76000000, 0, 560, 24, 0x80000000u); break;
    case SFX_GO: voice_start(g, 0, 152700000, 0, 640, 22, 0x80000000u); break;
    case SFX_JOIN: voice_start(g, 0, 51000000, 6000000, 430, 30, 0x80000000u); break;
    case SFX_SHOCK:
        voice_start(g, 1, 146000000, -3500000, 780, 26, 0);
        voice_start(g, 0, 9700000, -150000, 720, 22, 0x80000000u);
        break;
    default: voice_start(g, 0, (int)note_inc(arg), 0, 430, 12, 0x40000000u); break;
    }
}

static void voices_tick(Game *g) {
    for (int i = 0; i < NVOICE; i++) {
        Voice *v = &g->voice[i];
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

/* fanfares: sequences of MIDI notes, spaced a few frames apart */
static const uint8_t jingle_score[5] = {72, 76, 79, 84, 0};
static const uint8_t jingle_win[12] = {72, 76, 79, 84, 79, 84, 88, 0, 91, 88, 91, 96};

static void jingle_tick(Game *g) {
    if (!g->jingle) return;
    const uint8_t *seq = g->jingle == 1 ? jingle_score : jingle_win;
    int n = g->jingle == 1 ? 5 : 12, gap = g->jingle == 1 ? 6 : 7;
    if (g->jingleT % gap == 0) {
        int k = g->jingleT / gap;
        if (k >= n) {
            g->jingle = 0;
            return;
        }
        if (seq[k]) sfx(g, SFX_NOTE, seq[k]);
    }
    g->jingleT++;
}

/* ------------------------------------------------------------------ */
/* Audio: music + mixer                                                */
/* ------------------------------------------------------------------ */

static const uint8_t lead_notes[64] = {
    69, 0, 72, 0, 76, 0, 72, 0, 69, 0, 72, 76, 81, 0, 76, 0, /* A minor */
    65, 0, 69, 0, 72, 0, 69, 0, 65, 0, 69, 72, 77, 0, 72, 0, /* F */
    72, 0, 76, 0, 79, 0, 76, 0, 72, 0, 76, 79, 84, 0, 79, 76, /* C */
    67, 0, 71, 0, 74, 0, 71, 0, 67, 71, 74, 79, 83, 0, 74, 0, /* G */
};
static const uint8_t bar_root[4] = {45, 41, 48, 43};
static const int8_t bass_pat[16] = {0, -1, 0, -1, 12, -1, 0, -1, 0, -1, 0, -1, 12, -1, 7, -1};

static void music_step(Game *g) {
    int st = g->mStep & 63, bar = st >> 4, beat = st & 15;
    int ln = lead_notes[st];
    if (ln) {
        g->leadInc = note_inc(ln);
        g->leadAmp = 1000;
    }
    if (bass_pat[beat] >= 0) {
        g->bassInc = note_inc(bar_root[bar] + bass_pat[beat]);
        g->bassAmp = 1500;
    }
    if ((st & 3) == 0) {
        g->kickAmp = 1900;
        g->kickPhase = 0;
    }
    if ((st & 7) == 4) g->snrAmp = 900;
    if ((st & 1) || g->radius < 52) g->hatAmp = 380;
}

static void audio_frame(Game *g, int16_t *out) {
    int musTarget = 0;
    if (g->state == ST_TITLE) musTarget = 150;
    else if (g->state == ST_COUNTDOWN) musTarget = 110;
    else if (g->state == ST_PLAY) musTarget = 230;
    if (g->musVol < musTarget) g->musVol = imin(g->musVol + 8, musTarget);
    else if (g->musVol > musTarget) g->musVol = imax(g->musVol - 12, musTarget);

    for (int n = 0; n < AUDIO_SPF; n++) {
        if (g->mSamp == 0) music_step(g);
        int32_t mus = 0;
        int env = 96 + ((STEP_SAMPLES - g->mSamp) * 160) / STEP_SAMPLES;
        /* lead: pulse */
        g->leadPhase += g->leadInc;
        mus += (g->leadPhase < 0x60000000u ? 1 : -1) * ((g->leadAmp * env) >> 8);
        /* bass: triangle */
        g->bassPhase += g->bassInc;
        {
            int t = (int)(g->bassPhase >> 23);
            int tw = (t < 256 ? t : 511 - t) - 128;
            mus += (tw * g->bassAmp) >> 7;
        }
        /* kick: triangle with falling pitch */
        if (g->kickAmp > 0) {
            int f = 46 + (g->mSamp < 4000 ? ((4000 - g->mSamp) * 110) / 4000 : 0);
            g->kickPhase += (uint32_t)f * 97392u;
            int t = (int)(g->kickPhase >> 23);
            int tw = (t < 256 ? t : 511 - t) - 128;
            mus += (tw * g->kickAmp) >> 7;
            if ((n & 7) == 0) g->kickAmp = (g->kickAmp * 4094) >> 12;
            if (g->mSamp > 7000) g->kickAmp = 0;
        }
        /* noise: hat + snare */
        g->noiseLfsr ^= g->noiseLfsr << 13;
        g->noiseLfsr ^= g->noiseLfsr >> 17;
        g->noiseLfsr ^= g->noiseLfsr << 5;
        {
            int nz = (int)((g->noiseLfsr >> 16) & 0xFF) - 128;
            mus += (nz * g->hatAmp) >> 8;
            mus += (nz * g->snrAmp) >> 8;
        }
        if ((n & 15) == 0) {
            g->leadAmp = (g->leadAmp * 4080) >> 12;
            g->bassAmp = (g->bassAmp * 4084) >> 12;
            g->hatAmp = (g->hatAmp * 3900) >> 12;
            g->snrAmp = (g->snrAmp * 4040) >> 12;
        }
        mus = (mus * g->musVol) >> 8;

        int32_t sf = 0;
        for (int i = 0; i < NVOICE; i++) {
            Voice *v = &g->voice[i];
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
        int32_t s = mus + sf;
        s = iclamp(s * 2, -32000, 32000);
        out[n * 2] = (int16_t)s;
        out[n * 2 + 1] = (int16_t)s;

        if (++g->mSamp >= STEP_SAMPLES) {
            g->mSamp = 0;
            g->mStep = (g->mStep + 1) & 63;
        }
    }
}

/* ------------------------------------------------------------------ */
/* Particles                                                           */
/* ------------------------------------------------------------------ */

enum { PK_DOT = 0, PK_RING, PK_CONFETTI, PK_PUFF };

static void spawn(Game *g, int kind, int x, int y, int vx, int vy, int life, uint16_t col, int size) {
    for (int i = 0; i < NPART; i++) {
        Part *p = &g->part[i];
        if (p->life <= 0) {
            p->life = life;
            p->kind = kind;
            p->x = x;
            p->y = y;
            p->vx = vx;
            p->vy = vy;
            p->col = col;
            p->size = size;
            return;
        }
    }
}

static void burst(Game *g, int x, int y, int n, int speed, uint16_t c1, uint16_t c2, int life) {
    for (int i = 0; i < n; i++) {
        int k = rndr(g, 16), sp = speed / 2 + rndr(g, speed);
        int rl = rndr(g, life), rs = rndr(g, 2); /* fixed draw order (see the dash puff below) */
        spawn(g, PK_DOT, x, y, dcos(k) * sp / 256, dsin(k) * sp / 256, life / 2 + rl, (i & 1) ? c1 : c2, 1 + rs);
    }
}

static void particles_tick(Game *g) {
    for (int i = 0; i < NPART; i++) {
        Part *p = &g->part[i];
        if (p->life <= 0) continue;
        p->life--;
        p->x += p->vx;
        p->y += p->vy;
        switch (p->kind) {
        case PK_DOT:
            p->vx = p->vx * 244 / 256;
            p->vy = p->vy * 244 / 256;
            break;
        case PK_RING: p->size += p->vy; break;
        case PK_CONFETTI:
            p->vy += 16;
            p->vx = p->vx * 252 / 256;
            if (p->vy > 500) p->vy = 500;
            break;
        default:
            p->vx = p->vx * 240 / 256;
            p->vy = p->vy * 240 / 256;
            p->size = p->size * 250 / 256;
            break;
        }
    }
}

/* ------------------------------------------------------------------ */
/* Game logic                                                          */
/* ------------------------------------------------------------------ */

static int joined_count(const Game *g) {
    int n = 0;
    for (int i = 0; i < NBOT; i++) n += g->joined[i] ? 1 : 0;
    return n;
}

static int is_cpu(const Game *g, int i) { return g->joined[i] == 2; }

/* A lone player gets a computer opponent in the first empty seat. */
static void fill_cpu(Game *g) {
    if (joined_count(g) != 1) return;
    for (int i = 0; i < NBOT; i++)
        if (!g->joined[i]) {
            g->joined[i] = 2;
            return;
        }
}

/* "P1".."P4", or "CPU" for the computer's seat. */
static void seat_name(const Game *g, int i, char out[4]) {
    memcpy(out, "CPU", 4);
    if (!is_cpu(g, i)) {
        out[0] = 'P';
        out[1] = (char)('1' + i);
        out[2] = 0;
    }
}

static void clear_fx(Game *g) {
    memset(g->part, 0, sizeof(g->part));
    g->puActive = 0;
    g->shk = 0;
    g->shx = g->shy = 0;
}

static void reset_round(Game *g, int demo) {
    static const int sp2[2][2] = {{-56, 0}, {56, 0}};
    static const int sp3[3][2] = {{-48, -40}, {48, -40}, {0, 52}};
    static const int sp4[4][2] = {{-48, -48}, {48, -48}, {-48, 48}, {48, 48}};
    int n = demo ? 4 : joined_count(g), k = 0;
    clear_fx(g);
    g->radius = ARENA_R0;
    g->playT = 0;
    g->puNext = 360;
    g->goT = 0;
    g->roundWinner = -1;
    for (int i = 0; i < NBOT; i++) {
        Bot *b = &g->bot[i];
        int wins = b->wins;
        memset(b, 0, sizeof(*b));
        b->wins = demo ? 0 : wins;
        b->present = (demo || g->joined[i]) ? 1 : 0;
        if (!b->present) continue;
        int sx, sy;
        if (n <= 2) {
            sx = sp2[k & 1][0];
            sy = sp2[k & 1][1];
        } else if (n == 3) {
            sx = sp3[k % 3][0];
            sy = sp3[k % 3][1];
        } else {
            sx = sp4[k & 3][0];
            sy = sp4[k & 3][1];
        }
        k++;
        b->x = (ARENA_CX + sx) * SUB;
        b->y = (ARENA_CY + sy) * SUB;
        b->fx = -isign(sx);
        b->fy = -isign(sy);
        if (!b->fx && !b->fy) b->fy = 1;
    }
}

static int alive_count(const Game *g) {
    int n = 0;
    for (int i = 0; i < NBOT; i++)
        if (g->bot[i].present && g->bot[i].fall == 0) n++;
    return n;
}
static int present_count(const Game *g) {
    int n = 0;
    for (int i = 0; i < NBOT; i++) n += g->bot[i].present ? 1 : 0;
    return n;
}

static void game_init(Game *g) {
    memset(g, 0, sizeof(*g));
    g->magic = MAGIC;
    g->state = ST_TITLE;
    g->rng = 0x2545F491u;
    g->noiseLfsr = 0x1234ABCDu;
    g->leadInc = note_inc(69);
    g->bassInc = note_inc(45);
    reset_round(g, 1);
}

/* simple deterministic bot AI: the demo behind the title screen and the computer opponent */
static int ai_mask(Game *g, int i) {
    Bot *b = &g->bot[i];
    if (!b->present || b->fall) return 0;
    int dx = b->x - ARENA_CX * SUB, dy = b->y - ARENA_CY * SUB;
    int dc = (int)isqrt64((uint64_t)((int64_t)dx * dx + (int64_t)dy * dy));
    int margin = g->radius * SUB - dc;
    int tx = -dx, ty = -dy, dash = 0, danger = margin < 26 * SUB;
    if (!danger) {
        int best = -1;
        int64_t bd = 0x7fffffffffffLL;
        for (int j = 0; j < NBOT; j++) {
            if (j == i || !g->bot[j].present || g->bot[j].fall) continue;
            int64_t ex = g->bot[j].x - b->x, ey = g->bot[j].y - b->y, d2 = ex * ex + ey * ey;
            if (d2 < bd) {
                bd = d2;
                best = j;
            }
        }
        if (best >= 0) {
            tx = g->bot[best].x - b->x;
            ty = g->bot[best].y - b->y;
            /* each bot hesitates differently so the demo is not lock-step */
            if (((g->frame >> 5) + i) % 5 == 0) {
                tx = -ty;
                ty = g->bot[best].x - b->x;
            }
            if (bd < (int64_t)(34 * SUB) * (34 * SUB) && b->cool == 0 && rndr(g, 3) == 0) dash = 1;
        }
    }
    int m = 0, dz = 3 * SUB;
    if (tx > dz) m |= M_RIGHT;
    if (tx < -dz) m |= M_LEFT;
    if (ty > dz) m |= M_DOWN;
    if (ty < -dz) m |= M_UP;
    if (dash) m |= PAD(RETRO_DEVICE_ID_JOYPAD_B);
    return m;
}

static void start_match(Game *g) {
    fill_cpu(g);
    for (int i = 0; i < NBOT; i++) g->bot[i].wins = 0;
    g->round = 1;
    g->matchWinner = -1;
    reset_round(g, 0);
    g->state = ST_COUNTDOWN;
    g->timer = COUNTDOWN_FRAMES;
}

static void bot_fall_start(Game *g, int i) {
    Bot *b = &g->bot[i];
    b->fall = 1;
    b->dashT = 0;
    sfx(g, SFX_FALL, 0);
    burst(g, b->x, b->y, 8, 500, COL_WHITE, pal_lite[i], 18);
    if (g->state == ST_PLAY) g->shk = imax(g->shk, 5);
}

static void bots_update(Game *g, const int32_t *eff, int control) {
    for (int i = 0; i < NBOT; i++) {
        Bot *b = &g->bot[i];
        if (!b->present) continue;
        if (b->fall) {
            if (b->fall < FALL_MAX) b->fall++;
            b->x += b->vx;
            b->y += b->vy;
            b->vx = b->vx * 250 / 256;
            b->vy = b->vy * 250 / 256;
            continue;
        }
        int m = control ? eff[i] : 0;
        int dx = ((m & M_RIGHT) ? 1 : 0) - ((m & M_LEFT) ? 1 : 0);
        int dy = ((m & M_DOWN) ? 1 : 0) - ((m & M_UP) ? 1 : 0);
        int acc = b->speed > 0 ? 46 : 30;
        if (dx || dy) {
            b->fx = dx;
            b->fy = dy;
            if (dx && dy) acc = acc * 181 / 256;
            b->vx += dx * acc;
            b->vy += dy * acc;
        }
        if ((m & M_DASH) && !(g->prevEff[i] & M_DASH) && b->cool == 0 && control) {
            int ddx = dx ? dx : b->fx, ddy = dy ? dy : b->fy;
            int imp = 1050;
            if (ddx && ddy) imp = imp * 181 / 256;
            b->vx += ddx * imp;
            b->vy += ddy * imp;
            b->dashT = 11;
            b->cool = b->speed > 0 ? 24 : 50;
            sfx(g, SFX_DASH, 0);
            for (int k = 0; k < 5; k++) {
                /* Draw the random numbers in a fixed order: the order C evaluates call arguments in is unspecified, and a
                 * different order on another compiler hands the values to other particles (a state hash that differs
                 * between peers built with different compilers). This is the order the Apple build always produced. */
                int r0 = rndr(g, 200), r1 = rndr(g, 120), r2 = rndr(g, 200), r3 = rndr(g, 120), r4 = rndr(g, 8);
                spawn(g, PK_PUFF, b->x, b->y, -ddx * (100 + r0) + (r1 - 60), -ddy * (100 + r2) + (r3 - 60), 12 + r4, COL_WHITE, 5 * SUB);
            }
        }
        /* friction (truncating division: no asymmetric drift) */
        {
            int fr = b->dashT > 0 ? 251 : 243;
            b->vx = b->vx * fr / 256;
            b->vy = b->vy * fr / 256;
        }
        {
            int sp2 = 2200;
            b->vx = iclamp(b->vx, -sp2 * 2, sp2 * 2);
            b->vy = iclamp(b->vy, -sp2 * 2, sp2 * 2);
        }
        b->x += b->vx;
        b->y += b->vy;
        if (b->dashT > 0) {
            b->dashT--;
            if ((g->frame & 1) == 0)
                spawn(g, PK_PUFF, b->x, b->y, 0, 0, 10, pal_lite[i], 6 * SUB);
        }
        if (b->cool > 0) b->cool--;
        if (b->hit > 0) b->hit--;
        if (b->shield > 0) b->shield--;
        if (b->speed > 0) {
            b->speed--;
            if ((g->frame & 3) == 0) {
                int r0 = rndr(g, 200), r1 = rndr(g, 200); /* fixed draw order, see the dash puff above */
                spawn(g, PK_DOT, b->x, b->y, r0 - 100, r1 - 100, 10, COL_PINK, 1);
            }
        }
        /* off the platform? */
        {
            int64_t ex = b->x - ARENA_CX * SUB, ey = b->y - ARENA_CY * SUB;
            int64_t lim = (int64_t)g->radius * SUB + 2 * SUB;
            if (ex * ex + ey * ey > lim * lim) bot_fall_start(g, i);
        }
    }
}

static int bot_mass(const Bot *b) { return b->shield > 0 ? 3 : 1; }

static void collisions(Game *g) {
    for (int i = 0; i < NBOT; i++)
        for (int j = i + 1; j < NBOT; j++) {
            Bot *a = &g->bot[i], *c = &g->bot[j];
            if (!a->present || !c->present || a->fall || c->fall) continue;
            int rr = BOT_R * 2 * SUB;
            int dx = c->x - a->x, dy = c->y - a->y;
            if (iabs(dx) >= rr || iabs(dy) >= rr) continue;
            int64_t d2 = (int64_t)dx * dx + (int64_t)dy * dy;
            if (d2 >= (int64_t)rr * rr) continue;
            int d = (int)isqrt64((uint64_t)d2);
            if (d == 0) {
                dx = SUB * (i + 1);
                dy = 0;
                d = dx;
            }
            int nx = dx * 256 / d, ny = dy * 256 / d;
            int ma = bot_mass(a), mc = bot_mass(c), tot = ma + mc;
            int ov = rr - d;
            a->x -= (nx * (ov * mc / tot)) / 256;
            a->y -= (ny * (ov * mc / tot)) / 256;
            c->x += (nx * (ov * ma / tot)) / 256;
            c->y += (ny * (ov * ma / tot)) / 256;
            int rvx = c->vx - a->vx, rvy = c->vy - a->vy;
            int vn = (int)(((int64_t)rvx * nx + (int64_t)rvy * ny) / 256);
            if (vn < 0) {
                int J = (-vn) * (256 + 232) / 256 * ma * mc / tot;
                a->vx -= (J * nx / 256) / ma;
                a->vy -= (J * ny / 256) / ma;
                c->vx += (J * nx / 256) / mc;
                c->vy += (J * ny / 256) / mc;
                int hit = -vn;
                if (hit > 160) {
                    a->hit = c->hit = 8;
                    int mx = (a->x + c->x) / 2, my = (a->y + c->y) / 2;
                    int s = hit / 140;
                    sfx(g, SFX_BUMP, s);
                    if (g->state == ST_PLAY || g->state == ST_ROUNDEND) g->shk = imax(g->shk, imin(s + 1, 9));
                    burst(g, mx, my, 4 + imin(s, 8), 420 + hit / 2, COL_WHITE, COL_CYAN, 12);
                    spawn(g, PK_RING, mx, my, 0, 520, 8, COL_WHITE, 3 * SUB);
                }
            }
            /* a dasher adds a hefty shove on top of the elastic exchange */
            if (a->dashT > 0) {
                c->vx += nx * 720 / 256 / mc;
                c->vy += ny * 720 / 256 / mc;
            }
            if (c->dashT > 0) {
                a->vx -= nx * 720 / 256 / ma;
                a->vy -= ny * 720 / 256 / ma;
            }
        }
}

static void powerups(Game *g) {
    if (g->state != ST_PLAY && g->state != ST_TITLE) return;
    if (!g->puActive) {
        if (g->playT >= g->puNext && g->radius > 40) {
            int ang = rndr(g, 16);
            int rr = rndr(g, imax(g->radius - 30, 8));
            g->puActive = 1;
            g->puType = rndr(g, 3);
            g->puX = (ARENA_CX + dcos(ang) * rr / 256) * SUB;
            g->puY = (ARENA_CY + dsin(ang) * rr / 256) * SUB;
            g->puT = 620;
            spawn(g, PK_RING, g->puX, g->puY, 0, 700, 14, COL_CYAN, 2 * SUB);
        }
        return;
    }
    if (--g->puT <= 0) {
        g->puActive = 0;
        g->puNext = g->playT + 240 + rndr(g, 160);
        return;
    }
    for (int i = 0; i < NBOT; i++) {
        Bot *b = &g->bot[i];
        if (!b->present || b->fall) continue;
        int64_t ex = b->x - g->puX, ey = b->y - g->puY;
        int64_t rr = (int64_t)(BOT_R + 8) * SUB;
        if (ex * ex + ey * ey > rr * rr) continue;
        g->puActive = 0;
        g->puNext = g->playT + 300 + rndr(g, 200);
        sfx(g, SFX_PICK, 0);
        burst(g, g->puX, g->puY, 12, 520, COL_WHITE, pal_lite[i], 16);
        if (g->puType == 0) b->shield = 420;
        else if (g->puType == 1) b->speed = 420;
        else {
            sfx(g, SFX_SHOCK, 0);
            g->shk = imax(g->shk, 10);
            spawn(g, PK_RING, b->x, b->y, 0, 1500, 22, COL_WHITE, 4 * SUB);
            spawn(g, PK_RING, b->x, b->y, 0, 1000, 26, COL_CYAN, 2 * SUB);
            for (int j = 0; j < NBOT; j++) {
                Bot *o = &g->bot[j];
                if (j == i || !o->present || o->fall) continue;
                int dx = o->x - b->x, dy = o->y - b->y;
                int64_t d2 = (int64_t)dx * dx + (int64_t)dy * dy;
                int64_t R = 80 * SUB;
                if (d2 >= R * R) continue;
                int d = (int)isqrt64((uint64_t)d2);
                if (d == 0) {
                    dx = SUB;
                    d = SUB;
                    dy = 0;
                }
                int push = 1700 - (int)((int64_t)d * 900 / R);
                o->vx += dx * 256 / d * push / 256 / bot_mass(o);
                o->vy += dy * 256 / d * push / 256 / bot_mass(o);
                o->hit = 10;
            }
        }
        break;
    }
}

static void shrink_arena(Game *g, int grace, int rate) {
    int over = g->playT - grace;
    if (over < 0) return;
    int want = ARENA_R0 - over / rate;
    if (want < 4) want = 4;
    if (want < g->radius) {
        g->radius = want;
        /* crumbling edge dust */
        for (int k = 0; k < 3; k++) {
            int a = rndr(g, 16);
            spawn(g, PK_DOT, (ARENA_CX + dcos(a) * g->radius / 256) * SUB, (ARENA_CY + dsin(a) * g->radius / 256) * SUB,
                  dcos(a) / 2, dsin(a) / 2 + 100, 14 + rndr(g, 8), COL_ICE_A, 2);
        }
    }
}

static void end_round(Game *g) {
    g->roundWinner = -1;
    for (int i = 0; i < NBOT; i++)
        if (g->bot[i].present && g->bot[i].fall == 0) g->roundWinner = i;
    if (g->roundWinner >= 0) {
        g->bot[g->roundWinner].wins++;
        g->jingle = 1;
        g->jingleT = 0;
        burst(g, g->bot[g->roundWinner].x, g->bot[g->roundWinner].y, 18, 700, COL_WHITE, pal_lite[g->roundWinner], 22);
    }
    g->state = ST_ROUNDEND;
    g->timer = ROUNDEND_FRAMES;
}

static void win_match(Game *g, int w) {
    g->matchWinner = w;
    g->state = ST_WINNER;
    g->timer = 0;
    g->jingle = 2;
    g->jingleT = 0;
    for (int k = 0; k < 70; k++) {
        static const uint16_t cc[6] = {RGB(255, 84, 100), RGB(64, 156, 255), RGB(52, 214, 140), RGB(184, 112, 255),
                                       RGB(255, 255, 255), RGB(90, 230, 255)};
        int r0 = rndr(g, SCR_W), r1 = rndr(g, 200), r2 = rndr(g, 400), r3 = rndr(g, 200), r4 = rndr(g, 120), r5 = rndr(g, 6); /* fixed draw order */
        spawn(g, PK_CONFETTI, r0 * SUB, -r1 * SUB, r2 - 200, r3, 200 + r4, cc[r5], 1);
    }
}

static void sim(Game *g, const int32_t raw[NBOT]) {
    int32_t eff[NBOT];
    g->frame++;
    voices_tick(g);
    jingle_tick(g);

    for (int i = 0; i < NBOT; i++) eff[i] = raw[i];
    int startPress[NBOT], selPress[NBOT];
    for (int i = 0; i < NBOT; i++) {
        startPress[i] = (raw[i] & M_START) && !(g->prevRaw[i] & M_START);
        selPress[i] = (raw[i] & M_SELECT) && !(g->prevRaw[i] & M_SELECT);
    }

    switch (g->state) {
    case ST_TITLE: {
        int starting = 0;
        for (int i = 0; i < NBOT; i++) {
            if (startPress[i]) {
                if (!g->joined[i]) {
                    g->joined[i] = 1;
                    sfx(g, SFX_JOIN, 0);
                    burst(g, (60 + i * 66) * SUB, 190 * SUB, 10, 500, COL_WHITE, pal_lite[i], 16);
                } else {
                    starting = 1;
                }
            }
            if (selPress[i] && g->joined[i]) g->joined[i] = 0;
        }
        for (int i = 0; i < NBOT; i++) eff[i] = ai_mask(g, i);
        g->playT++;
        shrink_arena(g, 150, 14);
        bots_update(g, eff, 1);
        collisions(g);
        powerups(g);
        if (alive_count(g) <= 1) {
            if (++g->demoT > 80) {
                g->demoT = 0;
                reset_round(g, 1);
            }
        }
        if (starting) {
            g->demoT = 0;
            start_match(g);
            sfx(g, SFX_GO, 0);
        }
        break;
    }
    case ST_COUNTDOWN: {
        bots_update(g, eff, 0);
        int t = g->timer;
        if (t % 60 == 0 && t > 0) sfx(g, SFX_BEEP, 0);
        if (--g->timer <= 0) {
            g->state = ST_PLAY;
            g->goT = 40;
            sfx(g, SFX_GO, 0);
        }
        break;
    }
    case ST_PLAY: {
        if (g->goT > 0) g->goT--;
        g->playT++;
        shrink_arena(g, GRACE_FRAMES, 8);
        for (int i = 0; i < NBOT; i++)
            if (is_cpu(g, i)) eff[i] = ai_mask(g, i);
        bots_update(g, eff, 1);
        collisions(g);
        powerups(g);
        if (present_count(g) >= 2 && alive_count(g) <= 1) end_round(g);
        break;
    }
    case ST_ROUNDEND: {
        bots_update(g, eff, 0);
        collisions(g);
        if (g->roundWinner >= 0) g->bot[g->roundWinner].cheer++;
        if (--g->timer <= 0) {
            int w = g->roundWinner;
            if (w >= 0 && g->bot[w].wins >= WINS_NEEDED) {
                win_match(g, w);
            } else {
                g->round++;
                reset_round(g, 0);
                g->state = ST_COUNTDOWN;
                g->timer = COUNTDOWN_FRAMES - 60;
            }
        }
        break;
    }
    default: { /* ST_WINNER */
        g->timer++;
        if (g->matchWinner >= 0) g->bot[g->matchWinner].cheer++;
        if ((g->timer & 7) == 0) {
            static const uint16_t cc[6] = {RGB(255, 84, 100), RGB(64, 156, 255), RGB(52, 214, 140),
                                           RGB(184, 112, 255), RGB(255, 255, 255), RGB(90, 230, 255)};
            int r0 = rndr(g, SCR_W), r1 = rndr(g, 300), r2 = rndr(g, 200), r3 = rndr(g, 6); /* fixed draw order */
            spawn(g, PK_CONFETTI, r0 * SUB, -10 * SUB, r1 - 150, r2, 220, cc[r3], 1);
        }
        {
            int back = 0;
            for (int i = 0; i < NBOT; i++)
                if (startPress[i]) back = 1;
            if ((g->timer > 100 && back) || g->timer > 1500) {
                for (int i = 0; i < NBOT; i++) {
                    g->bot[i].wins = 0;
                    if (is_cpu(g, i)) g->joined[i] = 0;
                }
                g->state = ST_TITLE;
                g->demoT = 0;
                reset_round(g, 1);
            }
        }
        break;
    }
    }

    particles_tick(g);
    if (g->shk > 0) {
        g->shx = rndr(g, 2 * g->shk + 1) - g->shk;
        g->shy = rndr(g, 2 * g->shk + 1) - g->shk;
        if ((g->frame & 1) == 0) g->shk--;
    } else {
        g->shx = g->shy = 0;
    }
    for (int i = 0; i < NBOT; i++) {
        g->prevRaw[i] = raw[i];
        g->prevEff[i] = eff[i];
    }
}

/* ------------------------------------------------------------------ */
/* Rendering                                                           */
/* ------------------------------------------------------------------ */

static void draw_background(const Game *g) {
    int scroll = g->frame / 3;
    for (int y = 0; y < SCR_H; y++) {
        int r = 34 - (y * 22) / SCR_H, gg = 16 - (y * 8) / SCR_H, b = 80 - (y * 36) / SCR_H;
        uint16_t base = RGB(r, gg, b);
        uint16_t alt = RGB(r + 7, gg + 4, b + 12);
        for (int x = 0; x < SCR_W; x++) fb[y * SCR_W + x] = (((x + y + scroll) >> 5) & 1) ? alt : base;
    }
    /* stars */
    for (int i = 0; i < 56; i++) {
        int sx = (i * 61 + (i * i) % 17 * 13) % SCR_W;
        int sy = ((i * 37 + (i * i) % 23 * 7) + g->frame / (2 + (i & 3))) % SCR_H;
        int tw = ((g->frame + i * 5) & 31) < 3;
        putpx(sx, sy, tw ? COL_WHITE : RGB(150, 140, 230));
        if (i % 7 == 0) {
            putpx(sx + 1, sy, RGB(110, 100, 200));
            putpx(sx, sy + 1, RGB(110, 100, 200));
        }
    }
}

static void draw_platform(const Game *g, int ox, int oy) {
    int R = g->radius, cx = ARENA_CX + ox, cy = ARENA_CY + oy;
    if (R < 2) return;
    int danger = (g->state == ST_PLAY && g->playT > GRACE_FRAMES - 90) || g->state == ST_TITLE;
    uint16_t rimA = COL_RIM_LITE;
    if (danger && ((g->frame >> 3) & 1) && g->state == ST_PLAY) rimA = RGB(255, 190, 215);
    /* drop shadow on the void */
    disc_mix(cx + 4, cy + 14, R, COL_BLACK, 14);
    /* slab side: stacked discs give a chunky edge */
    for (int k = 10; k >= 1; k--) disc(cx, cy + k, R, k > 6 ? COL_SIDE_DK : (k > 2 ? COL_SIDE : RGB(96, 138, 206)));
    /* top surface */
    int Rr = (R - 3) * (R - 3), Rm = (R - 6) * (R - 6);
    for (int dy = -R; dy <= R; dy++) {
        int w = span_w(R, dy);
        if (w < 0) continue;
        int y = cy + dy;
        if ((unsigned)y >= SCR_H) continue;
        for (int dx = -w; dx <= w; dx++) {
            int x = cx + dx;
            if ((unsigned)x >= SCR_W) continue;
            int d = dx * dx + dy * dy;
            uint16_t c;
            int tx = (dx + 400) / 20, ty = (dy + 400) / 20;
            c = ((tx + ty) & 1) ? COL_ICE_A : COL_ICE_B;
            if (d > Rr) c = (dy < -R / 3) ? rimA : COL_RIM_MID;
            else if (d > Rm) c = COL_ICE_LINE;
            else {
                int a = d, rings = 0;
                if (a > 34 * 34 - 34 && a < 36 * 36 + 36) rings = 1;
                if (a > 67 * 67 - 67 && a < 69 * 69 + 69) rings = 1;
                if (rings) c = COL_ICE_LINE;
                if (a < 4 * 4) c = COL_WHITE;
            }
            fb[y * SCR_W + x] = c;
        }
    }
    /* chasing rim lights */
    if (R > 30) {
        for (int k = 0; k < 16; k++) {
            int lx = cx + dcos(k) * (R - 5) / 256, ly = cy + dsin(k) * (R - 5) / 256;
            int on = ((k - g->frame / 5) & 3) == 0;
            if (on) {
                rect(lx - 1, ly - 1, 3, 3, (k & 1) ? COL_PINK : COL_CYAN);
                putpx(lx, ly, COL_WHITE);
            } else {
                rect(lx, ly, 2, 2, RGB(70, 108, 188));
            }
        }
    }
}

static void draw_shadow(const Game *g, int sx, int sy, int r, int ox, int oy) {
    int R = g->radius;
    for (int dy = -r; dy <= r; dy++) {
        int w = span_w(r, dy);
        if (w < 0) continue;
        int y = sy + 4 + dy;
        for (int dx = -w; dx <= w; dx++) {
            int x = sx + 3 + dx;
            int ex = x - (ARENA_CX + ox), ey = y - (ARENA_CY + oy);
            if (ex * ex + ey * ey <= R * R + R) putpx_mix(x, y, COL_NAVY, 14);
        }
    }
}

static void draw_bot(const Game *g, int i, int sx, int sy, int r, int fade) {
    const Bot *b = &g->bot[i];
    uint16_t base = pal_base[i], lite = pal_lite[i], dark = pal_dark[i];
    uint16_t bump = COL_RIM_LITE, bumpdk = RGB(168, 182, 224);
    if (b->hit > 4) {
        base = lite;
        bump = COL_WHITE;
    }
    if (b->dashT > 0) {
        bump = RGB(255, 200, 230);
        base = lite;
    }
    disc(sx, sy, r + 1, COL_NAVY);
    disc_shaded(sx, sy, r, bump, COL_WHITE, bumpdk);
    int ri = r - 3;
    if (ri < 2) ri = 2;
    disc_shaded(sx, sy, ri, base, lite, dark);
    if (r >= 6) {
        /* visor facing the heading */
        int k = r / 9 < 1 ? 1 : r / 9;
        int vx = sx + b->fx * 2 * k, vy = sy + b->fy * 2 * k - k;
        rect(vx - 4 * k, vy - 2 * k, 9 * k, 5 * k, COL_NAVY);
        rect(vx - 3 * k, vy - k, 7 * k, 3 * k, RGB(40, 36, 100));
        int blink = (g->frame + i * 37) % 150 < 4;
        if (!blink) {
            rect(vx - 3 * k, vy - k, 2 * k, 2 * k, COL_CYAN);
            rect(vx + 2 * k, vy - k, 2 * k, 2 * k, COL_CYAN);
        }
        /* glint */
        putpx(sx - ri / 2, sy - ri / 2 - 1, COL_WHITE);
        putpx(sx - ri / 2 + 1, sy - ri / 2 - 1, COL_WHITE);
        /* bumper studs */
        putpx(sx - r + 1, sy, bumpdk);
        putpx(sx + r - 1, sy, bumpdk);
        putpx(sx, sy + r - 1, bumpdk);
        putpx(sx, sy - r + 1, bump);
    }
    if (fade > 0) disc_mix(sx, sy, r + 1, COL_NAVY, fade);
    if (b->shield > 0 && fade == 0) {
        int blinkoff = b->shield < 90 && ((g->frame >> 2) & 1);
        if (!blinkoff) {
            int pr = r + 4 + ((g->frame >> 3) & 1);
            ring_mix(sx, sy, pr, 2, COL_CYAN, 22);
            ring_mix(sx, sy, pr + 1, 1, COL_WHITE, 10);
        }
    }
}

static void draw_bots(const Game *g, int ox, int oy) {
    int order[NBOT], n = 0;
    for (int i = 0; i < NBOT; i++)
        if (g->bot[i].present) order[n++] = i;
    for (int a = 1; a < n; a++) { /* insertion sort by y (stable, deterministic) */
        int v = order[a], k = a - 1;
        while (k >= 0 && g->bot[order[k]].y > g->bot[v].y) {
            order[k + 1] = order[k];
            k--;
        }
        order[k + 1] = v;
    }
    for (int q = 0; q < n; q++) {
        int i = order[q];
        const Bot *b = &g->bot[i];
        int sx = (b->x >> 8) + ox, sy = (b->y >> 8) + oy;
        if (b->fall) continue;
        int hop = 0;
        if (b->cheer > 0) hop = tri(b->cheer * 2, 36) / 2;
        draw_shadow(g, sx, sy, BOT_R - hop / 4, ox, oy);
        draw_bot(g, i, sx, sy - hop, BOT_R, 0);
        /* dash cooldown pip bar */
        if (b->cool > 0 && g->state == ST_PLAY) {
            int full = 50, w = 14 - (b->cool * 14) / full;
            rect(sx - 7, sy + BOT_R + 3, 14, 2, COL_NAVY);
            rect(sx - 7, sy + BOT_R + 3, w, 2, pal_lite[i]);
        }
    }
    /* fallers are drawn over the slab, shrinking into the void */
    for (int i = 0; i < NBOT; i++) {
        const Bot *b = &g->bot[i];
        if (!b->present || !b->fall) continue;
        int sx = (b->x >> 8) + ox, sy = (b->y >> 8) + oy + b->fall / 2 + (b->fall * b->fall) / 40;
        int r = (BOT_R * (FALL_MAX - b->fall)) / FALL_MAX;
        if (r >= 2) draw_bot(g, i, sx, sy, r, imin(30, b->fall * 32 / FALL_MAX + 4));
    }
}

static void draw_powerup(const Game *g, int ox, int oy) {
    if (!g->puActive) return;
    if (g->puT < 120 && ((g->frame >> 2) & 1)) return;
    int sx = (g->puX >> 8) + ox, sy = (g->puY >> 8) + oy;
    int bob = tri(g->frame, 40) / 4;
    disc_mix(sx + 2, sy + 5, 8, COL_NAVY, 14);
    disc(sx, sy - bob, 9, COL_WHITE);
    disc(sx, sy - bob, 7, RGB(44, 30, 110));
    if (g->puType == 0) bits(sx - 2, sy - bob - 3, spr_shield, 6, 5, COL_CYAN);
    else if (g->puType == 1) {
        bits(sx - 3, sy - bob - 3, spr_bolt, 7, 6, COL_PINK);
    } else bits(sx - 2, sy - bob - 3, spr_star, 7, 5, COL_WHITE);
    ring_mix(sx, sy - bob, 11 + (g->frame >> 4 & 1), 1, COL_WHITE, 16);
}

static void draw_particles(const Game *g, int ox, int oy) {
    for (int i = 0; i < NPART; i++) {
        const Part *p = &g->part[i];
        if (p->life <= 0) continue;
        int x = (p->x >> 8) + ox, y = (p->y >> 8) + oy;
        switch (p->kind) {
        case PK_DOT: {
            int s = p->life < 4 ? 1 : p->size;
            rect(x, y, s, s, (uint16_t)p->col);
            break;
        }
        case PK_RING: ring_mix(x, y, p->size >> 8, 2, (uint16_t)p->col, imin(p->life * 4, 28)); break;
        case PK_CONFETTI:
            if ((p->life >> 2) & 1) rect(x, y, 3, 2, (uint16_t)p->col);
            else rect(x, y, 2, 3, (uint16_t)p->col);
            break;
        default: {
            int r = p->size >> 8;
            if (r >= 1) disc_mix(x, y, r, (uint16_t)p->col, imin(p->life * 3, 20));
            break;
        }
        }
    }
}

static void mini_bot(const Game *g, int i, int cx, int cy, int r) {
    (void)g;
    disc(cx, cy, r + 1, COL_NAVY);
    disc_shaded(cx, cy, r, COL_RIM_LITE, COL_WHITE, RGB(168, 182, 224));
    disc_shaded(cx, cy, r - 2 > 1 ? r - 2 : 1, pal_base[i], pal_lite[i], pal_dark[i]);
    if (r >= 6) {
        rect(cx - 3, cy - 2, 7, 3, COL_NAVY);
        rect(cx - 2, cy - 1, 2, 1, COL_CYAN);
        rect(cx + 1, cy - 1, 2, 1, COL_CYAN);
    }
}

static void draw_hud(const Game *g) {
    int shown = 0;
    for (int i = 0; i < NBOT; i++)
        if (g->bot[i].present) shown++;
    if (!shown) return;
    int slotw = 76, gap = 4;
    int x0 = (SCR_W - (NBOT * slotw + (NBOT - 1) * gap)) / 2;
    for (int i = 0; i < NBOT; i++) {
        const Bot *b = &g->bot[i];
        if (!b->present) continue;
        int x = x0 + i * (slotw + gap), y = 3;
        int out = b->fall != 0;
        rect_mix(x, y, slotw, 21, COL_NAVY, 26);
        rect(x, y, slotw, 1, out ? RGB(70, 64, 120) : pal_base[i]);
        rect(x, y + 20, slotw, 1, out ? RGB(70, 64, 120) : pal_dark[i]);
        mini_bot(g, i, x + 11, y + 11, 7);
        if (out) disc_mix(x + 11, y + 11, 8, COL_NAVY, 20);
        char t[4];
        seat_name(g, i, t);
        text(x + 24, y + 4, t, 1, out ? RGB(120, 112, 170) : pal_lite[i]);
        for (int k = 0; k < WINS_NEEDED; k++) {
            int px_ = x + 28 + k * 11, py = y + 14;
            disc(px_, py, 4, COL_NAVY);
            if (b->wins > k) {
                disc(px_, py, 3, pal_base[i]);
                putpx(px_ - 1, py - 1, COL_WHITE);
            } else {
                disc(px_, py, 3, RGB(52, 46, 104));
            }
        }
        if (b->shield > 0) bits(x + 60, y + 4, spr_shield, 6, 5, COL_CYAN);
        if (b->speed > 0) bits(x + 60, y + 11, spr_bolt, 7, 6, COL_PINK);
    }
}

static void darken(int num) { /* num/4 of original brightness kept: 0..4 */
    for (int i = 0; i < SCR_W * SCR_H; i++) {
        uint16_t c = fb[i];
        if (num == 3) fb[i] = (uint16_t)((((c >> 1) & 0x7BEF) + ((c >> 2) & 0x39E7)));
        else if (num == 2) fb[i] = (uint16_t)((c >> 1) & 0x7BEF);
        else fb[i] = (uint16_t)((c >> 2) & 0x39E7);
    }
}

static void panel(int x, int y, int w, int h, uint16_t border) {
    rect_mix(x, y, w, h, COL_NAVY, 26);
    rect(x, y, w, 1, border);
    rect(x, y + h - 1, w, 1, border);
    rect(x, y, 1, h, border);
    rect(x + w - 1, y, 1, h, border);
}

static void draw_title(const Game *g) {
    darken(2);
    rect_mix(0, 6, SCR_W, 100, COL_NAVY, 20);
    rect(0, 6, SCR_W, 1, RGB(70, 64, 140));
    rect(0, 105, SCR_W, 1, RGB(70, 64, 140));
    /* logo, two lines, per-letter colour + wave */
    static const char *l1 = "BUMPER", *l2 = "BASH";
    const char *lines[2] = {l1, l2};
    int s = 6;
    for (int ln = 0; ln < 2; ln++) {
        int n = (int)strlen(lines[ln]);
        int w = n * 6 * s - s;
        int x = (SCR_W - w) / 2, y = 12 + ln * 46;
        for (int k = 0; k < n; k++) {
            int idx = (k + ln * 2) & 3;
            int bob = tri(g->frame * 2 + k * 14 + ln * 20, 60) / 6 - 2;
            char ch[2] = {lines[ln][k], 0};
            int gx = x + k * 6 * s, gy = y - bob;
            text(gx + 3, gy + 5, ch, s, COL_BLACK);
            text_o(gx, gy, ch, s, pal_base[idx], COL_NAVY);
        }
    }
    text_c(SCR_W / 2, 112, "COUCH ARENA FOR 1-4 PLAYERS", 1, COL_WHITE, COL_NAVY);
    /* join cards */
    for (int i = 0; i < NBOT; i++) {
        int x = 10 + i * 78, y = 128, w = 72, h = 76;
        int on = g->joined[i];
        panel(x, y, w, h, on ? pal_base[i] : RGB(70, 64, 140));
        if (on) {
            int hop = tri(g->frame * 3 + i * 17, 40) / 4;
            disc_mix(x + w / 2, y + 50, 9, COL_BLACK, 12);
            mini_bot(g, i, x + w / 2, y + 38 - hop, 13);
        } else {
            disc(x + w / 2, y + 38, 14, RGB(40, 34, 90));
            disc(x + w / 2, y + 38, 12, RGB(30, 24, 74));
        }
        char t[8] = {'P', (char)('1' + i), 0};
        text_c(x + w / 2, y + 6, t, 2, on ? pal_lite[i] : RGB(130, 122, 190), COL_NAVY);
        if (on) text_c(x + w / 2, y + 62, "READY!", 1, COL_WHITE, COL_NAVY);
        else if ((g->frame >> 4) & 1) text_c(x + w / 2, y + 62, "PRESS START", 1, RGB(200, 196, 255), COL_NAVY);
        else text_c(x + w / 2, y + 62, "TO JOIN", 1, RGB(200, 196, 255), COL_NAVY);
    }
    if (joined_count(g) >= 2) {
        if ((g->frame >> 4) & 1)
            text_c(SCR_W / 2, 212, "JOINED PLAYERS: PRESS START TO GO", 1, COL_WHITE, COL_NAVY);
    } else if (joined_count(g) == 1) {
        text_c(SCR_W / 2, 212, "PRESS START AGAIN TO PLAY THE CPU", 1, COL_WHITE, COL_NAVY);
    } else {
        text_c(SCR_W / 2, 212, "1 TO 4 PLAYERS - PRESS START TO JOIN", 1, COL_WHITE, COL_NAVY);
    }
    text_c(SCR_W / 2, 226, "D-PAD MOVE  B DASH  LAST BOT STANDING WINS", 1, RGB(170, 164, 240), COL_NAVY);
}

static void draw_countdown(const Game *g) {
    int t = g->timer;
    if (t <= 0) return;
    int sec = (t + 59) / 60, ph = 59 - ((t - 1) % 60);
    char ch[2] = {(char)('0' + sec), 0};
    int s = 14 - ph / 12;
    uint16_t c = sec == 1 ? COL_PINK : (sec == 2 ? COL_CYAN : COL_WHITE);
    int w = text_w(ch, s);
    text_o(SCR_W / 2 - w / 2, 96 - (s * 7) / 2 + 26, ch, s, c, COL_NAVY);
    char rt[16] = {'R', 'O', 'U', 'N', 'D', ' ', (char)('0' + imin(g->round, 9)), 0};
    text_c(SCR_W / 2, 36, rt, 2, COL_WHITE, COL_NAVY);
    for (int i = 0; i < NBOT; i++) {
        const Bot *b = &g->bot[i];
        if (!b->present) continue;
        char tag[4];
        seat_name(g, i, tag);
        int bob = tri(g->frame * 2 + i * 9, 30) / 5;
        int sx = (b->x >> 8) + g->shx, sy = (b->y >> 8) + g->shy;
        text_c(sx, sy - 28 - bob, tag, 1, pal_lite[i], COL_NAVY);
        bits(sx - 2, sy - 18 - bob, (const uint8_t[]){0x1F, 0x0E, 0x04}, 3, 5, pal_lite[i]);
    }
}

static void draw_play_overlay(const Game *g) {
    if (g->goT > 0) {
        int s = 6 + (g->goT > 30 ? (g->goT - 30) / 3 : 0);
        text_c(SCR_W / 2, 100 - s * 3, "GO!", s, COL_WHITE, COL_NAVY);
        for (int i = 0; i < NBOT; i++) {
            if (!g->bot[i].present) continue;
            char tag[4];
            seat_name(g, i, tag);
            text_c((g->bot[i].x >> 8) + g->shx, (g->bot[i].y >> 8) + g->shy - 24, tag, 1, pal_lite[i], COL_NAVY);
        }
    }
}

static void draw_roundend(const Game *g) {
    char t[32];
    uint16_t c = COL_WHITE;
    if (g->roundWinner >= 0) {
        seat_name(g, g->roundWinner, t);
        memcpy(t + strlen(t), " SCORES!", 9);
        c = pal_lite[g->roundWinner];
    } else {
        memcpy(t, "DRAW!", 6);
    }
    int pop = imin(g->timer > ROUNDEND_FRAMES - 10 ? ROUNDEND_FRAMES - g->timer : 10, 10);
    int s = 2 + (pop >= 10 ? 1 : 0);
    (void)s;
    rect_mix(0, 86, SCR_W, 46, COL_NAVY, 22);
    rect(0, 86, SCR_W, 1, c);
    rect(0, 131, SCR_W, 1, c);
    text_c(SCR_W / 2, 99, t, 3, c, COL_NAVY);
}

static void draw_winner(const Game *g) {
    darken(3);
    int w = g->matchWinner;
    panel(40, 52, 240, 152, w >= 0 ? pal_base[w] : COL_WHITE);
    if (w < 0) return;
    char t[16] = {'P', (char)('1' + w), ' ', 'W', 'I', 'N', 'S', '!', 0};
    int bob = tri(g->timer * 3, 40) / 2;
    for (int k = 0; k < 16; k++) {
        int a = k + g->timer / 5;
        int hx = SCR_W / 2 + dcos(a) * 46 / 256, hy = 112 + dsin(a) * 40 / 256;
        rect(hx - 1, hy - 1, 3, 3, (k & 1) ? COL_CYAN : COL_PINK);
        putpx(hx, hy, COL_WHITE);
    }
    disc_mix(SCR_W / 2, 140, 20, COL_BLACK, 12);
    draw_bot(g, w, SCR_W / 2, 112 - bob + 6, 26, 0);
    if (is_cpu(g, w)) memcpy(t, "CPU WINS!", 10);
    text_c(SCR_W / 2, 62, t, 3, pal_lite[w], COL_NAVY);
    for (int i = 0; i < NBOT; i++) {
        if (!g->bot[i].present) continue;
        int x = 70 + i * 52;
        mini_bot(g, i, x + 12, 158, 7);
        for (int k = 0; k < WINS_NEEDED; k++) {
            int qx = x + 4 + k * 9, qy = 172;
            disc(qx, qy, 3, COL_NAVY);
            disc(qx, qy, 2, g->bot[i].wins > k ? pal_base[i] : RGB(52, 46, 104));
        }
    }
    if (g->timer > 100 && ((g->frame >> 4) & 1)) text_c(SCR_W / 2, 188, "START: BACK TO LOBBY", 1, COL_WHITE, COL_NAVY);
}

static void render(const Game *g) {
    int ox = g->shx, oy = g->shy;
    draw_background(g);
    draw_platform(g, ox, oy);
    draw_powerup(g, ox, oy);
    if (g->state != ST_WINNER) draw_bots(g, ox, oy);
    draw_particles(g, ox, oy);
    switch (g->state) {
    case ST_TITLE: draw_title(g); break;
    case ST_COUNTDOWN:
        draw_hud(g);
        draw_countdown(g);
        break;
    case ST_PLAY:
        draw_hud(g);
        draw_play_overlay(g);
        break;
    case ST_ROUNDEND:
        draw_hud(g);
        draw_roundend(g);
        break;
    default:
        draw_winner(g);
        draw_particles(g, 0, 0);
        break;
    }
}

/* ------------------------------------------------------------------ */
/* libretro entry points                                               */
/* ------------------------------------------------------------------ */

static retro_environment_t env_cb;
static retro_video_refresh_t video_cb;
static retro_audio_sample_batch_t audio_batch_cb;
static retro_input_poll_t poll_cb;
static retro_input_state_t input_cb;
static int16_t audio_buf[AUDIO_SPF * 2];

RETRO_API unsigned retro_api_version(void) { return RETRO_API_VERSION; }

RETRO_API void retro_set_environment(retro_environment_t cb) {
    env_cb = cb;
    bool yes = true;
    if (cb) cb(RETRO_ENVIRONMENT_SET_SUPPORT_NO_GAME, &yes);
}
RETRO_API void retro_set_video_refresh(retro_video_refresh_t cb) { video_cb = cb; }
RETRO_API void retro_set_audio_sample(retro_audio_sample_t cb) { (void)cb; }
RETRO_API void retro_set_audio_sample_batch(retro_audio_sample_batch_t cb) { audio_batch_cb = cb; }
RETRO_API void retro_set_input_poll(retro_input_poll_t cb) { poll_cb = cb; }
RETRO_API void retro_set_input_state(retro_input_state_t cb) { input_cb = cb; }

RETRO_API void retro_init(void) { game_init(&G); }
RETRO_API void retro_deinit(void) {}

RETRO_API void retro_get_system_info(struct retro_system_info *info) {
    memset(info, 0, sizeof(*info));
    info->library_name = "Parlor Originals";
    info->library_version = "1.1.0";
    info->valid_extensions = "";
    info->need_fullpath = false;
    info->block_extract = false;
}

RETRO_API void retro_get_system_av_info(struct retro_system_av_info *info) {
    memset(info, 0, sizeof(*info));
    info->geometry.base_width = SCR_W;
    info->geometry.base_height = SCR_H;
    info->geometry.max_width = SCR_W;
    info->geometry.max_height = SCR_H;
    info->geometry.aspect_ratio = 4.0f / 3.0f;
    info->timing.fps = 60.0;
    info->timing.sample_rate = 44100.0;
}

RETRO_API void retro_set_controller_port_device(unsigned port, unsigned device) {
    (void)port;
    (void)device;
}

RETRO_API void retro_reset(void) { game_init(&G); }

RETRO_API bool retro_load_game(const struct retro_game_info *game) {
    (void)game; /* content-less: any content is ignored */
    int fmt = RETRO_PIXEL_FORMAT_RGB565;
    if (env_cb && !env_cb(RETRO_ENVIRONMENT_SET_PIXEL_FORMAT, &fmt)) return false;
    if (env_cb) {
        static const struct retro_input_descriptor desc[] = {
#define PORTDESC(p)                                                                                  \
    {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_UP, "Up"},                                    \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_DOWN, "Down"},                            \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_LEFT, "Left"},                            \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_RIGHT, "Right"},                          \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_B, "Dash"},                               \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_A, "Dash"},                               \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_START, "Join / Start"},                   \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_SELECT, "Leave"},
            PORTDESC(0) PORTDESC(1) PORTDESC(2) PORTDESC(3){0, 0, 0, 0, NULL}};
        env_cb(RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS, (void *)desc);
    }
    game_init(&G);
    return true;
}

RETRO_API bool retro_load_game_special(unsigned type, const struct retro_game_info *info, size_t num) {
    (void)type;
    (void)info;
    (void)num;
    return false;
}

RETRO_API void retro_unload_game(void) {}
RETRO_API unsigned retro_get_region(void) { return RETRO_REGION_NTSC; }

RETRO_API void retro_run(void) {
    int32_t in[NBOT];
    if (poll_cb) poll_cb();
    for (int p = 0; p < NBOT; p++) {
        int32_t m = 0;
        if (input_cb)
            for (int id = 0; id < 12; id++)
                if (input_cb((unsigned)p, RETRO_DEVICE_JOYPAD, 0, (unsigned)id)) m |= (1 << id);
        in[p] = m;
    }
    sim(&G, in);
    render(&G);
    audio_frame(&G, audio_buf);
    if (video_cb) video_cb(fb, SCR_W, SCR_H, SCR_W * 2);
    if (audio_batch_cb) audio_batch_cb(audio_buf, AUDIO_SPF);
}

RETRO_API size_t retro_serialize_size(void) { return sizeof(Game); }

RETRO_API bool retro_serialize(void *data, size_t size) {
    if (size < sizeof(Game)) return false;
    memcpy(data, &G, sizeof(Game));
    return true;
}

RETRO_API bool retro_unserialize(const void *data, size_t size) {
    if (size < sizeof(Game)) return false;
    Game tmp;
    memcpy(&tmp, data, sizeof(Game));
    if (tmp.magic != MAGIC) return false;
    G = tmp;
    return true;
}

RETRO_API void retro_cheat_reset(void) {}
RETRO_API void retro_cheat_set(unsigned index, bool enabled, const char *code) {
    (void)index;
    (void)enabled;
    (void)code;
}
RETRO_API void *retro_get_memory_data(unsigned id) {
    (void)id;
    return NULL;
}
RETRO_API size_t retro_get_memory_size(unsigned id) {
    (void)id;
    return 0;
}
