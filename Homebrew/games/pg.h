// SPDX-License-Identifier: AGPL-3.0-or-later
// Parlor game kit: the tiny interface between one portable-C game (moonlap.c, tidebeat.c, dimmer.c, fizzpop.c) and a
// console's platform layer. Each console build links exactly one game. Integer maths only; the platform provides a
// 16-bit framebuffer, input and audio.
#ifndef PARLOR_PG_H
#define PARLOR_PG_H
#include <stdint.h>

#define PG_LEFT  1
#define PG_RIGHT 2
#define PG_UP    4
#define PG_DOWN  8
#define PG_A     16
#define PG_B     32
#define PG_START 64

typedef struct {
    unsigned pressed;      /* PG_* bits that went down this tick */
    unsigned held;         /* PG_* bits currently down */
    int tx, ty, tdown;     /* touch / stylus position in framebuffer pixels, and whether it is down */
} PgIn;

enum { PG_SFX_NONE = 0, PG_SFX_PICK, PG_SFX_HIT, PG_SFX_START };

/* implemented by the game */
void pg_init(int w, int h);
void pg_update(const PgIn *in);                 /* one 60 Hz tick */
void pg_draw(uint16_t *fb, int pitch);          /* renders the whole frame (16 bit pixels) */
int  pg_take_sfx(void);                         /* effect raised by the last update, cleared on read */
/* optional second screen (the DS top screen): fizzpop.c renders it into a second 16 bit buffer of the same size */
int  pg_draw_top(uint16_t *fb, int pitch);

/* music and effect description: every game has its own key, tempo and timbre */
typedef struct {
    int bpm;
    unsigned char arp[4][4];       /* four chords of four MIDI notes */
    unsigned char bass[4];         /* bass root per chord */
    unsigned char pat[8];          /* arpeggio index per sixteenth step (8 steps per chord) */
    int wave;                      /* lead: 0 square, 1 narrow pulse, 2 triangle, 3 saw */
    int lead_vol, bass_vol, noise_vol, noise_mask;   /* noise on steps where (step & noise_mask) == noise_mask */
    unsigned char sfx_pick[2], sfx_hit, sfx_start[3];
} PgScore;
extern const PgScore pg_score;

/* software synth (mono, signed 16 bit); the music is a pure function of the sample position so it loops cleanly */
typedef struct PgSynth {
    int rate, sps, pos;
    uint32_t lead_ph, bass_ph, sfx_ph, noise, lead_inc, bass_inc, sfx_inc;
    int sfx, sfx_t, sfx_len;
} PgSynth;
void pg_synth_reset(PgSynth *s, int rate);
int  pg_synth_loop_samples(const PgSynth *s);
void pg_synth_sfx(PgSynth *s, int sfx);
void pg_synth_mix(PgSynth *s, int16_t *out, int n, int music_on);
#endif
