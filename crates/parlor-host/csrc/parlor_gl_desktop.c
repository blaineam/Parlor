// SPDX-License-Identifier: AGPL-3.0-or-later
// Offscreen desktop OpenGL for libretro cores that render on the GPU (Mupen64Plus-Next, PPSSPP, ...), the Windows and
// Linux twin of parlor_gl.m. Same contract (see parlor_gl.h): one context, current on one thread at a time, the core
// draws into an FBO this file owns, and parlor_gl_read_bgra() hands the host a top-left-origin BGRA picture.
//   Windows: WGL on a hidden window (opengl32.dll: a GPU driver, or Mesa's software opengl32.dll next to the exe).
//   Linux:   EGL, surfaceless or a 1x1 pbuffer (libEGL.so.1: Mesa llvmpipe or a GPU driver). Nothing links against GL
//            or EGL at build time, so the executable still starts on a machine without them.
// No GL headers are needed: the few types and constants used are declared here.
#include "parlor_gl.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef unsigned int GLuint;
typedef unsigned int GLenum;
typedef int GLint;
typedef int GLsizei;
typedef unsigned char GLubyte;
typedef float GLfloat;
typedef unsigned int GLbitfield;

#define GL_TEXTURE_2D 0x0DE1
#define GL_RGBA 0x1908
#define GL_RGBA8 0x8058
#define GL_UNSIGNED_BYTE 0x1401
#define GL_TEXTURE_MIN_FILTER 0x2801
#define GL_TEXTURE_MAG_FILTER 0x2800
#define GL_NEAREST 0x2600
#define GL_FRAMEBUFFER 0x8D40
#define GL_RENDERBUFFER 0x8D41
#define GL_COLOR_ATTACHMENT0 0x8CE0
#define GL_DEPTH_STENCIL_ATTACHMENT 0x821A
#define GL_DEPTH24_STENCIL8 0x88F0
#define GL_FRAMEBUFFER_COMPLETE 0x8CD5
#define GL_COLOR_BUFFER_BIT 0x4000
#define GL_DEPTH_BUFFER_BIT 0x0100
#define GL_STENCIL_BUFFER_BIT 0x0400
#define GL_PACK_ALIGNMENT 0x0D05
#define GL_RENDERER 0x1F01

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#define GLAPI_CALL __stdcall
#else
#include <dlfcn.h>
#define GLAPI_CALL
#endif

#define GL_FUNCS(X)                                                                                                   \
    X(void, glGenTextures, (GLsizei, GLuint *))                                                                       \
    X(void, glBindTexture, (GLenum, GLuint))                                                                          \
    X(void, glTexImage2D, (GLenum, GLint, GLint, GLsizei, GLsizei, GLint, GLenum, GLenum, const void *))             \
    X(void, glTexParameteri, (GLenum, GLenum, GLint))                                                                 \
    X(void, glGenFramebuffers, (GLsizei, GLuint *))                                                                   \
    X(void, glBindFramebuffer, (GLenum, GLuint))                                                                      \
    X(void, glFramebufferTexture2D, (GLenum, GLenum, GLenum, GLuint, GLint))                                          \
    X(void, glGenRenderbuffers, (GLsizei, GLuint *))                                                                  \
    X(void, glBindRenderbuffer, (GLenum, GLuint))                                                                     \
    X(void, glRenderbufferStorage, (GLenum, GLenum, GLsizei, GLsizei))                                                \
    X(void, glFramebufferRenderbuffer, (GLenum, GLenum, GLenum, GLuint))                                              \
    X(GLenum, glCheckFramebufferStatus, (GLenum))                                                                     \
    X(void, glClearColor, (GLfloat, GLfloat, GLfloat, GLfloat))                                                       \
    X(void, glClear, (GLbitfield))                                                                                    \
    X(void, glDeleteFramebuffers, (GLsizei, const GLuint *))                                                          \
    X(void, glDeleteTextures, (GLsizei, const GLuint *))                                                              \
    X(void, glDeleteRenderbuffers, (GLsizei, const GLuint *))                                                         \
    X(GLenum, glGetError, (void))                                                                                     \
    X(void, glPixelStorei, (GLenum, GLint))                                                                           \
    X(void, glReadPixels, (GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, void *))                                   \
    X(const GLubyte *, glGetString, (GLenum))                                                                         \
    X(void, glFinish, (void))

