// SPDX-License-Identifier: AGPL-3.0-or-later
// Thin JNI bridge over the parlor-host C ABI (crates/parlor-host/include/parlor_host.h).
// Kept as plain C on purpose for the spike; the shared UniFFI/cbindgen layer replaces it later (docs/ANDROID.md).
#include <jni.h>
#include <string.h>
#include <stdio.h>
#include <unistd.h>
#include <stdlib.h>
#include <android/log.h>
#include <pthread.h>
#include "parlor_host.h"
#include "parlor_ra.h"

#define LOG(...) __android_log_print(ANDROID_LOG_INFO, "Parlor", __VA_ARGS__)
#define H(x) ((PHCore *)(intptr_t)(x))
#define JNI(name) Java_com_blainemiller_parlor_Native_##name
#define JNICHEAT(name) Java_com_blainemiller_parlor_cheats_CheatNative_##name

JNIEXPORT jlong JNICALL JNI(open)(JNIEnv *e, jclass c, jstring core, jstring sys, jstring save) {
  const char *a = (*e)->GetStringUTFChars(e, core, 0), *b = (*e)->GetStringUTFChars(e, sys, 0), *d = (*e)->GetStringUTFChars(e, save, 0);
  {   // Debugging aid: `adb shell run-as <app> touch files/system/core-log` makes the host print core logs (stderr -> logcat via log.redirect-stdio).
    char f[1024]; snprintf(f, sizeof f, "%s/core-log", b);
    if (access(f, F_OK) == 0) setenv("PARLOR_CORE_LOG", "1", 1);
  }
  PHCore *h = ph_open(a, b, d);
  (*e)->ReleaseStringUTFChars(e, core, a); (*e)->ReleaseStringUTFChars(e, sys, b); (*e)->ReleaseStringUTFChars(e, save, d);
  return (jlong)(intptr_t)h;
}
JNIEXPORT jstring JNICALL JNI(lastError)(JNIEnv *e, jclass c) {
  char buf[512]; size_t n = ph_last_error(buf, sizeof buf); buf[n < sizeof buf ? n : sizeof buf - 1] = 0;
  return (*e)->NewStringUTF(e, buf);
}
JNIEXPORT jint JNICALL JNI(load)(JNIEnv *e, jclass c, jlong h, jstring name, jbyteArray data) {
  const char *p = (*e)->GetStringUTFChars(e, name, 0);
  jsize len = data ? (*e)->GetArrayLength(e, data) : 0;
  jbyte *bytes = data ? (*e)->GetByteArrayElements(e, data, 0) : NULL;
  int r = ph_load(H(h), p, (const uint8_t *)bytes, (size_t)len);
  if (bytes) (*e)->ReleaseByteArrayElements(e, data, bytes, JNI_ABORT);
  (*e)->ReleaseStringUTFChars(e, name, p);
  return r;
}
JNIEXPORT void JNICALL JNI(close)(JNIEnv *e, jclass c, jlong h) { ph_close(H(h)); }
// out: baseW, baseH, maxW, maxH, aspect, fps, sampleRate
JNIEXPORT void JNICALL JNI(avInfo)(JNIEnv *e, jclass c, jlong h, jdoubleArray out) {
  PHAvInfo i; memset(&i, 0, sizeof i); ph_av_info(H(h), &i);
  jdouble v[7] = {i.base_w, i.base_h, i.max_w, i.max_h, i.aspect, i.fps, i.sample_rate};
  (*e)->SetDoubleArrayRegion(e, out, 0, 7, v);
}
JNIEXPORT void JNICALL JNI(run)(JNIEnv *e, jclass c, jlong h) { ph_run(H(h)); }
JNIEXPORT void JNICALL JNI(reset)(JNIEnv *e, jclass c, jlong h) { ph_reset(H(h)); }
// Copies the newest frame (BGRA, tight stride) into a direct buffer; dims[0..1] = w,h. Returns seq, or -1 when unchanged.
JNIEXPORT jlong JNICALL JNI(frame)(JNIEnv *e, jclass c, jlong h, jlong last, jobject dst, jintArray dims) {
  PHFrame f; memset(&f, 0, sizeof f);
  if (!ph_get_frame(H(h), (uint64_t)last, &f)) return -1;
  jlong cap = (*e)->GetDirectBufferCapacity(e, dst);
  void *p = (*e)->GetDirectBufferAddress(e, dst);
  size_t need = (size_t)f.width * f.height * 4;
  if (!p || (size_t)cap < need) return -1;
  memcpy(p, f.bgra, need);
  jint d[2] = {(jint)f.width, (jint)f.height};
  (*e)->SetIntArrayRegion(e, dims, 0, 2, d);
  return (jlong)f.seq;
}
JNIEXPORT jint JNICALL JNI(audio)(JNIEnv *e, jclass c, jlong h, jshortArray out, jint frames) {
  jshort *p = (*e)->GetShortArrayElements(e, out, 0);
  size_t n = ph_audio_read(H(h), (int16_t *)p, (size_t)frames);
  (*e)->ReleaseShortArrayElements(e, out, p, 0);
  return (jint)n;
}
JNIEXPORT void JNICALL JNI(input)(JNIEnv *e, jclass c, jlong h, jint port, jint mask, jint lx, jint ly, jint rx, jint ry) {
  ph_set_input(H(h), (uint32_t)port, (uint16_t)mask, (int16_t)lx, (int16_t)ly, (int16_t)rx, (int16_t)ry);
}
JNIEXPORT jint JNICALL JNI(rumble)(JNIEnv *e, jclass c, jlong h, jint port) { return (jint)ph_rumble(H(h), (uint32_t)port); }
JNIEXPORT jbyteArray JNICALL JNI(saveState)(JNIEnv *e, jclass c, jlong h) {
  size_t n = ph_serialize_size(H(h)); if (!n) return NULL;
  uint8_t *buf = malloc(n); size_t w = ph_serialize(H(h), buf, n);
  jbyteArray r = NULL;
  if (w) { r = (*e)->NewByteArray(e, (jsize)w); (*e)->SetByteArrayRegion(e, r, 0, (jsize)w, (jbyte *)buf); }
  free(buf); return r;
}
JNIEXPORT jint JNICALL JNI(loadState)(JNIEnv *e, jclass c, jlong h, jbyteArray data) {
  jsize n = (*e)->GetArrayLength(e, data); jbyte *p = (*e)->GetByteArrayElements(e, data, 0);
  int r = ph_unserialize(H(h), (const uint8_t *)p, (size_t)n);
  (*e)->ReleaseByteArrayElements(e, data, p, JNI_ABORT); return r;
}
JNIEXPORT jbyteArray JNICALL JNI(sramRead)(JNIEnv *e, jclass c, jlong h) {
  size_t n = ph_sram_size(H(h)); if (!n) return NULL;
  uint8_t *buf = malloc(n); size_t w = ph_sram_read(H(h), buf, n);
  jbyteArray r = NULL;
  if (w) { r = (*e)->NewByteArray(e, (jsize)w); (*e)->SetByteArrayRegion(e, r, 0, (jsize)w, (jbyte *)buf); }
  free(buf); return r;
}
JNIEXPORT void JNICALL JNI(sramWrite)(JNIEnv *e, jclass c, jlong h, jbyteArray data) {
  jsize n = (*e)->GetArrayLength(e, data); jbyte *p = (*e)->GetByteArrayElements(e, data, 0);
  ph_sram_write(H(h), (const uint8_t *)p, (size_t)n);
  (*e)->ReleaseByteArrayElements(e, data, p, JNI_ABORT);
}

