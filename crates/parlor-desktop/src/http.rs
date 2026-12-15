// SPDX-License-Identifier: AGPL-3.0-or-later
//! Blocking HTTPS for the few things the app asks the internet for, always on a worker thread and always because the player
//! asked (cheat database lookups, RetroAchievements). TLS is rustls with the bundled web roots.
use std::time::Duration;

fn agent() -> ureq::Agent {
    agent_for(15)
}

fn agent_for(secs: u64) -> ureq::Agent {
    ureq::Agent::config_builder()
        .tls_config(ureq::tls::TlsConfig::builder().provider(ureq::tls::TlsProvider::Rustls).build())
        .timeout_global(Some(Duration::from_secs(secs)))
        .http_status_as_error(false)
        .build()
        .into()
}

/// (status, body). An unreachable host is `Err`.
pub fn get(url: &str, user_agent: &str) -> Result<(u16, Vec<u8>), String> {
    let mut r = agent().get(url).header("User-Agent", user_agent).call().map_err(|e| e.to_string())?;
    let status = r.status().as_u16();
    let body = r.body_mut().with_config().limit(8 << 20).read_to_vec().map_err(|e| e.to_string())?;
    Ok((status, body))
}

/// A larger download (a game database list), with a longer time allowance and a size limit in bytes.
pub fn get_big(url: &str, user_agent: &str, limit: u64, secs: u64) -> Result<(u16, Vec<u8>), String> {
    let mut r = agent_for(secs).get(url).header("User-Agent", user_agent).call().map_err(|e| e.to_string())?;
    let status = r.status().as_u16();
    let body = r.body_mut().with_config().limit(limit).read_to_vec().map_err(|e| e.to_string())?;
    Ok((status, body))
}

/// POSTs an already form-encoded body (RetroAchievements' own request strings).
pub fn post_raw(url: &str, user_agent: &str, body: &str) -> Result<(u16, Vec<u8>), String> {
    let mut r = agent().post(url).header("User-Agent", user_agent).header("Content-Type", "application/x-www-form-urlencoded").send(body).map_err(|e| e.to_string())?;
    let status = r.status().as_u16();
    let b = r.body_mut().with_config().limit(8 << 20).read_to_vec().map_err(|e| e.to_string())?;
    Ok((status, b))
}

/// POSTs a JSON body with a bearer token (the one request the Neon Club "Refresh license" button makes, club.rs).
pub fn post_json_bearer(url: &str, user_agent: &str, bearer: &str, body: &str) -> Result<(u16, Vec<u8>), String> {
    let mut r = agent()
        .post(url)
        .header("User-Agent", user_agent)
        .header("Authorization", format!("Bearer {bearer}"))
        .header("Content-Type", "application/json")
        .send(body)
        .map_err(|e| e.to_string())?;
    let status = r.status().as_u16();
    let b = r.body_mut().with_config().limit(1 << 20).read_to_vec().map_err(|e| e.to_string())?;
    Ok((status, b))
}

/// Percent-encodes everything but the unreserved characters.
pub fn encode(s: &str) -> String {
    let mut o = String::with_capacity(s.len() * 3);
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'.' | b'_' | b'~') {
            o.push(b as char);
        } else {
            o.push_str(&format!("%{b:02X}"));
        }
    }
    o
}

#[cfg(test)]
mod tests {
    #[test]
    fn encodes_names_the_way_the_database_wants() {
        assert_eq!(super::encode("Super Mario Land (World).cht"), "Super%20Mario%20Land%20%28World%29.cht");
        assert_eq!(super::encode("A&B"), "A%26B");
    }
}
