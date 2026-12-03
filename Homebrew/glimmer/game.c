// SPDX-License-Identifier: AGPL-3.0-or-later
#include "game.h"
#include "font5x7.h"
#include "synth_struct.h"
#include <string.h>

/* ---- pixel format -------------------------------------------------------------------------------------------- */
#ifdef GD_FMT_N64   /* RGBA5551, big endian */
#define PACK(r, g, b) ((uint16_t)((((r) >> 3) << 11) | (((g) >> 3) << 6) | (((b) >> 3) << 1) | 1))
#else               /* BGR555 with the top bit set (PlayStation, PSP 5551, DS) */
#define PACK(r, g, b) ((uint16_t)(((r) >> 3) | (((g) >> 3) << 5) | (((b) >> 3) << 10) | 0x8000))
#endif

#define MAXW 512
#define MAXH 288
static uint16_t bg[MAXW * MAXH];     /* pre-rendered backdrop, copied every frame */
static int W, H, SC;                 /* size and a 8.8 scale relative to a 320 pixel wide screen */
static int HX, HY, PY, LS;           /* vanishing point, player row, lane spacing at the player */
#define U(n) (((n) * SC + 128) >> 8)

static uint16_t *fbp; static int pitch;
static uint32_t rng_s = 0x1234567u;
static unsigned rnd(void) { rng_s = rng_s * 1664525u + 1013904223u; return rng_s >> 8; }

/* ---- drawing primitives -------------------------------------------------------------------------------------- */
static void hspan(uint16_t *buf, int stride, int x0, int x1, int y, uint16_t c) {
    if (y < 0 || y >= H) return;
    if (x0 < 0) x0 = 0;
    if (x1 > W - 1) x1 = W - 1;
    uint16_t *p = buf + y * stride;
    for (int x = x0; x <= x1; x++) p[x] = c;
}
static void rect(uint16_t *buf, int stride, int x, int y, int w, int h, uint16_t c) {
    for (int j = 0; j < h; j++) hspan(buf, stride, x, x + w - 1, y + j, c);
}
static int isqrt(int v) { int r = 0; while ((r + 1) * (r + 1) <= v) r++; return r; }
static void disc(uint16_t *buf, int stride, int cx, int cy, int r, uint16_t c) {
    for (int dy = -r; dy <= r; dy++) { int dx = isqrt(r * r - dy * dy); hspan(buf, stride, cx - dx, cx + dx, cy + dy, c); }
}
static void diamond(uint16_t *buf, int stride, int cx, int cy, int rx, int ry, uint16_t c) {
    for (int dy = -ry; dy <= ry; dy++) { int a = dy < 0 ? -dy : dy; int dx = rx * (ry - a) / (ry ? ry : 1); hspan(buf, stride, cx - dx, cx + dx, cy + dy, c); }
}
static void tri_up(uint16_t *buf, int stride, int cx, int top, int h, int hw, uint16_t c) {
    for (int j = 0; j < h; j++) { int dx = hw * j / (h ? h : 1); hspan(buf, stride, cx - dx, cx + dx, top + j, c); }
}
static void line(uint16_t *buf, int stride, int x0, int y0, int x1, int y1, uint16_t c) {
    int dx = x1 > x0 ? x1 - x0 : x0 - x1, sx = x0 < x1 ? 1 : -1;
    int dy = y1 > y0 ? y0 - y1 : y1 - y0, sy = y0 < y1 ? 1 : -1;
    int err = dx + dy;
    for (;;) {
        if (x0 >= 0 && x0 < W && y0 >= 0 && y0 < H) buf[y0 * stride + x0] = c;
        if (x0 == x1 && y0 == y1) break;
        int e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
    }
}
static const unsigned char *glyph(char c) {
    for (unsigned i = 0; i < sizeof gd_font / sizeof gd_font[0]; i++) if (gd_font[i].c == c) return gd_font[i].r;
    return 0;
}
static int text_w(const char *s, int sc) { int n = 0; while (s[n]) n++; return n ? n * 6 * sc - sc : 0; }
static void text(const char *s, int x, int y, int sc, uint16_t c) {
    for (; *s; s++, x += 6 * sc) {
        const unsigned char *g = glyph(*s);
        if (!g) continue;
        for (int r = 0; r < 7; r++) for (int b = 0; b < 5; b++) if (g[r] & (16 >> b)) rect(fbp, pitch, x + b * sc, y + r * sc, sc, sc, c);
    }
}
static void text_c(const char *s, int cy, int sc, uint16_t c, uint16_t shadow) {
    int x = (W - text_w(s, sc)) / 2;
    text(s, x + (sc > 1 ? sc / 2 + 1 : 1), cy + (sc > 1 ? sc / 2 + 1 : 1), sc, shadow);
    text(s, x, cy, sc, c);
}
static void num(char *d, int v) {  /* decimal, at least 1 digit, NUL terminated */
    char t[12]; int n = 0;
    if (v <= 0) t[n++] = '0';
    while (v > 0) { t[n++] = (char)('0' + v % 10); v /= 10; }
    while (n) *d++ = t[--n];
    *d = 0;
}