// ---- rewind (parlor-host rewind.rs): hold-to-rewind and jump back ----
JNIEXPORT jint JNICALL JNI(serializeSize)(JNIEnv *e, jclass c, jlong h) { return (jint)ph_serialize_size(H(h)); }
JNIEXPORT void JNICALL JNI(rewindConfigure)(JNIEnv *e, jclass c, jlong h, jint fine, jint coarse, jlong budget, jint finePct, jlong fineMax, jlong coarseMax) {
  ph_rewind_configure(H(h), (uint32_t)fine, (uint32_t)coarse, (size_t)budget, (uint32_t)finePct, (uint64_t)fineMax, (uint64_t)coarseMax);
}
JNIEXPORT void JNICALL JNI(rewindClear)(JNIEnv *e, jclass c, jlong h) { ph_rewind_clear(H(h)); }
JNIEXPORT jint JNICALL JNI(rewindAvailable)(JNIEnv *e, jclass c, jlong h) { return ph_rewind_available(H(h)); }
JNIEXPORT jint JNICALL JNI(rewindStep)(JNIEnv *e, jclass c, jlong h, jint steps) { return ph_rewind_step(H(h), (uint32_t)steps); }
JNIEXPORT jint JNICALL JNI(rewindEnd)(JNIEnv *e, jclass c, jlong h) { return ph_rewind_end(H(h)); }
JNIEXPORT jlong JNICALL JNI(rewindJump)(JNIEnv *e, jclass c, jlong h, jlong frames) { return (jlong)ph_rewind_jump(H(h), (uint64_t)frames); }
JNIEXPORT jdouble JNICALL JNI(rewindReach)(JNIEnv *e, jclass c, jlong h, jint fine) {
  double coarse = 0, fin = 0; ph_rewind_stats(H(h), &coarse, &fin); return fine ? fin : coarse;
}

