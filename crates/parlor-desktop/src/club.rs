// SPDX-License-Identifier: AGPL-3.0-or-later
//! Neon Club on Windows and Linux: the club sheet (what it adds, where to get it, the license key, refresh, remove), its row in Settings,
//! the lock on a club feature, and the one network call behind Refresh. Hidden entirely until `licence::RELEASE_OPEN` is true. The license
//! itself is read by `licence.rs`; what is club and what is free is decided in `club_policy.rs`.
//!
//! Privacy: nothing here runs on its own. No call is made at start, in the background or when Settings opens; the only request is the
//! player pressing "Refresh license", and it carries the license key (as the bearer) and the fixed app id the key already contains,
//! plus a generic `User-Agent: Parlor`. No identifier, no version, no library or device information, no cookie. The service does not
//! learn anything the key does not already say. "Get the Neon Club" opens a web page in the player's browser and sends it nothing. The relay no-logs rule and the "Data Not Collected" label are unaffected.
use crate::app::App;
use crate::club_policy::{self as policy, Access};
use crate::i18n::{fill, tr};
use crate::licence::{self, ClubFeature, Evaluation, Membership, Reason, Rejected, Saved, Term};
use crate::settings::{row, section};
use crate::theme::*;
use eframe::egui::{self, pos2, vec2, Align2, Color32, CornerRadius, FontId, Painter, Pos2, Rect, RichText, Sense, Stroke, StrokeKind};
use std::path::Path;
use std::sync::mpsc;
use std::time::{Duration, Instant};

// Every sentence on the club row. The English is the key into `i18n::TABLE`; a test checks all of them have the eight translations.
pub const S_MEMBER: &str = "Member";
pub const S_NOT_MEMBER: &str = "Not a member";
pub const S_ENDED: &str = "Ended";
pub const S_NOT_VALID: &str = "Not valid";
pub const S_LIFETIME: &str = "Lifetime. This license never ends.";
pub const S_GOOD_UNTIL: &str = "Good until {date}.";
pub const S_REFRESH_SOON: &str = "Refresh soon. This license ended on {date} and keeps working for a few more days.";
pub const S_LAPSED: &str = "This license ended on {date}. Press Refresh license, or enter a current key from your purchase.";
pub const S_NONE: &str = "No license saved.";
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
/// The support note under every paywall, word for word (docs/NEON-CLUB.md, "The support note").
pub const S_OPTIONAL: &str = "Paid features are completely optional. Parlor is one of more than 24 apps that one person makes as a hobby project, not as a full-time job. Your support funds new features and the fixes each new device and software update requires. If you find Parlor useful, it is appreciated, and the app keeps working either way.";
pub const S_INTRO: &str = "The club adds extras to the player for people who want them.";
pub const S_THANKS: &str = "You're in the Neon Club. Thank you.";
pub const S_BUY: &str = "Get the Neon Club";
pub const S_BUY_SUB: &str = "Opens the Neon Club page in your browser. It shows the plans and prices and gives you a license key to paste here.";
pub const S_HAVE_KEY: &str = "Already have a license key?";
pub const S_FREE_HEAD: &str = "Free for everyone";
pub const S_FREE_LINE: &str = "Playing, every system, controllers and remapping, online play, achievements, sync across platforms, short rewind, and every save you already have.";
pub const S_CLUB_TAG: &str = "Neon Club feature";

/// One thing the club adds, as the sheet shows it: what everyone has, and what a member has. Only what this app really has is listed.
pub struct Benefit {
    pub feature: ClubFeature,
    pub title: &'static str,
    pub free: &'static str,
    pub club: &'static str,
}

