// SPDX-License-Identifier: AGPL-3.0-or-later
#include "game.h"
#include "synth_struct.h"
#include "midi_table.h"

#define BPM 132
/* Dm, Bb, F, C: 4 notes of arpeggio each (MIDI), and the bass root. */
static const unsigned char ARP[4][4] = { {62, 65, 69, 74}, {58, 62, 65, 70}, {65, 69, 72, 77}, {60, 64, 67, 72} };
static const unsigned char BASS[4] = { 38, 34, 41, 36 };
static const unsigned char PAT[8] = { 0, 1, 2, 3, 2, 1, 2, 3 };

int gd_synth_size(void) { return (int)sizeof(struct GdSynth); }
void gd_synth_reset(GdSynth *s, int rate) {
    s->rate = rate; s->sps = rate * 15 / BPM; s->pos = 0;
    s->lead_ph = s->bass_ph = s->sfx_ph = 0; s->noise = 0x2545F491u; s->sfx = 0; s->sfx_t = 0; s->sfx_len = 0;
}
int gd_synth_loop_samples(const GdSynth *s) { return s->sps * 32; }
void gd_synth_sfx(GdSynth *s, int sfx) {
    s->sfx = sfx; s->sfx_t = 0; s->sfx_ph = 0;
    s->sfx_len = sfx == GD_SFX_HIT ? s->rate * 3 / 10 : sfx == GD_SFX_START ? s->rate / 4 : s->rate * 13 / 100;
}
static uint32_t inc(const GdSynth *s, int f16) { return (uint32_t)(((uint64_t)f16 << 28) / (uint64_t)s->rate); }

void gd_synth_mix(GdSynth *s, int16_t *out, int n, int music_on) {
    int loop = s->sps * 32;
    for (int i = 0; i < n; i++) {
        int mix = 0;
        if (music_on) {
            int step = s->pos / s->sps, ps = s->pos % s->sps, chord = step / 8, sub = step % 8;
            if (ps == 0) s->lead_ph = 0;
            int lead_f = gd_midi16[ARP[chord][PAT[sub]]];
            if (ps == 0) s->lead_inc = inc(s, lead_f);
            s->lead_ph += s->lead_inc;
            int env = (s->sps - ps) * 256 / s->sps;                     /* linear decay to zero at the step end */
            int sq = (s->lead_ph >> 30) == 0 ? 1 : -1;
            mix += sq * 1700 * env / 256;
            int bstep = step % 4, bs = bstep * s->sps + ps;              /* bass: one note every 4 steps */
            if (bstep == 0 && ps == 0) s->bass_ph = 0;
            if (ps == 0) s->bass_inc = inc(s, gd_midi16[BASS[chord]]);
            s->bass_ph += s->bass_inc;
            uint32_t u = s->bass_ph >> 16;
            int tri = u < 32768 ? (int)u * 2 - 32768 : (int)(65535 - u) * 2 - 32768;
            int benv = (4 * s->sps - bs) * 256 / (4 * s->sps);
            mix += (tri >> 3) * benv / 256 * 6 / 5;
            s->noise = s->noise * 1664525u + 1013904223u;
            if ((sub & 1) && ps < s->sps / 3) mix += (int)((s->noise >> 24) & 255) * (s->sps / 3 - ps) / (s->sps / 3) * 3 - 380;
            s->pos++; if (s->pos >= loop) s->pos = 0;
        }
        if (s->sfx) {
            int t = s->sfx_t, e = (s->sfx_len - t) * 256 / s->sfx_len, v = 0;
            if (s->sfx == GD_SFX_PICK) { if (t == 0 || t == s->sfx_len / 2) s->sfx_inc = inc(s, t == 0 ? gd_midi16[84] : gd_midi16[91]); s->sfx_ph += s->sfx_inc; v = ((s->sfx_ph >> 31) ? 1 : -1) * 3000 * e / 256; }
            else if (s->sfx == GD_SFX_HIT) { s->noise = s->noise * 1664525u + 1013904223u; if ((t & 63) == 0) s->sfx_inc = inc(s, gd_midi16[50] - t * 4); s->sfx_ph += s->sfx_inc; v = (((s->noise >> 28) & 1) ? 1 : -1) * 2400 * e / 256 + (((s->sfx_ph >> 31) ? 1 : -1) * 1800 * e / 256); }
            else { int q = t * 3 / s->sfx_len; if (t == 0 || t == s->sfx_len / 3 || t == s->sfx_len * 2 / 3) s->sfx_inc = inc(s, gd_midi16[(q == 0 ? 72 : q == 1 ? 76 : 79)]); s->sfx_ph += s->sfx_inc; v = ((s->sfx_ph >> 30) == 0 ? 1 : -1) * 2800 * e / 256; }
            mix += v;
            if (++s->sfx_t >= s->sfx_len) s->sfx = 0;
        }
        if (mix > 32000) mix = 32000;
        if (mix < -32000) mix = -32000;
        out[i] = (int16_t)mix;
    }
}
