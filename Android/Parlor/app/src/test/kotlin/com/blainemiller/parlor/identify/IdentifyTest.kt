package com.blainemiller.parlor.identify

import com.blainemiller.parlor.library.Game
import com.blainemiller.parlor.library.SystemInfo
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.io.IOException

class IdentifyTest {
    private val dat = """
clrmamepro (
	name "Nintendo - Nintendo Entertainment System"
)

game (
	name "Super Test Bros. (USA) (Rev 1)"
	description "Super Test Bros. (USA) (Rev 1)"
	region "USA"
	rom ( name "Super Test Bros. (USA) (Rev 1).nes" size 40976 crc 1a2b3c4d md5 00 sha1 0123456789abcdef0123456789abcdef01234567 )
)
game (
	name "Super Test Bros. (Europe)"
	rom ( name "Super Test Bros. (Europe).nes" size 40976 crc DEADBEEF
		sha1 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa )
)
game (
	name "Legend of Testing, The (Japan) (1994-05-01)"
	serial "SLPS-00001"
	rom ( name "Legend of Testing, The (Japan) (Track 1).bin" size 100 crc 00000abc )
)
"""

    @Test fun parserReadsWrappedEntriesAndParenthesesInNames() {
        val e = DatParser.parse(dat)
        assertEquals(3, e.size)
        assertEquals("Super Test Bros. (USA) (Rev 1)", e[0].name)
        assertEquals("1A2B3C4D", e[0].crc); assertEquals("0123456789abcdef0123456789abcdef01234567", e[0].sha1); assertEquals(40976L, e[0].size)
        assertEquals("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", e[1].sha1)   // the SHA-1 sat on the next line
        assertEquals("00000ABC", e[2].crc); assertEquals("SLPS-00001", e[2].serial); assertEquals(1994, e[2].year); assertEquals("Japan", e[2].regionLabel)
    }

    @Test fun matchOrderIsHashThenSerialThenName() {
        val idx = DatIndex(DatParser.parse(dat))
        assertEquals(DatIndex.Method.SHA1, idx.match(listOf(RomHasher.Digest("FFFFFFFF", "0123456789abcdef0123456789abcdef01234567")))?.method)
        assertEquals(DatIndex.Method.CRC, idx.match(listOf(RomHasher.Digest("DEADBEEF", "")))?.method)
        assertEquals("Super Test Bros. (Europe)", idx.match(listOf(RomHasher.Digest("DEADBEEF", "")))?.entry?.name)
        assertEquals(DatIndex.Method.SERIAL, idx.match(serial = "slps_000.01")?.method)
        assertEquals(DatIndex.Method.NAME, idx.match(fileName = "Super_Test_Bros._(Europe).nes")?.method)
        // another region of the same title: the one sharing the file's tags wins, else the usual region order
        val sim = idx.match(fileName = "Super Test Bros. (USA).nes")
        assertEquals(DatIndex.Method.SIMILAR_NAME, sim?.method); assertEquals("Super Test Bros. (USA) (Rev 1)", sim?.entry?.name)
        assertNull(idx.match(fileName = "Nothing Like It.nes"))
        assertEquals(listOf("Super Test Bros. (Europe)"), idx.siblings("Super Test Bros. (USA) (Rev 1)").map { it.name })
    }

    @Test fun titlesAreCleanedTheWayTheAppleAppDoes() {
        assertEquals("The Legend of Testing", TitleCleaner.displayTitle("Legend of Testing, The (Japan) (1994-05-01)"))
        assertEquals("Tetris", TitleCleaner.displayTitle("Tetris (World) (Rev 1)"))
        assertEquals("Sonic: Spinball", TitleCleaner.displayTitle("Sonic - Spinball (USA)"))
        assertEquals("sonic the hedgehog (usa, europe)", TitleKey.exact("Sonic_The_Hedgehog_(USA,_Europe) [!]"))
        assertEquals("SLUS00664", TitleKey.serial("SLUS_006.64"))
    }

