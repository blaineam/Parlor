// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.util.Log
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicInteger

/**
 * Owns one libretro core on a dedicated emulation thread. The thread is paced by the audio device
 * (blocking AudioTrack writes), the same "audio clock drives video" model as the Apple host.
 * libretro cores are process-global, so there is exactly one Emulator at a time.
 */
class Emulator(private val corePath: String, private val systemDir: File, private val saveDir: File) {
    private var h = 0L
    @Volatile private var running = false
    private var thread: Thread? = null
    val touchMask = AtomicInteger(0)
    /** Touch-skin sticks: lx, ly, rx, ry in -32767..32767. */
    val touchSticks = java.util.concurrent.atomic.AtomicIntegerArray(4)
    fun setTouch(mask: Int, lx: Int, ly: Int, rx: Int, ry: Int) {
        touchMask.set(mask); touchSticks.set(0, lx); touchSticks.set(1, ly); touchSticks.set(2, rx); touchSticks.set(3, ry)
    }
    /** Per-port mask from physical controllers (up to 8 ports). */
    val padMasks = Array(8) { AtomicInteger(0) }
    /** Per-port sticks from physical controllers: lx, ly, rx, ry. */
    val padSticks = Array(8) { java.util.concurrent.atomic.AtomicIntegerArray(4) }
    /** Called on the emulation thread when a core's rumble request for a port changes: (port, strong 0..65535, weak 0..65535). */
    @Volatile var onRumble: ((Int, Int, Int) -> Unit)? = null
    private val lastRumble = IntArray(8)
    /** Debug aid: every port-0 button bit seen since the game started (the boot checks press a control and read this). */
    @Volatile var seenInput = 0; private set
    /** Remote play session; when set the core is stepped by it (rollback netcode), not by the plain run loop. Set before [start]. */
    @Volatile var netplay: com.blainemiller.parlor.netplay.NetplayDriver? = null
    @Volatile var fastForward = false
    /** The system id (rewind profile) and the player's rewind level; set before [start]. */
    var systemId: String? = null
    var rewindLevel: RewindLevel? = null
    /** The player's own core option values (saved settings), pushed to the core before the game loads. */
    var coreOptions: Map<String, String> = emptyMap()
    /** The core's id (for the saved option catalog), and where a catalog the running game declared is remembered. */
    var onCatalog: ((String?) -> Unit)? = null
    @Volatile var rewindPlan: RewindPolicy.Plan? = null; private set
    /** True while the rewind control is held: the loop steps backward through captured states instead of running. */
    @Volatile var rewindHeld = false
    @Volatile var rewinding = false; private set
    @Volatile var rewoundFrames = 0L; private set
    val rewoundSeconds get() = rewoundFrames / fps
    private var fps = 60.0
    private val rewindOn get() = rewindPlan != null && netplay == null && !com.blainemiller.parlor.ra.RaService.hardcoreActive
    @Volatile var paused = false

    // Frame handoff to the GL thread (double-buffered under a lock).
    private val lock = Any()
    /** Serialises core access: run loop vs save/load/reset/autosave (cores are not thread-safe). */
    private val runLock = Any()
    private var back: ByteBuffer? = null
    private var front: ByteBuffer? = null
    @Volatile var frameW = 0; private set
    @Volatile var frameH = 0; private set
    @Volatile var frameSeq = 0L; private set
    @Volatile var aspect = 1.5f; private set
    val av = DoubleArray(7)
    @Volatile var framesRun = 0L; private set
    @Volatile var underruns = 0; private set
    private var romName = ""
    private var romKey = ""

