#!/bin/bash
# One-shot: Rust host + mGBA core + Gradle debug APK, strictly serial (never run two heavy lanes at once).
set -euo pipefail
cd "$(dirname "$0")/.."
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17}"
./scripts/build-host-android.sh arm64-v8a
./scripts/build-core-android.sh mgba arm64-v8a
source scripts/android-env.sh
echo "sdk.dir=$ANDROID_HOME" > Android/Parlor/local.properties
(cd Android/Parlor && ./gradlew assembleDebug --console=plain)
echo "APK: $(pwd)/Android/Parlor/app/build/outputs/apk/debug/app-debug.apk"