/// In the order of the Apple app's club page (`ClubFeatureCopy`).
pub const BENEFITS: [Benefit; 6] = [
    Benefit { feature: ClubFeature::Customization, title: "CRT and LCD looks", free: "Sharp pixels", club: "CRT glow and an LCD grid, for every system or just one" },
    Benefit { feature: ClubFeature::PictureControls, title: "Picture controls", free: "The whole picture, as large as fits", club: "Whole-number scaling for the crispest pixels" },
    Benefit { feature: ClubFeature::SaveSlots, title: "Save slots", free: "3 slots per game, plus automatic resume", club: "Up to 12 slots per game. Your saves are never locked" },
    Benefit { feature: ClubFeature::LongRewind, title: "Long rewind", free: "Short rewind, jump back 10 or 30 seconds", club: "Long rewind and a 60 second jump" },
    Benefit { feature: ClubFeature::Cheats, title: "Cheats", free: "Play the game as it is", club: "Enter, manage and apply cheat codes" },
    Benefit { feature: ClubFeature::Capture, title: "Capture", free: "Play, and your system's own screenshot keys", club: "Screenshots and GIF clips of just the game" },
];

#[cfg(test)]
pub const ALL_STRINGS: &[&str] = &[
    S_MEMBER, S_NOT_MEMBER, S_ENDED, S_NOT_VALID, S_LIFETIME, S_GOOD_UNTIL, S_REFRESH_SOON, S_LAPSED, S_NONE, S_WRONG_APP, S_FORGED, S_MALFORMED, S_KEY_HINT, S_USE_KEY, S_REFRESH, S_REMOVE, S_SAVED,
    S_REFRESHED, S_REMOVED, S_CHECKING, S_OFFLINE, S_DECLINED, S_DROPPED, S_OLDER, S_CLOCK, S_SENDS, S_OPTIONAL,
    S_INTRO, S_THANKS, S_BUY, S_BUY_SUB, S_HAVE_KEY, S_FREE_HEAD, S_FREE_LINE, S_CLUB_TAG,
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
    /// The club sheet is up (over the library, Settings or the pause menu).
    pub sheet: bool,
    job: Option<mpsc::Receiver<Outcome>>,
    /// The last answer to "is this a member", so a frame never verifies a signature; re-checked every minute and after every change.
    member: bool,
    checked: Option<Instant>,
}

fn keys() -> Vec<licence::Key> {
    licence::decode_keys(licence::endpoint().keys)
}

impl ClubUi {
    /// Reads the saved license, only when the feature is open: a closed build touches nothing on disk.
    pub fn load(dir: &Path) -> ClubUi {
        let mut c = ClubUi::default();
        if licence::on_sale() {
            c.saved = Saved::load(dir);
            c.settle(dir);
        }
        c.recheck();
        c
    }

    fn recheck(&mut self) {
        self.member = licence::is_member(&self.evaluation(), ClubFeature::Cheats);
        self.checked = Some(Instant::now());
    }

    /// Once a minute is enough to notice a license running out. Returns whether the answer changed.
    pub fn tick(&mut self) -> bool {
        if self.checked.is_some_and(|t| t.elapsed() < Duration::from_secs(60)) {
            return false;
        }
        let was = self.member;
        self.recheck();
        was != self.member
    }

    pub fn access(&self) -> Access {
        policy::access(licence::on_sale(), self.member)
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
                self.recheck();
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
        self.recheck();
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
                self.recheck();
                self.note = Some(tr(S_DROPPED).into());
            }
            Outcome::Declined { ended: false } => self.note = Some(tr(S_DECLINED).into()),
            Outcome::Unreachable => self.note = Some(tr(S_OFFLINE).into()),
        }
    }
}

/// A small closed padlock, `s` tall, centred on `c`.
fn paint_lock(p: &Painter, c: Pos2, s: f32, col: Color32) {
    let body = Rect::from_center_size(c + vec2(0.0, s * 0.18), vec2(s * 0.78, s * 0.56));
    p.rect_filled(body, CornerRadius::same(2), col);
    let shackle: Vec<Pos2> = (0..=10)
        .map(|i| {
            let a = std::f32::consts::PI * (1.0 + i as f32 / 10.0);
            pos2(c.x + a.cos() * s * 0.24, c.y - s * 0.12 + a.sin() * s * 0.30)
        })
        .collect();
    p.add(egui::Shape::line(shackle, Stroke::new((s * 0.12).max(1.2), col)));
}

