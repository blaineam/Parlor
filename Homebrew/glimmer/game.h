// SPDX-License-Identifier: AGPL-3.0-or-later
// Glimmer Dash: a tiny original lane-runner shared by the Parlor N64, PlayStation, PSP and DS homebrew builds.
// Portable C with integer maths only. The platform layer provides a 16-bit framebuffer, input bits and audio.
#ifndef GLIMMER_GAME_H
#define GLIMMER_GAME_H
#include <stdint.h>

#define GD_IN_LEFT  1
#define GD_IN_RIGHT 2
#define GD_IN_START 4

enum { GD_SFX_NONE = 0, GD_SFX_PICK, GD_SFX_HIT, GD_SFX_START };

/* Call once with the framebuffer size (e.g. 320x240). */
void gd_init(int w, int h);
/* One 60 Hz tick. `pressed` holds the edge-triggered GD_IN_* bits for this tick. */
void gd_update(unsigned pressed);
/* Renders the whole frame into fb (16 bit pixels, `pitch` pixels per row). */
void gd_draw(uint16_t *fb, int pitch);
/* Sound effect raised by the last gd_update (GD_SFX_*), cleared on read. */
int gd_take_sfx(void);

/* Software synth (mono, signed 16 bit). Music is a pure function of the sample position so it loops cleanly. */
typedef struct GdSynth GdSynth;
int  gd_synth_size(void);
void gd_synth_reset(GdSynth *s, int rate);
int  gd_synth_loop_samples(const GdSynth *s);          /* length of the music loop in samples */
void gd_synth_sfx(GdSynth *s, int sfx);
void gd_synth_mix(GdSynth *s, int16_t *out, int n, int music_on);

#endif
