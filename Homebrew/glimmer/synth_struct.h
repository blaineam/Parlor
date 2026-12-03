// SPDX-License-Identifier: AGPL-3.0-or-later
#ifndef GLIMMER_SYNTH_STRUCT_H
#define GLIMMER_SYNTH_STRUCT_H
#include <stdint.h>
struct GdSynth {
    int rate, sps, pos;               /* sample rate, samples per 16th step, position inside the loop */
    uint32_t lead_ph, bass_ph, sfx_ph;
    uint32_t noise, lead_inc, bass_inc, sfx_inc;
    int sfx, sfx_t, sfx_len;
};
#endif
