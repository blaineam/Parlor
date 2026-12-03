# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds glimmer-dash.z64 with libdragon (use ./build.sh, which runs this in the libdragon container).
ROOTDIR = $(N64_INST)
N64_ROM_TITLE = "GLIMMER DASH"
CFLAGS += -DGD_FMT_N64 -I../glimmer
include $(N64_INST)/include/n64.mk

all: glimmer-dash.z64
glimmer-dash.elf: main.o game.o synth.o
main.o: main.c
game.o: ../glimmer/game.c
	$(CC) -c $(CFLAGS) -o $@ $<
synth.o: ../glimmer/synth.c
	$(CC) -c $(CFLAGS) -o $@ $<
clean:
	rm -f *.o *.d *.elf *.bin *.z64
