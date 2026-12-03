// SPDX-License-Identifier: AGPL-3.0-or-later
// Glimmer Dash for the Nintendo DS (BlocksDS). The game draws into a RAM buffer that is copied into a 16-bit
// bitmap background on the top screen each vblank. The music loop and effects are rendered once at start-up
// by the shared synth and played as PCM samples. The bottom screen is the touch pad: tap left, right or middle.
#include <nds.h>
#include <stdio.h>
#include <stdlib.h>
#include "../../glimmer/game.h"
#include "../../glimmer/synth_struct.h"

#define W 256
#define H 192
#define RATE 22053
static uint16_t frame[W * H];
static struct GdSynth synth;
static int16_t *music, *sfx[4];
static int sfx_len[4];

static void make_audio(void) {
    gd_synth_reset(&synth, RATE);
    int n = gd_synth_loop_samples(&synth);
    music = malloc((size_t)n * 2);
    gd_synth_mix(&synth, music, n, 1);
    for (int k = 1; k <= 3; k++) {
        gd_synth_reset(&synth, RATE);
        gd_synth_sfx(&synth, k);
        sfx_len[k] = k == GD_SFX_HIT ? RATE * 3 / 10 : k == GD_SFX_START ? RATE / 4 : RATE * 13 / 100;
        sfx[k] = malloc((size_t)sfx_len[k] * 2);
        gd_synth_mix(&synth, sfx[k], sfx_len[k], 0);
    }
    soundEnable();
    soundPlaySample(music, SoundFormat_16Bit, (u32)n * 2, RATE, 70, 64, true, 0);
}

int main(void) {
    videoSetMode(MODE_5_2D);
    vramSetBankA(VRAM_A_MAIN_BG);
    int bg = bgInit(3, BgType_Bmp16, BgSize_B16_256x256, 0, 0);
    uint16_t *vram = bgGetGfxPtr(bg);
    lcdMainOnTop();
    consoleDemoInit();
    printf("\x1b[2;4HGLIMMER DASH\n\n  Tap LEFT / RIGHT to steer\n  Tap the middle to start\n\n  Or use the D-pad and START\n\n  Collect the cyan orbs,\n  dodge the pink shards.\n\n  An original Parlor homebrew");
    gd_init(W, H);
    make_audio();
    unsigned prev = 0;
    for (;;) {
        scanKeys();
        unsigned kd = keysDown(), kh = keysHeld();
        unsigned now = 0;
        if (kh & (KEY_LEFT | KEY_L)) now |= GD_IN_LEFT;
        if (kh & (KEY_RIGHT | KEY_R)) now |= GD_IN_RIGHT;
        if (kh & (KEY_START | KEY_A)) now |= GD_IN_START;
        unsigned pressed = now & ~prev; prev = now;
        if (kd & KEY_TOUCH) {
            touchPosition t; touchRead(&t);
            pressed |= t.px < 85 ? GD_IN_LEFT : t.px > 170 ? GD_IN_RIGHT : GD_IN_START;
        }
        gd_update(pressed);
        int s = gd_take_sfx();
        if (s) soundPlaySample(sfx[s], SoundFormat_16Bit, (u32)sfx_len[s] * 2, RATE, 120, 64, false, 0);
        gd_draw(frame, W);
        swiWaitForVBlank();
        dmaCopy(frame, vram, sizeof frame);
    }
}
