// SPDX-License-Identifier: AGPL-3.0-or-later
// Dimmer for the PSP (PSPDEV toolchain). Software rendering into the display framebuffer and a software
// synth on an audio thread: no GU, so it runs the same on any PSP core.
#include <pspkernel.h>
#include <pspdisplay.h>
#include <pspctrl.h>
#include <pspaudio.h>
#include <pspge.h>
#include <string.h>
#include "../games/pg.h"

PSP_MODULE_INFO("Dimmer", 0, 1, 0);
PSP_MAIN_THREAD_ATTR(PSP_THREAD_ATTR_USER);

#define W 480
#define H 272
static uint16_t frame[W * H] __attribute__((aligned(64)));
static PgSynth synth;
static volatile int pending_sfx;
static volatile int running = 1;

static int exit_cb(int a1, int a2, void *c) { running = 0; sceKernelExitGame(); return 0; }
static int cb_thread(SceSize args, void *argp) {
    int id = sceKernelCreateCallback("exit", exit_cb, NULL);
    sceKernelRegisterExitCallback(id);
    sceKernelSleepThreadCB();
    return 0;
}

#define AUDIO_N 1024
static int audio_thread(SceSize args, void *argp) {
    int ch = sceAudioChReserve(PSP_AUDIO_NEXT_CHANNEL, AUDIO_N, PSP_AUDIO_FORMAT_STEREO);
    static int16_t mono[AUDIO_N], st[AUDIO_N * 2] __attribute__((aligned(64)));
    while (running) {
        int s = pending_sfx; if (s) { pending_sfx = 0; pg_synth_sfx(&synth, s); }
        pg_synth_mix(&synth, mono, AUDIO_N, 1);
        for (int i = 0; i < AUDIO_N; i++) { st[2 * i] = mono[i]; st[2 * i + 1] = mono[i]; }
        sceAudioOutputBlocking(ch, PSP_AUDIO_VOLUME_MAX, st);
    }
    return 0;
}

int main(void) {
    int t = sceKernelCreateThread("cb", cb_thread, 0x11, 0xFA0, 0, NULL);
    if (t >= 0) sceKernelStartThread(t, 0, NULL);
    sceDisplaySetMode(0, W, H);
    sceCtrlSetSamplingCycle(0);
    sceCtrlSetSamplingMode(PSP_CTRL_MODE_ANALOG);
    pg_synth_reset(&synth, 44100);
    pg_init(W, H);
    int at = sceKernelCreateThread("audio", audio_thread, 0x12, 0x10000, PSP_THREAD_ATTR_USER, NULL);
    if (at >= 0) sceKernelStartThread(at, 0, NULL);
    unsigned prev = 0;
    int page = 0;
    SceCtrlData pad;
    while (running) {
        sceCtrlPeekBufferPositive(&pad, 1);
        unsigned now = 0;
        if (pad.Buttons & PSP_CTRL_LEFT || pad.Lx < 64) now |= PG_LEFT;
        if (pad.Buttons & PSP_CTRL_RIGHT || pad.Lx > 192) now |= PG_RIGHT;
        if (pad.Buttons & PSP_CTRL_UP || pad.Ly < 64) now |= PG_UP;
        if (pad.Buttons & PSP_CTRL_DOWN || pad.Ly > 192) now |= PG_DOWN;
        if (pad.Buttons & PSP_CTRL_CROSS) now |= PG_A;
        if (pad.Buttons & (PSP_CTRL_CIRCLE | PSP_CTRL_TRIANGLE)) now |= PG_B;
        if (pad.Buttons & PSP_CTRL_START) now |= PG_START;
        PgIn in = { now & ~prev, now, 0, 0, 0 }; prev = now;
        pg_update(&in);
        int sfx = pg_take_sfx(); if (sfx) pending_sfx = sfx;
        pg_draw(frame, W);
        uint16_t *vram = (uint16_t *)((char *)sceGeEdramGetAddr() + page * 512 * H * 2);
        for (int y = 0; y < H; y++) memcpy(vram + y * 512, frame + y * W, W * 2);
        sceKernelDcacheWritebackAll();
        sceDisplayWaitVblankStart();
        sceDisplaySetFrameBuf(vram, 512, PSP_DISPLAY_PIXEL_FORMAT_5551, PSP_DISPLAY_SETBUF_NEXTFRAME);
        page ^= 1;
    }
    return 0;
}
