/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Topping Panic - a 1-4 player survival dodge game, written as a libretro core.
 * Copyright (C) Parlor contributors.
 *
 * ORIGINAL WORK: all code, art (drawn in code) and audio (synthesised in code). No third-party assets.
 * Part of the Parlor Arcade collection. Toppings rain down on the kitchen counter. Run, jump (twice!)
 * and grab the cyan shield bubbles. Last chef standing takes the round; first to 3 rounds wins.
 * Playing alone? Survive as long as you can.
 * Integer-only and deterministic; the whole state is one padding-free struct for rollback netplay.
 */
#include "../kit/parlor_kit.h"

#define GAME_NAME "Topping Panic"
#define GAME_MAGIC 0x544F5050 /* 'TOPP' */
#define NP 4
#define NTOP 28
#define FLOOR_Y 196
#define WINS_NEEDED 3
#define LIVES 3

enum { ST_TITLE = 0, ST_COUNT, ST_PLAY, ST_ROUNDEND, ST_WIN };
enum { TK_PEP = 0, TK_SHROOM, TK_OLIVE, TK_PEPPER, TK_CHILI, TK_SHIELD };

typedef struct {
    int32_t alive, x, y, vx, vy, lives, inv, shield, wins, jumps, face, hurt, died;
} Chef;
typedef struct {
    int32_t active, kind, x, y, vx, vy, spin, r;
} Top;

typedef struct {
    Kit k;
    int32_t joined[NP], prev[NP];
    Chef chef[NP];
    Top top[NTOP];
    int32_t round, playT, nextSpawn, roundWinner, matchWinner, solo, blink, lastSurvived, spawned;
} Game;
typedef char game_has_no_padding[(sizeof(Game) % 4 == 0) ? 1 : -1];
static Game G;

#define COL_NAVY RGB(24, 16, 58)
#define COL_WHITE RGB(255, 255, 255)
#define COL_BLACK RGB(6, 4, 20)
#define COL_CYAN RGB(90, 230, 255)
#define COL_PINK RGB(255, 110, 200)
#define COL_WALL_A RGB(52, 30, 104)
#define COL_WALL_B RGB(44, 26, 92)
#define COL_COUNTER RGB(226, 90, 140)
#define COL_COUNTER_DK RGB(150, 48, 100)
#define COL_PEPP RGB(210, 40, 62)
#define COL_SHROOM RGB(238, 220, 206)
#define COL_OLIVE RGB(84, 52, 120)
#define COL_PEPPER RGB(60, 200, 120)
static const uint16_t pal_base[NP] = {RGB(255, 84, 100), RGB(64, 156, 255), RGB(52, 214, 140), RGB(184, 112, 255)};
static const uint16_t pal_lite[NP] = {RGB(255, 156, 168), RGB(154, 208, 255), RGB(150, 246, 200), RGB(220, 176, 255)};
static const uint16_t pal_dark[NP] = {RGB(170, 30, 66), RGB(30, 78, 196), RGB(16, 130, 92), RGB(106, 52, 188)};

static const uint8_t lead_notes[64] = {
    62, 0, 65, 69, 0, 65, 74, 0, 72, 0, 69, 0, 65, 0, 69, 0, /* Dm */
    58, 0, 62, 65, 0, 62, 70, 0, 69, 0, 65, 0, 62, 0, 65, 0, /* Bb */
    60, 0, 64, 67, 0, 64, 72, 0, 71, 0, 67, 0, 64, 0, 67, 0, /* C */
    57, 0, 61, 64, 0, 61, 69, 0, 73, 0, 76, 0, 73, 0, 69, 0, /* A */
};
static const uint8_t bar_root[4] = {38, 34, 36, 33};
static const int8_t bass_pat[16] = {0, 0, -1, 12, 0, -1, 7, -1, 0, 0, -1, 12, 0, -1, 7, 12};
static const Song song = {lead_notes, bar_root, bass_pat};

