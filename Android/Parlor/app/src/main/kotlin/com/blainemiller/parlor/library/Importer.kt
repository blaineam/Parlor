// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.library

import android.content.Context
import com.blainemiller.parlor.R
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import java.io.File
import java.util.UUID
import java.util.zip.ZipInputStream

/** One file the user handed us through the Storage Access Framework. [dir] is its folder relative to the picked root. */
data class Source(val uri: Uri, val name: String, val dir: String)

data class ImportReport(val added: List<String>, val already: List<String>, val skipped: List<Pair<String, String>>)

/**
 * Import pipeline: SAF picks (files or a whole tree, no storage permission) are staged in the app cache,
 * zips are extracted (streamed, zip-slip and inflate-ratio guarded), then each staged folder is turned into games:
 * a `.cue` or `.m3u` plus the files it names becomes ONE game, everything else with a known extension is one ROM.
 * The system comes from header sniffing then the extension table of the shared data/systems.json. The CRC-32
 * is streamed and stored; each new game is then identified against the libretro-database list for its system
 * (downloaded once when the first game of a system is imported, then cached; see [com.blainemiller.parlor.identify.GameDatabase]).
 */
class Importer(private val ctx: Context, private val store: LibraryStore, private val identifier: com.blainemiller.parlor.identify.Identifier? = null) {
    @Volatile var cancelled = false
    private var onProgress: (String) -> Unit = {}

    companion object {
        const val MAX_ENTRIES = 20_000
        const val MAX_RATIO = 1100L
        const val MAX_BYTES = 8L shl 30
        private val DISC_EXT = setOf("cue", "m3u", "chd", "iso", "img", "pbp")
        private val SIDE_EXT = setOf("bin", "sub", "ccd", "mds", "mdf", "wav", "ogg", "flac")
    }

    /** Files directly picked (no folder). */
    fun sourcesOfFiles(uris: List<Uri>): List<Source> = uris.map { Source(it, displayName(it), "") }

