// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.ra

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
 * The RetroAchievements sign-in token, sealed with an AES-256-GCM key that lives in the Android Keystore (hardware-backed where the
 * device has it) and never leaves it. Only the sealed bytes touch app storage. The password is never stored; the token is never logged.
 */
class RaVault(ctx: Context) {
    private val prefs = ctx.getSharedPreferences("ra-vault", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val g = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        g.init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
        return g.generateKey()
    }

    fun save(user: String, token: String) {
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        val sealed = c.iv + c.doFinal(token.toByteArray())
        prefs.edit().putString("tok.$user", Base64.encodeToString(sealed, Base64.NO_WRAP)).apply()
    }

    fun token(user: String): String? {
        val raw = prefs.getString("tok.$user", null)?.let { Base64.decode(it, Base64.NO_WRAP) } ?: return null
        if (raw.size <= IV) return null
        return try {
            val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, raw, 0, IV)) }
            String(c.doFinal(raw, IV, raw.size - IV))
        } catch (e: Exception) { null }   // key lost (restore on a new device): the person signs in again
    }

    fun delete(user: String) { prefs.edit().remove("tok.$user").apply() }

    companion object { private const val ALIAS = "parlor.ra.token"; private const val IV = 12 }
}
