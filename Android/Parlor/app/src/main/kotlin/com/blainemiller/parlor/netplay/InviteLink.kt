// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.netplay

import java.net.URI
import java.net.URLDecoder

/** What an invite link carries: the room code and, for a remote-seat invite, the secret that rides in the `#fragment`. */
data class Invite(val code: String, val secret: String = "", val seat: Boolean = false)

/**
 * Parses the links the other platforms hand out, with the same rules as the Apple app (`Lobby.code(fromInvite:)`,
 * `RemoteSeatPolicy.seatURL(fromAppLink:)`):
 *  - `https://tether-relay.wemiller.workers.dev/parlor/?c=CODE`            netplay room (path `/parlor/`)
 *  - `https://tether-relay.wemiller.workers.dev/seat/?c=CODE#s=SECRET`     remote seat (path `/seat/`)
 *  - `neonparlor://seat?c=CODE&s=SECRET`                                   the seat page's "Open in Parlor"
 *  - `neonparlor://join?c=CODE`                                            room code only
 * Codes are upper-cased and stripped to letters and digits and must be 4 to 8 characters; secrets are letters and digits, up to 32.
 * Nothing in a link can name another host: the relay is fixed.
 */
object InviteLink {
    const val RELAY_HOST = "tether-relay.wemiller.workers.dev"
    const val SCHEME = "neonparlor"

    fun normalize(code: String): String = code.uppercase().filter { it.isLetterOrDigit() }

    fun parse(link: String?): Invite? {
        val u = try { URI(link?.trim() ?: return null) } catch (_: Exception) { return null }
        val scheme = u.scheme?.lowercase() ?: return null
        val q = query(u.rawQuery)
        val frag = query(u.rawFragment)
        val code = normalize(q["c"] ?: return null)
        if (code.length !in 4..8) return null
        fun plain(s: String) = s.all { it.isAsciiLetterOrDigit() }
        val secret = (q["s"] ?: frag["s"] ?: "")
        if (secret.length > 32 || !plain(secret)) return null
        return when {
            scheme == "https" && u.host.equals(RELAY_HOST, true) -> {
                val path = u.path.trimEnd('/').lowercase()
                when (path) { "/parlor" -> Invite(code); "/seat" -> Invite(code, secret, seat = true); else -> null }
            }
            scheme == SCHEME -> when (u.host?.lowercase()) { "join" -> Invite(code); "seat" -> Invite(code, secret, seat = true); else -> null }
            else -> null
        }
    }

    /** The browser guest page for an invite: where a phone without the in-app lobby can still join. Always on the fixed relay. */
    fun guestPage(i: Invite): String =
        if (i.seat) "https://$RELAY_HOST/seat/?c=${i.code}" + (if (i.secret.isEmpty()) "" else "#s=${i.secret}")
        else "https://$RELAY_HOST/parlor/?c=${i.code}"

    private fun Char.isAsciiLetterOrDigit() = this in 'a'..'z' || this in 'A'..'Z' || this in '0'..'9'

    private fun query(s: String?): Map<String, String> =
        s.orEmpty().split('&').filter { it.contains('=') }.associate {
            val (k, v) = it.split('=', limit = 2); URLDecoder.decode(k, "UTF-8") to URLDecoder.decode(v, "UTF-8")
        }
}
