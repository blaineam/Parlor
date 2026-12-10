// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel

/** The QR code for an invite link as a module grid (true = dark). The quiet zone is added by the drawing code. */
fun qrModules(text: String): Array<BooleanArray> {
    val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0, mapOf(EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M, EncodeHintType.MARGIN to 0))
    return Array(m.height) { y -> BooleanArray(m.width) { x -> m[x, y] } }
}

/** Dark modules on a light tile with a four-module quiet zone, drawn as vector squares so it stays sharp at any size. */
@Composable
fun QrCode(text: String, size: Dp, modifier: Modifier = Modifier) {
    val mods = remember(text) { qrModules(text) }
    Canvas(modifier.size(size)) {
        val n = mods.size + 8
        val cell = this.size.minDimension / n
        drawRect(Color.White, Offset.Zero, this.size)
        for (y in mods.indices) for (x in mods[y].indices) if (mods[y][x])
            drawRect(Color(0xFF0B0A1A), Offset((x + 4) * cell, (y + 4) * cell), Size(cell + 0.5f, cell + 0.5f))
    }
}
