// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.licence

import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * The Worker, over HTTPS, only on an explicit Refresh. The request carries the licence key (as the bearer, as the API defines) and the app id.
 * No identifiers, no device information, no analytics. Nothing is sent at any other time.
 */
class LicenceHttp(private val baseUrl: String) : LicenceApi {
    override fun refresh(licence: String): String? {
        val c = open("/v1/licence/refresh")
        try {
            c.requestMethod = "POST"; c.doOutput = true
            c.setRequestProperty("Authorization", "Bearer $licence")
            c.setRequestProperty("Content-Type", "application/json")
            c.outputStream.use { it.write(JSONObject().put("app", ClubConfig.APP_ID).toString().toByteArray()) }
            return when (c.responseCode) {
                200 -> JSONObject(c.inputStream.bufferedReader().use { it.readText() }).optString("licence").ifEmpty { null }
                401, 403, 404 -> throw NotEntitledException()
                else -> null
            }
        } catch (e: NotEntitledException) { throw e } catch (_: Exception) { return null } finally { c.disconnect() }
    }

    override fun revocations(): String? {
        val c = open("/v1/revocations/neon-club")
        return try { if (c.responseCode == 200) c.inputStream.bufferedReader().use { it.readText() } else null } catch (_: Exception) { null } finally { c.disconnect() }
    }

    private fun open(path: String): HttpURLConnection {
        val c = URL(baseUrl + path).openConnection() as HttpURLConnection
        c.connectTimeout = 10_000; c.readTimeout = 15_000
        return c
    }
}
