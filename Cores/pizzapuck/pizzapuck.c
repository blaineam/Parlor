/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Pizza Puck - 1-4 player table-hockey, written as a libretro core.
 * Copyright (C) Parlor contributors.
 *
 * ORIGINAL WORK: all code, art (drawn in code) and audio (synthesised in code). No third-party assets.
 * Part of the Parlor Arcade collection. Seats 1+3 defend the left goal, seats 2+4 the right goal
 * (so 2 players = duel, 4 players = 2v2). With one human the other side is a CPU chef.
 * D-pad pushes your paddle; any face button is a short speed burst. First to 5 goals wins.
 * Integer-only and deterministic; the whole state is one padding-free struct for rollback netplay.
 */
#include "../kit/parlor_kit.h"

#define GAME_NAME "Pizza Puck"
#define GAME_MAGIC 0x50505543 /* 'PPUC' */
#define NP 4
#define GOALS_TO_WIN 5
#define RINK_L 16
#define RINK_R 304
#define RINK_T 34
#define RINK_B 222
#define GOAL_HALF 36 /* half height of the goal mouth in px */
#define MR 13        /* paddle radius px */
#define PR 8         /* puck radius px */
#define TRAIL 6

enum { ST_TITLE = 0, ST_SERVE, ST_PLAY, ST_GOAL, ST_WIN };

typedef struct {
    Kit k;
    int32_t joined[NP], prev[NP], boost[NP], cool[NP];
    int32_t mx[NP], my[NP], mvx[NP], mvy[NP];
    int32_t px, py, pvx, pvy, hit;
    int32_t score[2], scorer, matchWinner, serveDir, blink, rally;
    int32_t trail[TRAIL * 2];
} Game;
typedef char game_has_no_padding[(sizeof(Game) % 4 == 0) ? 1 : -1];
static Game G;

#define COL_NAVY RGB(24, 16, 58)
#define COL_WHITE RGB(255, 255, 255)
#define COL_BLACK RGB(6, 4, 20)
#define COL_CYAN RGB(90, 230, 255)
#define COL_PINK RGB(255, 110, 200)
#define COL_TABLE_A RGB(34, 40, 104)
#define COL_TABLE_B RGB(30, 34, 94)
#define COL_RAIL RGB(120, 96, 220)
#define COL_PEPP RGB(200, 36, 60)
static const uint16_t pal_base[NP] = {RGB(255, 84, 100), RGB(64, 156, 255), RGB(52, 214, 140), RGB(184, 112, 255)};
static const uint16_t pal_lite[NP] = {RGB(255, 156, 168), RGB(154, 208, 255), RGB(150, 246, 200), RGB(220, 176, 255)};
static const uint16_t pal_dark[NP] = {RGB(170, 30, 66), RGB(30, 78, 196), RGB(16, 130, 92), RGB(106, 52, 188)};

static const uint8_t lead_notes[64] = {
    69, 0, 0, 72, 0, 0, 76, 0, 74, 0, 72, 0, 69, 0, 0, 0, /* Am */
    65, 0, 0, 69, 0, 0, 72, 0, 70, 0, 69, 0, 65, 0, 0, 0, /* F */
    67, 0, 0, 71, 0, 0, 74, 0, 72, 0, 71, 0, 67, 0, 0, 0, /* G */
    64, 0, 0, 68, 0, 0, 71, 0, 76, 0, 71, 0, 68, 0, 64, 0, /* E */
};
static const uint8_t bar_root[4] = {45, 41, 43, 40};
static const int8_t bass_pat[16] = {0, -1, 0, 0, -1, 7, -1, 0, 0, -1, 0, 12, -1, 7, 0, -1};
static const Song song = {lead_notes, bar_root, bass_pat};

static int team_of(int i) { return i & 1; } /* 0 = left goal defenders */
static int is_cpu(const Game *g, int i) { return g->joined[i] == 2; }
static int joined_count(const Game *g) {
    int n = 0;
    for (int i = 0; i < NP; i++) n += g->joined[i] ? 1 : 0;
    return n;
}

