// SPDX-License-Identifier: AGPL-3.0-or-later
// FIZZPOP (Nintendo DS). A stylus game: glossy bubbles fizz up the touch screen, drag the stylus through them to pop them.
// Keep the stroke going to build a chain; lift and the chain pays out. Dark spiky urchins cost a heart if you touch them.
// 45 seconds on the clock. The top screen shows the score, time and hearts. (D-pad moves a cursor and A held acts as the
// stylus, so it plays without a touch screen too.) Original Parlor game (AGPL-3.0-or-later).
#include "kit.h"

#define MAXB 18
#define MAXFX 16
#define TRAIL 8
static uint16_t bg[512 * 288];
static uint16_t C_B[3], C_BD[3], C_WHITE, C_DIM, C_NAVY, C_SPIKE, C_URCH, C_AQUA, C_PINK, C_MINT;
typedef struct { int on, x, y, vy, r, kind, ph; } Bub;       /* x,y in 1/16 pixel */
typedef struct { int on, x, y, age, kind; } Fx;
static Bub bub[MAXB];
static Fx fx[MAXFX];
enum { ST_TITLE, ST_PLAY, ST_OVER };
static int state, t, sfx_pending, over_t, score, best, hearts, time_left, chain, maxchain, spawn_t, popped;
static int down, px, py, lastx, lasty, trail[TRAIL][2], trail_n, cursx, cursy, pop_text_t, pop_text_v, inv;

const PgScore pg_score = {
    .bpm = 138,
    .arp = { {64, 67, 71, 76}, {60, 64, 67, 72}, {62, 66, 69, 74}, {59, 63, 66, 71} },   /* Em C D B */
    .bass = { 40, 36, 38, 35 }, .pat = { 0, 2, 1, 3, 0, 3, 2, 1 },
    .wave = 3, .lead_vol = 1250, .bass_vol = 8200, .noise_vol = 480, .noise_mask = 3,
    .sfx_pick = { 91, 96 }, .sfx_hit = 36, .sfx_start = { 76, 83, 88 },
};

static void prerender(void) {
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {                 /* fizzy water: deep teal to indigo with caustic bands */
        int k = y * 255 / H;
        int cs = (sinq(x * 3 + y) + sinq(x * 2 - y * 3 + 40)) >> 6;           /* -8..8 */
        int cc = cs > 5 ? (cs - 5) * 5 : 0;
        bg[y * W + x] = PACK(clampi(6 + k / 24 + cc, 0, 255), clampi(70 - k / 3 + cc * 2, 0, 255), clampi(120 - k / 5 + cc * 2, 0, 255));
    }
}

static void spawn(void) {
    for (int i = 0; i < MAXB; i++) if (!bub[i].on) {
        bub[i].on = 1; bub[i].kind = (rnd() % 100) < 16 + (time_left < 900 ? 10 : 0) ? 3 : (int)(rnd() % 3);
        bub[i].r = U(bub[i].kind == 3 ? 12 : 9 + (int)(rnd() % 9));
        bub[i].x = (bub[i].r + (int)(rnd() % (unsigned)(W - 2 * bub[i].r))) * 16; bub[i].y = (H + bub[i].r) * 16;
        bub[i].vy = 10 + (int)(rnd() % 14) + (45 * 60 - time_left) / 270; bub[i].ph = (int)(rnd() & 255);
        return;
    }
}
static void burst(int x, int y, int kind) {
    for (int i = 0; i < MAXFX; i++) if (!fx[i].on) { fx[i].on = 1; fx[i].x = x; fx[i].y = y; fx[i].age = 0; fx[i].kind = kind; return; }
}
static void new_game(void) {
    memset(bub, 0, sizeof bub); memset(fx, 0, sizeof fx);
    state = ST_PLAY; score = 0; hearts = 3; time_left = 45 * 60; chain = 0; maxchain = 0; spawn_t = 10; popped = 0; inv = 0; down = 0; trail_n = 0;
    sfx_pending = PG_SFX_START;
}

void pg_init(int w, int h) {
    kit_init(w, h);
    C_B[0] = PACK(80, 235, 255); C_B[1] = PACK(255, 120, 190); C_B[2] = PACK(130, 255, 195);
    C_BD[0] = PACK(20, 110, 170); C_BD[1] = PACK(150, 40, 110); C_BD[2] = PACK(30, 140, 100);
    C_WHITE = PACK(245, 250, 255); C_DIM = PACK(130, 180, 220); C_NAVY = PACK(6, 18, 52); C_SPIKE = PACK(230, 60, 170); C_URCH = PACK(26, 14, 60);
    C_AQUA = PACK(100, 230, 250); C_PINK = PACK(255, 120, 190); C_MINT = PACK(150, 255, 220);
    prerender();
    state = ST_TITLE; best = 0; t = 0; time_left = 45 * 60; hearts = 3; cursx = W / 2; cursy = H / 2; rng_s = 0xF1220;
    for (int i = 0; i < 8; i++) { spawn(); bub[i].y = (int)(rnd() % (unsigned)(H * 16)); }
}
int pg_take_sfx(void) { int s = sfx_pending; sfx_pending = 0; return s; }

