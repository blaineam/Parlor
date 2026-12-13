// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

/**
 * Rewind decisions, ported from the Apple app's RewindPolicy.swift so a game rewinds the same way on both. The host (parlor-host
 * rewind.rs) keeps two tiers of history: a fine one (hold to rewind) and a coarse one (jump back 10/30/60 seconds).
 */
enum class RewindLevel { OFF, SHORT, LONG;
    companion object { fun parse(s: String?) = entries.firstOrNull { it.name.equals(s, true) } }
}

object RewindPolicy {
    /** How a system's core copes with being serialised over and over (measured on the iPhone with the same cores). */
    data class Profile(val fineEvery: Int, val coarseSeconds: Double, val defaultLevel: RewindLevel, val finePercent: Int)

    fun profile(system: String?): Profile = when (system) {
        "psx" -> Profile(6, 4.0, RewindLevel.SHORT, 50)
        "nds" -> Profile(0, 4.0, RewindLevel.OFF, 0)
        "n64" -> Profile(0, 5.0, RewindLevel.OFF, 0)
        "psp" -> Profile(0, 6.0, RewindLevel.OFF, 0)
        "flash" -> Profile(0, 0.0, RewindLevel.OFF, 0)
        "jaguar" -> Profile(0, 6.0, RewindLevel.OFF, 0)
        else -> Profile(1, 2.0, RewindLevel.SHORT, 35)
    }

    data class Plan(val fineInterval: Int, val coarseInterval: Int, val budgetBytes: Long, val finePercent: Int, val fineMaxFrames: Long, val coarseMaxFrames: Long) {
        val holdAvailable get() = fineInterval > 0
        val jumpAvailable get() = coarseInterval > 0
    }

    /** (hold, jump) reach in seconds. Memory can shorten them, never lengthen them. */
    fun windows(l: RewindLevel): Pair<Double, Double> = when (l) { RewindLevel.OFF -> 0.0 to 0.0; RewindLevel.SHORT -> 30.0 to 300.0; RewindLevel.LONG -> 60.0 to 900.0 }

    /** Phones: the baseline column of the Apple table (32 MB short, 64 MB long), capped at 128 MB when a core's state is large. */
    fun budget(l: RewindLevel): Long = when (l) { RewindLevel.OFF -> 0L; RewindLevel.SHORT -> 32L shl 20; RewindLevel.LONG -> 64L shl 20 }
    const val BUDGET_CAP = 128L shl 20

    /** null = rewind is off for this game: turned off, or a state too big to keep several of. [stateBytes] is the core's serialise size. */
    fun plan(system: String?, level: RewindLevel, fps: Double, stateBytes: Int): Plan? {
        if (level == RewindLevel.OFF || stateBytes <= 0 || fps <= 1.0) return null
        val p = profile(system)
        val w = windows(level)
        val bytes = maxOf(budget(level), stateBytes.toLong() * (if (p.fineEvery > 0) 8 else 4))
        if (bytes > BUDGET_CAP) return null
        fun frames(sec: Double) = Math.round(sec * fps)
        if (p.coarseSeconds <= 0.0 && p.fineEvery == 0) return null
        return Plan(p.fineEvery, maxOf(1L, Math.round(p.coarseSeconds * fps)).toInt(), bytes, p.finePercent,
            if (p.fineEvery > 0) frames(w.first) else 0L, frames(w.second))
    }

    /** Captured states stepped per tick while held, so rewinding runs about twice as fast as play. */
    fun stepsPerTick(fineEvery: Int) = if (fineEvery <= 1) 2 else 1

    const val JUMP_SECONDS = 30
    /** The length of "go back" in the pause menu (10, 30 or 60), set in Settings. */
    @Volatile var jumpSeconds = JUMP_SECONDS
    val JUMP_STEPS = listOf(10, 30, 60)

    /** The reach of one level for a system as a string key + numbers the UI turns into a sentence: (kind, holdSeconds, jumpMinutes). */
    fun summary(system: String?, level: RewindLevel): Triple<String, Int, Int> {
        val p = profile(system)
        if (p.coarseSeconds <= 0.0 && p.fineEvery == 0) return Triple("none", 0, 0)
        if (level == RewindLevel.OFF) return Triple("off", 0, 0)
        val w = windows(level)
        return if (p.fineEvery > 0) Triple("hold", w.first.toInt(), (w.second / 60).toInt()) else Triple("jump", 0, (w.second / 60).toInt())
    }
}
