# SPDX-License-Identifier: AGPL-3.0-or-later
# Build with ./build.sh (needs the PSPDEV toolchain, https://pspdev.github.io).
TARGET = glimmer-dash
OBJS = main.o game.o synth.o
CFLAGS = -O2 -G0 -Wall -DGD_PSP -I../glimmer
CXXFLAGS = $(CFLAGS)
ASFLAGS = $(CFLAGS)
BUILD_PRX = 1
EXTRA_TARGETS = EBOOT.PBP
PSP_EBOOT_TITLE = Glimmer Dash
PSP_FW_VERSION = 500
LIBS = -lpspaudio -lpspge -lpspdisplay -lpspctrl
PSPSDK = $(shell psp-config --pspsdk-path)
include $(PSPSDK)/lib/build.mak
game.o: ../glimmer/game.c
	$(CC) $(CFLAGS) -c -o $@ $<
synth.o: ../glimmer/synth.c
	$(CC) $(CFLAGS) -c -o $@ $<
