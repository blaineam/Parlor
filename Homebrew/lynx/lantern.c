/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * LANTERN DRIFT - an original Atari Lynx test cartridge for Parlor.
 * All code, colours, shapes and sounds are original work by the Parlor project,
 * licensed AGPL-3.0-or-later. No third-party art or characters.
 *
 * Title screen with scrolling colour bands; press A to play. The D-pad steers a lantern
 * through drifting motes; touching a mote scores and chimes, A sends out a light pulse and
 * a tone. Option 1 or Option 2 returns to the title. The Lynx has one controller, so this
 * is single-player. All state is plain integers seeded with constants (own LCG), so a run
 * is fully deterministic; the display is 160x102 at the Lynx's native 75 Hz.
 */
#include <6502.h>
#include <lynx.h>
#include <tgi.h>
#include <joystick.h>
#include <_mikey.h>

#define NMOTE 7

static unsigned char mode;           /* 0 title, 1 play */
static unsigned frame;
static int px, py;
static unsigned char score, pulse, tonetime, held;
static int mx[NMOTE], my[NMOTE];
static signed char mvx[NMOTE], mvy[NMOTE];
static unsigned rng = 0x2D5Bu;

/* GB and BR palette halves, written straight to Mikey. No yellow, gold or amber. */
static const unsigned char pal_rgb[16][3] = {
    {1, 1, 6},   {15, 15, 15}, {15, 6, 10}, {12, 2, 12}, {8, 4, 15},  {3, 5, 15},
    {3, 13, 15}, {2, 12, 9},   {4, 14, 4},  {9, 15, 8},  {0, 0, 8},   {11, 9, 15},
    {3, 3, 8},   {14, 3, 6},   {8, 13, 15}, {9, 9, 12}};

static unsigned next(void)
{
    rng = (unsigned)(rng * 25173u + 13849u);
    return rng >> 4;
}

static void set_palette(void)
{
    unsigned char i;
    for (i = 0; i < 16; ++i) {
        MIKEY.palette[i] = pal_rgb[i][1];
        MIKEY.palette[16 + i] = (unsigned char)(pal_rgb[i][2] << 4 | pal_rgb[i][0]);
    }
}

/* Mikey channel A square wave: feedback tap 0 only makes the shifter toggle every underflow. */
static void tone(unsigned char reload, unsigned char frames)
{
    MIKEY.channel_a.volume = 90;
    MIKEY.channel_a.feedback = 0x01;
    MIKEY.channel_a.dac = 0;
    MIKEY.channel_a.shiftlo = 0;
    MIKEY.channel_a.reload = reload;
    MIKEY.channel_a.control = 0x1C;   /* enable reload + count, 62.5 kHz clock */
    tonetime = frames;
}

static void respawn(unsigned char i)
{
    mx[i] = 8 + (int)(next() % 144u);
    my[i] = 20 + (int)(next() % 74u);
    mvx[i] = (signed char)((next() & 1u) ? 1 : -1);
    mvy[i] = (signed char)((next() & 1u) ? 1 : -1);
}

static void start_game(void)
{
    unsigned char i;
    mode = 1;
    px = 80;
    py = 60;
    score = 0;
    pulse = 0;
    rng = 0x2D5Bu;
    for (i = 0; i < NMOTE; ++i)
        respawn(i);
    tone(30, 8);
}

static void draw_title(void)
{
    unsigned char i, c;
    for (i = 0; i < 17; ++i) {          /* scrolling colour bands behind the lettering */
        c = (unsigned char)(2 + ((i + (frame >> 2)) % 8));
        tgi_setcolor(c);
        tgi_bar(0, i * 6, 159, i * 6 + 5);
    }
    tgi_setcolor(0);
    tgi_bar(0, 14, 159, 78);
    tgi_setcolor(11);
    tgi_bar(0, 12, 159, 13);
    tgi_bar(0, 79, 159, 80);
    tgi_settextstyle(1, 1, TGI_TEXT_HORIZONTAL, TGI_FONT_BITMAP);
    tgi_setcolor(10);
    tgi_outtextxy(52 + 2, 20, "LANTERN");
    tgi_setcolor(1);
    tgi_outtextxy(52, 18, "LANTERN");
    tgi_setcolor(12);
    tgi_outtextxy(60 + 2, 48, "DRIFT");
    tgi_setcolor(6);
    tgi_outtextxy(60, 46, "DRIFT");
    tgi_settextstyle(1, 1, TGI_TEXT_HORIZONTAL, TGI_FONT_BITMAP);
    if (frame & 32) {
        tgi_setcolor(14);
        tgi_outtextxy(52, 68, "PRESS A");
    }
}

