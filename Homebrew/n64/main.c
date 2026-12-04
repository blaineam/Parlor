// SPDX-License-Identifier: AGPL-3.0-or-later
// MOONLAP for the Nintendo 64 (libdragon). No RSP or RDP use: the CPU draws into the VI framebuffer and a
// software synth feeds the audio interface directly, so it runs on any N64 core including HLE-RSP builds.
#include <libdragon.h>
#include <stdint.h>
#include <string.h>
#include "../games/pg.h"

extern void *__safe_buffer[];
static PgSynth synth;

#define AI_RATE 32000
#define AI_CHUNK 512                 /* stereo frames per DMA block (2048 bytes, a multiple of 8) */
#define AI_BLOCKS 8
static short ai_buf[AI_BLOCKS][AI_CHUNK * 2] __attribute__((aligned(16)));
static volatile uint32_t *const AI = (volatile uint32_t *)0xA4500000;
static int ai_next;

static void ai_init(void) {
    uint32_t dac = (uint32_t)((2u * 48681812u / AI_RATE + 1) / 2 - 1);   /* NTSC video clock */
    AI[4] = dac;                      /* DACRATE */
    AI[5] = dac / 66 > 16 ? 16 : dac / 66;  /* BITRATE */
    AI[2] = 1;                        /* CONTROL: DMA on */
    pg_synth_reset(&synth, AI_RATE);
}
static void ai_pump(void) {
    static short mono[AI_CHUNK];
    while (!(AI[3] & 0x80000000u)) {  /* STATUS full flag: stop when two blocks are queued */
        short *b = ai_buf[ai_next];
        pg_synth_mix(&synth, mono, AI_CHUNK, 1);
        for (int i = 0; i < AI_CHUNK; i++) { b[2 * i] = mono[i]; b[2 * i + 1] = mono[i]; }
        data_cache_hit_writeback_invalidate(b, AI_CHUNK * 4);
        AI[0] = (uint32_t)b & 0x1FFFFFFF;   /* DRAM_ADDR */
        AI[1] = AI_CHUNK * 4;               /* LENGTH starts the DMA */
        ai_next = (ai_next + 1) % AI_BLOCKS;
    }
}

int main(void) {
    init_interrupts();
    display_init(RESOLUTION_320x240, DEPTH_16_BPP, 2, GAMMA_NONE, ANTIALIAS_OFF);
    controller_init();
    ai_init();
    pg_init(320, 240);
    for (;;) {
        display_context_t d;
        while (!(d = display_lock())) { ai_pump(); }
        controller_scan();
        struct controller_data kd = get_keys_down(), kh = get_keys_pressed();      /* edge-triggered and held */
        PgIn in = { 0, 0, 0, 0, 0 };
#define MAPK(k) ((k).c[0].left || (k).c[0].C_left ? PG_LEFT : 0) | ((k).c[0].right || (k).c[0].C_right ? PG_RIGHT : 0) | \
                ((k).c[0].up || (k).c[0].C_up ? PG_UP : 0) | ((k).c[0].down || (k).c[0].C_down ? PG_DOWN : 0) | \
                ((k).c[0].A ? PG_A : 0) | ((k).c[0].B ? PG_B : 0) | ((k).c[0].start || (k).c[0].Z ? PG_START : 0)
        in.pressed = MAPK(kd); in.held = MAPK(kh);
        pg_update(&in);
        int sfx = pg_take_sfx();
        if (sfx) pg_synth_sfx(&synth, sfx);
        pg_draw((uint16_t *)__safe_buffer[d - 1], 320);
        display_show(d);
        ai_pump();
    }
}