static int joined_count(const Game *g) {
    int n = 0;
    for (int i = 0; i < NP; i++) n += g->joined[i] ? 1 : 0;
    return n;
}
static int alive_count(const Game *g) {
    int n = 0;
    for (int i = 0; i < NP; i++) n += g->chef[i].alive ? 1 : 0;
    return n;
}

static void new_round(Game *g) {
    Kit *k = &g->k;
    memset(g->top, 0, sizeof(g->top));
    memset(k->part, 0, sizeof(k->part));
    g->round++;
    g->playT = 0;
    g->nextSpawn = 30;
    g->roundWinner = -1;
    int n = joined_count(g), slot = 0;
    for (int i = 0; i < NP; i++) {
        Chef *c = &g->chef[i];
        int w = c->wins;
        memset(c, 0, sizeof(*c));
        c->wins = w;
        if (!g->joined[i]) continue;
        c->alive = 1;
        c->lives = LIVES;
        c->x = (SCR_W * (2 * slot + 1) / (2 * n)) * 256;
        c->y = FLOOR_Y * 256;
        c->face = 1;
        c->inv = 60;
        slot++;
    }
    k->state = ST_COUNT;
    k->timer = 0;
}

static void game_init(Game *g) {
    kit_init(&g->k, GAME_MAGIC, 0x7099A1C5u);
    memset(((char *)g) + sizeof(Kit), 0, sizeof(Game) - sizeof(Kit));
    g->roundWinner = g->matchWinner = -1;
}

static void start_match(Game *g) {
    for (int i = 0; i < NP; i++) g->chef[i].wins = 0;
    g->round = 0;
    g->solo = joined_count(g) == 1;
    g->matchWinner = -1;
    note(&g->k, 72, 500, 14);
    new_round(g);
}

static void spawn_top(Game *g, int kind, int x, int vy) {
    for (int i = 0; i < NTOP; i++) {
        Top *t = &g->top[i];
        if (t->active) continue;
        t->active = 1;
        t->kind = kind;
        t->x = x * 256;
        t->y = -12 * 256;
        t->vx = kind == TK_SHIELD ? 0 : (krndr(&g->k, 161) - 80);
        t->vy = vy;
        t->spin = krndr(&g->k, 16);
        t->r = kind == TK_CHILI ? 10 : (kind == TK_SHIELD ? 9 : (kind == TK_OLIVE ? 5 : 7));
        g->spawned++;
        return;
    }
}

static void hurt_chef(Game *g, int i) {
    Chef *c = &g->chef[i];
    Kit *k = &g->k;
    if (c->inv > 0) return;
    if (c->shield > 0) {
        c->shield = 0;
        c->inv = 40;
        thud(k, 6);
        spawn(k, PK_RING, c->x, c->y - 10 * 256, 0, 800, 18, COL_CYAN, 3 * 256);
        return;
    }
    c->lives--;
    c->inv = 90;
    c->hurt = 14;
    c->vy = -1100;
    thud(k, 12);
    shake(k, 4);
    burst(k, c->x, c->y - 10 * 256, 18, 700, pal_base[i], COL_WHITE, 28);
    if (c->lives <= 0) {
        c->alive = 0;
        c->died = g->playT;
        zap(k);
        burst(k, c->x, c->y - 10 * 256, 30, 1000, pal_lite[i], COL_PEPP, 40);
        shake(k, 6);
    }
}

static void end_round(Game *g, int winner) {
    Kit *k = &g->k;
    g->roundWinner = winner;
    k->state = ST_ROUNDEND;
    k->timer = 0;
    if (winner >= 0) {
        g->chef[winner].wins++;
        jingle_start(k, 1);
        confetti(k, 24, pal_base[winner], pal_lite[winner], COL_WHITE);
    }
}