static void place_paddles(Game *g) {
    for (int i = 0; i < NP; i++) {
        int t = team_of(i), second = i >> 1, mate = g->joined[second ? i - 2 : i + 2];
        g->mx[i] = (t == 0 ? RINK_L + 52 : RINK_R - 52) * 256;
        g->my[i] = (second ? 166 : (mate ? 92 : 128)) * 256;
        g->mvx[i] = g->mvy[i] = 0;
        g->boost[i] = g->cool[i] = 0;
    }
}

static void serve(Game *g, int dir) {
    g->k.state = ST_SERVE;
    g->k.timer = 0;
    g->px = 160 * 256;
    g->py = ((RINK_T + RINK_B) / 2) * 256;
    g->pvx = g->pvy = 0;
    g->serveDir = dir;
    g->rally = 0;
    for (int i = 0; i < TRAIL; i++) {
        g->trail[i * 2] = g->px;
        g->trail[i * 2 + 1] = g->py;
    }
    place_paddles(g);
}

static void game_init(Game *g) {
    kit_init(&g->k, GAME_MAGIC, 0x70C0FFEEu);
    memset(((char *)g) + sizeof(Kit), 0, sizeof(Game) - sizeof(Kit));
    g->scorer = -1;
    g->matchWinner = -1;
    place_paddles(g);
    g->px = 160 * 256;
    g->py = 128 * 256;
}

static void start_match(Game *g) {
    /* seat layout: with one human, seat 1 (right side) is a CPU; a lone side-two partner is also CPU-filled */
    int human = 0;
    for (int i = 0; i < NP; i++) human += g->joined[i] == 1;
    if (human == 1) {
        int me = -1;
        for (int i = 0; i < NP; i++) if (g->joined[i] == 1) me = i;
        g->joined[1 - team_of(me)] = 2;
    }
    if (!g->joined[0] && !g->joined[2]) g->joined[0] = 2;
    if (!g->joined[1] && !g->joined[3]) g->joined[1] = 2;
    g->score[0] = g->score[1] = 0;
    g->matchWinner = -1;
    note(&g->k, 72, 500, 14);
    serve(g, 1);
}

/* CPU paddle: defend when the puck is on its side, lunge at it, otherwise hold the home line */
static int cpu_pad(const Game *g, int i) {
    int t = team_of(i), m = 0;
    int homeX = t == 0 ? RINK_L + 52 : RINK_R - 52;
    int tx = homeX, ty = 128;
    int px = g->px >> 8, py = g->py >> 8;
    int onMySide = t == 0 ? px < 170 : px > 150;
    if (g->k.state == ST_PLAY && onMySide) {
        tx = px + (t == 0 ? -10 : 10);
        ty = py + ((g->k.frame >> 5) & 1 ? 3 : -3);
        if (i >= 2) ty = py + 22;
        if (i < 2 && g->joined[i + 2]) ty = py - 22;
    } else if (g->k.state == ST_PLAY) {
        ty = 128 + ((py - 128) >> 1);
        if (g->joined[i < 2 ? i + 2 : i - 2]) ty += i >= 2 ? 36 : -36;
    }
    int cx = g->mx[i] >> 8, cy = g->my[i] >> 8;
    if (cx < tx - 3) m |= M_RIGHT;
    else if (cx > tx + 3) m |= M_LEFT;
    if (cy < ty - 3) m |= M_DOWN;
    else if (cy > ty + 3) m |= M_UP;
    if (onMySide && iabs(px - cx) < 30 && iabs(py - cy) < 20 && ((g->k.frame >> 3) & 3) == 0) m |= PAD(0);
    return m;
}

