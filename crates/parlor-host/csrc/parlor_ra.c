/* SPDX-License-Identifier: AGPL-3.0-or-later */
#include "parlor_ra.h"

#ifdef _WIN32
/* The only pthread feature used is a plain mutex: map it to a Win32 critical section. */
#include <windows.h>
typedef CRITICAL_SECTION pthread_mutex_t;
#define pthread_mutex_init(m, a) (InitializeCriticalSection(m), 0)
#define pthread_mutex_lock(m) EnterCriticalSection(m)
#define pthread_mutex_unlock(m) LeaveCriticalSection(m)
#define pthread_mutex_destroy(m) DeleteCriticalSection(m)
#else
#include <pthread.h>
#endif
#include <stdlib.h>
#include <string.h>

#include "libretro.h"
#include "rc_client.h"
#include "rc_consoles.h"
#include "rc_hash.h"
#include "rc_libretro.h"

#define QUEUE_CAP 256
#define MAX_LB_ENTRIES 50

typedef struct pending_s {
  uint64_t id;
  rc_client_server_callback_t callback;
  void *callback_data;
  struct pending_s *next;
} pending_t;

struct PHRA {
  rc_client_t *client;
  phra_http_fn http;
  void *http_ud;
  pthread_mutex_t lock; /* queue, pending list, snapshots */
  uint64_t next_req;
  pending_t *pending;

  PHRAEvent queue[QUEUE_CAP];
  uint32_t q_head, q_count;

  PHCore *core;
  uint32_t console_id;
  rc_libretro_memory_regions_t regions;
  int regions_ready;

  rc_client_achievement_list_t *ach_list;
  rc_client_leaderboard_list_t *lb_list;
  PHRALeaderboardEntry entries[MAX_LB_ENTRIES];
  uint32_t entry_count;
};

static void copy_str(char *dst, size_t cap, const char *src) {
  if (!cap) return;
  if (!src) src = "";
  size_t n = strlen(src);
  if (n >= cap) n = cap - 1;
  memcpy(dst, src, n);
  dst[n] = 0;
}

static void push(PHRA *ra, const PHRAEvent *ev) {
  pthread_mutex_lock(&ra->lock);
  if (ra->q_count < QUEUE_CAP) {
    ra->queue[(ra->q_head + ra->q_count) % QUEUE_CAP] = *ev;
    ra->q_count++;
  } /* else: drop; a UI that stops polling must not grow memory without bound */
  pthread_mutex_unlock(&ra->lock);
}

static PHRAEvent blank(uint32_t type) {
  PHRAEvent e;
  memset(&e, 0, sizeof e);
  e.type = type;
  return e;
}

/* ---- memory ---- */

/* One core per process (libretro globals); set just before regions init. */
static PHCore *phra_current_core_ = NULL;

static void core_memory_info(uint32_t id, rc_libretro_core_memory_info_t *info) {
  info->data = NULL;
  info->size = 0;
  if (phra_current_core_) ph_core_memory(phra_current_core_, id, &info->data, &info->size);
}

static uint32_t read_memory(uint32_t address, uint8_t *buffer, uint32_t num_bytes, rc_client_t *client) {
  PHRA *ra = (PHRA *)rc_client_get_userdata(client);
  if (!ra || !ra->core) return 0;
  if (!ra->regions_ready) {
    phra_current_core_ = ra->core;
    const struct retro_memory_map *mm = (const struct retro_memory_map *)ph_core_memory_map(ra->core);
    memset(&ra->regions, 0, sizeof ra->regions);
    rc_libretro_memory_init(&ra->regions, mm, core_memory_info, ra->console_id);
    ra->regions_ready = 1;
  }
  return rc_libretro_memory_read(&ra->regions, address, buffer, num_bytes);
}

/* ---- server ---- */

static void server_call(const rc_api_request_t *request, rc_client_server_callback_t callback, void *callback_data, rc_client_t *client) {
  PHRA *ra = (PHRA *)rc_client_get_userdata(client);
  pending_t *p = (pending_t *)calloc(1, sizeof *p);
  if (!p) {
    rc_api_server_response_t r = {"Out of memory", 13, RC_API_SERVER_RESPONSE_RETRYABLE_CLIENT_ERROR};
    callback(&r, callback_data);
    return;
  }
  p->callback = callback;
  p->callback_data = callback_data;
  pthread_mutex_lock(&ra->lock);
  p->id = ++ra->next_req;
  p->next = ra->pending;
  ra->pending = p;
  pthread_mutex_unlock(&ra->lock);
  ra->http(ra->http_ud, p->id, request->url, request->post_data);
}

