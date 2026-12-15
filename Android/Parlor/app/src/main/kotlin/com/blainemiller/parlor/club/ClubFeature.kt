// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.club

/**
 * What a Neon Club membership adds, the same six names as the Apple app (ClubPolicy.swift). Nothing on Android asks yet: every feature
 * that is free on Android today stays free, and the owner has not decided which move. A future gate calls `ClubAccess.isMember(feature)`.
 */
enum class ClubFeature { CUSTOMIZATION, CHEATS, CAPTURE, LONG_REWIND, PICTURE_CONTROLS, SAVE_SLOTS }
