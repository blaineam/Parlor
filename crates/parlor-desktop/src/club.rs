// SPDX-License-Identifier: AGPL-3.0-or-later
//! Neon Club on Windows and Linux: the Settings row (status, enter a license key, refresh, remove) and the one network call behind it.
//! Hidden entirely until `licence::RELEASE_OPEN` is true. The license itself is read by `licence.rs`.
//!
//! Privacy: nothing here runs on its own. No call is made at start, in the background or when Settings opens; the only request is the
//! player pressing "Refresh license", and it carries the license key (as the bearer) and the fixed app id the key already contains,
//! plus a generic `User-Agent: Parlor`. No identifier, no version, no library or device information, no cookie. The service does not
//! learn anything the key does not already say. The relay no-logs rule and the "Data Not Collected" label are unaffected.
use crate::app::App;
use crate::i18n::{fill, tr};
use crate::licence::{self, Evaluation, Membership, Reason, Rejected, Saved, Term};
use crate::settings::{row, section};
use crate::theme::*;
use eframe::egui::{self, RichText};
use std::path::Path;
use std::sync::mpsc;
use std::time::Duration;

// Every sentence on the club row. The English is the key into `i18n::TABLE`; a test checks all of them have the eight translations.
pub const S_MEMBER: &str = "Member";
pub const S_NOT_MEMBER: &str = "Not a member";
pub const S_ENDED: &str = "Ended";
pub const S_NOT_VALID: &str = "Not valid";
pub const S_LIFETIME: &str = "Lifetime. This license never ends.";
pub const S_GOOD_UNTIL: &str = "Good until {date}.";
pub const S_REFRESH_SOON: &str = "Refresh soon. This license ended on {date} and keeps working for a few more days.";
pub const S_LAPSED: &str = "This license ended on {date}. Press Refresh license, or enter a current key from your purchase.";
pub const S_NONE: &str = "No license saved. The free app is complete without one.";
pub const S_WRONG_APP: &str = "This is not a Neon Club license for this app.";
pub const S_FORGED: &str = "This license key is not genuine or was changed.";
pub const S_MALFORMED: &str = "That does not look like a license key.";
pub const S_KEY_HINT: &str = "License key";
pub const S_USE_KEY: &str = "Use key";
pub const S_REFRESH: &str = "Refresh license";
pub const S_REMOVE: &str = "Remove license";
pub const S_SAVED: &str = "License saved.";
pub const S_REFRESHED: &str = "License refreshed.";
pub const S_REMOVED: &str = "License removed from this computer.";
pub const S_CHECKING: &str = "Checking\u{2026}";
pub const S_OFFLINE: &str = "Could not reach the licensing service. Your saved license still works offline.";
pub const S_DECLINED: &str = "The licensing service did not accept this license. Enter a new key from your purchase.";
pub const S_DROPPED: &str = "The licensing service says this membership is no longer active. The license was removed from this computer.";
pub const S_OLDER: &str = "This key is older than the one already saved.";
pub const S_CLOCK: &str = "This computer's clock is earlier than before, so the latest time seen is used.";
pub const S_SENDS: &str = "Refresh sends only your license key to the licensing service, and only when you press it. Nothing is sent at any other time.";
pub const S_OPTIONAL: &str = "Neon Club is completely optional. Everything in Parlor that was free stays free. Membership funds new features and the fixes every new device and OS update needs. Parlor is one of more than 24 apps made by one person in their spare time, and Scripture Alone stays free. If you find Parlor useful, thank you; if not, enjoy the free app.";

#[cfg(test)]
pub const ALL_STRINGS: &[&str] = &[
    S_MEMBER, S_NOT_MEMBER, S_ENDED, S_NOT_VALID, S_LIFETIME, S_GOOD_UNTIL, S_REFRESH_SOON, S_LAPSED, S_NONE, S_WRONG_APP, S_FORGED, S_MALFORMED, S_KEY_HINT, S_USE_KEY, S_REFRESH, S_REMOVE, S_SAVED,
    S_REFRESHED, S_REMOVED, S_CHECKING, S_OFFLINE, S_DECLINED, S_DROPPED, S_OLDER, S_CLOCK, S_SENDS, S_OPTIONAL,
];

/// What the service answered to a refresh.
#[derive(Debug, PartialEq, Eq)]
pub enum Outcome {
    /// A fresh license.
    Fresh(String),
    /// The service understood and said no. `ended` = the membership is over (revoked, or no longer entitled): drop the saved license.
    /// Anything else (a license too old to refresh, an unknown one) keeps the saved license and asks for a new key.
    Declined { ended: bool },
    /// No answer, or one this program does not understand: change nothing; the saved license keeps working offline.
    Unreachable,
}

