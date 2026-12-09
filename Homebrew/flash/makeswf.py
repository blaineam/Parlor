#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""A tiny SWF writer and ActionScript 1 (AVM1) compiler, Python 3 standard library only.

Writes "Burrow Pop" (burrowpop.swf), an original Parlor game, from the description in burrowpop.py. No Adobe or
Macromedia tool, font, library or asset is involved: the shapes are polygons computed here, the code is a small
expression compiler to AVM1 bytecode, and the file layout follows the public SWF File Format Specification.
"""
import struct, zlib, math

# --- bit packing -------------------------------------------------------------------------------------------------

class Bits:
    def __init__(self): self.bits = []
    def u(self, value, n):
        for i in range(n - 1, -1, -1): self.bits.append((value >> i) & 1)
    def s(self, value, n): self.u(value & ((1 << n) - 1), n)
    def align(self):
        while len(self.bits) % 8: self.bits.append(0)
    def bytes(self):
        self.align()
        return bytes(int(''.join(map(str, self.bits[i:i + 8])), 2) for i in range(0, len(self.bits), 8))

def nbits_signed(*values):
    m = max(abs(v) for v in values) if values else 0
    return max(2, m.bit_length() + 1)

def rect(xmin, xmax, ymin, ymax):
    n = nbits_signed(xmin, xmax, ymin, ymax)
    b = Bits(); b.u(n, 5)
    for v in (xmin, xmax, ymin, ymax): b.s(v, n)
    return b.bytes()

def tag(code, body):
    if len(body) < 63: return struct.pack('<H', (code << 6) | len(body)) + body
    return struct.pack('<HI', (code << 6) | 63, len(body)) + body

def tw(px): return int(round(px * 20))

# --- shapes ------------------------------------------------------------------------------------------------------

def shape_paths(paths, color):
    """DefineShape body for closed polygons (lists of (x, y) pixel points) in one solid fill, relative to the origin."""
    pts = [p for path in paths for p in path]
    xs = [tw(x) for x, _ in pts]; ys = [tw(y) for _, y in pts]
    bounds = rect(min(xs), max(xs), min(ys), max(ys))
    r, g, b = color
    out = bytes([1, 0, r, g, b]) + bytes([0])         # one fill style (solid RGB), no line styles
    out += bytes([0x10])                               # NumFillBits = 1, NumLineBits = 0
    bits = Bits()
    cx = cy = 0
    for path in paths:
        points = [(tw(x), tw(y)) for x, y in path]
        bits.u(0, 1); bits.u(0, 1); bits.u(0, 1); bits.u(1, 1); bits.u(0, 1); bits.u(1, 1)   # style change: fill style 1, move
        mx, my = points[0]
        n = nbits_signed(mx, my); bits.u(n, 5); bits.s(mx, n); bits.s(my, n); bits.u(1, 1)    # fill style 1
        cx, cy = mx, my
        for (px, py) in points[1:] + [points[0]]:
            dx, dy = px - cx, py - cy
            if dx == 0 and dy == 0: continue
            n = nbits_signed(dx, dy)
            bits.u(1, 1); bits.u(1, 1); bits.u(n - 2, 4); bits.u(1, 1); bits.s(dx, n); bits.s(dy, n)
            cx, cy = px, py
    bits.u(0, 6)                                       # end of shape
    return bounds + out + bits.bytes()

def ellipse(cx, cy, rx, ry, steps=28):
    return [(cx + rx * math.cos(2 * math.pi * i / steps), cy + ry * math.sin(2 * math.pi * i / steps)) for i in range(steps)]

def rrect(x, y, w, h, r, steps=6):
    pts = []
    for (ox, oy, a0) in ((x + w - r, y + r, -90), (x + w - r, y + h - r, 0), (x + r, y + h - r, 90), (x + r, y + r, 180)):
        for i in range(steps + 1):
            a = math.radians(a0 + 90 * i / steps); pts.append((ox + r * math.cos(a), oy + r * math.sin(a)))
    return pts

def box(x, y, w, h): return [(x, y), (x + w, y), (x + w, y + h), (x, y + h)]

# --- tags --------------------------------------------------------------------------------------------------------

def define_shape(cid, paths, color): return tag(2, struct.pack('<H', cid) + shape_paths(paths, color))

def place(depth, cid=None, x=0, y=0, name=None, move=False):
    flags = 0x04
    if cid is not None: flags |= 0x02
    if name: flags |= 0x20
    if move: flags |= 0x01
    b = struct.pack('<BH', flags, depth)
    if cid is not None: b += struct.pack('<H', cid)
    m = Bits(); m.u(0, 1); m.u(0, 1)
    n = nbits_signed(tw(x), tw(y)); m.u(n, 5); m.s(tw(x), n); m.s(tw(y), n)
    b += m.bytes()
    if name: b += name.encode() + b'\0'
    return tag(26, b)

def define_sprite(cid, children):
    body = struct.pack('<HH', cid, 1)
    for depth, child in children: body += place(depth, child)
    body += tag(1, b'') + tag(0, b'')
    return tag(39, body)

def edit_text(cid, x, y, w, h, text, rgb=(255, 255, 255), variable=''):
    body = struct.pack('<H', cid) + rect(tw(x), tw(x + w), tw(y), tw(y + h))
    body += bytes([0x80 | 0x08 | 0x04, 0x10])           # has text, read only, has colour | not selectable
    body += bytes([rgb[0], rgb[1], rgb[2], 255])
    body += variable.encode() + b'\0' + text.encode() + b'\0'   # variable name, initial text
    return tag(37, body)

# --- ActionScript 1 (AVM1) ---------------------------------------------------------------------------------------

class N:  # expression nodes
    pass

def num(v): n = N(); n.k = 'num'; n.v = v; return n
def st(v): n = N(); n.k = 'str'; n.v = v; return n
def boolean(v): n = N(); n.k = 'bool'; n.v = v; return n
def undef(): n = N(); n.k = 'undef'; return n
def var(name): n = N(); n.k = 'var'; n.v = name; return n
def mem(obj, name): n = N(); n.k = 'mem'; n.o = obj; n.v = name; return n
def bin(op, a, b): n = N(); n.k = 'bin'; n.v = op; n.a = a; n.b = b; return n
def notx(a): n = N(); n.k = 'not'; n.a = a; return n
def callm(obj, name, *args): n = N(); n.k = 'callm'; n.o = obj; n.v = name; n.args = list(args); return n
def callf(name, *args): n = N(); n.k = 'callf'; n.v = name; n.args = list(args); return n
def new(cls, *args): n = N(); n.k = 'new'; n.v = cls; n.args = list(args); return n
def func(params, body): n = N(); n.k = 'func'; n.params = params; n.body = body; return n

def setv(name, e): n = N(); n.k = 'setv'; n.v = name; n.e = e; return n
def setm(obj, name, e): n = N(); n.k = 'setm'; n.o = obj; n.v = name; n.e = e; return n
def ifs(cond, then, els=None): n = N(); n.k = 'if'; n.c = cond; n.t = then; n.f = els or []; return n
def ret(e=None): n = N(); n.k = 'ret'; n.e = e; return n
def do(e): n = N(); n.k = 'do'; n.e = e; return n

OPS = {'+': 0x47, '-': 0x0B, '*': 0x0C, '/': 0x0D, '%': 0x3F, '<': 0x48, '==': 0x49, '&&': 0x10, '||': 0x11}

class Code:
    def __init__(self): self.items = []; self.labels = 0
    def raw(self, b): self.items.append(b)
    def label(self): self.labels += 1; return self.labels
    def push(self, *vals):
        body = b''
        for v in vals:
            if isinstance(v, str): body += b'\0' + v.encode() + b'\0'
            elif v is None: body += b'\3'
            elif isinstance(v, float): body += b'\1' + struct.pack('<f', v)
            elif isinstance(v, bool): body += b'\5' + bytes([int(v)])
            else: body += b'\7' + struct.pack('<i', v)
        self.raw(bytes([0x96]) + struct.pack('<H', len(body)) + body)
    def jump(self, op, lab): self.items.append(('j', op, lab))
    def mark(self, lab): self.items.append(('l', lab))
    def assemble(self):
        offsets = {}; pos = 0
        for it in self.items:
            if isinstance(it, bytes): pos += len(it)
            elif it[0] == 'j': pos += 5
            else: offsets[it[1]] = pos
        out = b''; pos = 0
        for it in self.items:
            if isinstance(it, bytes): out += it; pos += len(it)
            elif it[0] == 'j':
                pos += 5
                out += bytes([it[1]]) + struct.pack('<H', 2) + struct.pack('<h', offsets[it[2]] - pos)
            else: pass
        return out

def expr(c, e):
    k = e.k
    if k == 'num': c.push(float(e.v) if isinstance(e.v, float) else int(e.v))
    elif k == 'str': c.push(e.v)
    elif k == 'bool': c.raw(bytes([0x96, 2, 0, 5, int(e.v)]))
    elif k == 'undef': c.push(None)
    elif k == 'var': c.push(e.v); c.raw(b'\x1c')
    elif k == 'mem': expr(c, e.o); c.push(e.v); c.raw(b'\x4e')
    elif k == 'not': expr(c, e.a); c.raw(b'\x12')
    elif k == 'bin':
        op = e.v
        if op == '>': expr(c, e.b); expr(c, e.a); c.raw(bytes([OPS['<']]))
        elif op == '<=': expr(c, e.b); expr(c, e.a); c.raw(bytes([OPS['<']])); c.raw(b'\x12')
        elif op == '>=': expr(c, e.a); expr(c, e.b); c.raw(bytes([OPS['<']])); c.raw(b'\x12')
        elif op == '!=': expr(c, e.a); expr(c, e.b); c.raw(bytes([OPS['==']])); c.raw(b'\x12')
        else: expr(c, e.a); expr(c, e.b); c.raw(bytes([OPS[op]]))
    elif k == 'callm':
        for a in reversed(e.args): expr(c, a)
        c.push(len(e.args)); expr(c, e.o); c.push(e.v); c.raw(b'\x52')
    elif k == 'callf':
        for a in reversed(e.args): expr(c, a)
        c.push(len(e.args)); c.push(e.v); c.raw(b'\x3d')
    elif k == 'new':
        for a in reversed(e.args): expr(c, a)
        c.push(len(e.args)); c.push(e.v); c.raw(b'\x40')
    elif k == 'func':
        body = compile_block(e.body)
        head = b'\0' + struct.pack('<H', len(e.params)) + b''.join(p.encode() + b'\0' for p in e.params) + struct.pack('<H', len(body))
        c.raw(bytes([0x9B]) + struct.pack('<H', len(head)) + head)
        c.raw(body)
    else: raise ValueError(k)

def stmt(c, s):
    k = s.k
    if k == 'setv': c.push(s.v); expr(c, s.e); c.raw(b'\x1d')
    elif k == 'setm': expr(c, s.o); c.push(s.v); expr(c, s.e); c.raw(b'\x4f')
    elif k == 'do': expr(c, s.e); c.raw(b'\x17')
    elif k == 'ret':
        if s.e is None: c.push(None)
        else: expr(c, s.e)
        c.raw(b'\x3e')
    elif k == 'if':
        els, end = c.label(), c.label()
        expr(c, s.c); c.raw(b'\x12'); c.jump(0x9D, els)
        for t in s.t: stmt(c, t)
        if s.f: c.jump(0x99, end)
        c.mark(els)
        for t in s.f: stmt(c, t)
        c.mark(end)
    else: raise ValueError(k)

def compile_block(stmts):
    c = Code()
    for s in stmts: stmt(c, s)
    return c.assemble()

def do_action(stmts): return tag(12, compile_block(stmts) + b'\0')

# --- the movie ---------------------------------------------------------------------------------------------------

def movie(width, height, fps, tags, background, version=8):
    body = rect(0, tw(width), 0, tw(height)) + struct.pack('<HH', fps << 8, 1)
    body += tag(9, bytes(background)) + b''.join(tags) + tag(1, b'') + tag(0, b'')
    out = b'FWS' + bytes([version]) + struct.pack('<I', 8 + len(body)) + body
    return out

def compressed(swf):
    """The same movie as a CWS file (zlib after the first 8 bytes), to exercise compressed movies."""
    return b'CWS' + swf[3:8] + zlib.compress(swf[8:], 9)
