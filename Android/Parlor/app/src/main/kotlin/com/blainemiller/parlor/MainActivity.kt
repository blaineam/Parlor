// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import android.annotation.SuppressLint
import android.net.Uri
import android.opengl.GLSurfaceView
import android.os.Bundle
import android.util.Log
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import android.os.Handler
import android.os.Looper
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.foundation.layout.*
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import com.blainemiller.parlor.library.*
import com.blainemiller.parlor.netplay.NetplayDriver
import com.blainemiller.parlor.netplay.coreIdOf
import com.blainemiller.parlor.netplay.NetplayFlow
import com.blainemiller.parlor.netplay.NetplayHud
import com.blainemiller.parlor.club.Access
import com.blainemiller.parlor.club.ClubAccess
import com.blainemiller.parlor.club.ClubFeature
import com.blainemiller.parlor.club.ClubPolicy
import com.blainemiller.parlor.club.GameExtras
import com.blainemiller.parlor.netplay.NetplayModel
import com.blainemiller.parlor.ra.RaScreen
import com.blainemiller.parlor.ra.RaService
import com.blainemiller.parlor.ra.RaToastHost
import com.blainemiller.parlor.settings.AppSettings
import com.blainemiller.parlor.settings.SettingsScreen
import java.io.File
import kotlin.concurrent.thread

/** How the window is shared between the picture and the pad (docs/ANDROID.md "Foldables"). */
enum class Posture { Flat, Tabletop, Book }

class MainActivity : ComponentActivity() {
    private var emu: Emulator? = null
    private var controllers: Controllers? = null
    private val gameDb by lazy { com.blainemiller.parlor.identify.GameDatabase(File(filesDir, "databases")) }
    private val identifier by lazy { com.blainemiller.parlor.identify.Identifier(gameDb, store) }
    private val libraryOps by lazy {
        val covers = Covers(this).also { c -> c.siblings = { g -> Systems.byId(g.systemId)?.let { gameDb.siblings(g.databaseTitle, it) } ?: emptyList() } }
        LibraryOps(store, covers, { prefs.edit().putString("layout", it.name).apply() }, { prefs.edit().putString("sort", it.name).apply() }, { libState.games = store.all() }, identifier, gameDb)
    }
    /** The owner's own RomM server (docs/ROMM.md): browsed and downloaded from directly, never through any Parlor server. */
    private val romm by lazy {
        val map = com.blainemiller.parlor.romm.RommPlatformMap.parse(assets.open("romm-platforms.json").bufferedReader().readText())
        com.blainemiller.parlor.romm.RommModel(this, store, libraryOps.covers, { Importer(this, store, identifier) }, map)
    }
    private var settingsPads: Controllers? = null    // outside a game: lists and configures pads
    private var gl: GLSurfaceView? = null
    private var error by mutableStateOf<String?>(null)
    private var started by mutableStateOf(false)
    private var hud by mutableStateOf("")
    private var padsConnected by mutableIntStateOf(0)
    private var menuOpen by mutableStateOf(false)
    private var disconnected by mutableStateOf<String?>(null)
    private var fastOn by mutableStateOf(false)
    /** A short capsule at the top of the game ("Saved to slot 1"), cleared after a moment. */
    private var toast by mutableStateOf<String?>(null)
    private var toastSeq = 0
    private var rewoundSec by mutableStateOf(0.0)
    private var pickedSlot by mutableStateOf(1)   // the slot whose row shows when a member's twelve are numbers
    private var slotTick by mutableStateOf(0)   // bumped on every save so the pause menu re-reads the slot times
    private val onQuest by lazy { Quest.isQuest(this) }
    private enum class Screen { Library, Play, About, Credits, Controllers, Join, Extras, Achievements, Settings, Seat, Options, Romm }
    private var invite by mutableStateOf<com.blainemiller.parlor.netplay.Invite?>(null)
    private var screen by mutableStateOf(Screen.Library)
    private val libState = LibraryState()
    private lateinit var store: LibraryStore
    private var importer: Importer? = null
    private var current: Game? = null
    private var skin by mutableStateOf<Skin?>(null)
    private val prefs by lazy { getSharedPreferences("ui", MODE_PRIVATE) }
    private var haptics by mutableStateOf(true)
    private var hideTouchWithPad by mutableStateOf(true)
    private val touchState = TouchState()
    private val touchTick = mutableStateOf(0)
    /** "Play with friends": the relay lobby, roster and netcode session (docs/NETPLAY.md). */
    private val netplay by lazy {
        NetplayModel(prefs, { core, crc, _ -> com.blainemiller.parlor.netplay.Lobby.findMatch(libState.games, core, crc, { coreIdOf(it) }, { it.crc32 }) }, ::coreIdOf, library = { libState.games })
            .also { it.onLaunch = { g, d -> startGame(g, d) } }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        Systems.load(this); Skins.load(this); Looks.load(this); applicationContext.assets.let { a -> WallArt.from { a.open("console-art.json").bufferedReader().readText() } }
        RaService.init(this); AppSettings.init(this); ClubAccess.init(this)
        if (BuildConfig.DEBUG) intent?.getStringExtra("ra_host")?.let { RaService.debugHost(it) }   // before the saved session signs in (the CI lane points rcheevos at a local test server)
        RaService.resumeSession()
        store = LibraryStore(this)
        haptics = prefs.getBoolean("haptics", true); hideTouchWithPad = prefs.getBoolean("hideTouchWithPad", true)
        libState.coreIds = (Systems.list.filter { it.corePath(this) != null || (it.isWeb && com.blainemiller.parlor.flash.FlashRuntime.installed(this)) }.map { it.id } + (if (arcadeReady()) listOf("parlor") else emptyList())).toSet()
        libState.games = store.all()
        libState.layout = runCatching { LibLayout.valueOf(prefs.getString("layout", null) ?: "") }.getOrNull() ?: if (prefs.getBoolean("shelf", true)) LibLayout.Shelf else LibLayout.Grid
        libState.sort = runCatching { LibSort.valueOf(prefs.getString("sort", null) ?: "") }.getOrNull() ?: LibSort.Title
        thread { store.seedStarter(); runOnUiThread { libState.games = store.all(); libState.loaded = true } }
        setContent { Root() }
        inviteIntent(intent)
        debugIntent(intent)
    }

