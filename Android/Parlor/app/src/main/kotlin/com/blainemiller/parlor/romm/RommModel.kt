// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.romm

import android.content.Context
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.blainemiller.parlor.library.Covers
import com.blainemiller.parlor.library.Game
import com.blainemiller.parlor.library.Importer
import com.blainemiller.parlor.library.LibraryStore
import com.blainemiller.parlor.library.Source
import com.blainemiller.parlor.library.cleanTitle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/** The text the UI shows for a failure, keyed to translated strings by [com.blainemiller.parlor.romm.RommUi]. */
sealed interface RommProblem {
    data class Address(val error: AddressError, val host: String = "") : RommProblem
    data class Server(val error: RommError) : RommProblem
    data object Fields : RommProblem
    data object NoSpace : RommProblem
    data class NotPlayable(val why: String) : RommProblem
    data object Unreadable : RommProblem
}

class RommProblemException(val problem: RommProblem) : Exception()

/**
 * Browses the owner's RomM server and brings a game onto this device. The catalogue lives in memory only: it is never written to the
 * library, never synced and never sent anywhere. A game becomes a library entry when it is downloaded.
 */
class RommModel(
    private val ctx: Context, private val store: LibraryStore, private val covers: Covers, private val importer: () -> Importer,
    private val platformMap: RommPlatformMap, private val vault: RommVault = RommVault(ctx),
) {
    enum class Phase { NotConfigured, Loading, Ready, Failed }

    var phase by mutableStateOf(if (vault.configured) Phase.Loading else Phase.NotConfigured); private set
    var failure by mutableStateOf<RommProblem?>(null); private set
    var platforms by mutableStateOf<List<RommPlatform>>(emptyList()); private set
    val items = mutableStateListOf<RommRom>()
    var total by mutableStateOf(0); private set
    var loadingMore by mutableStateOf(false); private set
    var version by mutableStateOf<String?>(null); private set
    var selectedPlatform by mutableStateOf<Int?>(null)
    var search by mutableStateOf("")
    /** 0..1 (or -1 unknown) per RomM game id while it downloads or imports. */
    val progress = mutableStateMapOf<Int, Float>()
    val failures = mutableStateMapOf<Int, RommProblem>()

    private var client: RommClient? = null
    private var generation = 0
    private var consumed = 0   // how many entries the server has handed over (hidden ones count: the offset is the server's)
    private val covers_ = ConcurrentHashMap<Int, ByteArray>()
    @Volatile private var cancel = false

    val configured: Boolean get() = vault.configured
    val address: String get() = vault.address
    val username: String get() = vault.username
    val hasMore: Boolean get() = consumed < total
    val tag: String get() = serverTag((RommAddress.parse(vault.address, HttpPolicy.ANDROID) as? AddressResult.Ok)?.address?.base?.toString() ?: vault.address)

    // ---- connect

    /** Checks the address and the account against the server, and keeps them only if they work. Returns the problem, or null. */
    suspend fun connect(addressText: String, user: String, password: String): RommProblem? {
        val addr = when (val r = RommAddress.parse(addressText, HttpPolicy.ANDROID)) {
            is AddressResult.Bad -> return RommProblem.Address(r.error, r.host)
            is AddressResult.Ok -> r.address
        }
        if (user.isBlank() || password.isEmpty()) return RommProblem.Fields
        val c = RommClient(addr, user, password)
        return try {
            withContext(Dispatchers.IO) {
                val v = c.heartbeat(); c.signIn(); val all = c.platforms()
                vault.save(addr.base.toString(), user, password)
                client = c; version = v; platforms = platformMap.runnable(all); items.clear(); total = 0; selectedPlatform = null
            }
            phase = Phase.Ready; null
        } catch (e: RommError) { RommProblem.Server(e) }
    }

    fun disconnect() {
        vault.clear(); client = null; platforms = emptyList(); items.clear(); total = 0; selectedPlatform = null; version = null
        progress.clear(); failures.clear(); covers_.clear(); phase = Phase.NotConfigured
    }

    private fun makeClient(): RommClient? {
        client?.let { return it }
        val a = (RommAddress.parse(vault.address, HttpPolicy.ANDROID) as? AddressResult.Ok)?.address ?: return null
        val p = vault.password() ?: return null
        return RommClient(a, vault.username, p).also { client = it }
    }

    // ---- browse

    suspend fun refreshPlatforms() {
        val c = makeClient() ?: run { phase = Phase.NotConfigured; return }
        phase = Phase.Loading
        try {
            platforms = withContext(Dispatchers.IO) { platformMap.runnable(c.platforms()) }
            if (selectedPlatform != null && platforms.none { it.id == selectedPlatform }) selectedPlatform = null
        } catch (e: RommError) { failure = RommProblem.Server(e); phase = Phase.Failed }
    }

    /** Loads the first page for the chosen platform and search. */
    suspend fun loadItems() {
        val c = makeClient() ?: return
        generation++; val gen = generation
        items.clear(); total = 0; consumed = 0; phase = Phase.Loading
        try {
            val page = withContext(Dispatchers.IO) { c.roms(selectedPlatform, search, 0) }
            if (gen != generation) return
            items.addAll(visible(page.items)); total = page.total ?: page.items.size; consumed = page.items.size
            phase = Phase.Ready
        } catch (e: RommError) { if (gen == generation) { failure = RommProblem.Server(e); phase = Phase.Failed } }
    }

    suspend fun loadMore() {
        val c = makeClient() ?: return
        if (!hasMore || loadingMore) return
        loadingMore = true
        val gen = generation
        try {
            val page = withContext(Dispatchers.IO) { c.roms(selectedPlatform, search, consumed) }
            if (gen != generation) return
            items.addAll(visible(page.items)); consumed += page.items.size
            if (page.items.isEmpty()) total = consumed
        } catch (e: RommError) { failure = RommProblem.Server(e); phase = Phase.Failed } finally { loadingMore = false }
    }

    /** Only games Parlor can run and the server can send. */
    fun visible(roms: List<RommRom>) = roms.filter { it.isDownloadable && platformMap.systemId(it.platformSlug) != null }

    suspend fun cover(rom: RommRom): ByteArray? {
        covers_[rom.id]?.let { return it }
        val c = makeClient() ?: return null
        val path = rom.pathCoverSmall.ifEmpty { rom.pathCoverLarge }
        if (path.isEmpty()) return null
        return withContext(Dispatchers.IO) { c.cover(path) }?.also { covers_[rom.id] = it }
    }

    // ---- on this device

    fun localGame(rom: RommRom): Game? {
        val key = rom.libraryKey(tag)
        return store.all().firstOrNull { it.source == key && store.path(it).exists() }
    }

    fun cancelDownloads() { cancel = true }

    /** Downloads a game from the server, imports it like any picked file (zips, discs and multi-disc sets included) and returns it. */
    suspend fun bringToDevice(rom: RommRom): Game {
        localGame(rom)?.let { return it }
        val c = makeClient() ?: throw RommProblemException(RommProblem.Server(RommError.Failed(RommError.Kind.BAD_CREDENTIALS)))
        if (progress.containsKey(rom.id)) throw RommProblemException(RommProblem.Server(RommError.Failed(RommError.Kind.CANCELLED)))
        val staging = File(File(ctx.cacheDir, "romm"), rom.id.toString())
        progress[rom.id] = 0f; failures.remove(rom.id); cancel = false
        try {
            return withContext(Dispatchers.IO) {
                staging.deleteRecursively(); staging.mkdirs()
                if (rom.sizeBytes > 0 && staging.usableSpace < rom.sizeBytes * 2) throw RommProblemException(RommProblem.NoSpace)
                val file = c.download(rom, staging, { cancel }) { p -> progress[rom.id] = if (p < 0) -1f else p * 0.9f }
                progress[rom.id] = 0.9f
                val before = store.all().map { it.id }.toSet()
                val report = importer().run(listOf(Source(Uri.fromFile(file), file.name, ""))) { }
                val sys = platformMap.systemId(rom.platformSlug)
                val added = store.all().firstOrNull { it.id !in before }
                val game = added
                    ?: store.all().firstOrNull { it.systemId == sys && it.title.equals(cleanTitle(rom.fsName.ifEmpty { rom.fsNameNoExt }), ignoreCase = true) }
                    ?: throw RommProblemException(report.skipped.firstOrNull()?.second?.let { RommProblem.NotPlayable(it) } ?: RommProblem.Unreadable)
                store.update(game.id) { it.copy(source = rom.libraryKey(tag)) }
                if (added != null) {
                    cover(rom)?.let { d -> covers.store(d)?.let { name -> store.update(game.id) { g -> g.copy(cover = name, coverCustom = true) } } }
                }
                store.byId(game.id)!!
            }
        } catch (e: RommError) { if (e.kind != RommError.Kind.CANCELLED) failures[rom.id] = RommProblem.Server(e); throw RommProblemException(RommProblem.Server(e)) }
        catch (e: RommProblemException) { failures[rom.id] = e.problem; throw e }
        finally { progress.remove(rom.id); staging.deleteRecursively() }
    }
}