#define GL_VAO_FUNCS(X)                                                                                               \
    X(void, glGenVertexArrays, (GLsizei, GLuint *))                                                                   \
    X(void, glBindVertexArray, (GLuint))                                                                              \
    X(void, glDeleteVertexArrays, (GLsizei, const GLuint *))

#define DECLARE(ret, name, args) static ret(GLAPI_CALL *p_##name) args;
GL_FUNCS(DECLARE)
GL_VAO_FUNCS(DECLARE)
#undef DECLARE

static GLuint g_fbo, g_tex, g_rb, g_vao;
static unsigned g_w, g_h;
static int g_depth, g_stencil, g_have_ctx;
static uint8_t *g_scratch;
static size_t g_scratch_cap;

// ---------------------------------------------------------------------------------------------------------------
// Platform: context creation, make-current, symbol lookup.
// ---------------------------------------------------------------------------------------------------------------
#ifdef _WIN32

typedef HGLRC(WINAPI *PFN_wglCreateContextAttribsARB)(HDC, HGLRC, const int *);
static HMODULE g_gl_dll;
static HWND g_wnd;
static HDC g_dc;
static HGLRC g_rc;
static HGLRC(WINAPI *w_wglCreateContext)(HDC);
static BOOL(WINAPI *w_wglDeleteContext)(HGLRC);
static BOOL(WINAPI *w_wglMakeCurrent)(HDC, HGLRC);
static PROC(WINAPI *w_wglGetProcAddress)(LPCSTR);
static int(WINAPI *w_wglChoosePixelFormat)(HDC, const PIXELFORMATDESCRIPTOR *);
static BOOL(WINAPI *w_wglSetPixelFormat)(HDC, int, const PIXELFORMATDESCRIPTOR *);

#define WGL_CONTEXT_MAJOR_VERSION_ARB 0x2091
#define WGL_CONTEXT_MINOR_VERSION_ARB 0x2092
#define WGL_CONTEXT_PROFILE_MASK_ARB 0x9126
#define WGL_CONTEXT_CORE_PROFILE_BIT_ARB 0x00000001
#define WGL_CONTEXT_ES2_PROFILE_BIT_EXT 0x00000004

static void *plat_proc(const char *name) {
    void *p = (void *)w_wglGetProcAddress(name);
    // wglGetProcAddress answers 0, 1, 2, 3 or -1 for "not an extension": GL 1.1 entry points live in opengl32.dll itself.
    if (p == NULL || p == (void *)1 || p == (void *)2 || p == (void *)3 || p == (void *)(intptr_t)-1) p = (void *)GetProcAddress(g_gl_dll, name);
    return p;
}

static int plat_load(void) {
    if (g_gl_dll) return 1;
    // Mesa's software opengl32.dll next to the executable (CI, machines without a GPU driver) wins over the system one:
    // LoadLibrary searches the application directory first.
    g_gl_dll = LoadLibraryA("opengl32.dll");
    if (!g_gl_dll) return 0;
    *(void **)&w_wglCreateContext = (void *)GetProcAddress(g_gl_dll, "wglCreateContext");
    *(void **)&w_wglDeleteContext = (void *)GetProcAddress(g_gl_dll, "wglDeleteContext");
    *(void **)&w_wglMakeCurrent = (void *)GetProcAddress(g_gl_dll, "wglMakeCurrent");
    *(void **)&w_wglGetProcAddress = (void *)GetProcAddress(g_gl_dll, "wglGetProcAddress");
    // The pixel format must come from the same OpenGL module that creates the context (Mesa's opengl32.dll has its own format list).
    *(void **)&w_wglChoosePixelFormat = (void *)GetProcAddress(g_gl_dll, "wglChoosePixelFormat");
    *(void **)&w_wglSetPixelFormat = (void *)GetProcAddress(g_gl_dll, "wglSetPixelFormat");
    return w_wglCreateContext && w_wglDeleteContext && w_wglMakeCurrent && w_wglGetProcAddress;
}

