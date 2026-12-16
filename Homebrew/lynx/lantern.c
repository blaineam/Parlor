/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * LANTERN DRIFT - an original Atari Lynx game for Parlor.
 * All code, colours, shapes and sounds are original work by the Parlor project,
 * licensed AGPL-3.0-or-later. No third-party art or characters.
 *
 * You carry a lantern down a cavern that scrolls past. The flame burns fuel all the time.
 * Glowing motes refill it (chain several quickly for bonus points); shadow wisps drift in,
 * hunt you and burn a big chunk of fuel when they touch you; scraping the rock costs fuel too.
 * A sends out a light burst that banishes wisps and pulls motes in (it costs fuel).
 * B (or the console Pause key) pauses. When the fuel is gone the flame dies: game over, A plays
 * again. Distance, motes and wisps all score. The deeper you go the faster it scrolls, the narrower
 * the cavern gets, the quicker the fuel drains and the more wisps hunt you (levels L1 to L9).
 *
 * Determinism: all randomness is one 16-bit xorshift generator reseeded to a constant at the
 * start of every run (mixed with the run counter) and advanced only by game events. Nothing
 * reads uninitialised memory or a clock; every timer counts loop frames.
 * Controls: D-pad move, A burst / start / restart, B pause (game over: back to title).
 *
 * Drawing notes (measured in Handy): a tgi_* call costs about a millisecond, so each picture is a
 * chain of Suzy sprites drawn by one tgi_sprite(); text uses its own 3x5 font; sprite pen 0 is
 * transparent, so the background colour is palette entry 7. The sprite bitmaps and the font below
 * were generated once from small ASCII drawings and are kept here as plain C arrays.
 */
#include <6502.h>
#include <lynx.h>
#include <tgi.h>
#include <joystick.h>
#include <_mikey.h>
#include <_suzy.h>
#include <string.h>

/* Pen 0 of a sprite is transparent in Suzy, so the background is palette entry 7, not 0. */
#define BG 7
#define NM 5            /* mote slots */
#define NW 4            /* wisp slots */
#define NS 23           /* cave strips, 8 px wide */
#define TOPY 12         /* playfield rows 12..91 between the two HUD bands */
#define BOTY 91
#define FUELMAX 255

#define ST_TITLE 0
#define ST_PLAY 1
#define ST_OVER 2
#define ST_PAUSE 3

static unsigned char state;
static unsigned frame;
static unsigned short rng;
static unsigned char runs;

/* cave */
static unsigned char ceilh[NS], floorh[NS];
static unsigned char cc, cf, gc, gf;
static unsigned sub16;               /* sub-strip scroll, 1/16 px, 0..127 */
static unsigned dist8;               /* strips scrolled */
static unsigned char lvl, speed;

/* player */
static int px, py;
static unsigned char fuel, hurt, burst, cd, chain, chaint, drain, gotimer, pj, pausedsw;
static unsigned score, hi;

/* things */
static int mx16[NM];
static unsigned char my[NM], mph[NM], mon[NM];
static int wx16[NW];
static unsigned char wy[NW], wph[NW], won[NW], wvx[NW];
static unsigned char tm, tw;

/* sound */
static unsigned char sfxt, sfxr, sfxp;
static signed char sfxs;
static unsigned char mcount, mstep;

static const signed char bobtab[16] = {0, 1, 2, 3, 3, 3, 2, 1, 0, -1, -2, -3, -3, -3, -2, -1};

/* Cool colours only: no yellow, gold or amber anywhere. */
static const unsigned char pal_rgb[16][3] = {
    {0, 0, 3},   {15, 15, 15}, {15, 4, 10}, {6, 0, 10},  {8, 4, 15},  {3, 5, 15},
    {3, 13, 15}, {0, 0, 3},   {4, 4, 10},  {9, 15, 10}, {0, 0, 7},   {11, 9, 15},
    {3, 3, 8},   {14, 3, 6},   {8, 13, 15}, {6, 6, 11}};

/* melody: 64 sixteenth steps of an A-minor loop (Mikey reload values, 0 = rest) */
static const unsigned char melody[64] = {
    70, 0, 59, 0, 47, 0, 59, 70,   70, 0, 59, 0, 44, 0, 59, 70,
    59, 0, 47, 0, 39, 0, 47, 59,   79, 0, 63, 0, 53, 0, 63, 79,
    47, 0, 47, 59, 0, 70, 0, 59,   44, 0, 44, 0, 59, 0, 70, 0,
    39, 0, 47, 0, 59, 0, 47, 0,    53, 63, 0, 53, 0, 79, 0, 0};
static const unsigned char bassn[8] = {141, 141, 178, 178, 238, 238, 158, 158};

static unsigned next(void)
{
    rng ^= (unsigned short)(rng << 7);
    rng ^= (unsigned short)(rng >> 9);
    rng ^= (unsigned short)(rng << 8);
    return rng;
}

static void set_palette(void)
{
    unsigned char i;
    for (i = 0; i < 16; ++i) {
        MIKEY.palette[i] = pal_rgb[i][1];
        MIKEY.palette[16 + i] = (unsigned char)(pal_rgb[i][2] << 4 | pal_rgb[i][0]);
    }
}

/* ---- sound -------------------------------------------------------------------------- */