/* ---- colours -------------------------------------------------------------------------------------------------- */
static uint16_t C_VIO, C_CYAN, C_MINT, C_WHITE, C_PINK, C_HOT, C_DIM, C_GLOW, C_NAVY;

/* ---- game state ------------------------------------------------------------------------------------------------ */
#define LANES 5
#define MAXOBJ 12
typedef struct { int on, lane, s, kind, done; } Obj;
enum { ST_TITLE, ST_PLAY, ST_OVER };
static int state, lane, lx, score, best, lives, lvl, combo, picked, spawn_t, flash, shake, inv, t, grid_off, sfx_pending, over_t;
static Obj obj[MAXOBJ];

static void prerender(void) {
    for (int y = 0; y < H; y++) {   /* sky gradient to the horizon, floor below */
        int r, g, b;
        if (y < HY) { int k = y * 255 / HY; r = 8 + k * 56 / 255; g = 4 + k * 10 / 255; b = 30 + k * 70 / 255; }
        else { int k = (y - HY) * 255 / (H - HY); r = 30 - k * 20 / 255; g = 8; b = 56 - k * 30 / 255; }
        uint16_t c = PACK(r, g, b);
        for (int x = 0; x < W; x++) bg[y * W + x] = c;
    }
    uint32_t save = rng_s; rng_s = 777;                      /* stars */
    for (int i = 0; i < W / 3; i++) {
        int x = rnd() % W, y = rnd() % (HY - 4), v = 90 + rnd() % 150;
        bg[y * W + x] = PACK(v, v, 255);
        if (rnd() % 7 == 0) { bg[y * W + x + 1] = PACK(v / 2, v / 2, 200); }
    }
    rng_s = save;
    int mr = HY * 3 / 10, mx = W * 3 / 4, my = HY - mr - U(4);      /* striped magenta moon */
    for (int dy = -mr; dy <= mr; dy++) {
        int stripe = dy > 0 && ((dy / U(4)) & 1) && dy > mr / 5;
        if (stripe) continue;
        int dx = isqrt(mr * mr - dy * dy), k = (dy + mr) * 255 / (2 * mr);
        hspan(bg, W, mx - dx, mx + dx, my + dy, PACK(255 - k * 60 / 255, 50 + k * 20 / 255, 190 + k * 50 / 255));
    }
    line(bg, W, 0, HY, W - 1, HY, C_CYAN);                    /* horizon glow */
    line(bg, W, 0, HY + 1, W - 1, HY + 1, C_VIO);
    for (int k = 0; k <= LANES; k++) {                        /* lane rails */
        int x1 = HX + (2 * k - LANES) * LS / 2 * 256 / 256;
        line(bg, W, HX, HY, HX + (x1 - HX) * 3, H - 1 + 0, k == 0 || k == LANES ? C_CYAN : C_VIO);
    }
}

