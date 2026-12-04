// SPDX-License-Identifier: AGPL-3.0-or-later
#include "pg.h"
#include "midi_table.h"

void pg_synth_reset(PgSynth *s, int rate) {
    s->rate = rate; s->sps = rate * 15 / pg_score.bpm; s->pos = 0;
    s->lead_ph = s->bass_ph = s->sfx_ph = 0; s->noise = 0x2545F491u; s->sfx = 0; s->sfx_t = 0; s->sfx_len = 0;
}
int pg_synth_loop_samples(const PgSynth *s) { return s->sps * 32; }
void pg_synth_sfx(PgSynth *s, int sfx) {
    s->sfx = sfx; s->sfx_t = 0; s->sfx_ph = 0;
    s->sfx_len = sfx == PG_SFX_HIT ? s->rate * 3 / 10 : sfx == PG_SFX_START ? s->rate / 4 : s->rate * 13 / 100;
}
static uint32_t inc(const PgSynth *s, int f16) { return (uint32_t)(((uint64_t)f16 << 28) / (uint64_t)s->rate); }

static int lead_wave(int wave, uint32_t ph) {          /* -1..1 scaled to +-256 */
    switch (wave) {
    case 0: return (ph >> 31) ? 256 : -256;
    case 1: return (ph >> 30) == 0 ? 256 : -256;
    case 2: { uint32_t u = ph >> 16; return (u < 32768 ? (int)u * 2 - 32768 : (int)(65535 - u) * 2 - 32768) >> 7; }
    default: return (int)(ph >> 23) - 256;
    }
}

void pg_synth_mix(PgSynth *s, int16_t *out, int n, int music_on) {
    const PgScore *sc = &pg_score;
    int loop = s->sps * 32;
    for (int i = 0; i < n; i++) {
        int mix = 0;
        if (music_on) {
            int step = s->pos / s->sps, ps = s->pos % s->sps, chord = step / 8, sub = step % 8;
            if (ps == 0) { s->lead_ph = 0; s->lead_inc = inc(s, gd_midi16[sc->arp[chord][sc->pat[sub]]]); }
            s->lead_ph += s->lead_inc;
            int env = (s->sps - ps) * 256 / s->sps;
            mix += lead_wave(sc->wave, s->lead_ph) * sc->lead_vol * env / 65536;
            int bstep = step % 4, bs = bstep * s->sps + ps;
            if (bstep == 0 && ps == 0) s->bass_ph = 0;
            if (ps == 0) s->bass_inc = inc(s, gd_midi16[sc->bass[chord]]);
            s->bass_ph += s->bass_inc;
            uint32_t u = s->bass_ph >> 16;
            int tri = u < 32768 ? (int)u * 2 - 32768 : (int)(65535 - u) * 2 - 32768;
            int benv = (4 * s->sps - bs) * 256 / (4 * s->sps);
            mix += (tri >> 8) * sc->bass_vol * benv / 65536;
            s->noise = s->noise * 1664525u + 1013904223u;
            if ((sub & sc->noise_mask) == sc->noise_mask && ps < s->sps / 3)
                mix += ((int)((s->noise >> 24) & 255) - 128) * sc->noise_vol * (s->sps / 3 - ps) / (s->sps / 3) / 128;
            s->pos++; if (s->pos >= loop) s->pos = 0;
        }
        if (s->sfx) {
            int t = s->sfx_t, e = (s->sfx_len - t) * 256 / s->sfx_len, v = 0;
            if (s->sfx == PG_SFX_PICK) { if (t == 0 || t == s->sfx_len / 2) s->sfx_inc = inc(s, gd_midi16[sc->sfx_pick[t == 0 ? 0 : 1]]); s->sfx_ph += s->sfx_inc; v = ((s->sfx_ph >> 31) ? 1 : -1) * 3000 * e / 256; }
            else if (s->sfx == PG_SFX_HIT) { s->noise = s->noise * 1664525u + 1013904223u; if ((t & 63) == 0) s->sfx_inc = inc(s, gd_midi16[sc->sfx_hit] - t * 4); s->sfx_ph += s->sfx_inc; v = (((s->noise >> 28) & 1) ? 1 : -1) * 2400 * e / 256 + (((s->sfx_ph >> 31) ? 1 : -1) * 1800 * e / 256); }
            else { int q = t * 3 / s->sfx_len; if (t == 0 || t == s->sfx_len / 3 || t == s->sfx_len * 2 / 3) s->sfx_inc = inc(s, gd_midi16[sc->sfx_start[q > 2 ? 2 : q]]); s->sfx_ph += s->sfx_inc; v = ((s->sfx_ph >> 30) == 0 ? 1 : -1) * 2800 * e / 256; }
            mix += v;
            if (++s->sfx_t >= s->sfx_len) s->sfx = 0;
        }
        if (mix > 32000) mix = 32000;
        if (mix < -32000) mix = -32000;
        out[i] = (int16_t)mix;
    }
}
