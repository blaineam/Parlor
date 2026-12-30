// SPDX-License-Identifier: AGPL-3.0-or-later
//! Neon Club on Windows and Linux: reading a purchased membership without any store (the Microsoft Store bans game-system emulators, so
//! desktop is a direct download). A membership is a signed licence from the owner's licensing service; this file only *reads* one.
//!
//! The format is the service's v1 licence (`<PREFIX>.<base64url claims>.<base64url Ed25519 signature>`, see the service's
//! `docs/LICENCE-FORMAT.md`), checked **offline** against public keys compiled into the program. Nothing here touches the network and
//! nothing is sent anywhere: the one network call in the whole feature is the owner-initiated "Refresh licence" button (`club.rs`).
//!
//! Rules this module keeps (docs/NEON-CLUB.md, "Desktop licence"):
//! - This module only answers `is_member`. What a member gets, and what everyone gets, is `club_policy.rs` (the Apple app's list).
//! - A subscription licence is short (the service mints 14 days) and is refreshed from the app. After its expiry it keeps working for a
//!   7 day offline grace, then lapses. A licence with expiry 0 is a lifetime licence and never lapses.
//! - A lapse deletes nothing: the library, every save (slots past the third included) and every saved choice stay; the club features
//!   stop until the licence is refreshed.
//! - The saved copy is re-verified on every start. A cached "yes" is never trusted without its signature.
use ring::signature::{UnparsedPublicKey, ED25519};
use serde::{Deserialize, Serialize};

/// The licence prefix of the `neon-club` product (it is part of what is signed).
pub const PREFIX: &str = "NCL1";
/// The feature the service puts in a Neon Club licence (`f`).
pub const FEATURE: &str = "neon-club";
/// How long a licence keeps working after its expiry when it could not be refreshed (the service's default client grace).
pub const GRACE_SECS: i64 = 7 * 86_400;
/// Clock tolerance in seconds: a licence is not called lapsed within this many seconds of its expiry, and a clock that is merely this
/// far behind the last time seen is not called "rolled back".
pub const SKEW_SECS: i64 = 600;

/// One switch for the sale of the club. The club's limits hold in every build (`club_policy.rs`); while this is `false` the club is not
/// on sale: its features and its Settings row are not shown, nothing is loaded from disk and no licence is honoured, so a build can never
/// show an unfinished storefront or give a club feature away. The owner flips it in the release that ships the desktop club
/// (docs/NEON-CLUB.md, "What must exist before the switches go on"). A test refuses to let it be `true` with an unprovisioned key.
pub const RELEASE_OPEN: bool = false;

/// Debug builds only: `PARLOR_CLUB=open` shows the club as if it were on sale, `PARLOR_CLUB=member` also as a member would see it (screenshots,
/// trying the locks). A release build ignores it. Returns (on sale, member without a licence).
fn debug_switch(debug_build: bool, value: Option<&str>) -> (bool, bool) {
    match (debug_build, value) {
        (true, Some("open")) => (true, false),
        (true, Some("member")) => (true, true),
        _ => (false, false),
    }
}

fn debug_now() -> (bool, bool) {
    debug_switch(cfg!(debug_assertions), std::env::var("PARLOR_CLUB").ok().as_deref())
}

/// Whether this build sells the club.
pub fn on_sale() -> bool {
    RELEASE_OPEN || debug_now().0
}

fn debug_member() -> bool {
    debug_now().1
}

/// The page where a membership is bought: the same page the Android app opens. Nothing is sent to it; the part after `#` never leaves the
/// browser and only tells the page which edition the key is for (a licence names one app).
pub const BUY_URL: &str = "https://wemiller.com/apps/parlor/neon-club/";

pub fn buy_url() -> String {
    format!("{BUY_URL}#{}", app_id())
}

/// The app ids the licensing service knows this program by (the `p` claim of its licences and the `app` of a refresh).
/// The owner adds them to the `neon-club` product in the service's catalogue before the flag is switched on.
pub const APP_WINDOWS: &str = "parlor-windows";
pub const APP_LINUX: &str = "parlor-linux";

pub fn app_id() -> &'static str {
    if cfg!(windows) {
        APP_WINDOWS
    } else {
        APP_LINUX
    }
}

/// A licensing service environment: where to refresh, and the public keys its licences are signed with (raw 32 byte Ed25519,
/// base64url, the values in the service's `clients/endpoints.json`; list two while the service rotates its key).
pub struct Endpoint {
    pub base_url: &'static str,
    pub keys: &'static [&'static str],
    /// True while the owner has not confirmed this key and the app ids for Parlor (see `docs/NEON-CLUB.md`, "Owner steps").
    #[allow(dead_code)] // read by the release-flag guard test
    pub provisional: bool,
}