static void spawn(void) {
    for (int i = 0; i < MAXOBJ; i++) if (!obj[i].on) {
        obj[i].on = 1; obj[i].s = 6; obj[i].done = 0;
        obj[i].lane = (int)(rnd() % LANES);
        obj[i].kind = (rnd() % 100) < (unsigned)(38 + lvl * 3) ? 1 : 0;   /* shard or orb */
        return;
    }
}
static void new_game(void) {
    memset(obj, 0, sizeof obj);
    state = ST_PLAY; lane = 2; lx = 0; score = 0; lives = 3; lvl = 0; combo = 0; picked = 0; spawn_t = 30; inv = 0; flash = 0; shake = 0;
    sfx_pending = GD_SFX_START;
}

void gd_init(int w, int h) {
    W = w; H = h; SC = w * 256 / 320;
    HX = W / 2; HY = H * 40 / 100; PY = H - U(30); LS = U(46);
    C_VIO = PACK(130, 80, 255); C_CYAN = PACK(60, 225, 245); C_MINT = PACK(150, 255, 225); C_WHITE = PACK(245, 245, 255);
    C_PINK = PACK(255, 70, 170); C_HOT = PACK(255, 140, 230); C_DIM = PACK(110, 100, 170); C_GLOW = PACK(30, 120, 160); C_NAVY = PACK(24, 16, 58);
    prerender();
    state = ST_TITLE; best = 0; t = 0; grid_off = 0; lx = 0; lane = 2;
}

int gd_take_sfx(void) { int s = sfx_pending; sfx_pending = 0; return s; }

static void lose_life(void) {
    lives--; combo = 0; inv = 90; shake = 14; sfx_pending = GD_SFX_HIT;
    if (lives <= 0) { state = ST_OVER; over_t = 0; if (score > best) best = score; }
}

void gd_update(unsigned pressed) {
    t++;
    int sp = 1 + lvl / 2; if (sp > 4) sp = 4;
    grid_off = (grid_off + (state == ST_PLAY ? 2 + sp : 1)) & 63;
    if (flash) flash--;
    if (shake) shake--;
    if (state == ST_TITLE) { if (pressed & GD_IN_START) new_game(); return; }
    if (state == ST_OVER) { over_t++; if (over_t > 45 && (pressed & GD_IN_START)) new_game(); return; }
    if (pressed & GD_IN_LEFT && lane > 0) lane--;
    if (pressed & GD_IN_RIGHT && lane < LANES - 1) lane++;
    int target = (lane - 2) * 256; lx += (target - lx) / 3;     /* smooth slide */
    if (inv) inv--;
    if (--spawn_t <= 0) { spawn(); spawn_t = 46 - lvl * 3; if (spawn_t < 14) spawn_t = 14; spawn_t += (int)(rnd() % 10); }
    for (int i = 0; i < MAXOBJ; i++) {
        Obj *o = &obj[i];
        if (!o->on) continue;
        o->s += 1 + (o->s >> 5) + lvl / 2;
        if (!o->done && o->s >= 236) {
            o->done = 1;
            if (o->lane == lane) {
                if (o->kind == 0) { combo++; int pts = 10 * (combo > 5 ? 5 : combo); score += pts; picked++; flash = 6; sfx_pending = GD_SFX_PICK; if (picked % 8 == 0 && lvl < 9) lvl++; o->on = 0; }
                else if (!inv) { lose_life(); o->on = 0; }
            } else if (o->kind == 0) combo = 0;                    /* a missed orb breaks the chain */
        }
        if (o->s > 330) o->on = 0;
    }
}

/* project lane at depth s (0..256 at the player) */
static int proj_x(int ln, int s) { return HX + ((ln - 2) * LS * s >> 8); }
static int proj_y(int s) { return HY + ((PY - HY) * s >> 8); }

static void draw_obj(const Obj *o) {
    int x = proj_x(o->lane, o->s), y = proj_y(o->s), r = 2 + (U(15) * o->s >> 8);
    if (o->kind == 0) {
        disc(fbp, pitch, x, y, r + r / 3, C_GLOW);
        disc(fbp, pitch, x, y, r, C_CYAN);
        disc(fbp, pitch, x - r / 4, y - r / 4, r / 2, C_WHITE);
    } else {
        diamond(fbp, pitch, x, y, r, r + r / 2, C_VIO);
        diamond(fbp, pitch, x, y, r * 2 / 3, r, C_PINK);
        diamond(fbp, pitch, x, y, r / 3, r / 2, C_HOT);
    }
}

