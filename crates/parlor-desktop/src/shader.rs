// SPDX-License-Identifier: AGPL-3.0-or-later
//! The CRT and LCD pictures as a real GL post-process: the game's own texture drawn through a fragment shader inside the window's
//! GL context (an egui paint callback), the way the Apple app's shader chain filters the frame. The shapes drawn over the picture in
//! player.rs (scanline stripes, a grid of lines) stay as the fallback when the shader cannot be built, for example on a driver
//! without GL 3.3: the first callback compiles the program, and a failure turns the chain off for the rest of the run.
use eframe::egui::{self, Rect};
use eframe::egui_glow;
use eframe::glow::{self, HasContext};
use std::sync::{Arc, Mutex};

const VERT: &str = "#version 330 core
out vec2 uv;
void main() {
    vec2 p = vec2(float(gl_VertexID & 1), float((gl_VertexID >> 1) & 1)) * 2.0 - 1.0;
    uv = vec2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
    gl_Position = vec4(p, 0.0, 1.0);
}";

/// u_mode 0 = CRT: horizontal bloom, scanline beam profile, aperture-grille triads when the output is dense enough, vignette.
/// u_mode 1 = LCD: crisp cells with a thin dark gutter and a faint floor, so black is never pure black.
const FRAG: &str = "#version 330 core
uniform sampler2D u_tex;
uniform vec2 u_tex_size;
uniform vec2 u_out;
uniform int u_mode;
in vec2 uv;
out vec4 o;
vec3 tap(vec2 p) { return texture(u_tex, p).rgb; }
void main() {
    vec2 px = uv * u_tex_size;
    vec3 col;
    if (u_mode == 0) {
        vec2 t = vec2(1.0 / u_tex_size.x, 0.0);
        vec3 c0 = tap(uv);
        vec3 glow = (tap(uv + t) + tap(uv - t) + tap(uv + 2.0 * t) + tap(uv - 2.0 * t)) * 0.25;
        col = mix(c0, max(c0, glow), 0.5) + glow * 0.10;
        float row = fract(px.y);
        float beam = 0.55 + 0.45 * sin(row * 3.14159265);
        float lum = dot(col, vec3(0.299, 0.587, 0.114));
        beam = mix(beam, 1.0, lum * 0.35);
        col *= beam;
        float tri = mod(gl_FragCoord.x, 3.0);
        vec3 mask = vec3(tri < 1.0 ? 1.0 : 0.78, (tri >= 1.0 && tri < 2.0) ? 1.0 : 0.78, tri >= 2.0 ? 1.0 : 0.78);
        float dense = clamp((u_out.y / u_tex_size.y - 2.0) / 2.0, 0.0, 1.0);
        col *= mix(vec3(1.0), mask, dense * 0.6) * 1.08;
        vec2 d = uv - 0.5;
        col *= 1.0 - dot(d, d) * 0.55;
    } else {
        vec2 f = fract(px);
        col = texelFetch(u_tex, ivec2(floor(px)), 0).rgb;
        vec2 edge = smoothstep(0.0, 0.14, f) * (1.0 - smoothstep(0.86, 1.0, f));
        col *= mix(0.55, 1.0, edge.x * edge.y);
        col = col * 0.97 + 0.02;
    }
    o = vec4(clamp(col, 0.0, 1.0), 1.0);
}";

struct Objs {
    prog: glow::Program,
    vao: glow::VertexArray,
    u_tex: Option<glow::UniformLocation>,
    u_tex_size: Option<glow::UniformLocation>,
    u_out: Option<glow::UniformLocation>,
    u_mode: Option<glow::UniformLocation>,
}

#[derive(Default)]
struct State {
    objs: Option<Objs>,
    failed: bool,
    drawn: u64,
}

#[derive(Clone, Default)]
pub struct Chain {
    st: Arc<Mutex<State>>,
}