pub fn refresh_url(base: &str) -> String {
    format!("{}/v1/licence/refresh", base.trim_end_matches('/'))
}

/// The whole body of a refresh: the fixed app id the license already carries as its `p` claim.
pub fn refresh_body(app: &str) -> String {
    serde_json::json!({ "app": app }).to_string()
}

pub fn parse_refresh(status: u16, body: &[u8]) -> Outcome {
    let v: Option<serde_json::Value> = serde_json::from_slice(body).ok();
    let field = |k: &str| v.as_ref().and_then(|v| v.get(k)).and_then(|x| x.as_str()).map(String::from);
    match status {
        200 => field("licence").map(Outcome::Fresh).unwrap_or(Outcome::Unreachable),
        401 | 403 | 404 => {
            let code = field("error").unwrap_or_default();
            Outcome::Declined { ended: status == 403 && (code == "revoked" || code == "not_entitled") }
        }
        _ => Outcome::Unreachable,
    }
}

/// The one network call: blocking, run on a worker thread, only after the player pressed the button.
pub fn refresh_blocking(base: &str, token: &str, app: &str) -> Outcome {
    match crate::http::post_json_bearer(&refresh_url(base), "Parlor", token, &refresh_body(app)) {
        Ok((status, body)) => parse_refresh(status, &body),
        Err(_) => Outcome::Unreachable,
    }
}

/// The status row: (value on the right, line under the title).
pub fn status_text(e: &Evaluation) -> (String, String) {
    match &e.membership {
        Membership::None => (tr(S_NOT_MEMBER).into(), tr(S_NONE).into()),
        Membership::Invalid(r) => (
            tr(S_NOT_VALID).into(),
            tr(match r {
                Reason::Malformed => S_MALFORMED,
                Reason::Signature => S_FORGED,
                Reason::Product | Reason::Feature => S_WRONG_APP,
            })
            .into(),
        ),
        Membership::Licence { term, .. } => match term {
            Term::Active { until: 0 } => (tr(S_MEMBER).into(), tr(S_LIFETIME).into()),
            Term::Active { until } => (tr(S_MEMBER).into(), fill(S_GOOD_UNTIL, &[("date", &licence::date(*until))])),
            Term::Grace { ended, .. } => (tr(S_MEMBER).into(), fill(S_REFRESH_SOON, &[("date", &licence::date(*ended))])),
            Term::Lapsed { ended } => (tr(S_ENDED).into(), fill(S_LAPSED, &[("date", &licence::date(*ended))])),
        },
    }
}

/// The club's state in the app: the saved license (the offline cache), the entry box, the last message and a running refresh.
#[derive(Default)]
pub struct ClubUi {
    pub saved: Saved,
    pub key_input: String,
    pub note: Option<String>,
    job: Option<mpsc::Receiver<Outcome>>,
}

fn keys() -> Vec<licence::Key> {
    licence::decode_keys(licence::endpoint().keys)
}

impl ClubUi {
    /// Reads the saved license, only when the feature is open: a closed build touches nothing on disk.
    pub fn load(dir: &Path) -> ClubUi {
        let mut c = ClubUi::default();
        if licence::RELEASE_OPEN {
            c.saved = Saved::load(dir);
            c.settle(dir);
        }
        c
    }

    pub fn evaluation(&self) -> Evaluation {
        licence::evaluate(&self.saved, &keys(), licence::PREFIX, licence::app_id(), licence::now_secs())
    }

    /// Keeps the latest time seen on disk (so a wound-back clock cannot extend a subscription).
    fn settle(&mut self, dir: &Path) {
        let e = self.evaluation();
        if !self.saved.token.is_empty() && e.last_seen != self.saved.last_seen {
            self.saved.last_seen = e.last_seen;
            self.saved.save(dir);
        }
    }

    /// Checks a key (typed or refreshed) and saves it when it is good.
    pub fn use_key(&mut self, dir: &Path, token: &str, refreshed: bool) {
        match licence::accept(&self.saved, token, &keys(), licence::PREFIX, licence::app_id(), licence::now_secs()) {
            Ok(s) => {
                self.saved = s;
                self.saved.save(dir);
                self.key_input.clear();
                self.note = Some(tr(if refreshed { S_REFRESHED } else { S_SAVED }).into());
            }
            Err(r) => {
                self.note = Some(match r {
                    Rejected::Invalid(Reason::Malformed) => tr(S_MALFORMED).into(),
                    Rejected::Invalid(Reason::Signature) => tr(S_FORGED).into(),
                    Rejected::Invalid(Reason::Product | Reason::Feature) => tr(S_WRONG_APP).into(),
                    Rejected::Ended(d) => fill(S_LAPSED, &[("date", &licence::date(d))]),
                    Rejected::Older => tr(S_OLDER).into(),
                })
            }
        }
    }