/// The NEON CLUB chip beside a locked control (Apple's `ClubChip`), its right edge at `right`. Returns its rect.
pub fn paint_chip(p: &Painter, right: Pos2) -> Rect {
    let g = p.layout_no_wrap("NEON CLUB".into(), FontId::proportional(10.5), PINK);
    let r = Rect::from_min_max(pos2(right.x - g.size().x - 32.0, right.y - 10.0), pos2(right.x, right.y + 10.0));
    p.rect_filled(r, CornerRadius::same(10), alpha(PINK, 0.14));
    p.rect_stroke(r, CornerRadius::same(10), Stroke::new(1.0, alpha(PINK, 0.6)), StrokeKind::Inside);
    paint_lock(p, pos2(r.left() + 13.0, r.center().y), 11.0, PINK);
    p.galley(pos2(r.left() + 22.0, r.center().y - g.size().y / 2.0), g, PINK);
    r
}

/// A locked settings row: the control's name, dimmed, and the chip. True when it was chosen.
pub fn locked_row(ui: &mut egui::Ui, title: &str) -> bool {
    let (rect, resp) = ui.allocate_exact_size(vec2(ui.available_width(), 42.0), Sense::click());
    resp.widget_info(|| egui::WidgetInfo::labeled(egui::Role::Button, true, format!("{title}, {}", tr(S_CLUB_TAG))));
    if ui.is_rect_visible(rect) {
        let p = ui.painter();
        if resp.hovered() {
            p.rect_filled(rect.shrink2(vec2(-6.0, 2.0)), CornerRadius::same(R_SMALL), alpha(BOOTH_HI, 0.7));
        }
        p.text(rect.left_center(), Align2::LEFT_CENTER, title, FontId::proportional(15.0), alpha(CREAM, 0.6));
        paint_chip(p, rect.right_center());
        p.line_segment([rect.left_bottom(), rect.right_bottom()], Stroke::new(0.5, alpha(LINE, 0.45)));
    }
    resp.on_hover_cursor(egui::CursorIcon::PointingHand).clicked()
}

