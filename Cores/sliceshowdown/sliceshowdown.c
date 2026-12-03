/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Slice Showdown - a 1-4 player reaction duel, written as a libretro core.
 * Copyright (C) Parlor contributors.
 *
 * ORIGINAL WORK: all code, art (drawn from rectangles and discs) and audio (synthesised)
 * are original to Parlor. No third-party assets. Part of the Parlor Arcade collection.
 *
 * Wait for the cutter to flash, then hit any button first. Hit early and you are locked out
 * for a moment. Decoy flashes (pink question marks) are traps. First to 3 slices wins.
 * Integer-only, deterministic, whole state in one padding-free struct for rollback netplay.
 */
#include "../kit/parlor_kit.h"

#define GAME_NAME "Slice Showdown"
#define GAME_MAGIC 0x53534857 /* 'SSHW' */
#define WINS_NEEDED 3
#define NP 4

enum { ST_TITLE = 0, ST_WAIT, ST_CUE, ST_RESULT, ST_WIN };

typedef struct {
    Kit k;
    int32_t joined[NP], prev[NP], score[NP], lock[NP], react[NP], flash[NP];
    int32_t round, waitLen, fakeAt, fakeLen, cpuReact, winner, lastMs, matchWinner, blink;
} Game;
typedef char game_has_no_padding[(sizeof(Game) % 4 == 0) ? 1 : -1];

static Game G;

#define COL_NAVY RGB(24, 16, 58)
#define COL_WHITE RGB(255, 255, 255)
#define COL_BLACK RGB(6, 4, 20)
#define COL_CYAN RGB(90, 230, 255)
#define COL_PINK RGB(255, 110, 200)
#define COL_CLOTH_A RGB(120, 28, 92)
#define COL_CLOTH_B RGB(86, 22, 78)
#define COL_CRUST RGB(214, 150, 108)
#define COL_CRUST_DK RGB(170, 108, 78)
#define COL_SAUCE RGB(224, 52, 64)
#define COL_CHEESE RGB(255, 236, 222)
#define COL_PEPP RGB(184, 28, 52)
#define COL_BASIL RGB(60, 190, 120)
static const uint16_t pal_base[NP] = {RGB(255, 84, 100), RGB(64, 156, 255), RGB(52, 214, 140), RGB(184, 112, 255)};
static const uint16_t pal_lite[NP] = {RGB(255, 156, 168), RGB(154, 208, 255), RGB(150, 246, 200), RGB(220, 176, 255)};

/* ---- music: a bouncy trattoria loop ---- */
static const uint8_t lead_notes[64] = {
    76, 0, 79, 0, 83, 0, 79, 0, 76, 0, 79, 83, 88, 0, 83, 0, /* Em */
    72, 0, 76, 0, 79, 0, 76, 0, 72, 0, 76, 79, 84, 0, 79, 0, /* C */
    71, 0, 74, 0, 79, 0, 74, 0, 71, 0, 74, 79, 83, 0, 79, 74, /* G */
    74, 0, 78, 0, 81, 0, 78, 0, 74, 78, 81, 86, 85, 0, 81, 0, /* D */
};
static const uint8_t bar_root[4] = {40, 36, 43, 38};
static const int8_t bass_pat[16] = {0, -1, -1, 0, -1, 12, -1, 0, 0, -1, -1, 0, -1, 7, -1, 12};
static const Song song = {lead_notes, bar_root, bass_pat};

static int joined_count(const Game *g) {
    int n = 0;
    for (int i = 0; i < NP; i++) n += g->joined[i] ? 1 : 0;
    return n;
}

static void new_round(Game *g) {
    g->round++;
    g->k.state = ST_WAIT;
    g->k.timer = 0;
    g->waitLen = 60 + krndr(&g->k, 170);
    g->fakeAt = (krndr(&g->k, 3) == 0 && g->waitLen > 110) ? 40 + krndr(&g->k, g->waitLen - 90) : -1;
    g->fakeLen = 18;
    g->cpuReact = 16 + krndr(&g->k, 18);
    g->winner = -1;
    for (int i = 0; i < NP; i++) {
        g->react[i] = -1;
        g->flash[i] = 0;
    }
}

static void game_init(Game *g) {
    kit_init(&g->k, GAME_MAGIC, 0x51C3D00Du);
    memset(((char *)g) + sizeof(Kit), 0, sizeof(Game) - sizeof(Kit));
    g->winner = -1;
    g->matchWinner = -1;
}