static void game_sim(Game *g, const int32_t in[NP]) {
    Kit *k = &g->k;
    int press[NP];
    for (int i = 0; i < NP; i++) {
        press[i] = in[i] & ~g->prev[i];
        g->prev[i] = in[i];
    }
    k->frame++;
    k->timer++;
    g->blink++;
    particles_tick(k);
    voices_tick(k);
    jingle_tick(k);
    shake_tick(k);

    switch (k->state) {
    case ST_TITLE:
        for (int i = 0; i < NP; i++) {
            if (press[i] & M_SELECT) g->joined[i] = 0;
            else if ((press[i] & M_START) && g->joined[i]) {
                start_match(g);
                return;
            } else if ((press[i] & (M_START | M_ACT)) && !g->joined[i]) {
                g->joined[i] = 1;
                blip(k, 76 + i * 3, 4000000);
            }
        }
        return;
    case ST_COUNT:
        if (k->timer == 60 || k->timer == 120) blip(k, 76, 0);
        if (k->timer >= 180) {
            k->state = ST_PLAY;
            k->timer = 0;
            note(k, 88, 700, 20);
        }
        break;
    case ST_ROUNDEND:
        if (k->timer > 150) {
            int w = -1;
            for (int i = 0; i < NP; i++)
                if (g->chef[i].wins >= WINS_NEEDED) w = i;
            if (w >= 0 || g->solo) {
                g->matchWinner = w;
                k->state = ST_WIN;
                k->timer = 0;
                jingle_start(k, 2);
                if (w >= 0) confetti(k, 70, pal_base[w], pal_lite[w], COL_WHITE);
            } else {
                new_round(g);
            }
        }
        break;
    case ST_WIN:
        if (k->timer % 22 == 0 && k->timer < 240 && g->matchWinner >= 0) confetti(k, 5, pal_base[g->matchWinner], COL_PINK, COL_CYAN);
        if (k->timer > 70)
            for (int i = 0; i < NP; i++)
                if ((press[i] & M_START) && g->joined[i]) {
                    int j[NP];
                    for (int q = 0; q < NP; q++) j[q] = g->joined[q];
                    uint32_t rng = k->rng;
                    game_init(g);
                    g->k.rng = rng;
                    for (int q = 0; q < NP; q++) g->joined[q] = j[q];
                    return;
                }
        return;
    default: break;
    }

    /* chefs: run, double-jump */
    for (int i = 0; i < NP; i++) {
        Chef *c = &g->chef[i];
        if (!g->joined[i]) continue;
        if (c->hurt > 0) c->hurt--;
        if (c->inv > 0) c->inv--;
        if (c->shield > 0) c->shield--;
        if (!c->alive) {
            if (c->y < (SCR_H + 30) * 256) { c->vy += 60; c->y += c->vy; c->x += c->vx; } /* tumble away */
            continue;
        }
        int ax = ((in[i] & M_RIGHT) ? 1 : 0) - ((in[i] & M_LEFT) ? 1 : 0);
        if (k->state != ST_PLAY && k->state != ST_COUNT) ax = 0;
        c->vx = c->vx * 220 / 256 + ax * 98;
        c->vx = iclamp(c->vx, -700, 700);
        if (ax) c->face = ax;
        c->x = iclamp(c->x + c->vx, 12 * 256, (SCR_W - 12) * 256);
        int onGround = c->y >= FLOOR_Y * 256;
        if (onGround) c->jumps = 0;
        if ((press[i] & (M_ACT | M_UP)) && c->jumps < 2 && k->state != ST_ROUNDEND) {
            c->vy = c->jumps == 0 ? -1650 : -1450;
            c->jumps++;
            voice_start(k, 0, 40000000 + c->jumps * 12000000, 4000000, 300, 16, 0x40000000u);
            spawn(k, PK_PUFF, c->x, c->y, 0, 0, 14, COL_WHITE, 4 * 256);
        }
        c->vy += 92;
        c->y += c->vy;
        if (c->y >= FLOOR_Y * 256) {
            if (c->vy > 900) spawn(k, PK_PUFF, c->x, FLOOR_Y * 256, 0, 0, 12, COL_WHITE, 3 * 256);
            c->y = FLOOR_Y * 256;
            c->vy = 0;
        }
    }

    if (k->state != ST_PLAY) {
        /* toppings keep falling gently during the round-end celebration */
        goto toppings;
    }
    g->playT++;
    if (--g->nextSpawn <= 0) {
        int diff = imin(g->playT / 45, 30);
        g->nextSpawn = imax(8, 34 - diff) + krndr(k, 8);
        int roll = krndr(k, 100);
        int kind = roll < 34 ? TK_PEP : roll < 58 ? TK_SHROOM : roll < 78 ? TK_OLIVE : roll < 94 ? TK_PEPPER : TK_CHILI;
        if (g->spawned % 17 == 16) kind = TK_SHIELD;
        int rx = krndr(k, SCR_W - 28), ry = krndr(k, 160); /* fixed draw order: argument evaluation order is unspecified in C */
        spawn_top(g, kind, 14 + rx, 420 + diff * 22 + ry);
        if (diff > 10 && krndr(k, 3) == 0) spawn_top(g, TK_PEP, 14 + krndr(k, SCR_W - 28), 520 + diff * 20);
    }
toppings:
    for (int n = 0; n < NTOP; n++) {
        Top *t = &g->top[n];
        if (!t->active) continue;
        t->x += t->vx;
        t->y += t->vy;
        t->spin++;
        if (t->x < 8 * 256 || t->x > (SCR_W - 8) * 256) t->vx = -t->vx;
        int tx = t->x >> 8, ty = t->y >> 8;
        if (ty >= FLOOR_Y + 10) {
            t->active = 0;
            spawn(k, PK_PUFF, t->x, FLOOR_Y * 256 + 6 * 256, 0, -100, 14, COL_COUNTER, 3 * 256);
            if (t->kind != TK_SHIELD) burst(k, t->x, (FLOOR_Y + 6) * 256, 4, 300, COL_PEPP, RGB(255, 236, 222), 12);
            continue;
        }
        if (k->state != ST_PLAY) continue;
        for (int i = 0; i < NP; i++) {
            Chef *c = &g->chef[i];
            if (!c->alive) continue;
            int cx = c->x >> 8, cy = c->y >> 8;
            /* chef box: 14 wide, 26 tall above the feet */
            int nx = iclamp(tx, cx - 7, cx + 7), ny = iclamp(ty, cy - 26, cy);
            int dx = tx - nx, dy = ty - ny;
            if (dx * dx + dy * dy <= t->r * t->r) {
                t->active = 0;
                if (t->kind == TK_SHIELD) {
                    c->shield = 360;
                    note(k, 84, 600, 20);
                    note(k, 91, 500, 20);
                    spawn(k, PK_RING, c->x, c->y - 12 * 256, 0, 700, 20, COL_CYAN, 3 * 256);
                } else {
                    hurt_chef(g, i);
                }
                break;
            }
        }
    }
    if (k->state == ST_PLAY) {
        int a = alive_count(g);
        if (g->solo) {
            if (a == 0) {
                g->lastSurvived = g->playT;
                end_round(g, -1);
            }
        } else if (a <= 1) {
            int w = -1;
            for (int i = 0; i < NP; i++) if (g->chef[i].alive) w = i;
            end_round(g, w);
        }
    }
}

