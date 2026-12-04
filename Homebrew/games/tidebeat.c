// SPDX-License-Identifier: AGPL-3.0-or-later
// TIDEBEAT (PlayStation). A four-lane rhythm game on an underwater reef highway: pearls rise toward four glowing
// shells, press the matching lane (D-pad or face buttons) as a pearl reaches its shell. Keep the combo going to fill the
// tide meter; miss too many and the tide goes out. Every lap of the pattern adds off-beat pearls.
// Original Parlor game (AGPL-3.0-or-later). Dithered 15-bit gradients in the spirit of 32-bit era hardware.
#include "kit.h"

#define LANES 4
#define MAXN 24
static uint16_t bg[512 * 288];
static int HX, HY, LW, HITY;
static uint16_t C_PEARL[LANES], C_PEARLD[LANES], C_WHITE, C_DIM, C_NAVY, C_AQUA, C_GOOD, C_BAD;
typedef struct { int on, lane, z, hit; } Note;     /* z: 0 at the horizon .. 256 at the shell */
static Note note[MAXN];
enum { ST_TITLE, ST_PLAY, ST_OVER };
static int state, t, sfx_pending, over_t, score, best, combo, maxcombo, tide, step, lap, flash[LANES], judge, judge_t, bub_t;
static const signed char CHART[32] = { 0,-1,1,-1,2,-1,1,-1, 3,-1,2,-1,1,-1,0,-1, 0,-1,2,-1,3,-1,2,-1, 1,-1,3,-1,2,-1,0,-1 };
static const unsigned char BAYER[16] = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };

const PgScore pg_score = {
    .bpm = 118,
    .arp = { {62, 65, 69, 72}, {58, 62, 65, 69}, {55, 58, 62, 65}, {57, 61, 64, 69} },   /* Dm Bb Gm A */
    .bass = { 38, 34, 31, 33 }, .pat = { 0, 1, 2, 3, 2, 1, 3, 2 },
    .wave = 1, .lead_vol = 1500, .bass_vol = 9500, .noise_vol = 620, .noise_mask = 1,
    .sfx_pick = { 79, 86 }, .sfx_hit = 41, .sfx_start = { 62, 69, 74 },
};

static uint16_t dith(int r, int g, int b, int x, int y) {      /* 4x4 ordered dither into 5 bit channels */
    int d = BAYER[(y & 3) * 4 + (x & 3)] - 8;
    return PACK(clampi(r + d, 0, 255), clampi(g + d, 0, 255), clampi(b + d, 0, 255));
}

static int z_y(int z) { return HY + ((HITY - HY) * (z * z >> 8) >> 8); }   /* eased: rows bunch near the horizon */
static int y_s(int y) { return 44 + (y - HY) * 212 / (HITY - HY); }         /* perspective scale 44..256 (and beyond) by screen row */
static int z_s(int z) { return y_s(z_y(z)); }
static int lane_x(int lane, int z) { return HX + ((2 * lane - 3) * LW * z_s(z) >> 9); }

static void prerender(void) {
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {          /* deep water gradient with soft light shafts */
        int k = y * 255 / H;
        int r = 4 + k / 14, g = 40 + k * 70 / 255, b = 96 + k * 60 / 255;
        int sh = (((x * 3 + y * 2) / 24) & 7) == 0 ? 10 : 0;            /* diagonal shafts, brighter near the top */
        sh = sh * (255 - k) / 255;
        bg[y * W + x] = dith(r + sh, g + sh * 2, b + sh * 2, x, y);
    }
    for (int y = HY; y < H; y++) {                                      /* the reef highway: dark lagoon floor with lane lines */
        int sc = y_s(y), half = LW * 2 * sc >> 8, k = (y - HY) * 255 / (H - HY);
        for (int x = HX - half; x <= HX + half; x++) if (x >= 0 && x < W) bg[y * W + x] = dith(6 + k / 24, 22 + k / 10, 60 + k / 5, x, y);
        if (y % 3 == 0) for (int l = 0; l <= LANES; l++) plot(bg, W, HX + ((2 * l - 4) * LW * sc >> 9), y, l == 0 || l == LANES ? C_AQUA : PACK(40, 110, 170));
    }
    line(bg, W, 0, HY, W - 1, HY, PACK(120, 220, 245));
}