static void start_match(Game *g) {
    if (joined_count(g) == 1) {
        for (int i = 0; i < NP; i++)
            if (!g->joined[i]) {
                g->joined[i] = 2; /* CPU chef */
                break;
            }
    }
    for (int i = 0; i < NP; i++) {
        g->score[i] = 0;
        g->lock[i] = 0;
    }
    g->round = 0;
    g->matchWinner = -1;
    note(&g->k, 72, 500, 14);
    new_round(g);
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
    for (int i = 0; i < NP; i++) {
        if (g->lock[i] > 0) g->lock[i]--;
        if (g->flash[i] > 0) g->flash[i]--;
    }

    switch (k->state) {
    case ST_TITLE:
        for (int i = 0; i < NP; i++) {
            if (press[i] & M_SELECT) g->joined[i] = 0;
            else if (press[i] & M_START) {
                if (!g->joined[i] || g->joined[i] == 2) {
                    g->joined[i] = 1;
                    blip(k, 76 + i * 3, 4000000);
                } else {
                    start_match(g);
                    return;
                }
            } else if ((press[i] & M_ACT) && !g->joined[i]) {
                g->joined[i] = 1;
                blip(k, 76 + i * 3, 4000000);
            }
        }
        break;
    case ST_WAIT: {
        int fake = g->fakeAt >= 0 && k->timer >= g->fakeAt && k->timer < g->fakeAt + g->fakeLen;
        for (int i = 0; i < NP; i++) {
            if (g->joined[i] != 1 || !(press[i] & M_ACT) || g->lock[i] > 0) continue;
            g->lock[i] = 55; /* too early (or fell for the decoy) */
            g->flash[i] = 20;
            voice_start(k, 0, 8000000, -200000, 600, 18, 0x80000000u);
            shake(k, 2);
        }
        (void)fake;
        if (g->fakeAt >= 0 && k->timer == g->fakeAt) voice_start(k, 0, 30000000, 1500000, 300, 14, 0x20000000u);
        if (k->timer >= g->waitLen) {
            k->state = ST_CUE;
            k->timer = 0;
            zap(k);
            note(k, 91, 700, 20);
            shake(k, 4);
        }
        break;
    }
    case ST_CUE: {
        int best = -1;
        for (int i = 0; i < NP; i++) {
            if (g->joined[i] == 1 && (press[i] & M_ACT) && g->lock[i] == 0 && g->react[i] < 0) {
                g->react[i] = k->timer;
                if (best < 0) best = i;
            }
        }
        for (int i = 0; i < NP; i++)
            if (g->joined[i] == 2 && g->react[i] < 0 && k->timer >= g->cpuReact) {
                g->react[i] = k->timer;
                if (best < 0) best = i;
            }
        if (best >= 0) {
            g->winner = best;
            g->score[best]++;
            g->lastMs = g->react[best] * 1000 / 60;
            g->flash[best] = 40;
            k->state = ST_RESULT;
            k->timer = 0;
            thud(k, 12);
            jingle_start(k, 1);
            shake(k, 6);
            {
                int x = (160 + (best * 2 - 3) * 40) * 256;
                burst(k, x, 104 * 256, 28, 900, pal_base[best], pal_lite[best], 40);
                spawn(k, PK_RING, 160 * 256, 104 * 256, 0, 700, 24, COL_WHITE, 3 * 256);
            }
        } else if (k->timer > 150) {
            k->state = ST_RESULT; /* nobody reacted */
            k->timer = 0;
            g->winner = -1;
        }
        break;
    }
    case ST_RESULT:
        if (k->timer > 110) {
            int w = -1;
            for (int i = 0; i < NP; i++)
                if (g->score[i] >= WINS_NEEDED) w = i;
            if (w >= 0) {
                g->matchWinner = w;
                k->state = ST_WIN;
                k->timer = 0;
                jingle_start(k, 2);
                confetti(k, 70, pal_base[w], pal_lite[w], COL_WHITE);
            } else {
                new_round(g);
            }
        }
        break;
    default: /* ST_WIN */
        if (k->timer % 20 == 0 && k->timer < 200) confetti(k, 6, pal_base[g->matchWinner], COL_PINK, COL_CYAN);
        if (k->timer > 60)
            for (int i = 0; i < NP; i++)
                if (press[i] & M_START) {
                    int j[NP];
                    for (int q = 0; q < NP; q++) j[q] = g->joined[q] == 2 ? 0 : g->joined[q];
                    uint32_t rng = k->rng;
                    game_init(g);
                    g->k.rng = rng;
                    for (int q = 0; q < NP; q++) g->joined[q] = j[q];
                    return;
                }
        break;
    }
}

/* ------------------------------ rendering ------------------------------ */

static void draw_cloth(void) {
    for (int y = 0; y < SCR_H; y += 20)
        for (int x = 0; x < SCR_W; x += 20)
            rect(x, y, 20, 20, (((x / 20) + (y / 20)) & 1) ? COL_CLOTH_A : COL_CLOTH_B);
    for (int y = 0; y < SCR_H; y++) {
        int t = (y * 14) / SCR_H;
        rect_mix(0, y, SCR_W, 1, COL_NAVY, 10 + t);
    }
}

