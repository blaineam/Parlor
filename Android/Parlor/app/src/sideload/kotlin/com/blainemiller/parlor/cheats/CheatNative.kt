// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.cheats

import com.blainemiller.parlor.Native

/** JNI surface of parlor-host's cheat engine (cpp/parlor_jni.c, crates/parlor-host/src/cheats.rs). [h] is `Emulator.coreHandle()`. */
object CheatNative {
    init { Native.hashCode() }   // Native loads the library

    external fun chtParse(text: String): String?
    external fun analyze(h: Long, system: String, code: String): String?
    external fun set(h: Long, index: Int, on: Int, system: String, code: String): Int
    external fun clear(h: Long)
}
