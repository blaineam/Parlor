#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Burrow Pop: an original tiny Flash (AVM1) game for Parlor. A mole pops out of one of nine burrows; click it, tap
it or press Space (with the cursor over it) before it ducks. 30 seconds a round. Score is kept in a SharedObject,
so the best score survives a relaunch (this exercises Parlor's Flash saves).

Writes burrowpop.swf (zlib-compressed CWS, SWF 8). Environment: STAY (frames the mole stays up), FIXED=1 (always the
first burrow), DEBUG=1 (shows pointer position), PLAIN=1 (also write an uncompressed FWS), OUT (output base name).
"""
import sys
from makeswf import *

import os
STAY = int(os.environ.get('STAY', '17'))
W, H, FPS = 550, 400, 30
HOLES = [(110 + 165 * c, 140 + 105 * r) for r in range(3) for c in range(3)]

tags = []
# 1 hole, 2 mole, 3 spark (hit flash), 4 score text, 5 background panel
tags.append(define_shape(1, [ellipse(0, 0, 46, 18)], (58, 38, 70)))
tags.append(define_shape(5, [ellipse(0, 0, 36, 12)], (28, 18, 40)))
mole = [ellipse(0, -18, 30, 34), ellipse(-11, -34, 5, 6), ellipse(11, -34, 5, 6), ellipse(0, -20, 8, 6)]
tags.append(define_shape(2, [ellipse(0, -18, 30, 34)], (186, 126, 176)))
tags.append(define_shape(6, [ellipse(-11, -34, 5, 6), ellipse(11, -34, 5, 6)], (30, 20, 40)))
tags.append(define_shape(7, [ellipse(0, -20, 8, 6)], (255, 160, 190)))
tags.append(define_sprite(10, [(1, 2), (2, 6), (3, 7)]))
tags.append(define_shape(8, [rrect(0, 0, W, 64, 0)], (36, 28, 60)))
tags.append(edit_text(4, 16, 14, 330, 34, 'Score 0', (243, 231, 240), 'status'))
tags.append(edit_text(9, 340, 14, 200, 34, 'Best 0', (196, 77, 168), 'best'))
tags.append(edit_text(11, 120, 180, 320, 60, 'Click to start', (255, 255, 255), 'banner'))

tags.append(place(1, 8, 0, 0))
for i, (x, y) in enumerate(HOLES):
    tags.append(place(2 + i, 1, x, y))
tags.append(place(20, 10, -100, -100, 'mole'))
for i, (x, y) in enumerate(HOLES):
    tags.append(place(30 + i, 5, x, y + 3))
tags.append(place(50, 4, 0, 0))
tags.append(place(51, 9, 0, 0))
tags.append(place(52, 11, 0, 0))

R = var('_root')
holes = '[' + ','.join('%d,%d' % h for h in HOLES) + ']'

def A(*xs): return list(xs)

start = [
    setv('so', callm(var('SharedObject'), 'getLocal', st('burrowpop'))),
    setm(R, 'so', var('so')),
    ifs(notx(mem(mem(var('so'), 'data'), 'best')), A(setm(mem(var('so'), 'data'), 'best', num(0)))),
    setm(R, 'best', bin('+', st('Best '), mem(mem(var('so'), 'data'), 'best'))),
    setm(R, 'status', st('Score 0')),
    setm(R, 'banner', st('Click to start')),
    setm(R, 'running', num(0)), setm(R, 'score', num(0)), setm(R, 'frames', num(0)),
    setm(R, 'timer', num(0)), setm(R, 'up', num(0)),
]

def hit_test():
    return bin('&&', bin('>', mem(R, 'up'), num(0)),
               callm(mem(R, 'mole'), 'hitTest', mem(R, '_xmouse'), mem(R, '_ymouse'), boolean(False)))

# whack(): if round idle, start; else if the mole is up and under the cursor, score
whack = func([], [
    ifs(bin('==', mem(R, 'running'), num(0)), [
        setm(R, 'running', num(1)), setm(R, 'score', num(0)), setm(R, 'frames', num(0)),
        setm(R, 'banner', st('')), setm(R, 'status', st('Score 0')), setm(R, 'timer', num(0)),
        ret(),
    ]),
    *([setm(R, 'status', bin('+', bin('+', bin('+', st('x '), mem(R, '_xmouse')), bin('+', st(' y '), mem(R, '_ymouse'))), bin('+', st(' up '), mem(R, 'up'))))] if os.environ.get('DEBUG') else []),
    ifs(hit_test(), [
        setm(R, 'score', bin('+', mem(R, 'score'), num(1))),
        setm(R, 'status', bin('+', st('Score '), mem(R, 'score'))),
        setm(R, 'up', num(0)),
        setm(mem(R, 'mole'), '_x', num(-100)),
    ]),
])

# frame(): runs 30 times a second
tick = func([], [
    ifs(bin('==', mem(R, 'running'), num(0)), [ret()]),
    setm(R, 'frames', bin('+', mem(R, 'frames'), num(1))),
    setm(R, 'timer', bin('+', mem(R, 'timer'), num(1))),
    ifs(bin('>=', mem(R, 'frames'), num(FPS * 30)), [
        setm(R, 'running', num(0)), setm(mem(R, 'mole'), '_x', num(-100)), setm(R, 'up', num(0)),
        ifs(bin('>', mem(R, 'score'), mem(mem(mem(R, 'so'), 'data'), 'best')), [
            setm(mem(mem(R, 'so'), 'data'), 'best', mem(R, 'score')),
            do(callm(mem(R, 'so'), 'flush')),
            setm(R, 'best', bin('+', st('Best '), mem(R, 'score'))),
        ]),
        setm(R, 'banner', bin('+', bin('+', st('Time. '), mem(R, 'score')), st(' - click to play'))),
        ret(),
    ]),
    ifs(bin('>=', mem(R, 'timer'), mem(R, 'wait')), [
        setm(R, 'timer', num(0)),
        setm(R, 'wait', bin('+', num(STAY + 3), bin('*', callm(var('Math'), 'random'), num(14)))),
        setv('k', num(0) if os.environ.get('FIXED') else callm(var('Math'), 'floor', bin('*', callm(var('Math'), 'random'), num(9)))),
        setm(mem(R, 'mole'), '_x', bin('+', num(110), bin('*', num(165), bin('%', var('k'), num(3))))),
        setm(mem(R, 'mole'), '_y', bin('+', num(143), bin('*', num(105), callm(var('Math'), 'floor', bin('/', var('k'), num(3)))))),
        setm(R, 'up', num(1)),
    ], [
        ifs(bin('&&', bin('>', mem(R, 'up'), num(0)), bin('>=', mem(R, 'timer'), num(STAY))), [
            setm(R, 'up', num(0)), setm(mem(R, 'mole'), '_x', num(-100)),
        ]),
    ]),
])

main = start + [
    setm(R, 'wait', num(STAY + 5)),
    setm(R, 'whackNow', whack),
    setm(R, 'onEnterFrame', tick),
    setm(R, 'onMouseDown', whack),
    setm(R, 'keyL', new('Object')),
    setm(mem(R, 'keyL'), 'onKeyDown', func([], [
        ifs(bin('==', callm(var('Key'), 'getCode'), num(32)), [do(callm(R, 'whackNow'))])])),
    do(callm(var('Key'), 'addListener', mem(R, 'keyL'))),
]
tags.append(do_action(main))

swf = movie(W, H, FPS, tags, (22, 18, 38), version=8)
OUT = os.environ.get('OUT', 'burrowpop')
if os.environ.get('PLAIN'): open(OUT + '-plain.swf', 'wb').write(swf)
open(OUT + '.swf', 'wb').write(compressed(swf))
print('burrowpop.swf', len(compressed(swf)), 'bytes;', 'plain', len(swf))