static void chan_init(void)
{
    MIKEY.channel_a.volume = 0; MIKEY.channel_a.feedback = 0x01; MIKEY.channel_a.dac = 0;
    MIKEY.channel_a.shiftlo = 0; MIKEY.channel_a.reload = 100; MIKEY.channel_a.control = 0x1C;
    MIKEY.channel_b.volume = 0; MIKEY.channel_b.feedback = 0x01; MIKEY.channel_b.dac = 0;
    MIKEY.channel_b.shiftlo = 0; MIKEY.channel_b.reload = 100; MIKEY.channel_b.control = 0x1C;
    MIKEY.channel_c.volume = 0; MIKEY.channel_c.feedback = 0x01; MIKEY.channel_c.dac = 0;
    MIKEY.channel_c.shiftlo = 0; MIKEY.channel_c.reload = 100; MIKEY.channel_c.control = 0x1C;
}

/* Effect on channel A: start reload, per-frame slide, frames, priority. */
static void sfx(unsigned char reload, signed char slide, unsigned char frames, unsigned char pri)
{
    if (sfxt && pri < sfxp)
        return;
    sfxr = reload;
    sfxs = slide;
    sfxt = frames;
    sfxp = pri;
    MIKEY.channel_a.reload = reload;
    MIKEY.channel_a.volume = (unsigned char)(pri >= 3 ? 120 : 100);
}

static void sfx_tick(void)
{
    if (sfxt) {
        sfxr = (unsigned char)(sfxr + sfxs);
        MIKEY.channel_a.reload = sfxr;
        if (--sfxt == 0) {
            MIKEY.channel_a.volume = 0;
            sfxp = 0;
        }
    }
}

static void music_off(void)
{
    MIKEY.channel_b.volume = 0;
    MIKEY.channel_c.volume = 0;
}

static void music_tick(void)
{
    unsigned char len, n;
    len = (unsigned char)(state == ST_PLAY ? 4 - (lvl >> 2) : 4);
    if (++mcount < len)
        return;
    mcount = 0;
    mstep = (unsigned char)((mstep + 1) & 63);
    n = melody[mstep];
    if (n) {
        MIKEY.channel_b.reload = n;
        MIKEY.channel_b.volume = 50;
    } else {
        MIKEY.channel_b.volume = 0;
    }
    if (!(mstep & 3)) {
        MIKEY.channel_c.reload = bassn[mstep >> 3];
        MIKEY.channel_c.volume = 42;
    } else if ((mstep & 3) == 3) {
        MIKEY.channel_c.volume = 0;
    }
}

/* ---- cave --------------------------------------------------------------------------- */

static void gen_strip(void)
{
    unsigned char i, lim, maxs;
    lim = (unsigned char)(8 + lvl * 2);
    if (cc + 2 <= gc) cc += 2;
    else if (cc >= gc + 2) cc -= 2;
    else { cc = gc; gc = (unsigned char)(1 + next() % lim); }
    if (cf + 2 <= gf) cf += 2;
    else if (cf >= gf + 2) cf -= 2;
    else { cf = gf; gf = (unsigned char)(1 + next() % lim); }
    maxs = (unsigned char)(30 + lvl * 2);
    while ((unsigned)cc + cf > maxs) {
        if (cc > cf) --cc; else --cf;
    }
    for (i = 0; i < NS - 1; ++i) {
        ceilh[i] = ceilh[i + 1];
        floorh[i] = floorh[i + 1];
    }
    ceilh[NS - 1] = cc;
    floorh[NS - 1] = cf;
}

/* The two rock walls are kept as ready-made 2-bit sprites (25 rows, 21 strips of 8 px) so each is
   one Suzy sprite. When the cave scrolls one strip the rows are shifted left and the new strip is
   written at the right edge. Pens: 1 rock, 2 lit edge, 3 second rock shade. */
#define CROWS 25
#define CSTRIDE 43
#define CCOLS 21
static unsigned char cavec[CROWS * CSTRIDE + 1];
static unsigned char cavef[CROWS * CSTRIDE + 1];
static unsigned char trc;           /* ceiling row whose header is zeroed this frame, 255 = none */

static void put_col(unsigned char k, unsigned char ch, unsigned char fh, unsigned char alt)
{
    unsigned char r, v, body, off, fr;
    unsigned char *pc, *pf;
    body = alt ? 0xFF : 0x55;
    off = (unsigned char)(1 + 2 * k);
    pc = cavec + off;
    pf = cavef + off;
    for (r = 0; r < CROWS; ++r) {
        v = (unsigned char)(r + 1 < ch ? body : (r + 1 == ch ? 0xAA : 0));
        pc[0] = v;
        pc[1] = v;
        pc += CSTRIDE;
        fr = (unsigned char)(CROWS - 1 - r);
        v = (unsigned char)(fr + 1 < fh ? body : (fr + 1 == fh ? 0xAA : 0));
        pf[0] = v;
        pf[1] = v;
        pf += CSTRIDE;
    }
}

static void cave_fill(void)
{
    unsigned char r, k;
    for (r = 0; r < CROWS; ++r) {
        cavec[r * CSTRIDE] = CSTRIDE;
        cavef[r * CSTRIDE] = CSTRIDE;
    }
    cavec[CROWS * CSTRIDE] = 0;
    cavef[CROWS * CSTRIDE] = 0;
    for (k = 0; k < CCOLS; ++k)
        put_col(k, ceilh[k], floorh[k], (unsigned char)((dist8 + k) & 1));
    trc = 255;
}

