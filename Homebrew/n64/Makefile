# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds moonlap.z64 with libdragon (use ./build.sh, which runs this in the libdragon container).
ROOTDIR = $(N64_INST)
N64_ROM_TITLE = "MOONLAP"
CFLAGS += -DPG_FMT_N64 -I../games
include $(N64_INST)/include/n64.mk

all: moonlap.z64
moonlap.elf: main.o game.o synth.o
main.o: main.c
game.o: ../games/moonlap.c
	$(CC) -c $(CFLAGS) -o $@ $<
synth.o: ../games/synth.c
	$(CC) -c $(CFLAGS) -o $@ $<
clean:
	rm -f *.o *.d *.elf *.bin *.z64
