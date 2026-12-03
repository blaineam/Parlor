#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""CI helper (Linux): create a virtual gamepad through /dev/uinput and keep pressing START, so the
gamepad stack can be tested on a runner with no hardware. usage: virtual-pad.py <seconds>"""
import fcntl, os, struct, sys, time

EV_SYN, EV_KEY, EV_ABS = 0, 1, 3
BTN_SOUTH, BTN_EAST, BTN_NORTH, BTN_WEST, BTN_TL, BTN_TR, BTN_SELECT, BTN_START, BTN_MODE = 0x130, 0x131, 0x133, 0x134, 0x136, 0x137, 0x13A, 0x13B, 0x13C
UI_SET_EVBIT, UI_SET_KEYBIT, UI_SET_ABSBIT, UI_DEV_CREATE, UI_DEV_DESTROY = 0x40045564, 0x40045565, 0x40045567, 0x5501, 0x5502
fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
fcntl.ioctl(fd, UI_SET_EVBIT, EV_KEY)
for b in (BTN_SOUTH, BTN_EAST, BTN_NORTH, BTN_WEST, BTN_TL, BTN_TR, BTN_SELECT, BTN_START, BTN_MODE):
    fcntl.ioctl(fd, UI_SET_KEYBIT, b)
fcntl.ioctl(fd, UI_SET_EVBIT, EV_ABS)
for a in (0, 1):  # ABS_X, ABS_Y
    fcntl.ioctl(fd, UI_SET_ABSBIT, a)
# struct uinput_user_dev: name[80], input_id{bustype,vendor,product,version}, ff_effects_max, absmax[64], absmin[64], absfuzz[64], absflat[64]
absmax, absmin = [0] * 64, [0] * 64
for a in (0, 1):
    absmax[a], absmin[a] = 32767, -32767
dev = struct.pack("80sHHHHi", b"Parlor Virtual Pad", 3, 0x045e, 0x028e, 1, 0) + struct.pack("64i", *absmax) + struct.pack("64i", *absmin) + b"\0" * 512
os.write(fd, dev)
fcntl.ioctl(fd, UI_DEV_CREATE)
time.sleep(1.0)  # let udev and the input node appear
def ev(t, c, v):
    os.write(fd, struct.pack("llHHi", 0, 0, t, c, v))
end = time.time() + float(sys.argv[1])
down = False
while time.time() < end:
    down = not down
    ev(EV_KEY, BTN_START, int(down)); ev(EV_SYN, 0, 0)
    time.sleep(0.15)
fcntl.ioctl(fd, UI_DEV_DESTROY)
