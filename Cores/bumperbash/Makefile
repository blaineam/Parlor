# SPDX-License-Identifier: AGPL-3.0-or-later
# Bumper Bash libretro core - original work, AGPL-3.0-or-later.
#
#   make            native macOS arm64 dylib (for testing)
#   make all        macosx + iphonesimulator + iphoneos
#   make test       build native core + harness, run determinism/rollback test
#   make shots      render preview frames to ../../build/bumperbash-shots (not committed)
#
# Output mirrors scripts/build-core-mgba.sh: build/cores/<sdk>/bumperbash_libretro.dylib
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
ROOT := $(abspath $(HERE)../..)
OUTROOT := $(ROOT)/build/cores
SRC := $(HERE)bumperbash.c $(HERE)libretro_min.h
CFLAGS := -std=c99 -O2 -Wall -Wextra -Werror -Wpedantic -Wshadow -fvisibility=hidden -fno-strict-aliasing
LIB := bumperbash_libretro.dylib

.PHONY: mac ios-sim ios all test shots
mac: $(OUTROOT)/macosx/$(LIB)
ios-sim: $(OUTROOT)/iphonesimulator/$(LIB)
ios: $(OUTROOT)/iphoneos/$(LIB)
all: mac ios-sim ios

$(OUTROOT)/macosx/$(LIB): $(SRC)
	@mkdir -p $(dir $@)
	clang $(CFLAGS) -dynamiclib -arch arm64 -mmacosx-version-min=14.0 \
	  -isysroot $$(xcrun --sdk macosx --show-sdk-path) -install_name @rpath/$(LIB) -o $@ $(HERE)bumperbash.c
	@echo "built $@"

$(OUTROOT)/iphonesimulator/$(LIB): $(SRC)
	@mkdir -p $(dir $@)
	clang $(CFLAGS) -dynamiclib -arch arm64 -mios-simulator-version-min=17.0 \
	  -isysroot $$(xcrun --sdk iphonesimulator --show-sdk-path) -install_name @rpath/$(LIB) -o $@ $(HERE)bumperbash.c
	@echo "built $@"

$(OUTROOT)/iphoneos/$(LIB): $(SRC)
	@mkdir -p $(dir $@)
	clang $(CFLAGS) -dynamiclib -arch arm64 -miphoneos-version-min=17.0 \
	  -isysroot $$(xcrun --sdk iphoneos --show-sdk-path) -install_name @rpath/$(LIB) -o $@ $(HERE)bumperbash.c
	@echo "built $@"

$(ROOT)/build/bumperbash-harness: $(HERE)test/harness.c
	@mkdir -p $(ROOT)/build
	clang -std=c99 -O2 -Wall -Wextra -Werror -o $@ $< -ldl

test: mac $(ROOT)/build/bumperbash-harness
	$(ROOT)/build/bumperbash-harness $(OUTROOT)/macosx/$(LIB)

shots: mac $(ROOT)/build/bumperbash-harness
	@mkdir -p $(ROOT)/build/bumperbash-shots
	$(ROOT)/build/bumperbash-harness $(OUTROOT)/macosx/$(LIB) --shots $(ROOT)/build/bumperbash-shots
