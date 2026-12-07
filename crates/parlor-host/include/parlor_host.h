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
/* Rumble (RETRO_ENVIRONMENT_GET_RUMBLE_INTERFACE): what the core wants port's motors to do now, strong << 16 | weak. */
uint32_t ph_rumble(PHCore *, uint32_t port);
/* Controller types the core declared for a port, JSON [{"name","id"}] (free with ph_string_free), and plugging one in after ph_load. */
char *ph_controller_types(PHCore *, uint32_t port);
int ph_set_port_device(PHCore *, uint32_t port, uint32_t device);
/* Absolute pointer / touch (libretro RETRO_DEVICE_POINTER): x,y in -32767..32767 across the whole video frame, pressed 0/1. */
void ph_set_pointer(PHCore *, int16_t x, int16_t y, int pressed);
void ph_set_option(PHCore *, const char *key, const char *value);
/* Remote play: force the core's deterministic configuration (fixed clock, no turbo, fixed power-on seed). Call before ph_load. Idempotent. */
void ph_enter_netplay_mode(PHCore *);
/* Core options as the core declares them (v0/v1/v2, visibility, categories). Strings returned: free with ph_string_free.
 * JSON: {"format","dynamic","categories":[{key,desc,info}],"options":[{key,desc,info,category,default,value,
 *        values:[{value,label}],visible,apply:"unknown|live|restart"}]}. The app owns saved values and pushes them with ph_set_option. */
char *ph_options_json(PHCore *);
int ph_options_changed(PHCore *);                          /* 1 once after the catalog, a visibility or an apply state changed */
char *ph_option_get(PHCore *, const char *key);             /* NULL if unknown */
int ph_option_reset(PHCore *, const char *key);             /* drop the app's value: back to the core default; 1 if one was set */
size_t ph_serialize_size(PHCore *);
size_t ph_serialize(PHCore *, uint8_t *buf, size_t cap);
int ph_unserialize(PHCore *, const uint8_t *buf, size_t len);
/* Rewind (src/rewind.rs). Two tiers: a fine one (a state every fine_interval frames, hold-to-rewind) and a coarse one (a keyframe every
 * coarse_interval frames, jump back N seconds), both XOR-delta + zero-run compressed inside one byte budget. 0 interval = tier off;
 * 0 budget = rewind off. ph_run captures; load/reset/disc change drop the history. Call configure after ph_load. */
void ph_rewind_configure(PHCore *, uint32_t fine_interval, uint32_t coarse_interval, size_t budget_bytes, uint32_t fine_percent, uint64_t fine_max_frames, uint64_t coarse_max_frames);
void ph_rewind_set_blocked(PHCore *, int blocked); /* hardcore / remote play: no capture, no steps; blocking drops the history */
void ph_rewind_clear(PHCore *);                    /* memory pressure */
size_t ph_rewind_stats(PHCore *, double *coarse_seconds, double *fine_seconds); /* returns bytes in use; either pointer may be NULL */
int ph_rewind_available(PHCore *);                 /* 1: hold-to-rewind has history */
int ph_rewind_step(PHCore *, uint32_t steps);      /* call INSTEAD of ph_run while held; 1 = picture moved, 0 = at the oldest point */
int ph_rewind_end(PHCore *);                       /* released: resume from the reached point; 1 if a rewind was running */
uint64_t ph_rewind_jump(PHCore *, uint64_t frames); /* frames actually jumped; 0 = nothing older */
size_t ph_sram_size(PHCore *);
size_t ph_sram_read(PHCore *, uint8_t *buf, size_t cap);
void ph_sram_write(PHCore *, const uint8_t *buf, size_t len);
void ph_core_info(PHCore *, char *name, size_t name_cap, char *exts, size_t exts_cap);
int ph_shutdown_requested(PHCore *);
int ph_core_need_fullpath(PHCore *);
/* Disc swapping through the libretro disk-control interface (multi-disc games). */
uint32_t ph_disc_count(PHCore *);      /* 0 = core has no disk control */
uint32_t ph_disc_index(PHCore *);
int ph_disc_set(PHCore *, uint32_t index); /* eject, select, insert; 1 = ok */

/* Cheats (src/cheats.rs). Strings returned are heap-allocated: free with ph_string_free. */
char *ph_cht_parse(const char *text);                                              /* JSON [{desc,code,enabled}] */
char *ph_cheat_analyze(PHCore *, const char *system, const char *code);            /* JSON {valid,format,mode,error} */
int ph_cheat_set(PHCore *, unsigned index, int enabled, const char *system, const char *code); /* 1 core, 2 poke, 0 none */
int ph_cheat_set_poke(PHCore *, unsigned index, int enabled, const char *system, const char *code); /* never uses retro_cheat_set */
void ph_cheat_clear(PHCore *);
void ph_string_free(char *);

/* ---- netplay (parlor-netplay; sans-IO: the app owns the relay socket) ----------------------
 * config JSON: {"slots":2,"local":[0],"host":0,"spectator":false,"delay":2,"maxpred":12,
 *               "hash_interval":30,"join":false,"auto_resync":true}
 * Messages are JSON text for Tether relay `msg` payloads ({"k":"np",...}); see docs/NETPLAY.md. */
