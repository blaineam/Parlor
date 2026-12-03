# SPDX-License-Identifier: AGPL-3.0-or-later
# Build the headless capture tool. Warnings are errors.
../../build/capture: capture.c
	$(CC) -std=c99 -O2 -Wall -Wextra -Wpedantic -Werror -D_POSIX_C_SOURCE=200809L -D_DARWIN_C_SOURCE -o ../../build/capture capture.c -lz -ldl
clean:
	rm -f ../../build/capture