static void draw_play(void)
{
    unsigned char i, c;
    int s;
    tgi_setcolor(0);
    tgi_bar(0, 0, 159, 101);
    tgi_setcolor(12);                    /* top and bottom rails */
    tgi_bar(0, 0, 159, 3);
    tgi_bar(0, 98, 159, 101);
    for (i = 0; i < 8; ++i) {            /* faint rainbow ripples along the rails */
        tgi_setcolor((unsigned char)(2 + ((i + (frame >> 3)) % 8)));
        tgi_bar(i * 20, 0, i * 20 + 19, 1);
        tgi_bar(i * 20, 100, i * 20 + 19, 101);
    }
    for (i = 0; i < NMOTE; ++i) {
        c = (unsigned char)(2 + ((i + (frame >> 4)) % 8));
        tgi_setcolor(c);
        tgi_bar(mx[i] - 2, my[i] - 2, mx[i] + 2, my[i] + 2);
        tgi_setcolor(1);
        tgi_setpixel(mx[i] - 1, my[i] - 1);
    }
    if (pulse) {                         /* light pulse ring */
        s = (int)(22 - pulse);
        tgi_setcolor(14);
        tgi_ellipse(px, py, (unsigned char)(s), (unsigned char)(s));
        tgi_setcolor(6);
        tgi_ellipse(px, py, (unsigned char)(s + 2), (unsigned char)(s + 2));
    }
    tgi_setcolor(11);                    /* lantern: glow, body, flame */
    tgi_ellipse(px, py, 9, 9);
    tgi_setcolor(5);
    tgi_bar(px - 4, py - 5, px + 4, py + 5);
    tgi_setcolor(2);
    tgi_bar(px - 3, py - 4, px + 3, py + 4);
    tgi_setcolor(1);
    tgi_bar(px - 1, py - 2, px + 1, py + 2);
    tgi_setcolor(1);                     /* score pips */
    for (i = 0; i < score && i < 40; ++i)
        tgi_bar(6 + i * 3, 90, 7 + i * 3, 94);
}

static void update_play(unsigned char j)
{
    unsigned char i;
    int dx, dy;
    if (j & JOY_LEFT_MASK && px > 10)  px -= 2;
    if (j & JOY_RIGHT_MASK && px < 150) px += 2;
    if (j & JOY_UP_MASK && py > 12)    py -= 2;
    if (j & JOY_DOWN_MASK && py < 88)  py += 2;
    if (j & JOY_BTN_1_MASK) {
        if (!held && !pulse) {
            pulse = 20;
            tone(22, 10);
        }
        held = 1;
    } else {
        held = 0;
    }
    if (pulse)
        --pulse;
    for (i = 0; i < NMOTE; ++i) {
        if ((frame & 1) == 0) {
            mx[i] += mvx[i];
            my[i] += mvy[i];
            if (mx[i] < 6 || mx[i] > 154) mvx[i] = (signed char)-mvx[i];
            if (my[i] < 10 || my[i] > 90) mvy[i] = (signed char)-mvy[i];
        }
        dx = mx[i] - px;
        dy = my[i] - py;
        if (dx < 0) dx = -dx;
        if (dy < 0) dy = -dy;
        if (dx < 9 && dy < 9) {
            ++score;
            tone((unsigned char)(14 + (score & 7) * 2), 6);
            respawn(i);
        }
    }
    if (j & JOY_BTN_2_MASK)
        mode = 0;
}

void main(void)
{
    unsigned char j;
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
    for (;;) {
        while (tgi_busy())
            ;
        j = joy_read(0);
        ++frame;
        if (mode == 0) {
            draw_title();
            if (j & JOY_BTN_1_MASK)
                start_game();
        } else {
            update_play(j);
            draw_play();
        }
        if (tonetime) {
            if (--tonetime == 0)
                MIKEY.channel_a.volume = 0;
        }
        tgi_updatedisplay();
    }
}
