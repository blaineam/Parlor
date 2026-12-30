// SPDX-License-Identifier: AGPL-3.0-or-later
package com.blainemiller.parlor.licence

import com.blainemiller.parlor.club.ClubFeature
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer
import org.json.JSONArray
import org.json.JSONObject
import java.security.SecureRandom
import java.util.Base64
import kotlin.test.*

/** The entitlement state machine against tokens signed with a throwaway key; no network, no Play. */
class ClubLicenceTest {
    private val enc = Base64.getUrlEncoder().withoutPadding()
    private val keyA = Ed25519PrivateKeyParameters(SecureRandom())
    private val keyB = Ed25519PrivateKeyParameters(SecureRandom())
    private val pubA = keyA.generatePublicKey().encoded
    private val day = 86_400L
    private val t0 = 1_800_000_000L

    private fun sign(key: Ed25519PrivateKeyParameters, prefix: String, body: ByteArray): String {
        val head = "$prefix.${enc.encodeToString(body)}"
        val s = Ed25519Signer(); s.init(true, key); s.update(head.toByteArray(), 0, head.length)
        return head + "." + enc.encodeToString(s.generateSignature())
    }

    private fun token(exp: Long, id: String = "lic_1", app: String = ClubConfig.APP_ID, features: List<String> = listOf(ClubConfig.FEATURE), key: Ed25519PrivateKeyParameters = keyA): String =
        sign(key, ClubConfig.PREFIX, JSONObject().put("v", 1).put("id", id).put("p", app).put("a", "acct_1").put("iat", t0).put("exp", exp).put("h", "j***@example.com")
            .put("f", JSONArray(features)).toString().toByteArray())

    private fun revocation(iat: Long, vararg ids: String, key: Ed25519PrivateKeyParameters = keyA): String =
        sign(key, "NCLR1", JSONObject().put("iat", iat).put("ids", JSONArray(ids.toList())).toString().toByteArray())

    private class MemStore : LicenceStore {
        val m = HashMap<String, String>()
        override fun get(key: String) = m[key]
        override fun put(key: String, value: String?) { if (value == null) m.remove(key) else m[key] = value }
    }

    private class FakeApi(var fresh: String? = null, var notEntitled: Boolean = false, var revoked: String? = null, var calls: Int = 0) : LicenceApi {
        override fun refresh(licence: String): String? { calls++; if (notEntitled) throw NotEntitledException(); return fresh }
        override fun revocations(): String? = revoked
    }

    private var now = t0
    private fun club(store: LicenceStore = MemStore(), api: LicenceApi? = FakeApi(), keys: List<ByteArray> = listOf(pubA)) =
        ClubLicence(store, LicenceVerifier(keys, ClubConfig.PREFIX, ClubConfig.APP_ID, ClubConfig.GRACE_SECONDS), keys, api) { now }

    @Test fun nothingStoredMeansNoMembershipAndNoFeature() {
        val c = club()
        assertEquals(ClubStatus.None, c.status())
        for (f in ClubFeature.entries) assertFalse(c.isMember(f))
    }

    @Test fun validLicenceUnlocksEveryFeature() {
        val c = club()
        val st = c.enter(token(t0 + 14 * day))
        assertEquals(ClubStatus.Member(t0 + 14 * day, false), st)
        for (f in ClubFeature.entries) assertTrue(c.isMember(f))
    }

    @Test fun lifetimeLicenceWithNoEndDateNeverExpires() {
        val c = club(); c.enter(token(0))
        now = t0 + 3650 * day
        assertEquals(ClubStatus.Member(0, false), c.status())
    }

