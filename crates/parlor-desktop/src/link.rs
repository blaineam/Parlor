// SPDX-License-Identifier: AGPL-3.0-or-later
//! `neonparlor://` links, the same ones the Apple app opens. Windows hands the link to the program as its first argument
//! (the package registers the scheme); on Linux the .desktop file does.
//!   neonparlor://seat?c=CODE&s=SECRET   join a friend's remote seat: the seat page opens in the browser, always from the relay.

pub const SCHEME: &str = "neonparlor";
/// The relay that serves the seat page (override with PARLOR_RELAY for a self-hosted one).
pub const DEFAULT_RELAY: &str = "https://tether-relay.wemiller.workers.dev";

fn plain(s: &str) -> bool {
    s.chars().all(|c| c.is_ascii_alphanumeric())
}

fn query(q: &str, name: &str) -> String {
    q.split('&').filter_map(|kv| kv.split_once('=')).find(|(k, _)| *k == name).map(|(_, v)| v.to_string()).unwrap_or_default()
}

/// The seat page for a `neonparlor://seat?c=CODE&s=SECRET` link. Nothing in the link can point the app anywhere but `relay`.
pub fn seat_url(link: &str, relay: &str) -> Option<String> {
    let rest = link.trim().strip_prefix(&format!("{SCHEME}://")).or_else(|| link.trim().strip_prefix(&format!("{}://", SCHEME.to_uppercase())))?;
    let (host, q) = rest.split_once('?').unwrap_or((rest, ""));
    if host.trim_end_matches('/').to_lowercase() != "seat" {
        return None;
    }
    let code = query(q, "c").to_uppercase();
    let secret = query(q, "s");
    if !(4..=8).contains(&code.len()) || !plain(&code) || secret.len() > 32 || !plain(&secret) {
        return None;
    }
    let base = relay.trim_end_matches('/');
    Some(if secret.is_empty() { format!("{base}/seat/?c={code}") } else { format!("{base}/seat/?c={code}#s={secret}") })
}

/// The seat page for anything a person might paste to join a remote seat: the `neonparlor://seat` link, or the `https://.../seat/?c=CODE#s=SECRET`
/// invite a friend shares. Either way the page is rebuilt on `relay` from the code and the secret alone, so a pasted address can never send the
/// app anywhere else.
pub fn seat_from_text(text: &str, relay: &str) -> Option<String> {
    let t = text.trim();
    if t.to_lowercase().starts_with(&format!("{SCHEME}://")) {
        return seat_url(t, relay);
    }
    if !t.starts_with("https://") || !t.contains("/seat/") {
        return None;
    }
    let (before, frag) = t.split_once('#').unwrap_or((t, ""));
    let q = before.split_once('?').map(|x| x.1).unwrap_or("");
    let secret = frag.strip_prefix("s=").unwrap_or("");
    seat_url(&format!("{SCHEME}://seat?c={}&s={}", query(q, "c"), secret), relay)
}

/// The room code in a `neonparlor://room?c=CODE` link (4 to 8 letters and digits), or None.
pub fn room_code(link: &str) -> Option<String> {
    let rest = link.trim().get(SCHEME.len() + 3..)?;
    if !link.trim().to_lowercase().starts_with(&format!("{SCHEME}://")) {
        return None;
    }
    let (host, q) = rest.split_once('?')?;
    if !matches!(host.trim_end_matches('/').to_lowercase().as_str(), "room" | "join") {
        return None;
    }
    let code = query(q, "c").to_uppercase();
    ((4..=8).contains(&code.len()) && plain(&code)).then_some(code)
}

/// What a link asks for.
#[derive(Debug, PartialEq, Eq)]
pub enum Link {
    Seat(String),
    /// `neonparlor://room?c=CODE` (or `join`): a friend's netplay room; the code goes to the join screen.
    Room(String),
    /// A scheme link this build does not know.
    Unsupported,
}

pub fn parse(link: &str) -> Option<Link> {
    if !link.trim().to_lowercase().starts_with(&format!("{SCHEME}://")) {
        return None;
    }
    let relay = std::env::var("PARLOR_RELAY").unwrap_or_else(|_| DEFAULT_RELAY.into());
    if let Some(code) = room_code(link) {
        return Some(Link::Room(code));
    }
    Some(seat_url(link, &relay).map(Link::Seat).unwrap_or(Link::Unsupported))
}

/// Opens an https page in the default browser.
pub fn open_in_browser(url: &str) {
    if !url.starts_with("https://") {
        return;
    }
    let _ = if cfg!(windows) {
        std::process::Command::new("rundll32").args(["url.dll,FileProtocolHandler", url]).spawn()
    } else if cfg!(target_os = "macos") {
        std::process::Command::new("open").arg(url).spawn()
    } else {
        std::process::Command::new("xdg-open").arg(url).spawn()
    };
}

#[cfg(test)]
mod tests {
    use super::*;
    const R: &str = "https://relay.example";
    #[test]
    fn a_seat_link_becomes_the_relays_seat_page() {
        assert_eq!(seat_url("neonparlor://seat?c=abcd&s=SECRET9", R).unwrap(), "https://relay.example/seat/?c=ABCD#s=SECRET9");
        assert_eq!(seat_url("neonparlor://seat?c=ABCD", R).unwrap(), "https://relay.example/seat/?c=ABCD");
    }
    #[test]
    fn nothing_in_a_link_can_redirect_or_inject() {
        for bad in ["neonparlor://seat?c=ABC", "neonparlor://seat?c=ABCDEFGHI", "neonparlor://seat?c=AB%2FCD", "neonparlor://seat?c=ABCD&s=a/b", "neonparlor://other?c=ABCD", "https://evil.example/seat?c=ABCD", "neonparlor://seat?c=ABCD&s=0123456789012345678901234567890123"] {
            assert!(seat_url(bad, R).is_none(), "{bad}");
        }
    }
    #[test]
    fn a_pasted_seat_invite_opens_the_relays_page_and_nothing_else() {
        assert_eq!(seat_from_text("https://tether-relay.wemiller.workers.dev/seat/?c=vc76j#s=275DHRGC", R).unwrap(), "https://relay.example/seat/?c=VC76J#s=275DHRGC");
        assert_eq!(seat_from_text("neonparlor://seat?c=VC76J&s=275DHRGC", R).unwrap(), "https://relay.example/seat/?c=VC76J#s=275DHRGC");
        assert_eq!(seat_from_text("https://evil.example/seat/?c=VC76J", R).unwrap(), "https://relay.example/seat/?c=VC76J", "the host in a pasted address is ignored");
        assert!(seat_from_text("https://evil.example/seat/?c=VC76J#s=a/b", R).is_none());
        assert!(seat_from_text("https://x.example/parlor/?c=VC76J", R).is_none(), "a room invite is not a seat");
        assert!(seat_from_text("VC76J", R).is_none());
    }
    #[test]
    fn room_links_carry_a_code_and_nothing_else() {
        assert_eq!(parse("neonparlor://room?c=abcd2"), Some(Link::Room("ABCD2".into())));
        assert_eq!(parse("neonparlor://join?c=ABCD"), Some(Link::Room("ABCD".into())));
        assert_eq!(parse("neonparlor://room?c=AB/CD"), Some(Link::Unsupported));
        assert_eq!(parse("neonparlor://room?c=AB"), Some(Link::Unsupported));
    }
    #[test]
    fn other_neonparlor_links_are_recognised_but_not_acted_on() {
        assert_eq!(parse("neonparlor://elsewhere?c=ABCD"), Some(Link::Unsupported));
        assert_eq!(parse("/some/file.nes"), None);
    }
}