/// The live service. The key is the service's public live signing key as published in its `clients/endpoints.json` (2026-12-13) and
/// at `GET /v1/keys`; the owner re-checks it against `/v1/keys` before the release flag is switched on.
pub const LIVE: Endpoint = Endpoint { base_url: "https://licensed.wemiller.com", keys: &["z9RNhJ6Qevnl3Zp3mw3nLZ-NJtcx1kmNEAU_s5m2PAQ"], provisional: true };
/// The service's test environment (its own signing key, test Stripe). Reachable only in a debug build with `PARLOR_LICENSING_ENV=test`.
pub const TEST: Endpoint = Endpoint { base_url: "https://licensed-test.wemiller.com", keys: &["TGxAhmjlQ5D795-w0d1RqMVeQQ-PywzZf3SWma90D-k"], provisional: true };

pub fn endpoint() -> &'static Endpoint {
    if cfg!(debug_assertions) && std::env::var("PARLOR_LICENSING_ENV").as_deref() == Ok("test") {
        &TEST
    } else {
        &LIVE
    }
}

pub type Key = [u8; 32];

/// What a membership unlocks. The names are the Apple app's `ClubFeature` (`ClubPolicy.swift`, the canonical list). A membership is all
/// of them: there are no tiers.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum ClubFeature {
    Customization,
    Cheats,
    Capture,
    LongRewind,
    PictureControls,
    SaveSlots,
}