/// The little live picture of each benefit.
fn paint_benefit(p: &Painter, r: Rect, f: ClubFeature) {
    p.rect_filled(r, CornerRadius::same(R_SMALL), INK);
    p.rect_stroke(r, CornerRadius::same(R_SMALL), Stroke::new(1.0, alpha(LINE, 0.9)), StrokeKind::Inside);
    let c = r.center();
    let screen = r.shrink2(vec2(12.0, 9.0));
    match f {
        ClubFeature::Customization => {
            // Half the picture as a CRT, half as an LCD.
            let (l, rr) = (Rect::from_min_max(screen.min, pos2(c.x - 1.0, screen.max.y)), Rect::from_min_max(pos2(c.x + 1.0, screen.min.y), screen.max));
            crate::ui_kit::hgradient(p, l, PINK, VIOLET);
            crate::ui_kit::hgradient(p, rr, VIOLET, CYAN);
            let mut y = screen.top() + 2.0;
            while y < screen.bottom() {
                p.rect_filled(Rect::from_min_max(pos2(l.left(), y), pos2(l.right(), y + 1.6)), 0.0, Color32::from_black_alpha(120));
                y += 4.0;
            }
            let grid = Stroke::new(0.8, Color32::from_black_alpha(130));
            let mut x = rr.left();
            while x <= rr.right() {
                p.line_segment([pos2(x, rr.top()), pos2(x, rr.bottom())], grid);
                x += 5.0;
            }
            let mut y = rr.top();
            while y <= rr.bottom() {
                p.line_segment([pos2(rr.left(), y), pos2(rr.right(), y)], grid);
                y += 5.0;
            }
        }
        ClubFeature::PictureControls => {
            // Whole pixels, each exactly the same size.
            let k = 6.0;
            let art = ["..XX..", ".XXXX.", "XX..XX", "XXXXXX", "X.XX.X"];
            let o = pos2(c.x - 3.0 * k, c.y - 2.5 * k);
            for (j, row) in art.iter().enumerate() {
                for (i, ch) in row.chars().enumerate().filter(|(_, ch)| *ch == 'X') {
                    let _ = ch;
                    p.rect_filled(Rect::from_min_size(o + vec2(i as f32 * k, j as f32 * k), vec2(k - 0.8, k - 0.8)), 0.0, CYAN);
                }
            }
            for (a, b) in [(screen.left_top(), vec2(1.0, 1.0)), (screen.right_top(), vec2(-1.0, 1.0)), (screen.left_bottom(), vec2(1.0, -1.0)), (screen.right_bottom(), vec2(-1.0, -1.0))] {
                p.line_segment([a, a + vec2(7.0 * b.x, 0.0)], Stroke::new(1.5, PINK));
                p.line_segment([a, a + vec2(0.0, 7.0 * b.y)], Stroke::new(1.5, PINK));
            }
        }
        ClubFeature::SaveSlots => {
            // Twelve slots, the free three lit.
            for n in 0..12 {
                let (i, j) = ((n % 4) as f32, (n / 4) as f32);
                let q = pos2(screen.left() + screen.width() * (i + 0.5) / 4.0, screen.top() + screen.height() * (j + 0.5) / 3.0);
                let b = Rect::from_center_size(q, vec2(10.0, 9.0));
                if n < 3 { p.rect_filled(b, 2.0, MINT); } else { p.rect_filled(b, 2.0, alpha(PINK, 0.75)); }
            }
        }
        ClubFeature::LongRewind => {
            for (dx, a) in [(16.0, 0.25), (8.0, 0.55), (0.0, 1.0)] {
                let o = c + vec2(dx - 8.0, 0.0);
                p.add(egui::Shape::convex_polygon(vec![o + vec2(-9.0, 0.0), o + vec2(3.0, -10.0), o + vec2(3.0, 10.0)], alpha(CYAN, a), Stroke::NONE));
            }
            p.text(pos2(c.x, r.bottom() - 9.0), Align2::CENTER_CENTER, "60 s", FontId::proportional(9.5), PINK);
        }
        ClubFeature::Cheats => {
            for (i, w) in [22.0f32, 30.0, 17.0].iter().enumerate() {
                let y = c.y - 11.0 + i as f32 * 11.0;
                p.rect_filled(Rect::from_min_size(pos2(screen.left(), y - 2.0), vec2(*w, 4.0)), 2.0, alpha(LILAC, 0.8));
                let t = Rect::from_center_size(pos2(screen.right() - 7.0, y), vec2(14.0, 8.0));
                let on = i != 1;
                p.rect_filled(t, 4.0, if on { PINK } else { BOOTH_HI });
                p.circle_filled(pos2(if on { t.right() - 4.0 } else { t.left() + 4.0 }, y), 3.0, CREAM);
            }
        }
        ClubFeature::Capture => {
            p.rect_stroke(screen, CornerRadius::same(5), Stroke::new(1.5, LILAC), StrokeKind::Inside);
            p.circle_stroke(c, 9.0, Stroke::new(1.5, LILAC));
            p.circle_filled(c, 5.5, RED);
        }
    }
}

fn benefit_row(ui: &mut egui::Ui, b: &Benefit) {
    egui::Frame::new().fill(alpha(NAVY, 0.7)).corner_radius(CornerRadius::same(R_CARD)).stroke(Stroke::new(1.0, alpha(LINE, 0.6))).inner_margin(egui::Margin::same(10)).show(ui, |ui| {
        ui.set_width(ui.available_width());
        ui.horizontal(|ui| {
            let (r, _) = ui.allocate_exact_size(vec2(76.0, 52.0), Sense::hover());
            paint_benefit(ui.painter(), r, b.feature);
            ui.add_space(4.0);
            ui.vertical(|ui| {
                ui.spacing_mut().item_spacing.y = 2.0;
                ui.label(RichText::new(tr(b.title)).size(15.0).strong().color(CREAM));
                ui.label(RichText::new(tr(b.club)).size(13.0).color(LILAC));
                ui.label(RichText::new(format!("{}: {}", tr("Free"), tr(b.free))).size(12.0).color(TEXT_FAINT));
            });
        });
    });
}

impl App {
    pub fn club_access(&self) -> Access {
        self.club.access()
    }

    /// A member (in a build that sells the club).
    pub fn club_open(&self) -> bool {
        self.club_access() == Access::Open
    }

    /// Every use of a club feature goes through here. False = do not do it: the club sheet opens where the club is on sale, and nothing
    /// happens where it is not.
    pub fn club_gate(&mut self, _feature: ClubFeature) -> bool {
        match self.club_access() {
            Access::Open => true,
            Access::Absent => false,
            Access::Locked => {
                self.open_club();
                false
            }
        }
    }

