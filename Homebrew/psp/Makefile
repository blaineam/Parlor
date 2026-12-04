# SPDX-License-Identifier: AGPL-3.0-or-later
# Build with ./build.sh (needs the PSPDEV toolchain, https://pspdev.github.io).
TARGET = dimmer
OBJS = main.o game.o synth.o
CFLAGS = -O2 -G0 -Wall -DPG_PSP -I../games
CXXFLAGS = $(CFLAGS)
ASFLAGS = $(CFLAGS)
BUILD_PRX = 1
EXTRA_TARGETS = EBOOT.PBP
PSP_EBOOT_TITLE = Dimmer
PSP_FW_VERSION = 500
LIBS = -lpspaudio -lpspge -lpspdisplay -lpspctrl
PSPSDK = $(shell psp-config --pspsdk-path)
include $(PSPSDK)/lib/build.mak
game.o: ../games/dimmer.c
	$(CC) $(CFLAGS) -c -o $@ $<
synth.o: ../games/synth.c
	$(CC) $(CFLAGS) -c -o $@ $<
