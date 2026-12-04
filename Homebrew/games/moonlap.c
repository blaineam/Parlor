// SPDX-License-Identifier: AGPL-3.0-or-later
// MOONLAP (Nintendo 64). A little ship laps a shaded moon on three tilted orbit rings. Swap rings with UP/DOWN,
// reverse the spin with LEFT/RIGHT, scoop up cyan stardust and slip past the rose meteors that fly the other way.
// Far-side traffic hides behind the moon. Every completed lap speeds things up. Original Parlor game (AGPL-3.0-or-later).
#include "kit.h"

#define RINGS 3
#define MAXDUST 9
#define MAXROCK 6
static uint16_t bg[512 * 288];
static uint16_t moonbuf[200 * 200];               /* 0 = transparent */
static int CX, CY, MR, RX[RINGS], TILT = 104;
static uint16_t C_DUST, C_DUSTG, C_ROCK, C_ROCKD, C_RING, C_RINGF, C_WHITE, C_MINT, C_DIM, C_NAVY, C_HOT;

typedef struct { int on, lane, ang; } Dust;
typedef struct { int on, lane, ang, spd; } Rock;
enum { ST_TITLE, ST_PLAY, ST_OVER };
static Dust dust[MAXDUST];
static Rock rock[MAXROCK];
static int state, t, sfx_pending, over_t;
static int pl_lane, pl_r, pl_ang, pl_dir, lives, score, best, lap, lvl, inv, shake, flash, carry;

const PgScore pg_score = {
    .bpm = 104,
    .arp = { {57, 60, 64, 69}, {53, 57, 60, 65}, {48, 52, 55, 60}, {55, 59, 62, 67} },   /* Am F C G */
    .bass = { 33, 29, 36, 31 }, .pat = { 0, 2, 1, 3, 2, 1, 0, 3 },
    .wave = 2, .lead_vol = 2500, .bass_vol = 9000, .noise_vol = 420, .noise_mask = 3,
    .sfx_pick = { 88, 95 }, .sfx_hit = 43, .sfx_start = { 69, 76, 81 },
};

static int proj(int lane_r, int ang, int *yo, int *near, int *sz) {      /* project (radius, angle) to the screen */
    int s = sinq(ang);
    int ry = lane_r * TILT >> 8;
    *yo = CY + (ry * s >> 8);
    *near = s >= 0;
    *sz = 180 + ((s + 256) * 76 >> 9);                                          /* 180..256: far things are smaller */
    return CX + (lane_r * cosq(ang) >> 8);
}

static void prerender(void) {
    for (int y = 0; y < H; y++) {                    /* deep indigo sky, a teal haze toward the bottom */
        uint16_t c = mix16(6, 8, 26, 18, 40, 74, y * 255 / H);
        for (int x = 0; x < W; x++) bg[y * W + x] = c;
    }
    uint32_t save = rng_s; rng_s = 4242;             /* a soft violet nebula band */
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {
        int d = absi((x - W / 6) * 3 + (y - H * 3 / 4) * 5) / 6;
        if (d < 46) { int k = 46 - d; int v = (k * k) >> 6; uint16_t c = PACK(clampi(10 + v * 2, 0, 255), clampi(8 + v, 0, 255), clampi(30 + v * 3, 0, 255)); if (((x + y) & 1) || v > 14) bg[y * W + x] = c; }
    }
    for (int i = 0; i < W / 2; i++) {                // stars
        int x = rnd() % W, y = rnd() % H, v = 80 + rnd() % 170;
        bg[y * W + x] = PACK(v, v, 255);
    }
    rng_s = save;
    for (int k = 0; k < RINGS; k++) for (int a = 0; a < 512; a++) {   // faint full rings (far half sits behind the moon)
        int ang = a >> 1, ry = RX[k] * TILT >> 8;
        plot(bg, W, CX + (RX[k] * cosq(ang) >> 8), CY + (ry * sinq(ang) >> 8), sinq(ang) >= 0 ? C_RING : C_RINGF);
    }
    // the moon: lit from the upper left, dithered terminator, three craters
    memset(moonbuf, 0, sizeof moonbuf);
    int d = MR * 2 + 2;
    for (int y = 0; y < d; y++) for (int x = 0; x < d; x++) {
        int dx = x - MR, dy = y - MR, d2 = dx * dx + dy * dy;
        if (d2 > MR * MR) continue;
        int nz = isqrt((MR * MR - d2) * 256 / (MR * MR) * 256);           // 0..256
        int nx = dx * 256 / MR, ny = dy * 256 / MR;
        int lum = (-nx * 90 - ny * 120 + nz * 190) >> 8;                   // light from the upper left
        lum += ((x + y) & 1) * 6 - 3;
        lum = clampi(lum, 0, 255);
        moonbuf[y * 200 + x] = mix16(18, 30, 70, 205, 240, 250, lum);
    }
    static const int cr[3][3] = { {-14, -4, 9}, {10, 14, 12}, {-2, 22, 6} };
    for (int i = 0; i < 3; i++) {
        int cx = MR + U(cr[i][0]), cy = MR + U(cr[i][1]) / 2, r = U(cr[i][2]) / 2 + 1;
        for (int dy = -r; dy <= r; dy++) for (int dx = -r; dx <= r; dx++) {
            if (dx * dx + dy * dy > r * r) continue;
            int x = cx + dx, y = cy + dy;
            if (x < 0 || y < 0 || x >= d || y >= d || !moonbuf[y * 200 + x]) continue;
            moonbuf[y * 200 + x] = (dx + dy < 0) ? mix16(10, 20, 54, 90, 130, 170, 120) : mix16(180, 225, 245, 230, 250, 255, 140);
        }
    }
}