static void collide_paddle(Game *g, int i) {
    int64_t dx = g->px - g->mx[i], dy = g->py - g->my[i];
    int64_t rr = (int64_t)(MR + PR) * 256;
    if (dx * dx + dy * dy >= rr * rr) return;
    int dist = (int)isqrt64((uint64_t)(dx * dx + dy * dy));
    int nx, ny;
    if (dist < 16) {
        nx = team_of(i) == 0 ? 256 : -256;
        ny = 0;
        dist = 1;
    } else {
        nx = (int)(dx * 256 / dist);
        ny = (int)(dy * 256 / dist);
    }
    g->px = g->mx[i] + (int)((int64_t)nx * rr / 256);
    g->py = g->my[i] + (int)((int64_t)ny * rr / 256);
    int rvx = g->pvx - g->mvx[i], rvy = g->pvy - g->mvy[i];
    int vn = (rvx * nx + rvy * ny) >> 8;
    if (vn < 0) {
        g->pvx -= (vn * nx >> 8) * 480 / 256;
        g->pvy -= (vn * ny >> 8) * 480 / 256;
    }
    /* a bit of the paddle's own push, and a floor so taps are never dead */
    g->pvx += g->mvx[i] / 3;
    g->pvy += g->mvy[i] / 3;
    int sp = (int)isqrt64((uint64_t)((int64_t)g->pvx * g->pvx + (int64_t)g->pvy * g->pvy));
    if (sp < 700) {
        g->pvx += nx * (700 - sp) / 256;
        g->pvy += ny * (700 - sp) / 256;
    }
    g->rally++;
    g->hit = 8;
    thud(&g->k, 4 + imin(sp / 200, 10));
    shake(&g->k, 1 + (sp > 1500));
    burst(&g->k, g->px, g->py, 8, 500, pal_base[i], pal_lite[i], 18);
    spawn(&g->k, PK_RING, g->px, g->py, 0, 500, 12, pal_lite[i], 2 * 256);
}

static void goal_scored(Game *g, int side) { /* side that scored: 0 = left team */
    Kit *k = &g->k;
    g->score[side]++;
    g->scorer = side;
    k->state = ST_GOAL;
    k->timer = 0;
    int x = side == 0 ? RINK_R * 256 : RINK_L * 256;
    burst(k, x, g->py, 36, 1100, pal_base[side], pal_lite[side], 40);
    spawn(k, PK_RING, x, g->py, 0, 900, 30, COL_WHITE, 3 * 256);
    shake(k, 7);
    jingle_start(k, 1);
    g->pvx = g->pvy = 0;
}

