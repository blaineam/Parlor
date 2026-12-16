// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

/** What a Flash screen does when it is started again while it is open (it is singleTask, so the new start arrives as a new intent). */
object FlashLaunch {
    enum class Action {
        /** The same movie is already open: keep it. */
        Keep,
        /** A different movie: save the open one, close it and open the new one. */
        Replace,
        /** The new start names no usable movie: keep what is open. */
        Ignore,
    }

    fun onNewIntent(openGameId: String, openPath: String, newGameId: String?, newPath: String?): Action {
        if (newGameId.isNullOrEmpty() || newPath.isNullOrEmpty()) return Action.Ignore
        return if (newGameId == openGameId && newPath == openPath) Action.Keep else Action.Replace
    }
}