static void spawn(int lane) {
    for (int i = 0; i < MAXN; i++) if (!note[i].on) { note[i].on = 1; note[i].lane = lane; note[i].z = 0; note[i].hit = 0; return; }
}
static void new_game(void) {
    memset(note, 0, sizeof note);
    state = ST_PLAY; score = 0; combo = 0; maxcombo = 0; tide = 160; step = 0; lap = 0; judge = 0; judge_t = 0;
    sfx_pending = PG_SFX_START;
}

void pg_init(int w, int h) {
    kit_init(w, h);
    HX = W / 2; HY = H * 28 / 100; LW = U(52); HITY = H - U(34);
    C_PEARL[0] = PACK(80, 235, 255); C_PEARL[1] = PACK(255, 110, 150); C_PEARL[2] = PACK(120, 255, 190); C_PEARL[3] = PACK(190, 140, 255);
    C_PEARLD[0] = PACK(20, 110, 160); C_PEARLD[1] = PACK(140, 40, 90); C_PEARLD[2] = PACK(30, 130, 100); C_PEARLD[3] = PACK(90, 60, 170);
    C_WHITE = PACK(245, 250, 255); C_DIM = PACK(120, 170, 210); C_NAVY = PACK(6, 20, 56); C_AQUA = PACK(100, 230, 250); C_GOOD = PACK(150, 255, 220); C_BAD = PACK(255, 110, 130);
    prerender();
    state = ST_TITLE; best = 0; t = 0; tide = 160;
}
int pg_take_sfx(void) { int s = sfx_pending; sfx_pending = 0; return s; }

static void miss(void) { combo = 0; tide -= 24; judge = 3; judge_t = 40; sfx_pending = PG_SFX_HIT; if (tide <= 0) { tide = 0; state = ST_OVER; over_t = 0; if (score > best) best = score; } }

void pg_update(const PgIn *in) {
    t++;
    bub_t++;
    for (int l = 0; l < LANES; l++) if (flash[l]) flash[l]--;
    if (judge_t) judge_t--;
    if (state == ST_TITLE) { if (in->pressed & (PG_START | PG_A)) new_game(); return; }
    if (state == ST_OVER) { over_t++; if (over_t > 45 && (in->pressed & (PG_START | PG_A))) new_game(); return; }
    int speed = 5 + lap;                              /* z per tick, shell reached after about 256/speed ticks */
    if (speed > 9) speed = 9;
    /* spawn from the chart; pearls take 256/speed ticks to arrive, so the chart is just a stream of notes */
    {
        static int cd;
        if (--cd <= 0) {
            cd = 3600 / (pg_score.bpm * 2);          /* an eighth note, in ticks */
            int idx = step & 31; step++;
            int ln = CHART[idx];
            if (idx == 0) lap++;
            if (ln >= 0) spawn(ln);
            else if (lap >= 2 && ((idx * 7 + lap) % 3) == 0) spawn((idx + lap) & 3);       /* off-beat pearls from the second pass */
            if (lap >= 4 && idx % 8 == 4) spawn((idx / 4 + 1) & 3);
        }
    }
    unsigned lanebits[LANES] = { PG_LEFT, PG_DOWN, PG_UP, PG_RIGHT };
    for (int l = 0; l < LANES; l++) {
        if (!(in->pressed & lanebits[l])) continue;
        flash[l] = 8;
        int best_i = -1, bd = 999;
        for (int i = 0; i < MAXN; i++) if (note[i].on && note[i].lane == l && !note[i].hit) { int d = absi(note[i].z - 256); if (d < bd) { bd = d; best_i = i; } }
        if (best_i >= 0 && bd <= 34) {
            note[best_i].on = 0; combo++; if (combo > maxcombo) maxcombo = combo;
            int perfect = bd <= 14;
            score += (perfect ? 100 : 50) * (1 + combo / 10); judge = perfect ? 1 : 2; judge_t = 30;
            tide += perfect ? 6 : 3; if (tide > 200) tide = 200; sfx_pending = PG_SFX_PICK;
        } else { combo = 0; tide -= 6; judge = 3; judge_t = 20; }
    }
    for (int i = 0; i < MAXN; i++) {
        if (!note[i].on) continue;
        note[i].z += speed;
        if (note[i].z > 256 + 36) { note[i].on = 0; miss(); if (state == ST_OVER) return; }
    }
    if (tide <= 0 && state == ST_PLAY) { tide = 0; state = ST_OVER; over_t = 0; if (score > best) best = score; sfx_pending = PG_SFX_HIT; }
}

