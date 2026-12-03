/* SPDX-License-Identifier: AGPL-3.0-or-later */
/* RetroAchievements shim over rcheevos' rc_client (MIT). Part of parlor-host's C ABI.
 *
 * Threading: phra_do_frame/phra_idle/phra_reset/phra_progress_* belong to the emulation thread;
 * everything else (login, load, getters, phra_poll_event, phra_http_complete) may be called from any
 * thread. rc_client serialises itself internally. No network happens here: the host app performs
 * each request in its http callback (any thread) and answers with phra_http_complete.
 */
#ifndef PARLOR_RA_H
#define PARLOR_RA_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct PHCore PHCore;
typedef struct PHRA PHRA;

/* Called when rcheevos wants an HTTP request. POST (form-urlencoded) when post_data != NULL, else GET.
 * Strings are only valid during the call. Answer later with phra_http_complete(req_id, ...). */
typedef void (*phra_http_fn)(void *userdata, uint64_t req_id, const char *url, const char *post_data);

enum {
  PHRA_EV_NONE = 0,
  PHRA_EV_LOGIN,                /* result (0 ok), title=display name, text=token (ok) or error, points=score */
  PHRA_EV_LOAD_GAME,            /* result (0 ok), id=game id, title, text=error, url=badge */
  PHRA_EV_ACHIEVEMENT,          /* id, title, text=description, points, url=badge, a=type, b=rarity*100 */
  PHRA_EV_LEADERBOARD_STARTED,  /* id, title, text=description */
  PHRA_EV_LEADERBOARD_FAILED,
  PHRA_EV_LEADERBOARD_SUBMITTED,
  PHRA_EV_SCOREBOARD,           /* id, a=new rank, b=entries, title=submitted score, text=best score */
  PHRA_EV_TRACKER_SHOW,         /* id, text=display */
  PHRA_EV_TRACKER_UPDATE,
  PHRA_EV_TRACKER_HIDE,
  PHRA_EV_CHALLENGE_SHOW,       /* id, title, url=badge */
  PHRA_EV_CHALLENGE_HIDE,
  PHRA_EV_PROGRESS_SHOW,        /* id, title, text=progress, url=badge */
  PHRA_EV_PROGRESS_UPDATE,
  PHRA_EV_PROGRESS_HIDE,
  PHRA_EV_RESET,                /* hardcore was enabled: reset the emulated system */
  PHRA_EV_GAME_COMPLETED,       /* title=game title */
  PHRA_EV_SERVER_ERROR,         /* text=message */
  PHRA_EV_DISCONNECTED,         /* unlocks are queued until the server is reachable again */
  PHRA_EV_RECONNECTED,
  PHRA_EV_LEADERBOARD_ENTRIES   /* fetch finished: id=leaderboard, result; read with phra_leaderboard_entry */
};

typedef struct {
  uint32_t type, id, points, a, b;
  int32_t result;
  char title[96];
  char text[192];
  char url[160];
} PHRAEvent;

typedef struct {
  uint32_t id, points, state, bucket, unlocked, type;
  float rarity, rarity_hardcore, measured_percent;
  int64_t unlock_time;
  char title[96], description[192], progress[24], badge_url[160];
} PHRAAchievement;

typedef struct {
  uint32_t id, format, state, lower_is_better;
  char title[96], description[192];
} PHRALeaderboard;

typedef struct {
  uint32_t rank;
  int64_t submitted;
  char user[48], display[32];
} PHRALeaderboardEntry;

typedef struct {
  uint32_t id, num_core, num_unlocked, num_unsupported, points_core, points_unlocked;
  int has_rich_presence, has_leaderboards;
  char title[128], badge_url[160];
} PHRAGame;

typedef struct {
  uint32_t score, score_softcore;
  char display_name[48], username[48], avatar_url[160];
} PHRAUser;

PHRA *phra_create(phra_http_fn http, void *userdata);
void phra_destroy(PHRA *);
/* "rcheevos/11.6" style clause to append to the app's User-Agent. */
size_t phra_user_agent_clause(PHRA *, char *buf, size_t cap);
/* Test hook / self-hosted server: host like "https://retroachievements.org". NULL resets. */
void phra_set_host(PHRA *, const char *host);

void phra_http_complete(PHRA *, uint64_t req_id, int http_status, const uint8_t *body, size_t len);
int phra_poll_event(PHRA *, PHRAEvent *out); /* 1 if an event was returned */

void phra_login_password(PHRA *, const char *user, const char *password); /* result arrives as PHRA_EV_LOGIN; token in the event */
void phra_login_token(PHRA *, const char *user, const char *token);
void phra_logout(PHRA *);
int phra_user(PHRA *, PHRAUser *out); /* 1 if logged in */

/* Attach the open core (for memory reads), identify + load. data may be NULL for disc images (path is read). */
void phra_load_game(PHRA *, PHCore *core, uint32_t console_id, const char *path, const uint8_t *data, size_t len);
void phra_unload_game(PHRA *);
int phra_game(PHRA *, PHRAGame *out); /* 1 if a game is loaded */

void phra_set_hardcore(PHRA *, int enabled);
int phra_hardcore(PHRA *);
void phra_do_frame(PHRA *);
void phra_idle(PHRA *);
void phra_reset(PHRA *);
int phra_can_pause(PHRA *, uint32_t *frames_remaining);

uint32_t phra_snapshot_achievements(PHRA *);
int phra_achievement_at(PHRA *, uint32_t index, PHRAAchievement *out);
uint32_t phra_snapshot_leaderboards(PHRA *);
int phra_leaderboard_at(PHRA *, uint32_t index, PHRALeaderboard *out);
void phra_fetch_leaderboard(PHRA *, uint32_t id, uint32_t count);
uint32_t phra_leaderboard_entry_count(PHRA *);
int phra_leaderboard_entry(PHRA *, uint32_t index, PHRALeaderboardEntry *out);
size_t phra_rich_presence(PHRA *, char *buf, size_t cap);

size_t phra_progress_size(PHRA *);
int phra_progress_serialize(PHRA *, uint8_t *buf, size_t cap); /* 1 ok */
int phra_progress_deserialize(PHRA *, const uint8_t *buf, size_t len);

/* rcheevos' per-core rules. Returns 1 if allowed. */
int phra_is_system_allowed(const char *core_name, uint32_t console_id);
int phra_is_setting_allowed(const char *core_name, const char *key, const char *value);

/* Implemented by parlor-host (Rust), consumed by the shim for memory reads. */
const void *ph_core_memory_map(PHCore *);                                  /* struct retro_memory_map* or NULL */
void ph_core_memory(PHCore *, unsigned id, uint8_t **data, size_t *size);  /* retro_get_memory_data/size */

#ifdef __cplusplus
}
#endif
#endif
