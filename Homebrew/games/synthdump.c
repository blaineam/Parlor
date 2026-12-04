// SPDX-License-Identifier: AGPL-3.0-or-later
// Renders the music loop and the sound effects of the linked game to raw mono s16le files: synthdump <rate> <outdir>
// (link with one game .c and synth.c; prints the loop length in samples)
#include "pg.h"
#include <stdio.h>
#include <stdlib.h>
static void dump(const char *dir, const char *name, PgSynth *s, int n, int music, int sfx) {
    char path[512]; snprintf(path, sizeof path, "%s/%s.raw", dir, name);
    int16_t *b = malloc((size_t)n * 2);
    if (sfx) pg_synth_sfx(s, sfx);
    pg_synth_mix(s, b, n, music);
    FILE *f = fopen(path, "wb"); fwrite(b, 2, (size_t)n, f); fclose(f); free(b);
}
int main(int argc, char **argv) {
    int rate = atoi(argv[1]); static PgSynth s;
    pg_synth_reset(&s, rate);
    dump(argv[2], "music", &s, pg_synth_loop_samples(&s), 1, 0);
    pg_synth_reset(&s, rate); dump(argv[2], "pick", &s, rate * 13 / 100, 0, PG_SFX_PICK);
    pg_synth_reset(&s, rate); dump(argv[2], "hit", &s, rate * 3 / 10, 0, PG_SFX_HIT);
    pg_synth_reset(&s, rate); dump(argv[2], "start", &s, rate / 4, 0, PG_SFX_START);
    printf("loop %d samples\n", pg_synth_loop_samples(&s));
    return 0;
}
