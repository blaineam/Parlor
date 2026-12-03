// SPDX-License-Identifier: AGPL-3.0-or-later
// C ABI of parlor-host (libretro frontend). Hand-maintained; keep in sync with src/ffi.rs.
#ifndef PARLOR_HOST_H
#define PARLOR_HOST_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct PHCore PHCore;
#include "../csrc/parlor_ra.h"

typedef struct {
  uint32_t base_w, base_h, max_w, max_h;
  float aspect;
  double fps;
  double sample_rate;
} PHAvInfo;

typedef struct {
  const uint8_t *bgra; /* straight BGRA8, alpha 255 */
  uint32_t width, height, stride;
  uint64_t seq;
} PHFrame;

/* Joypad bits follow RETRO_DEVICE_ID_JOYPAD_*: B=0 Y=1 SELECT=2 START=3 UP=4 DOWN=5 LEFT=6 RIGHT=7 A=8 X=9 L=10 R=11 L2=12 R2=13 L3=14 R3=15 */

PHCore *ph_open(const char *core_path, const char *system_dir, const char *save_dir);
size_t ph_last_error(char *buf, size_t cap);
int ph_load(PHCore *, const char *path, const uint8_t *data, size_t len); /* 0 = ok; NULL/0 data for no-game cores */
void ph_close(PHCore *);
void ph_av_info(PHCore *, PHAvInfo *out);
void ph_run(PHCore *);
void ph_reset(PHCore *);
int ph_get_frame(PHCore *, uint64_t last_seq, PHFrame *out);
size_t ph_audio_read(PHCore *, int16_t *out, size_t frames); /* interleaved stereo */
uint64_t ph_audio_total(PHCore *);
void ph_set_input(PHCore *, uint32_t port, uint16_t mask, int16_t lx, int16_t ly, int16_t rx, int16_t ry);
void ph_set_option(PHCore *, const char *key, const char *value);
size_t ph_serialize_size(PHCore *);
size_t ph_serialize(PHCore *, uint8_t *buf, size_t cap);
int ph_unserialize(PHCore *, const uint8_t *buf, size_t len);
size_t ph_sram_size(PHCore *);
size_t ph_sram_read(PHCore *, uint8_t *buf, size_t cap);
void ph_sram_write(PHCore *, const uint8_t *buf, size_t len);
void ph_core_info(PHCore *, char *name, size_t name_cap, char *exts, size_t exts_cap);
int ph_shutdown_requested(PHCore *);
int ph_core_need_fullpath(PHCore *);

/* Cheats (src/cheats.rs). Strings returned are heap-allocated: free with ph_string_free. */
char *ph_cht_parse(const char *text);                                              /* JSON [{desc,code,enabled}] */
char *ph_cheat_analyze(PHCore *, const char *system, const char *code);            /* JSON {valid,format,mode,error} */
int ph_cheat_set(PHCore *, unsigned index, int enabled, const char *system, const char *code); /* 1 core, 2 poke, 0 none */
int ph_cheat_set_poke(PHCore *, unsigned index, int enabled, const char *system, const char *code); /* never uses retro_cheat_set */
void ph_cheat_clear(PHCore *);
void ph_string_free(char *);

#ifdef __cplusplus
}
#endif
#endif