static void spawn_dust(void) {
    for (int i = 0; i < MAXDUST; i++) if (!dust[i].on) {
        int lane = (int)(rnd() % RINGS), ang = (int)(rnd() % 65536);
        if (lane == pl_lane && absi(((ang - pl_ang) & 65535) - 32768) > 30000) continue;
        dust[i].on = 1; dust[i].lane = lane; dust[i].ang = ang; return;
    }
}
static void spawn_rock(int i) {
    int ang;
    do ang = (int)(rnd() % 65536); while (absi(((ang - pl_ang + 32768) & 65535) - 32768) < 12000);
    rock[i].on = 1; rock[i].lane = (int)(rnd() % RINGS); rock[i].ang = ang; rock[i].spd = 90 + (int)(rnd() % 70) + lvl * 12;
}
static void new_game(void) {
    memset(dust, 0, sizeof dust); memset(rock, 0, sizeof rock);
    state = ST_PLAY; pl_lane = 1; pl_r = 256; pl_ang = 49152; pl_dir = 1; lives = 3; score = 0; lap = 1; lvl = 0; inv = 60; shake = 0; flash = 0; carry = 0;
    for (int i = 0; i < 6; i++) spawn_dust();
    spawn_rock(0);
    sfx_pending = PG_SFX_START;
}

void pg_init(int w, int h) {
    kit_init(w, h);
    CX = W / 2; CY = H * 47 / 100; MR = U(42);
    RX[0] = MR + U(34); RX[1] = MR + U(70); RX[2] = MR + U(106);
    if (RX[2] > W / 2 - 4) RX[2] = W / 2 - 4;
    C_DUST = PACK(70, 235, 250); C_DUSTG = PACK(24, 100, 140); C_ROCK = PACK(255, 90, 150); C_ROCKD = PACK(130, 30, 110);
    C_RING = PACK(70, 120, 200); C_RINGF = PACK(34, 52, 112); C_WHITE = PACK(245, 250, 255); C_MINT = PACK(140, 255, 220);
    C_DIM = PACK(110, 130, 190); C_NAVY = PACK(10, 14, 40); C_HOT = PACK(255, 140, 220);
    prerender();
    state = ST_TITLE; best = 0; t = 0; pl_lane = 1; pl_r = 256; pl_ang = 49152; pl_dir = 1; lives = 3; lap = 1;
    for (int i = 0; i < 6; i++) spawn_dust();
    spawn_rock(0); spawn_rock(1);
}
int pg_take_sfx(void) { int s = sfx_pending; sfx_pending = 0; return s; }

static int angdiff(int a, int b) { return absi(((a - b + 32768) & 65535) - 32768); }

