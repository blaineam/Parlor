// SPDX-License-Identifier: AGPL-3.0-or-later
// Host-side preview: writes PPM frames and a WAV of the music loop. cc -O2 -o /tmp/gd host_test.c game.c synth.c
#include "game.h"
#include <stdio.h>
#include <stdlib.h>
static uint16_t fb[320 * 240];
static void ppm(const char *name, int w, int h) {
    FILE *f = fopen(name, "wb"); fprintf(f, "P6\n%d %d\n255\n", w, h);
    for (int i = 0; i < w * h; i++) { unsigned c = fb[i]; unsigned char px[3] = { (c & 31) << 3, ((c >> 5) & 31) << 3, ((c >> 10) & 31) << 3 }; fwrite(px, 1, 3, f); }
    fclose(f);
}
int main(int argc, char **argv) {
    int w = argc > 1 ? atoi(argv[1]) : 320, h = argc > 2 ? atoi(argv[2]) : 240;
    gd_init(w, h);
    gd_draw(fb, w); ppm("/tmp/gd_title.ppm", w, h);
    gd_update(GD_IN_START);
    for (int i = 0; i < 400; i++) { gd_update(i % 40 == 0 ? (i % 80 ? GD_IN_LEFT : GD_IN_RIGHT) : 0); }
    gd_draw(fb, w); ppm("/tmp/gd_play.ppm", w, h);
    for (int i = 0; i < 3000; i++) gd_update(0);
    gd_draw(fb, w); ppm("/tmp/gd_over.ppm", w, h);
    return 0;
}