void phra_http_complete(PHRA *ra, uint64_t req_id, int status, const uint8_t *body, size_t len) {
  if (!ra) return;
  pending_t *found = NULL;
  pthread_mutex_lock(&ra->lock);
  for (pending_t **pp = &ra->pending; *pp; pp = &(*pp)->next) {
    if ((*pp)->id == req_id) {
      found = *pp;
      *pp = found->next;
      break;
    }
  }
  pthread_mutex_unlock(&ra->lock);
  if (!found) return;
  rc_api_server_response_t r;
  if (status <= 0) {
    static const char msg[] = "Network unavailable";
    r.body = msg;
    r.body_length = sizeof msg - 1;
    r.http_status_code = RC_API_SERVER_RESPONSE_RETRYABLE_CLIENT_ERROR;
  } else {
    r.body = (const char *)body;
    r.body_length = len;
    r.http_status_code = status;
  }
  found->callback(&r, found->callback_data);
  free(found);
}

/* ---- events ---- */

static void fill_achievement(PHRAEvent *e, const rc_client_achievement_t *a) {
  e->id = a->id;
  e->points = a->points;
  e->a = a->type;
  e->b = (uint32_t)(a->rarity * 100.0f);
  copy_str(e->title, sizeof e->title, a->title);
  copy_str(e->text, sizeof e->text, a->description);
  rc_client_achievement_get_image_url(a, RC_CLIENT_ACHIEVEMENT_STATE_UNLOCKED, e->url, sizeof e->url);
}

