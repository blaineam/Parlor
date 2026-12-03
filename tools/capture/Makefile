# SPDX-License-Identifier: AGPL-3.0-or-later
# Build the headless capture and QA tools. Warnings are errors.
CFLAGS_COMMON = -std=c99 -O2 -Wall -Wextra -Wpedantic -Werror -D_POSIX_C_SOURCE=200809L -D_DARWIN_C_SOURCE
all: ../../build/capture ../../build/qa ../../build/qacore ../../build/bootcheck
../../build/capture: capture.c
	$(CC) $(CFLAGS_COMMON) -o ../../build/capture capture.c -lz -ldl
../../build/qa: qa.c
	$(CC) $(CFLAGS_COMMON) -o ../../build/qa qa.c -ldl -lm
../../build/qacore: qacore.c
	$(CC) $(CFLAGS_COMMON) -o ../../build/qacore qacore.c -ldl
../../build/bootcheck: bootcheck.c
	$(CC) $(CFLAGS_COMMON) -o ../../build/bootcheck bootcheck.c -ldl
clean:
	rm -f ../../build/capture ../../build/qa ../../build/qacore ../../build/bootcheck