static void cave_shift(void)
{
    unsigned char r;
    unsigned char *p;
    p = cavec;
    for (r = 0; r < CROWS; ++r, p += CSTRIDE)
        memmove(p + 1, p + 3, 2 * (CCOLS - 1));
    p = cavef;
    for (r = 0; r < CROWS; ++r, p += CSTRIDE)
        memmove(p + 1, p + 3, 2 * (CCOLS - 1));
    put_col(CCOLS - 1, ceilh[CCOLS - 1], floorh[CCOLS - 1], (unsigned char)((dist8 + CCOLS - 1) & 1));
}

/* Scrolls the cave by `spd` sixteenths of a pixel; returns nothing, bumps dist8. */
static void scroll_cave(unsigned char spd)
{
    sub16 += spd;
    while (sub16 >= 128u) {
        sub16 -= 128u;
        gen_strip();
        ++dist8;
        cave_shift();
        if (state == ST_PLAY && !(dist8 & 1)) {
            if (score < 65000u) ++score;
        }
        lvl = (unsigned char)(dist8 >> 5);
        if (lvl > 8) lvl = 8;
    }
}

/* Rock thickness at screen x (top and bottom). */
static void span_at(int x, unsigned char *top, unsigned char *bot)
{
    unsigned char s;
    if (x < 0) x = 0;
    if (x > 176) x = 176;
    s = (unsigned char)((x + (int)(sub16 >> 4)) >> 3);
    *top = ceilh[s];
    *bot = floorh[s];
}

static void cave_reset(void)
{
    unsigned char i;
    for (i = 0; i < NS; ++i) {
        ceilh[i] = 4;
        floorh[i] = 4;
    }
    cc = 4; cf = 4; gc = 7; gf = 6;
    sub16 = 0; dist8 = 0; lvl = 0;
    cave_fill();
}

/* ---- game flow ---------------------------------------------------------------------- */

static void start_game(void)
{
    unsigned char i;
    state = ST_PLAY;
    rng = (unsigned short)(0x2D5Bu ^ ((unsigned)runs * 0x1357u));
    if (!rng) rng = 0x2D5Bu;
    cave_reset();
    px = 40; py = 52;
    fuel = 200; hurt = 0; burst = 0; cd = 0; chain = 0; chaint = 0; drain = 0;
    score = 0; frame = 0; gotimer = 0;
    for (i = 0; i < NM; ++i) mon[i] = 0;
    for (i = 0; i < NW; ++i) won[i] = 0;
    tm = 0; tw = 140;
    mstep = 63; mcount = 20;
    speed = 20;
    sfx(30, 2, 10, 2);
}

static void end_game(void)
{
    state = ST_OVER;
    gotimer = 0;
    if (score > hi) hi = score;
    ++runs;
    music_off();
    sfxt = 0; sfxp = 0;
    sfx(70, 3, 48, 3);
}

static void spawn_mote(void)
{
    unsigned char i, t, b, c, f;
    int y;
    for (i = 0; i < NM && mon[i]; ++i) ;
    if (i == NM) return;
    span_at(168, &c, &f);
    t = (unsigned char)(TOPY + c + 7);
    b = (unsigned char)(BOTY - f - 7);
    y = t + (int)(next() % (unsigned)(b - t));
    mon[i] = 1;
    mx16[i] = 168 * 16;
    my[i] = (unsigned char)y;
    mph[i] = (unsigned char)(next() & 15);
}

static void spawn_wisp(void)
{
    unsigned char i, t, b, c, f;
    for (i = 0; i < NW && won[i]; ++i) ;
    if (i == NW) return;
    span_at(168, &c, &f);
    t = (unsigned char)(TOPY + c + 6);
    b = (unsigned char)(BOTY - f - 6);
    won[i] = 1;
    wx16[i] = 170 * 16;
    wy[i] = (unsigned char)(t + next() % (unsigned)(b - t));
    wph[i] = (unsigned char)(next() & 15);
    wvx[i] = (unsigned char)(5 + lvl + (next() & 3));
}

static unsigned char approx(int dx, int dy)
{
    if (dx < 0) dx = -dx;
    if (dy < 0) dy = -dy;
    if (dx > 120) dx = 120;
    if (dy > 120) dy = 120;
    return (unsigned char)(dx > dy ? dx + (dy >> 1) : dy + (dx >> 1));
}

static void addscore(unsigned n)
{
    if (score > 65000u - n) score = 65000u;
    else score += n;
}