static void on_event(const rc_client_event_t *ev, rc_client_t *client) {
  PHRA *ra = (PHRA *)rc_client_get_userdata(client);
  PHRAEvent e = blank(0);
  switch (ev->type) {
    case RC_CLIENT_EVENT_ACHIEVEMENT_TRIGGERED:
      e.type = PHRA_EV_ACHIEVEMENT;
      fill_achievement(&e, ev->achievement);
      break;
    case RC_CLIENT_EVENT_LEADERBOARD_STARTED:
    case RC_CLIENT_EVENT_LEADERBOARD_FAILED:
    case RC_CLIENT_EVENT_LEADERBOARD_SUBMITTED:
      e.type = ev->type == RC_CLIENT_EVENT_LEADERBOARD_STARTED ? PHRA_EV_LEADERBOARD_STARTED
               : ev->type == RC_CLIENT_EVENT_LEADERBOARD_FAILED ? PHRA_EV_LEADERBOARD_FAILED
                                                                : PHRA_EV_LEADERBOARD_SUBMITTED;
      e.id = ev->leaderboard->id;
      copy_str(e.title, sizeof e.title, ev->leaderboard->title);
      copy_str(e.text, sizeof e.text, ev->leaderboard->description);
      break;
    case RC_CLIENT_EVENT_LEADERBOARD_SCOREBOARD:
      e.type = PHRA_EV_SCOREBOARD;
      e.id = ev->leaderboard_scoreboard->leaderboard_id;
      e.a = ev->leaderboard_scoreboard->new_rank;
      e.b = ev->leaderboard_scoreboard->num_entries;
      copy_str(e.title, sizeof e.title, ev->leaderboard_scoreboard->submitted_score);
      copy_str(e.text, sizeof e.text, ev->leaderboard_scoreboard->best_score);
      break;
    case RC_CLIENT_EVENT_LEADERBOARD_TRACKER_SHOW:
    case RC_CLIENT_EVENT_LEADERBOARD_TRACKER_UPDATE:
    case RC_CLIENT_EVENT_LEADERBOARD_TRACKER_HIDE:
      e.type = ev->type == RC_CLIENT_EVENT_LEADERBOARD_TRACKER_SHOW ? PHRA_EV_TRACKER_SHOW
               : ev->type == RC_CLIENT_EVENT_LEADERBOARD_TRACKER_UPDATE ? PHRA_EV_TRACKER_UPDATE
                                                                        : PHRA_EV_TRACKER_HIDE;
      e.id = ev->leaderboard_tracker->id;
      copy_str(e.text, sizeof e.text, ev->leaderboard_tracker->display);
      break;
    case RC_CLIENT_EVENT_ACHIEVEMENT_CHALLENGE_INDICATOR_SHOW:
    case RC_CLIENT_EVENT_ACHIEVEMENT_CHALLENGE_INDICATOR_HIDE:
      e.type = ev->type == RC_CLIENT_EVENT_ACHIEVEMENT_CHALLENGE_INDICATOR_SHOW ? PHRA_EV_CHALLENGE_SHOW : PHRA_EV_CHALLENGE_HIDE;
      fill_achievement(&e, ev->achievement);
      break;
    case RC_CLIENT_EVENT_ACHIEVEMENT_PROGRESS_INDICATOR_SHOW:
    case RC_CLIENT_EVENT_ACHIEVEMENT_PROGRESS_INDICATOR_UPDATE:
    case RC_CLIENT_EVENT_ACHIEVEMENT_PROGRESS_INDICATOR_HIDE:
      e.type = ev->type == RC_CLIENT_EVENT_ACHIEVEMENT_PROGRESS_INDICATOR_SHOW ? PHRA_EV_PROGRESS_SHOW
               : ev->type == RC_CLIENT_EVENT_ACHIEVEMENT_PROGRESS_INDICATOR_UPDATE ? PHRA_EV_PROGRESS_UPDATE
                                                                                   : PHRA_EV_PROGRESS_HIDE;
      if (ev->achievement) {
        fill_achievement(&e, ev->achievement);
        copy_str(e.text, sizeof e.text, ev->achievement->measured_progress);
      }
      break;
    case RC_CLIENT_EVENT_RESET:
      e.type = PHRA_EV_RESET;
      break;
    case RC_CLIENT_EVENT_GAME_COMPLETED: {
      e.type = PHRA_EV_GAME_COMPLETED;
      const rc_client_game_t *g = rc_client_get_game_info(client);
      if (g) copy_str(e.title, sizeof e.title, g->title);
      break;
    }
    case RC_CLIENT_EVENT_SERVER_ERROR:
      e.type = PHRA_EV_SERVER_ERROR;
      copy_str(e.text, sizeof e.text, ev->server_error->error_message);
      copy_str(e.title, sizeof e.title, ev->server_error->api);
      break;
    case RC_CLIENT_EVENT_DISCONNECTED:
      e.type = PHRA_EV_DISCONNECTED;
      break;
    case RC_CLIENT_EVENT_RECONNECTED:
      e.type = PHRA_EV_RECONNECTED;
      break;
    default:
      return;
  }
  push(ra, &e);
}

int phra_poll_event(PHRA *ra, PHRAEvent *out) {
  if (!ra || !out) return 0;
  int got = 0;
  pthread_mutex_lock(&ra->lock);
  if (ra->q_count) {
    *out = ra->queue[ra->q_head];
    ra->q_head = (ra->q_head + 1) % QUEUE_CAP;
    ra->q_count--;
    got = 1;
  }
  pthread_mutex_unlock(&ra->lock);
  return got;
}

/* ---- lifecycle ---- */

PHRA *phra_create(phra_http_fn http, void *userdata) {
  PHRA *ra = (PHRA *)calloc(1, sizeof *ra);
  if (!ra) return NULL;
  pthread_mutex_init(&ra->lock, NULL);
  ra->http = http;
  ra->http_ud = userdata;
  ra->client = rc_client_create(read_memory, server_call);
  if (!ra->client) {
    free(ra);
    return NULL;
  }
  rc_client_set_userdata(ra->client, ra);
  rc_client_set_event_handler(ra->client, on_event);
  return ra;
}

static void free_lists(PHRA *ra) {
  if (ra->ach_list) rc_client_destroy_achievement_list(ra->ach_list);
  if (ra->lb_list) rc_client_destroy_leaderboard_list(ra->lb_list);
  ra->ach_list = NULL;
  ra->lb_list = NULL;
}

void phra_destroy(PHRA *ra) {
  if (!ra) return;
  rc_client_destroy(ra->client); /* unloads the game and aborts async work */
  free_lists(ra);
  if (ra->regions_ready) rc_libretro_memory_destroy(&ra->regions);
  pending_t *p = ra->pending;
  while (p) {
    pending_t *n = p->next;
    free(p);
    p = n;
  }
  pthread_mutex_destroy(&ra->lock);
  free(ra);
}