// ---- cheats (parlor-host cheats.rs): called only by the direct build (src/sideload), the Google Play build has no Kotlin side for them ----
static jstring take_string(JNIEnv *e, char *p) { if (!p) return NULL; jstring r = (*e)->NewStringUTF(e, p); ph_string_free(p); return r; }
JNIEXPORT jstring JNICALL JNICHEAT(chtParse)(JNIEnv *e, jclass c, jstring text) {
  const char *t = (*e)->GetStringUTFChars(e, text, 0); char *p = ph_cht_parse(t); (*e)->ReleaseStringUTFChars(e, text, t); return take_string(e, p);
}
JNIEXPORT jstring JNICALL JNICHEAT(analyze)(JNIEnv *e, jclass c, jlong h, jstring sys, jstring code) {
  const char *s = (*e)->GetStringUTFChars(e, sys, 0), *k = (*e)->GetStringUTFChars(e, code, 0);
  char *p = ph_cheat_analyze(h ? H(h) : NULL, s, k);
  (*e)->ReleaseStringUTFChars(e, sys, s); (*e)->ReleaseStringUTFChars(e, code, k); return take_string(e, p);
}
JNIEXPORT jint JNICALL JNICHEAT(set)(JNIEnv *e, jclass c, jlong h, jint index, jint on, jstring sys, jstring code) {
  const char *s = (*e)->GetStringUTFChars(e, sys, 0), *k = (*e)->GetStringUTFChars(e, code, 0);
  int r = ph_cheat_set(H(h), (unsigned)index, on, s, k);
  (*e)->ReleaseStringUTFChars(e, sys, s); (*e)->ReleaseStringUTFChars(e, code, k); return r;
}
JNIEXPORT void JNICALL JNICHEAT(clear)(JNIEnv *e, jclass c, jlong h) { ph_cheat_clear(H(h)); }