static void update_play(unsigned char j, unsigned char edgeA)
{
    unsigned char i, t, b, c1, f1, c2, f2, spd, r, dr, hom, nwmax, nact;
    int dx, dy, ex, ey, wyv;

    if (j & JOY_LEFT_MASK && px > 10)   px -= 3;
    if (j & JOY_RIGHT_MASK && px < 148) px += 3;
    if (j & JOY_UP_MASK)                py -= 3;
    if (j & JOY_DOWN_MASK)              py += 3;

    speed = (unsigned char)(20 + lvl * 3);
    spd = speed;
    scroll_cave(spd);

    /* keep the lantern in the cavern; scraping rock burns fuel */
    span_at(px - 5, &c1, &f1);
    span_at(px + 5, &c2, &f2);
    if (c2 > c1) c1 = c2;
    if (f2 > f1) f1 = f2;
    t = (unsigned char)(TOPY + c1 + 7);
    b = (unsigned char)(BOTY - f1 - 6);
    if (py < (int)t || py > (int)b) {
        if (py < (int)t) py = t; else py = b;
        if (!(frame & 1) && fuel) --fuel;
        sfx(215, 0, 3, 1);
    }

    /* burst */
    if (edgeA && !burst && !cd && fuel >= 12) {
        burst = 14;
        cd = 34;
        fuel -= 10;
        sfx(90, 4, 14, 2);
    }
    if (cd) --cd;
    r = 0;
    if (burst) {
        r = (unsigned char)(8 + (14 - burst) * 2);
        --burst;
    }

    /* things appear */
    if (tm) --tm;
    else {
        spawn_mote();
        tm = (unsigned char)(40 + next() % 56 - lvl * 2);
    }
    nwmax = (unsigned char)(1 + (lvl >> 1));
    if (nwmax > NW) nwmax = NW;
    nact = 0;
    for (i = 0; i < NW; ++i) nact += won[i];
    if (tw) --tw;
    else {
        if (nact < nwmax) spawn_wisp();
        tw = (unsigned char)(70 + next() % 60 - lvl * 7);
    }

    /* motes: world-locked, bobbing; the burst pulls them in */
    for (i = 0; i < NM; ++i) {
        if (!mon[i]) continue;
        mx16[i] -= spd;
        ex = mx16[i] >> 4;
        ey = (int)my[i] + bobtab[((frame >> 1) + mph[i]) & 15];
        if (r && approx(ex - px, ey - py) < 46) {
            if (ex > px) mx16[i] -= 48; else mx16[i] += 48;
            if (ey > py) --my[i]; else if (ey < py) ++my[i];
        }
        if (ex < -8) { mon[i] = 0; chain = 0; continue; }
        dx = ex - px;
        dy = ey - py;
        if (dx < 0) dx = -dx;
        if (dy < 0) dy = -dy;
        if (dx < 8 && dy < 9) {
            mon[i] = 0;
            fuel = (unsigned char)(fuel > FUELMAX - 28 ? FUELMAX : fuel + 28);
            if (chain < 5) ++chain;
            chaint = 110;
            addscore(10u * chain);
            sfx((unsigned char)(60 - chain * 5), -1, 7, 2);
        }
    }
    if (chaint) { if (--chaint == 0) chain = 0; }

    /* wisps: drift in, hunt, can be banished */
    hom = (unsigned char)(7 - (lvl >> 1));
    for (i = 0; i < NW; ++i) {
        if (!won[i]) continue;
        wx16[i] -= (int)spd + wvx[i];
        ex = wx16[i] >> 4;
        if (ex < -10) { won[i] = 0; continue; }
        if (!((frame + wph[i]) % hom)) {
            if ((int)wy[i] < py) ++wy[i]; else if ((int)wy[i] > py) --wy[i];
        }
        span_at(ex, &c1, &f1);
        t = (unsigned char)(TOPY + c1 + 6);
        b = (unsigned char)(BOTY - f1 - 6);
        if (wy[i] < t) wy[i] = t;
        if (wy[i] > b) wy[i] = b;
        wyv = wy[i];
        if (r && approx(ex - px, wyv - py) < (unsigned char)(r + 6)) {
            won[i] = 0;
            addscore(25);
            sfx(30, 2, 9, 2);
            continue;
        }
        if (!hurt) {
            dx = ex - px;
            dy = wyv - py;
            if (dx < 0) dx = -dx;
            if (dy < 0) dy = -dy;
            if (dx < 8 && dy < 9) {
                won[i] = 0;
                hurt = 50;
                chain = 0;
                fuel = (unsigned char)(fuel > 45 ? fuel - 45 : 0);
                sfx(190, -2, 16, 3);
            }
        }
    }
    if (hurt) --hurt;

    /* the flame burns */
    dr = (unsigned char)(7 - ((lvl + 1) >> 1));
    if (++drain >= dr) {
        drain = 0;
        if (fuel) --fuel;
    }
    if (fuel == 0)
        end_game();
    else if (fuel < 36 && !(frame & 31))
        sfx(36, 0, 2, 1);
}

/* ---- drawing ------------------------------------------------------------------------ */