fn build(gl: &glow::Context) -> Result<Objs, String> {
    let v = gl.version();
    if v.is_embedded || v.major < 3 || (v.major == 3 && v.minor < 3) {
        return Err(format!("OpenGL {}.{} is below the 3.3 the filter needs", v.major, v.minor));
    }
    unsafe {
        let prog = gl.create_program()?;
        let mut shaders = vec![];
        for (kind, src) in [(glow::VERTEX_SHADER, VERT), (glow::FRAGMENT_SHADER, FRAG)] {
            let s = gl.create_shader(kind)?;
            gl.shader_source(s, src);
            gl.compile_shader(s);
            if !gl.get_shader_compile_status(s) {
                let log = gl.get_shader_info_log(s);
                gl.delete_shader(s);
                gl.delete_program(prog);
                return Err(log);
            }
            gl.attach_shader(prog, s);
            shaders.push(s);
        }
        gl.link_program(prog);
        for s in shaders {
            gl.detach_shader(prog, s);
            gl.delete_shader(s);
        }
        if !gl.get_program_link_status(prog) {
            let log = gl.get_program_info_log(prog);
            gl.delete_program(prog);
            return Err(log);
        }
        let vao = gl.create_vertex_array()?;
        Ok(Objs {
            u_tex: gl.get_uniform_location(prog, "u_tex"),
            u_tex_size: gl.get_uniform_location(prog, "u_tex_size"),
            u_out: gl.get_uniform_location(prog, "u_out"),
            u_mode: gl.get_uniform_location(prog, "u_mode"),
            prog,
            vao,
        })
    }
}

impl Chain {
    /// True once the shader could not be built here: the caller draws the overlay shapes instead.
    pub fn failed(&self) -> bool {
        self.st.lock().unwrap_or_else(|e| e.into_inner()).failed
    }

    /// How many frames the shader has drawn (the screenshot run reads it to prove the pass ran).
    pub fn drawn(&self) -> u64 {
        self.st.lock().unwrap_or_else(|e| e.into_inner()).drawn
    }

    /// The paint callback that draws `tex` (a texture egui owns, `tex_size` pixels) over `rect`. `mode` 0 = CRT, 1 = LCD.
    pub fn callback(&self, rect: Rect, tex: egui::TextureId, tex_size: [f32; 2], mode: i32) -> egui::PaintCallback {
        let st = self.st.clone();
        egui::PaintCallback {
            rect,
            callback: Arc::new(egui_glow::CallbackFn::new(move |info, painter| {
                let gl = painter.gl();
                let mut s = st.lock().unwrap_or_else(|e| e.into_inner());
                if s.failed {
                    return;
                }
                if s.objs.is_none() {
                    match build(gl) {
                        Ok(o) => s.objs = Some(o),
                        Err(e) => {
                            eprintln!("parlor: the picture filter shader is not available ({e}); using the overlay");
                            s.failed = true;
                            return;
                        }
                    }
                }
                let Some(t) = painter.texture(tex) else { return };
                let o = s.objs.as_ref().unwrap();
                let vp = info.viewport_in_pixels();
                unsafe {
                    gl.use_program(Some(o.prog));
                    gl.active_texture(glow::TEXTURE0);
                    gl.bind_texture(glow::TEXTURE_2D, Some(t));
                    gl.uniform_1_i32(o.u_tex.as_ref(), 0);
                    gl.uniform_2_f32(o.u_tex_size.as_ref(), tex_size[0], tex_size[1]);
                    gl.uniform_2_f32(o.u_out.as_ref(), vp.width_px as f32, vp.height_px as f32);
                    gl.uniform_1_i32(o.u_mode.as_ref(), mode);
                    gl.bind_vertex_array(Some(o.vao));
                    gl.draw_arrays(glow::TRIANGLE_STRIP, 0, 4);
                    gl.bind_vertex_array(None);
                    gl.use_program(None);
                }
                s.drawn += 1;
            })),
        }
    }
}