void pg_update(const PgIn *in) {
    t++;
    if (shake) shake--;
    if (flash) flash--;
    int speed = 150 + lvl * 22; if (speed > 420) speed = 420;
    if (state == ST_TITLE) {                          // the attract mode keeps the moon spinning
        for (int i = 0; i < MAXROCK; i++) if (rock[i].on) rock[i].ang -= rock[i].spd;
        pl_ang += 130;
        if (in->pressed & (PG_START | PG_A)) new_game();
        return;
    }
    if (state == ST_OVER) { over_t++; for (int i = 0; i < MAXROCK; i++) if (rock[i].on) rock[i].ang -= rock[i].spd; if (over_t > 45 && (in->pressed & (PG_START | PG_A))) new_game(); return; }
    if (in->pressed & PG_LEFT) pl_dir = -1;
    if (in->pressed & PG_RIGHT) pl_dir = 1;
    if ((in->pressed & PG_UP) && pl_lane < RINGS - 1) pl_lane++;           // outward
    if ((in->pressed & PG_DOWN) && pl_lane > 0) pl_lane--;
    if (in->pressed & PG_A) pl_dir = -pl_dir;
    pl_r += (pl_lane * 256 - pl_r) / 4;   /* pl_r: smooth lane position, 256 per ring */
    int before = pl_ang; pl_ang += pl_dir * speed;
    carry += absi(pl_ang - before);
    if (carry >= 65536) { carry -= 65536; lap++; score += 100; sfx_pending = PG_SFX_START; flash = 8; lvl = (lap - 1) < 10 ? lap - 1 : 10; for (int k = 1; k < MAXROCK; k++) if (lvl >= 2 * k - 1 && !rock[k].on) spawn_rock(k); }
    if (inv) inv--;
    int near_lane = (pl_r + 128) >> 8 > 2 ? 2 : (pl_r + 128) >> 8;
    for (int i = 0; i < MAXROCK; i++) {
        Rock *r = &rock[i]; if (!r->on) continue;
        r->ang -= r->spd;
        if (near_lane == r->lane && angdiff(r->ang, pl_ang) < 2300 && !inv) {
            lives--; inv = 90; shake = 14; sfx_pending = PG_SFX_HIT; spawn_rock(i);
            if (lives <= 0) { state = ST_OVER; over_t = 0; if (score > best) best = score; }
        }
    }
    for (int i = 0; i < MAXDUST; i++) {
        Dust *d = &dust[i]; if (!d->on) continue;
        if (near_lane == d->lane && angdiff(d->ang, pl_ang) < 2600) { d->on = 0; score += 10; sfx_pending = PG_SFX_PICK; }
    }
    if ((t & 15) == 0) spawn_dust();
}

static void draw_dust(const Dust *d) {
    int y, near, sz; int x = proj(RX[d->lane], d->ang >> 8, &y, &near, &sz);
    int r = U(5) * sz >> 8; if (r < 2) r = 2;
    disc(fbp, pitch, x, y, r + r / 2, C_DUSTG); disc(fbp, pitch, x, y, r, C_DUST); disc(fbp, pitch, x - r / 3, y - r / 3, r / 3 + 1, C_WHITE);
}
static void draw_rock(const Rock *r) {
    int y, near, sz; int x = proj(RX[r->lane], r->ang >> 8, &y, &near, &sz);
    int s = U(9) * sz >> 8;
    diamond(fbp, pitch, x, y, s + 1, s, C_ROCKD); diamond(fbp, pitch, x - 1, y - 1, s - 1, s - 2, C_ROCK); disc(fbp, pitch, x - s / 3, y - s / 3, s / 4 + 1, C_HOT);
    rect(fbp, pitch, x + s / 2, y + s / 3, s / 2, 2, C_ROCKD);
}
static int in_moon_shadow(int x, int y) { int dx = x - CX, dy = y - CY; return dx * dx + dy * dy < MR * MR; }