/* sprite data: literal lines (offset byte, then pixels), 2 bits per pixel unless noted; the ring is 1 bit */
static const unsigned char spr_mote[22] = {
    0x03, 0x01, 0x00, 0x03, 0x05, 0x40, 0x03, 0x16, 0x50, 0x03, 0x5A, 0x94, 0x03, 0x16, 0x50, 0x03,
    0x05, 0x40, 0x03, 0x01, 0x00, 0x00
};
static const unsigned char spr_wisp0[33] = {
    0x04, 0x01, 0x54, 0x00, 0x04, 0x05, 0x55, 0x00, 0x04, 0x15, 0x55, 0x40, 0x04, 0x17, 0x5D, 0x40,
    0x04, 0x15, 0x55, 0x40, 0x04, 0x15, 0x55, 0x40, 0x04, 0x19, 0xA6, 0x40, 0x04, 0x10, 0x41, 0x00,
    0x00
};
static const unsigned char spr_wisp1[33] = {
    0x04, 0x01, 0x54, 0x00, 0x04, 0x05, 0x55, 0x00, 0x04, 0x15, 0x55, 0x40, 0x04, 0x17, 0x5D, 0x40,
    0x04, 0x15, 0x55, 0x40, 0x04, 0x15, 0x55, 0x40, 0x04, 0x26, 0x59, 0x80, 0x04, 0x04, 0x10, 0x40,
    0x00
};
static const unsigned char spr_lantern0[40] = {
    0x03, 0x01, 0x40, 0x03, 0x04, 0x10, 0x03, 0x15, 0x54, 0x03, 0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03,
    0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03, 0x1A,
    0xA4, 0x03, 0x15, 0x54, 0x03, 0x05, 0x50, 0x00
};
static const unsigned char spr_lantern1[40] = {
    0x03, 0x01, 0x40, 0x03, 0x04, 0x10, 0x03, 0x15, 0x54, 0x03, 0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03,
    0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03, 0x1B,
    0xE4, 0x03, 0x15, 0x54, 0x03, 0x05, 0x50, 0x00
};
static const unsigned char spr_lantern2[40] = {
    0x03, 0x01, 0x40, 0x03, 0x04, 0x10, 0x03, 0x15, 0x54, 0x03, 0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03,
    0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03, 0x1B, 0xE4, 0x03, 0x1B, 0xE4, 0x03, 0x1B,
    0xE4, 0x03, 0x15, 0x54, 0x03, 0x05, 0x50, 0x00
};
static const unsigned char spr_lantern3[40] = {
    0x03, 0x01, 0x40, 0x03, 0x04, 0x10, 0x03, 0x15, 0x54, 0x03, 0x1A, 0xA4, 0x03, 0x1A, 0xA4, 0x03,
    0x1A, 0xA4, 0x03, 0x1B, 0xE4, 0x03, 0x1B, 0xE4, 0x03, 0x1B, 0xE4, 0x03, 0x1B, 0xE4, 0x03, 0x1B,
    0xE4, 0x03, 0x15, 0x54, 0x03, 0x05, 0x50, 0x00
};
static const unsigned char spr_ring[161] = {
    0x05, 0x00, 0x00, 0x00, 0x00, 0x05, 0x00, 0x1F, 0xF8, 0x00, 0x05, 0x00, 0x7F, 0xFE, 0x00, 0x05,
    0x01, 0xE0, 0x07, 0x80, 0x05, 0x03, 0x80, 0x01, 0xC0, 0x05, 0x07, 0x00, 0x00, 0xE0, 0x05, 0x0E,
    0x00, 0x00, 0x70, 0x05, 0x1C, 0x00, 0x00, 0x38, 0x05, 0x18, 0x00, 0x00, 0x18, 0x05, 0x30, 0x00,
    0x00, 0x0C, 0x05, 0x30, 0x00, 0x00, 0x0C, 0x05, 0x60, 0x00, 0x00, 0x06, 0x05, 0x60, 0x00, 0x00,
    0x06, 0x05, 0x60, 0x00, 0x00, 0x06, 0x05, 0x60, 0x00, 0x00, 0x06, 0x05, 0x60, 0x00, 0x00, 0x06,
    0x05, 0x60, 0x00, 0x00, 0x06, 0x05, 0x60, 0x00, 0x00, 0x06, 0x05, 0x60, 0x00, 0x00, 0x06, 0x05,
    0x60, 0x00, 0x00, 0x06, 0x05, 0x60, 0x00, 0x00, 0x06, 0x05, 0x30, 0x00, 0x00, 0x0C, 0x05, 0x30,
    0x00, 0x00, 0x0C, 0x05, 0x18, 0x00, 0x00, 0x18, 0x05, 0x1C, 0x00, 0x00, 0x38, 0x05, 0x0E, 0x00,
    0x00, 0x70, 0x05, 0x07, 0x00, 0x00, 0xE0, 0x05, 0x03, 0x80, 0x01, 0xC0, 0x05, 0x01, 0xE0, 0x07,
    0x80, 0x05, 0x00, 0x7F, 0xFE, 0x00, 0x05, 0x00, 0x1F, 0xF8, 0x00, 0x05, 0x00, 0x00, 0x00, 0x00,
    0x00
};
static const unsigned char font[37][5] = {
    {7, 5, 5, 5, 7},
    {2, 6, 2, 2, 7},
    {7, 1, 7, 4, 7},
    {7, 1, 7, 1, 7},
    {5, 5, 7, 1, 1},
    {7, 4, 7, 1, 7},
    {7, 4, 7, 5, 7},
    {7, 1, 2, 2, 2},
    {7, 5, 7, 5, 7},
    {7, 5, 7, 1, 7},
    {2, 5, 7, 5, 5},
    {6, 5, 6, 5, 6},
    {3, 4, 4, 4, 3},
    {6, 5, 5, 5, 6},
    {7, 4, 6, 4, 7},
    {7, 4, 6, 4, 4},
    {3, 4, 5, 5, 3},
    {5, 5, 7, 5, 5},
    {7, 2, 2, 2, 7},
    {1, 1, 1, 5, 2},
    {5, 5, 6, 5, 5},
    {4, 4, 4, 4, 7},
    {5, 7, 7, 5, 5},
    {5, 7, 7, 7, 5},
    {2, 5, 5, 5, 2},
    {6, 5, 6, 4, 4},
    {2, 5, 5, 7, 3},
    {6, 5, 6, 5, 5},
    {3, 4, 2, 1, 6},
    {7, 2, 2, 2, 2},
    {5, 5, 5, 5, 7},
    {5, 5, 5, 5, 2},
    {5, 5, 7, 7, 5},
    {5, 5, 2, 5, 5},
    {5, 5, 2, 2, 2},
    {7, 1, 2, 4, 7},
    {0, 0, 0, 0, 0}};