// ---- netplay (parlor-netplay via the pn_* ABI; the app owns the relay socket) ----
#define S(x) ((PNSession *)(intptr_t)(x))
JNIEXPORT void JNICALL JNI(enterNetplayMode)(JNIEnv *e, jclass c, jlong h) { ph_enter_netplay_mode(H(h)); }
JNIEXPORT jlong JNICALL JNI(pnNew)(JNIEnv *e, jclass c, jstring cfg) {
  const char *p = (*e)->GetStringUTFChars(e, cfg, 0);
  PNSession *s = pn_new(p);
  (*e)->ReleaseStringUTFChars(e, cfg, p);
  return (jlong)(intptr_t)s;
}
JNIEXPORT void JNICALL JNI(pnFree)(JNIEnv *e, jclass c, jlong s) { if (s) pn_free(S(s)); }
JNIEXPORT jint JNICALL JNI(pnTick)(JNIEnv *e, jclass c, jlong s, jlong core, jintArray masks, jlong now) {
  jsize n = masks ? (*e)->GetArrayLength(e, masks) : 0;
  uint16_t m[8] = {0};
  if (n > 8) n = 8;
  if (n > 0) { jint v[8]; (*e)->GetIntArrayRegion(e, masks, 0, n, v); for (jsize i = 0; i < n; i++) m[i] = (uint16_t)v[i]; }
  return pn_tick(S(s), H(core), m, (size_t)n, (uint64_t)now);
}
JNIEXPORT void JNICALL JNI(pnHandle)(JNIEnv *e, jclass c, jlong s, jlong from, jbyteArray text, jlong now) {
  jsize n = (*e)->GetArrayLength(e, text); jbyte *p = (*e)->GetByteArrayElements(e, text, 0);
  pn_handle(S(s), (int64_t)from, (const char *)p, (size_t)n, (uint64_t)now);
  (*e)->ReleaseByteArrayElements(e, text, p, JNI_ABORT);
}
// Next outgoing message as UTF-8 bytes (null when none); to[0] = -1 for broadcast.
JNIEXPORT jbyteArray JNICALL JNI(pnNextOut)(JNIEnv *e, jclass c, jlong s, jlong now, jlongArray to) {
  size_t cap = 20000; char *buf = malloc(cap); int64_t t = -1;
  size_t n = pn_next_out(S(s), (uint64_t)now, &t, buf, cap);
  if (n > cap) { free(buf); cap = n; buf = malloc(cap); n = pn_next_out(S(s), (uint64_t)now, &t, buf, cap); }
  jbyteArray r = NULL;
  if (n > 0 && n <= cap) {
    r = (*e)->NewByteArray(e, (jsize)n); (*e)->SetByteArrayRegion(e, r, 0, (jsize)n, (jbyte *)buf);
    jlong tv = (jlong)t; (*e)->SetLongArrayRegion(e, to, 0, 1, &tv);
  }
  free(buf); return r;
}
JNIEXPORT jbyteArray JNICALL JNI(pnStatus)(JNIEnv *e, jclass c, jlong s) {
  size_t cap = 8192; char *buf = malloc(cap);
  size_t n = pn_status(S(s), buf, cap);
  if (n > cap) { free(buf); cap = n; buf = malloc(cap); n = pn_status(S(s), buf, cap); }
  jbyteArray r = NULL;
  if (n > 0 && n <= cap) { size_t len = strnlen(buf, n); r = (*e)->NewByteArray(e, (jsize)len); (*e)->SetByteArrayRegion(e, r, 0, (jsize)len, (jbyte *)buf); }
  free(buf); return r;
}
JNIEXPORT jdouble JNICALL JNI(pnTimeScale)(JNIEnv *e, jclass c, jlong s) { return pn_time_scale(S(s)); }
// The reason (plain language) a game cannot be played remotely, or null when it can.
JNIEXPORT jstring JNICALL JNI(pnCheckContent)(JNIEnv *e, jclass c, jstring core, jstring sys) {
  const char *a = (*e)->GetStringUTFChars(e, core, 0), *b = (*e)->GetStringUTFChars(e, sys, 0);
  char buf[512]; buf[0] = 0;
  int r = pn_check_content(a, b, 0, buf, sizeof buf);
  (*e)->ReleaseStringUTFChars(e, core, a); (*e)->ReleaseStringUTFChars(e, sys, b);
  return r == 0 ? NULL : (*e)->NewStringUTF(e, buf);
}
JNIEXPORT jstring JNICALL JNI(pnCheckPeers)(JNIEnv *e, jclass c, jstring core, jstring sys, jstring csv) {
  const char *a = (*e)->GetStringUTFChars(e, core, 0), *b = (*e)->GetStringUTFChars(e, sys, 0), *d = (*e)->GetStringUTFChars(e, csv, 0);
  char buf[512]; buf[0] = 0;
  int r = pn_check_peers(a, b, d, buf, sizeof buf);
  (*e)->ReleaseStringUTFChars(e, core, a); (*e)->ReleaseStringUTFChars(e, sys, b); (*e)->ReleaseStringUTFChars(e, csv, d);
  return r == 0 ? NULL : (*e)->NewStringUTF(e, buf);
}
JNIEXPORT jint JNICALL JNI(pnMaxPlayers)(JNIEnv *e, jclass c, jstring core) {
  const char *a = (*e)->GetStringUTFChars(e, core, 0);
  int n = pn_core_max_players(a);
  (*e)->ReleaseStringUTFChars(e, core, a);
  return n;
}


