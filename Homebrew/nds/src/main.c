// SPDX-License-Identifier: AGPL-3.0-or-later
// Fizzpop for the Nintendo DS (BlocksDS). The game draws into RAM buffers that are copied into 16-bit bitmap backgrounds
// each vblank: the touch screen (bottom) is the playfield, the top screen shows the score, clock and hearts. The music
// loop and effects are rendered once at start-up by the shared synth and played as PCM samples.
#include <nds.h>
#include <stdio.h>
#include <stdlib.h>
#include "../../games/pg.h"

#define W 256
#define H 192
#define RATE 22050
static uint16_t frame[W * H], frame_top[W * H];
static PgSynth synth;
static int16_t *music, *sfx[4];
static int sfx_len[4];

static void make_audio(void) {
    pg_synth_reset(&synth, RATE);
    int n = pg_synth_loop_samples(&synth);
    music = malloc((size_t)n * 2);
    pg_synth_mix(&synth, music, n, 1);
    for (int k = 1; k <= 3; k++) {
        pg_synth_reset(&synth, RATE);
        pg_synth_sfx(&synth, k);
        sfx_len[k] = k == PG_SFX_HIT ? RATE * 3 / 10 : k == PG_SFX_START ? RATE / 4 : RATE * 13 / 100;
        sfx[k] = malloc((size_t)sfx_len[k] * 2);
        pg_synth_mix(&synth, sfx[k], sfx_len[k], 0);
    }
    soundEnable();
    soundPlaySample(music, SoundFormat_16Bit, (u32)n * 2, RATE, 70, 64, true, 0);
}

int main(void) {
    videoSetMode(MODE_5_2D);
    vramSetBankA(VRAM_A_MAIN_BG);
    int bg = bgInit(3, BgType_Bmp16, BgSize_B16_256x256, 0, 0);
    uint16_t *vram = bgGetGfxPtr(bg);
    videoSetModeSub(MODE_5_2D);
    vramSetBankC(VRAM_C_SUB_BG);
    int bgs = bgInitSub(3, BgType_Bmp16, BgSize_B16_256x256, 0, 0);
    uint16_t *vram_top = bgGetGfxPtr(bgs);
    lcdMainOnBottom();                                   /* the main engine is the touch screen */
    pg_init(W, H);
    make_audio();
    unsigned prev = 0;
    for (;;) {
        scanKeys();
        unsigned kh = keysHeld();
        unsigned now = 0;
        if (kh & KEY_LEFT) now |= PG_LEFT;
        if (kh & KEY_RIGHT) now |= PG_RIGHT;
        if (kh & KEY_UP) now |= PG_UP;
        if (kh & KEY_DOWN) now |= PG_DOWN;
        if (kh & (KEY_A | KEY_L | KEY_R)) now |= PG_A;
        if (kh & KEY_B) now |= PG_B;
        if (kh & KEY_START) now |= PG_START;
        PgIn in = { now & ~prev, now, 0, 0, 0 };
        prev = now;
        if (kh & KEY_TOUCH) { touchPosition t; touchRead(&t); in.tx = t.px; in.ty = t.py; in.tdown = 1; }
        pg_update(&in);
        int s = pg_take_sfx();
        if (s) soundPlaySample(sfx[s], SoundFormat_16Bit, (u32)sfx_len[s] * 2, RATE, 120, 64, false, 0);
        pg_draw(frame, W);
        pg_draw_top(frame_top, W);
        swiWaitForVBlank();
        dmaCopy(frame, vram, sizeof frame);
        dmaCopy(frame_top, vram_top, sizeof frame_top);
    }
}