static void draw_pizza(int cx, int cy, int r, int slices_gone, int glow) {
    disc(cx + 3, cy + 5, r, COL_BLACK);
    disc(cx, cy, r, COL_CRUST_DK);
    disc(cx, cy, r - 2, COL_CRUST);
    disc(cx, cy, r - 7, COL_SAUCE);
    disc(cx, cy, r - 10, COL_CHEESE);
    static const int8_t pep[7][2] = {{-18, -12}, {14, -20}, {26, 4}, {-4, 6}, {-28, 14}, {8, 26}, {-14, 28}};
    for (int i = 0; i < 7; i++) {
        int px = cx + pep[i][0] * r / 52, py = cy + pep[i][1] * r / 52;
        disc(px, py, 6 * r / 52 + 2, COL_PEPP);
        disc(px - 1, py - 1, 2, COL_SAUCE);
    }
    static const int8_t bas[4][2] = {{-8, -28}, {24, -8}, {-24, -2}, {2, 16}};
    for (int i = 0; i < 4; i++) rect(cx + bas[i][0] * r / 52, cy + bas[i][1] * r / 52, 5, 3, COL_BASIL);
    (void)slices_gone;
    if (glow) ring_mix(cx, cy, r + 3, 3, COL_WHITE, glow);
}

static void draw_cutter(int cx, int cy, int r, int spin) {
    disc(cx, cy, r, COL_BLACK);
    disc(cx, cy, r - 2, RGB(200, 214, 232));
    disc(cx, cy, r - 5, RGB(240, 246, 255));
    for (int s = 0; s < 8; s++) {
        int d = (s * 2 + spin) & 15;
        for (int t = 3; t < r - 4; t++) putpx(cx + dcos(d) * t / 256, cy + dsin(d) * t / 256, RGB(140, 160, 190));
    }
    disc(cx, cy, 4, COL_PINK);
    disc(cx, cy, 2, COL_BLACK);
}

static void draw_cards(const Game *g) {
    for (int i = 0; i < NP; i++) {
        int x = 6 + i * 78, y = 168, w = 70, h = 66;
        int on = g->joined[i] != 0;
        uint16_t bd = on ? pal_base[i] : RGB(70, 60, 110);
        panel(x, y, w, h, bd, COL_NAVY);
        if (g->flash[i] > 0 && g->k.state == ST_RESULT && g->winner == i) rect_mix(x + 2, y + 2, w - 4, h - 4, pal_lite[i], 14);
        if (g->flash[i] > 0 && g->k.state == ST_WAIT) rect_mix(x + 2, y + 2, w - 4, h - 4, COL_SAUCE, 18);
        if (!on) {
            text_c(x + w / 2, y + 22, "PRESS", 1, RGB(160, 150, 210), COL_NAVY);
            text_c(x + w / 2, y + 34, "START", 1, RGB(160, 150, 210), COL_NAVY);
            continue;
        }
        char nm[8] = "P1";
        nm[1] = (char)('1' + i);
        if (g->joined[i] == 2) { nm[0] = 'C'; nm[1] = 'P'; nm[2] = 'U'; nm[3] = 0; }
        text(x + 6, y + 6, nm, 1, pal_lite[i]);
        /* chef: hat, face, apron */
        int cx = x + w - 20, cy = y + 24;
        disc(cx, cy - 10, 7, COL_WHITE);
        rect(cx - 7, cy - 6, 14, 5, COL_WHITE);
        disc_shaded(cx, cy, 8, RGB(255, 214, 186), RGB(255, 232, 214), RGB(214, 160, 130));
        rect(cx - 3, cy - 2, 2, 2, COL_BLACK);
        rect(cx + 2, cy - 2, 2, 2, COL_BLACK);
        if (g->lock[i] > 0) rect(cx - 3, cy + 3, 7, 2, COL_BLACK);
        else rect(cx - 2, cy + 3, 5, 1, COL_BLACK);
        rect(cx - 9, cy + 9, 18, 12, pal_base[i]);
        rect(cx - 9, cy + 9, 18, 3, pal_lite[i]);
        /* score pips */
        for (int s = 0; s < WINS_NEEDED; s++) {
            int px = x + 8 + s * 14;
            disc(px, y + 42, 5, s < g->score[i] ? COL_CHEESE : RGB(50, 40, 90));
            if (s < g->score[i]) disc(px, y + 42, 2, COL_PEPP);
        }
        if (g->lock[i] > 0 && g->k.state != ST_TITLE) text(x + 6, y + 54, "EARLY!", 1, COL_SAUCE);
        else if (g->react[i] >= 0 && g->k.state >= ST_RESULT) {
            char buf[12];
            int ms = g->react[i] * 1000 / 60;
            buf[0] = (char)('0' + (ms / 100) % 10);
            buf[1] = (char)('0' + (ms / 10) % 10);
            buf[2] = (char)('0' + ms % 10);
            buf[3] = ' ';
            buf[4] = 'M';
            buf[5] = 'S';
            buf[6] = 0;
            text(x + 6, y + 54, buf, 1, COL_WHITE);
        }
    }
}