    override fun onNewIntent(intent: android.content.Intent) { super.onNewIntent(intent); setIntent(intent); inviteIntent(intent); debugIntent(intent) }

    /** An invite link (App Link or neonparlor://) opens the join sheet pre-filled; cold and warm starts both land here. */
    private fun inviteIntent(i: android.content.Intent?) {
        if (i?.action != android.content.Intent.ACTION_VIEW) return
        val inv = com.blainemiller.parlor.netplay.InviteLink.parse(i.dataString) ?: return
        i.data = null   // handled: a recreate must not reopen it
        invite = inv
        if (screen == Screen.Play) leaveGame()
        if (!inv.seat) netplay.leave()   // a fresh invite starts from the join screen, pre-filled
        screen = Screen.Join
    }

    /**
     * Debug builds only (drives the emulator boot checks, docs/CORE-QA-ANDROID.md): `am start -n .../.MainActivity --es playfile <path>` copies a
     * file the shell pushed into the library (system detected like an import) and starts it; `--es play <game id>` starts a library game.
     */
    private fun debugIntent(i: android.content.Intent?) {
        if (!BuildConfig.DEBUG || i == null) return
        i.getStringExtra("ra_host")?.let { RaService.debugHost(it) }
        ClubAccess.debugIntent(i)
        // `--es dat_base <url>`: the game database is fetched from a local stand-in server (the CI lane; the real source is the libretro-database repository).
        i.getStringExtra("dat_base")?.let { gameDb.base = it }
        // `--es addfile <path>`: like playfile, but only adds the game to the library (an imported game that is not a bundled starter).
        i.getStringExtra("addfile")?.let { path ->
            val f = File(path); if (!f.exists()) return
            val head = f.inputStream().use { s -> val b = ByteArray(0x8100); b.copyOf(maxOf(s.read(b), 0)) }
            val sys = Systems.detect(f.name, head) ?: return
            val gid = "debug-" + f.name.replace(Regex("[^A-Za-z0-9._-]"), "_")
            if (store.byId(gid) == null) { File(store.gamesDir, gid).mkdirs(); f.copyTo(File(File(store.gamesDir, gid), f.name), overwrite = true); store.add(Game(gid, cleanTitle(f.name), sys.id, f.name, "", System.currentTimeMillis())) }
            libState.games = store.all()
        }
        // `--es set_cover <game id>:<image path>`: gives a library game a cover (the system picture picker cannot be driven from a script).
        i.getStringExtra("set_cover")?.let { spec -> thread {
            store.seedStarter()
            val id = spec.substringBefore(':'); val f = File(spec.substringAfter(':'))
            val name = runCatching { libraryOps.covers.store(f.readBytes()) }.getOrNull()
            if (name != null) store.update(id) { it.copy(cover = name, coverCustom = true) }
            runOnUiThread { libState.games = store.all() }
        } }
        i.getStringExtra("play")?.let { id -> thread { store.seedStarter(); runOnUiThread { libState.games = store.all(); store.byId(id)?.let { startGame(it) } } } }
        i.getStringExtra("playfile")?.let { path ->
            val f = File(path); if (!f.exists()) return
            val head = f.inputStream().use { s -> val b = ByteArray(0x8100); b.copyOf(maxOf(s.read(b), 0)) }
            val sys = Systems.detect(f.name, head) ?: return
            val gid = "debug-" + f.name.replace(Regex("[^A-Za-z0-9._-]"), "_")
            val g = store.byId(gid) ?: Game(gid, cleanTitle(f.name), sys.id, f.name, "", System.currentTimeMillis()).also {
                File(store.gamesDir, gid).mkdirs(); f.copyTo(File(File(store.gamesDir, gid), f.name), overwrite = true); store.add(it)
            }
            libState.games = store.all(); startGame(g)
        }
    }

