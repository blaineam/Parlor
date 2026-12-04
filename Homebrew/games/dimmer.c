// SPDX-License-Identifier: AGPL-3.0-or-later
// DIMMER (PSP). A calm 5x5 light puzzle: pressing a lamp flips it and its four neighbours; switch every lamp off to finish
// the level. Boards are scrambled by real moves, so each one is solvable, and they get harder every level.
// D-pad moves, Cross flips, Circle restarts the board. Glassy gradient background with slow drifting ribbons.
// Original Parlor game (AGPL-3.0-or-later).
#include "kit.h"

#define N 5
static uint16_t bg[512 * 288];
static int GX, GY, CELL;
static uint16_t C_ON, C_ONG, C_ONH, C_OFF, C_OFFE, C_CUR, C_WHITE, C_DIM, C_NAVY, C_PINK, C_MINT;
static int cells[N * N], anim[N * N];
enum { ST_TITLE, ST_PLAY, ST_CLEAR };
static int state, t, sfx_pending, level, moves, par, cx, cy, clear_t, score, best, best_level;

const PgScore pg_score = {
    .bpm = 84,
    .arp = { {60, 64, 67, 71}, {57, 60, 64, 67}, {53, 57, 60, 64}, {55, 59, 62, 65} },   /* Cmaj7 Am7 Fmaj7 G7 */
    .bass = { 36, 33, 29, 31 }, .pat = { 0, 1, 2, 3, 3, 2, 1, 2 },
    .wave = 0, .lead_vol = 1100, .bass_vol = 7500, .noise_vol = 220, .noise_mask = 7,
    .sfx_pick = { 76, 83 }, .sfx_hit = 52, .sfx_start = { 64, 71, 79 },
};

static void flip(int x, int y) {
    static const int d[5][2] = { {0, 0}, {1, 0}, {-1, 0}, {0, 1}, {0, -1} };
    for (int k = 0; k < 5; k++) { int a = x + d[k][0], b = y + d[k][1]; if (a < 0 || b < 0 || a >= N || b >= N) continue; cells[b * N + a] ^= 1; anim[b * N + a] = 10; }
}
static int solved(void) { for (int i = 0; i < N * N; i++) if (cells[i]) return 0; return 1; }
static unsigned char start_board[N * N];
static void make_level(void) {
    memset(cells, 0, sizeof cells); memset(anim, 0, sizeof anim);
    int n = 2 + level; if (n > 11) n = 11;
    int used[N * N]; memset(used, 0, sizeof used);
    par = 0;
    while (par < n) { int i = (int)(rnd() % (N * N)); if (used[i]) continue; used[i] = 1; flip(i % N, i / N); par++; }
    if (solved()) { flip(2, 2); par = 1; }
    for (int i = 0; i < N * N; i++) { start_board[i] = (unsigned char)cells[i]; anim[i] = 0; }
    moves = 0; cx = 2; cy = 2;
}
static void new_game(void) { level = 0; score = 0; state = ST_PLAY; make_level(); sfx_pending = PG_SFX_START; }

static void prerender(void) {
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {          /* violet to deep blue gradient with a soft glow at the top */
        int k = y * 255 / H, g = 255 - (x - W / 2) * (x - W / 2) * 255 / (W * W / 4 + 1);
        if (g < 0) g = 0;
        int lift = g * (255 - k) / 255 / 6;
        bg[y * W + x] = PACK(clampi(14 + k / 10 + lift, 0, 255), clampi(10 + k / 12 + lift, 0, 255), clampi(96 - k / 7 + lift * 2, 0, 255));
    }
}

void pg_init(int w, int h) {
    kit_init(w, h);
    CELL = (H - 64) / N;
    GX = W / 2 - CELL * N / 2; GY = (H - CELL * N) / 2 + 2;
    C_ON = PACK(80, 235, 250); C_ONG = PACK(30, 110, 170); C_ONH = PACK(235, 255, 255); C_OFF = PACK(28, 26, 74); C_OFFE = PACK(60, 56, 130);
    C_CUR = PACK(255, 255, 255); C_WHITE = PACK(245, 250, 255); C_DIM = PACK(140, 140, 210); C_NAVY = PACK(12, 10, 44); C_PINK = PACK(255, 120, 200); C_MINT = PACK(150, 255, 220);
    prerender();
    state = ST_TITLE; best = 0; best_level = 0; t = 0; level = 0; rng_s = 0xD13A;
    make_level();
}
int pg_take_sfx(void) { int s = sfx_pending; sfx_pending = 0; return s; }

void pg_update(const PgIn *in) {
    t++;
    for (int i = 0; i < N * N; i++) if (anim[i]) anim[i]--;
    if (state == ST_TITLE) { if (in->pressed & (PG_START | PG_A)) new_game(); return; }
    if (state == ST_CLEAR) {
        clear_t++;
        if (clear_t > 60 || (clear_t > 20 && (in->pressed & (PG_START | PG_A)))) { level++; make_level(); state = ST_PLAY; sfx_pending = PG_SFX_START; }
        return;
    }
    if (in->pressed & PG_LEFT) cx = (cx + N - 1) % N;
    if (in->pressed & PG_RIGHT) cx = (cx + 1) % N;
    if (in->pressed & PG_UP) cy = (cy + N - 1) % N;
    if (in->pressed & PG_DOWN) cy = (cy + 1) % N;
    if (in->tdown && in->tx >= GX && in->tx < GX + N * CELL && in->ty >= GY && in->ty < GY + N * CELL) { cx = (in->tx - GX) / CELL; cy = (in->ty - GY) / CELL; }
    if (in->pressed & PG_B) { for (int i = 0; i < N * N; i++) { cells[i] = start_board[i]; anim[i] = 6; } moves = 0; sfx_pending = PG_SFX_HIT; }
    if (in->pressed & PG_A) {
        flip(cx, cy); moves++; sfx_pending = PG_SFX_PICK;
        if (solved()) {
            int bonus = 100 + level * 20 - (moves > par ? (moves - par) * 10 : 0); if (bonus < 20) bonus = 20;
            score += bonus; if (score > best) best = score; if (level + 1 > best_level) best_level = level + 1;
            state = ST_CLEAR; clear_t = 0; sfx_pending = PG_SFX_START;
        }
    }
}

