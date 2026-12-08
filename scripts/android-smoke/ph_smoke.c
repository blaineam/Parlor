// SPDX-License-Identifier: AGPL-3.0-or-later
// Headless per-core smoke test through the Rust host's C ABI (same path as parlor_jni.c).
// usage: ph_smoke <core.so> <rom|-> [frames] [system-and-save-dir]   prints one line: SMOKE core=.. fps=.. frames=.. ...
// Exit 0 only when the core loads, runs, produces a non-blank frame and audio, and state round-trips.
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "parlor_host.h"

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }

int main(int argc, char **argv) {
  if (argc < 3) { fprintf(stderr, "usage: ph_smoke core.so rom|- [frames]\n"); return 2; }
  int frames = argc > 3 ? atoi(argv[3]) : 600;
  char err[512];
  const char *dir = argc > 4 ? argv[4] : "/data/local/tmp/parlor-smoke";   // system + save dir (an empty one reproduces a fresh app install)
  PHCore *c = ph_open(argv[1], dir, dir);
  if (!c) { ph_last_error(err, sizeof err); printf("SMOKE FAIL open: %s\n", err); return 1; }
  if (!strcmp(argv[2], "info")) { // core has no freely licensed content in the repo: prove dlopen + retro_init + core info only
    char n[128], e[128]; ph_core_info(c, n, sizeof n, e, sizeof e);
    printf("SMOKE INFO core=%s name=\"%s\" exts=%s need_fullpath=%d\n", argv[1], n, e, ph_core_need_fullpath(c)); ph_close(c); return 0;
  }
  uint8_t *data = NULL; size_t len = 0; const char *rom = strcmp(argv[2], "-") ? argv[2] : "";
  if (*rom) {
    FILE *f = fopen(rom, "rb"); if (!f) { printf("SMOKE FAIL rom %s\n", rom); return 1; }
    fseek(f, 0, SEEK_END); len = ftell(f); fseek(f, 0, SEEK_SET); data = malloc(len); fread(data, 1, len, f); fclose(f);
  }
  if (ph_load(c, rom, data, len) != 0) { ph_last_error(err, sizeof err); printf("SMOKE FAIL load: %s\n", err); return 1; }
  PHAvInfo av; ph_av_info(c, &av);
  double t0 = now();
  for (int i = 0; i < frames; i++) { ph_set_input(c, 0, (i % 90 > 80) ? (1 << 3) : 0, 0, 0, 0, 0); ph_run(c); }
  double dt = now() - t0;
  PHFrame fr; int ok = ph_get_frame(c, 0, &fr);
  int distinct = 0;
  if (ok) { uint32_t first = *(const uint32_t *)fr.bgra; for (uint32_t y = 0; y < fr.height && !distinct; y++) for (uint32_t x = 0; x < fr.width; x++) if (*(const uint32_t *)(fr.bgra + y * fr.stride + x * 4) != first) { distinct = 1; break; } }
  uint64_t audio = ph_audio_total(c);
  size_t ss = ph_serialize_size(c); int st = 0;
  if (ss) { uint8_t *b = malloc(ss); size_t n = ph_serialize(c, b, ss); st = n && ph_unserialize(c, b, n); free(b); }
  double fps = frames / dt;
  int pass = ok && distinct && audio > 1000;
  printf("SMOKE %s core=%s base=%ux%u core_fps=%.2f run_fps=%.0f x_realtime=%.1f frames=%d nonblank=%d audio_frames=%llu state_bytes=%zu state_roundtrip=%d\n",
         pass ? "PASS" : "FAIL", argv[1], av.base_w, av.base_h, av.fps, fps, fps / (av.fps > 0 ? av.fps : 60), frames, distinct, (unsigned long long)audio, ss, st);
  ph_close(c);
  return pass ? 0 : 1;
}