    pub fn remove(&mut self, dir: &Path) {
        self.saved = Saved::default();
        self.saved.save(dir);
        self.job = None;
        self.note = Some(tr(S_REMOVED).into());
    }

    /// The owner pressed "Refresh license". One request at a time; nothing happens without a saved license.
    pub fn start_refresh(&mut self) {
        if self.job.is_some() || self.saved.token.is_empty() {
            return;
        }
        let (tx, rx) = mpsc::channel();
        let token = self.saved.token.clone();
        let base = licence::endpoint().base_url;
        let app = licence::app_id();
        std::thread::spawn(move || {
            let _ = tx.send(refresh_blocking(base, &token, app));
        });
        self.job = Some(rx);
        self.note = None;
    }

    pub fn busy(&self) -> bool {
        self.job.is_some()
    }

    /// Applies a finished refresh.
    pub fn poll(&mut self, dir: &Path) {
        let r = match &self.job {
            Some(rx) => rx.try_recv(),
            None => return,
        };
        let outcome = match r {
            Err(mpsc::TryRecvError::Empty) => return,
            Err(mpsc::TryRecvError::Disconnected) => Outcome::Unreachable,
            Ok(o) => o,
        };
        self.job = None;
        match outcome {
            Outcome::Fresh(t) => self.use_key(dir, &t, true),
            Outcome::Declined { ended: true } => {
                self.saved = Saved::default();
                self.saved.save(dir);
                self.note = Some(tr(S_DROPPED).into());
            }
            Outcome::Declined { ended: false } => self.note = Some(tr(S_DECLINED).into()),
            Outcome::Unreachable => self.note = Some(tr(S_OFFLINE).into()),
        }
    }
}