    private fun arcadeReady() = File(applicationInfo.nativeLibraryDir, "libbumperbash_libretro.so").exists()

    private fun startGame(g: Game, np: NetplayDriver? = null) {
        val sys = Systems.byId(g.systemId)
        if (sys?.isWeb == true) {   // Flash: Ruffle in a sealed web view, in its own process (docs/FLASH-ANDROID.md)
            if (!com.blainemiller.parlor.flash.FlashRuntime.installed(this)) { libState.message = getString(R.string.lib_not_playable, sys.name); return }
            libState.message = null
            store.touch(g.id); libState.games = store.all()
            startActivity(com.blainemiller.parlor.flash.FlashActivity.intent(this, g.id, store.path(g), g.title))
            return
        }
        val core = if (g.systemId == "parlor") File(applicationInfo.nativeLibraryDir, "lib${g.file}_libretro.so").takeIf { it.exists() }?.absolutePath else sys?.corePath(this)
        if (core == null) { libState.message = getString(R.string.lib_not_playable, sys?.name ?: getString(R.string.lib_this_system)); return }
        libState.message = null
        emu?.stop(); RaService.end(); controllers?.close()
        val e = Emulator(core, File(filesDir, "system").also { it.mkdirs() }, File(filesDir, "saves").also { it.mkdirs() })
        e.systemId = g.systemId
        if (np == null && sys != null && g.systemId != "parlor") {
            e.rewindLevel = AppSettings.rewindLevel(g.systemId)
            e.coreOptions = AppSettings.options.resolved(sys.core, g.id)
            e.onCatalog = { AppSettings.probe.save(sys.core, it) }
        }
        e.netplay = np   // remote play: the session steps the core and nothing is restored or saved
        val path = store.path(g)
        val disc = g.discs.size > 1 || path.extension.lowercase() in setOf("cue", "m3u", "chd", "iso", "img", "pbp")
        error = if (g.systemId == "parlor") e.start("", null, g.id) else if (disc) e.start(path.absolutePath, null, g.id) else e.start(path.absolutePath, path.readBytes(), g.id)   // the real path: fceumm and others open it by name first
        if (error != null) Log.e("Parlor", error!!)
        else if (np == null) {
            GameExtras.start(e, g, filesDir)
            // Achievements: hash + identify the game in the background; unlocks arrive as toasts.
            RaService.onResetRequested = { e.reset() }
            if (com.blainemiller.parlor.ra.RaConsole.of(g.systemId) != null) {
                val bytes = if (disc || path.length() > 96L * 1024 * 1024) null else runCatching { path.readBytes() }.getOrNull()
                e.locked { RaService.begin(g.systemId, e.coreHandle(), path.absolutePath, bytes) }   // not while the emulation thread runs the core
            }
        }
        val c = Controllers(this, e)
        c.onDisconnect = { port, name -> e.paused = true; disconnected = "Player ${port + 1}: $name" ; padsConnected = c.connected }
        emu = e; controllers = c; current = g; started = error == null; skin = Skins.forSystem(g.systemId)
        menuOpen = false; disconnected = null; fastOn = false
        if (np == null) { store.touch(g.id); libState.games = store.all() }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        screen = Screen.Play
    }

    /** Leaves the running game. In remote play this also leaves the room, unless the room itself ended ([toRoom]: show why). */
    private fun leaveGame(toRoom: Boolean = false) {
        if (netplay.phase != NetplayModel.Phase.Menu && !toRoom) netplay.leave()
        emu?.let { it.paused = true; it.autosave(); it.stop() }
        RaService.end()
        controllers?.close()
        emu = null; controllers = null; started = false; gl = null; gameRenderer = null; menuOpen = false; disconnected = null
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        libState.games = store.all(); screen = if (toRoom) Screen.Join else Screen.Library
    }

    private fun runImport(make: (Importer) -> List<Source>) {
        if (libState.busy != null) return
        val imp = Importer(this, store, identifier).also { importer = it }
        libState.busy = getString(R.string.imp_looking); libState.message = null
        thread {
            val rep = try { imp.run(make(imp)) { m -> runOnUiThread { libState.busy = m } } } catch (e: Exception) { ImportReport(emptyList(), emptyList(), listOf(getString(R.string.imp_label) to (e.message ?: getString(R.string.imp_failed_reason)))) }
            runOnUiThread { libState.busy = null; libState.report = rep; libState.games = store.all() }
        }
    }