// ---- RetroAchievements (csrc/parlor_ra.c). The shim never networks: HTTP requests are queued here and the app answers them,
// so no native thread ever calls up into Java. ----
static PHRA *g_ra;
typedef struct ReqNode { uint64_t id; char *url; char *post; struct ReqNode *next; } ReqNode;
static ReqNode *g_req_head, *g_req_tail;
static pthread_mutex_t g_req_mu = PTHREAD_MUTEX_INITIALIZER;

static void ra_http(void *ud, uint64_t id, const char *url, const char *post) {
  (void)ud;
  ReqNode *n = calloc(1, sizeof *n);
  n->id = id; n->url = strdup(url); n->post = post ? strdup(post) : NULL;
  pthread_mutex_lock(&g_req_mu);
  if (g_req_tail) g_req_tail->next = n; else g_req_head = n;
  g_req_tail = n;
  pthread_mutex_unlock(&g_req_mu);
}
static jstring js(JNIEnv *e, const char *s) { return (*e)->NewStringUTF(e, s ? s : ""); }
static jobjectArray str_array(JNIEnv *e, int n) { return (*e)->NewObjectArray(e, n, (*e)->FindClass(e, "java/lang/String"), NULL); }
static void put(JNIEnv *e, jobjectArray a, int i, const char *s) { jstring t = js(e, s); (*e)->SetObjectArrayElement(e, a, i, t); (*e)->DeleteLocalRef(e, t); }
static void putn(JNIEnv *e, jobjectArray a, int i, long long v) { char b[32]; snprintf(b, sizeof b, "%lld", v); put(e, a, i, b); }