/* ------------------------------ rendering ------------------------------ */

static void draw_kitchen(const Game *g, int ox, int oy) {
    for (int y = 0; y < SCR_H; y += 16)
        for (int x = 0; x < SCR_W; x += 16)
            rect(x, y, 16, 16, (((x / 16) + (y / 16)) & 1) ? COL_WALL_A : COL_WALL_B);
    for (int y = 0; y < FLOOR_Y; y++) rect_mix(0, y, SCR_W, 1, COL_NAVY, 14 - y / 16);
    /* hanging lamps */
    for (int i = 0; i < 4; i++) {
        int x = 40 + i * 80;
        rect(x + ox, 0, 2, 24 + oy, RGB(10, 8, 40));
        disc(x + 1 + ox, 28 + oy, 8, COL_COUNTER);
        rect(x - 7 + ox, 28 + oy, 17, 4, COL_COUNTER_DK);
        disc_mix(x + 1 + ox, 36 + oy, 12, COL_PINK, 6);
    }
    /* counter */
    rect(0, FLOOR_Y + 8 + oy, SCR_W, SCR_H, RGB(10, 8, 40));
    rect(0, FLOOR_Y + 6 + oy, SCR_W, 8, COL_COUNTER);
    rect(0, FLOOR_Y + 6 + oy, SCR_W, 2, RGB(255, 170, 214));
    for (int x = 0; x < SCR_W; x += 16)
        for (int y = FLOOR_Y + 14; y < SCR_H; y += 12) rect(x + ox, y + oy, 16, 12, ((x / 16 + (y - FLOOR_Y - 14) / 12) & 1) ? COL_COUNTER_DK : RGB(120, 36, 86));
    (void)g;
}