static void game_sim(Game *g, const int32_t in[NP]) {
    Kit *k = &g->k;
    int press[NP], pad[NP];
    for (int i = 0; i < NP; i++) {
        press[i] = in[i] & ~g->prev[i];
        g->prev[i] = in[i];
        pad[i] = in[i];
    }
    k->frame++;
    k->timer++;
    g->blink++;
    particles_tick(k);
    voices_tick(k);
    jingle_tick(k);
    shake_tick(k);
    if (g->hit > 0) g->hit--;

    if (k->state == ST_TITLE) {
        for (int i = 0; i < NP; i++) {
            if (press[i] & M_SELECT) g->joined[i] = 0;
            else if ((press[i] & M_START) && g->joined[i] == 1) {
                start_match(g);
                return;
            } else if ((press[i] & (M_START | M_ACT)) && g->joined[i] != 1) {
                g->joined[i] = 1;
                blip(k, 76 + i * 3, 4000000);
            }
        }
        /* idle paddles drift for the attract screen */
        return;
    }
    if (k->state == ST_WIN) {
        if (k->timer % 22 == 0 && k->timer < 240) confetti(k, 5, pal_base[g->matchWinner], COL_PINK, COL_CYAN);
        if (k->timer > 70)
            for (int i = 0; i < NP; i++)
                if ((press[i] & M_START) && g->joined[i] == 1) {
                    int j[NP];
                    for (int q = 0; q < NP; q++) j[q] = g->joined[q] == 2 ? 0 : g->joined[q];
                    uint32_t rng = k->rng;
                    game_init(g);
                    g->k.rng = rng;
                    for (int q = 0; q < NP; q++) g->joined[q] = j[q];
                    return;
                }
        return;
    }

    /* paddles */
    for (int i = 0; i < NP; i++) {
        if (!g->joined[i]) continue;
        int m = is_cpu(g, i) ? cpu_pad(g, i) : pad[i];
        if (g->cool[i] > 0) g->cool[i]--;
        if (g->boost[i] > 0) g->boost[i]--;
        if (g->cool[i] == 0 && (is_cpu(g, i) ? (m & PAD(0)) : (press[i] & M_ACT))) {
            g->boost[i] = 10;
            g->cool[i] = 50;
            voice_start(k, 1, 390000000, 2000000, 260, 26, 0);
        }
        int acc = g->boost[i] > 0 ? 150 : 70, maxv = g->boost[i] > 0 ? 1500 : 880;
        int ax = ((m & M_RIGHT) ? 1 : 0) - ((m & M_LEFT) ? 1 : 0);
        int ay = ((m & M_DOWN) ? 1 : 0) - ((m & M_UP) ? 1 : 0);
        g->mvx[i] = g->mvx[i] * 232 / 256 + ax * acc;
        g->mvy[i] = g->mvy[i] * 232 / 256 + ay * acc;
        g->mvx[i] = iclamp(g->mvx[i], -maxv, maxv);
        g->mvy[i] = iclamp(g->mvy[i], -maxv, maxv);
        g->mx[i] += g->mvx[i];
        g->my[i] += g->mvy[i];
        int lo = team_of(i) == 0 ? RINK_L + MR + 2 : 160 + MR + 4;
        int hi = team_of(i) == 0 ? 160 - MR - 4 : RINK_R - MR - 2;
        g->mx[i] = iclamp(g->mx[i], lo * 256, hi * 256);
        g->my[i] = iclamp(g->my[i], (RINK_T + MR + 2) * 256, (RINK_B - MR - 2) * 256);
    }

    if (k->state == ST_SERVE) {
        if (k->timer == 60 || k->timer == 120 || k->timer == 180) blip(k, 76, 0);
        if (k->timer >= 180) {
            k->state = ST_PLAY;
            k->timer = 0;
            note(k, 88, 700, 20);
            g->pvx = g->serveDir * 520;
            g->pvy = (krndr(k, 5) - 2) * 120;
        }
        return;
    }
    if (k->state == ST_GOAL) {
        if (k->timer > 120) {
            if (g->score[g->scorer] >= GOALS_TO_WIN) {
                g->matchWinner = g->scorer;
                k->state = ST_WIN;
                k->timer = 0;
                jingle_start(k, 2);
                confetti(k, 70, pal_base[g->scorer], pal_lite[g->scorer], COL_WHITE);
            } else {
                serve(g, g->scorer == 0 ? 1 : -1);
            }
        }
        return;
    }

    /* puck */
    for (int i = TRAIL - 1; i > 0; i--) {
        g->trail[i * 2] = g->trail[(i - 1) * 2];
        g->trail[i * 2 + 1] = g->trail[(i - 1) * 2 + 1];
    }
    g->trail[0] = g->px;
    g->trail[1] = g->py;
    g->pvx = g->pvx * 4090 / 4096;
    g->pvy = g->pvy * 4090 / 4096;
    {
        int sp = (int)isqrt64((uint64_t)((int64_t)g->pvx * g->pvx + (int64_t)g->pvy * g->pvy));
        if (sp > 2300) {
            g->pvx = g->pvx * 2300 / sp;
            g->pvy = g->pvy * 2300 / sp;
        }
    }
    g->px += g->pvx;
    g->py += g->pvy;
    for (int i = 0; i < NP; i++)
        if (g->joined[i]) collide_paddle(g, i);
    /* walls */
    int top = (RINK_T + PR) * 256, bot = (RINK_B - PR) * 256;
    if (g->py < top) { g->py = top; g->pvy = -g->pvy; thud(k, 2); }
    if (g->py > bot) { g->py = bot; g->pvy = -g->pvy; thud(k, 2); }
    int cy = ((RINK_T + RINK_B) / 2) * 256;
    int inMouth = iabs(g->py - cy) < (GOAL_HALF - 2) * 256;
    if (g->px < (RINK_L + PR) * 256) {
        if (inMouth && g->px < (RINK_L - 2) * 256) { goal_scored(g, 1); return; }
        if (!inMouth) { g->px = (RINK_L + PR) * 256; g->pvx = -g->pvx; thud(k, 3); }
    }
    if (g->px > (RINK_R - PR) * 256) {
        if (inMouth && g->px > (RINK_R + 2) * 256) { goal_scored(g, 0); return; }
        if (!inMouth) { g->px = (RINK_R - PR) * 256; g->pvx = -g->pvx; thud(k, 3); }
    }
    if (k->timer % 90 == 0 && k->timer > 0 && g->pvx * g->pvx + g->pvy * g->pvy < 90000) { /* stalled: nudge */
        g->pvx += (g->px < 160 * 256 ? 1 : -1) * 240;
    }
}

