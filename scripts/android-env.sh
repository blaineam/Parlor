# Source me: locates the Android SDK/NDK and rust toolchain. Exports ANDROID_HOME, ANDROID_NDK_HOME, NDK_BIN.
export PATH="$HOME/.cargo/bin:$PATH"
if [ -z "${ANDROID_HOME:-}" ]; then
  for d in "$HOME/Library/Android/sdk" /opt/homebrew/share/android-commandlinetools; do [ -d "$d" ] && ANDROID_HOME="$d" && break; done
fi
export ANDROID_HOME ANDROID_SDK_ROOT="$ANDROID_HOME"
if [ -z "${ANDROID_NDK_HOME:-}" ]; then ANDROID_NDK_HOME="$(ls -d "$ANDROID_HOME"/ndk/* | sort -V | tail -1)"; fi
export ANDROID_NDK_HOME
export NDK_BIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64/bin"
[ -d "$NDK_BIN" ] || export NDK_BIN="$(ls -d "$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/*/bin | head -1)"
# ABI -> rust target / NDK triple
abi_target() { case "$1" in arm64-v8a) echo aarch64-linux-android;; x86_64) echo x86_64-linux-android;; *) echo "unsupported ABI $1" >&2; return 2;; esac; }
API=26