void pg_draw(uint16_t *fb, int p) {
    fbp = fb; pitch = p;
    for (int y = 0; y < H; y++) memcpy(fb + y * p, bg + y * W, (size_t)W * 2);
    int ox = shake ? (int)(rnd() % 5) - 2 : 0;
    // far side first
    for (int i = 0; i < MAXDUST; i++) if (dust[i].on) { int y, n, s; int x = proj(RX[dust[i].lane], dust[i].ang >> 8, &y, &n, &s); if (!n && !in_moon_shadow(x, y)) draw_dust(&dust[i]); }
    for (int i = 0; i < MAXROCK; i++) if (rock[i].on) { int y, n, s; int x = proj(RX[rock[i].lane], rock[i].ang >> 8, &y, &n, &s); if (!n && !in_moon_shadow(x, y)) draw_rock(&rock[i]); }
    // moon
    int d = MR * 2 + 2;
    for (int y = 0; y < d; y++) for (int x = 0; x < d; x++) { uint16_t c = moonbuf[y * 200 + x]; if (c) plot(fb, p, CX - MR + x + ox, CY - MR + y, c); }
    // near half of the rings, over the moon
    for (int k = 0; k < RINGS; k++) for (int a = 0; a < 128; a++) {
        int ry = RX[k] * TILT >> 8; plot(fb, p, CX + (RX[k] * cosq(a) >> 8), CY + (ry * sinq(a) >> 8), C_RING);
    }
    for (int i = 0; i < MAXDUST; i++) if (dust[i].on) { int y, n, s; proj(RX[dust[i].lane], dust[i].ang >> 8, &y, &n, &s); if (n) draw_dust(&dust[i]); }
    for (int i = 0; i < MAXROCK; i++) if (rock[i].on) { int y, n, s; proj(RX[rock[i].lane], rock[i].ang >> 8, &y, &n, &s); if (n) draw_rock(&rock[i]); }
    // ship: radius follows the smooth lane value
    if (state != ST_OVER && !(inv && (t & 4))) {
        int lo = clampi(pl_r >> 8, 0, 1), fr = pl_r - lo * 256;
        int rad = RX[lo] + ((RX[lo + 1] - RX[lo]) * fr >> 8);
        int y, n, sz; int x = proj(rad, pl_ang >> 8, &y, &n, &sz); x += ox;
        int s = U(9) * sz >> 8;
        int hdg = pl_dir * 2;
        rect(fb, p, x - s - 2, y + s / 2, 2 * s + 5, 3, C_DUSTG);
        tri_up(fb, p, x, y - s - 2, s * 2 + 2, s + 2, C_RING);
        tri_up(fb, p, x, y - s, s * 2, s, C_MINT);
        tri_up(fb, p, x, y - s / 3, s, s / 2, C_WHITE);
        rect(fb, p, x + hdg * s / 2 - 1, y + s / 2 + 1, 3, 2, C_HOT);
    }
    if (flash) for (int k = 0; k < 4; k++) hspan(fb, p, 0, W - 1, U(30) + k, k & 1 ? C_DUSTG : C_DUST);
    int s1 = W >= 300 ? 2 : 1; char b[24];
    if (state == ST_TITLE) {
        int big = W >= 300 ? 5 : 3;
        text_c("MOONLAP", U(18), big, C_WHITE, C_RING);
        text_c("UP DOWN SWAP RINGS", H - U(46), 1, C_DIM, C_NAVY);
        text_c("LEFT RIGHT REVERSE", H - U(36), 1, C_DIM, C_NAVY);
        if ((t / 30) & 1) text_c("PRESS START", H - U(22), s1, C_MINT, C_NAVY);
    } else {
        text("SCORE", U(8), U(8), 1, C_DIM); num(b, score); text(b, U(8), U(18), s1, C_WHITE);
        text("LAP", W / 2 - U(10), U(8), 1, C_DIM); num(b, lap); text(b, W / 2 - U(10), U(18), s1, C_DUST);
        for (int i = 0; i < lives; i++) { tri_up(fb, p, W - U(14) - i * U(16), U(8), U(12), U(5), C_MINT); }
        if (state == ST_OVER) {
            rect(fb, p, W / 2 - U(92), CY - U(34), U(184), U(78), C_NAVY);
            rect(fb, p, W / 2 - U(92), CY - U(34), U(184), 1, C_RING); rect(fb, p, W / 2 - U(92), CY + U(44), U(184), 1, C_RING);
            text_c("MISSION OVER", CY - U(24), s1 + 1, C_HOT, C_ROCKD);
            num(b, score); text_c(b, CY + U(2), s1, C_WHITE, C_RING);
            if (over_t > 45 && ((t / 30) & 1)) text_c("PRESS START", CY + U(24), 1, C_MINT, C_NAVY);
        }
    }
}
