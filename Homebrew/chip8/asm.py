#!/usr/bin/env python3
"""Tiny CHIP-8 assembler, just enough for Drop Catch (original, written for Parlor).
Usage: asm.py source.c8s out.ch8   -- one instruction per line, ';' comments, 'label:' labels,
'db 0x..,0x..' data. Mnemonics follow Cowgod's reference."""
import re, sys

def reg(t):
    m = re.fullmatch(r'[vV]([0-9a-fA-F])', t)
    if not m: raise ValueError(f'bad register {t}')
    return int(m.group(1), 16)

def num(t, labels):
    t = t.strip()
    return labels[t] if t in labels else int(t, 0)

def enc(op, args, labels):
    a = [x.strip() for x in args]
    u = [x.upper() for x in a]
    if op == 'CLS': return 0x00E0
    if op == 'RET': return 0x00EE
    if op == 'JP': return 0x1000 | num(a[0], labels)
    if op == 'CALL': return 0x2000 | num(a[0], labels)
    if op == 'SE':
        return (0x5000 | reg(a[0]) << 8 | reg(a[1]) << 4) if re.fullmatch(r'[vV][0-9a-fA-F]', a[1]) else (0x3000 | reg(a[0]) << 8 | num(a[1], labels))
    if op == 'SNE':
        return (0x9000 | reg(a[0]) << 8 | reg(a[1]) << 4) if re.fullmatch(r'[vV][0-9a-fA-F]', a[1]) else (0x4000 | reg(a[0]) << 8 | num(a[1], labels))
    if op == 'ADD':
        return (0x8004 | reg(a[0]) << 8 | reg(a[1]) << 4) if re.fullmatch(r'[vV][0-9a-fA-F]', a[1]) else (0x7000 | reg(a[0]) << 8 | num(a[1], labels))
    if op == 'SUB': return 0x8005 | reg(a[0]) << 8 | reg(a[1]) << 4
    if op == 'RND': return 0xC000 | reg(a[0]) << 8 | num(a[1], labels)
    if op == 'DRW': return 0xD000 | reg(a[0]) << 8 | reg(a[1]) << 4 | num(a[2], labels)
    if op == 'SKP': return 0xE09E | reg(a[0]) << 8
    if op == 'SKNP': return 0xE0A1 | reg(a[0]) << 8
    if op == 'LD':
        d, s = u
        if d == 'I': return 0xA000 | num(a[1], labels)
        if d == 'DT': return 0xF015 | reg(a[1]) << 8
        if d == 'ST': return 0xF018 | reg(a[1]) << 8
        if d == 'F': return 0xF029 | reg(a[1]) << 8
        if s == 'DT': return 0xF007 | reg(a[0]) << 8
        if s == 'K': return 0xF00A | reg(a[0]) << 8
        if re.fullmatch(r'V[0-9A-F]', s): return 0x8000 | reg(a[0]) << 8 | reg(a[1]) << 4
        return 0x6000 | reg(a[0]) << 8 | num(a[1], labels)
    raise ValueError(f'unknown op {op}')

def assemble(src):
    lines = []
    for raw in src.splitlines():
        l = raw.split(';')[0].strip()
        if not l: continue
        while True:
            m = re.match(r'^([A-Za-z_]\w*):\s*(.*)$', l)
            if not m: break
            lines.append(('label', m.group(1))); l = m.group(2)
        if l: lines.append(('ins', l))
    labels, pc = {}, 0x200
    for k, v in lines:
        if k == 'label': labels[v] = pc
        else:
            pc += len([x for x in v.split(None, 1)[1].split(',')]) if v.lower().startswith('db') else 2
    out = bytearray()
    for k, v in lines:
        if k == 'label': continue
        parts = v.split(None, 1)
        op = parts[0].upper(); args = parts[1].split(',') if len(parts) > 1 else []
        if op == 'DB': out += bytes(int(x.strip(), 0) for x in args)
        else: out += enc(op, args, labels).to_bytes(2, 'big')
    return bytes(out)

if __name__ == '__main__':
    open(sys.argv[2], 'wb').write(assemble(open(sys.argv[1]).read()))
