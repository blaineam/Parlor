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