/* ------------------------------ rendering ------------------------------ */

static void draw_rink(const Game *g, int ox, int oy) {
    rect(0, 0, SCR_W, SCR_H, COL_NAVY);
    for (int y = 0; y < SCR_H; y += 4) rect_mix(0, y, SCR_W, 2, RGB(48, 28, 98), 10);
    int cy = (RINK_T + RINK_B) / 2;
    /* rails */
    rect(RINK_L - 8 + ox, RINK_T - 8 + oy, RINK_R - RINK_L + 16, RINK_B - RINK_T + 16, RGB(10, 8, 40));
    rect(RINK_L - 6 + ox, RINK_T - 6 + oy, RINK_R - RINK_L + 12, RINK_B - RINK_T + 12, COL_RAIL);
    for (int y = RINK_T; y < RINK_B; y += 8)
        for (int x = RINK_L; x < RINK_R; x += 8) rect(x + ox, y + oy, 8, 8, (((x - RINK_L) / 8 + (y - RINK_T) / 8) & 1) ? COL_TABLE_A : COL_TABLE_B);
    /* centre line + circle */
    rect(159 + ox, RINK_T + oy, 2, RINK_B - RINK_T, RGB(150, 130, 240));
    ring_mix(160 + ox, cy + oy, 26, 2, RGB(150, 130, 240), 32);
    disc(160 + ox, cy + oy, 3, RGB(150, 130, 240));
    /* goals */
    for (int s = 0; s < 2; s++) {
        int x = s == 0 ? RINK_L - 8 : RINK_R - 4;
        uint16_t c = s == 0 ? pal_base[0] : pal_base[1];
        rect(x + ox, cy - GOAL_HALF + oy, 12, GOAL_HALF * 2, RGB(10, 8, 40));
        rect(x + ox + (s == 0 ? 0 : 8), cy - GOAL_HALF + oy, 4, GOAL_HALF * 2, c);
        rect_mix(s == 0 ? RINK_L + ox : RINK_R - 10 + ox, cy - GOAL_HALF + oy, 10, GOAL_HALF * 2, c, 8);
        if (g->k.state == ST_GOAL && g->scorer != s && (g->k.timer / 6) & 1) rect_mix(x + ox, cy - GOAL_HALF + oy, 12, GOAL_HALF * 2, COL_WHITE, 20);
    }
}

static void draw_pepperoni(int cx, int cy, int r, int hot) {
    disc(cx + 1, cy + 2, r, COL_BLACK);
    disc_shaded(cx, cy, r, COL_PEPP, RGB(255, 120, 130), RGB(130, 16, 44));
    rect(cx - 3, cy - 2, 2, 2, RGB(255, 190, 190));
    rect(cx + 2, cy + 1, 2, 2, RGB(255, 190, 190));
    if (hot) ring_mix(cx, cy, r + 2, 2, COL_WHITE, 20);
}

static void draw_paddle(const Game *g, int i, int ox, int oy) {
    int x = (g->mx[i] >> 8) + ox, y = (g->my[i] >> 8) + oy;
    disc(x + 2, y + 4, MR, COL_BLACK);
    disc(x, y, MR, pal_dark[i]);
    disc_shaded(x, y, MR - 2, pal_base[i], pal_lite[i], pal_dark[i]);
    disc(x, y, 5, pal_lite[i]);
    disc(x, y, 3, pal_base[i]);
    if (g->boost[i] > 0) ring_mix(x, y, MR + 3, 2, COL_WHITE, 22);
    if (is_cpu(g, i)) rect(x - 4, y - 1, 8, 2, COL_WHITE);
}

static void draw_score(const Game *g) {
    char b[4] = "0";
    for (int s = 0; s < 2; s++) {
        b[0] = (char)('0' + g->score[s]);
        text_c(s == 0 ? 120 : 200, 6, b, 3, pal_lite[s], COL_BLACK);
    }
    text_c(160, 12, "-", 2, COL_WHITE, COL_BLACK);
    for (int s = 0; s < 2; s++)
        for (int p = 0; p < GOALS_TO_WIN; p++) {
            int x = s == 0 ? 60 - p * 9 + 20 : 240 + p * 9 - 20;
            disc(x, 16, 3, p < g->score[s] ? pal_base[s] : RGB(50, 40, 90));
        }
}