size_t phra_user_agent_clause(PHRA *ra, char *buf, size_t cap) { return ra ? rc_client_get_user_agent_clause(ra->client, buf, cap) : 0; }
void phra_set_host(PHRA *ra, const char *host) {
  if (ra) rc_client_set_host(ra->client, host);
}

/* ---- login ---- */

static void on_login(int result, const char *error, rc_client_t *client, void *ud) {
  PHRA *ra = (PHRA *)ud;
  PHRAEvent e = blank(PHRA_EV_LOGIN);
  e.result = result;
  if (result == RC_OK) {
    const rc_client_user_t *u = rc_client_get_user_info(client);
    if (u) {
      copy_str(e.title, sizeof e.title, u->display_name);
      copy_str(e.text, sizeof e.text, u->token);
      e.points = u->score;
    }
  } else {
    copy_str(e.text, sizeof e.text, error ? error : "Login failed");
  }
  push(ra, &e);
}

void phra_login_password(PHRA *ra, const char *user, const char *password) {
  if (ra) rc_client_begin_login_with_password(ra->client, user, password, on_login, ra);
}
void phra_login_token(PHRA *ra, const char *user, const char *token) {
  if (ra) rc_client_begin_login_with_token(ra->client, user, token, on_login, ra);
}
void phra_logout(PHRA *ra) {
  if (ra) rc_client_logout(ra->client);
}
int phra_user(PHRA *ra, PHRAUser *out) {
  if (!ra || !out) return 0;
  const rc_client_user_t *u = rc_client_get_user_info(ra->client);
  if (!u) return 0;
  memset(out, 0, sizeof *out);
  out->score = u->score;
  out->score_softcore = u->score_softcore;
  copy_str(out->display_name, sizeof out->display_name, u->display_name);
  copy_str(out->username, sizeof out->username, u->username);
  rc_client_user_get_image_url(u, out->avatar_url, sizeof out->avatar_url);
  return 1;
}

/* ---- game ---- */

static void on_load(int result, const char *error, rc_client_t *client, void *ud) {
  PHRA *ra = (PHRA *)ud;
  PHRAEvent e = blank(PHRA_EV_LOAD_GAME);
  e.result = result;
  if (result == RC_OK) {
    const rc_client_game_t *g = rc_client_get_game_info(client);
    if (g) {
      e.id = g->id;
      copy_str(e.title, sizeof e.title, g->title);
      rc_client_game_get_image_url(g, e.url, sizeof e.url);
    }
  } else {
    copy_str(e.text, sizeof e.text, error ? error : "Could not identify game");
  }
  push(ra, &e);
}

void phra_load_game(PHRA *ra, PHCore *core, uint32_t console_id, const char *path, const uint8_t *data, size_t len) {
  if (!ra) return;
  if (ra->regions_ready) {
    rc_libretro_memory_destroy(&ra->regions);
    ra->regions_ready = 0;
  }
  ra->core = core;
  ra->console_id = console_id;
  rc_client_begin_identify_and_load_game(ra->client, console_id, path, data, len, on_load, ra);
}

void phra_unload_game(PHRA *ra) {
  if (!ra) return;
  rc_client_unload_game(ra->client);
  free_lists(ra);
  if (ra->regions_ready) {
    rc_libretro_memory_destroy(&ra->regions);
    ra->regions_ready = 0;
  }
  ra->core = NULL;
}

int phra_game(PHRA *ra, PHRAGame *out) {
  if (!ra || !out || !rc_client_is_game_loaded(ra->client)) return 0;
  const rc_client_game_t *g = rc_client_get_game_info(ra->client);
  if (!g) return 0;
  rc_client_user_game_summary_t s;
  rc_client_get_user_game_summary(ra->client, &s);
  memset(out, 0, sizeof *out);
  out->id = g->id;
  out->num_core = s.num_core_achievements;
  out->num_unlocked = s.num_unlocked_achievements;
  out->num_unsupported = s.num_unsupported_achievements;
  out->points_core = s.points_core;
  out->points_unlocked = s.points_unlocked;
  out->has_rich_presence = rc_client_has_rich_presence(ra->client);
  out->has_leaderboards = rc_client_has_leaderboards(ra->client);
  copy_str(out->title, sizeof out->title, g->title);
  rc_client_game_get_image_url(g, out->badge_url, sizeof out->badge_url);
  return 1;
}