    @Test fun searchFindsByWordsAndPrefersTheRegionTyped() {
        val idx = DatIndex(DatParser.parse(dat))
        assertEquals("Super Test Bros. (USA) (Rev 1)", GameSearch.rank("test bros", idx, "nes").first().entry.name)
        assertEquals("Super Test Bros. (Europe)", GameSearch.rank("super test bros europe", idx, "nes").first().entry.name)
        assertEquals("Legend of Testing, The (Japan) (1994-05-01)", GameSearch.rank("the legend of testing", idx, "psx").first().entry.name)
        assertTrue(GameSearch.rank("zelda", idx, "nes").isEmpty())
    }

    @Test fun headersAndByteOrderAreNormalisedBeforeHashing() {
        val body = ByteArray(2048) { (it * 7).toByte() }
        val nes = byteArrayOf(0x4E, 0x45, 0x53, 0x1A) + ByteArray(12) + body
        val d = RomHasher.digests("nes", nes)
        assertEquals(2, d.size)
        assertEquals(RomHasher.digestOf(body), d[1])   // the iNES header is skipped
        // an interleaved .smd dump hashes as the plain Mega Drive image
        val plain = ByteArray(RomHasher.SMD_BLOCK) { (it % 251).toByte() }
        val half = plain.size / 2; val inter = ByteArray(plain.size)
        for (i in 0 until half) { inter[i] = plain[2 * i + 1]; inter[half + i] = plain[2 * i] }
        val smd = ByteArray(512).also { it[8] = 0xAA.toByte(); it[9] = 0xBB.toByte() } + inter
        assertEquals(RomHasher.digestOf(plain), RomHasher.digests("genesis", smd).last())
        // a byte-swapped (.v64) N64 dump hashes as the big-endian .z64 image
        val z64 = byteArrayOf(0x80.toByte(), 0x37, 0x12, 0x40) + ByteArray(60) { it.toByte() }
        val v64 = z64.copyOf().also { var i = 0; while (i < it.size) { val t = it[i]; it[i] = it[i + 1]; it[i + 1] = t; i += 2 } }
        assertEquals(RomHasher.digestOf(z64), RomHasher.digests("n64", v64).last())
    }

    @Test fun playStationSerialComesFromSystemCnf() {
        assertEquals("SLUS00664", DiscSerial.parseBoot("BOOT = cdrom:\\SLUS_006.64;1\r\nTCB = 4\r\n"))
        assertEquals("SLES12345", DiscSerial.parseBoot("BOOT2 = cdrom0:\\SLES_123.45;1"))
        assertNull(DiscSerial.parseBoot("NOTHING = 1"))
        // a minimal cooked ISO 9660 image: volume descriptor, root directory with SYSTEM.CNF
        val img = ByteArray(2048 * 24)
        fun put(sector: Int, off: Int, b: ByteArray) = b.copyInto(img, sector * 2048 + off)
        put(16, 0, byteArrayOf(1) + "CD001".toByteArray())
        val root = 20
        fun le32(v: Int) = byteArrayOf(v.toByte(), (v shr 8).toByte(), (v shr 16).toByte(), (v shr 24).toByte())
        put(16, 156 + 2, le32(root)); put(16, 156 + 10, le32(2048))
        val cnf = "BOOT = cdrom:\\SLUS_006.64;1\n".toByteArray(); val name = "SYSTEM.CNF;1".toByteArray()
        val rec = ByteArray(33 + name.size).also { it[0] = (33 + name.size).toByte(); it[32] = name.size.toByte() }
        le32(21).copyInto(rec, 2); le32(cnf.size).copyInto(rec, 10); name.copyInto(rec, 33)
        put(root, 0, rec); put(21, 0, cnf)
        assertEquals("SLUS00664", DiscSerial.playStationSerial { off, n -> if (off + n > img.size) null else img.copyOfRange(off.toInt(), off.toInt() + n) })
    }