    /** Recursively lists a tree picked with ACTION_OPEN_DOCUMENT_TREE. */
    fun sourcesOfTree(tree: Uri): List<Source> {
        val out = ArrayList<Source>()
        val rootId = DocumentsContract.getTreeDocumentId(tree)
        fun walk(docId: String, rel: String) {
            if (cancelled || out.size > MAX_ENTRIES) return
            val kids = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId)
            ctx.contentResolver.query(kids, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE), null, null, null)?.use { c ->
                val rows = ArrayList<Triple<String, String, String>>()
                while (c.moveToNext()) rows += Triple(c.getString(0), c.getString(1) ?: "", c.getString(2) ?: "")
                for ((id, name, mime) in rows) {
                    if (name.startsWith(".")) continue
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) walk(id, if (rel.isEmpty()) name else "$rel/$name")
                    else out += Source(DocumentsContract.buildDocumentUriUsingTree(tree, id), name, rel)
                }
            }
        }
        walk(rootId, "")
        return out
    }

    private fun displayName(u: Uri): String =
        ctx.contentResolver.query(u, null, null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(c.getColumnIndexOrThrow(OpenableColumns.DISPLAY_NAME)) else null
        } ?: u.lastPathSegment?.substringAfterLast('/') ?: "game"

    fun run(sources: List<Source>, progress: (String) -> Unit): ImportReport {
        onProgress = progress
        val added = ArrayList<String>(); val already = ArrayList<String>(); val skipped = ArrayList<Pair<String, String>>()
        val stage = File(ctx.cacheDir, "import-" + UUID.randomUUID()).also { it.mkdirs() }
        try {
            for (s in sources) {
                if (cancelled) break
                progress(ctx.getString(R.string.imp_reading, s.name))
                val ext = s.name.substringAfterLast('.', "").lowercase()
                val dir = File(stage, safeRel(s.dir)).also { it.mkdirs() }
                try {
                    val bios = Systems.biosOwner(s.name)
                    if (bios != null) {
                        // A BIOS dump is not a game: it goes to the cores' system folder (never into the library).
                        copy(s.uri, File(File(ctx.filesDir, "system").also { it.mkdirs() }, s.name.replace('/', '_')))
                        added += ctx.getString(R.string.imp_bios, s.name, bios.shortName)
                    }
                    else if (ext == "zip") unzip(s, File(dir, s.name.substringBeforeLast('.').replace('/', '_')))
                    else if (ext in Systems.romExtensions || ext in DISC_EXT || ext in SIDE_EXT) copy(s.uri, File(dir, s.name.replace('/', '_')))
                    else skipped += s.name to ctx.getString(R.string.imp_not_game)
                } catch (e: Exception) { skipped += s.name to (e.message ?: ctx.getString(R.string.imp_cant_read)) }
            }
            if (!cancelled) process(stage, added, already, skipped, progress)
        } finally { stage.deleteRecursively() }
        return ImportReport(added, already, skipped)
    }

    private fun safeRel(rel: String) = rel.split('/').filter { it.isNotEmpty() && it != ".." }.joinToString("/")

    private fun copy(uri: Uri, dst: File) {
        ctx.contentResolver.openInputStream(uri)!!.use { i -> dst.outputStream().use { o -> i.copyTo(o, 1 shl 20) } }
    }

    private fun unzip(s: Source, into: File) {
        val size = ctx.contentResolver.openAssetFileDescriptor(s.uri, "r")?.use { it.length } ?: -1L
        into.mkdirs()
        var count = 0; var total = 0L
        ZipInputStream(ctx.contentResolver.openInputStream(s.uri)!!.buffered(1 shl 20)).use { z ->
            while (true) {
                val e = z.nextEntry ?: break
                if (e.isDirectory) continue
                if (++count > MAX_ENTRIES) throw IllegalStateException(ctx.getString(R.string.imp_too_many, s.name))
                val rel = safeRel(e.name.replace('\\', '/'))
                if (rel.isEmpty()) continue
                val out = File(into, rel)
                // zip-slip: the resolved path must stay under the destination.
                if (!out.canonicalPath.startsWith(into.canonicalPath + File.separator)) throw IllegalStateException(ctx.getString(R.string.imp_unsafe, s.name))
                out.parentFile?.mkdirs()
                out.outputStream().use { o ->
                    val buf = ByteArray(1 shl 16); var n: Int
                    while (z.read(buf).also { n = it } >= 0) {
                        total += n
                        if (total > MAX_BYTES || (size > 0 && total / size > MAX_RATIO && total > (64L shl 20))) throw IllegalStateException(ctx.getString(R.string.imp_inflates, s.name))
                        o.write(buf, 0, n)
                    }
                }
            }
        }
    }

    private fun process(root: File, added: MutableList<String>, already: MutableList<String>, skipped: MutableList<Pair<String, String>>, progress: (String) -> Unit) {
        val dirs = root.walkTopDown().filter { it.isDirectory }.toList()
        for (d in dirs) {
            val files = d.listFiles { f -> f.isFile }?.sortedBy { it.name.lowercase() } ?: continue
            val byLower = files.associateBy { it.name.lowercase() }
            fun find(n: String) = byLower[n.substringAfterLast('/').substringAfterLast('\\').lowercase()]
            val consumed = HashSet<File>()
            // Playlists and cue sheets pull in the files they name: one game per sheet.
            for (f in files.filter { it.extension.lowercase() == "m3u" } + files.filter { it.extension.lowercase() == "cue" }) {
                if (cancelled) return
                if (f in consumed) continue
                progress(ctx.getString(R.string.imp_importing, f.name))
                val named = referenced(f).map { n -> find(n) to n }
                val missing = named.filter { it.first == null }.map { it.second }
                if (missing.isNotEmpty()) { skipped += f.name to ctx.getString(R.string.imp_missing, missing.first()); consumed += f; continue }
                val members = named.mapNotNull { it.first }.distinct()
                val sub = members.flatMap { m -> if (m.extension.lowercase() == "cue") referenced(m).mapNotNull { find(it) } + m else listOf(m) }.distinct()
                consumed += f; consumed += sub
                finish(f.name, listOf(f) + sub, f, added, already, skipped)
            }
            for (f in files) {
                if (cancelled) return
                if (f in consumed) continue
                val ext = f.extension.lowercase()
                if (ext in SIDE_EXT && ext !in Systems.romExtensions) {
                    // A lone .bin is a cartridge dump when it says so (Mega Drive header) or is a plain 2600-sized image.
                    if (ext == "bin") {
                        val head = f.inputStream().use { i -> val b = ByteArray(0x8100); val n = maxOf(i.read(b), 0); b.copyOf(n) }
                        val sys = Systems.detect(f.name, head) ?: if (f.length() in 1024..65536 && f.length() % 1024 == 0L) Systems.byId("atari2600") else null
                        if (sys != null) { progress(ctx.getString(R.string.imp_importing, f.name)); finish(f.name, listOf(f), f, added, already, skipped, sys) }
                        else skipped += f.name to ctx.getString(R.string.imp_bin_no_cue)
                    }
                    continue
                }
                if (ext !in Systems.romExtensions) continue
                progress(ctx.getString(R.string.imp_importing, f.name))
                finish(f.name, listOf(f), f, added, already, skipped)
            }
        }
    }

    private fun referenced(sheet: File): List<String> {
        val text = runCatching { sheet.readText(Charsets.ISO_8859_1) }.getOrDefault("")
        return if (sheet.extension.lowercase() == "cue")
            Regex("""(?im)^\s*FILE\s+(?:"([^"]+)"|(\S+))""").findAll(text).map { it.groupValues[1].ifEmpty { it.groupValues[2] } }.toList()
        else text.lines().map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("#") }
    }

    private fun finish(label: String, files: List<File>, entry: File, added: MutableList<String>, already: MutableList<String>, skipped: MutableList<Pair<String, String>>, forced: SystemInfo? = null) {
        val head = entry.inputStream().use { i -> val b = ByteArray(0x8100); val n = maxOf(i.read(b), 0); b.copyOf(n) }
        val isSheet = entry.extension.lowercase() in setOf("cue", "m3u")
        val system = forced ?: if (isSheet) Systems.byId("psx") else Systems.detect(entry.name, head)
        if (system == null) { skipped += label to ctx.getString(R.string.imp_unknown_system); return }
        val crc = Crc.of(files.firstOrNull { it.extension.lowercase() in setOf("bin", "chd", "iso", "img", "pbp") } ?: entry)
        if (store.hasCrc(crc, system.id)) { already += label; return }
        val id = UUID.randomUUID().toString().take(12)
        val dst = File(store.gamesDir, id).also { it.mkdirs() }
        // Flat folder: sheets refer to their siblings by bare name.
        for (f in files) f.copyTo(File(dst, f.name), overwrite = true)
        if (entry.extension.lowercase() == "cue") fixCue(File(dst, entry.name), dst)
        val game = Game(id, cleanTitle(entry.name), system.id, entry.name, crc, System.currentTimeMillis(), discs = files.map { it.name })
        store.add(game)
        // Identify against the libretro-database list for the system (downloaded once, then cached; a failure just leaves the file's own title).
        if (identifier != null && !cancelled && !system.isWeb) { onProgress(ctx.getString(R.string.imp_identifying, label)); runCatching { identifier?.identify(game, download = true) } }
        added += label
    }

    /** Rewrites FILE lines to bare names that exist in [dir] (case or path differences). */
    private fun fixCue(cue: File, dir: File) {
        val names = dir.list()?.associateBy { it.lowercase() } ?: return
        val re = Regex("""^(\s*FILE\s+)(?:"([^"]+)"|(\S+))(.*)$""", RegexOption.IGNORE_CASE)
        val fixed = cue.readText(Charsets.ISO_8859_1).lines().joinToString("\n") { l ->
            val m = re.find(l) ?: return@joinToString l
            val raw = m.groupValues[2].ifEmpty { m.groupValues[3] }
            val real = names[raw.substringAfterLast('/').substringAfterLast('\\').lowercase()] ?: raw
            "${m.groupValues[1]}\"$real\"${m.groupValues[4]}"
        }
        cue.writeText(fixed, Charsets.ISO_8859_1)
    }
}