static int plat_create(unsigned kind, unsigned major, unsigned minor, int core) {
    (void)minor;
    if (!plat_load()) return 0;
    g_wnd = CreateWindowExA(0, "STATIC", "parlor-gl", WS_POPUP, 0, 0, 16, 16, NULL, NULL, GetModuleHandleA(NULL), NULL);
    if (!g_wnd) return 0;
    g_dc = GetDC(g_wnd);
    PIXELFORMATDESCRIPTOR pfd;
    memset(&pfd, 0, sizeof pfd);
    pfd.nSize = sizeof pfd;
    pfd.nVersion = 1;
    pfd.dwFlags = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER;
    pfd.iPixelType = PFD_TYPE_RGBA;
    pfd.cColorBits = 32;
    pfd.cDepthBits = 24;
    pfd.cStencilBits = 8;
    int pf = w_wglChoosePixelFormat ? w_wglChoosePixelFormat(g_dc, &pfd) : ChoosePixelFormat(g_dc, &pfd);
    if (!pf || !(w_wglSetPixelFormat ? w_wglSetPixelFormat(g_dc, pf, &pfd) : SetPixelFormat(g_dc, pf, &pfd))) return 0;
    // A throwaway legacy context is needed to reach wglCreateContextAttribsARB.
    HGLRC legacy = w_wglCreateContext(g_dc);
    if (!legacy || !w_wglMakeCurrent(g_dc, legacy)) return 0;
    PFN_wglCreateContextAttribsARB create_attribs = (PFN_wglCreateContextAttribsARB)w_wglGetProcAddress("wglCreateContextAttribsARB");
    HGLRC rc = NULL;
    if (create_attribs) {
        // Highest first: asking for a version the driver lacks fails rather than rounding down.
        static const int vers[][2] = {{4, 6}, {4, 5}, {4, 3}, {4, 1}, {3, 3}};
        if (kind == 2 || kind == 4) {
            int attribs[] = {WGL_CONTEXT_MAJOR_VERSION_ARB, kind == 4 || major >= 3 ? 3 : 2, WGL_CONTEXT_MINOR_VERSION_ARB, 0,
                             WGL_CONTEXT_PROFILE_MASK_ARB, WGL_CONTEXT_ES2_PROFILE_BIT_EXT, 0};
            rc = create_attribs(g_dc, NULL, attribs);
        } else if (core) {
            for (size_t i = 0; i < sizeof vers / sizeof vers[0] && !rc; i++) {
                int attribs[] = {WGL_CONTEXT_MAJOR_VERSION_ARB, vers[i][0], WGL_CONTEXT_MINOR_VERSION_ARB, vers[i][1],
                                 WGL_CONTEXT_PROFILE_MASK_ARB, WGL_CONTEXT_CORE_PROFILE_BIT_ARB, 0};
                rc = create_attribs(g_dc, NULL, attribs);
            }
        }
    }
    if (!rc && core == 0 && kind == 1) { rc = legacy; legacy = NULL; }   // a compatibility context is what the legacy call gives
    w_wglMakeCurrent(NULL, NULL);
    if (legacy) w_wglDeleteContext(legacy);
    if (!rc) return 0;
    g_rc = rc;
    return w_wglMakeCurrent(g_dc, g_rc) ? 1 : 0;
}

static void plat_make_current(void) { w_wglMakeCurrent(g_dc, g_rc); }
static void plat_release(void) { w_wglMakeCurrent(NULL, NULL); }
static void plat_destroy(void) {
    w_wglMakeCurrent(NULL, NULL);
    if (g_rc) w_wglDeleteContext(g_rc);
    g_rc = NULL;
    if (g_wnd) {
        if (g_dc) ReleaseDC(g_wnd, g_dc);
        DestroyWindow(g_wnd);   // fails harmlessly from another thread than the one that created it: the window is hidden and 16x16
    }
    g_wnd = NULL;
    g_dc = NULL;
}

#else  // ---- Linux: EGL via dlopen --------------------------------------------------------------------------------

typedef void *EGLDisplay;
typedef void *EGLConfig;
typedef void *EGLContext;
typedef void *EGLSurface;
typedef int EGLint;
typedef unsigned int EGLenum;
typedef unsigned int EGLBoolean;

