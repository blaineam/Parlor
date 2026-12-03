/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * gltest: an original, no-content libretro core that renders a spinning triangle with OpenGL (core 3.3 on
 * macOS, OpenGL ES 3.0 on iOS/tvOS). It exists only to test Parlor's hardware-render bridge; it is never
 * embedded in the app. Self-contained: declares just the libretro bits it needs. */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <TargetConditionals.h>
#if TARGET_OS_OSX
#include <OpenGL/gl3.h>
#define GLSL_VER "#version 330 core\n"
#else
#include <OpenGLES/ES3/gl.h>
#define GLSL_VER "#version 300 es\nprecision mediump float;\n"
#endif
#define API __attribute__((visibility("default")))

struct retro_game_info { const char *path; const void *data; size_t size; const char *meta; };
struct retro_system_info { const char *library_name, *library_version, *valid_extensions; bool need_fullpath, block_extract; };
struct retro_game_geometry { unsigned base_width, base_height, max_width, max_height; float aspect_ratio; };
struct retro_system_timing { double fps, sample_rate; };
struct retro_system_av_info { struct retro_game_geometry geometry; struct retro_system_timing timing; };
struct retro_hw_render_callback {
    unsigned context_type; void (*context_reset)(void); uintptr_t (*get_current_framebuffer)(void);
    void *(*get_proc_address)(const char *); bool depth, stencil, bottom_left_origin;
    unsigned version_major, version_minor; bool cache_context; void (*context_destroy)(void); bool debug_context;
};
typedef bool (*env_t)(unsigned, void *);
typedef void (*video_t)(const void *, unsigned, unsigned, size_t);
typedef void (*audio_t)(int16_t, int16_t);
typedef size_t (*audio_batch_t)(const int16_t *, size_t);
typedef void (*poll_t)(void);
typedef int16_t (*input_t)(unsigned, unsigned, unsigned, unsigned);
static env_t env; static video_t video; static audio_batch_t audio_batch;
static struct retro_hw_render_callback hw;
static GLuint prog, vao, vbo;
static unsigned frame_no;

static const char *VS = GLSL_VER
    "layout(location=0) in vec2 p; layout(location=1) in vec3 c; out vec3 vc; uniform float a;\n"
    "void main(){ float s=sin(a), k=cos(a); gl_Position=vec4(p.x*k-p.y*s, p.x*s+p.y*k, 0.0, 1.0); vc=c; }\n";
static const char *FS = GLSL_VER
    "in vec3 vc; out vec4 o; void main(){ o=vec4(vc,1.0); }\n";

static GLuint compile(GLenum t, const char *src) {
    GLuint s = glCreateShader(t); glShaderSource(s, 1, &src, NULL); glCompileShader(s); return s;
}
static void reset(void) {
    GLuint v = compile(GL_VERTEX_SHADER, VS), f = compile(GL_FRAGMENT_SHADER, FS);
    prog = glCreateProgram(); glAttachShader(prog, v); glAttachShader(prog, f); glLinkProgram(prog);
    static const float tri[] = { -0.7f,-0.6f, 1,0,0,   0.7f,-0.6f, 0,1,0,   0.0f,0.7f, 0,0.4f,1 };
    glGenVertexArrays(1, &vao); glBindVertexArray(vao);
    glGenBuffers(1, &vbo); glBindBuffer(GL_ARRAY_BUFFER, vbo); glBufferData(GL_ARRAY_BUFFER, sizeof tri, tri, GL_STATIC_DRAW);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 20, (void *)0); glEnableVertexAttribArray(0);
    glVertexAttribPointer(1, 3, GL_FLOAT, GL_FALSE, 20, (void *)8); glEnableVertexAttribArray(1);
}
static void destroy(void) { glDeleteProgram(prog); glDeleteBuffers(1, &vbo); glDeleteVertexArrays(1, &vao); }

API unsigned retro_api_version(void) { return 1; }
API void retro_set_environment(env_t e) { env = e; bool t = true; e(18, &t); }
API void retro_set_video_refresh(video_t v) { video = v; }
API void retro_set_audio_sample(audio_t a) { (void)a; }
API void retro_set_audio_sample_batch(audio_batch_t a) { audio_batch = a; }
API void retro_set_input_poll(poll_t p) { (void)p; }
API void retro_set_input_state(input_t i) { (void)i; }
API void retro_init(void) {}
API void retro_deinit(void) {}
API void retro_get_system_info(struct retro_system_info *i) {
    memset(i, 0, sizeof *i); i->library_name = "gltest"; i->library_version = "1"; i->valid_extensions = "";
}
API void retro_get_system_av_info(struct retro_system_av_info *i) {
    i->geometry = (struct retro_game_geometry){ 320, 240, 640, 480, 4.0f / 3.0f };
    i->timing = (struct retro_system_timing){ 60.0, 48000.0 };
}
API bool retro_load_game(const struct retro_game_info *g) {
    (void)g;
    memset(&hw, 0, sizeof hw);
    unsigned pref = 0;
    if (!env(56, &pref)) pref = TARGET_OS_OSX ? 3 : 4;
    hw.context_type = pref; hw.context_reset = reset; hw.context_destroy = destroy;
    hw.bottom_left_origin = true; hw.depth = true; hw.stencil = true;
    hw.version_major = pref == 3 ? 3 : 3; hw.version_minor = pref == 3 ? 3 : 0;
    unsigned fmt = 1; env(10, &fmt);
    return env(14, &hw);
}
API void retro_unload_game(void) {}
API void retro_reset(void) {}
API void retro_run(void) {
    glBindFramebuffer(GL_FRAMEBUFFER, (GLuint)hw.get_current_framebuffer());
    glViewport(0, 0, 320, 240);
    glClearColor(0.05f, 0.1f, 0.3f, 1); glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
    glUseProgram(prog); glUniform1f(glGetUniformLocation(prog, "a"), frame_no * 0.05f);
    glBindVertexArray(vao); glDrawArrays(GL_TRIANGLES, 0, 3);
    frame_no++;
    int16_t silence[800 * 2]; memset(silence, 0, sizeof silence);
    audio_batch(silence, 800);
    video((const void *)(intptr_t)-1, 320, 240, 0);
}
API size_t retro_serialize_size(void) { return 4; }
API bool retro_serialize(void *d, size_t n) { if (n < 4) return false; memcpy(d, &frame_no, 4); return true; }
API bool retro_unserialize(const void *d, size_t n) { if (n < 4) return false; memcpy(&frame_no, d, 4); return true; }
API void *retro_get_memory_data(unsigned id) { (void)id; return NULL; }
API size_t retro_get_memory_size(unsigned id) { (void)id; return 0; }
API void retro_cheat_reset(void) {}
API void retro_cheat_set(unsigned i, bool e, const char *c) { (void)i; (void)e; (void)c; }
API bool retro_load_game_special(unsigned t, const struct retro_game_info *g, size_t n) { (void)t; (void)g; (void)n; return false; }
API unsigned retro_get_region(void) { return 0; }
API void retro_set_controller_port_device(unsigned p, unsigned d) { (void)p; (void)d; }
