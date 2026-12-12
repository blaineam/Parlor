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
import androidx.compose.ui.res.stringResource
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
        Pill(stringResource(R.string.join_back), Palette.panel, Modifier.testTag("back")) { onBack() }
        Spacer(Modifier.height(16.dp))
        Text(stringResource(R.string.controllers), color = Palette.cream, fontSize = 26.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(12.dp))
        Section(stringResource(R.string.ctl_touch)) {
            SettingRow(stringResource(R.string.ctl_haptics), Modifier.testTag("haptics-row")) { Switch(haptics, onHaptics) }
            SettingRow(stringResource(R.string.ctl_hide)) { Switch(hide, onHide) }
            SettingRow(stringResource(R.string.ctl_phone_rumble)) { Switch(phoneRumble, { phoneRumble = it; pads.phoneRumble = it }) }
            if (phoneRumble) Labeled(stringResource(R.string.ctl_phone_strength), phoneStrength) { phoneStrength = it; pads.phoneStrength = it }
        }
        if (list.isEmpty()) Text(stringResource(R.string.ctl_none), color = Palette.dim, fontSize = 14.sp, modifier = Modifier.padding(vertical = 14.dp))
        list.forEachIndexed { i, d ->
            val fam = Controllers.family(d)
            var cfg by remember(d.id, tick) { mutableStateOf(pads.config(d)) }
            Section(stringResource(R.string.ctl_player, i + 1, d.name)) {
                Text(stringResource(R.string.ctl_layout, if (fam == PadFamily.GENERIC) stringResource(R.string.pad_generic) else fam.label) + batteryText(d), color = Palette.dim, fontSize = 12.sp)
                Labeled(stringResource(R.string.ctl_dead), cfg.deadZone / 0.5f) { cfg = cfg.copy(deadZone = it * 0.5f); pads.save(d, cfg) }
                Labeled(stringResource(R.string.ctl_trigger), (cfg.triggerPoint - 0.1f) / 0.8f) { cfg = cfg.copy(triggerPoint = 0.1f + it * 0.8f); pads.save(d, cfg) }
                SettingRow(stringResource(R.string.ctl_rumble)) { Switch(cfg.rumble, { cfg = cfg.copy(rumble = it); pads.save(d, cfg) }) }
                if (cfg.rumble) Labeled(stringResource(R.string.ctl_strength), cfg.strength) { cfg = cfg.copy(strength = it); pads.save(d, cfg) }
                Text(stringResource(R.string.ctl_buttons_help), color = Palette.dim, fontSize = 12.sp, modifier = Modifier.padding(top = 8.dp))
                for (bit in ButtonNames.remappable) {
                    val key = pads.keyFor(d, bit)
                    val active = waiting == bit
                    Row(Modifier.fillMaxWidth().padding(vertical = 2.dp).clip(RoundedCornerShape(10.dp)).background(if (active) Palette.violet.copy(alpha = 0.5f) else Palette.panel)
                        .padding(horizontal = 12.dp, vertical = 8.dp).testTag("map-$bit"), verticalAlignment = Alignment.CenterVertically) {
                        Text(buttonLabel(fam, bit), color = Palette.cream, fontSize = 14.sp, modifier = Modifier.weight(1f))
                        Pill(if (active) stringResource(R.string.ctl_press) else key?.let { KeyEvent.keyCodeToString(it).removePrefix("KEYCODE_") } ?: stringResource(R.string.ctl_notset), Palette.ink) {
                            waiting = bit; pads.remapTarget = bit
                        }
                    }
                }
                Pill(stringResource(R.string.ctl_reset), Palette.panel, Modifier.padding(top = 8.dp)) { pads.resetBindings(d); waiting = 0; pads.remapTarget = 0; tick++ }
            }
        }
    }
}

@Composable
private fun batteryText(d: InputDevice): String {
    if (Build.VERSION.SDK_INT < 31) return ""
    val b = d.batteryState
    return if (b.isPresent && !b.capacity.isNaN()) ", " + stringResource(R.string.ctl_battery, (b.capacity * 100).toInt()) else ""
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

/** A button's name for the remap list: brand print marks (A, Cross, LB, ZL, Options) as printed; the words around them in the app's language. */
@Composable
private fun buttonLabel(fam: PadFamily, bit: Int): String = when (val n = ButtonNames.of(fam, bit)) {
    "D-pad up" -> stringResource(R.string.pad_up); "D-pad down" -> stringResource(R.string.pad_down)
    "D-pad left" -> stringResource(R.string.pad_left); "D-pad right" -> stringResource(R.string.pad_right)
    "Left stick click" -> stringResource(R.string.pad_l3); "Right stick click" -> stringResource(R.string.pad_r3)
    "Button" -> stringResource(R.string.pad_button)
    else -> n
}