/* ---- frame ---- */

void phra_set_hardcore(PHRA *ra, int enabled) {
  if (ra) rc_client_set_hardcore_enabled(ra->client, enabled);
}
int phra_hardcore(PHRA *ra) { return ra ? rc_client_get_hardcore_enabled(ra->client) : 0; }
void phra_do_frame(PHRA *ra) {
  if (ra) rc_client_do_frame(ra->client);
}
void phra_idle(PHRA *ra) {
  if (ra) rc_client_idle(ra->client);
}
void phra_reset(PHRA *ra) {
  if (ra) rc_client_reset(ra->client);
}
int phra_can_pause(PHRA *ra, uint32_t *frames) { return ra ? rc_client_can_pause(ra->client, frames) : 1; }

/* ---- lists ---- */

uint32_t phra_snapshot_achievements(PHRA *ra) {
  if (!ra) return 0;
  pthread_mutex_lock(&ra->lock);
  if (ra->ach_list) rc_client_destroy_achievement_list(ra->ach_list);
  ra->ach_list = rc_client_create_achievement_list(ra->client, RC_CLIENT_ACHIEVEMENT_CATEGORY_CORE, RC_CLIENT_ACHIEVEMENT_LIST_GROUPING_LOCK_STATE);
  uint32_t n = 0;
  if (ra->ach_list)
    for (uint32_t b = 0; b < ra->ach_list->num_buckets; b++) n += ra->ach_list->buckets[b].num_achievements;
  pthread_mutex_unlock(&ra->lock);
  return n;
}

int phra_achievement_at(PHRA *ra, uint32_t index, PHRAAchievement *out) {
  if (!ra || !out) return 0;
  int ok = 0;
  pthread_mutex_lock(&ra->lock);
  if (ra->ach_list) {
    for (uint32_t b = 0; b < ra->ach_list->num_buckets && !ok; b++) {
      rc_client_achievement_bucket_t *bk = &ra->ach_list->buckets[b];
      if (index >= bk->num_achievements) {
        index -= bk->num_achievements;
        continue;
      }
      const rc_client_achievement_t *a = bk->achievements[index];
      memset(out, 0, sizeof *out);
      out->id = a->id;
      out->points = a->points;
      out->state = a->state;
      out->bucket = bk->bucket_type;
      out->unlocked = a->unlocked;
      out->type = a->type;
      out->rarity = a->rarity;
      out->rarity_hardcore = a->rarity_hardcore;
      out->measured_percent = a->measured_percent;
      out->unlock_time = (int64_t)a->unlock_time;
      copy_str(out->title, sizeof out->title, a->title);
      copy_str(out->description, sizeof out->description, a->description);
      copy_str(out->progress, sizeof out->progress, a->measured_progress);
      rc_client_achievement_get_image_url(a, a->unlocked ? RC_CLIENT_ACHIEVEMENT_STATE_UNLOCKED : RC_CLIENT_ACHIEVEMENT_STATE_ACTIVE, out->badge_url, sizeof out->badge_url);
      ok = 1;
    }
  }
  pthread_mutex_unlock(&ra->lock);
  return ok;
}

uint32_t phra_snapshot_leaderboards(PHRA *ra) {
  if (!ra) return 0;
  pthread_mutex_lock(&ra->lock);
  if (ra->lb_list) rc_client_destroy_leaderboard_list(ra->lb_list);
  ra->lb_list = rc_client_create_leaderboard_list(ra->client, RC_CLIENT_LEADERBOARD_LIST_GROUPING_NONE);
  uint32_t n = 0;
  if (ra->lb_list)
    for (uint32_t b = 0; b < ra->lb_list->num_buckets; b++) n += ra->lb_list->buckets[b].num_leaderboards;
  pthread_mutex_unlock(&ra->lock);
  return n;
}