    pub fn open_club(&mut self) {
        if self.playing.is_some() && !self.menu.open {
            self.open_menu(); // the game waits while the sheet is read
        }
        self.club.note = None;
        self.club.sheet = true;
    }

    /// Runs once per frame: a membership that starts or ends takes effect in the running game's cheats at once.
    pub fn club_tick(&mut self) {
        if self.club.tick() {
            self.push_cheats();
        }
    }

    /// The Neon Club row in Settings; it opens the sheet. Draws nothing while the club is not on sale.
    pub fn settings_club(&mut self, ui: &mut egui::Ui) {
        if !licence::on_sale() {
            return;
        }
        let (value, sub) = status_text(&self.club.evaluation());
        let mut open = false;
        section(ui, "Neon Club", PINK, None, |ui| {
            open = row(ui, "Neon Club", Some(&sub), &value, true).clicked();
        });
        if open {
            self.open_club();
        }
    }

    /// The club sheet, over whatever is showing.
    pub fn club_sheet(&mut self, ctx: &egui::Context) {
        if !self.club.sheet || !licence::on_sale() {
            self.club.sheet = false;
            return;
        }
        let dir = self.paths.root.clone();
        self.club.poll(&dir);
        if self.club.busy() {
            ctx.request_repaint_after(Duration::from_millis(150));
        }
        let member = self.club_open();
        let e = self.club.evaluation();
        let (value, sub) = status_text(&e);
        let has_key = !self.club.saved.token.is_empty();
        let busy = self.club.busy();
        let (mut use_key, mut refresh, mut remove, mut close, mut buy) = (None::<String>, false, false, false, false);
        let screen = ctx.content_rect();
        let width = (screen.width() - 60.0).clamp(280.0, 560.0);
        let height = (screen.height() - 110.0).clamp(200.0, 760.0);
        let id = egui::Id::NULL.with("club-sheet");
        let frame = egui::Frame::window(&ctx.global_style()).corner_radius(CornerRadius::same(24)).inner_margin(egui::Margin::symmetric(20, 14));
        let modal = egui::Modal::new(id).area(egui::Modal::default_area(id).order(egui::Order::Tooltip)).frame(frame).backdrop_color(Color32::from_black_alpha(170)).show(ctx, |ui| {
            ui.set_width(width);
            ui.horizontal(|ui| {
                neon_text(ui, "Neon Club", 34.0, PINK);
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| close = ui.button(tr("Done")).clicked());
            });
            // The button stays in sight under the list, whatever the window's size.
            let list = if member { height } else { (height - 78.0).max(140.0) };
            egui::ScrollArea::vertical().max_height(list).min_scrolled_height(list).show(ui, |ui| {
                ui.set_width(ui.available_width() - 14.0);
                ui.label(RichText::new(tr(if member { S_THANKS } else { S_INTRO })).color(if member { MINT } else { TEXT_MUTED }));
                ui.add_space(6.0);
                for b in &BENEFITS {
                    benefit_row(ui, b);
                    ui.add_space(4.0);
                }
                ui.add_space(4.0);
                ui.label(RichText::new(tr(S_FREE_HEAD).to_uppercase()).size(11.5).strong().color(MINT));
                ui.label(RichText::new(tr(S_FREE_LINE)).small().color(TEXT_MUTED));
                ui.add_space(8.0);
                if !member {
                    ui.label(RichText::new(tr(S_HAVE_KEY)).size(14.0).color(CREAM));
                }
                ui.horizontal(|ui| {
                    ui.set_min_height(42.0);
                    ui.add(egui::TextEdit::singleline(&mut self.club.key_input).hint_text(tr(S_KEY_HINT)).desired_width((ui.available_width() - 150.0).max(120.0)));
                    if ui.add_enabled(!self.club.key_input.trim().is_empty(), egui::Button::new(tr(S_USE_KEY))).clicked() {
                        use_key = Some(self.club.key_input.trim().to_string());
                    }
                });
                if busy {
                    ui.label(RichText::new(tr(S_CHECKING)).small().color(TEXT_MUTED));
                } else if let Some(n) = &self.club.note {
                    ui.label(RichText::new(n.as_str()).small().color(LILAC));
                }
                row(ui, tr("Status"), Some(sub.as_str()), &value, false);
                if e.rolled_back {
                    ui.label(RichText::new(tr(S_CLOCK)).small().color(TEXT_FAINT));
                }
                if has_key {
                    ui.horizontal(|ui| {
                        ui.set_min_height(42.0);
                        refresh = ui.add_enabled(!busy, egui::Button::new(tr(S_REFRESH))).clicked();
                        remove = ui.add(egui::Button::new(RichText::new(tr(S_REMOVE)).color(RED))).clicked();
                    });
                }
                ui.add_space(6.0);
                ui.label(RichText::new(tr(S_OPTIONAL)).small().color(TEXT_MUTED));
                ui.add_space(4.0);
                ui.label(RichText::new(tr(S_SENDS)).small().color(TEXT_FAINT));
                ui.add_space(6.0);
            });
            if !member {
                ui.add_space(6.0);
                buy = ui.add_sized(vec2(ui.available_width(), 42.0), primary_button(tr(S_BUY))).clicked();
                ui.label(RichText::new(tr(S_BUY_SUB)).small().color(TEXT_MUTED));
            }
        });
        if buy {
            crate::link::open_in_browser(&licence::buy_url());
        }
        if let Some(k) = use_key {
            self.club.use_key(&dir, &k, false);
        }
        if remove {
            self.club.remove(&dir);
        }
        if refresh {
            self.club.start_refresh();
        }
        if member != self.club_open() {
            self.push_cheats();
        }
        if close || modal.backdrop_response.clicked() {
            self.club.sheet = false;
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
        // The benefits too; a loanword ("Cheats") may read the same, so their rows only have to exist.
        for s in BENEFITS.iter().flat_map(|b| [b.title, b.free, b.club]) {
            assert!(crate::i18n::TABLE.iter().any(|(k, t)| *k == s && t.iter().all(|x| !x.is_empty())), "{s} is not translated");
        }
        for &s in ALL_STRINGS {
            for l in [Lang::De, Lang::Es, Lang::Fr, Lang::It, Lang::Ja, Lang::Ko, Lang::PtBr, Lang::ZhHans] {
                assert_ne!(crate::i18n::tr_in(l, s), s, "{s} has no {l:?} text");
            }
        }
    }