    // Storage Access Framework: no storage permission; the user hands us exactly what they pick.
    private val pickFiles = registerForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris: List<Uri> ->
        if (uris.isNotEmpty()) runImport { it.sourcesOfFiles(uris) }
    }
    private val pickFolder = registerForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri: Uri? ->
        if (uri != null) runImport { it.sourcesOfTree(uri) }
    }

    @Composable
    private fun Root() {
        // The room ended while a match was on screen (host left, connection lost): leave the game and show why.
        LaunchedEffect(netplay.phase) { if (netplay.phase == NetplayModel.Phase.Ended && screen == Screen.Play) leaveGame(toRoom = true) }
        BackHandler(screen != Screen.Library) {
            when (screen) {
                Screen.Play -> if (menuOpen) { menuOpen = false; emu?.paused = disconnected != null } else { menuOpen = true; emu?.paused = true }
                Screen.Credits -> screen = Screen.About
                Screen.Settings -> screen = Screen.About
                Screen.Romm -> { romm.cancelDownloads(); libState.games = store.all(); screen = Screen.Library }
                Screen.Join -> { netplay.leave(); invite = null; screen = Screen.Library }
                Screen.Seat -> screen = Screen.Join
                Screen.Options -> { screen = Screen.Play; emu?.paused = disconnected != null }
                Screen.Extras -> { screen = Screen.Play; emu?.paused = disconnected != null }
                Screen.Achievements -> if (emu != null) { screen = Screen.Play; emu?.paused = disconnected != null } else screen = Screen.About
                Screen.Controllers -> if (emu != null) { screen = Screen.Play; emu?.paused = disconnected != null } else { settingsPads?.close(); settingsPads = null; screen = Screen.About }
                else -> screen = Screen.Library
            }
        }
        when (screen) {
            Screen.Library -> LibraryScreen(libState, ::startGame, { pickFiles.launch(arrayOf("*/*")) }, { pickFolder.launch(null) },
                { g -> store.remove(g.id); libState.games = store.all() }, { screen = Screen.About }, { importer?.cancelled = true },
                libraryOps, { netplay.leave(); invite = null; screen = Screen.Join },
                { g -> netplay.leave(); invite = null; netplay.host(g); screen = Screen.Join },
                onRomm = if (romm.configured) ({ screen = Screen.Romm }) else null)
            Screen.Romm -> com.blainemiller.parlor.romm.RommScreen(romm, libState.games, { g -> libState.games = store.all(); startGame(g) }, { romm.cancelDownloads(); libState.games = store.all(); screen = Screen.Library })
            Screen.Extras -> current?.let { g -> GameExtras.Screen(g, emu, filesDir) { screen = Screen.Play; emu?.paused = disconnected != null } }
            Screen.Achievements -> RaScreen(if (emu != null) current?.title else null) { if (emu != null) { screen = Screen.Play; emu?.paused = disconnected != null } else screen = Screen.About }
            Screen.About -> AboutScreen(BuildConfig.VERSION_NAME, { screen = Screen.Credits }, { openControllers() }, { screen = Screen.Achievements }, { screen = Screen.Settings }, { screen = Screen.Library })
            Screen.Settings -> SettingsScreen(this@MainActivity, romm) { screen = Screen.About }
            Screen.Credits -> CreditsScreen(remember { assets.open("credits.txt").bufferedReader().readText() }, { screen = Screen.About })
            Screen.Controllers -> ControllersScreen(
                controllers ?: settingsPads!!, haptics, { haptics = it; prefs.edit().putBoolean("haptics", it).apply() },
                hideTouchWithPad, { hideTouchWithPad = it; prefs.edit().putBoolean("hideTouchWithPad", it).apply() },
                { if (emu != null) { screen = Screen.Play; emu?.paused = disconnected != null } else { screen = Screen.About; settingsPads?.close(); settingsPads = null } })
            Screen.Join -> if (invite?.seat == true) com.blainemiller.parlor.netplay.JoinScreen(invite, { invite = null; screen = Screen.Library }, { screen = Screen.Seat })
                else NetplayFlow(netplay, invite) { netplay.leave(); invite = null; screen = Screen.Library }
            Screen.Seat -> invite?.let { com.blainemiller.parlor.netplay.SeatScreen(it) { screen = Screen.Join } } ?: run { screen = Screen.Library }
            Screen.Options -> current?.let { g -> Systems.byId(g.systemId)?.let { sys -> emu?.let { e ->
                com.blainemiller.parlor.settings.GameOptionsScreen(this@MainActivity, sys, g, e, { e.autosave(); startGame(g) }, { screen = Screen.Play; e.paused = disconnected != null }) } } }
            Screen.Play -> PlayScreen()
        }
        ClubAccess.Sheet(this)
    }

    private fun openControllers() {
        if (controllers == null && settingsPads == null) settingsPads = Controllers(this, Emulator("", File(filesDir, "system"), File(filesDir, "saves")))
        screen = Screen.Controllers
    }

    @SuppressLint("RestrictedApi")   // lint false positive: ComponentActivity.dispatchKeyEvent is the public Activity override
    override fun dispatchKeyEvent(e: KeyEvent): Boolean {
        val em = emu
        if (screen == Screen.Play && em != null && e.action == KeyEvent.ACTION_DOWN && e.repeatCount == 0) when (e.keyCode) {
            KeyEvent.KEYCODE_F5 -> { saveSlot(1); return true }
            KeyEvent.KEYCODE_F7 -> { loadSlot(1); return true }
        }
        if (screen == Screen.Play && e.keyCode == KeyEvent.KEYCODE_TAB) { em?.fastForward = e.action == KeyEvent.ACTION_DOWN; return true }
        val pads = if (screen == Screen.Controllers) (controllers ?: settingsPads) else controllers
        if (screen != Screen.Library && screen != Screen.About && pads?.onKey(e) == true) return true
        return super.dispatchKeyEvent(e)
    }

    override fun dispatchGenericMotionEvent(e: MotionEvent): Boolean =
        (screen == Screen.Play && controllers?.onMotion(e) == true) || super.dispatchGenericMotionEvent(e)

    override fun onPause() { super.onPause(); gl?.onPause(); emu?.let { it.paused = true; it.autosave() } }
    override fun onResume() { super.onResume(); ClubAccess.recheck(); gl?.onResume(); emu?.paused = menuOpen || disconnected != null }
    override fun onDestroy() { emu?.stop(); RaService.end(); controllers?.close(); settingsPads?.close(); super.onDestroy() }

    private var gameRenderer: GameRenderer? = null

    private fun fit(r: SRect, aspect: Float, v: String = "center"): SRect {
        val w = minOf(r.w, r.h * aspect); val h = w / aspect
        return SRect(r.x + (r.w - w) / 2, when (v) { "bottom" -> r.y + r.h - h; "top" -> r.y; else -> r.y + (r.h - h) / 2 }, w, h)
    }

    @Composable
    private fun PlayScreen() {
        val sk = skin ?: return
        val cfg = LocalConfiguration.current
        val density = LocalDensity.current
        val dir = LocalLayoutDirection.current
        val info by remember { WindowInfoTracker.getOrCreate(this@MainActivity).windowLayoutInfo(this@MainActivity) }.collectAsState(initial = null)
        val fold = info?.displayFeatures?.filterIsInstance<FoldingFeature>()?.firstOrNull()
        val ins = WindowInsets.safeDrawing
        val insL = ins.getLeft(density, dir).toFloat(); val insT = ins.getTop(density).toFloat()
        val insR = ins.getRight(density, dir).toFloat(); val insB = ins.getBottom(density).toFloat()
        LaunchedEffect(started) {
            while (true) {
                val e = emu; val r = gameRenderer
                if (BuildConfig.DEBUG && e != null && r != null) hud = "frames ${e.framesRun}  shown ${r.presented}  underruns ${e.underruns}  pads ${controllers?.connected ?: 0}  input 0x${Integer.toHexString(e.seenInput)}"
                padsConnected = controllers?.connected ?: 0
                kotlinx.coroutines.delay(500)
            }
        }
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val w = constraints.maxWidth.toFloat(); val h = constraints.maxHeight.toFloat()
            val safe = SRect(insL, insT, (w - insL - insR).coerceAtLeast(1f), (h - insT - insB).coerceAtLeast(1f))
            val tablet = cfg.smallestScreenWidthDp >= 600
            val landscape = w > h
            val aspect = emu?.aspect ?: 1.5f
            val padOnly = (padsConnected > 0 && hideTouchWithPad) || (onQuest && padsConnected > 0)
            val posture = when {
                fold == null -> Posture.Flat
                fold.orientation == FoldingFeature.Orientation.HORIZONTAL && fold.state == FoldingFeature.State.HALF_OPENED -> Posture.Tabletop
                fold.orientation == FoldingFeature.Orientation.VERTICAL && (fold.state == FoldingFeature.State.HALF_OPENED || fold.isSeparating) -> Posture.Book
                else -> Posture.Flat
            }
            val hinge = fold?.bounds
            // One plan: the layout whose background and decor are drawn, the pane the controls live in, and where the picture goes.
            var layout: SLayout; var padPane: SRect; var picture: SRect
            when {
                posture == Posture.Tabletop && hinge != null && !padOnly -> {
                    layout = sk.layout(false, tablet)
                    val top = SRect(safe.x, safe.y, safe.w, (hinge.top - safe.y).coerceAtLeast(1f))
                    padPane = SRect(safe.x, hinge.bottom.toFloat(), safe.w, (safe.y + safe.h - hinge.bottom).coerceAtLeast(1f))
                    picture = fit(SRect(top.x + 8, top.y + 8, top.w - 16, top.h - 16), aspect, "bottom")
                }
                posture == Posture.Book && hinge != null && !padOnly -> {
                    layout = sk.layout(false, tablet)
                    val left = SRect(safe.x, safe.y, (hinge.left - safe.x).coerceAtLeast(1f), safe.h)
                    padPane = SRect(hinge.right.toFloat(), safe.y, (safe.x + safe.w - hinge.right).coerceAtLeast(1f), safe.h)
                    picture = fit(SRect(left.x + 8, left.y + 8, left.w - 16, left.h - 16), aspect)
                }
                else -> {
                    layout = sk.layout(landscape, tablet); padPane = safe
                    picture = if (padOnly || layout.overlay) fit(safe, aspect) else {
                        val g = SkinGeometry(layout, safe.w, safe.h, safe.x, safe.y); fit(g.screen(), aspect)
                    }
                }
            }
            if (padOnly) layout = layout.copy(controls = layout.controls.filter { c -> c.inputs.any { it == "menu" || it == "fastForwardToggle" } }, decor = emptyList())
            val geo = remember(layout, padPane) { SkinGeometry(layout, padPane.w, padPane.h, padPane.x, padPane.y) }
            val c1 = Color(layout.bg); val c2 = layout.bg2?.let { Color(it) } ?: c1
            Canvas(Modifier.fillMaxSize()) {
                drawRect(Brush.verticalGradient(listOf(c1, c2)))
                drawSkinDecor(geo)
            }
            if (started) AndroidView(
                factory = { ctx ->
                    GLSurfaceView(ctx).apply {
                        setEGLContextClientVersion(3); preserveEGLContextOnPause = true
                        val r = GameRenderer(emu!!); gameRenderer = r; setRenderer(r); renderMode = GLSurfaceView.RENDERMODE_CONTINUOUSLY
                        gl = this
                    }
                },
                modifier = Modifier
                    .offset(with(density) { picture.x.toDp() }, with(density) { picture.y.toDp() })
                    .size(with(density) { picture.w.toDp() }, with(density) { picture.h.toDp() }).testTag("picture"),
            )
            SkinTouchLayer(geo, { emu }, touchState, touchTick, haptics, onMenu = { openMenu() },
                onFastToggle = { fastOn = !fastOn; emu?.fastForward = fastOn })
            if (layout.controls.none { c -> c.inputs.contains("menu") }) MenuButton(Modifier.align(Alignment.TopStart).windowInsetsPadding(WindowInsets.safeDrawing).padding(4.dp))
            Column(Modifier.align(Alignment.TopEnd).windowInsetsPadding(WindowInsets.safeDrawing).padding(top = 40.dp, end = 4.dp)) {
                if (hud.isNotEmpty() && BuildConfig.DEBUG) Text(hud, color = Color(0xFF9A8FC8), fontSize = (if (onQuest) 14 else 10).sp)
                error?.let { Text(it, color = Color(0xFFFF5D6C), fontSize = 12.sp) }
            }
            if (netplay.phase == NetplayModel.Phase.Playing) NetplayHud(netplay)
            RewindControl()
            RaToastHost(Modifier.align(Alignment.TopCenter).windowInsetsPadding(WindowInsets.safeDrawing).padding(top = 46.dp))
            if (menuOpen) PauseMenu()
            disconnected?.let { who ->
                AlertDialog(onDismissRequest = {}, containerColor = Palette.panel,
                    title = { Text(stringResource(R.string.pad_lost), color = Palette.cream) },
                    text = { Text(stringResource(R.string.pad_lost_body, who), color = Palette.dim) },
                    confirmButton = { TextButton({ disconnected = null; emu?.paused = menuOpen }) { Text(stringResource(R.string.resume), color = Palette.cream) } },
                    dismissButton = { TextButton({ disconnected = null; leaveGame() }) { Text(stringResource(R.string.library), color = Palette.cream) } })
            }
        }
    }

    /** Hold to rewind: the emulation thread steps backward through captured states while the pill is pressed. */
    @Composable
    private fun BoxScope.RewindControl() {
        val e = emu ?: return
        val can = started && netplay.phase != NetplayModel.Phase.Playing && e.rewindPlan?.holdAvailable == true && !RaService.hardcoreOn
        LaunchedEffect(e, can) { while (can) { rewoundSec = if (e.rewinding) e.rewoundSeconds else 0.0; kotlinx.coroutines.delay(100) } }
        Column(Modifier.align(Alignment.TopCenter).windowInsetsPadding(WindowInsets.safeDrawing).padding(top = 4.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            toast?.let { t -> Text(t, color = Palette.cream, fontSize = 13.sp, modifier = Modifier.clip(RoundedCornerShape(12.dp)).background(Color(0xE60B0A1A)).border(1.dp, Palette.cyan, RoundedCornerShape(12.dp)).padding(horizontal = 12.dp, vertical = 6.dp).semantics { liveRegion = androidx.compose.ui.semantics.LiveRegionMode.Polite }) }
            if (rewoundSec > 0.05) Text(stringResource(R.string.rewind_badge, "%.1f".format(rewoundSec)), color = Palette.cream, fontSize = 13.sp, fontWeight = FontWeight.Bold, modifier = Modifier.clip(RoundedCornerShape(12.dp)).background(Color(0xE60B0A1A)).border(1.dp, Palette.pink, RoundedCornerShape(12.dp)).padding(horizontal = 12.dp, vertical = 6.dp))
        }
        if (can && !menuOpen) {
            val a11y = stringResource(R.string.rewind_hold_a11y)
            Text(stringResource(R.string.rewind_hold), color = Palette.cream, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                modifier = Modifier.align(Alignment.TopStart).windowInsetsPadding(WindowInsets.safeDrawing).padding(start = 4.dp, top = 52.dp)
                    .clip(RoundedCornerShape(50)).background(Color(0x99100E26)).border(1.dp, Palette.boothHi, RoundedCornerShape(50)).padding(horizontal = 14.dp, vertical = 8.dp)
                    .testTag("rewind").semantics { contentDescription = a11y }
                    .pointerInput(e) { detectTapGestures(onPress = { e.rewindHeld = true; try { tryAwaitRelease() } finally { e.rewindHeld = false } }) })
        }
    }

    private fun showToast(m: String) { toast = m; val n = ++toastSeq; Handler(Looper.getMainLooper()).postDelayed({ if (n == toastSeq) toast = null }, 2200) }
    /** False when nothing was saved. Past the free slots of a game the club is offered; a slot that already holds a save is never refused. */
    private fun saveSlot(n: Int): Boolean {
        val e = emu ?: return false
        if (!ClubPolicy.canSaveSlot(n, e.existingSlots(), moreSlots)) { openMenu(); ClubAccess.showSheet(); return false }
        if (e.quickSave(n)) { slotTick++; showToast(getString(R.string.toast_saved, n)) }
        return true
    }
    private val moreSlots get() = ClubAccess.access(ClubFeature.SAVE_SLOTS) == Access.OPEN
    private fun loadSlot(n: Int): Boolean {
        val e = emu ?: return false
        if (RaService.hardcoreActive) { showToast(getString(R.string.ra_hc_load)); return false }
        if (e.slotTime(n) == 0L) { showToast(getString(R.string.toast_slot_empty, n)); return false }
        return if (e.quickLoad(n)) { showToast(getString(R.string.toast_loaded, n)); true } else { showToast(getString(R.string.toast_load_fail, n)); false }
    }

    @Composable
    private fun MenuButton(m: Modifier) = Pill(stringResource(R.string.menu), Color(0x99100E26), m.testTag("menu")) { openMenu() }

    /** Hardcore limits how often the game can be paused; otherwise the menu always opens. */
    private fun openMenu() {
        val wait = RaService.framesUntilPauseAllowed()
        if (wait > 0) { showToast(getString(R.string.ra_hc_pause, wait)); return }
        menuOpen = true; emu?.paused = true
    }

    @Composable
    private fun SlotsSection() {
        val e = emu ?: return
        Text(stringResource(R.string.slots_title), color = Palette.dim, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.fillMaxWidth().padding(top = 4.dp))
        val all = remember(slotTick, moreSlots) { ClubPolicy.slots(e.existingSlots(), moreSlots) }
        // A few slots are a row each; more of them are numbers to pick from and one row, so the rest of the menu stays in reach.
        val short = all.size <= ClubPolicy.FREE_SLOTS + 1
        if (!short) for (six in all.chunked(6)) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (n in six) {
                val a11y = stringResource(R.string.slot_n, n)
                val on = n == pickedSlot; val used = remember(slotTick, n) { e.slotTime(n) != 0L }
                Box(Modifier.weight(1f).height(40.dp).clip(RoundedCornerShape(12.dp)).background(if (on) Palette.pink else if (used) Palette.boothHi else Palette.ink)
                    .clickable { pickedSlot = n }.testTag("slot$n").semantics { contentDescription = a11y; selected = on }, contentAlignment = Alignment.Center) {
                    Text("$n", color = if (on) Palette.ink else if (used) Palette.cream else Palette.dim, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            repeat(6 - six.size) { Spacer(Modifier.weight(1f)) }
        }
        for (n in if (short) all else listOf(if (pickedSlot in all) pickedSlot else all.first())) {
            val t = remember(slotTick, n) { e.slotTime(n) }
            val label = stringResource(R.string.slot_n, n)
            val sub = if (t == 0L) stringResource(R.string.slot_empty) else stringResource(R.string.slot_saved, android.text.format.DateUtils.getRelativeTimeSpanString(t, System.currentTimeMillis(), android.text.format.DateUtils.MINUTE_IN_MILLIS))
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Column(Modifier.weight(1f)) {
                    Text(label, color = Palette.cream, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                    Text(sub, color = Palette.dim, fontSize = 12.sp)
                }
                Pill(stringResource(R.string.slot_save), Palette.boothHi, Modifier.testTag("save$n").semantics { contentDescription = getString(R.string.slot_save_a11y, n) }) { if (saveSlot(n)) { menuOpen = false; emu?.paused = false } }
                Pill(stringResource(R.string.slot_load), if (t == 0L) Palette.panel else Palette.boothHi, Modifier.testTag("load$n").semantics { contentDescription = getString(R.string.slot_load_a11y, n) }) { if (loadSlot(n)) { menuOpen = false; emu?.paused = false } }
            }
        }
        ClubAccess.LockedRow(ClubFeature.SAVE_SLOTS, Modifier)
    }

    @Composable
    private fun JumpRow() {
        val e = emu ?: return
        val plan = e.rewindPlan
        val reach = remember(menuOpen) { e.jumpReachSeconds() }
        val secs = AppSettings.jumpSeconds
        val sub = when { plan == null || !plan.jumpAvailable -> stringResource(R.string.rewind_off); reach < 1 -> stringResource(R.string.rewind_none); else -> stringResource(R.string.rewind_jump_sub, reach) }
        val ok = plan?.jumpAvailable == true && reach >= 1
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
            Pill(stringResource(R.string.rewind_jump, secs), if (ok) Palette.boothHi else Palette.panel, Modifier.fillMaxWidth().testTag("jump")) {
                if (ok) { val got = e.jumpBack(secs); if (got > 0) { showToast(getString(R.string.toast_jumped, Math.round(got).toInt())); menuOpen = false; e.paused = false } else showToast(getString(R.string.rewind_none)) }
            }
            Text(sub, color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 2.dp))
        }
    }

    @Composable
    private fun PauseMenu() {
        Box(Modifier.fillMaxSize().background(Color(0xD90B0A1A)).windowInsetsPadding(WindowInsets.safeDrawing), contentAlignment = Alignment.Center) {
            Column(Modifier.widthIn(max = 360.dp).fillMaxWidth().padding(20.dp).clip(RoundedCornerShape(24.dp)).background(Palette.panel).border(1.dp, Palette.line, RoundedCornerShape(24.dp)).padding(20.dp).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(current?.title ?: "", color = Palette.cream, fontSize = 20.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center, modifier = Modifier.padding(bottom = 6.dp))
                val w = Modifier.fillMaxWidth()
                Pill(stringResource(R.string.resume), Palette.pink, w.testTag("resume")) { menuOpen = false; emu?.paused = disconnected != null }
                // Remote play: save states, reset and fast-forward would put the players out of step, so the menu leaves them out.
                if (netplay.phase != NetplayModel.Phase.Playing) {
                    SlotsSection()
                    JumpRow()
                    GameExtras.MenuRow(w, ::showToast) { menuOpen = false; screen = Screen.Extras }
                    Pill(stringResource(R.string.reset), Palette.boothHi, w.testTag("reset")) { emu?.reset(); menuOpen = false; emu?.paused = false }
                    Pill(stringResource(if (fastOn) R.string.ff_on else R.string.ff_off), Palette.boothHi, w) { fastOn = !fastOn; emu?.fastForward = fastOn }
                }
                if (netplay.phase != NetplayModel.Phase.Playing && current?.let { it.systemId != "parlor" && Systems.byId(it.systemId) != null } == true)
                    Pill(stringResource(R.string.menu_core_options), Palette.boothHi, w.testTag("core-options")) { menuOpen = false; screen = Screen.Options }
                Pill(stringResource(R.string.ra_menu), Palette.boothHi, w.testTag("achievements")) { menuOpen = false; screen = Screen.Achievements }
                Pill(stringResource(R.string.controllers), Palette.boothHi, w.testTag("controllers")) { menuOpen = false; screen = Screen.Controllers }
                Pill(stringResource(if (netplay.phase == NetplayModel.Phase.Playing) R.string.np_menu_leave else R.string.to_library), Palette.boothHi, w.testTag("library")) { leaveGame() }
            }
        }
    }
}