    /** [saveKey] names the save files (library games use their id); [rom] null means the core reads [romName] as a path (disc images). */
    fun start(romName: String, rom: ByteArray?, saveKey: String? = null): String? {
        Log.i(TAG, "open core $corePath")
        h = Native.open(corePath, systemDir.absolutePath, saveDir.absolutePath)
        if (h == 0L) return "open: " + Native.lastError()
        // Remote play: the deterministic core configuration must be set before the game loads.
        if (netplay != null) Native.enterNetplayMode(h)
        else for ((k, v) in coreOptions) Native.setOption(h, k, v)   // remote play stays on the deterministic configuration
        if (Native.load(h, romName, rom) != 0) return "load: " + Native.lastError()
        onCatalog?.invoke(Native.optionsJson(h))
        Log.i(TAG, "core options applied: ${coreOptions.size}")
        this.romName = romName
        romKey = (saveKey ?: romName.substringAfterLast('/').substringBeforeLast('.')).replace(Regex("[^A-Za-z0-9._-]"), "_")
        Native.avInfo(h, av)
        aspect = av[4].toFloat().takeIf { it > 0f } ?: (av[0] / av[1]).toFloat()
        val cap = (av[2] * av[3] * 4).toInt().coerceAtLeast(256 * 256 * 4)
        back = ByteBuffer.allocateDirect(cap).order(ByteOrder.nativeOrder())
        front = ByteBuffer.allocateDirect(cap).order(ByteOrder.nativeOrder())
        // Battery save restore.
        // Remote play never restores a battery save or an autosave: every player starts from the same power-on state.
        if (netplay == null) File(saveDir, "$romKey.srm").takeIf { it.exists() }?.let { Native.sramWrite(h, it.readBytes()) }
        // Resume: restore the autosave state if present.
        // Hardcore never resumes an old state; softcore resumes it and re-arms the achievements from the progress saved beside it.
        if (netplay == null && !com.blainemiller.parlor.ra.RaService.hardcoreLikely) File(saveDir, "$romKey.auto.state").takeIf { it.exists() }?.let {
            Log.i(TAG, "resume rc=" + Native.loadState(h, it.readBytes()))
            com.blainemiller.parlor.ra.RaService.restoreProgress(File(saveDir, "$romKey.auto.raprog").takeIf { f -> f.exists() }?.readBytes())
        }
        fps = av[5].takeIf { it > 1 } ?: 60.0
        migrateSlots()
        if (netplay == null) configureRewind()
        Log.i(TAG, "av base=${av[0].toInt()}x${av[1].toInt()} fps=${av[5]} rate=${av[6]} aspect=$aspect")
        running = true
        thread = Thread(::loop, "parlor-emu").also { it.priority = Thread.MAX_PRIORITY; it.start() }
        return null
    }

    /** Pushes a cheat list to the running core (not during remote play). Returns how each enabled cheat was applied. */
    fun applyCheats(systemId: String, list: List<com.blainemiller.parlor.cheats.Cheat>): Map<String, com.blainemiller.parlor.cheats.CheatMode> = synchronized(runLock) {
        if (h == 0L || netplay != null) emptyMap()
        else if (com.blainemiller.parlor.ra.RaService.locked) { Native.cheatClear(h); emptyMap() }   // hardcore: no cheats
        else com.blainemiller.parlor.cheats.CheatCodec.apply(h, systemId, list)
    }
    fun coreHandle(): Long = h
    // Core options of the running game (the pause menu's options screen): read what the core declares and change a value live.
    /** Option keys changed from the pause menu during this session: the ones the core only reads at start are listed as needing a restart (a paused core has not read them yet, so the list outlives the options screen). */
    val optionChanges: MutableSet<String> = java.util.Collections.synchronizedSet(LinkedHashSet())
    fun optionsJson(): String? = synchronized(runLock) { if (h == 0L) null else Native.optionsJson(h) }
    fun optionsChanged(): Boolean = synchronized(runLock) { h != 0L && Native.optionsChanged(h) == 1 }
    fun setCoreOption(key: String, value: String) = synchronized(runLock) { if (h != 0L) Native.setOption(h, key, value) }
    fun clearCoreOption(key: String) = synchronized(runLock) { if (h != 0L) Native.optionReset(h, key) }
    /** Runs [block] while the emulation thread is not inside the core. */
    fun <T> locked(block: () -> T): T = synchronized(runLock) { block() }

    private fun configureRewind() {
        val level = rewindLevel ?: RewindPolicy.profile(systemId).defaultLevel
        val plan = RewindPolicy.plan(systemId, level, fps, Native.serializeSize(h))
        rewindPlan = plan
        if (plan == null) Native.rewindConfigure(h, 0, 0, 0, 0, 0, 0)
        else Native.rewindConfigure(h, plan.fineInterval, plan.coarseInterval, plan.budgetBytes, plan.finePercent, plan.fineMaxFrames, plan.coarseMaxFrames)
        Log.i(TAG, "rewind level=$level plan=$plan")
    }