#[allow(dead_code)]
impl ClubFeature {
    pub const ALL: [ClubFeature; 6] = [ClubFeature::Customization, ClubFeature::Cheats, ClubFeature::Capture, ClubFeature::LongRewind, ClubFeature::PictureControls, ClubFeature::SaveSlots];
    /// The Apple app's raw value for the same feature.
    pub fn name(self) -> &'static str {
        match self {
            ClubFeature::Customization => "customization",
            ClubFeature::Cheats => "cheats",
            ClubFeature::Capture => "capture",
            ClubFeature::LongRewind => "longRewind",
            ClubFeature::PictureControls => "pictureControls",
            ClubFeature::SaveSlots => "saveSlots",
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Reason {
    /// Not a licence of this format (wrong prefix, bad base64url, wrong length, bad claims).
    Malformed,
    /// Not signed by a key this program trusts: a forged, altered or wrong-environment licence.
    Signature,
    /// A genuine licence, but for another app.
    Product,
    /// A genuine licence of this app that does not carry the Neon Club feature.
    Feature,
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Claims {
    pub id: String,
    pub product: String,
    pub features: Vec<String>,
    pub account: String,
    pub issued: i64,
    /// Expiry in epoch seconds; 0 = never (a lifetime licence).
    pub expires: i64,
    /// A masked holder hint such as `j***@example.com`, for display only.
    pub holder: String,
}

// ---- strict base64url (unpadded; the service rejects padding, `+`, `/` and non-canonical trailing bits) ----

const B64: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

pub fn b64u_encode(bytes: &[u8]) -> String {
    let mut o = String::with_capacity(bytes.len() * 4 / 3 + 3);
    for c in bytes.chunks(3) {
        let n = (c[0] as u32) << 16 | (*c.get(1).unwrap_or(&0) as u32) << 8 | *c.get(2).unwrap_or(&0) as u32;
        for i in 0..=c.len() {
            o.push(B64[(n >> (18 - 6 * i) & 63) as usize] as char);
        }
    }
    o
}

/// `None` unless `s` is exactly the canonical unpadded encoding of some bytes.
pub fn b64u_decode(s: &str) -> Option<Vec<u8>> {
    if s.is_empty() || s.len() % 4 == 1 || !s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_') {
        return None;
    }
    let val = |b: u8| B64.iter().position(|&x| x == b).unwrap_or(0) as u32;
    let mut out = Vec::with_capacity(s.len() * 3 / 4);
    for c in s.as_bytes().chunks(4) {
        let mut n = 0u32;
        for (i, &b) in c.iter().enumerate() {
            n |= val(b) << (18 - 6 * i);
        }
        for i in 0..c.len() - 1 {
            out.push((n >> (16 - 8 * i)) as u8);
        }
    }
    (b64u_encode(&out) == s).then_some(out)
}

pub fn decode_key(s: &str) -> Option<Key> {
    b64u_decode(s)?.try_into().ok()
}

pub fn decode_keys(keys: &[&str]) -> Vec<Key> {
    keys.iter().filter_map(|k| decode_key(k)).collect()
}

fn parse_claims(b64: &str) -> Option<Claims> {
    let raw = b64u_decode(b64)?;
    let v: serde_json::Value = serde_json::from_slice(&raw).ok()?;
    let o = v.as_object()?;
    if o.get("v")?.as_i64()? != 1 {
        return None;
    }
    let text = |k: &str| o.get(k).and_then(|x| x.as_str()).map(String::from);
    let num = |k: &str| o.get(k).and_then(|x| x.as_f64()).filter(|x| x.is_finite()).map(|x| x as i64).unwrap_or(0);
    let id = text("id").filter(|s| !s.is_empty())?;
    let account = text("a").filter(|s| !s.is_empty())?;
    Some(Claims {
        id,
        product: text("p").unwrap_or_default(),
        features: o.get("f").and_then(|x| x.as_array()).map(|a| a.iter().filter_map(|s| s.as_str().map(String::from)).collect()).unwrap_or_default(),
        account,
        issued: num("iat"),
        expires: num("exp"),
        holder: text("h").unwrap_or_default(),
    })
}

/// The signature and shape checks of the service's verification order, with no clock: split, strict signature decode, signature
/// against every key, claims, product. Revocation is not read offline; a revoked licence is dropped when a refresh is declined.
pub fn open(token: &str, keys: &[Key], prefix: &str, product: &str) -> Result<Claims, Reason> {
    let token = token.trim();
    let parts: Vec<&str> = token.split('.').collect();
    if parts.len() != 3 || parts[0] != prefix {
        return Err(Reason::Malformed);
    }
    let sig = b64u_decode(parts[2]).filter(|s| s.len() == 64).ok_or(Reason::Malformed)?;
    let signed = format!("{}.{}", parts[0], parts[1]);
    if !keys.iter().any(|k| UnparsedPublicKey::new(&ED25519, k).verify(signed.as_bytes(), &sig).is_ok()) {
        return Err(Reason::Signature);
    }
    let claims = parse_claims(parts[1]).ok_or(Reason::Malformed)?;
    if claims.product != product {
        return Err(Reason::Product);
    }
    Ok(claims)
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub enum Term {
    /// Inside its term. `until` is the expiry, 0 for a lifetime licence.
    Active { until: i64 },
    /// Past its expiry but inside the offline grace: still a member, and a refresh is due.
    Grace { ended: i64, until: i64 },
    /// Past the grace. Not a member until it is refreshed or a new key is entered.
    Lapsed { ended: i64 },
}

/// The service's step 8: expiry 0 never lapses; `now < exp` is active (plus the clock tolerance); then the grace; then expired.
pub fn classify(c: &Claims, now: i64) -> Term {
    if c.expires == 0 || now < c.expires + SKEW_SECS {
        Term::Active { until: c.expires }
    } else if now < c.expires + GRACE_SECS {
        Term::Grace { ended: c.expires, until: c.expires + GRACE_SECS }
    } else {
        Term::Lapsed { ended: c.expires }
    }
}

/// Verify, then classify at `now` (epoch seconds).
pub fn verify(token: &str, keys: &[Key], prefix: &str, product: &str, now: i64) -> Result<(Claims, Term), Reason> {
    let claims = open(token, keys, prefix, product)?;
    let term = classify(&claims, now);
    Ok((claims, term))
}

/// What is kept on disk (`<library>/club.json`): the licence the player entered or last refreshed, and the latest time seen.
#[derive(Clone, PartialEq, Eq, Default, Serialize, Deserialize, Debug)]
#[serde(default)]
pub struct Saved {
    pub token: String,
    /// The latest trustworthy clock reading, so winding the computer's clock back does not extend a subscription.
    pub last_seen: i64,
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub enum Membership {
    /// No licence saved.
    None,
    /// A saved licence that is not valid (altered, wrong environment, another app, not a Neon Club licence).
    Invalid(Reason),
    Licence { claims: Claims, term: Term },
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Evaluation {
    pub membership: Membership,
    /// The computer's clock reads earlier than a time already seen (by more than `SKEW_SECS`); the later time was used.
    pub rolled_back: bool,
    /// Store this as `Saved::last_seen`.
    pub last_seen: i64,
}

impl Evaluation {
    /// A member while inside the term or the offline grace.
    pub fn is_member(&self) -> bool {
        matches!(&self.membership, Membership::Licence { term: Term::Active { .. } | Term::Grace { .. }, .. })
    }
    pub fn is_lifetime(&self) -> bool {
        matches!(&self.membership, Membership::Licence { claims, term: Term::Active { .. } } if claims.expires == 0)
    }
}

/// Checks the saved licence at the computer's clock reading `wall`.
///
/// The clock is not simply trusted. The time used is the latest of the clock, the latest time seen and the licence's own issue time
/// (the licence proves it was minted by then), so winding the clock back cannot extend a subscription and a clock that is behind
/// does not reject a brand new licence. The latest time seen only moves forward while the licence is still usable, so a clock briefly
/// set far into the future cannot lock a paying member out for good (a newer licence also resets it, see `accept`).
pub fn evaluate(saved: &Saved, keys: &[Key], prefix: &str, product: &str, wall: i64) -> Evaluation {
    if saved.token.trim().is_empty() {
        return Evaluation { membership: Membership::None, rolled_back: false, last_seen: saved.last_seen };
    }
    let claims = match open(&saved.token, keys, prefix, product) {
        Ok(c) if c.features.iter().any(|f| f == FEATURE) => c,
        Ok(_) => return Evaluation { membership: Membership::Invalid(Reason::Feature), rolled_back: false, last_seen: saved.last_seen },
        Err(r) => return Evaluation { membership: Membership::Invalid(r), rolled_back: false, last_seen: saved.last_seen },
    };
    let rolled_back = claims.expires != 0 && wall + SKEW_SECS < saved.last_seen;
    let now = wall.max(saved.last_seen).max(claims.issued);
    let term = classify(&claims, now);
    let usable = !matches!(term, Term::Lapsed { .. });
    let last_seen = if usable { now } else { saved.last_seen.max(claims.issued) };
    Evaluation { membership: Membership::Licence { claims, term }, rolled_back, last_seen }
}

/// Whether a membership unlocks `feature`. A membership is every feature; there are no tiers. Callers must never ask about a feature
/// that is free on Apple. A build that does not sell the club honours no licence.
pub fn is_member(e: &Evaluation, _feature: ClubFeature) -> bool {
    on_sale() && (e.is_member() || debug_member())
}

/// A licence the player entered or the service sent, checked before it replaces the saved one. Returns the new `Saved`, or why it was
/// refused. A licence that is already lapsed is refused so a stale key cannot overwrite a good one; the player is told it has ended.
/// An older licence never replaces a newer one that is still valid.
pub fn accept(current: &Saved, token: &str, keys: &[Key], prefix: &str, product: &str, wall: i64) -> Result<Saved, Rejected> {
    // The same "latest time seen" rule as `evaluate`: with the clock wound back, an old licence still looks in its term and is not taken.
    let (claims, term) = verify(token, keys, prefix, product, wall.max(current.last_seen)).map_err(Rejected::Invalid)?;
    if !claims.features.iter().any(|f| f == FEATURE) {
        return Err(Rejected::Invalid(Reason::Feature));
    }
    if let Term::Lapsed { ended } = term {
        return Err(Rejected::Ended(ended));
    }
    if let Ok(old) = open(&current.token, keys, prefix, product) {
        // Same account, an older licence (by issue time) than the one already saved: keep the newer.
        if old.account == claims.account && old.issued > claims.issued && old.expires >= claims.expires && old.expires != 0 && claims.expires != 0 {
            return Err(Rejected::Older);
        }
    }
    // A newer licence carries the service's own time, which resets any inflated "latest time seen".
    Ok(Saved { token: token.trim().to_string(), last_seen: claims.issued.max(wall.min(claims.issued + SKEW_SECS)) })
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Rejected {
    Invalid(Reason),
    /// A genuine licence that has already lapsed (its expiry).
    Ended(i64),
    /// Older than the licence already saved.
    Older,
}

// ---- the saved file ----

impl Saved {
    pub fn load(dir: &std::path::Path) -> Saved {
        std::fs::read(dir.join("club.json")).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
    }
    pub fn save(&self, dir: &std::path::Path) {
        if self.token.is_empty() && self.last_seen == 0 {
            let _ = std::fs::remove_file(dir.join("club.json"));
            return;
        }
        if let Ok(b) = serde_json::to_vec_pretty(self) {
            let p = dir.join("club.json");
            let _ = parlor_import::library::write_atomic(&p, &b);
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt;
                let _ = std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o600));
            }
        }
    }
}

pub fn now_secs() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

/// `YYYY-MM-DD` (UTC) for an epoch second, for the status line.
pub fn date(secs: i64) -> String {
    let z = secs.div_euclid(86_400) + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    format!("{:04}-{:02}-{:02}", if m <= 2 { y + 1 } else { y }, m, d)
}

#[cfg(test)]
pub mod tests {
    use super::*;
    use ring::signature::{Ed25519KeyPair, KeyPair};

    const PRODUCT: &str = "parlor-linux";
    /// A fixed test seed: these keys protect nothing and exist only here.
    pub fn pair(seed_byte: u8) -> Ed25519KeyPair {
        Ed25519KeyPair::from_seed_unchecked(&[seed_byte; 32]).unwrap()
    }
    pub fn pubkey(p: &Ed25519KeyPair) -> Key {
        p.public_key().as_ref().try_into().unwrap()
    }
    /// Mints a licence the way the service does.
    pub fn mint(p: &Ed25519KeyPair, prefix: &str, product: &str, features: &[&str], iat: i64, exp: i64) -> String {
        let f: Vec<String> = features.iter().map(|s| format!("\"{s}\"")).collect();
        let claims = format!("{{\"v\":1,\"id\":\"lic_0001\",\"p\":\"{product}\",\"f\":[{}],\"a\":\"acct_test_0001\",\"iat\":{iat},\"exp\":{exp},\"h\":\"j***@example.com\"}}", f.join(","));
        let head = format!("{prefix}.{}", b64u_encode(claims.as_bytes()));
        format!("{head}.{}", b64u_encode(p.sign(head.as_bytes()).as_ref()))
    }
    fn good(p: &Ed25519KeyPair, iat: i64, exp: i64) -> String {
        mint(p, PREFIX, PRODUCT, &[FEATURE], iat, exp)
    }
    const T0: i64 = 1_800_000_000;
    const DAY: i64 = 86_400;

    fn eval(token: &str, keys: &[Key], last_seen: i64, wall: i64) -> Evaluation {
        evaluate(&Saved { token: token.into(), last_seen }, keys, PREFIX, PRODUCT, wall)
    }

    #[test]
    fn base64url_is_strict_and_round_trips() {
        for n in 0..40usize {
            let v: Vec<u8> = (0..n as u8).map(|i| i.wrapping_mul(37).wrapping_add(11)).collect();
            if n > 0 {
                assert_eq!(b64u_decode(&b64u_encode(&v)).unwrap(), v);
            }
        }
        assert!(b64u_decode("").is_none());
        assert!(b64u_decode("ab==").is_none(), "padding");
        assert!(b64u_decode("a+b/").is_none(), "standard alphabet");
        assert!(b64u_decode("ab cd").is_none(), "whitespace");
        assert!(b64u_decode("a").is_none(), "impossible length");
        assert!(b64u_decode("QR").is_none(), "non-canonical trailing bits");
    }

    #[test]
    fn a_valid_subscription_licence_is_active_with_its_claims() {
        let p = pair(1);
        let e = eval(&good(&p, T0, T0 + 14 * DAY), &[pubkey(&p)], T0, T0 + DAY);
        assert!(e.is_member() && !e.is_lifetime() && !e.rolled_back);
        let Membership::Licence { claims, term } = e.membership else { panic!() };
        assert_eq!(term, Term::Active { until: T0 + 14 * DAY });
        assert_eq!((claims.id.as_str(), claims.account.as_str(), claims.holder.as_str()), ("lic_0001", "acct_test_0001", "j***@example.com"));
    }

    #[test]
    fn expiry_grace_and_lapse_follow_the_services_rules() {
        let p = pair(1);
        let k = [pubkey(&p)];
        let exp = T0 + 14 * DAY;
        let t = good(&p, T0, exp);
        // The last second before expiry is active.
        assert!(matches!(eval(&t, &k, 0, exp - 1).membership, Membership::Licence { term: Term::Active { .. }, .. }));
        // The clock tolerance keeps a slightly fast clock from flipping it at once.
        assert!(matches!(eval(&t, &k, 0, exp + SKEW_SECS - 1).membership, Membership::Licence { term: Term::Active { .. }, .. }));
        // Then the offline grace: still a member, refresh is due.
        let g = eval(&t, &k, 0, exp + SKEW_SECS);
        assert!(g.is_member());
        assert!(matches!(g.membership, Membership::Licence { term: Term::Grace { ended, until }, .. } if ended == exp && until == exp + GRACE_SECS));
        assert!(eval(&t, &k, 0, exp + GRACE_SECS - 1).is_member());
        // Past the grace the licence has lapsed and the player is not a member.
        let l = eval(&t, &k, 0, exp + GRACE_SECS);
        assert!(!l.is_member());
        assert!(matches!(l.membership, Membership::Licence { term: Term::Lapsed { ended }, .. } if ended == exp));
        assert!(!eval(&t, &k, 0, exp + 400 * DAY).is_member());
    }

    #[test]
    fn a_lifetime_licence_never_lapses() {
        let p = pair(1);
        let t = good(&p, T0, 0);
        for wall in [T0, T0 + 30 * DAY, T0 + 4000 * DAY] {
            let e = eval(&t, &[pubkey(&p)], 0, wall);
            assert!(e.is_member() && e.is_lifetime(), "{wall}");
        }
        // Winding the clock around cannot matter to a lifetime licence either.
        assert!(!eval(&t, &[pubkey(&p)], T0 + 9000 * DAY, T0).rolled_back);
    }

    #[test]
    fn a_tampered_licence_fails_its_signature() {
        let p = pair(1);
        let t = good(&p, T0, T0 + 14 * DAY);
        let parts: Vec<&str> = t.split('.').collect();
        // Extend the expiry to "never" and keep the old signature.
        let forged_claims = b64u_encode(format!("{{\"v\":1,\"id\":\"lic_0001\",\"p\":\"{PRODUCT}\",\"f\":[\"{FEATURE}\"],\"a\":\"acct_test_0001\",\"iat\":{T0},\"exp\":0,\"h\":\"\"}}").as_bytes());
        let forged = format!("{}.{}.{}", parts[0], forged_claims, parts[2]);
        assert_eq!(eval(&forged, &[pubkey(&p)], 0, T0).membership, Membership::Invalid(Reason::Signature));
        // A flipped bit in the signature.
        let mut sig = b64u_decode(parts[2]).unwrap();
        sig[5] ^= 1;
        let flipped = format!("{}.{}.{}", parts[0], parts[1], b64u_encode(&sig));
        assert_eq!(eval(&flipped, &[pubkey(&p)], 0, T0).membership, Membership::Invalid(Reason::Signature));
        assert!(!eval(&flipped, &[pubkey(&p)], 0, T0).is_member());
    }

    #[test]
    fn a_licence_from_another_key_is_refused_and_rotation_accepts_either() {
        let (a, b) = (pair(1), pair(2));
        let t = good(&b, T0, T0 + 14 * DAY);
        assert_eq!(eval(&t, &[pubkey(&a)], 0, T0).membership, Membership::Invalid(Reason::Signature));
        assert!(eval(&t, &[pubkey(&a), pubkey(&b)], 0, T0).is_member(), "both keys listed during a rotation");
        assert_eq!(eval(&t, &[], 0, T0).membership, Membership::Invalid(Reason::Signature), "no keys trusts nothing");
    }

    #[test]
    fn wrong_product_feature_and_shape_are_refused() {
        let p = pair(1);
        let k = [pubkey(&p)];
        let other = mint(&p, PREFIX, "enter-space-windows", &[FEATURE], T0, T0 + DAY);
        assert_eq!(eval(&other, &k, 0, T0).membership, Membership::Invalid(Reason::Product));
        let no_feature = mint(&p, PREFIX, PRODUCT, &["member"], T0, T0 + DAY);
        assert_eq!(eval(&no_feature, &k, 0, T0).membership, Membership::Invalid(Reason::Feature));
        let prefix = mint(&p, "SFL1", PRODUCT, &[FEATURE], T0, T0 + DAY);
        assert_eq!(eval(&prefix, &k, 0, T0).membership, Membership::Invalid(Reason::Malformed));
        for junk in ["x", "a.b", "NCL1.a.b.c", "NCL1..", "NCL1.e30.AAAA"] {
            assert_eq!(eval(junk, &k, 0, T0).membership, Membership::Invalid(Reason::Malformed), "{junk}");
        }
        // A validly signed claim set with no account is malformed.
        let head = format!("{PREFIX}.{}", b64u_encode(br#"{"v":1,"id":"x","p":"parlor-linux","f":["neon-club"],"iat":1,"exp":2}"#));
        let t = format!("{head}.{}", b64u_encode(p.sign(head.as_bytes()).as_ref()));
        assert_eq!(eval(&t, &k, 0, T0).membership, Membership::Invalid(Reason::Malformed));
        // Version 2 is refused; unknown extra claims are ignored; surrounding whitespace is trimmed.
        let v2 = format!("{PREFIX}.{}", b64u_encode(br#"{"v":2,"id":"x","a":"y","p":"parlor-linux","f":["neon-club"],"iat":1,"exp":0}"#));
        let v2 = format!("{v2}.{}", b64u_encode(p.sign(v2.as_bytes()).as_ref()));
        assert_eq!(eval(&v2, &k, 0, T0).membership, Membership::Invalid(Reason::Malformed));
        let extra = format!("{PREFIX}.{}", b64u_encode(br#"{"v":1,"id":"x","a":"y","p":"parlor-linux","f":["neon-club"],"iat":1,"exp":0,"zz":[1]}"#));
        let extra = format!("  {extra}.{}\n", b64u_encode(p.sign(extra.as_bytes()).as_ref()));
        assert!(eval(&extra, &k, 0, T0).is_member());
        assert_eq!(eval("", &k, 0, T0).membership, Membership::None);
        assert_eq!(eval("   ", &k, 0, T0).membership, Membership::None);
    }

    #[test]
    fn winding_the_clock_back_does_not_extend_a_subscription() {
        let p = pair(1);
        let k = [pubkey(&p)];
        let exp = T0 + 14 * DAY;
        let t = good(&p, T0, exp);
        // The program last ran after the grace had ended; the clock is now back inside the term.
        let seen = exp + 10 * DAY;
        let e = eval(&t, &k, seen, T0 + DAY);
        assert!(e.rolled_back);
        assert!(!e.is_member(), "the later time seen is what counts");
        assert_eq!(e.last_seen, seen, "and it is not moved backwards");
        // A small step back (inside the tolerance) is not flagged.
        assert!(!eval(&t, &k, T0 + DAY, T0 + DAY - SKEW_SECS + 1).rolled_back);
    }

    #[test]
    fn a_clock_behind_the_licence_does_not_reject_a_fresh_one() {
        let p = pair(1);
        // The computer thinks it is a day before the moment the service minted this licence.
        let e = eval(&good(&p, T0, T0 + 14 * DAY), &[pubkey(&p)], 0, T0 - DAY);
        assert!(e.is_member());
        assert_eq!(e.last_seen, T0, "the licence's own issue time is the floor");
    }

    #[test]
    fn a_clock_set_far_ahead_for_a_moment_cannot_lock_a_member_out_for_good() {
        let p = pair(1);
        let k = [pubkey(&p)];
        let t = good(&p, T0, T0 + 14 * DAY);
        // Far in the future: the licence is lapsed, but the latest time seen is not dragged there.
        let e = eval(&t, &k, T0, T0 + 900 * DAY);
        assert!(!e.is_member());
        assert!(e.last_seen < T0 + 30 * DAY);
        // Back on a sane clock the same licence works again.
        assert!(eval(&t, &k, e.last_seen, T0 + 2 * DAY).is_member());
    }

    #[test]
    fn accept_checks_a_key_before_it_replaces_the_saved_one() {
        let p = pair(1);
        let k = [pubkey(&p)];
        let none = Saved::default();
        let t1 = good(&p, T0, T0 + 14 * DAY);
        let s1 = accept(&none, &t1, &k, PREFIX, PRODUCT, T0 + DAY).unwrap();
        assert_eq!(s1.token, t1);
        // Garbage, another key, another app and an already-ended licence are refused with the reason.
        assert_eq!(accept(&none, "nope", &k, PREFIX, PRODUCT, T0), Err(Rejected::Invalid(Reason::Malformed)));
        assert_eq!(accept(&none, &good(&pair(2), T0, T0 + DAY), &k, PREFIX, PRODUCT, T0), Err(Rejected::Invalid(Reason::Signature)));
        assert_eq!(accept(&none, &mint(&p, PREFIX, "parlor-windows", &[FEATURE], T0, T0 + DAY), &k, PREFIX, PRODUCT, T0), Err(Rejected::Invalid(Reason::Product)));
        assert_eq!(accept(&none, &good(&p, T0, T0 + DAY), &k, PREFIX, PRODUCT, T0 + 50 * DAY), Err(Rejected::Ended(T0 + DAY)));
        // A refreshed (newer) licence replaces the old one and resets an inflated "latest time seen".
        let t2 = good(&p, T0 + 10 * DAY, T0 + 24 * DAY);
        let inflated = Saved { token: t1.clone(), last_seen: T0 + 12 * DAY };
        let s2 = accept(&inflated, &t2, &k, PREFIX, PRODUCT, T0 + 11 * DAY).unwrap();
        assert_eq!(s2.token, t2);
        assert!(s2.last_seen <= T0 + 11 * DAY);
        // An older licence of the same account does not replace a newer one.
        assert_eq!(accept(&s2, &t1, &k, PREFIX, PRODUCT, T0 + 11 * DAY), Err(Rejected::Older));
        // A lifetime licence replaces a subscription one.
        assert!(accept(&s2, &good(&p, T0 + 11 * DAY, 0), &k, PREFIX, PRODUCT, T0 + 11 * DAY).is_ok());
    }

    #[test]
    fn the_offline_cache_round_trips_and_is_re_verified_on_every_load() {
        let d = std::env::temp_dir().join(format!("parlor-club-{}-{}", std::process::id(), line!()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        let p = pair(1);
        let k = [pubkey(&p)];
        assert_eq!(Saved::load(&d), Saved::default(), "nothing saved yet");
        let saved = Saved { token: good(&p, T0, T0 + 14 * DAY), last_seen: T0 };
        saved.save(&d);
        let back = Saved::load(&d);
        assert_eq!(back, saved);
        // Offline for ten days: the saved licence still opens (it is in its grace, a refresh is due).
        let e = evaluate(&back, &k, PREFIX, PRODUCT, T0 + 17 * DAY);
        assert!(e.is_member() && matches!(e.membership, Membership::Licence { term: Term::Grace { .. }, .. }));
        // Hand-editing the file to a different token, or to a bigger expiry, never makes a member.
        std::fs::write(d.join("club.json"), br#"{"token":"NCL1.eyJ2IjoxfQ.AAAA","last_seen":0}"#).unwrap();
        assert!(!evaluate(&Saved::load(&d), &k, PREFIX, PRODUCT, T0).is_member());
        // A garbage file is "nothing saved", and clearing removes the file.
        std::fs::write(d.join("club.json"), b"{nope").unwrap();
        assert_eq!(Saved::load(&d), Saved::default());
        saved.save(&d);
        Saved::default().save(&d);
        assert!(!d.join("club.json").exists());
        let _ = std::fs::remove_dir_all(d);
    }

    /// Licences minted by the real service's test keys (its `vectors/vectors.json`, test-only keys that protect nothing), to prove this
    /// reader accepts the service's exact bytes. The prefix and product are the vectors' own.
    #[test]
    fn the_services_own_test_vectors_verify() {
        let key = decode_key("Vm9CkHIWteNDzwhIZj_z6BUEJYKYklywPBhOTdOQiPU").unwrap();
        let other = decode_key("_No_QLxAQB6SV_6ln6Q2TuuvZd99t-oTbUd9eqHlgOM").unwrap();
        let t = "SFL1.eyJ2IjoxLCJpZCI6ImxpY18wMDAxIiwicCI6InNob3V0ZmV0dGktYW5kcm9pZCIsImYiOlsibWVtYmVyIl0sImEiOiJhY2N0X3Rlc3RfMDAwMSIsImlhdCI6MTgwMDAwMDAwMCwiZXhwIjoxODAxMjA5NjAwLCJoIjoiaioqKkBleGFtcGxlLmNvbSJ9.ks385TUG7mPcZc8A9-CZMwJhTui65AhnXI5qvqSqVQ-BFkbfTTdaLEzH0BFZIyB_FYaIwCR3LZi87__tkbktDw";
        let (c, term) = verify(t, &[key], "SFL1", "shoutfetti-android", 1_800_000_100).unwrap();
        assert_eq!((c.id.as_str(), c.account.as_str(), c.issued, c.expires), ("lic_0001", "acct_test_0001", 1_800_000_000, 1_801_209_600));
        assert_eq!(term, Term::Active { until: 1_801_209_600 });
        // The vectors' grace boundaries (7 days): inside the grace, then expired.
        assert!(matches!(classify(&c, 1_801_468_800), Term::Grace { ended: 1_801_209_600, until: 1_801_814_400 }));
        assert!(matches!(classify(&c, 1_801_814_400), Term::Lapsed { .. }));
        assert_eq!(verify(t, &[other], "SFL1", "shoutfetti-android", 1_800_000_100).unwrap_err(), Reason::Signature);
        assert_eq!(verify(t, &[key], "SFL1", "parlor-linux", 1_800_000_100).unwrap_err(), Reason::Product);
        assert_eq!(verify(t, &[key], "NCL1", "shoutfetti-android", 1_800_000_100).unwrap_err(), Reason::Malformed);
    }

    /// The service mints no end date (`exp` 0) for a lifetime purchase; this is its own vector for one. It never lapses offline.
    #[test]
    fn the_services_never_expiring_vector_stays_active() {
        let key = decode_key("Vm9CkHIWteNDzwhIZj_z6BUEJYKYklywPBhOTdOQiPU").unwrap();
        let t = "SFL1.eyJ2IjoxLCJpZCI6ImxpY18wMDAxIiwicCI6InNob3V0ZmV0dGktYW5kcm9pZCIsImYiOlsibWVtYmVyIl0sImEiOiJhY2N0X3Rlc3RfMDAwMSIsImlhdCI6MTgwMDAwMDAwMCwiZXhwIjowLCJoIjoiaioqKkBleGFtcGxlLmNvbSJ9.B86DbYfjePZnKCBIPnfN44rUNWgUcECSsZT2aZ0SxIshQJeSdVDXT7XDCDfKmItO60XRn7zjFKGF4TK7BtjeBQ";
        for now in [T0, T0 + 51 * DAY, T0 + 9000 * DAY] {
            assert_eq!(verify(t, &[key], "SFL1", "shoutfetti-android", now).unwrap().1, Term::Active { until: 0 });
        }
    }

    #[test]
    fn the_embedded_keys_are_well_formed_and_a_release_cannot_open_on_an_unconfirmed_key() {
        for e in [&LIVE, &TEST] {
            assert!(!e.keys.is_empty() && e.base_url.starts_with("https://"));
            assert_eq!(decode_keys(e.keys).len(), e.keys.len(), "every embedded key is 32 bytes of strict base64url");
        }
        assert_ne!(LIVE.keys, TEST.keys, "test and live sign with different keys");
        // The test endpoint is never reachable from a release build, and the placeholder rule below must be met to open the club.
        assert!(!RELEASE_OPEN || !LIVE.provisional, "RELEASE_OPEN needs LIVE.provisional = false: the owner has confirmed the key and app ids");
        assert!(!is_member(&Evaluation { membership: Membership::None, rolled_back: false, last_seen: 0 }, ClubFeature::Cheats));
    }

    #[test]
    fn is_member_is_closed_while_the_release_flag_is_false() {
        let p = pair(1);
        let e = eval(&good(&p, T0, 0), &[pubkey(&p)], 0, T0);
        assert!(e.is_member(), "the licence itself is fine");
        for f in ClubFeature::ALL {
            assert_eq!(is_member(&e, f), RELEASE_OPEN, "{}", f.name());
        }
    }

    #[test]
    fn the_debug_switch_does_nothing_in_a_release_build() {
        assert_eq!(debug_switch(true, Some("open")), (true, false));
        assert_eq!(debug_switch(true, Some("member")), (true, true));
        assert_eq!(debug_switch(true, Some("1")), (false, false));
        assert_eq!(debug_switch(true, None), (false, false));
        for v in [Some("open"), Some("member"), None] {
            assert_eq!(debug_switch(false, v), (false, false), "a build that ships ignores the environment");
        }
    }

    #[test]
    fn the_buy_page_is_the_one_android_opens_and_carries_no_player_data() {
        let kt = include_str!("../../../Android/Parlor/app/src/sideload/kotlin/com/blainemiller/parlor/licence/ClubLicence.kt");
        assert!(kt.contains(&format!("BUY_URL = \"{BUY_URL}\"")));
        assert_eq!(buy_url(), format!("{BUY_URL}#{}", app_id()));
        assert!(!BUY_URL.contains('?'));
    }

    #[test]
    fn feature_names_are_the_apple_apps() {
        let names: Vec<&str> = ClubFeature::ALL.iter().map(|f| f.name()).collect();
        assert_eq!(names, ["customization", "cheats", "capture", "longRewind", "pictureControls", "saveSlots"]);
        let swift = include_str!("../../../Apple/Parlor/Sources/Store/Core/ClubPolicy.swift");
        for n in names {
            assert!(swift.contains(&format!("case {n} ")) || swift.contains(&format!("case {n}\n")) || swift.contains(&format!("case {n}  ")), "{n} is not an Apple ClubFeature any more");
        }
    }

    #[test]
    fn dates_are_calendar_dates() {
        assert_eq!(date(0), "1970-01-01");
        assert_eq!(date(1_800_000_000), "2027-01-15");
        assert_eq!(date(951_782_400), "2000-02-29");
    }
}