static void draw_topping(const Top *t, int ox, int oy) {
    int x = (t->x >> 8) + ox, y = (t->y >> 8) + oy;
    switch (t->kind) {
    case TK_PEP:
        disc(x, y, t->r, COL_PEPP);
        rect(x - 3, y - 2, 2, 2, RGB(255, 150, 160));
        rect(x + 2, y + 1, 2, 2, RGB(255, 150, 160));
        break;
    case TK_SHROOM:
        disc(x, y - 1, t->r - 1, COL_SHROOM);
        rect(x - 3, y + 2, 6, 6, RGB(206, 188, 176));
        rect(x - 4, y - 4, 3, 2, COL_WHITE);
        break;
    case TK_OLIVE:
        disc(x, y, t->r, COL_OLIVE);
        disc(x, y, 2, COL_NAVY);
        break;
    case TK_PEPPER: {
        int d = t->spin & 15;
        for (int s = -3; s <= 3; s++) disc(x + dcos(d) * s / 256 * 2, y + dsin(d) * s / 256 * 2, 3, COL_PEPPER);
        break;
    }
    case TK_CHILI:
        disc(x, y, t->r, RGB(255, 60, 150));
        disc(x - 2, y - 2, 4, RGB(255, 140, 200));
        rect(x - 1, y - t->r - 3, 3, 4, COL_PEPPER);
        break;
    default: /* shield bubble */
        disc_mix(x, y, t->r, COL_CYAN, 14);
        ring_mix(x, y, t->r, 2, COL_CYAN, 32);
        rect(x - 1, y - 4, 2, 6, COL_WHITE);
        rect(x - 3, y - 1, 6, 2, COL_WHITE);
        break;
    }
}

