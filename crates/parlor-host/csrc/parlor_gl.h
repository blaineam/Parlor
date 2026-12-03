// SPDX-License-Identifier: AGPL-3.0-or-later
// Offscreen OpenGL / OpenGL ES context for libretro cores that render on the GPU.
// macOS: CGL (core 4.1 or legacy 2.1). iOS/tvOS: EAGL (ES 3.0 or 2.0). One context, one thread.
#ifndef PARLOR_GL_H
#define PARLOR_GL_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// kind: libretro context type (2 GLES2, 3 GL core, 4 GLES3, 1 GL compat). Returns 0 when this platform cannot provide it.
int parlor_gl_supports(unsigned kind, unsigned major, unsigned minor);
int parlor_gl_create(unsigned kind, unsigned major, unsigned minor, int depth, int stencil);
void parlor_gl_make_current(void);
// Detaches the context from this thread so another thread (the emulation thread) can use it.
void parlor_gl_release(void);
// (Re)allocates the colour/depth FBO. Returns 1 on success.
int parlor_gl_resize(unsigned w, unsigned h);
uintptr_t parlor_gl_fbo(void);
void *parlor_gl_proc(const char *name);
// Reads the top-left-origin BGRA picture of the w*h region into dst (w*h*4 bytes). bottom_left flips rows.
int parlor_gl_read_bgra(unsigned w, unsigned h, int bottom_left, uint8_t *dst);
const char *parlor_gl_renderer(void);
void parlor_gl_destroy(void);
#ifdef __cplusplus
}
#endif
#endif