static void shape(int lane, int x, int y, int r, uint16_t c) {       /* circle, diamond, square, triangle: readable without colour */
    switch (lane) {
    case 0: disc(fbp, pitch, x, y, r, c); break;
    case 1: diamond(fbp, pitch, x, y, r + 1, r + 1, c); break;
    case 2: rect(fbp, pitch, x - r + 1, y - r + 1, 2 * r - 1, 2 * r - 1, c); break;
    default: tri_up(fbp, pitch, x, y - r, 2 * r, r + 1, c); break;
    }
}

void pg_draw(uint16_t *fb, int p) {
    fbp = fb; pitch = p;
    for (int y = 0; y < H; y++) memcpy(fb + y * p, bg + y * W, (size_t)W * 2);
    for (int i = 0; i < 10; i++) {                          // rising bubbles
        int bx = (i * 97 + 31) % W, by = H - ((bub_t * (1 + i % 3) + i * 41) % (H + 20)), br = 1 + i % 3;
        disc(fb, p, bx, by, br, PACK(150, 210, 240)); plot(fb, p, bx - 1, by - 1, C_WHITE);
    }
    for (int l = 0; l < LANES; l++) {                       // the four shells at the hit line
        int x = lane_x(l, 256), r = U(15) * z_s(256) / 256;
        uint16_t c = flash[l] ? C_WHITE : C_PEARLD[l];
        shape(l, x, HITY, r + 3, C_NAVY);
        shape(l, x, HITY, r + 1, C_PEARL[l]);
        shape(l, x, HITY, r - 2, c);
    }
    for (int pass = 0; pass < 1; pass++) for (int i = 0; i < MAXN; i++) {
        if (!note[i].on) continue;
        int z = note[i].z, y = z_y(z), x = lane_x(note[i].lane, z), r = (U(14) * z_s(z) >> 8);
        if (r < 2) r = 2;
        shape(note[i].lane, x, y, r + 1, C_NAVY);
        shape(note[i].lane, x, y, r, C_PEARL[note[i].lane]);
        shape(note[i].lane, x - r / 4, y - r / 3, r / 2, C_WHITE);
    }
    int s1 = W >= 300 ? 2 : 1; char b[24];
    if (state == ST_TITLE) {
        int big = W >= 300 ? 5 : 3;
        text_c("TIDEBEAT", U(20), big, C_WHITE, C_PEARLD[0]);
        text_c("FOUR LANES  FOLLOW THE PEARLS", U(20) + 7 * big + U(14), 1, C_DIM, C_NAVY);
        text_c("PAD OR FACE BUTTONS", H - U(84), 1, C_WHITE, C_NAVY);
        if ((t / 30) & 1) text_c("PRESS START", H - U(66), s1, C_GOOD, C_NAVY);
    } else {
        text("SCORE", U(8), U(8), 1, C_DIM); num(b, score); text(b, U(8), U(18), s1, C_WHITE);
        if (combo > 1) { b[0] = 'X'; num(b + 1, combo); text(b, W - U(50), U(8), s1, C_PEARL[1]); }
        rect(fb, p, W / 2 - U(40), U(8), U(80), U(6), C_NAVY);                       // tide meter
        rect(fb, p, W / 2 - U(40), U(8), U(80) * tide / 200, U(6), tide > 60 ? C_AQUA : C_BAD);
        if (judge_t) text_c(judge == 1 ? "PERFECT" : judge == 2 ? "GOOD" : "MISS", HY + U(18), s1, judge == 3 ? C_BAD : C_GOOD, C_NAVY);
        if (state == ST_OVER) {
            rect(fb, p, W / 2 - U(100), H / 2 - U(40), U(200), U(88), C_NAVY);
            rect(fb, p, W / 2 - U(100), H / 2 - U(40), U(200), 1, C_AQUA); rect(fb, p, W / 2 - U(100), H / 2 + U(48), U(200), 1, C_AQUA);
            text_c("TIDE OUT", H / 2 - U(30), s1 + 1, C_PEARL[1], C_NAVY);
            num(b, score); text_c(b, H / 2 - U(2), s1, C_WHITE, C_PEARLD[0]);
            text_c("BEST COMBO", H / 2 + U(16), 1, C_DIM, C_NAVY); num(b, maxcombo); text_c(b, H / 2 + U(26), 1, C_WHITE, C_NAVY);
            if (over_t > 45 && ((t / 30) & 1)) text_c("PRESS START", H / 2 + U(38), 1, C_GOOD, C_NAVY);
        }
    }
}