static char nbuf[8];

/* Drawing. A tgi_* call costs about a millisecond of CPU on the Lynx, so every picture is built as
   a chain of Suzy sprite control blocks and drawn by one tgi_sprite() call: rectangles are a
   stretched one-pixel sprite, the cave walls, lantern, motes and wisps are small bitmaps, and text
   is composed into one sprite per string from a 3x5 pixel font (the TGI font is not used). */
#define NSCB 48
#define TBSZ 640
static SCB_REHV_PAL pool[NSCB];
static SCB_REHV_PAL *qp;
static const unsigned char pixdata[4] = {3, 0xFF, 0xFF, 0};   /* literal: sixteen pixels of pen 1 */
static unsigned hstab[161];     /* SCB hsize for a rectangle width; 15 of the 16 source pixels draw */
static unsigned char ns, cur;
static unsigned char tb[TBSZ];
static unsigned tbn;
static unsigned char hudbuf[5 * 18 + 1], fuelbuf[5 * 5 + 1];
static char hudtxt[18];
static const unsigned char rowbyte[8] = {0x00, 0x04, 0x10, 0x14, 0x40, 0x44, 0x50, 0x54};

static void pool_init(void)
{
    unsigned char i;
    unsigned w;
    for (i = 0; i < NSCB; ++i) {
        pool[i].sprcoll = 0;
        pool[i].sprctl1 = LITERAL | REHV;
        pool[i].next = (char *)&pool[i + 1];
        pool[i].penpal[0] = 0;
        pool[i].penpal[1] = 0;
    }
    for (w = 0; w <= 160; ++w)
        hstab[w] = (unsigned)((w * 273u) >> 4) + 8;
    qp = pool;
    ns = 0;
}

static void rect(int x1, int y1, int x2, int y2, unsigned char pen)
{
    if (x1 < 0) x1 = 0;
    if (x2 > 159) x2 = 159;
    if (y1 < 0) y1 = 0;
    if (y2 > 101) y2 = 101;
    if (x1 > x2 || y1 > y2 || ns >= NSCB)
        return;
    qp->sprctl0 = BPP_1 | TYPE_NONCOLL;
    qp->data = (unsigned char *)pixdata;
    qp->hpos = x1;
    qp->vpos = y1;
    qp->hsize = hstab[x2 - x1 + 1];
    qp->vsize = (unsigned)(y2 - y1 + 1) << 8;
    qp->penpal[0] = pen;
    ++qp;
    ++ns;
}

/* A bitmap sprite; pens are packed (pen0 pen1) (pen2 pen3), pen 0 is transparent. */
static void spr(const unsigned char *data, int x, int y, unsigned char ctl0, unsigned hs, unsigned vs,
                unsigned char pal0, unsigned char pal1)
{
    if (ns >= NSCB)
        return;
    qp->sprctl0 = ctl0;
    qp->data = (unsigned char *)data;
    qp->hpos = x;
    qp->vpos = y;
    qp->hsize = hs;
    qp->vsize = vs;
    qp->penpal[0] = pal0;
    qp->penpal[1] = pal1;
    ++qp;
    ++ns;
}

#define setcol(c) (cur = (unsigned char)(((c) << 4) | (c)))
#define setcolv(v) do { unsigned char _c = (v); cur = (unsigned char)(_c << 4 | _c); } while (0)
#define bar(a, b, c, d) rect(a, b, c, d, cur)

static void flush(void)
{
    if (ns) {
        (qp - 1)->next = 0;
        tgi_sprite(&pool[0]);
        (qp - 1)->next = (char *)qp;
        qp = pool;
        ns = 0;
    }
    tbn = 0;
}

/* Text as one sprite per string: 3x5 font, 4 px per character, scaled by sc, pen colour col.
   tmake() composes the sprite lines into buf (5 * (n + 1) + 1 bytes) and returns n. */
static unsigned char tmake(unsigned char *buf, const char *str)
{
    unsigned char n, i, r, g, stride;
    const unsigned char *fr;
    unsigned char *p;
    char ch;
    for (n = 0; str[n]; ++n) ;
    stride = (unsigned char)(n + 1);
    p = buf;
    for (r = 0; r < 5; ++r, p += stride)
        *p = stride;
    buf[5 * stride] = 0;
    for (i = 0; i < n; ++i) {
        ch = str[i];
        g = (unsigned char)(ch >= '0' && ch <= '9' ? ch - '0' : (ch >= 'A' && ch <= 'Z' ? ch - 'A' + 10 : 36));
        fr = font[g];
        p = buf + 1 + i;
        for (r = 0; r < 5; ++r, p += stride)
            *p = rowbyte[fr[r]];
    }
    return n;
}