static int seg_dist2(int x0, int y0, int x1, int y1, int cx, int cy) {         /* squared distance from a point to a segment */
    int dx = x1 - x0, dy = y1 - y0, l2 = dx * dx + dy * dy;
    int u = l2 ? ((cx - x0) * dx + (cy - y0) * dy) * 256 / l2 : 0; u = clampi(u, 0, 256);
    int qx = x0 + dx * u / 256 - cx, qy = y0 + dy * u / 256 - cy;
    return qx * qx + qy * qy;
}

void pg_update(const PgIn *in) {
    t++;
    if (pop_text_t) pop_text_t--;
    if (inv) inv--;
    for (int i = 0; i < MAXFX; i++) if (fx[i].on && ++fx[i].age > 12) fx[i].on = 0;
    /* stylus, or a cursor driven by the pad */
    int was = down;
    if (in->held & (PG_LEFT | PG_RIGHT | PG_UP | PG_DOWN)) {
        if (in->held & PG_LEFT) cursx -= U(4);
        if (in->held & PG_RIGHT) cursx += U(4);
        if (in->held & PG_UP) cursy -= U(4);
        if (in->held & PG_DOWN) cursy += U(4);
        cursx = clampi(cursx, 0, W - 1); cursy = clampi(cursy, 0, H - 1);
    }
    if (in->tdown) { down = 1; px = in->tx; py = in->ty; cursx = px; cursy = py; }
    else if (in->held & PG_A) { down = 1; px = cursx; py = cursy; }
    else down = 0;
    int start = (in->pressed & PG_START) || (down && !was);
    for (int i = 0; i < MAXB; i++) if (bub[i].on) { bub[i].y -= bub[i].vy; bub[i].ph += 3; if (bub[i].y < -bub[i].r * 16 - 32) bub[i].on = 0; }
    if (state == ST_TITLE) { if (start) new_game(); return; }
    if (state == ST_OVER) { over_t++; if (over_t > 45 && start) new_game(); return; }
    if (--time_left <= 0) { time_left = 0; state = ST_OVER; over_t = 0; if (score > best) best = score; sfx_pending = PG_SFX_START; return; }
    if (--spawn_t <= 0) { spawn(); spawn_t = 26 - (45 * 60 - time_left) / 150; if (spawn_t < 8) spawn_t = 8; spawn_t += (int)(rnd() % 8); }
    if (down) {
        if (!was) { lastx = px; lasty = py; chain = 0; trail_n = 0; }
        for (int k = TRAIL - 1; k > 0; k--) { trail[k][0] = trail[k - 1][0]; trail[k][1] = trail[k - 1][1]; }
        trail[0][0] = px; trail[0][1] = py; if (trail_n < TRAIL) trail_n++;
        for (int i = 0; i < MAXB; i++) {
            Bub *b = &bub[i]; if (!b->on) continue;
            int bx = b->x / 16 + (sinq(b->ph) * 3 >> 8), by = b->y / 16, rr = b->r + 3;
            if (seg_dist2(lastx, lasty, px, py, bx, by) > rr * rr) continue;
            b->on = 0; burst(bx, by, b->kind);
            if (b->kind == 3) {
                if (!inv) { hearts--; inv = 40; chain = 0; sfx_pending = PG_SFX_HIT; if (hearts <= 0) { state = ST_OVER; over_t = 0; if (score > best) best = score; return; } }
            } else {
                chain++; popped++; if (chain > maxchain) maxchain = chain;
                score += 10 * (chain > 8 ? 8 : chain); sfx_pending = PG_SFX_PICK;
            }
        }
        lastx = px; lasty = py;
    } else if (was && chain >= 3) {
        int bonus = chain * 25; score += bonus; pop_text_t = 50; pop_text_v = chain; sfx_pending = PG_SFX_START;
        chain = 0;
    } else if (was) chain = 0;
}

static void draw_bub(const Bub *b) {
    int x = b->x / 16 + (sinq(b->ph) * 3 >> 8), y = b->y / 16, r = b->r;
    if (b->kind == 3) {                                          /* urchin: dark ball with magenta spikes */
        for (int a = 0; a < 256; a += 32) line(fbp, pitch, x, y, x + (cosq(a + (b->ph >> 3)) * (r + 5) >> 8), y + (sinq(a + (b->ph >> 3)) * (r + 5) >> 8), C_SPIKE);
        disc(fbp, pitch, x, y, r, C_URCH); disc(fbp, pitch, x - r / 3, y - r / 3, r / 4 + 1, C_SPIKE);
        return;
    }
    disc(fbp, pitch, x, y, r, C_BD[b->kind]);                    /* glossy bubble: rim, body, highlight, little shine */
    disc(fbp, pitch, x, y, r - 2, C_B[b->kind]);
    disc(fbp, pitch, x - r / 4, y - r / 4, r / 3 + 1, C_WHITE);
    plot(fbp, pitch, x + r / 2, y + r / 2, C_WHITE);
}