typedef struct PNSession PNSession;
PNSession *pn_new(const char *config_json); /* NULL on bad config (ph_last_error) */
void pn_free(PNSession *);
/* 1 advanced a frame, 0 stalled (waiting for remote input), 2 waiting for host state, -1 failed. */
int pn_tick(PNSession *, PHCore *, const uint16_t *local_masks, size_t n_local, uint64_t now_ms);
void pn_handle(PNSession *, int64_t from_peer, const char *text, size_t len, uint64_t now_ms);
/* Next outgoing message: returns length, 0 if none, or required capacity if buf too small. *to = -1 broadcast. */
size_t pn_next_out(PNSession *, uint64_t now_ms, int64_t *to, char *buf, size_t cap);
/* Status JSON (drains events); returns length+1 (call with cap too small to size the buffer). */
size_t pn_status(PNSession *, char *buf, size_t cap);
double pn_time_scale(PNSession *); /* frame-period multiplier, >= 1.0 */
/* 0 = core is on the netplay allow-list; else 1 and a user-facing reason in buf. */
int pn_check_core(const char *core_id, int cross_platform, char *buf, size_t cap);
/* Same, for one game: also refuses a system the core is not cleared for (system_id = library id such as "gba"; NULL = core only). */
int pn_check_content(const char *core_id, const char *system_id, int cross_platform, char *buf, size_t cap);
/* Same, for a table of mixed devices: platforms_csv = "macos-arm64,ios-arm64,..." (one per player). One kind of device is the plain check; a mix needs proven cross-platform parity. */
int pn_check_peers(const char *core_id, const char *system_id, const char *platforms_csv, char *buf, size_t cap);
/* Controllers (seats) the core offers for remote play, 1...4. */
int pn_core_max_players(const char *core_id);

/* ---- mirror (parlor-mirror; platform-independent sync folder, see docs/MIRROR.md) ------------
 * JSON in/out. Strings returned: free with pm_free_string. Byte buffers: pm_free_bytes(ptr, len). Errors: pm_last_error(). */
typedef struct PMHandle PMHandle;
char *pm_last_error(void);
void pm_free_string(char *);
void pm_free_bytes(uint8_t *, size_t);
PMHandle *pm_open(const char *root, const char *cfg_json);
void pm_close(PMHandle *);
char *pm_refresh(PMHandle *);
char *pm_heads(PMHandle *);
char *pm_put(PMHandle *, const char *meta_json, const uint8_t *data, size_t len);
char *pm_delete(PMHandle *, const char *item);
int pm_read(PMHandle *, const char *item, uint8_t **out, size_t *out_len); /* 0 ok, 2 not downloaded yet */
int pm_part_has(PMHandle *, const char *name);
int pm_part_put(PMHandle *, const char *name, const uint8_t *data, size_t len);
int pm_part_get(PMHandle *, const char *name, uint8_t **out, size_t *out_len);
int pm_compact(PMHandle *);
int pm_gc(PMHandle *, int64_t grace_ms);
char *pm_verify(PMHandle *);

/* ---- remote seat (parlor-remote; WebRTC host for browser guests, docs/REMOTE-SEAT.md) -------
 * One engine, N guests (<= 7). The app encodes once and pushes the same H.264 (Annex-B access unit) and Opus packets
 * for everyone; signalling (SDP) rides the Tether relay and is done by the app. Events are JSON lines:
 * {"e":"state","g":1,"s":"connected"} {"e":"key","g":1} {"e":"data","g":1,"ch":"in","d":"..."} {"e":"channel",...}
 * {"e":"stats","g":1,"rtt_ms":12,"loss":0.0,"bwe_kbps":4000,"tx_kbps":900} {"e":"bwe","g":1,"kbps":4000} {"e":"gone","g":1}
 * Strings returned (pr_accept, pr_info) are freed with pr_string_free. */
typedef struct PRRemote PRRemote;
PRRemote *pr_new(const char *config_json); /* {"port":0,"loopback":false,"start_kbps":2000,"stun":["host:port"]} */
void pr_free(PRRemote *);
char *pr_accept(PRRemote *, uint32_t guest, const char *offer_sdp, char *error_out, size_t cap); /* answer SDP or NULL */
void pr_remove(PRRemote *, uint32_t guest);
void pr_push_video(PRRemote *, const uint8_t *annexb, size_t len, uint64_t pts_us);
void pr_push_audio(PRRemote *, const uint8_t *opus, size_t len, uint64_t pts_us);
void pr_send_text(PRRemote *, uint32_t guest /* UINT32_MAX = all */, const char *chan /* "ctl" | "in" */, const char *text);
size_t pr_poll_event(PRRemote *, char *buf, size_t cap);
char *pr_info(PRRemote *);
void pr_string_free(char *);

#ifdef __cplusplus
}
#endif
#endif