static void orb(int x, int y, int r, int on, int pop) {
    if (on) {
        int rr = r + (pop > 0 ? pop / 2 : 0);
        disc(fbp, pitch, x, y, rr + r / 3, C_ONG);
        disc(fbp, pitch, x, y, rr, C_ON);
        disc(fbp, pitch, x - rr / 4, y - rr / 3, rr / 2, C_ONH);
    } else {
        disc(fbp, pitch, x, y, r, C_OFFE);
        disc(fbp, pitch, x, y, r - 2, C_OFF);
        disc(fbp, pitch, x - r / 4, y - r / 3, r / 5 + 1, C_OFFE);
    }
}

void pg_draw(uint16_t *fb, int p) {
    fbp = fb; pitch = p;
    for (int y = 0; y < H; y++) memcpy(fb + y * p, bg + y * W, (size_t)W * 2);
    for (int r = 0; r < 3; r++) {                                       /* slow ribbons */
        uint16_t c = r == 0 ? PACK(60, 50, 150) : r == 1 ? PACK(36, 70, 160) : PACK(80, 60, 170);
        for (int x = 0; x < W; x++) {
            int y = H * (30 + r * 22) / 100 + (sinq((x >> 1) + t * (r + 1) / 2 + r * 70) * (U(18) + r * U(5)) >> 8) + (sinq((x >> 2) - t / 2) * U(5) >> 8);
            for (int k = 0; k < 2 + r; k++) plot(fb, p, x, y + k, c);
        }
    }
    int s1 = W >= 300 ? 2 : 1; char b[24];
    if (state != ST_TITLE) { rect(fb, p, GX - 6, GY - 6, CELL * N + 12, CELL * N + 12, C_NAVY);
    rect(fb, p, GX - 6, GY - 6, CELL * N + 12, 1, C_OFFE); rect(fb, p, GX - 6, GY + CELL * N + 5, CELL * N + 12, 1, C_OFFE); }
    for (int j = 0; j < N && state != ST_TITLE; j++) for (int i = 0; i < N; i++) {
        int x = GX + i * CELL + CELL / 2, y = GY + j * CELL + CELL / 2, r = CELL / 2 - 4;
        int on = cells[j * N + i]; if (state == ST_CLEAR) on = (clear_t / 4 + i + j) & 1 ? 1 : 0;
        orb(x, y, r, on, anim[j * N + i]);
    }
    if (state == ST_PLAY) {                                              /* cursor: a bracket frame */
        int x = GX + cx * CELL, y = GY + cy * CELL, a = CELL / 4, c = C_CUR;
        rect(fb, p, x + 1, y + 1, a, 2, c); rect(fb, p, x + 1, y + 1, 2, a, c);
        rect(fb, p, x + CELL - a - 1, y + 1, a, 2, c); rect(fb, p, x + CELL - 3, y + 1, 2, a, c);
        rect(fb, p, x + 1, y + CELL - 3, a, 2, c); rect(fb, p, x + 1, y + CELL - a - 1, 2, a, c);
        rect(fb, p, x + CELL - a - 1, y + CELL - 3, a, 2, c); rect(fb, p, x + CELL - 3, y + CELL - a - 1, 2, a, c);
    }
    if (state == ST_TITLE) {
        rect(fb, p, 0, H / 2 - U(44), W, U(86), PACK(12, 10, 44));
        rect(fb, p, 0, H / 2 - U(44), W, 1, C_OFFE); rect(fb, p, 0, H / 2 + U(41), W, 1, C_OFFE);
        text_c("DIMMER", H / 2 - U(36), W >= 300 ? 6 : 4, C_WHITE, C_ONG);
        text_c("SWITCH EVERY LAMP OFF", H / 2 + U(10), 1, C_DIM, C_NAVY);
        if ((t / 30) & 1) text_c("PRESS START", H / 2 + U(24), s1, C_MINT, C_NAVY);
    } else {
        text("LEVEL", U(10), U(10), 1, C_DIM); num(b, level + 1); text(b, U(10), U(20), s1, C_WHITE);
        text("MOVES", U(10), U(46), 1, C_DIM); num(b, moves); text(b, U(10), U(56), s1, C_ON);
        text("PAR", U(10), U(82), 1, C_DIM); num(b, par); text(b, U(10), U(92), s1, C_DIM);
        text("SCORE", W - U(70), U(10), 1, C_DIM); num(b, score); text(b, W - U(70), U(20), s1, C_WHITE);
        text("BEST", W - U(70), U(46), 1, C_DIM); num(b, best); text(b, W - U(70), U(56), s1, C_PINK);
        text_c("CROSS FLIPS   CIRCLE RESTARTS", H - U(14), 1, C_DIM, C_NAVY);
        if (state == ST_CLEAR) text_c("ALL DARK", U(10), s1 + 1, C_MINT, C_NAVY);
    }
}