    private val nes = SystemInfo("nes", "Nintendo Entertainment System", "NES", 0xFF000000, listOf("nes"), "fceumm", "shipping", hashDatabase = "Nintendo - Nintendo Entertainment System")
    private fun tmp() = File.createTempFile("gamedb", "").also { it.delete(); it.mkdirs() }

    @Test fun theListIsDownloadedOnceThenReadFromTheCacheOffline() {
        val asked = ArrayList<String>()
        val db = GameDatabase(tmp(), { u -> asked += u; if ("/no-intro/" in u) dat.toByteArray() to 200 else ByteArray(0) to 404 }, "http://mock")
        assertEquals(GameDatabase.Failure.NotDownloaded, (db.index(nes, false).exceptionOrNull() as GameDatabase.FailureException).failure)
        assertTrue(asked.isEmpty())   // an offline-safe lookup never touches the network
        assertEquals(3, db.index(nes, true).getOrThrow().count)
        assertEquals("http://mock/metadat/no-intro/Nintendo%20-%20Nintendo%20Entertainment%20System.dat", asked.single())
        // a second instance over the same folder reads the cached DAT with no network at all
        val dir = tmp(); val first = GameDatabase(dir, { dat.toByteArray() to 200 }, "http://mock"); first.index(nes, true)
        val cached = GameDatabase(dir, { throw IOException("no route") }, "http://mock")
        assertTrue(cached.hasList(nes))
        val hit = cached.lookup(GameDatabase.Query(crcs = listOf("1A2B3C4D")), nes, download = false)
        assertEquals("Super Test Bros. (USA) (Rev 1)", (hit as GameDatabase.Lookup.Found).match.entry.name)
    }

    @Test fun aFailureIsNamedAndNotRetriedWithinAMinute() {
        var t = 0L; var calls = 0
        val db = GameDatabase(tmp(), { calls++; throw IOException("no route") }, "http://mock", now = { t })
        val r = db.lookup(GameDatabase.Query(), nes, true)
        assertTrue((r as GameDatabase.Lookup.Unavailable).why is GameDatabase.Failure.Offline)
        db.lookup(GameDatabase.Query(), nes, true); assertEquals(1, calls)
        t = 61_000; db.lookup(GameDatabase.Query(), nes, true); assertEquals(2, calls)
        // a list the server does not publish, and a system with no database at all
        val gone = GameDatabase(tmp(), { ByteArray(0) to 404 }, "http://mock")
        assertTrue(((gone.lookup(GameDatabase.Query(), nes, true)) as GameDatabase.Lookup.Unavailable).why is GameDatabase.Failure.NotPublished)
        val flash = nes.copy(id = "flash", hashDatabase = "Flash movies (no database)")
        assertEquals(GameDatabase.Failure.NoDatabase, (gone.lookup(GameDatabase.Query(), flash, true) as GameDatabase.Lookup.Unavailable).why)
    }

    @Test fun anIdentityNeverReplacesATitleThePlayerTypedUnlessPinned() {
        val e = DatParser.parse(dat)[0]
        val plain = Game("g", "super test", "nes", "x.nes", "", 0)
        val auto = Identifier.apply(e, plain, pin = false, keepManualTitle = true)
        assertEquals("Super Test Bros.", auto.title); assertEquals("Super Test Bros. (USA) (Rev 1)", auto.databaseTitle); assertEquals("USA", auto.region); assertTrue(auto.identified); assertFalse(auto.identityPinned)
        val typed = plain.copy(title = "My Title", titleCustom = true)
        assertEquals("My Title", Identifier.apply(e, typed, pin = false, keepManualTitle = true).title)
        val picked = Identifier.apply(e, typed, pin = true)
        assertEquals("Super Test Bros.", picked.title); assertTrue(picked.identityPinned); assertFalse(picked.titleCustom)
        val notListed = Identifier.markNotListed(picked)
        assertFalse(notListed.identified); assertEquals("", notListed.databaseTitle); assertTrue(notListed.identityPinned)
        assertFalse(Identifier.releasePin(notListed).identityPinned)
    }
}