void gd_draw(uint16_t *fb, int p) {
    fbp = fb; pitch = p;
    for (int y = 0; y < H; y++) memcpy(fb + y * p, bg + y * W, (size_t)W * 2);
    int shx = shake ? (int)(rnd() % 5) - 2 : 0;
    /* scrolling floor lines (perspective spacing) */
    for (int k = 0; k < 8; k++) {
        int ph = ((k * 64 + grid_off) & 511);
        int s = ph * ph / 1024;                                  /* eased: dense near the horizon */
        if (s < 3 || s > 255) continue;
        int y = proj_y(s), half = LANES * LS * s / 512;
        hspan(fb, p, HX - half + shx, HX + half + shx, y, s > 120 ? C_VIO : C_DIM);
    }
    for (int i = 0; i < MAXOBJ; i++) if (obj[i].on) draw_obj(&obj[i]);
    /* player ship */
    if (state != ST_TITLE) {
        int px = HX + (lx * LS >> 8) + shx, top = PY - U(22), hw = U(15);
        if (!(inv && (t & 4)) && state == ST_PLAY) {
            rect(fb, p, px - hw - U(3), PY + U(1), 2 * hw + U(7), U(5), C_GLOW);
            tri_up(fb, p, px, top - 2, U(26), hw + 2, C_VIO);
            tri_up(fb, p, px, top, U(24), hw, C_MINT);
            tri_up(fb, p, px, top + U(8), U(14), hw / 2, C_WHITE);
            rect(fb, p, px - hw, PY + U(1), 2 * hw + 1, U(3), C_CYAN);
        }
    }
    if (flash) for (int k = 0; k < 6; k++) hspan(fb, p, 0, W - 1, PY - U(40) - k, k & 1 ? C_GLOW : C_CYAN);
    /* text */
    int s1 = W >= 300 ? 2 : 1;
    if (state == ST_TITLE) {
        text_c("GLIMMER", U(40), W >= 300 ? 4 : 3, C_HOT, C_VIO);
        text_c("DASH", U(40) + 7 * (W >= 300 ? 4 : 3) + U(8), W >= 300 ? 4 : 3, C_CYAN, C_VIO);
        if ((t / 30) & 1) text_c("PRESS START", PY - U(10), s1, C_WHITE, C_VIO);
        text_c("AN ORIGINAL PARLOR HOMEBREW", H - U(16), 1, C_DIM, C_NAVY);
    } else {
        char b[24];
        text("SCORE", U(8), U(8), 1, C_DIM); num(b, score); text(b, U(8), U(18), s1, C_WHITE);
        text("BEST", W / 2 - U(16), U(8), 1, C_DIM); num(b, best > score ? best : score); text(b, W / 2 - U(16), U(18), s1, C_CYAN);
        for (int i = 0; i < lives; i++) { disc(fb, p, W - U(14) - i * U(16), U(14), U(5), C_GLOW); disc(fb, p, W - U(14) - i * U(16), U(14), U(3), C_PINK); }
        if (combo > 1 && state == ST_PLAY) { b[0] = 'X'; num(b + 1, combo > 5 ? 5 : combo); text(b, W - U(46), U(26), s1, C_HOT); }
        if (state == ST_OVER) {
            rect(fb, p, W / 2 - U(100), HY - U(10), U(200), U(78), C_NAVY);
            rect(fb, p, W / 2 - U(100), HY - U(10), U(200), 1, C_VIO); rect(fb, p, W / 2 - U(100), HY + U(68) - 1, U(200), 1, C_VIO);
            text_c("GAME OVER", HY + U(4), s1 + 1, C_HOT, C_VIO);
            char sb[24]; sb[0] = 0; num(sb, score);
            text_c(sb, HY + U(34), s1, C_WHITE, C_VIO);
            if (over_t > 45 && ((t / 30) & 1)) text_c("PRESS START", HY + U(54), 1, C_CYAN, C_NAVY);
        }
    }
}