    /** The licensing service mints no end date for a lifetime purchase; this is its own test vector (vectors/vectors.json, test-only key). */
    @Test fun theServicesOwnNeverExpiringVectorStaysActive() {
        val key = ClubLicence.decodeKeys(listOf("Vm9CkHIWteNDzwhIZj_z6BUEJYKYklywPBhOTdOQiPU"))
        val token = "SFL1.eyJ2IjoxLCJpZCI6ImxpY18wMDAxIiwicCI6InNob3V0ZmV0dGktYW5kcm9pZCIsImYiOlsibWVtYmVyIl0sImEiOiJhY2N0X3Rlc3RfMDAwMSIsImlhdCI6MTgwMDAwMDAwMCwiZXhwIjowLCJoIjoiaioqKkBleGFtcGxlLmNvbSJ9.B86DbYfjePZnKCBIPnfN44rUNWgUcECSsZT2aZ0SxIshQJeSdVDXT7XDCDfKmItO60XRn7zjFKGF4TK7BtjeBQ"
        val v = LicenceVerifier(key, "SFL1", "shoutfetti-android", ClubConfig.GRACE_SECONDS)
        for (years in listOf(0L, 1L, 30L)) assertIs<LicenceStatus.Active>(v.verify(token, t0 + years * 365 * day))
    }

    /** An older dated key of a lifetime buyer is replaced by the never-ending one on the next refresh. */
    @Test fun refreshTurnsADatedLifetimeKeyIntoOneThatNeverEnds() {
        val c = club(api = FakeApi(fresh = token(0, id = "lic_2")))
        c.enter(token(t0 + 14 * day)); now = t0 + 20 * day
        assertEquals(RefreshResult.Updated, c.refresh())
        now = t0 + 9000 * day
        assertEquals(ClubStatus.Member(0, false), c.status())
    }

    @Test fun expiredLicenceIsRefusedOnEntry() {
        now = t0 + 365 * day
        val c = club()
        assertEquals(ClubStatus.Ended, c.enter(token(t0 + day)))
        assertEquals(ClubStatus.None, c.status()) // not stored
    }

    @Test fun tamperedTokenIsRejected() {
        val c = club()
        val good = token(t0 + 14 * day)
        val parts = good.split('.')
        val forged = JSONObject(String(Base64.getUrlDecoder().decode(parts[1]))).put("exp", 0).toString()
        val tampered = parts[0] + "." + enc.encodeToString(forged.toByteArray()) + "." + parts[2]
        assertEquals(ClubStatus.Rejected(Reason.SIGNATURE), c.enter(tampered))
        assertFalse(c.isMember(ClubFeature.CHEATS))
        assertEquals(ClubStatus.Rejected(Reason.MALFORMED), c.enter("garbage"))
    }

    @Test fun tokenFromAnotherKeyIsRejected() {
        assertEquals(ClubStatus.Rejected(Reason.SIGNATURE), club().enter(token(t0 + day, key = keyB)))
    }

    @Test fun tokenForAnotherAppIsRejected() {
        assertEquals(ClubStatus.Rejected(Reason.PRODUCT), club().enter(token(t0 + day, app = "someone-else")))
    }

    @Test fun licenceWithoutTheNeonClubFeatureIsNotMembership() {
        val c = club()
        assertEquals(ClubStatus.None, c.enter(token(t0 + day, features = listOf("other"))))
        assertFalse(c.isMember(ClubFeature.CAPTURE))
    }

    @Test fun lapseGoesActiveThenGraceThenEnded() {
        val c = club(); val exp = t0 + 14 * day
        c.enter(token(exp))
        now = exp + 2 * day
        assertEquals(ClubStatus.Member(exp, true), c.status())     // grace: still on, nudge to refresh
        assertTrue(c.isMember(ClubFeature.CAPTURE))
        now = exp + ClubConfig.GRACE_SECONDS + day
        assertEquals(ClubStatus.Ended, c.status())
        assertFalse(c.isMember(ClubFeature.CAPTURE))
    }

    @Test fun clockAheadOfTheSignerByMinutesIsTolerated() {
        val c = club(); c.enter(token(t0 + 1000))
        now = t0 + 1000 + ClubConfig.SKEW_SECONDS - 1
        assertEquals(ClubStatus.Member(t0 + 1000, false), c.status())
    }