static void draw_chef(const Game *g, int i, int ox, int oy) {
    const Chef *c = &g->chef[i];
    if (!g->joined[i]) return;
    int x = (c->x >> 8) + ox, y = (c->y >> 8) + oy;
    if (!c->alive) {
        if (y > SCR_H + 20) return;
        rect(x - 6, y - 24, 12, 16, pal_dark[i]);
        disc(x, y - 30, 7, RGB(120, 100, 120));
        return;
    }
    if (c->inv > 0 && (c->inv / 3) & 1) return; /* blink while invulnerable */
    int air = c->y < FLOOR_Y * 256;
    int bob = air ? 0 : (tri(g->k.frame * (c->vx ? 3 : 1), 24) / 6);
    disc_mix(x, FLOOR_Y + 7 + oy, 9, COL_BLACK, 14);
    /* legs */
    rect(x - 5, y - 6 - (air ? 3 : 0), 4, 6, RGB(40, 36, 80));
    rect(x + 1, y - 6 - (air ? 3 : 0), 4, 6, RGB(40, 36, 80));
    /* apron body */
    rect(x - 7, y - 20 - bob, 14, 15, pal_base[i]);
    rect(x - 7, y - 20 - bob, 14, 3, pal_lite[i]);
    rect(x - 5, y - 12 - bob, 10, 7, COL_WHITE);
    /* head + hat */
    disc_shaded(x, y - 26 - bob, 6, RGB(255, 214, 186), RGB(255, 232, 214), RGB(214, 160, 130));
    rect(x - 6, y - 34 - bob, 12, 4, COL_WHITE);
    disc(x, y - 36 - bob, 6, COL_WHITE);
    rect(x + c->face * 2 - 1, y - 28 - bob, 2, 2, COL_BLACK);
    if (c->hurt > 0) rect(x - 2, y - 24 - bob, 5, 2, COL_BLACK);
    if (c->shield > 0 && (c->shield > 60 || (c->shield / 4) & 1)) {
        disc_mix(x, y - 18 - bob, 20, COL_CYAN, 10);
        ring_mix(x, y - 18 - bob, 20, 2, COL_CYAN, 28);
    }
}

static void draw_hud(const Game *g) {
    for (int i = 0; i < NP; i++) {
        if (!g->joined[i]) continue;
        const Chef *c = &g->chef[i];
        int x = 6 + i * 80;
        rect_mix(x, 4, 74, 22, COL_NAVY, 22);
        text(x + 3, 6, "P", 1, pal_lite[i]);
        char d[2] = {(char)('1' + i), 0};
        text(x + 9, 6, d, 1, pal_lite[i]);
        for (int h = 0; h < LIVES; h++) {
            int hx = x + 22 + h * 11;
            disc(hx, 10, 3, h < c->lives ? pal_base[i] : RGB(50, 40, 90));
            if (h < c->lives) disc(hx - 1, 9, 1, COL_WHITE);
        }
        if (!g->solo)
            for (int w = 0; w < WINS_NEEDED; w++) disc(x + 8 + w * 10, 20, 3, w < c->wins ? COL_WHITE : RGB(50, 40, 90));
    }
    if (g->solo && g->k.state == ST_PLAY) {
        char b[8] = "00";
        int s = g->playT / 60;
        b[0] = (char)('0' + (s / 10) % 10);
        b[1] = (char)('0' + s % 10);
        text_c(160, 30, b, 3, COL_WHITE, COL_BLACK);
    }
}

