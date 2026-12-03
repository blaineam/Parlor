// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import android.opengl.GLES30
import android.opengl.GLSurfaceView
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10

/**
 * GLES3 presenter for software-framebuffer cores: the host's BGRA frame is uploaded to a texture and
 * drawn with a sharp-bilinear shader (the GLSL twin of the Metal pass in Apple/Parlor/Sources/Renderer).
 */
class GameRenderer(private val emu: Emulator) : GLSurfaceView.Renderer {
    private var prog = 0; private var tex = 0
    private var texW = 0; private var texH = 0
    private var seq = 0L
    private var uTex = 0; private var uSize = 0
    @Volatile var scanlines = false
    @Volatile var presented = 0L; private set

    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        prog = link(VS, FS)
        uTex = GLES30.glGetUniformLocation(prog, "uTex"); uSize = GLES30.glGetUniformLocation(prog, "uSize")
        val t = IntArray(1); GLES30.glGenTextures(1, t, 0); tex = t[0]
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, tex)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE)
        texW = 0; texH = 0; seq = 0
        GLES30.glClearColor(0.043f, 0.027f, 0.125f, 1f)
    }

    override fun onSurfaceChanged(gl: GL10?, w: Int, h: Int) { GLES30.glViewport(0, 0, w, h) }

    override fun onDrawFrame(gl: GL10?) {
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, tex)
        seq = emu.takeFrame(seq) { buf, w, h ->
            GLES30.glPixelStorei(GLES30.GL_UNPACK_ALIGNMENT, 4)
            // Uploaded as RGBA; the shader swizzles because the host gives BGRA and GLES has no portable BGRA format.
            if (w != texW || h != texH) {
                GLES30.glTexImage2D(GLES30.GL_TEXTURE_2D, 0, GLES30.GL_RGBA8, w, h, 0, GLES30.GL_RGBA, GLES30.GL_UNSIGNED_BYTE, buf)
                texW = w; texH = h
            } else {
                GLES30.glTexSubImage2D(GLES30.GL_TEXTURE_2D, 0, 0, 0, w, h, GLES30.GL_RGBA, GLES30.GL_UNSIGNED_BYTE, buf)
            }
            presented++
        }
        if (texW == 0) return
        GLES30.glUseProgram(prog)
        GLES30.glUniform1i(uTex, 0)
        GLES30.glUniform2f(uSize, texW.toFloat(), texH.toFloat())
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
    }

    private fun link(vs: String, fs: String): Int {
        fun sh(type: Int, src: String): Int {
            val s = GLES30.glCreateShader(type); GLES30.glShaderSource(s, src); GLES30.glCompileShader(s)
            val ok = IntArray(1); GLES30.glGetShaderiv(s, GLES30.GL_COMPILE_STATUS, ok, 0)
            check(ok[0] != 0) { GLES30.glGetShaderInfoLog(s) }
            return s
        }
        val p = GLES30.glCreateProgram()
        GLES30.glAttachShader(p, sh(GLES30.GL_VERTEX_SHADER, vs)); GLES30.glAttachShader(p, sh(GLES30.GL_FRAGMENT_SHADER, fs))
        GLES30.glLinkProgram(p); return p
    }

    companion object {
        private const val VS = """#version 300 es
out vec2 vUV;
void main() {
  vec2 p = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
  vUV = vec2(p.x, 1.0 - p.y);
  gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);
}"""
        // Sharp-bilinear: snap to texel centres except across a ~1 output pixel seam, so pixel art stays crisp at any scale.
        private const val FS = """#version 300 es
precision highp float;
uniform sampler2D uTex; uniform vec2 uSize;
in vec2 vUV; out vec4 o;
void main() {
  vec2 px = vUV * uSize;
  vec2 fw = fwidth(px);
  vec2 f = fract(px);
  vec2 off = clamp((f - 0.5) / max(fw, vec2(1e-4)), -0.5, 0.5);
  vec2 uv = (floor(px) + 0.5 + off) / uSize;
  o = vec4(texture(uTex, uv).bgr, 1.0);
}"""
    }
}
