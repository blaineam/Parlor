// SPDX-License-Identifier: AGPL-3.0-or-later
// GL is deprecated on Apple platforms but is still what libretro's 3D cores need (no Metal in libretro).
#include "parlor_gl.h"
#include <TargetConditionals.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#if TARGET_OS_OSX
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>
static CGLContextObj g_ctx;
#else
#import <OpenGLES/EAGL.h>
#include <OpenGLES/ES3/gl.h>
static EAGLContext *g_ctx;
#endif

static GLuint g_fbo, g_tex, g_rb;
static unsigned g_w, g_h;
static int g_depth, g_stencil;
static uint8_t *g_scratch;
static size_t g_scratch_cap;

int parlor_gl_supports(unsigned kind, unsigned major, unsigned minor) {
    (void)minor;
#if TARGET_OS_OSX
    (void)major;
    return kind == 1 || kind == 3;   // desktop GL only; no GLES on macOS
#else
    (void)major;
    return kind == 2 || kind == 4;
#endif
}

int parlor_gl_create(unsigned kind, unsigned major, unsigned minor, int depth, int stencil) {
    if (g_ctx) return 1;
    if (!parlor_gl_supports(kind, major, minor)) return 0;
    g_depth = depth; g_stencil = stencil;
#if TARGET_OS_OSX
    int core = (kind == 3) || major >= 3;
    CGLPixelFormatAttribute attrs[] = { kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)(core ? kCGLOGLPVersion_GL4_Core : kCGLOGLPVersion_Legacy),
                                        kCGLPFAAccelerated, (CGLPixelFormatAttribute)0 };
    CGLPixelFormatObj pf = NULL; GLint n = 0;
    if (CGLChoosePixelFormat(attrs, &pf, &n) != kCGLNoError || !pf) {
        attrs[1] = (CGLPixelFormatAttribute)(core ? kCGLOGLPVersion_GL3_Core : kCGLOGLPVersion_Legacy);
        if (CGLChoosePixelFormat(attrs, &pf, &n) != kCGLNoError || !pf) return 0;
    }
    CGLContextObj c = NULL;
    CGLError e = CGLCreateContext(pf, NULL, &c);
    CGLDestroyPixelFormat(pf);
    if (e != kCGLNoError || !c) return 0;
    g_ctx = c;
    CGLSetCurrentContext(g_ctx);
#else
    EAGLRenderingAPI api = (kind == 4 || major >= 3) ? kEAGLRenderingAPIOpenGLES3 : kEAGLRenderingAPIOpenGLES2;
    EAGLContext *c = [[EAGLContext alloc] initWithAPI:api];
    if (!c && api == kEAGLRenderingAPIOpenGLES3 && kind != 4) c = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
    if (!c) return 0;
    g_ctx = c;
    [EAGLContext setCurrentContext:g_ctx];
#endif
    return 1;
}

void parlor_gl_make_current(void) {
    if (!g_ctx) return;
#if TARGET_OS_OSX
    CGLSetCurrentContext(g_ctx);
#else
    if ([EAGLContext currentContext] != g_ctx) [EAGLContext setCurrentContext:g_ctx];
#endif
}

int parlor_gl_resize(unsigned w, unsigned h) {
    if (!g_ctx || !w || !h) return 0;
    parlor_gl_make_current();
    if (g_fbo && w <= g_w && h <= g_h) return 1;
    if (g_fbo) { glDeleteFramebuffers(1, &g_fbo); glDeleteTextures(1, &g_tex); if (g_rb) glDeleteRenderbuffers(1, &g_rb); g_rb = 0; }
    g_w = w; g_h = h;
    glGenTextures(1, &g_tex);
    glBindTexture(GL_TEXTURE_2D, g_tex);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, (GLsizei)w, (GLsizei)h, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glGenFramebuffers(1, &g_fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, g_fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, g_tex, 0);
    if (g_depth || g_stencil) {
        glGenRenderbuffers(1, &g_rb);
        glBindRenderbuffer(GL_RENDERBUFFER, g_rb);
        glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8, (GLsizei)w, (GLsizei)h);
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT, GL_RENDERBUFFER, g_rb);
    }
    return glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;
}

uintptr_t parlor_gl_fbo(void) { return (uintptr_t)g_fbo; }

void *parlor_gl_proc(const char *name) {
    return dlsym(RTLD_DEFAULT, name);
}

int parlor_gl_read_bgra(unsigned w, unsigned h, int bottom_left, uint8_t *dst) {
    if (!g_ctx || !g_fbo || w > g_w || h > g_h) return 0;
    parlor_gl_make_current();
    size_t n = (size_t)w * h * 4;
    if (g_scratch_cap < n) { free(g_scratch); g_scratch = malloc(n); g_scratch_cap = g_scratch ? n : 0; if (!g_scratch) return 0; }
    glBindFramebuffer(GL_FRAMEBUFFER, g_fbo);
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    glReadPixels(0, 0, (GLsizei)w, (GLsizei)h, GL_RGBA, GL_UNSIGNED_BYTE, g_scratch);
    for (unsigned y = 0; y < h; y++) {
        const uint8_t *s = g_scratch + (size_t)(bottom_left ? h - 1 - y : y) * w * 4;
        uint8_t *d = dst + (size_t)y * w * 4;
        for (unsigned x = 0; x < w; x++) { d[x*4] = s[x*4+2]; d[x*4+1] = s[x*4+1]; d[x*4+2] = s[x*4]; d[x*4+3] = 255; }
    }
    return 1;
}

const char *parlor_gl_renderer(void) {
    if (!g_ctx) return "";
    parlor_gl_make_current();
    const char *r = (const char *)glGetString(GL_RENDERER);
    return r ? r : "";
}

void parlor_gl_destroy(void) {
    if (!g_ctx) return;
    parlor_gl_make_current();
    if (g_fbo) { glDeleteFramebuffers(1, &g_fbo); glDeleteTextures(1, &g_tex); if (g_rb) glDeleteRenderbuffers(1, &g_rb); }
    g_fbo = g_tex = g_rb = 0; g_w = g_h = 0;
    free(g_scratch); g_scratch = NULL; g_scratch_cap = 0;
#if TARGET_OS_OSX
    CGLSetCurrentContext(NULL);
    CGLDestroyContext(g_ctx);
    g_ctx = NULL;
#else
    [EAGLContext setCurrentContext:nil];
    g_ctx = nil;
#endif
}