static void game_render(const Game *g) {
    const Kit *k = &g->k;
    int ox = k->shx, oy = k->shy;
    draw_kitchen(g, ox, oy);
    if (k->state == ST_TITLE) {
        int bob = tri(k->frame, 60) / 5;
        text_c(160, 18 + bob, "TOPPING", 5, COL_PINK, COL_BLACK);
        text_c(160, 58 + bob, "PANIC", 5, COL_CYAN, COL_BLACK);
        text_c(160, 104, "DODGE THE FALLING PIZZA TOPPINGS", 1, COL_WHITE, COL_BLACK);
        text_c(160, 116, "JUMP TWICE. GRAB BUBBLES. OUTLAST YOUR FRIENDS", 1, COL_WHITE, COL_BLACK);
        for (int i = 0; i < NP; i++) {
            int on = g->joined[i];
            int x = 40 + i * 62;
            if (!on) {
                disc_mix(x, FLOOR_Y - 14, 12, RGB(120, 100, 200), 8);
                text_c(x, FLOOR_Y - 18, "P", 1, RGB(160, 150, 210), COL_NAVY);
                char d[2] = {(char)('1' + i), 0};
                text(x + 3, FLOOR_Y - 18, d, 1, RGB(160, 150, 210));
            } else {
                /* lobby chefs bounce on the spot */
                int yy = FLOOR_Y, bb = tri(k->frame + i * 9, 24) / 6;
                rect(x - 5, yy - 6, 4, 6, RGB(40, 36, 80)); rect(x + 1, yy - 6, 4, 6, RGB(40, 36, 80));
                rect(x - 7, yy - 20 - bb, 14, 15, pal_base[i]); rect(x - 7, yy - 20 - bb, 14, 3, pal_lite[i]);
                rect(x - 5, yy - 12 - bb, 10, 7, COL_WHITE);
                disc_shaded(x, yy - 26 - bb, 6, RGB(255, 214, 186), RGB(255, 232, 214), RGB(214, 160, 130));
                rect(x - 6, yy - 34 - bb, 12, 4, COL_WHITE); disc(x, yy - 36 - bb, 6, COL_WHITE);
                rect(x + 1, yy - 28 - bb, 2, 2, COL_BLACK);
            }
        }
        if ((g->blink / 30) & 1) text_c(160, 138, joined_count(g) ? "START AGAIN TO PLAY" : "PRESS START TO JOIN", 1, COL_PINK, COL_BLACK);
        return;
    }
    for (int n = 0; n < NTOP; n++)
        if (g->top[n].active) draw_topping(&g->top[n], ox, oy);
    for (int i = 0; i < NP; i++) draw_chef(g, i, ox, oy);
    particles_draw(k, ox, oy);
    draw_hud(g);
    if (k->state == ST_COUNT) {
        char c[2] = {(char)('3' - k->timer / 60), 0};
        if (k->timer < 180) text_c(160, 90, c, 6, COL_WHITE, COL_BLACK);
    } else if (k->state == ST_ROUNDEND) {
        if (g->solo) text_c(160, 80, "OUCH!", 5, COL_PINK, COL_BLACK);
        else if (g->roundWinner >= 0) {
            char b[16] = "P1 TAKES IT!";
            b[1] = (char)('1' + g->roundWinner);
            text_c(160, 80, b, 3, pal_lite[g->roundWinner], COL_BLACK);
        } else text_c(160, 80, "NOBODY SURVIVED", 2, COL_WHITE, COL_BLACK);
    } else if (k->state == ST_WIN) {
        darken(2);
        particles_draw(k, 0, 0);
        panel(40, 56, 240, 100, g->matchWinner >= 0 ? pal_base[g->matchWinner] : COL_PINK, COL_NAVY);
        if (g->matchWinner >= 0) {
            char nm[16] = "PLAYER 1";
            nm[7] = (char)('1' + g->matchWinner);
            text_c(160, 66, "LAST CHEF STANDING", 2, COL_WHITE, COL_BLACK);
            text_c(160, 96, nm, 3, pal_lite[g->matchWinner], COL_BLACK);
        } else {
            char b[24] = "00 SECONDS";
            int s = g->lastSurvived / 60;
            b[0] = (char)('0' + (s / 10) % 10);
            b[1] = (char)('0' + s % 10);
            text_c(160, 66, "YOU SURVIVED", 2, COL_WHITE, COL_BLACK);
            text_c(160, 96, b, 3, COL_CYAN, COL_BLACK);
        }
        if (k->timer > 70 && (g->blink / 30) & 1) text_c(160, 132, "START TO PLAY AGAIN", 1, COL_PINK, COL_BLACK);
    }
}

static void game_audio(Game *g, int16_t *out) {
    int t = 0;
    switch (g->k.state) {
    case ST_TITLE: t = 150; break;
    case ST_COUNT: t = 90; break;
    case ST_PLAY: t = 230; break;
    case ST_ROUNDEND: t = 110; break;
    default: t = 230; break;
    }
    g->k.tense = g->k.state == ST_PLAY && g->playT > 1500;
    audio_frame(&g->k, &song, t, out);
}

#include "../kit/parlor_kit_glue.h"
