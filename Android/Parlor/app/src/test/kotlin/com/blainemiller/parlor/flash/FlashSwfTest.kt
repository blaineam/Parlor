// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.flash

import java.io.File
import kotlin.test.*

class FlashSwfTest {
    private fun header(sig: String, version: Int = 9, length: Long = 1000) =
        sig.toByteArray(Charsets.ISO_8859_1) + byteArrayOf(version.toByte(), length.toByte(), (length shr 8).toByte(), (length shr 16).toByte(), (length shr 24).toByte())

    @Test fun acceptsThePlainZlibAndLzmaSignatures() {
        assertEquals(FlashSwf.Packing.None, FlashSwf.sniff(header("FWS"))?.packing)
        assertEquals(FlashSwf.Packing.Zlib, FlashSwf.sniff(header("CWS"))?.packing)
        assertEquals(FlashSwf.Packing.Lzma, FlashSwf.sniff(header("ZWS"))?.packing)
        assertEquals(9, FlashSwf.sniff(header("FWS"))?.version)
        assertEquals(70_000L, FlashSwf.sniff(header("FWS", length = 70_000))?.declaredLength)
    }

    @Test fun refusesWhatIsNotAMovie() {
        assertNull(FlashSwf.sniff("<html><body>".toByteArray()))
        assertNull(FlashSwf.sniff(ByteArray(0)))
        assertNull(FlashSwf.sniff(header("FWS").copyOf(7)))
        assertNull(FlashSwf.sniff(header("FWS", version = 0)))
        assertNull(FlashSwf.sniff(header("FWS", version = 51)))
        assertNull(FlashSwf.sniff(header("FWS", length = 11)))
        assertNull(FlashSwf.sniff(header("fws")))
        assertNull(FlashSwf.sniff(header("GWS")))
    }

    @Test fun lengthWithTheHighBitIsNotNegative() {
        assertEquals(0xFFFFFFFFL, FlashSwf.sniff(header("FWS", length = 0xFFFFFFFFL))?.declaredLength)
    }

    /** The repo's own test movie (Homebrew/flash, zlib packed, a 550 by 400 stage). */
    @Test fun readsTheStageOfTheTestMovie() {
        val f = File(System.getProperty("user.dir"), "../../../Homebrew/flash/burrowpop.swf")
        assertTrue(f.isFile, "missing ${f.canonicalPath}")
        val bytes = f.readBytes()
        assertEquals(FlashSwf.Packing.Zlib, FlashSwf.sniff(bytes)?.packing)
        assertEquals(550 to 400, FlashSwf.stageSize(bytes))
    }

    @Test fun lzmaMoviesReportNoSize() {
        assertNull(FlashSwf.stageSize(header("ZWS") + ByteArray(40)))
    }

    @Test fun rectRejectsNonsense() {
        assertNull(FlashSwf.rect(ByteArray(0)))
        assertNull(FlashSwf.rect(byteArrayOf(0)))          // zero bits
        assertNull(FlashSwf.rect(byteArrayOf(0x78, 0)))    // needs more bytes than given
    }
}