#define EGL_NONE 0x3038
#define EGL_SURFACE_TYPE 0x3033
#define EGL_PBUFFER_BIT 0x0001
#define EGL_RENDERABLE_TYPE 0x3040
#define EGL_OPENGL_BIT 0x0008
#define EGL_OPENGL_ES2_BIT 0x0004
#define EGL_OPENGL_ES3_BIT 0x0040
#define EGL_OPENGL_API 0x30A2
#define EGL_OPENGL_ES_API 0x30A0
#define EGL_RED_SIZE 0x3024
#define EGL_GREEN_SIZE 0x3023
#define EGL_BLUE_SIZE 0x3022
#define EGL_ALPHA_SIZE 0x3021
#define EGL_WIDTH 0x3057
#define EGL_HEIGHT 0x3056
#define EGL_CONTEXT_MAJOR_VERSION 0x3098
#define EGL_CONTEXT_MINOR_VERSION 0x30FB
#define EGL_CONTEXT_CLIENT_VERSION 0x3098
#define EGL_CONTEXT_OPENGL_PROFILE_MASK 0x30FD
#define EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT 0x00000001
#define EGL_PLATFORM_SURFACELESS_MESA 0x31DD
#define EGL_NO_SURFACE ((EGLSurface)0)

static void *g_egl_lib, *g_gl_lib;
static EGLDisplay g_dpy;
static EGLContext g_ctx;
static EGLSurface g_surf;
static EGLDisplay (*e_GetDisplay)(void *);
static EGLDisplay (*e_GetPlatformDisplay)(EGLenum, void *, const EGLint *);
static EGLBoolean (*e_Initialize)(EGLDisplay, EGLint *, EGLint *);
static EGLBoolean (*e_BindAPI)(EGLenum);
static EGLBoolean (*e_ChooseConfig)(EGLDisplay, const EGLint *, EGLConfig *, EGLint, EGLint *);
static EGLContext (*e_CreateContext)(EGLDisplay, EGLConfig, EGLContext, const EGLint *);
static EGLSurface (*e_CreatePbufferSurface)(EGLDisplay, EGLConfig, const EGLint *);
static EGLBoolean (*e_MakeCurrent)(EGLDisplay, EGLSurface, EGLSurface, EGLContext);
static EGLBoolean (*e_DestroyContext)(EGLDisplay, EGLContext);
static EGLBoolean (*e_DestroySurface)(EGLDisplay, EGLSurface);
static void *(*e_GetProcAddress)(const char *);

static void *plat_proc(const char *name) {
    void *p = e_GetProcAddress ? e_GetProcAddress(name) : NULL;
    if (!p && g_gl_lib) p = dlsym(g_gl_lib, name);
    return p;
}

static int plat_load(void) {
    if (g_egl_lib) return 1;
    g_egl_lib = dlopen("libEGL.so.1", RTLD_NOW | RTLD_GLOBAL);
    if (!g_egl_lib) return 0;
#define E(n) *(void **)&e_##n = dlsym(g_egl_lib, "egl" #n)
    E(GetDisplay); E(GetPlatformDisplay); E(Initialize); E(BindAPI); E(ChooseConfig); E(CreateContext);
    E(CreatePbufferSurface); E(MakeCurrent); E(DestroyContext); E(DestroySurface); E(GetProcAddress);
#undef E
    g_gl_lib = dlopen("libGL.so.1", RTLD_NOW | RTLD_GLOBAL);
    if (!g_gl_lib) g_gl_lib = dlopen("libGLESv2.so.2", RTLD_NOW | RTLD_GLOBAL);
    return e_GetDisplay && e_Initialize && e_BindAPI && e_ChooseConfig && e_CreateContext && e_MakeCurrent && e_GetProcAddress;
}