static void game_render(const Game *g) {
    const Kit *k = &g->k;
    int ox = k->shx, oy = k->shy;
    draw_rink(g, ox, oy);
    if (k->state == ST_TITLE) {
        int bob = tri(k->frame, 60) / 5;
        text_c(160, 36 + bob, "PIZZA", 5, COL_PINK, COL_BLACK);
        text_c(160, 76 + bob, "PUCK", 5, COL_CYAN, COL_BLACK);
        draw_pepperoni(160, 134, 12, 0);
        for (int i = 0; i < NP; i++) {
            int x = 18 + i * 76, y = 168;
            int on = g->joined[i] != 0;
            panel(x, y, 70, 56, on ? pal_base[i] : RGB(70, 60, 110), COL_NAVY);
            if (!on) {
                text_c(x + 35, y + 16, "PRESS", 1, RGB(160, 150, 210), COL_NAVY);
                text_c(x + 35, y + 28, "START", 1, RGB(160, 150, 210), COL_NAVY);
            } else {
                char nm[3] = "P1";
                nm[1] = (char)('1' + i);
                text(x + 6, y + 6, nm, 1, pal_lite[i]);
                disc_shaded(x + 35, y + 32, 10, pal_base[i], pal_lite[i], pal_dark[i]);
                text_c(x + 35, y + 46, i & 1 ? "RIGHT" : "LEFT", 1, pal_lite[i], COL_NAVY);
            }
        }
        if ((g->blink / 30) & 1) text_c(160, 152, joined_count(g) ? "START AGAIN TO PLAY" : "PRESS START TO JOIN", 1, COL_WHITE, COL_BLACK);
        return;
    }
    for (int i = TRAIL - 1; i >= 1; i--) disc_mix((g->trail[i * 2] >> 8) + ox, (g->trail[i * 2 + 1] >> 8) + oy, PR - i / 2, COL_PEPP, 6 - i);
    draw_pepperoni((g->px >> 8) + ox, (g->py >> 8) + oy, PR, g->hit > 0);
    for (int i = 0; i < NP; i++)
        if (g->joined[i]) draw_paddle(g, i, ox, oy);
    particles_draw(k, ox, oy);
    draw_score(g);
    if (k->state == ST_SERVE) {
        char c[2] = {(char)('3' - k->timer / 60), 0};
        if (k->timer < 180) text_c(160, 98, c, 5, COL_WHITE, COL_BLACK);
    } else if (k->state == ST_GOAL) {
        text_c(160, 98, "GOAL!", 5, pal_lite[g->scorer], COL_BLACK);
    } else if (k->state == ST_WIN) {
        darken(2);
        particles_draw(k, 0, 0);
        int w = g->matchWinner;
        panel(40, 70, 240, 90, pal_base[w], COL_NAVY);
        text_c(160, 80, w == 0 ? "LEFT SIDE WINS" : "RIGHT SIDE WINS", 2, pal_lite[w], COL_BLACK);
        text_c(160, 106, "PIZZA PUCK CHAMPS", 2, COL_WHITE, COL_BLACK);
        if (k->timer > 70 && (g->blink / 30) & 1) text_c(160, 136, "START TO PLAY AGAIN", 1, COL_PINK, COL_BLACK);
    }
}

static void game_audio(Game *g, int16_t *out) {
    int t = 0;
    switch (g->k.state) {
    case ST_TITLE: t = 150; break;
    case ST_SERVE: t = 90; break;
    case ST_PLAY: t = 210; break;
    case ST_GOAL: t = 60; break;
    default: t = 230; break;
    }
    g->k.tense = g->k.state == ST_PLAY && (g->score[0] >= GOALS_TO_WIN - 1 || g->score[1] >= GOALS_TO_WIN - 1);
    audio_frame(&g->k, &song, t, out);
}

#include "../kit/parlor_kit_glue.h"