    /** Whole seconds of history the jump can reach right now (0 = nothing yet, or rewind is off). */
    fun jumpReachSeconds(): Int = synchronized(runLock) { if (h == 0L || !rewindOn || rewindPlan?.jumpAvailable != true) 0 else Native.rewindReach(h, 0).toInt() }
    fun holdAvailable(): Boolean = synchronized(runLock) { h != 0L && rewindOn && rewindPlan?.holdAvailable == true && Native.rewindAvailable(h) == 1 }

    /** Jump back by up to [seconds]; returns the seconds actually jumped (0 = nothing older). */
    fun jumpBack(seconds: Int): Double = synchronized(runLock) {
        if (h == 0L || !rewindOn) return 0.0
        (Native.rewindJump(h, Math.round(seconds * fps)) / fps).also { Log.i(TAG, "rewind jump asked=$seconds got=${"%.1f".format(it)} s") }
    }

    private fun loop() {
        val rate = av[6].toInt().coerceIn(8000, 192000)
        val minBuf = AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT)
        val track = AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            .setAudioFormat(AudioFormat.Builder().setSampleRate(rate).setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build())
            .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
            .setBufferSizeInBytes(minBuf * 2).build()
        track.play()
        val pcm = ShortArray(4096 * 2)
        val dims = IntArray(2)
        var lastSeq = 0L
        val baseFrameNs = (1e9 / (av[5].takeIf { it > 1 } ?: 60.0)).toLong()
        var frameNs = baseFrameNs
        var next = System.nanoTime()
        var lastUnder = 0
        while (running) {
            if (paused && netplay == null) { synchronized(runLock) { com.blainemiller.parlor.ra.RaService.idle() }; Thread.sleep(20); next = System.nanoTime(); continue }
            if (framesRun % 60L == 0L && h != 0L) synchronized(runLock) { Native.rewindBlocked(h, if (com.blainemiller.parlor.ra.RaService.locked) 1 else 0) }   // keeps the host's rewind in step with hardcore
            val back = back!!
            val np = netplay
            val goBack = rewindHeld && rewindOn && rewindPlan?.holdAvailable == true
            if (!goBack && rewinding) { synchronized(runLock) { Native.rewindEnd(h) }; Log.i(TAG, "rewind ended after ${"%.1f".format(rewoundFrames / fps)} s"); rewinding = false; rewoundFrames = 0 }
            val s = synchronized(runLock) {
                if (goBack) {
                    rewinding = true
                    val steps = RewindPolicy.stepsPerTick(rewindPlan!!.fineInterval)
                    if (Native.rewindStep(h, steps) == 1) { rewoundFrames += steps * rewindPlan!!.fineInterval.coerceAtLeast(1); Native.frame(h, lastSeq, back, dims) } else -1L
                } else if (np != null) {
                    // One network frame: the session decides whether the core advances (rollback) or waits for a remote input.
                    val masks = IntArray(np.localSlots.size) { i -> if (i == 0) touchMask.get() or padMasks[0].get() else padMasks[minOf(i, 7)].get() }
                    seenInput = seenInput or masks.fold(0) { a, b -> a or b }
                    frameNs = (baseFrameNs * np.timeScale).toLong()
                    if (np.tick(h, masks) == 1) { framesRun++; Native.frame(h, lastSeq, back, dims) } else -1L
                } else {
                    val mask = touchMask.get() or padMasks[0].get()
                    seenInput = seenInput or mask
                    val t = touchSticks; val s0 = padSticks[0]
                    fun pick(i: Int) = if (t.get(i) != 0) t.get(i) else s0.get(i)
                    Native.input(h, 0, mask, pick(0), pick(1), pick(2), pick(3))
                    for (p in 1 until 8) { val s = padSticks[p]; Native.input(h, p, padMasks[p].get(), s.get(0), s.get(1), s.get(2), s.get(3)) }
                    Native.run(h)
                    com.blainemiller.parlor.ra.RaService.frame()
                    onRumble?.let { cb -> for (p in 0 until 8) { val r = Native.rumble(h, p); if (r != lastRumble[p]) { lastRumble[p] = r; cb(p, r ushr 16, r and 0xFFFF) } } }
                    framesRun++
                    Native.frame(h, lastSeq, back, dims)
                }
            }
            if (s >= 0) {
                lastSeq = s
                synchronized(lock) {
                    val t = front; front = back; this.back = t
                    frameW = dims[0]; frameH = dims[1]; frameSeq = s
                }
            }
            if (goBack) { synchronized(runLock) { while (Native.audio(h, pcm, 4096) > 0) { } } }   // rewinding is silent
            else if (fastForward && np == null) { synchronized(runLock) { Native.audio(h, pcm, 4096) }; continue }
            while (!goBack) {
                val n = synchronized(runLock) { Native.audio(h, pcm, 4096) }
                if (n <= 0) break
                track.write(pcm, 0, n * 2, AudioTrack.WRITE_BLOCKING)
            }
            val u = track.underrunCount
            if (u != lastUnder) { underruns += u - lastUnder; lastUnder = u }
            // Safety pacing if the audio device does not block (e.g. no audio output): never run faster than real time.
            next += frameNs
            val sleep = next - System.nanoTime()
            if (sleep > 2_000_000) Thread.sleep(sleep / 1_000_000) else if (sleep < -frameNs * 4) next = System.nanoTime()
        }
        track.stop(); track.release()
    }

    /** Copy the newest frame into [dst] (GL thread). Returns its dimensions via [dimsOut] or false when unchanged. */
    fun takeFrame(lastSeq: Long, dst: (ByteBuffer, Int, Int) -> Unit): Long {
        synchronized(lock) {
            if (frameSeq == lastSeq || frameW == 0) return lastSeq
            val f = front!!
            f.position(0)
            dst(f, frameW, frameH)
            return frameSeq
        }
    }

    fun reset() { synchronized(runLock) { if (h != 0L && netplay == null) { Native.reset(h); com.blainemiller.parlor.ra.RaService.reset() } } }

    private fun slotFile(slot: Int) = File(saveDir, "$romKey.slot$slot.state")
    /** Slots are 1..[SLOTS]. An older build saved to slot 0: that file becomes slot 1 if slot 1 is empty. */
    private fun migrateSlots() { val old = slotFile(0); if (old.exists() && !slotFile(1).exists()) old.renameTo(slotFile(1)) }
    /** When the slot was last saved (epoch millis), or 0 for an empty slot. */
    private fun raSidecar(state: File) = File(state.path.removeSuffix(".state") + ".raprog")
    fun slotTime(slot: Int): Long = slotFile(slot).takeIf { it.exists() }?.lastModified() ?: 0L

    fun quickSave(slot: Int = 1): Boolean = synchronized(runLock) {
        if (netplay != null || h == 0L) return false
        val s = Native.saveState(h) ?: return false
        val f = slotFile(slot); val tmp = File(saveDir, "$romKey.slot$slot.tmp")
        tmp.writeBytes(s); tmp.renameTo(f)   // a state is never half written
        raSidecar(f).let { sc -> com.blainemiller.parlor.ra.RaService.progressData()?.let { sc.writeBytes(it) } ?: sc.delete() }
        true
    }
    fun quickLoad(slot: Int = 1): Boolean = synchronized(runLock) {
        if (netplay != null || h == 0L) return false
        if (com.blainemiller.parlor.ra.RaService.hardcoreActive) return false   // hardcore: loading states is off
        val f = slotFile(slot); if (!f.exists()) return false
        val ok = Native.loadState(h, f.readBytes()) != 0   // ph_unserialize: 1 = loaded
        if (ok) com.blainemiller.parlor.ra.RaService.restoreProgress(raSidecar(f).takeIf { it.exists() }?.readBytes())
        if (ok && rewindOn) Native.rewindClear(h)
        Log.i(TAG, "slot $slot load ok=$ok")
        ok
    }

    /** SRAM + auto-state; called from onPause because Android may kill the process without onDestroy. */
    fun autosave() {
        synchronized(runLock) {
        if (h == 0L || netplay != null) return
        try {
            Native.sramRead(h)?.let { File(saveDir, "$romKey.srm").writeBytes(it) }
            if (!com.blainemiller.parlor.ra.RaService.locked) Native.saveState(h)?.let {
                File(saveDir, "$romKey.auto.state").writeBytes(it)
                val sc = File(saveDir, "$romKey.auto.raprog"); com.blainemiller.parlor.ra.RaService.progressData()?.let { p -> sc.writeBytes(p) } ?: sc.delete()
            }
        } catch (e: Exception) { Log.w(TAG, "autosave failed", e) }
        }
    }

    /** Persist SRAM + an autosave state, then stop. Called on background/close (resume support). */
    fun stop() {
        if (!running) return
        running = false
        thread?.join(2000)
        autosave()
        netplay?.close()
        Native.close(h); h = 0
    }

    companion object { const val TAG = "Parlor"; const val SLOTS = 3 }
}