static int plat_create(unsigned kind, unsigned major, unsigned minor, int core) {
    (void)minor;
    if (!plat_load()) return 0;
    g_dpy = NULL;
    if (e_GetPlatformDisplay) g_dpy = e_GetPlatformDisplay(EGL_PLATFORM_SURFACELESS_MESA, NULL, NULL);
    if (!g_dpy) g_dpy = e_GetDisplay(NULL);
    EGLint vmaj = 0, vmin = 0;
    if (!g_dpy || !e_Initialize(g_dpy, &vmaj, &vmin)) return 0;
    int es = (kind == 2 || kind == 4);
    if (!e_BindAPI(es ? EGL_OPENGL_ES_API : EGL_OPENGL_API)) return 0;
    EGLint cfg_attr[] = {EGL_SURFACE_TYPE, EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE, es ? (kind == 4 || major >= 3 ? EGL_OPENGL_ES3_BIT : EGL_OPENGL_ES2_BIT) : EGL_OPENGL_BIT,
                         EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_NONE};
    EGLConfig cfg = NULL;
    EGLint n = 0;
    if (!e_ChooseConfig(g_dpy, cfg_attr, &cfg, 1, &n) || n < 1) return 0;
    EGLContext ctx = NULL;
    if (es) {
        EGLint a[] = {EGL_CONTEXT_CLIENT_VERSION, (EGLint)(kind == 4 || major >= 3 ? 3 : 2), EGL_NONE};
        ctx = e_CreateContext(g_dpy, cfg, NULL, a);
    } else if (core) {
        static const int vers[][2] = {{4, 6}, {4, 5}, {4, 3}, {4, 1}, {3, 3}};
        for (size_t i = 0; i < sizeof vers / sizeof vers[0] && !ctx; i++) {
            EGLint a[] = {EGL_CONTEXT_MAJOR_VERSION, vers[i][0], EGL_CONTEXT_MINOR_VERSION, vers[i][1], EGL_CONTEXT_OPENGL_PROFILE_MASK, EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT, EGL_NONE};
            ctx = e_CreateContext(g_dpy, cfg, NULL, a);
        }
    } else {
        EGLint a[] = {EGL_NONE};
        ctx = e_CreateContext(g_dpy, cfg, NULL, a);
    }
    if (!ctx) return 0;
    g_ctx = ctx;
    // Surfaceless contexts need no surface; a 1x1 pbuffer is the fallback for drivers that insist.
    if (!e_MakeCurrent(g_dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, g_ctx)) {
        EGLint pb[] = {EGL_WIDTH, 1, EGL_HEIGHT, 1, EGL_NONE};
        g_surf = e_CreatePbufferSurface ? e_CreatePbufferSurface(g_dpy, cfg, pb) : EGL_NO_SURFACE;
        if (g_surf == EGL_NO_SURFACE || !e_MakeCurrent(g_dpy, g_surf, g_surf, g_ctx)) return 0;
    }
    return 1;
}

static void plat_make_current(void) { e_MakeCurrent(g_dpy, g_surf, g_surf, g_ctx); }
static void plat_release(void) { e_MakeCurrent(g_dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, NULL); }
static void plat_destroy(void) {
    if (!g_dpy) return;
    e_MakeCurrent(g_dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, NULL);
    if (g_ctx) e_DestroyContext(g_dpy, g_ctx);
    if (g_surf != EGL_NO_SURFACE && e_DestroySurface) e_DestroySurface(g_dpy, g_surf);
    g_ctx = NULL;
    g_surf = EGL_NO_SURFACE;
}
#endif

// ---------------------------------------------------------------------------------------------------------------
// Public contract (parlor_gl.h)
// ---------------------------------------------------------------------------------------------------------------
static int load_gl(int need_vao) {
#define LOAD(ret, name, args) \
    if (!(*(void **)&p_##name = plat_proc(#name))) { fprintf(stderr, "[gl] missing " #name "\n"); return 0; }
    GL_FUNCS(LOAD)
    if (need_vao) {
        GL_VAO_FUNCS(LOAD)
    }
#undef LOAD
    return 1;
}

int parlor_gl_supports(unsigned kind, unsigned major, unsigned minor) {
    (void)major; (void)minor;
    return kind >= 1 && kind <= 4;   // 1 GL compat, 2 GLES2, 3 GL core, 4 GLES3; whether the driver delivers is decided by create
}

int parlor_gl_create(unsigned kind, unsigned major, unsigned minor, int depth, int stencil) {
    if (g_have_ctx) return 1;
    if (!parlor_gl_supports(kind, major, minor)) return 0;
    g_depth = depth; g_stencil = stencil;
    int core = (kind == 3) || (kind == 1 && major >= 3);
    if (!plat_create(kind, major, minor, core)) return 0;
    if (!load_gl(core)) { plat_destroy(); return 0; }
    // Core profile draws need a vertex array object. libretro-common's glsm (Mupen64Plus-Next) draws without one unless
    // the frontend keeps a default VAO bound, so we do (re-bound at every make_current), as the Apple bridge does.
    if (core) p_glGenVertexArrays(1, &g_vao);
    g_have_ctx = 1;
    return 1;
}

void parlor_gl_make_current(void) {
    if (!g_have_ctx) return;
    plat_make_current();
    if (g_vao) p_glBindVertexArray(g_vao);
}

void parlor_gl_release(void) {
    if (!g_have_ctx) return;
    plat_release();
}

int parlor_gl_resize(unsigned w, unsigned h) {
    if (!g_have_ctx || !w || !h) return 0;
    parlor_gl_make_current();
    if (g_fbo && w <= g_w && h <= g_h) return 1;
    if (g_fbo) { p_glDeleteFramebuffers(1, &g_fbo); p_glDeleteTextures(1, &g_tex); if (g_rb) p_glDeleteRenderbuffers(1, &g_rb); g_rb = 0; }
    g_w = w; g_h = h;
    p_glGenTextures(1, &g_tex);
    p_glBindTexture(GL_TEXTURE_2D, g_tex);
    p_glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, (GLsizei)w, (GLsizei)h, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    p_glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    p_glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    p_glGenFramebuffers(1, &g_fbo);
    p_glBindFramebuffer(GL_FRAMEBUFFER, g_fbo);
    p_glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, g_tex, 0);
    if (g_depth || g_stencil) {
        p_glGenRenderbuffers(1, &g_rb);
        p_glBindRenderbuffer(GL_RENDERBUFFER, g_rb);
        p_glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8, (GLsizei)w, (GLsizei)h);
        p_glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT, GL_RENDERBUFFER, g_rb);
    }
    if (p_glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) return 0;
    p_glClearColor(0, 0, 0, 1);   // never show uninitialised memory around what the core draws
    p_glClear(GL_COLOR_BUFFER_BIT | (g_rb ? GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT : 0));
    return 1;
}