static void game_render(const Game *g) {
    const Kit *k = &g->k;
    draw_cloth();
    int ox = k->shx, oy = k->shy;
    if (k->state == ST_TITLE) {
        draw_pizza(160 + ox, 112 + oy, 52, 0, 0);
        int bob = tri(k->frame, 60) / 5;
        text_c(160, 14 + bob, "SLICE", 5, COL_PINK, COL_BLACK);
        text_c(160, 52 + bob, "SHOWDOWN", 4, COL_CYAN, COL_BLACK);
        text_c(160, 154, "FASTEST HAND TAKES THE SLICE", 1, COL_WHITE, COL_BLACK);
        draw_cards(g);
        int n = joined_count(g);
        if ((g->blink / 30) & 1) text_c(160, 142, n >= 1 ? "START AGAIN TO BEGIN" : "PRESS START TO JOIN", 1, COL_PINK, COL_BLACK);
        return;
    }
    int glow = k->state == ST_CUE ? 18 : 0;
    draw_pizza(160 + ox, 98 + oy, 56, 0, glow);
    char head[24];
    if (k->state == ST_WAIT) {
        int fake = g->fakeAt >= 0 && k->timer >= g->fakeAt && k->timer < g->fakeAt + g->fakeLen;
        text_c(160, 8, "WAIT FOR THE CUTTER", 2, COL_WHITE, COL_BLACK);
        if (fake) {
            disc(160, 98, 26, COL_PINK);
            disc(160, 98, 22, COL_NAVY);
            text_c(160, 88, "?", 3, COL_PINK, COL_NAVY);
            text_c(160, 144, "DECOY!", 1, COL_PINK, COL_BLACK);
        }
    } else if (k->state == ST_CUE) {
        rect_mix(0, 0, SCR_W, SCR_H, COL_WHITE, 5 - (k->timer > 4 ? 4 : k->timer));
        draw_cutter(160 + ox, 98 + oy, 40, k->timer / 2);
        text_c(160, 6 + oy, "SLICE!", 4, COL_PINK, COL_BLACK);
    } else if (k->state == ST_RESULT) {
        if (g->winner >= 0) {
            memcpy(head, "P1 SLICES FIRST!", 17);
            head[1] = (char)('1' + g->winner);
            if (g->joined[g->winner] == 2) memcpy(head, "CPU SLICES FIRST", 17);
            text_c(160, 8, head, 2, pal_lite[g->winner], COL_BLACK);
            char ms[16] = "000 MS";
            ms[0] = (char)('0' + (g->lastMs / 100) % 10);
            ms[1] = (char)('0' + (g->lastMs / 10) % 10);
            ms[2] = (char)('0' + g->lastMs % 10);
            text_c(160, 146, ms, 2, COL_WHITE, COL_BLACK);
        } else {
            text_c(160, 8, "TOO SLOW! NO SLICE", 2, COL_WHITE, COL_BLACK);
        }
    }
    particles_draw(k, 0, 0);
    draw_cards(g);
    if (k->state == ST_WIN) {
        darken(2);
        particles_draw(k, 0, 0);
        int w = g->matchWinner;
        panel(40, 56, 240, 96, pal_base[w], COL_NAVY);
        text_c(160, 66, "PIZZA MASTER", 3, COL_WHITE, COL_BLACK);
        char nm[16] = "PLAYER 1";
        nm[7] = (char)('1' + w);
        if (g->joined[w] == 2) memcpy(nm, "THE CPU  ", 10);
        text_c(160, 100, nm, 3, pal_lite[w], COL_BLACK);
        if (k->timer > 60 && (g->blink / 30) & 1) text_c(160, 134, "START TO PLAY AGAIN", 1, COL_PINK, COL_BLACK);
    }
}

static void game_audio(Game *g, int16_t *out) {
    int t = 0;
    switch (g->k.state) {
    case ST_TITLE: t = 150; break;
    case ST_WAIT: t = 70; break;
    case ST_CUE: t = 0; break;
    case ST_RESULT: t = 170; break;
    default: t = 230; break;
    }
    g->k.tense = g->k.state == ST_WAIT;
    audio_frame(&g->k, &song, t, out);
}

#include "../kit/parlor_kit_glue.h"
