// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.romm

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * The owner's RomM server: address and user name in app-private preferences, the password sealed with an AES-256-GCM key that lives in
 * the Android Keystore (hardware-backed where the device has it) and never leaves it. Nothing here is synced or backed up
 * (`allowBackup` is off), logged, or sent anywhere except as the sign-in to the server the owner typed.
 */
class RommVault(ctx: Context) {
    private val prefs = ctx.getSharedPreferences("romm", Context.MODE_PRIVATE)

    val address: String get() = prefs.getString("address", "") ?: ""
    val username: String get() = prefs.getString("user", "") ?: ""
    val configured: Boolean get() = address.isNotEmpty() && username.isNotEmpty() && password() != null

    fun save(address: String, user: String, password: String) {
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        val sealed = c.iv + c.doFinal(password.toByteArray())
        prefs.edit().putString("address", address).putString("user", user).putString("pw", Base64.encodeToString(sealed, Base64.NO_WRAP)).apply()
    }

    fun password(): String? {
        val raw = prefs.getString("pw", null)?.let { Base64.decode(it, Base64.NO_WRAP) } ?: return null
        if (raw.size <= IV) return null
        return try {
            val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, raw, 0, IV)) }
            String(c.doFinal(raw, IV, raw.size - IV))
        } catch (e: Exception) { null }   // key lost (restore on a new device): the person signs in again
    }

    fun clear() { prefs.edit().clear().apply() }

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val g = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        g.init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
        return g.generateKey()
    }

    companion object { private const val ALIAS = "parlor.romm.password"; private const val IV = 12 }
}
