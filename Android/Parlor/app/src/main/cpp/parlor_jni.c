// SPDX-License-Identifier: AGPL-3.0-or-later
// Thin JNI bridge over the parlor-host C ABI (crates/parlor-host/include/parlor_host.h).
// Kept as plain C on purpose for the spike; the shared UniFFI/cbindgen layer replaces it later (docs/ANDROID.md).
#include <jni.h>
#include <string.h>
#include <stdio.h>
#include <unistd.h>
#include <stdlib.h>
#include <android/log.h>
#include "parlor_host.h"

#define LOG(...) __android_log_print(ANDROID_LOG_INFO, "Parlor", __VA_ARGS__)
#define H(x) ((PHCore *)(intptr_t)(x))
#define JNI(name) Java_com_blainemiller_parlor_Native_##name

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

// ---- cheats (parlor-host cheats.rs) ----
static jstring take_string(JNIEnv *e, char *p) { if (!p) return NULL; jstring r = (*e)->NewStringUTF(e, p); ph_string_free(p); return r; }
JNIEXPORT jstring JNICALL JNI(chtParse)(JNIEnv *e, jclass c, jstring text) {
  const char *t = (*e)->GetStringUTFChars(e, text, 0); char *p = ph_cht_parse(t); (*e)->ReleaseStringUTFChars(e, text, t); return take_string(e, p);
}
JNIEXPORT jstring JNICALL JNI(cheatAnalyze)(JNIEnv *e, jclass c, jlong h, jstring sys, jstring code) {
  const char *s = (*e)->GetStringUTFChars(e, sys, 0), *k = (*e)->GetStringUTFChars(e, code, 0);
  char *p = ph_cheat_analyze(h ? H(h) : NULL, s, k);
  (*e)->ReleaseStringUTFChars(e, sys, s); (*e)->ReleaseStringUTFChars(e, code, k); return take_string(e, p);
}
JNIEXPORT jint JNICALL JNI(cheatSet)(JNIEnv *e, jclass c, jlong h, jint index, jint on, jstring sys, jstring code) {
  const char *s = (*e)->GetStringUTFChars(e, sys, 0), *k = (*e)->GetStringUTFChars(e, code, 0);
  int r = ph_cheat_set(H(h), (unsigned)index, on, s, k);
  (*e)->ReleaseStringUTFChars(e, sys, s); (*e)->ReleaseStringUTFChars(e, code, k); return r;
}
JNIEXPORT void JNICALL JNI(cheatClear)(JNIEnv *e, jclass c, jlong h) { ph_cheat_clear(H(h)); }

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