static void tspr(int x, int y, const char *str, unsigned char col, unsigned char sc)
{
    unsigned char n;
    unsigned char *start;
    if (ns >= NSCB)
        return;
    for (n = 0; str[n]; ++n) ;
    if (tbn + 5u * (n + 1u) + 1u > TBSZ)
        return;
    start = tb + tbn;
    tmake(start, str);
    tbn += 5u * (n + 1u) + 1u;
    spr(start, x, y, BPP_2 | TYPE_NONCOLL, (unsigned)sc << 8, (unsigned)sc << 8, col, 0);
}

static void put5(char *dst, unsigned v)
{
    unsigned char i;
    for (i = 5; i > 0; --i) {
        dst[i - 1] = (char)('0' + v % 10);
        v /= 10;
    }
}

/* full: clear the whole screen first (title). Otherwise the opaque wall sprites paint their own rows,
   one bar clears the gap between them, and the HUD bands repaint rows 0-11 and 92-101. */
static void draw_cave(unsigned char full)
{
    unsigned char k, maxc, maxf;
    int so;
    so = (int)(sub16 >> 4);
    maxc = 1;
    maxf = 1;
    for (k = 0; k < CCOLS; ++k) {
        if (ceilh[k] > maxc) maxc = ceilh[k];
        if (floorh[k] > maxf) maxf = floorh[k];
    }
    if (trc < CROWS)
        cavec[trc * CSTRIDE] = CSTRIDE;
    if (maxc < CROWS) {
        cavec[maxc * CSTRIDE] = 0;   /* end the ceiling sprite after its last used row */
        trc = maxc;
    } else {
        trc = 255;
    }
    setcol(BG);
    if (full)
        bar(0, 0, 159, 101);
    else
        bar(0, TOPY + maxc, 159, BOTY - maxf);
    spr(cavec, -so, TOPY, BPP_2 | TYPE_BACKGROUND, 0x100, 0x100, 0x7C, 0xF8);
    spr(cavef + (CROWS - maxf) * CSTRIDE, -so, BOTY - maxf + 1, BPP_2 | TYPE_BACKGROUND, 0x100, 0x100, 0x7C, 0xF8);
}

static void draw_hud(void)
{
    static char line[18];
    setcol(10);
    bar(0, 0, 159, 11);
    bar(0, 92, 159, 101);
    setcol(12);
    bar(34, 94, 159, 99);
    if (fuel) {
        setcolv(fuel > 100 ? 6 : (fuel > 50 ? 4 : ((frame & 8) ? 13 : 2)));
        bar(34, 94, 34 + (fuel >> 1), 99);
    }
    put5(line, score);
    line[5] = ' '; line[6] = 'L'; line[7] = (char)('1' + lvl); line[8] = ' '; line[9] = 'H'; line[10] = 'I';
    line[11] = ' ';
    put5(line + 12, hi > score ? hi : score);
    line[17] = 0;
    if (memcmp(line, hudtxt, 18)) {
        memcpy(hudtxt, line, 18);
        tmake(hudbuf, line);
    }
    spr(hudbuf, 2, 1, BPP_2 | TYPE_NONCOLL, 0x200, 0x200, 14, 0);
    if (chain > 1) {
        nbuf[0] = 'X'; nbuf[1] = (char)('0' + chain); nbuf[2] = 0;
        tspr(140, 1, nbuf, 2, 2);
    }
    spr(fuelbuf, 1, 92, BPP_2 | TYPE_NONCOLL, 0x200, 0x200, 11, 0);
}

static void draw_lantern(unsigned char alive)
{
    unsigned char lv;
    int d;
    if (!alive) {
        spr(spr_lantern0, px - 4, py - 7, BPP_2 | TYPE_NONCOLL, 0x100, 0x100, 12, 0xCC);
        return;
    }
    if (hurt & 4) return;
    d = 16 + (fuel >> 4);
    spr(spr_ring, px - (d >> 1), py - (d >> 1), BPP_1 | TYPE_NONCOLL, (unsigned)d << 3, (unsigned)d << 3,
        fuel > 60 ? 5 : 12, 0);
    lv = (unsigned char)(fuel > 150 ? 3 : (fuel > 80 ? 2 : (fuel > 30 ? 1 : 0)));
    spr(lv == 3 ? spr_lantern3 : (lv == 2 ? spr_lantern2 : (lv == 1 ? spr_lantern1 : spr_lantern0)),
        px - 4, py - 7, BPP_2 | TYPE_NONCOLL, 0x100, 0x100, 5, 0xE1);
}

static void draw_things(void)
{
    unsigned char i, c;
    int x, y;
    for (i = 0; i < NM; ++i) {
        if (!mon[i]) continue;
        x = mx16[i] >> 4;
        if (x > 163) continue;
        y = (int)my[i] + bobtab[((frame >> 1) + mph[i]) & 15];
        c = (unsigned char)(((frame >> 2) + i) & 3);
        spr(spr_mote, x - 3, y - 3, BPP_2 | TYPE_NONCOLL, 0x100, 0x100, c == 0 ? 9 : (c == 2 ? 6 : 14), 0x10);
    }
    for (i = 0; i < NW; ++i) {
        if (!won[i]) continue;
        x = wx16[i] >> 4;
        if (x > 164) continue;
        y = wy[i];
        c = (unsigned char)(((frame >> 2) + i) & 1);
        spr(c ? spr_wisp1 : spr_wisp0, x - 5, y - 4, BPP_2 | TYPE_NONCOLL, 0x100, 0x100, 3, 0x4D);
    }
}