uintptr_t parlor_gl_fbo(void) { return (uintptr_t)g_fbo; }

void *parlor_gl_proc(const char *name) { return g_have_ctx ? plat_proc(name) : NULL; }

int parlor_gl_read_bgra(unsigned w, unsigned h, int bottom_left, uint8_t *dst) {
    if (!g_have_ctx || !g_fbo || w > g_w || h > g_h) return 0;
    parlor_gl_make_current();
    size_t n = (size_t)w * h * 4;
    if (g_scratch_cap < n) { free(g_scratch); g_scratch = (uint8_t *)malloc(n); g_scratch_cap = g_scratch ? n : 0; if (!g_scratch) return 0; }
    p_glBindFramebuffer(GL_FRAMEBUFFER, g_fbo);
    p_glPixelStorei(GL_PACK_ALIGNMENT, 1);
    p_glReadPixels(0, 0, (GLsizei)w, (GLsizei)h, GL_RGBA, GL_UNSIGNED_BYTE, g_scratch);
    if (getenv("PARLOR_GL_DEBUG")) {
        size_t nz = 0; for (size_t i = 0; i < n; i += 4) if (g_scratch[i] | g_scratch[i+1] | g_scratch[i+2]) nz++;
        fprintf(stderr, "[gl] read %ux%u fbo %u err 0x%x nonblack %zu\n", w, h, g_fbo, p_glGetError(), nz);
    }
    for (unsigned y = 0; y < h; y++) {
        const uint8_t *s = g_scratch + (size_t)(bottom_left ? h - 1 - y : y) * w * 4;
        uint8_t *d = dst + (size_t)y * w * 4;
        for (unsigned x = 0; x < w; x++) { d[x*4] = s[x*4+2]; d[x*4+1] = s[x*4+1]; d[x*4+2] = s[x*4]; d[x*4+3] = 255; }
    }
    return 1;
}

const char *parlor_gl_renderer(void) {
    if (!g_have_ctx) return "";
    parlor_gl_make_current();
    const char *r = (const char *)p_glGetString(GL_RENDERER);
    return r ? r : "";
}

void parlor_gl_destroy(void) {
    if (!g_have_ctx) return;
    parlor_gl_make_current();
    if (g_fbo) { p_glDeleteFramebuffers(1, &g_fbo); p_glDeleteTextures(1, &g_tex); if (g_rb) p_glDeleteRenderbuffers(1, &g_rb); }
    if (g_vao) p_glDeleteVertexArrays(1, &g_vao);
    g_vao = 0;
    g_fbo = g_tex = g_rb = 0; g_w = g_h = 0;
    free(g_scratch); g_scratch = NULL; g_scratch_cap = 0;
    plat_destroy();
    g_have_ctx = 0;
}
