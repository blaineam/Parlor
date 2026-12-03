// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// A save state is only valid for the core build that wrote it. Pin the tag next to the bytes and refuse mismatches.
enum StateCompat {
    static func canLoad(stateTag: String, currentTag: String) -> Bool { stateTag.isEmpty || stateTag == currentTag }
}