static void draw_burst(void)
{
    unsigned char r, d;
    if (!burst) return;
    r = (unsigned char)(8 + (14 - burst) * 2);
    d = (unsigned char)(r * 2);
    spr(spr_ring, px - r, py - r, BPP_1 | TYPE_NONCOLL, (unsigned)d << 3, (unsigned)d << 3, 14, 0);
    d = (unsigned char)(d + 6);
    spr(spr_ring, px - r - 3, py - r - 3, BPP_1 | TYPE_NONCOLL, (unsigned)d << 3, (unsigned)d << 3, 6, 0);
}

static void scene_world(unsigned char alive)
{
    draw_cave(0);
    draw_things();
    draw_burst();
    draw_lantern(alive);
    draw_hud();
}

static void scene_title(void)
{
    int y;
    draw_cave(1);
    setcol(10);
    bar(6, 14, 153, 60);
    setcol(6);
    bar(6, 14, 153, 15);
    bar(6, 59, 153, 60);
    tspr(30, 19, "LANTERN", 1, 3);
    tspr(50, 39, "DRIFT", 6, 3);
    y = 38 + bobtab[(frame >> 2) & 15];
    spr(spr_ring, 122, y - 8, BPP_1 | TYPE_NONCOLL, 0x80, 0x80, 5, 0);
    spr(spr_lantern3, 126, y - 7, BPP_2 | TYPE_NONCOLL, 0x100, 0x100, 5, 0xE1);
    if (frame & 32)
        tspr(52, 63, "PRESS A", 14, 2);
    tspr(2, 74, "GET MOTES", 11, 1);
    tspr(2, 80, "DODGE WISPS", 13, 1);
    tspr(104, 74, "A BURST", 6, 1);
    tspr(104, 80, "B PAUSE", 14, 1);
}

static void scene_overlay(const char *head, unsigned char blink)
{
    static char l1[12], l2[12];
    setcol(10);
    bar(18, 24, 141, 84);
    setcol(6);
    bar(18, 24, 141, 25);
    bar(18, 83, 141, 84);
    tspr(80 - (int)(strlen(head) * 4), 29, head, 13, 2);
    memcpy(l1, "SCORE ", 6);
    put5(l1 + 6, score);
    l1[11] = 0;
    memcpy(l2, "BEST  ", 6);
    put5(l2 + 6, hi > score ? hi : score);
    l2[11] = 0;
    tspr(36, 43, l1, 14, 2);
    tspr(36, 55, l2, 11, 2);
    if (blink)
        tspr(52, 68, "PRESS A", 1, 2);
}

void main(void)
{
    unsigned char j, edgeA, edgeB, sw;
    tgi_install(tgi_static_stddrv);
    joy_install(joy_static_stddrv);
    tgi_init();
    CLI();
    while (tgi_busy())
        ;
    set_palette();
    tgi_setbgcolor(0);
    MIKEY.attena = 0x7F;
    MIKEY.mstereo = 0;
    chan_init();
    pool_init();
    tmake(fuelbuf, "FUEL");
    hudtxt[0] = 0;
    rng = 0x2D5Bu;
    hi = 0;
    runs = 0;
    state = ST_TITLE;
    pausedsw = (unsigned char)(SUZY.switches & BUTTON_PAUSE);
    cave_reset();
    mstep = 63;
    mcount = 20;
    for (;;) {
        while (tgi_busy())
            ;
        j = joy_read(0);
        sw = (unsigned char)(SUZY.switches & BUTTON_PAUSE);
        edgeA = (unsigned char)((j & JOY_BTN_1_MASK) && !(pj & JOY_BTN_1_MASK));
        edgeB = (unsigned char)(((j & JOY_BTN_2_MASK) && !(pj & JOY_BTN_2_MASK)) || (sw && !pausedsw));
        pj = j;
        pausedsw = sw;
        ++frame;
        switch (state) {
        case ST_TITLE:
            scroll_cave(10);
            scene_title();
            flush();
            if (edgeA)
                start_game();
            break;
        case ST_PLAY:
            update_play(j, edgeA);
            scene_world(state == ST_PLAY);
            flush();
            if (edgeB && state == ST_PLAY) {
                state = ST_PAUSE;
                music_off();
            }
            break;
        case ST_PAUSE:
            scene_world(1);
            scene_overlay("PAUSED", (unsigned char)(frame & 32));
            flush();
            if (edgeA || edgeB)
                state = ST_PLAY;
            break;
        default:   /* ST_OVER */
            if (gotimer < 255) ++gotimer;
            scene_world(0);
            scene_overlay("GAME OVER", (unsigned char)(gotimer > 40 && (frame & 32)));
            flush();
            if (gotimer > 40) {
                if (edgeA)
                    start_game();
                else if (edgeB) {
                    state = ST_TITLE;
                    mstep = 63;
                    mcount = 20;
                }
            }
            break;
        }
        if (state != ST_OVER && state != ST_PAUSE)
            music_tick();
        sfx_tick();
        tgi_updatedisplay();
    }
}
