# Bumper Bash (Parlor Originals)

An original 1-4 player couch arena game, written as a libretro core in portable C99.
Bumper-bots shove each other off a shrinking ice platform. D-pad moves, any face
button dashes, Start joins and starts (a lone player gets a computer opponent).
First to 3 round wins takes the match.

- **Licence:** AGPL-3.0-or-later (SPDX headers on every file).
- **All art and audio are original.** Every sprite is drawn in code from rectangles,
  discs and a hand-made 5x7 font; every sound effect and the music loop are
  synthesised in code. There are no external assets and no third-party content.
- **Deterministic:** integer-only simulation, own xorshift RNG with a constant seed,
  whole state (including audio synth and particles) in one padding-free struct, so
  `retro_serialize` is a canonical byte image. Built for rollback netplay.
- Launches with no content (`SET_SUPPORT_NO_GAME`). 320x240 RGB565, 60 fps, 44.1 kHz stereo.

Build: `make` (macOS arm64), `make all` (adds iphonesimulator + iphoneos), or
`./build.sh macosx|iphonesimulator|iphoneos|all`. Output goes to
`build/cores/<sdk>/bumperbash_libretro.dylib`.
Test: `make test` (determinism + rollback harness), `make shots` (PPM/PNG previews in `build/`).