void pg_draw(uint16_t *fb, int p) {
    fbp = fb; pitch = p;
    for (int y = 0; y < H; y++) memcpy(fb + y * p, bg + y * W, (size_t)W * 2);
    for (int i = 0; i < MAXB; i++) if (bub[i].on) draw_bub(&bub[i]);
    for (int i = 0; i < MAXFX; i++) if (fx[i].on) {              /* pop: expanding ring */
        int r = 4 + fx[i].age * 2, c = fx[i].kind == 3 ? 0 : fx[i].kind;
        for (int a = 0; a < 256; a += 16) plot(fb, p, fx[i].x + (cosq(a) * r >> 8), fx[i].y + (sinq(a) * r >> 8), fx[i].kind == 3 ? C_SPIKE : C_B[c]);
    }
    if (state == ST_PLAY && trail_n) for (int k = trail_n - 1; k >= 1; k--) line(fb, p, trail[k][0], trail[k][1], trail[k - 1][0], trail[k - 1][1], k < 3 ? C_WHITE : k < 6 ? C_AQUA : C_DIM);
    if (state != ST_OVER) {                                      /* stylus dot */
        int cx = down ? px : cursx, cy = down ? py : cursy;
        if (state == ST_PLAY || !down) { disc(fb, p, cx, cy, down ? 3 : 2, down ? C_WHITE : C_DIM); }
    }
    int s1 = W >= 300 ? 2 : 1; char b[24];
    if (state == ST_PLAY) {
        if (chain > 1) { b[0] = 'X'; num(b + 1, chain); text(b, U(6), H - U(16), s1, C_PINK); }
        if (pop_text_t) { char c2[24]; c2[0] = 'C'; c2[1] = 'H'; c2[2] = 'A'; c2[3] = 'I'; c2[4] = 'N'; c2[5] = ' '; num(c2 + 6, pop_text_v); text_c(c2, H / 2 - U(30) - (50 - pop_text_t) / 3, s1, C_MINT, C_NAVY); }
    }
    if (state == ST_TITLE) {
        rect(fb, p, 0, H / 2 - U(30), W, U(70), PACK(6, 18, 52));
        text_c("TAP TO START", H / 2 - U(14), s1, C_MINT, C_NAVY);
        text_c("DRAG THROUGH BUBBLES TO POP", H / 2 + U(8), 1, C_DIM, C_NAVY);
        text_c("AVOID THE SPIKY URCHINS", H / 2 + U(20), 1, C_SPIKE, C_NAVY);
    }
    if (state == ST_OVER) {
        rect(fb, p, W / 2 - U(90), H / 2 - U(40), U(180), U(78), PACK(6, 18, 52));
        text_c("TIME", H / 2 - U(32), s1 + 1, C_PINK, C_NAVY);
        num(b, score); text_c(b, H / 2 - U(6), s1, C_WHITE, C_BD[0]);
        text_c("TAP TO PLAY AGAIN", H / 2 + U(16), 1, C_MINT, C_NAVY);
    }
}

/* the top screen: score, time, hearts, best chain */
int pg_draw_top(uint16_t *fb, int p) {
    fbp = fb; pitch = p;
    for (int y = 0; y < H; y++) { uint16_t c = mix16(8, 30, 90, 4, 12, 40, y * 255 / H); for (int x = 0; x < W; x++) fb[y * p + x] = c; }
    for (int i = 0; i < 12; i++) { int x = (i * 61 + 20) % W, y = H - ((t * (1 + i % 3) + i * 37) % (H + 10)); disc(fb, p, x, y, 2 + i % 3, C_BD[0]); plot(fb, p, x - 1, y - 1, C_WHITE); }
    char b[24]; int s1 = 2;
    if (state == ST_TITLE) {
        text_c("FIZZPOP", H / 2 - U(30), 5, C_WHITE, C_BD[0]);
        text_c("A STYLUS GAME", H / 2 + U(20), 1, C_DIM, C_NAVY);
        return 1;
    }
    text("SCORE", U(12), U(12), 1, C_DIM); num(b, score); text(b, U(12), U(24), 4, C_WHITE);
    text("TIME", U(12), U(70), 1, C_DIM);
    rect(fb, p, U(12), U(82), W - U(24), U(10), C_NAVY);
    rect(fb, p, U(12), U(82), (W - U(24)) * time_left / (45 * 60), U(10), time_left > 600 ? C_AQUA : C_PINK);
    text("BEST", U(12), U(108), 1, C_DIM); num(b, best > score ? best : score); text(b, U(12), U(120), s1, C_PINK);
    text("CHAIN", W / 2, U(108), 1, C_DIM); num(b, maxchain); text(b, W / 2, U(120), s1, C_MINT);
    for (int i = 0; i < hearts; i++) { disc(fb, p, W - U(24) - i * U(22), U(30), U(7), C_BD[1]); disc(fb, p, W - U(24) - i * U(22), U(30), U(5), C_B[1]); }
    if (state == ST_OVER) text_c("POP AGAIN", H - U(24), 1, C_MINT, C_NAVY);
    return 1;
}