    #[test]
    fn the_copy_says_what_the_owner_requires_and_avoids_pressure_and_the_banned_colours() {
        let o = S_OPTIONAL;
        assert_eq!(o, "Paid features are completely optional. Parlor is one of more than 24 apps that one person makes as a hobby project, not as a full-time job. Your support funds new features and the fixes each new device and software update requires. If you find Parlor useful, it is appreciated, and the app keeps working either way.");
        for s in ALL_STRINGS.iter().copied().chain(BENEFITS.iter().flat_map(|b| [b.title, b.free, b.club])) {
            let l = s.to_lowercase();
            for bad in ["limited time", "only today", "hurry", "don't miss", "expires soon", "last chance", "yellow", "gold", "amber", "stays free", "stay free", "always free", "forever"] {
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
        if !licence::on_sale() {
            assert_eq!(c.saved, Saved::default());
            assert_eq!(c.access(), Access::Absent);
        }
        let _ = std::fs::remove_dir_all(d);
    }

    #[test]
    fn the_sheet_lists_every_club_feature_once() {
        let listed: Vec<&str> = BENEFITS.iter().map(|b| b.feature.name()).collect();
        assert_eq!(listed.len(), ClubFeature::ALL.len());
        for f in ClubFeature::ALL {
            assert!(listed.contains(&f.name()), "{}", f.name());
        }
        // The numbers in the copy are the limits the app enforces.
        assert!(BENEFITS[2].free.starts_with(&format!("{} slots", policy::FREE_SLOTS)));
        assert!(BENEFITS[2].club.contains(&format!("{} slots", policy::MEMBER_SLOTS)));
        assert!(BENEFITS[3].free.contains(&format!("{} seconds", policy::FREE_JUMP)));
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
