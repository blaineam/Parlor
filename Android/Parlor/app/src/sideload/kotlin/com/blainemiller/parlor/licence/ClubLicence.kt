// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.licence

import com.blainemiller.parlor.club.ClubFeature

/** Where licences are issued and which keys vouch for them. Public values only; the signing key never leaves the Worker. */
object ClubConfig {
    const val PREFIX = "NCL1"
    /** The client app id the Worker puts in the licence (`p`). The Worker's catalog must list it under the neon-club product. */
    const val APP_ID = "parlor-android"
    /** The feature id the Neon Club licence carries. */
    const val FEATURE = "neon-club"
    const val BASE_URL = "https://licensed.wemiller.com"
    /** Pinned Ed25519 public keys (Licensing clients/endpoints.json, live), base64url. Never read from the server. */
    val PUBLIC_KEYS = listOf("z9RNhJ6Qevnl3Zp3mw3nLZ-NJtcx1kmNEAU_s5m2PAQ")
    /** Debug builds also trust the test environment, so a tester can use a test licence. */
    const val TEST_BASE_URL = "https://licensed-test.wemiller.com"
    const val TEST_PUBLIC_KEY = "TGxAhmjlQ5D795-w0d1RqMVeQQ-PywzZf3SWma90D-k"
    /** The page where a licence is bought (Stripe-managed checkout); the owner publishes it. */
    const val BUY_URL = "https://wemiller.com/apps/parlor/neon-club/"
    /** The part after # never leaves the browser; it only tells the page which edition the key is for (a licence names one app). */
    fun buyUrl(): String = "$BUY_URL#$APP_ID"
    /** Without a background refresh (there is none: refreshing is the owner's tap) a lapsed subscription keeps working this long past its expiry. */
    const val GRACE_SECONDS: Long = 30L * 24 * 3600
    /** A device clock this far ahead of the signer is still honoured at the edge of expiry. */
    const val SKEW_SECONDS: Long = 5L * 60
}

/** What the screen shows. */
sealed interface ClubStatus {
    data object None : ClubStatus
    /** `until` = epoch seconds the licence runs to; 0 = no end date. `grace` = past its end but still honoured. */
    data class Member(val until: Long, val grace: Boolean) : ClubStatus
    data object Ended : ClubStatus
    data object Revoked : ClubStatus
    data class Rejected(val reason: Reason) : ClubStatus

    val isMember: Boolean get() = this is Member
}

/** Persistence seam (SharedPreferences in the app, a map in tests). */
interface LicenceStore {
    fun get(key: String): String?
    fun put(key: String, value: String?)
}

sealed interface RefreshResult {
    data object Updated : RefreshResult
    data object Offline : RefreshResult
    /** The Worker says this licence no longer has an active membership behind it. */
    data object NotEntitled : RefreshResult
    data object NoLicence : RefreshResult
}

/** The only network the licence module does, and only when the owner taps Refresh. Sends the licence key and the app id, nothing else. */
interface LicenceApi {
    /** A fresh licence for the one given, or null when the server could not be reached. Throws [NotEntitledException] on 401/403/404. */
    fun refresh(licence: String): String?
    /** The signed revocation list text, or null. Sends nothing. */
    fun revocations(): String?
}

class NotEntitledException : Exception()

/**
 * Neon Club on the sideload build: verify offline, remember, refresh on request. Never gates anything by itself; features ask `ClubAccess`.
 * Time only moves forward here: the highest clock reading ever seen is kept, so turning the clock back does not revive an ended licence.
 */
class ClubLicence(
    private val store: LicenceStore,
    private val verifier: LicenceVerifier,
    private val publicKeys: List<ByteArray>,
    private val api: LicenceApi?,
    private val clock: () -> Long,
) {
    private val revocations = RevocationStore(publicKeys, ClubConfig.PREFIX)

    init { store.get(K_REVOKED)?.let { revocations.accept(it) } }

    private fun now(): Long {
        val seen = store.get(K_SEEN)?.toLongOrNull() ?: 0L
        val n = maxOf(clock(), seen)
        if (n > seen) store.put(K_SEEN, n.toString())
        return n
    }

    private fun evaluate(token: String): LicenceStatus =
        verifier.verify(token, now() - ClubConfig.SKEW_SECONDS, null, revocations.list.ids)

    private fun toStatus(s: LicenceStatus): ClubStatus = when (s) {
        is LicenceStatus.Active -> if (ClubConfig.FEATURE in s.claims.features) ClubStatus.Member(s.claims.expires, false) else ClubStatus.None
        is LicenceStatus.Grace -> if (ClubConfig.FEATURE in s.claims.features) ClubStatus.Member(s.claims.expires, true) else ClubStatus.None
        is LicenceStatus.Invalid -> when (s.reason) {
            Reason.EXPIRED -> ClubStatus.Ended
            Reason.REVOKED -> ClubStatus.Revoked
            else -> ClubStatus.Rejected(s.reason)
        }
    }

    /** The current standing of the stored licence, from the stored licence alone (no network). */
    fun status(): ClubStatus {
        val token = store.get(K_LICENCE) ?: return ClubStatus.None
        return toStatus(evaluate(token))
    }

    fun isMember(@Suppress("UNUSED_PARAMETER") feature: ClubFeature): Boolean = status().isMember

    /** Checks a pasted key and keeps it only if it unlocks. Returns what the key is worth. */
    fun enter(text: String): ClubStatus {
        val token = text.trim()
        val st = toStatus(evaluate(token))
        if (st.isMember) store.put(K_LICENCE, token)
        return st
    }

    fun remove() { store.put(K_LICENCE, null) }

    /** Owner-initiated. Blocking: call off the main thread. */
    fun refresh(): RefreshResult {
        val token = store.get(K_LICENCE) ?: return RefreshResult.NoLicence
        val api = api ?: return RefreshResult.Offline
        val fresh = try { api.refresh(token) } catch (_: NotEntitledException) { return RefreshResult.NotEntitled } ?: return RefreshResult.Offline
        runCatching { api.revocations() }.getOrNull()?.let { if (revocations.accept(it)) store.put(K_REVOKED, it.trim()) }
        // A returned licence is kept only if it verifies and unlocks; anything else leaves the old one alone.
        return if (toStatus(evaluate(fresh)).isMember) { store.put(K_LICENCE, fresh.trim()); RefreshResult.Updated } else RefreshResult.Offline
    }

    companion object {
        const val K_LICENCE = "licence"
        const val K_REVOKED = "revocations"
        const val K_SEEN = "seen"
        fun decodeKeys(keys: List<String>): List<ByteArray> = keys.map { java.util.Base64.getUrlDecoder().decode(it) }
    }
}