impl App {
    /// The Neon Club card in Settings. Draws nothing while the release flag is off.
    pub fn settings_club(&mut self, ui: &mut egui::Ui) {
        if !licence::RELEASE_OPEN {
            return;
        }
        let dir = self.paths.root.clone();
        self.club.poll(&dir);
        if self.club.busy() {
            ui.ctx().request_repaint_after(Duration::from_millis(150));
        }
        let e = self.club.evaluation();
        let (value, sub) = status_text(&e);
        let has_key = !self.club.saved.token.is_empty();
        let busy = self.club.busy();
        let (mut use_key, mut refresh, mut remove) = (None::<String>, false, false);
        section(ui, "Neon Club", VIOLET, Some(tr(S_OPTIONAL)), |ui| {
            row(ui, tr("Status"), Some(sub.as_str()), &value, false);
            if e.rolled_back {
                ui.label(RichText::new(tr(S_CLOCK)).small().color(TEXT_FAINT));
            }
            ui.horizontal(|ui| {
                ui.set_min_height(42.0);
                ui.add(egui::TextEdit::singleline(&mut self.club.key_input).hint_text(tr(S_KEY_HINT)).desired_width(ui.available_width() - 100.0));
                if ui.add_enabled(!self.club.key_input.trim().is_empty(), egui::Button::new(tr(S_USE_KEY))).clicked() {
                    use_key = Some(self.club.key_input.trim().to_string());
                }
            });
            ui.horizontal(|ui| {
                ui.set_min_height(42.0);
                if ui.add_enabled(has_key && !busy, egui::Button::new(tr(S_REFRESH))).clicked() {
                    refresh = true;
                }
                if has_key && ui.add(egui::Button::new(RichText::new(tr(S_REMOVE)).color(RED))).clicked() {
                    remove = true;
                }
            });
            if busy {
                ui.label(RichText::new(tr(S_CHECKING)).small().color(TEXT_MUTED));
            } else if let Some(n) = &self.club.note {
                ui.label(RichText::new(n.as_str()).small().color(TEXT_MUTED));
            }
            ui.label(RichText::new(tr(S_SENDS)).small().color(TEXT_FAINT));
            ui.add_space(6.0);
        });
        if let Some(k) = use_key {
            self.club.use_key(&dir, &k, false);
        }
        if remove {
            self.club.remove(&dir);
        }
        if refresh {
            self.club.start_refresh();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::licence::tests::{mint, pair, pubkey};
    use crate::strings::Lang;
    use std::io::{Read, Write};

    #[test]
    fn every_sentence_has_all_eight_translations() {
        for &s in ALL_STRINGS {
            for l in [Lang::De, Lang::Es, Lang::Fr, Lang::It, Lang::Ja, Lang::Ko, Lang::PtBr, Lang::ZhHans] {
                assert_ne!(crate::i18n::tr_in(l, s), s, "{s} has no {l:?} text");
            }
        }
    }

    #[test]
    fn the_copy_says_what_the_owner_requires_and_avoids_pressure_and_the_banned_colours() {
        let o = S_OPTIONAL;
        for needle in ["completely optional", "stays free", "new features", "OS update", "24 apps", "one person", "Scripture Alone"] {
            assert!(o.contains(needle), "{needle}");
        }
        for s in ALL_STRINGS {
            let l = s.to_lowercase();
            for bad in ["limited time", "only today", "hurry", "don't miss", "expires soon", "last chance", "yellow", "gold", "amber"] {
                assert!(!l.contains(bad), "{s}: {bad}");
            }
        }
    }

    #[test]
    fn refresh_sends_only_the_app_id_in_the_body() {
        assert_eq!(refresh_body("parlor-windows"), r#"{"app":"parlor-windows"}"#);
        assert_eq!(refresh_url("https://licensed.wemiller.com/"), "https://licensed.wemiller.com/v1/licence/refresh");
    }

    #[test]
    fn the_services_answers_are_understood() {
        assert_eq!(parse_refresh(200, br#"{"licence":"NCL1.a.b","expires":1,"features":["neon-club"]}"#), Outcome::Fresh("NCL1.a.b".into()));
        assert_eq!(parse_refresh(200, b"{}"), Outcome::Unreachable);
        assert_eq!(parse_refresh(200, b"not json"), Outcome::Unreachable);
        assert_eq!(parse_refresh(403, br#"{"error":"revoked"}"#), Outcome::Declined { ended: true });
        assert_eq!(parse_refresh(403, br#"{"error":"not_entitled"}"#), Outcome::Declined { ended: true });
        assert_eq!(parse_refresh(401, br#"{"error":"licence_too_old"}"#), Outcome::Declined { ended: false });
        assert_eq!(parse_refresh(404, br#"{"error":"unknown_app"}"#), Outcome::Declined { ended: false });
        assert_eq!(parse_refresh(429, b"{}"), Outcome::Unreachable);
        assert_eq!(parse_refresh(500, b""), Outcome::Unreachable);
        assert_eq!(parse_refresh(503, b"<html>"), Outcome::Unreachable);
    }

    fn eval_of(saved: &Saved, k: &[licence::Key], wall: i64) -> Evaluation {
        licence::evaluate(saved, k, licence::PREFIX, licence::app_id(), wall)
    }

    #[test]
    fn the_status_row_reads_for_every_state() {
        let p = pair(1);
        let k = [pubkey(&p)];
        let t0 = 1_800_000_000;
        let day = 86_400;
        let mk = |exp: i64| Saved { token: mint(&p, licence::PREFIX, licence::app_id(), &[licence::FEATURE], t0, exp), last_seen: 0 };
        let (v, s) = status_text(&eval_of(&Saved::default(), &k, t0));
        assert_eq!((v.as_str(), s.as_str()), (S_NOT_MEMBER, S_NONE));
        let (v, s) = status_text(&eval_of(&mk(t0 + 14 * day), &k, t0));
        assert_eq!(v, S_MEMBER);
        assert_eq!(s, "Good until 2027-01-29.");
        let (v, s) = status_text(&eval_of(&mk(0), &k, t0 + 900 * day));
        assert_eq!((v.as_str(), s.as_str()), (S_MEMBER, S_LIFETIME));
        let (v, s) = status_text(&eval_of(&mk(t0 + 14 * day), &k, t0 + 17 * day));
        assert_eq!(v, S_MEMBER);
        assert!(s.starts_with("Refresh soon.") && s.contains("2027-01-29"), "{s}");
        let (v, s) = status_text(&eval_of(&mk(t0 + 14 * day), &k, t0 + 40 * day));
        assert_eq!(v, S_ENDED);
        assert!(s.contains("2027-01-29"), "{s}");
        let (v, s) = status_text(&eval_of(&Saved { token: "garbage".into(), last_seen: 0 }, &k, t0));
        assert_eq!((v.as_str(), s.as_str()), (S_NOT_VALID, S_MALFORMED));
    }

    #[test]
    fn a_closed_build_reads_nothing_from_disk() {
        let d = std::env::temp_dir().join(format!("parlor-club-ui-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        std::fs::write(d.join("club.json"), br#"{"token":"NCL1.x.y","last_seen":5}"#).unwrap();
        let c = ClubUi::load(&d);
        if !licence::RELEASE_OPEN {
            assert_eq!(c.saved, Saved::default());
        }
        let _ = std::fs::remove_dir_all(d);
    }

    #[test]
    fn using_a_key_saves_it_and_removing_deletes_the_file() {
        let d = std::env::temp_dir().join(format!("parlor-club-ui2-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        // The live key will not verify a test-signed token, which is the point: a wrong-environment key is refused and nothing is saved.
        let p = pair(9);
        let mut c = ClubUi::default();
        let t = mint(&p, licence::PREFIX, licence::app_id(), &[licence::FEATURE], licence::now_secs(), licence::now_secs() + 86_400);
        c.use_key(&d, &t, false);
        assert_eq!(c.note.as_deref(), Some(S_FORGED));
        assert!(c.saved.token.is_empty() && !d.join("club.json").exists());
        c.saved = Saved { token: "x".into(), last_seen: 1 };
        c.saved.save(&d);
        assert!(d.join("club.json").exists());
        c.remove(&d);
        assert!(!d.join("club.json").exists() && c.saved.token.is_empty());
        let _ = std::fs::remove_dir_all(d);
    }

    /// A refresh to a local stand-in for the service: the request carries the license as the bearer, the app id as the whole body and
    /// a generic user agent, and nothing else of the player's.
    #[test]
    fn a_refresh_request_carries_only_the_license_key() {
        let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let port = l.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (mut s, _) = l.accept().unwrap();
            s.set_read_timeout(Some(Duration::from_secs(10))).unwrap();
            let mut buf = Vec::new();
            let mut chunk = [0u8; 1024];
            let (head_end, len) = loop {
                let n = s.read(&mut chunk).unwrap();
                assert!(n > 0, "closed before the request was complete");
                buf.extend_from_slice(&chunk[..n]);
                if let Some(i) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                    let head = String::from_utf8_lossy(&buf[..i]).to_ascii_lowercase();
                    let len = head.lines().find_map(|l| l.strip_prefix("content-length:")).map(|v| v.trim().parse::<usize>().unwrap()).unwrap_or(0);
                    break (i + 4, len);
                }
            };
            while buf.len() < head_end + len {
                let n = s.read(&mut chunk).unwrap();
                buf.extend_from_slice(&chunk[..n]);
            }
            let reply = br#"{"licence":"NCL1.fresh.token"}"#;
            let _ = write!(s, "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", reply.len());
            let _ = s.write_all(reply);
            (String::from_utf8_lossy(&buf[..head_end]).into_owned(), String::from_utf8_lossy(&buf[head_end..head_end + len]).into_owned())
        });
        let out = refresh_blocking(&format!("http://127.0.0.1:{port}"), "NCL1.the.key", "parlor-linux");
        assert_eq!(out, Outcome::Fresh("NCL1.fresh.token".into()));
        let (head, body) = server.join().unwrap();
        assert_eq!(body, r#"{"app":"parlor-linux"}"#);
        let mut lines = head.lines();
        assert_eq!(lines.next().unwrap(), "POST /v1/licence/refresh HTTP/1.1");
        let names: Vec<String> = lines.filter(|l| !l.is_empty()).map(|l| l.split(':').next().unwrap().to_ascii_lowercase()).collect();
        let allowed = ["host", "user-agent", "accept", "accept-encoding", "authorization", "content-type", "content-length", "connection"];
        for n in &names {
            assert!(allowed.contains(&n.as_str()), "unexpected header {n}");
        }
        let lower = head.to_ascii_lowercase();
        assert!(lower.contains("authorization: bearer ncl1.the.key"));
        assert!(lower.lines().any(|l| l == "user-agent: parlor"), "{head}");
        for never in ["cookie", "referer", "x-", "origin"] {
            assert!(!names.iter().any(|n| n.starts_with(never)), "{never}");
        }
    }

    #[test]
    fn an_unreachable_service_changes_nothing() {
        // Port 1 on localhost refuses at once.
        assert_eq!(refresh_blocking("http://127.0.0.1:1", "NCL1.a.b", "parlor-linux"), Outcome::Unreachable);
    }
}