    @Test fun turningTheClockBackDoesNotReviveAnEndedLicence() {
        val store = MemStore(); val c = club(store)
        val exp = t0 + day
        c.enter(token(exp))
        now = exp + ClubConfig.GRACE_SECONDS + 10 * day
        assertEquals(ClubStatus.Ended, c.status())
        now = t0                                   // clock set back
        assertEquals(ClubStatus.Ended, c.status())
        assertEquals(ClubStatus.Ended, club(store).status()) // survives a restart
    }

    @Test fun offlineLaunchUsesTheStoredLicenceWithNoNetwork() {
        val store = MemStore(); club(store).enter(token(t0 + 14 * day))
        val api = FakeApi()
        now = t0 + 5 * day
        val reopened = club(store, api)
        assertTrue(reopened.isMember(ClubFeature.CUSTOMIZATION))
        assertEquals(0, api.calls)                 // status never touches the network
    }

    @Test fun refreshSwapsInTheNewLicenceAndExtendsMembership() {
        val api = FakeApi(); val c = club(api = api)
        c.enter(token(t0 + 14 * day))
        now = t0 + 13 * day
        api.fresh = token(t0 + 27 * day, id = "lic_2")
        assertEquals(RefreshResult.Updated, c.refresh())
        assertEquals(ClubStatus.Member(t0 + 27 * day, false), c.status())
    }

    @Test fun refreshOfflineKeepsTheOldLicence() {
        val api = FakeApi(fresh = null); val c = club(api = api)
        c.enter(token(t0 + 14 * day))
        assertEquals(RefreshResult.Offline, c.refresh())
        assertTrue(c.status().isMember)
    }

    @Test fun refreshRefusedByTheServerLeavesTheLicenceToRunOut() {
        val api = FakeApi(notEntitled = true); val c = club(api = api)
        c.enter(token(t0 + 14 * day))
        assertEquals(RefreshResult.NotEntitled, c.refresh())
        assertTrue(c.status().isMember)            // still honoured until its own end
        now = t0 + 14 * day + ClubConfig.GRACE_SECONDS + day
        assertFalse(c.status().isMember)
    }

    @Test fun aRefreshThatReturnsAForgedLicenceIsIgnored() {
        val api = FakeApi(); val c = club(api = api)
        c.enter(token(t0 + 14 * day))
        api.fresh = token(0, key = keyB)
        assertEquals(RefreshResult.Offline, c.refresh())
        assertEquals(ClubStatus.Member(t0 + 14 * day, false), c.status())
    }

    @Test fun noLicenceNothingToRefresh() { assertEquals(RefreshResult.NoLicence, club().refresh()) }

    @Test fun refundedLicenceArrivesOnTheSignedRevocationList() {
        val api = FakeApi(); val c = club(api = api)
        c.enter(token(t0 + 14 * day, id = "lic_9"))
        api.fresh = token(t0 + 28 * day, id = "lic_10")
        api.revoked = revocation(t0 + 1, "lic_9")
        c.refresh()
        assertTrue(c.status().isMember)            // the new licence is not revoked
        assertEquals(ClubStatus.Revoked, club(MemStore().also { it.put("licence", token(t0 + day, id = "lic_9")); it.put("revocations", revocation(t0 + 1, "lic_9")) }).status())
    }

    @Test fun forgedAndStaleRevocationListsAreIgnored() {
        val api = FakeApi(); val c = club(api = api)
        c.enter(token(t0 + 14 * day, id = "lic_9"))
        api.fresh = token(t0 + 14 * day, id = "lic_9"); api.revoked = revocation(t0 + 5, "lic_9", key = keyB)
        c.refresh()
        assertTrue(c.status().isMember)
    }

    @Test fun removeForgetsTheLicence() {
        val c = club(); c.enter(token(t0 + day)); c.remove()
        assertEquals(ClubStatus.None, c.status())
    }

    @Test fun whitespaceAroundAPastedKeyIsIgnored() {
        assertTrue(club().enter("  \n" + token(t0 + day) + "\n ").isMember)
    }
}