/* Returns the rcheevos clause for the User-Agent. */
JNIEXPORT jstring JNICALL JNI(raStart)(JNIEnv *e, jclass c) {
  if (!g_ra) g_ra = phra_create(ra_http, NULL);
  char clause[64]; clause[0] = 0; if (g_ra) phra_user_agent_clause(g_ra, clause, sizeof clause);
  return js(e, clause);
}
JNIEXPORT void JNICALL JNI(raSetHost)(JNIEnv *e, jclass c, jstring host) {
  if (!g_ra) return;
  const char *h = host ? (*e)->GetStringUTFChars(e, host, 0) : NULL;
  phra_set_host(g_ra, h);
  if (h) (*e)->ReleaseStringUTFChars(e, host, h);
}
JNIEXPORT jobjectArray JNICALL JNI(raHttpPoll)(JNIEnv *e, jclass c) {
  pthread_mutex_lock(&g_req_mu);
  ReqNode *n = g_req_head;
  if (n) { g_req_head = n->next; if (!g_req_head) g_req_tail = NULL; }
  pthread_mutex_unlock(&g_req_mu);
  if (!n) return NULL;
  jobjectArray a = str_array(e, 3);
  putn(e, a, 0, (long long)n->id); put(e, a, 1, n->url);
  if (n->post) put(e, a, 2, n->post);
  free(n->url); free(n->post); free(n);
  return a;
}
JNIEXPORT void JNICALL JNI(raHttpComplete)(JNIEnv *e, jclass c, jlong id, jint status, jbyteArray body) {
  if (!g_ra) return;
  jsize len = body ? (*e)->GetArrayLength(e, body) : 0;
  jbyte *b = body ? (*e)->GetByteArrayElements(e, body, 0) : NULL;
  phra_http_complete(g_ra, (uint64_t)id, status, (const uint8_t *)b, (size_t)len);
  if (b) (*e)->ReleaseByteArrayElements(e, body, b, JNI_ABORT);
}
// [type,id,points,a,b,result,title,text,url] or null
JNIEXPORT jobjectArray JNICALL JNI(raPoll)(JNIEnv *e, jclass c) {
  PHRAEvent ev; memset(&ev, 0, sizeof ev);
  if (!g_ra || !phra_poll_event(g_ra, &ev)) return NULL;
  jobjectArray a = str_array(e, 9);
  putn(e, a, 0, ev.type); putn(e, a, 1, ev.id); putn(e, a, 2, ev.points); putn(e, a, 3, ev.a); putn(e, a, 4, ev.b); putn(e, a, 5, ev.result);
  put(e, a, 6, ev.title); put(e, a, 7, ev.text); put(e, a, 8, ev.url);
  return a;
}
JNIEXPORT void JNICALL JNI(raLoginPassword)(JNIEnv *e, jclass c, jstring u, jstring p) {
  const char *a = (*e)->GetStringUTFChars(e, u, 0), *b = (*e)->GetStringUTFChars(e, p, 0);
  if (g_ra) phra_login_password(g_ra, a, b);
  (*e)->ReleaseStringUTFChars(e, u, a); (*e)->ReleaseStringUTFChars(e, p, b);
}
JNIEXPORT void JNICALL JNI(raLoginToken)(JNIEnv *e, jclass c, jstring u, jstring t) {
  const char *a = (*e)->GetStringUTFChars(e, u, 0), *b = (*e)->GetStringUTFChars(e, t, 0);
  if (g_ra) phra_login_token(g_ra, a, b);
  (*e)->ReleaseStringUTFChars(e, u, a); (*e)->ReleaseStringUTFChars(e, t, b);
}
JNIEXPORT void JNICALL JNI(raLogout)(JNIEnv *e, jclass c) { if (g_ra) phra_logout(g_ra); }
JNIEXPORT void JNICALL JNI(raLoadGame)(JNIEnv *e, jclass c, jlong core, jint console, jstring path, jbyteArray data) {
  if (!g_ra) return;
  const char *p = (*e)->GetStringUTFChars(e, path, 0);
  jsize len = data ? (*e)->GetArrayLength(e, data) : 0;
  jbyte *b = data ? (*e)->GetByteArrayElements(e, data, 0) : NULL;
  phra_load_game(g_ra, H(core), (uint32_t)console, p, (const uint8_t *)b, (size_t)len);
  if (b) (*e)->ReleaseByteArrayElements(e, data, b, JNI_ABORT);
  (*e)->ReleaseStringUTFChars(e, path, p);
}
JNIEXPORT void JNICALL JNI(raUnload)(JNIEnv *e, jclass c) { if (g_ra) phra_unload_game(g_ra); }
// [id,numCore,numUnlocked,pointsCore,pointsUnlocked,richPresence,leaderboards,title,badge] or null
JNIEXPORT jobjectArray JNICALL JNI(raGame)(JNIEnv *e, jclass c) {
  PHRAGame g; memset(&g, 0, sizeof g);
  if (!g_ra || !phra_game(g_ra, &g)) return NULL;
  jobjectArray a = str_array(e, 9);
  putn(e, a, 0, g.id); putn(e, a, 1, g.num_core); putn(e, a, 2, g.num_unlocked); putn(e, a, 3, g.points_core); putn(e, a, 4, g.points_unlocked);
  putn(e, a, 5, g.has_rich_presence); putn(e, a, 6, g.has_leaderboards); put(e, a, 7, g.title); put(e, a, 8, g.badge_url);
  return a;
}
JNIEXPORT void JNICALL JNI(raSetHardcore)(JNIEnv *e, jclass c, jint on) { if (g_ra) phra_set_hardcore(g_ra, on); }
JNIEXPORT jint JNICALL JNI(raHardcore)(JNIEnv *e, jclass c) { return g_ra ? phra_hardcore(g_ra) : 0; }
JNIEXPORT void JNICALL JNI(raFrame)(JNIEnv *e, jclass c) { if (g_ra) phra_do_frame(g_ra); }
JNIEXPORT void JNICALL JNI(raIdle)(JNIEnv *e, jclass c) { if (g_ra) phra_idle(g_ra); }
JNIEXPORT void JNICALL JNI(raReset)(JNIEnv *e, jclass c) { if (g_ra) phra_reset(g_ra); }
/* 0 = pausing is fine, else frames to wait. */
JNIEXPORT jint JNICALL JNI(raFramesUntilPause)(JNIEnv *e, jclass c) { uint32_t n = 0; return (g_ra && !phra_can_pause(g_ra, &n)) ? (jint)n : 0; }
// 12 strings per achievement: id,points,unlocked,type,rarity*100,percent*100,unlockTime,title,description,progress,badge,reserved
JNIEXPORT jobjectArray JNICALL JNI(raAchievements)(JNIEnv *e, jclass c) {
  uint32_t n = g_ra ? phra_snapshot_achievements(g_ra) : 0;
  jobjectArray a = str_array(e, (int)n * 12);
  for (uint32_t i = 0; i < n; i++) {
    PHRAAchievement x; memset(&x, 0, sizeof x);
    if (!phra_achievement_at(g_ra, i, &x)) continue;
    int o = (int)i * 12;
    putn(e, a, o, x.id); putn(e, a, o + 1, x.points); putn(e, a, o + 2, x.unlocked); putn(e, a, o + 3, x.type);
    putn(e, a, o + 4, (long long)(x.rarity * 100)); putn(e, a, o + 5, (long long)(x.measured_percent * 100)); putn(e, a, o + 6, x.unlock_time);
    put(e, a, o + 7, x.title); put(e, a, o + 8, x.description); put(e, a, o + 9, x.progress); put(e, a, o + 10, x.badge_url); put(e, a, o + 11, "");
  }
  return a;
}
// 4 strings per leaderboard: id,lowerIsBetter,title,description
JNIEXPORT jobjectArray JNICALL JNI(raLeaderboards)(JNIEnv *e, jclass c) {
  uint32_t n = g_ra ? phra_snapshot_leaderboards(g_ra) : 0;
  jobjectArray a = str_array(e, (int)n * 4);
  for (uint32_t i = 0; i < n; i++) {
    PHRALeaderboard x; memset(&x, 0, sizeof x);
    if (!phra_leaderboard_at(g_ra, i, &x)) continue;
    int o = (int)i * 4;
    putn(e, a, o, x.id); putn(e, a, o + 1, x.lower_is_better); put(e, a, o + 2, x.title); put(e, a, o + 3, x.description);
  }
  return a;
}
JNIEXPORT void JNICALL JNI(raFetchLeaderboard)(JNIEnv *e, jclass c, jint id, jint count) { if (g_ra) phra_fetch_leaderboard(g_ra, (uint32_t)id, (uint32_t)count); }
// 3 strings per entry: rank,user,score (display)
JNIEXPORT jobjectArray JNICALL JNI(raLeaderboardEntries)(JNIEnv *e, jclass c) {
  uint32_t n = g_ra ? phra_leaderboard_entry_count(g_ra) : 0;
  jobjectArray a = str_array(e, (int)n * 3);
  for (uint32_t i = 0; i < n; i++) {
    PHRALeaderboardEntry x; memset(&x, 0, sizeof x);
    if (!phra_leaderboard_entry(g_ra, i, &x)) continue;
    int o = (int)i * 3;
    putn(e, a, o, x.rank); put(e, a, o + 1, x.user); put(e, a, o + 2, x.display);
  }
  return a;
}
JNIEXPORT jstring JNICALL JNI(raRichPresence)(JNIEnv *e, jclass c) {
  char b[256]; b[0] = 0; if (g_ra) phra_rich_presence(g_ra, b, sizeof b);
  return js(e, b);
}
JNIEXPORT jbyteArray JNICALL JNI(raProgress)(JNIEnv *e, jclass c) {
  if (!g_ra) return NULL;
  size_t n = phra_progress_size(g_ra);
  if (!n) return NULL;
  uint8_t *buf = malloc(n);
  jbyteArray r = NULL;
  if (buf && phra_progress_serialize(g_ra, buf, n) == 1) { r = (*e)->NewByteArray(e, (jsize)n); (*e)->SetByteArrayRegion(e, r, 0, (jsize)n, (const jbyte *)buf); }
  free(buf);
  return r;
}
/* null/empty: no saved progress, so achievements re-arm from scratch. */
JNIEXPORT void JNICALL JNI(raRestoreProgress)(JNIEnv *e, jclass c, jbyteArray d) {
  if (!g_ra) return;
  jsize len = d ? (*e)->GetArrayLength(e, d) : 0;
  jbyte *b = d ? (*e)->GetByteArrayElements(e, d, 0) : NULL;
  phra_progress_deserialize(g_ra, (const uint8_t *)b, (size_t)len);
  if (b) (*e)->ReleaseByteArrayElements(e, d, b, JNI_ABORT);
}
JNIEXPORT jint JNICALL JNI(raSystemAllowed)(JNIEnv *e, jclass c, jstring core, jint console) {
  const char *a = (*e)->GetStringUTFChars(e, core, 0); int r = phra_is_system_allowed(a, (uint32_t)console); (*e)->ReleaseStringUTFChars(e, core, a); return r;
}
JNIEXPORT jint JNICALL JNI(raSettingAllowed)(JNIEnv *e, jclass c, jstring core, jstring key, jstring value) {
  const char *a = (*e)->GetStringUTFChars(e, core, 0), *k = (*e)->GetStringUTFChars(e, key, 0), *v = (*e)->GetStringUTFChars(e, value, 0);
  int r = phra_is_setting_allowed(a, k, v);
  (*e)->ReleaseStringUTFChars(e, core, a); (*e)->ReleaseStringUTFChars(e, key, k); (*e)->ReleaseStringUTFChars(e, value, v); return r;
}
JNIEXPORT jstring JNICALL JNI(coreName)(JNIEnv *e, jclass c, jlong h) {
  char n[128], x[128]; n[0] = x[0] = 0; ph_core_info(H(h), n, sizeof n, x, sizeof x); return js(e, n);
}
JNIEXPORT void JNICALL JNI(rewindBlocked)(JNIEnv *e, jclass c, jlong h, jint blocked) { ph_rewind_set_blocked(H(h), blocked); }

// ---- core options (ph_options_json etc.): the app owns the saved values and pushes them with setOption ----
JNIEXPORT jstring JNICALL JNI(optionsJson)(JNIEnv *e, jclass c, jlong h) { return take_string(e, ph_options_json(H(h))); }
JNIEXPORT jint JNICALL JNI(optionsChanged)(JNIEnv *e, jclass c, jlong h) { return ph_options_changed(H(h)); }
JNIEXPORT void JNICALL JNI(setOption)(JNIEnv *e, jclass c, jlong h, jstring key, jstring value) {
  const char *k = (*e)->GetStringUTFChars(e, key, 0), *v = (*e)->GetStringUTFChars(e, value, 0);
  ph_set_option(H(h), k, v);
  (*e)->ReleaseStringUTFChars(e, key, k); (*e)->ReleaseStringUTFChars(e, value, v);
}
JNIEXPORT jint JNICALL JNI(optionReset)(JNIEnv *e, jclass c, jlong h, jstring key) {
  const char *k = (*e)->GetStringUTFChars(e, key, 0); int r = ph_option_reset(H(h), k); (*e)->ReleaseStringUTFChars(e, key, k); return r;
}