int phra_leaderboard_at(PHRA *ra, uint32_t index, PHRALeaderboard *out) {
  if (!ra || !out) return 0;
  int ok = 0;
  pthread_mutex_lock(&ra->lock);
  if (ra->lb_list) {
    for (uint32_t b = 0; b < ra->lb_list->num_buckets && !ok; b++) {
      rc_client_leaderboard_bucket_t *bk = &ra->lb_list->buckets[b];
      if (index >= bk->num_leaderboards) {
        index -= bk->num_leaderboards;
        continue;
      }
      const rc_client_leaderboard_t *l = bk->leaderboards[index];
      memset(out, 0, sizeof *out);
      out->id = l->id;
      out->format = l->format;
      out->state = l->state;
      out->lower_is_better = l->lower_is_better;
      copy_str(out->title, sizeof out->title, l->title);
      copy_str(out->description, sizeof out->description, l->description);
      ok = 1;
    }
  }
  pthread_mutex_unlock(&ra->lock);
  return ok;
}

typedef struct {
  PHRA *ra;
  uint32_t id;
} lb_fetch_t;

static void on_entries(int result, const char *error, rc_client_leaderboard_entry_list_t *list, rc_client_t *client, void *ud) {
  (void)client;
  lb_fetch_t *f = (lb_fetch_t *)ud;
  PHRA *ra = f->ra;
  PHRAEvent e = blank(PHRA_EV_LEADERBOARD_ENTRIES);
  e.id = f->id;
  e.result = result;
  if (result == RC_OK && list) {
    pthread_mutex_lock(&ra->lock);
    ra->entry_count = list->num_entries > MAX_LB_ENTRIES ? MAX_LB_ENTRIES : list->num_entries;
    for (uint32_t i = 0; i < ra->entry_count; i++) {
      PHRALeaderboardEntry *d = &ra->entries[i];
      memset(d, 0, sizeof *d);
      d->rank = list->entries[i].rank;
      d->submitted = (int64_t)list->entries[i].submitted;
      copy_str(d->user, sizeof d->user, list->entries[i].user);
      copy_str(d->display, sizeof d->display, list->entries[i].display);
    }
    pthread_mutex_unlock(&ra->lock);
  } else {
    copy_str(e.text, sizeof e.text, error);
  }
  if (list) rc_client_destroy_leaderboard_entry_list(list);
  free(f);
  push(ra, &e);
}

void phra_fetch_leaderboard(PHRA *ra, uint32_t id, uint32_t count) {
  if (!ra) return;
  lb_fetch_t *f = (lb_fetch_t *)malloc(sizeof *f);
  if (!f) return;
  f->ra = ra;
  f->id = id;
  rc_client_begin_fetch_leaderboard_entries(ra->client, id, 1, count > MAX_LB_ENTRIES ? MAX_LB_ENTRIES : count, on_entries, f);
}

uint32_t phra_leaderboard_entry_count(PHRA *ra) { return ra ? ra->entry_count : 0; }
int phra_leaderboard_entry(PHRA *ra, uint32_t index, PHRALeaderboardEntry *out) {
  if (!ra || !out || index >= ra->entry_count) return 0;
  pthread_mutex_lock(&ra->lock);
  *out = ra->entries[index];
  pthread_mutex_unlock(&ra->lock);
  return 1;
}

size_t phra_rich_presence(PHRA *ra, char *buf, size_t cap) {
  if (!ra || !buf || !cap) return 0;
  buf[0] = 0;
  return rc_client_get_rich_presence_message(ra->client, buf, cap);
}

/* ---- progress (softcore save states) ---- */

size_t phra_progress_size(PHRA *ra) { return ra ? rc_client_progress_size(ra->client) : 0; }
int phra_progress_serialize(PHRA *ra, uint8_t *buf, size_t cap) {
  return ra && buf && rc_client_serialize_progress_sized(ra->client, buf, cap) == RC_OK;
}
int phra_progress_deserialize(PHRA *ra, const uint8_t *buf, size_t len) {
  if (!ra) return 0;
  /* NULL resets the runtime to the state "nothing triggered since load". */
  return rc_client_deserialize_progress_sized(ra->client, buf, len) == RC_OK;
}

/* ---- rules ---- */

int phra_is_system_allowed(const char *core_name, uint32_t console_id) { return rc_libretro_is_system_allowed(core_name, console_id); }
int phra_is_setting_allowed(const char *core_name, const char *key, const char *value) {
  const rc_disallowed_setting_t *d = rc_libretro_get_disallowed_settings(core_name);
  return !d || rc_libretro_is_setting_allowed(d, key, value);
}
