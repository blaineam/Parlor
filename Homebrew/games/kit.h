// SPDX-License-Identifier: AGPL-3.0-or-later
// Drawing helpers shared by the Parlor homebrew games (included by each game into a single translation unit).
#ifndef PARLOR_KIT_H
#define PARLOR_KIT_H
#include "pg.h"
#include "font5x7.h"
#include "sintab.h"
#include <string.h>

/* each game uses a subset of these helpers */
#pragma GCC diagnostic ignored "-Wunused-function"

#ifdef PG_FMT_N64   /* RGBA5551, big endian */
#define PACK(r, g, b) ((uint16_t)((((r) >> 3) << 11) | (((g) >> 3) << 6) | (((b) >> 3) << 1) | 1))
#else               /* BGR555 with the top bit set (PlayStation, PSP 5551, DS) */
#define PACK(r, g, b) ((uint16_t)(((r) >> 3) | (((g) >> 3) << 5) | (((b) >> 3) << 10) | 0x8000))
#endif

static int W, H, SC;                         /* size and an 8.8 scale relative to a 320 pixel wide screen */
#define U(n) (((n) * SC + 128) >> 8)
static uint16_t *fbp; static int pitch;
static uint32_t rng_s = 0x1234567u;
static unsigned rnd(void) { rng_s = rng_s * 1664525u + 1013904223u; return rng_s >> 8; }
static int clampi(int v, int lo, int hi) { return v < lo ? lo : v > hi ? hi : v; }
static int absi(int v) { return v < 0 ? -v : v; }
static int sinq(int a) { return pg_sin[a & 255]; }          /* a: 256 per turn, result +-256 */
static int cosq(int a) { return pg_sin[(a + 64) & 255]; }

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
static void plot(uint16_t *buf, int stride, int x, int y, uint16_t c) { if (x >= 0 && x < W && y >= 0 && y < H) buf[y * stride + x] = c; }
static int isqrt(int v) { int r = 0; while ((r + 1) * (r + 1) <= v) r++; return r; }
static void disc(uint16_t *buf, int stride, int cx, int cy, int r, uint16_t c) {
    for (int dy = -r; dy <= r; dy++) { int dx = isqrt(r * r - dy * dy); hspan(buf, stride, cx - dx, cx + dx, cy + dy, c); }
}
static void diamond(uint16_t *buf, int stride, int cx, int cy, int rx, int ry, uint16_t c) {
    for (int dy = -ry; dy <= ry; dy++) { int a = absi(dy); int dx = rx * (ry - a) / (ry ? ry : 1); hspan(buf, stride, cx - dx, cx + dx, cy + dy, c); }
}
static void tri_up(uint16_t *buf, int stride, int cx, int top, int h, int hw, uint16_t c) {
    for (int j = 0; j < h; j++) { int dx = hw * j / (h ? h : 1); hspan(buf, stride, cx - dx, cx + dx, top + j, c); }
}
static void line(uint16_t *buf, int stride, int x0, int y0, int x1, int y1, uint16_t c) {
    int dx = absi(x1 - x0), sx = x0 < x1 ? 1 : -1;
    int dy = -absi(y1 - y0), sy = y0 < y1 ? 1 : -1;
    int err = dx + dy;
    for (;;) {
        plot(buf, stride, x0, y0, c);
        if (x0 == x1 && y0 == y1) break;
        int e2 = 2 * err;
        if (e2 >= dy) { err += dy; x0 += sx; }
        if (e2 <= dx) { err += dx; y0 += sy; }
    }
}
static uint16_t mix16(int r0, int g0, int b0, int r1, int g1, int b1, int k) {   /* k 0..255 */
    return PACK(r0 + (r1 - r0) * k / 255, g0 + (g1 - g0) * k / 255, b0 + (b1 - b0) * k / 255);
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
static void kit_init(int w, int h) { W = w; H = h; SC = w * 256 / 320; }
#endif
