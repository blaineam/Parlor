// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor

import android.os.Build
import android.view.InputDevice
import android.view.KeyEvent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.blainemiller.parlor.library.Palette
import com.blainemiller.parlor.library.Pill

/**
 * Controllers (docs/UX.md "Controllers"): the pads that are connected, their buttons named the way each prints them, remap by pressing
 * the button you want, dead zone and trigger press point per pad model, rumble (the pad's motors, or the phone when playing by touch)
 * and whether the touch controls step aside when a pad is there.
 */
@Composable
fun ControllersScreen(
    pads: Controllers, haptics: Boolean, onHaptics: (Boolean) -> Unit, hide: Boolean, onHide: (Boolean) -> Unit, onBack: () -> Unit,
) {
    var tick by remember { mutableIntStateOf(0) }
    var waiting by remember { mutableStateOf(0) }       // RetroPad bit being learned
    var phoneRumble by remember { mutableStateOf(pads.phoneRumble) }
    var phoneStrength by remember { mutableFloatStateOf(pads.phoneStrength) }
    DisposableEffect(pads) {
        pads.onRemapped = { _, _, _ -> waiting = 0; tick++ }
        onDispose { pads.onRemapped = null; pads.remapTarget = 0 }
    }
    val list = remember(tick) { pads.pads() }
    Column(Modifier.fillMaxSize().background(Palette.ink).windowInsetsPadding(WindowInsets.safeDrawing).verticalScroll(rememberScrollState()).padding(20.dp)) {
        Pill("Back", Palette.panel, Modifier.testTag("back")) { onBack() }
        Spacer(Modifier.height(16.dp))
        Text("Controllers", color = Palette.cream, fontSize = 26.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(12.dp))
        Section("Touch controls") {
            SettingRow("Tick when a control is pressed", Modifier.testTag("haptics-row")) { Switch(haptics, onHaptics) }
            SettingRow("Hide touch controls a controller replaces") { Switch(hide, onHide) }
            SettingRow("Games that rumble buzz the phone when playing by touch") { Switch(phoneRumble, { phoneRumble = it; pads.phoneRumble = it }) }
            if (phoneRumble) Labeled("Phone rumble strength", phoneStrength) { phoneStrength = it; pads.phoneStrength = it }
        }
        if (list.isEmpty()) Text("No controller connected. Connect a Bluetooth or USB pad; it takes the next free player seat.", color = Palette.dim, fontSize = 14.sp, modifier = Modifier.padding(vertical = 14.dp))
        list.forEachIndexed { i, d ->
            val fam = Controllers.family(d)
            var cfg by remember(d.id, tick) { mutableStateOf(pads.config(d)) }
            Section("Player ${i + 1}: ${d.name}") {
                Text("${fam.label} layout${batteryText(d)}", color = Palette.dim, fontSize = 12.sp)
                Labeled("Stick dead zone", cfg.deadZone / 0.5f) { cfg = cfg.copy(deadZone = it * 0.5f); pads.save(d, cfg) }
                Labeled("Trigger press point", (cfg.triggerPoint - 0.1f) / 0.8f) { cfg = cfg.copy(triggerPoint = 0.1f + it * 0.8f); pads.save(d, cfg) }
                SettingRow("Rumble") { Switch(cfg.rumble, { cfg = cfg.copy(rumble = it); pads.save(d, cfg) }) }
                if (cfg.rumble) Labeled("Rumble strength", cfg.strength) { cfg = cfg.copy(strength = it); pads.save(d, cfg) }
                Text("Buttons: tap one, then press the button you want for it.", color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 8.dp))
                for (bit in ButtonNames.remappable) {
                    val key = pads.keyFor(d, bit)
                    val active = waiting == bit
                    Row(Modifier.fillMaxWidth().padding(vertical = 2.dp).clip(RoundedCornerShape(10.dp)).background(if (active) Palette.violet.copy(alpha = 0.5f) else Palette.panel)
                        .padding(horizontal = 12.dp, vertical = 8.dp).testTag("map-$bit"), verticalAlignment = Alignment.CenterVertically) {
                        Text(ButtonNames.of(fam, bit), color = Palette.cream, fontSize = 14.sp, modifier = Modifier.weight(1f))
                        Pill(if (active) "Press a button" else key?.let { KeyEvent.keyCodeToString(it).removePrefix("KEYCODE_") } ?: "Not set", Palette.ink) {
                            waiting = bit; pads.remapTarget = bit
                        }
                    }
                }
                Pill("Reset buttons", Palette.panel, Modifier.padding(top = 8.dp)) { pads.resetBindings(d); waiting = 0; pads.remapTarget = 0; tick++ }
            }
        }
    }
}

private fun batteryText(d: InputDevice): String {
    if (Build.VERSION.SDK_INT < 31) return ""
    val b = d.batteryState
    return if (b.isPresent && !b.capacity.isNaN()) ", battery ${(b.capacity * 100).toInt()}%" else ""
}

@Composable
private fun Section(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().padding(bottom = 14.dp).clip(RoundedCornerShape(14.dp)).background(Palette.panel.copy(alpha = 0.6f)).padding(14.dp)) {
        Text(title, color = Palette.cream, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(bottom = 6.dp))
        content()
    }
}

@Composable
private fun SettingRow(label: String, modifier: Modifier = Modifier, control: @Composable () -> Unit) {
    Row(modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = Palette.cream, fontSize = 14.sp, modifier = Modifier.weight(1f).padding(end = 12.dp)); control()
    }
}

@Composable
private fun Labeled(label: String, value: Float, onChange: (Float) -> Unit) {
    var v by remember(value) { mutableFloatStateOf(value.coerceIn(0f, 1f)) }
    Column(Modifier.fillMaxWidth()) {
        Text(label, color = Palette.dim, fontSize = 12.sp)
        Slider(v, { v = it; onChange(it) }, colors = SliderDefaults.colors(thumbColor = Palette.violet, activeTrackColor = Palette.violet))
    }
}
