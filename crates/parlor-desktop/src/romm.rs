// SPDX-License-Identifier: AGPL-3.0-or-later
//! RomM as a library source (docs/ROMM.md): the owner's own RomM server, spoken to directly. Nothing here talks to any Parlor server.
//!
//! This file has no window code. It holds the address rules, the decoding of RomM's JSON, the platform table, and a blocking client
//! (OAuth2 password grant, then Bearer) that always runs on a worker thread. The password is only ever sent in the one request to
//! `/api/token`; the tokens live in memory for the run.
use serde_json::Value;
use std::collections::HashMap;
use std::io::{Read, Write};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

pub const PAGE_SIZE: u32 = 100;
pub const SCOPES: &str = "me.read roms.read platforms.read";

// ---------------------------------------------------------------- address

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum AddressError {
    Empty,
    Invalid,
    UnsupportedScheme,
    CredentialsInUrl,
    /// Plain http to a host that is not on the owner's own network.
    PlainHttp(String),
}

/// Where plain `http://` is acceptable: only addresses on the owner's own network. Anything on the open internet needs https, so a
/// password never crosses it in clear text. Desktop has no platform gate, so this app-level rule is the whole policy.
pub fn allows_plain_http(raw_host: &str) -> bool {
    let host = raw_host.to_lowercase();
    let host = host.trim_matches(|c| c == '[' || c == ']');
    if host.is_empty() {
        return false;
    }
    if host == "localhost" {
        return true;
    }
    if let Some(a) = ipv4(host) {
        return match a {
            [10, ..] | [127, ..] => true,
            [192, 168, ..] | [169, 254, ..] => true,
            [172, b, ..] => (16..=31).contains(&b),
            [100, b, ..] => (64..=127).contains(&b), // Tailscale / carrier-grade NAT range
            _ => false,
        };
    }
    if host.contains(':') {
        return host == "::1" || host.starts_with("fc") || host.starts_with("fd") || host.starts_with("fe80");
    }
    if !host.contains('.') {
        return true; // a bare name such as `nas`
    }
    ["local", "lan", "home.arpa", "internal", "localdomain", "ts.net"].iter().any(|s| host.ends_with(&format!(".{s}")))
}

fn ipv4(s: &str) -> Option<[u8; 4]> {
    let p: Vec<&str> = s.split('.').collect();
    if p.len() != 4 {
        return None;
    }
    let mut out = [0u8; 4];
    for (i, x) in p.iter().enumerate() {
        let n: u8 = x.parse().ok()?;
        if n.to_string() != *x {
            return None;
        }
        out[i] = n;
    }
    Some(out)
}

/// A validated RomM server address: scheme, host, port and the sub-path of a reverse proxy.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Address {
    pub secure: bool,
    pub host: String,
    pub port: Option<u16>,
    /// `""` or `/romm`: no trailing slash and no `/api`.
    pub path: String,
}

impl Address {
    pub fn parse(text: &str) -> Result<Address, AddressError> {
        let mut t = text.trim().to_string();
        if t.is_empty() {
            return Err(AddressError::Empty);
        }
        if !t.contains("://") {
            t = format!("https://{t}");
        }
        let (scheme, rest) = t.split_once("://").ok_or(AddressError::Invalid)?;
        let scheme = scheme.to_lowercase();
        if scheme != "http" && scheme != "https" {
            return Err(AddressError::UnsupportedScheme);
        }
        let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
        let (authority, tail) = rest.split_at(end);
        if authority.contains('@') {
            return Err(AddressError::CredentialsInUrl);
        }
        let (host, port) = split_host_port(authority)?;
        if host.is_empty() || !host.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '.' | '_' | ':')) {
            return Err(AddressError::Invalid);
        }
        let secure = scheme == "https";
        if !secure && !allows_plain_http(&host) {
            return Err(AddressError::PlainHttp(host));
        }
        let mut path = tail.split(['?', '#']).next().unwrap_or("").trim_end_matches('/').to_string();
        if path.ends_with("/api") {
            path.truncate(path.len() - 4);
        }
        if path.chars().any(|c| c.is_whitespace() || c.is_control()) {
            return Err(AddressError::Invalid);
        }
        let port = port.filter(|p| *p != if secure { 443 } else { 80 });
        Ok(Address { secure, host: host.to_lowercase(), port, path })
    }

    fn host_text(&self) -> String {
        if self.host.contains(':') {
            format!("[{}]", self.host)
        } else {
            self.host.clone()
        }
    }

    /// `https://host:port/subpath`, no trailing slash.
    pub fn base(&self) -> String {
        let port = self.port.map(|p| format!(":{p}")).unwrap_or_default();
        format!("{}://{}{}{}", if self.secure { "https" } else { "http" }, self.host_text(), port, self.path)
    }

    /// Short, password-free text for lists.
    pub fn display(&self) -> String {
        let port = self.port.map(|p| format!(":{p}")).unwrap_or_default();
        format!("{}{}{}", self.host_text(), port, self.path)
    }

    /// `<base>/api/<path>` with query parameters; each path segment is percent-encoded.
    pub fn api(&self, path: &str, query: &[(String, String)]) -> String {
        let mut u = format!("{}/api", self.base());
        for seg in path.split('/').filter(|s| !s.is_empty()) {
            u.push('/');
            u.push_str(&crate::http::encode(seg));
        }
        if !query.is_empty() {
            let q: Vec<String> = query.iter().map(|(k, v)| format!("{}={}", crate::http::encode(k), crate::http::encode(v))).collect();
            u.push('?');
            u.push_str(&q.join("&"));
        }
        u
    }

    /// `<base>/api/<path>/<name>` where `name` (a game's file name) is one path segment, never split on `/`.
    pub fn api_name(&self, path: &str, name: &str) -> String {
        format!("{}/{}", self.api(path, &[]), crate::http::encode(name))
    }

    /// A server-relative path such as `/assets/romm/resources/...?ts=2026-01-01 10:00:00` as a URL on **this server only**. An absolute
    /// URL (a metadata provider's own image host) is refused: Parlor never fetches third-party images.
    pub fn resolve(&self, server_path: &str) -> Option<String> {
        let s = server_path.trim();
        if s.is_empty() || !s.starts_with('/') || s.starts_with("//") {
            return None;
        }
        let (rel, q) = match s.split_once('?') {
            Some((a, b)) => (a, Some(b)),
            None => (s, None),
        };
        let mut u = self.base();
        for seg in rel.split('/').filter(|x| !x.is_empty()) {
            u.push('/');
            u.push_str(&crate::http::encode(seg));
        }
        if let Some(q) = q {
            u.push('?');
            u.push_str(&q.replace(' ', "%20"));
        }
        Some(u)
    }
}

fn split_host_port(authority: &str) -> Result<(String, Option<u16>), AddressError> {
    if let Some(r) = authority.strip_prefix('[') {
        let (h, after) = r.split_once(']').ok_or(AddressError::Invalid)?;
        let port = match after.strip_prefix(':') {
            Some(p) => Some(p.parse::<u16>().map_err(|_| AddressError::Invalid)?),
            None if after.is_empty() => None,
            None => return Err(AddressError::Invalid),
        };
        return Ok((h.to_string(), port));
    }
    match authority.matches(':').count() {
        0 => Ok((authority.to_string(), None)),
        1 => {
            let (h, p) = authority.split_once(':').unwrap();
            Ok((h.to_string(), Some(p.parse::<u16>().map_err(|_| AddressError::Invalid)?)))
        }
        _ => Err(AddressError::Invalid),
    }
}

// ---------------------------------------------------------------- models

#[derive(Debug, Clone, PartialEq)]
pub struct Token {
    pub access: String,
    pub refresh: Option<String>,
    pub expires_secs: u64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Platform {
    pub id: i64,
    pub slug: String,
    pub name: String,
    pub custom_name: Option<String>,
    pub rom_count: i64,
    pub missing_from_fs: bool,
}

impl Platform {
    pub fn display_name(&self) -> &str {
        self.custom_name.as_deref().filter(|s| !s.trim().is_empty()).unwrap_or(&self.name)
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct RomFile {
    pub id: i64,
    pub file_name: String,
    pub size: u64,
    pub missing: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Rom {
    pub id: i64,
    pub name: Option<String>,
    pub fs_name: String,
    pub fs_name_no_ext: String,
    pub fs_size: u64,
    pub platform_id: i64,
    pub platform_slug: String,
    pub platform_name: String,
    pub summary: String,
    pub cover_small: String,
    pub cover_large: String,
    pub regions: Vec<String>,
    pub genres: Vec<String>,
    pub companies: Vec<String>,
    pub first_release: Option<i64>,
    pub files: Vec<RomFile>,
    pub has_file_on_disk: bool,
    pub is_physical: bool,
    pub is_metadata_only: bool,
    pub missing_from_fs: bool,
}

impl Rom {
    /// Nothing to download: a physical-only entry, a metadata-only entry, or a file the server lost.
    pub fn is_downloadable(&self) -> bool {
        self.has_file_on_disk && !self.is_physical && !self.is_metadata_only && !self.missing_from_fs
    }
    pub fn title(&self) -> String {
        match self.name.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
            Some(n) => n.to_string(),
            None if !self.fs_name_no_ext.is_empty() => self.fs_name_no_ext.clone(),
            None => self.fs_name.clone(),
        }
    }
    /// RomM streams a zip when the game has more than one file (or a folder of files); one file is served as it is.
    pub fn downloads_as_zip(&self) -> bool {
        self.files.iter().filter(|f| !f.missing).count() > 1
    }
    pub fn size_bytes(&self) -> u64 {
        let s: u64 = self.files.iter().filter(|f| !f.missing).map(|f| f.size).sum();
        if s > 0 {
            s
        } else {
            self.fs_size
        }
    }
    /// The `{file_name}` path segment of `/api/roms/{id}/content/{file_name}`.
    pub fn content_path_name(&self) -> String {
        if self.downloads_as_zip() && !self.fs_name_no_ext.is_empty() {
            self.fs_name_no_ext.clone()
        } else if self.downloads_as_zip() {
            self.fs_name.clone()
        } else {
            self.fs_name.clone()
        }
    }
    /// The file name Parlor saves the download under: one clean path component, never a path from the server.
    pub fn download_file_name(&self) -> String {
        let n = if self.downloads_as_zip() { format!("{}.zip", self.content_path_name()) } else { self.fs_name.clone() };
        safe_name(if n.is_empty() { format!("romm-{}", self.id) } else { n }.as_str())
    }
    /// The link kept on the downloaded game (`Game.source_url`), so a second tap finds it again instead of downloading twice.
    pub fn library_key(&self, server_tag: &str) -> String {
        format!("romm:{server_tag}:{}", self.id)
    }
    /// Year of first release. RomM sends Unix seconds; a number too big to be seconds is taken as milliseconds.
    pub fn release_year(&self) -> Option<i32> {
        let mut t = self.first_release?;
        if t == 0 {
            return None;
        }
        if t.abs() > 100_000_000_000 {
            t /= 1000;
        }
        let y = year_from_unix(t);
        (1950..=2100).contains(&y).then_some(y)
    }
}

/// The calendar year (UTC) of a Unix time in seconds (Howard Hinnant's civil-from-days).
pub fn year_from_unix(secs: i64) -> i32 {
    let z = secs.div_euclid(86_400) + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (y + if m <= 2 { 1 } else { 0 }) as i32
}

#[derive(Debug, Clone, PartialEq)]
pub struct Page {
    pub items: Vec<Rom>,
    pub total: Option<i64>,
    pub limit: i64,
    pub offset: i64,
}

/// A file name that is one clean path component: no separators, no control characters, no leading dots.
pub fn safe_name(s: &str) -> String {
    let t: String = s.chars().map(|c| if matches!(c, '/' | '\\' | ':') { '-' } else { c }).filter(|c| !c.is_control()).collect();
    let t = t.trim_matches(|c| c == '.' || c == ' ').to_string();
    if t.is_empty() {
        "download".into()
    } else {
        t.chars().take(180).collect()
    }
}

/// A short stable id for a server address (FNV-1a, 8 hex), the middle part of a game's link.
pub fn server_tag(address: &str) -> String {
    let mut h: u32 = 2_166_136_261;
    for b in address.to_lowercase().bytes() {
        h = (h ^ b as u32).wrapping_mul(16_777_619);
    }
    format!("{h:08x}")
}

fn str_of(v: &Value, k: &str) -> String {
    v.get(k).and_then(Value::as_str).unwrap_or("").to_string()
}

fn strings_of(v: Option<&Value>) -> Vec<String> {
    v.and_then(Value::as_array).map(|a| a.iter().filter_map(Value::as_str).filter(|s| !s.is_empty()).map(String::from).collect()).unwrap_or_default()
}

pub fn parse_token(text: &str) -> Option<Token> {
    let v: Value = serde_json::from_str(text).ok()?;
    Some(Token {
        access: v.get("access_token")?.as_str()?.to_string(),
        refresh: v.get("refresh_token").and_then(Value::as_str).filter(|s| !s.is_empty()).map(String::from),
        expires_secs: v.get("expires").and_then(Value::as_u64).unwrap_or(900),
    })
}

/// `GET /api/heartbeat`: the server version, or None when the answer is not RomM's.
pub fn parse_version(text: &str) -> Option<String> {
    let v: Value = serde_json::from_str(text).ok()?;
    Some(v.get("SYSTEM")?.get("VERSION")?.as_str()?.to_string())
}

pub fn parse_platforms(text: &str) -> Option<Vec<Platform>> {
    let v: Value = serde_json::from_str(text).ok()?;
    v.as_array()?
        .iter()
        .map(|o| {
            let slug = str_of(o, "slug");
            let name = str_of(o, "name");
            Some(Platform {
                id: o.get("id")?.as_i64()?,
                name: if name.is_empty() { slug.clone() } else { name },
                slug,
                custom_name: o.get("custom_name").and_then(Value::as_str).filter(|s| !s.is_empty()).map(String::from),
                rom_count: o.get("rom_count").and_then(Value::as_i64).unwrap_or(0),
                missing_from_fs: o.get("missing_from_fs").and_then(Value::as_bool).unwrap_or(false),
            })
        })
        .collect()
}

fn parse_rom(o: &Value) -> Option<Rom> {
    let m = o.get("metadatum").filter(|m| m.is_object());
    let files = o
        .get("files")
        .and_then(Value::as_array)
        .map(|a| {
            a.iter()
                .filter_map(|f| {
                    Some(RomFile {
                        id: f.get("id")?.as_i64()?,
                        file_name: str_of(f, "file_name"),
                        size: f.get("file_size_bytes").and_then(Value::as_u64).unwrap_or(0),
                        missing: f.get("missing_from_fs").and_then(Value::as_bool).unwrap_or(false),
                    })
                })
                .collect()
        })
        .unwrap_or_default();
    let flag = |k: &str, d: bool| o.get(k).and_then(Value::as_bool).unwrap_or(d);
    Some(Rom {
        id: o.get("id")?.as_i64()?,
        name: o.get("name").and_then(Value::as_str).map(String::from),
        fs_name: str_of(o, "fs_name"),
        fs_name_no_ext: str_of(o, "fs_name_no_ext"),
        fs_size: o.get("fs_size_bytes").and_then(Value::as_u64).unwrap_or(0),
        platform_id: o.get("platform_id").and_then(Value::as_i64).unwrap_or(0),
        platform_slug: str_of(o, "platform_slug"),
        platform_name: str_of(o, "platform_display_name"),
        summary: str_of(o, "summary"),
        cover_small: str_of(o, "path_cover_small"),
        cover_large: str_of(o, "path_cover_large"),
        regions: strings_of(o.get("regions")),
        genres: strings_of(m.and_then(|m| m.get("genres"))),
        companies: strings_of(m.and_then(|m| m.get("companies"))),
        first_release: m.and_then(|m| m.get("first_release_date")).and_then(Value::as_i64),
        files,
        has_file_on_disk: flag("has_file_on_disk", true),
        is_physical: flag("is_physical", false),
        is_metadata_only: flag("is_metadata_only", false),
        missing_from_fs: flag("missing_from_fs", false),
    })
}

pub fn parse_page(text: &str) -> Option<Page> {
    let v: Value = serde_json::from_str(text).ok()?;
    let items: Vec<Rom> = v.get("items")?.as_array()?.iter().filter_map(parse_rom).collect();
    Some(Page { total: v.get("total").and_then(Value::as_i64), limit: v.get("limit").and_then(Value::as_i64).unwrap_or(items.len() as i64), offset: v.get("offset").and_then(Value::as_i64).unwrap_or(0), items })
}

/// The list request: `group_by_meta_id` shows one entry per game; the index sidecars are off (they list every matching id and cost the
/// server); `with_files` is on so multi-file games are known; the total is asked for on the first page only.
pub fn roms_query(platform: Option<i64>, search: &str, offset: u32, first_page: bool) -> Vec<(String, String)> {
    let mut q: Vec<(String, String)> = vec![];
    if let Some(p) = platform {
        q.push(("platform_ids".into(), p.to_string()));
    }
    let s = search.trim();
    if !s.is_empty() {
        q.push(("search_term".into(), s.into()));
    }
    for (k, v) in [("order_by", "name"), ("order_dir", "asc"), ("group_by_meta_id", "true"), ("with_files", "true"), ("with_char_index", "false"), ("with_rom_id_index", "false"), ("with_provider_metadata", "false")] {
        q.push((k.into(), v.into()));
    }
    q.push(("with_total".into(), first_page.to_string()));
    q.push(("limit".into(), PAGE_SIZE.to_string()));
    q.push(("offset".into(), offset.to_string()));
    q
}

// ---------------------------------------------------------------- platform table

fn table() -> &'static HashMap<String, String> {
    static T: OnceLock<HashMap<String, String>> = OnceLock::new();
    T.get_or_init(|| {
        let v: Value = serde_json::from_str(include_str!("../../../data/romm-platforms.json")).unwrap_or(Value::Null);
        v.get("slugs").and_then(Value::as_object).map(|o| o.iter().filter_map(|(k, v)| Some((k.to_lowercase(), v.as_str()?.to_string()))).collect()).unwrap_or_default()
    })
}

/// RomM platform slug to Parlor system id, from the shared `data/romm-platforms.json`. A platform not in it is hidden: Parlor cannot run it.
pub fn system_id(slug: &str) -> Option<&'static str> {
    table().get(&slug.to_lowercase()).map(String::as_str)
}

/// The platforms the library shows: runnable ones, with games, in name order.
pub fn runnable(all: &[Platform]) -> Vec<Platform> {
    let mut v: Vec<Platform> = all.iter().filter(|p| system_id(&p.slug).is_some() && !p.missing_from_fs && p.rom_count > 0).cloned().collect();
    v.sort_by_key(|p| p.display_name().to_lowercase());
    v
}

// ---------------------------------------------------------------- client

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RommError {
    NotRomm,
    Unreachable(String),
    BadCredentials,
    AccountDisabled,
    Forbidden,
    NoFile,
    Server(u16),
    BadResponse,
    Cancelled,
}

struct TokState {
    access: String,
    refresh: Option<String>,
    valid_until: Instant,
}

/// One RomM server, one account. Cloneable so cover and download threads share the same sign-in.
#[derive(Clone)]
pub struct Client {
    pub address: Address,
    user: String,
    pass: String,
    tok: Arc<Mutex<Option<TokState>>>,
}

type Resp = ureq::http::Response<ureq::Body>;

/// No cookies, no cache. Redirects are not followed: a redirect could carry the Bearer token to another host, so the owner is asked
/// to type the address the server really answers on.
fn agent(total_secs: Option<u64>) -> ureq::Agent {
    let b = ureq::Agent::config_builder()
        .tls_config(ureq::tls::TlsConfig::builder().provider(ureq::tls::TlsProvider::Rustls).build())
        .max_redirects(0)
        .max_redirects_will_error(false)
        .http_status_as_error(false)
        .timeout_connect(Some(Duration::from_secs(15)));
    let b = if let Some(s) = total_secs { b.timeout_global(Some(Duration::from_secs(s))) } else { b };
    b.build().into()
}

fn io_err(e: impl ToString) -> RommError {
    RommError::Unreachable(e.to_string())
}

impl Client {
    pub fn new(address: Address, user: &str, pass: &str) -> Client {
        Client { address, user: user.into(), pass: pass.into(), tok: Arc::new(Mutex::new(None)) }
    }

    pub fn tag(&self) -> String {
        server_tag(&self.address.base())
    }

    fn read_text(r: &mut Resp) -> String {
        r.body_mut().with_config().limit(32 << 20).lossy_utf8(true).read_to_string().unwrap_or_default()
    }

    /// No auth: is this a RomM server? Returns its version.
    pub fn heartbeat(&self) -> Result<String, RommError> {
        let mut r = agent(Some(20)).get(&self.address.api("heartbeat", &[])).header("Accept", "application/json").call().map_err(io_err)?;
        let code = r.status().as_u16();
        if code == 404 {
            return Err(RommError::NotRomm);
        }
        if !(200..300).contains(&code) {
            return Err(RommError::Server(code));
        }
        parse_version(&Self::read_text(&mut r)).ok_or(RommError::NotRomm)
    }

    fn token_call(&self, body: String) -> Result<Resp, RommError> {
        agent(Some(30))
            .post(&self.address.api("token", &[]))
            .header("Accept", "application/json")
            .header("Content-Type", "application/x-www-form-urlencoded")
            .send(body)
            .map_err(io_err)
    }

    fn store(&self, t: Token) {
        let secs = t.expires_secs.max(60) - 30;
        *self.tok.lock().unwrap() = Some(TokState { access: t.access, refresh: t.refresh, valid_until: Instant::now() + Duration::from_secs(secs) });
    }

    /// The password grant (docs/ROMM.md, "Authentication"): the only request that carries the password.
    pub fn sign_in(&self) -> Result<(), RommError> {
        use crate::http::encode as e;
        let body = format!("grant_type=password&username={}&password={}&scope={}", e(&self.user), e(&self.pass), e(SCOPES));
        let mut r = self.token_call(body)?;
        match r.status().as_u16() {
            200 => {
                let t = parse_token(&Self::read_text(&mut r)).ok_or(RommError::BadResponse)?;
                self.store(t);
                Ok(())
            }
            401 => Err(RommError::BadCredentials),
            403 => Err(RommError::AccountDisabled),
            404 | 405 => Err(RommError::NotRomm),
            c => Err(RommError::Server(c)),
        }
    }

    fn refresh(&self) -> bool {
        let Some(rt) = self.tok.lock().unwrap().as_ref().and_then(|t| t.refresh.clone()) else { return false };
        let Ok(mut r) = self.token_call(format!("grant_type=refresh_token&refresh_token={}", crate::http::encode(&rt))) else { return false };
        if r.status().as_u16() != 200 {
            return false;
        }
        match parse_token(&Self::read_text(&mut r)) {
            Some(t) => {
                self.store(t);
                true
            }
            None => false,
        }
    }

    fn ensure_token(&self) -> Result<(), RommError> {
        let state = self.tok.lock().unwrap().as_ref().map(|t| t.valid_until > Instant::now());
        match state {
            Some(true) => Ok(()),
            Some(false) if self.refresh() => Ok(()),
            _ => self.sign_in(),
        }
    }

    fn authed_get(&self, url: &str, accept: &str, secs: Option<u64>) -> Result<Resp, RommError> {
        let go = |this: &Client| -> Result<Resp, RommError> {
            let bearer = this.tok.lock().unwrap().as_ref().map(|t| t.access.clone()).unwrap_or_default();
            agent(secs).get(url).header("Accept", accept).header("Authorization", format!("Bearer {bearer}")).call().map_err(io_err)
        };
        self.ensure_token()?;
        let mut r = go(self)?;
        if r.status().as_u16() == 401 {
            // The server no longer likes the token: sign in once more, then try once more.
            *self.tok.lock().unwrap() = None;
            self.ensure_token()?;
            r = go(self)?;
        }
        match r.status().as_u16() {
            200..=299 => Ok(r),
            401 => Err(RommError::BadCredentials),
            403 => Err(RommError::Forbidden),
            404 => Err(RommError::NoFile),
            c => Err(RommError::Server(c)),
        }
    }

    pub fn platforms(&self) -> Result<Vec<Platform>, RommError> {
        let mut r = self.authed_get(&self.address.api("platforms", &[]), "application/json", Some(60))?;
        parse_platforms(&Self::read_text(&mut r)).ok_or(RommError::BadResponse)
    }

    pub fn roms(&self, platform: Option<i64>, search: &str, offset: u32) -> Result<Page, RommError> {
        let url = self.address.api("roms", &roms_query(platform, search, offset, offset == 0));
        let mut r = self.authed_get(&url, "application/json", Some(120))?;
        parse_page(&Self::read_text(&mut r)).ok_or(RommError::BadResponse)
    }

    /// A cover from this server only ([`Address::resolve`] refuses anything else). None when there is none.
    pub fn cover(&self, server_path: &str) -> Option<Vec<u8>> {
        let url = self.address.resolve(server_path)?;
        let mut r = self.authed_get(&url, "image/*", Some(60)).ok()?;
        let b = r.body_mut().with_config().limit(16 << 20).read_to_vec().ok()?;
        (!b.is_empty()).then_some(b)
    }

    /// Downloads one game into `dir` and returns the file (a zip for multi-file games). `progress` gets 0..1, or -1 when the size is unknown.
    pub fn download(&self, rom: &Rom, dir: &std::path::Path, cancel: &AtomicBool, progress: &dyn Fn(f32)) -> Result<std::path::PathBuf, RommError> {
        if !rom.is_downloadable() {
            return Err(RommError::NoFile);
        }
        std::fs::create_dir_all(dir).map_err(io_err)?;
        let name = rom.download_file_name();
        let (dest, part) = (dir.join(&name), dir.join(format!("{name}.part")));
        let url = self.address.api_name(&format!("roms/{}/content", rom.id), &rom.content_path_name());
        let mut r = self.authed_get(&url, "*/*", None)?;
        let html = r.headers().get("content-type").and_then(|v| v.to_str().ok()).map(|s| s.to_lowercase().starts_with("text/html")).unwrap_or(false);
        if html {
            return Err(RommError::BadResponse);
        }
        let total = r.body().content_length();
        let mut reader = r.body_mut().as_reader();
        let mut out = std::fs::File::create(&part).map_err(io_err)?;
        let (mut buf, mut done) = (vec![0u8; 1 << 16], 0u64);
        let result = loop {
            if cancel.load(Ordering::Relaxed) {
                break Err(RommError::Cancelled);
            }
            match reader.read(&mut buf) {
                Ok(0) => break Ok(()),
                Ok(n) => {
                    if let Err(e) = out.write_all(&buf[..n]) {
                        break Err(io_err(e));
                    }
                    done += n as u64;
                    progress(match total {
                        Some(t) if t > 0 => (done as f32 / t as f32).min(1.0),
                        _ => -1.0,
                    });
                }
                Err(e) => break Err(io_err(e)),
            }
        };
        drop(out);
        match result {
            Ok(()) => {
                std::fs::rename(&part, &dest).map_err(io_err)?;
                Ok(dest)
            }
            Err(e) => {
                let _ = std::fs::remove_file(&part);
                Err(e)
            }
        }
    }
}

// ---------------------------------------------------------------- the owner's password

const SERVICE: &str = "parlor.romm";

/// The password lives in the OS credential store, one entry per server address. It is never written to a file and never synced.
pub fn save_password(address_base: &str, pass: &str) -> Result<(), String> {
    keyring::Entry::new(SERVICE, address_base).and_then(|e| e.set_password(pass)).map_err(|e| e.to_string())
}
pub fn load_password(address_base: &str) -> Option<String> {
    keyring::Entry::new(SERVICE, address_base).ok()?.get_password().ok()
}
pub fn delete_password(address_base: &str) {
    if let Ok(e) = keyring::Entry::new(SERVICE, address_base) {
        let _ = e.delete_credential();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{BufRead, BufReader};
    use std::net::TcpListener;

    /// JSON written by hand from RomM's own response schemas (backend/endpoints/responses/*.py); the same shapes the Apple and Android tests use.
    const HEARTBEAT: &str = r#"{"SYSTEM":{"VERSION":"2.3.1","SHOW_SETUP_WIZARD":false},"METADATA_SOURCES":{"ANY_SOURCE_ENABLED":true}}"#;
    const TOKEN: &str = r#"{"access_token":"AT-1","refresh_token":"RT-1","token_type":"bearer","expires":900,"refresh_expires":604800}"#;
    const TOKEN2: &str = r#"{"access_token":"AT-2","refresh_token":"RT-2","token_type":"bearer","expires":900,"refresh_expires":604800}"#;
    const PLATFORMS: &str = r#"[
      {"id":1,"slug":"snes","fs_slug":"snes","name":"Super Nintendo Entertainment System","custom_name":null,"rom_count":3,"is_unidentified":false,"missing_from_fs":false,"firmware":[]},
      {"id":2,"slug":"psx","fs_slug":"PS1","name":"PlayStation","custom_name":"PS One","rom_count":2,"missing_from_fs":false},
      {"id":3,"slug":"dc","fs_slug":"dc","name":"Dreamcast","custom_name":null,"rom_count":9,"missing_from_fs":false},
      {"id":4,"slug":"gba","fs_slug":"gba","name":"Game Boy Advance","custom_name":null,"rom_count":0,"missing_from_fs":false},
      {"id":5,"slug":"nes","fs_slug":"nes","name":"Nintendo Entertainment System","custom_name":null,"rom_count":4,"missing_from_fs":true},
      {"id":6,"slug":"gb","fs_slug":"gb","name":"Game Boy","custom_name":null,"rom_count":1,"missing_from_fs":false}
    ]"#;
    const ROMS_PAGE: &str = r#"{"items":[
      {"id":101,"name":"Super Mario World","fs_name":"Super Mario World (USA).sfc","fs_name_no_tags":"Super Mario World","fs_name_no_ext":"Super Mario World (USA)","fs_extension":"sfc","fs_size_bytes":524288,
       "platform_id":1,"platform_slug":"snes","platform_display_name":"Super Nintendo Entertainment System","summary":"Mario rides Yoshi.",
       "path_cover_small":"/assets/romm/resources/roms/1/101/cover/small.webp?ts=2026-01-01 10:00:00","path_cover_large":"/assets/romm/resources/roms/1/101/cover/big.webp?ts=2026-01-01 10:00:00","url_cover":"https://images.igdb.com/x.jpg",
       "regions":["USA"],"languages":["en"],"metadatum":{"genres":["Platform"],"companies":["Nintendo"],"first_release_date":657158400,"average_rating":91.2,"player_count":"1-2"},
       "has_simple_single_file":true,"has_nested_single_file":false,"has_multiple_files":false,"has_file_on_disk":true,"is_physical":false,"is_metadata_only":false,"missing_from_fs":false,
       "files":[{"id":5001,"rom_id":101,"file_name":"Super Mario World (USA).sfc","file_size_bytes":524288,"missing_from_fs":false}]},
      {"id":102,"name":"Final Fantasy VII","fs_name":"Final Fantasy VII (USA)","fs_name_no_ext":"Final Fantasy VII (USA)","fs_extension":"","fs_size_bytes":2000000000,
       "platform_id":2,"platform_slug":"psx","platform_display_name":"PS One","summary":"","path_cover_small":"","path_cover_large":"",
       "metadatum":{"genres":["RPG"],"first_release_date":852076800000},"has_multiple_files":true,"has_file_on_disk":true,
       "files":[{"id":5002,"file_name":"FF7 (Disc 1).cue","file_size_bytes":100},{"id":5003,"file_name":"FF7 (Disc 1).bin","file_size_bytes":700000000},{"id":5004,"file_name":"FF7 (Disc 2).cue","file_size_bytes":100},{"id":5005,"file_name":"FF7 (Disc 2).bin","file_size_bytes":700000000}]},
      {"id":103,"name":null,"fs_name":"Mystery.sfc","fs_name_no_ext":"Mystery","platform_id":1,"platform_slug":"snes","has_file_on_disk":true,"files":[]},
      {"id":104,"name":"Box Only","fs_name":"Box Only","fs_name_no_ext":"Box Only","platform_id":1,"platform_slug":"snes","has_file_on_disk":false,"is_physical":true}
    ],"total":4,"limit":100,"offset":0,"char_index":{},"rom_id_index":[]}"#;

    fn rom(id: i64) -> Rom {
        parse_page(ROMS_PAGE).unwrap().items.into_iter().find(|r| r.id == id).unwrap()
    }
    fn ok(t: &str) -> Address {
        Address::parse(t).unwrap()
    }

    // ---- address

    #[test]
    fn scheme_defaults_to_https_and_slashes_are_trimmed() {
        assert_eq!(ok("romm.example.com").base(), "https://romm.example.com");
        assert_eq!(ok("  https://romm.example.com///  ").base(), "https://romm.example.com");
        assert_eq!(ok("https://Example.com:443/romm/api/").base(), "https://example.com/romm");
        assert_eq!(ok("http://nas.local:8080").base(), "http://nas.local:8080");
        assert_eq!(ok("http://nas.local:8080").display(), "nas.local:8080");
    }

    #[test]
    fn garbage_and_credentials_in_the_address_are_refused() {
        assert_eq!(Address::parse("   "), Err(AddressError::Empty));
        assert_eq!(Address::parse("ftp://romm.example.com"), Err(AddressError::UnsupportedScheme));
        assert_eq!(Address::parse("https://me:secret@romm.example.com"), Err(AddressError::CredentialsInUrl));
        assert_eq!(Address::parse("https://"), Err(AddressError::Invalid));
        assert_eq!(Address::parse("https://a b.com"), Err(AddressError::Invalid));
        assert_eq!(Address::parse("https://host:99999"), Err(AddressError::Invalid));
    }

    #[test]
    fn plain_http_only_on_the_owners_own_network() {
        for h in ["192.168.1.5", "10.1.2.3", "172.16.0.9", "172.31.255.1", "100.100.1.1", "169.254.1.1", "127.0.0.1", "::1", "fd12::1", "fe80::1", "nas", "nas.local", "x.lan", "x.home.arpa", "x.internal", "x.localdomain", "romm.tail.ts.net", "localhost"] {
            assert!(allows_plain_http(h), "{h}");
        }
        for h in ["8.8.8.8", "172.32.0.1", "172.15.0.1", "100.128.0.1", "11.0.0.1", "romm.example.com", "evil-local.com", "256.1.1.1", ""] {
            assert!(!allows_plain_http(h), "{h}");
        }
        assert_eq!(Address::parse("http://romm.example.com"), Err(AddressError::PlainHttp("romm.example.com".into())));
        assert_eq!(ok("http://[::1]:8080").base(), "http://[::1]:8080");
        assert!(!ok("http://192.168.1.5:8080").secure);
    }

    #[test]
    fn tailscale_names_and_addresses_over_http() {
        // MagicDNS names, long and short, behave like .local; only a name that really ends in .ts.net counts.
        assert_eq!(ok("http://home.tail1234.ts.net:8080").display(), "home.tail1234.ts.net:8080");
        assert!(!ok("http://HOME.Tail1234.TS.NET").secure);
        assert!(!ok("http://home").secure);
        assert_eq!(Address::parse("http://home.tail1234.ts.net.evil.com"), Err(AddressError::PlainHttp("home.tail1234.ts.net.evil.com".into())));
        // Desktop has no platform gate (no ATS, no network security config), so a Tailscale IP works too: WireGuard encrypts the tailnet.
        assert!(!ok("http://100.101.102.103:8080").secure);
        assert!(matches!(Address::parse("http://100.128.0.1"), Err(AddressError::PlainHttp(_))));
    }

    #[test]
    fn api_url_keeps_sub_path_and_encodes_segments() {
        let a = ok("https://example.com/romm");
        assert_eq!(a.api("platforms", &[]), "https://example.com/romm/api/platforms");
        assert_eq!(a.api("roms", &[("limit".into(), "100".into()), ("search_term".into(), "a b&c".into())]), "https://example.com/romm/api/roms?limit=100&search_term=a%20b%26c");
        assert_eq!(a.api_name("roms/7/content", "Zelda: A/B (USA).gba"), "https://example.com/romm/api/roms/7/content/Zelda%3A%20A%2FB%20%28USA%29.gba");
    }

    #[test]
    fn resolve_only_server_relative_paths() {
        let a = ok("https://example.com");
        assert_eq!(a.resolve("/assets/romm/resources/roms/1/101/cover/small.webp?ts=2026-01-01 10:00:00").unwrap(), "https://example.com/assets/romm/resources/roms/1/101/cover/small.webp?ts=2026-01-01%2010:00:00");
        assert!(a.resolve("https://images.igdb.com/x.jpg").is_none());
        assert!(a.resolve("//evil.example/x.jpg").is_none());
        assert!(a.resolve("").is_none());
        assert!(a.resolve("relative/path").is_none());
    }

    // ---- decoding

    #[test]
    fn heartbeat_and_token() {
        assert_eq!(parse_version(HEARTBEAT).as_deref(), Some("2.3.1"));
        assert_eq!(parse_version(r#"{"hello":"world"}"#), None);
        assert_eq!(parse_version("<html>"), None);
        let t = parse_token(TOKEN).unwrap();
        assert_eq!((t.access.as_str(), t.refresh.as_deref(), t.expires_secs), ("AT-1", Some("RT-1"), 900));
        assert!(parse_token(r#"{"detail":"nope"}"#).is_none());
    }

    #[test]
    fn platforms_and_the_runnable_filter() {
        let all = parse_platforms(PLATFORMS).unwrap();
        assert_eq!(all.len(), 6);
        assert_eq!(all[1].display_name(), "PS One");
        assert_eq!(all[0].display_name(), "Super Nintendo Entertainment System");
        // dc: Parlor cannot run it; gba: no games; nes: missing from disk.
        let names: Vec<String> = runnable(&all).iter().map(|p| p.display_name().to_string()).collect();
        assert_eq!(names, ["Game Boy", "PS One", "Super Nintendo Entertainment System"]);
    }

    #[test]
    fn rom_page_and_game_rules() {
        let page = parse_page(ROMS_PAGE).unwrap();
        assert_eq!((page.items.len(), page.total), (4, Some(4)));
        let (mario, ff7, mystery, boxed) = (rom(101), rom(102), rom(103), rom(104));
        assert_eq!(mario.title(), "Super Mario World");
        assert!(mario.is_downloadable() && !mario.downloads_as_zip());
        assert_eq!(mario.download_file_name(), "Super Mario World (USA).sfc");
        assert_eq!(mario.content_path_name(), "Super Mario World (USA).sfc");
        assert_eq!(mario.release_year(), Some(1990));
        assert_eq!((mario.genres.clone(), mario.companies.clone()), (vec!["Platform".to_string()], vec!["Nintendo".to_string()]));
        assert_eq!(mario.cover_small, "/assets/romm/resources/roms/1/101/cover/small.webp?ts=2026-01-01 10:00:00");
        assert!(ff7.downloads_as_zip());
        assert_eq!(ff7.download_file_name(), "Final Fantasy VII (USA).zip");
        assert_eq!(ff7.content_path_name(), "Final Fantasy VII (USA)");
        assert_eq!(ff7.size_bytes(), 1_400_000_200);
        assert_eq!(ff7.release_year(), Some(1997)); // milliseconds are accepted too
        assert_eq!(mystery.title(), "Mystery"); // a null name falls back to the file name
        assert!(!boxed.is_downloadable()); // physical-only entries have nothing to download
    }

    #[test]
    fn unknown_or_missing_fields_do_not_break_decoding() {
        let p = parse_page(r#"{"items":[{"id":1,"fs_name":"a.gb","platform_slug":"gb","brand_new_field":{"x":1}}],"limit":100,"offset":0}"#).unwrap();
        assert_eq!(p.items[0].title(), "a.gb");
        assert_eq!(p.total, None);
        assert!(parse_page("not json").is_none());
    }

    #[test]
    fn years_from_unix_time() {
        assert_eq!(year_from_unix(0), 1970);
        assert_eq!(year_from_unix(657_158_400), 1990);
        assert_eq!(year_from_unix(951_782_400), 2000); // 2000-02-29
        assert_eq!(year_from_unix(1_767_225_600), 2026);
    }

    #[test]
    fn safe_names_are_one_clean_component() {
        assert_eq!(safe_name("a/b"), "a-b");
        assert_eq!(safe_name("a\\b"), "a-b");
        assert_eq!(safe_name("../.."), "-");
        assert_eq!(safe_name(".."), "download");
        assert_eq!(safe_name(""), "download");
        assert!(safe_name(&"x".repeat(500)).len() <= 180);
    }

    #[test]
    fn server_tag_is_stable_and_case_insensitive() {
        assert_eq!(server_tag("https://Example.com"), server_tag("https://example.com"));
        assert_ne!(server_tag("https://example.com"), server_tag("https://example.org"));
        assert_eq!(server_tag("x").len(), 8);
        assert_eq!(rom(101).library_key("abcd1234"), "romm:abcd1234:101");
        // FNV-1a of "a" is e40c292c: the same value the Apple and Android apps compute.
        assert_eq!(server_tag("a"), "e40c292c");
    }

    #[test]
    fn list_query() {
        let q: HashMap<String, String> = roms_query(Some(3), "  zelda ", 200, false).into_iter().collect();
        assert_eq!((q["platform_ids"].as_str(), q["search_term"].as_str(), q["offset"].as_str(), q["limit"].as_str()), ("3", "zelda", "200", "100"));
        assert_eq!((q["group_by_meta_id"].as_str(), q["with_files"].as_str(), q["with_total"].as_str()), ("true", "true", "false"));
        assert_eq!((q["with_char_index"].as_str(), q["with_rom_id_index"].as_str()), ("false", "false"));
        let first: HashMap<String, String> = roms_query(None, "", 0, true).into_iter().collect();
        assert!(!first.contains_key("platform_ids") && !first.contains_key("search_term"));
        assert_eq!(first["with_total"], "true");
    }

    #[test]
    fn webp_covers_decode() {
        // A 1x1 lossless WebP: RomM serves its covers as WebP, so the image crate must read them.
        let b: Vec<u8> = [82u8, 73, 70, 70, 26, 0, 0, 0, 87, 69, 66, 80, 86, 80, 56, 76, 13, 0, 0, 0, 47, 0, 0, 0, 16, 7, 16, 17, 17, 136, 136, 254, 7, 0].to_vec();
        let img = image::load_from_memory(&b).expect("webp decodes");
        assert_eq!((img.width(), img.height()), (1, 1));
    }

    // ---- the shared platform table

    #[test]
    fn table_matches_the_shared_json_and_every_system_exists() {
        let v: Value = serde_json::from_str(include_str!("../../../data/romm-platforms.json")).unwrap();
        let slugs = v["slugs"].as_object().unwrap();
        assert!(slugs.len() > 20);
        for (k, id) in slugs {
            let id = id.as_str().unwrap();
            assert_eq!(system_id(k), Some(id));
            assert!(parlor_import::systems::system(id).is_some(), "{k} -> {id} is not a Parlor system");
        }
    }

    #[test]
    fn lookup_is_case_insensitive_and_unknown_is_hidden() {
        assert_eq!(system_id("SNES"), Some("snes"));
        assert_eq!(system_id("tg16"), Some("pce"));
        assert_eq!((system_id("dc"), system_id("ngc"), system_id("")), (None, None, None));
    }

    // ---- the client against a scripted server on this machine

    struct Seen {
        method: String,
        path: String,
        auth: Option<String>,
        body: String,
    }
    type Reply = (u16, &'static str, Vec<u8>);

    fn serve(handler: impl Fn(&Seen) -> Reply + Send + 'static) -> (Address, Arc<Mutex<Vec<Seen>>>) {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = Address::parse(&format!("http://127.0.0.1:{}", l.local_addr().unwrap().port())).unwrap();
        let seen = Arc::new(Mutex::new(Vec::new()));
        let log = seen.clone();
        std::thread::spawn(move || {
            for s in l.incoming().flatten() {
                let mut s = s;
                let mut rd = BufReader::new(s.try_clone().unwrap());
                let mut line = String::new();
                if rd.read_line(&mut line).unwrap_or(0) == 0 {
                    continue;
                }
                let mut parts = line.split_whitespace();
                let (method, path) = (parts.next().unwrap_or("").to_string(), parts.next().unwrap_or("").to_string());
                let (mut len, mut auth) = (0usize, None);
                loop {
                    let mut h = String::new();
                    rd.read_line(&mut h).unwrap();
                    if h.trim().is_empty() {
                        break;
                    }
                    let (k, v) = h.split_once(':').unwrap();
                    match k.to_lowercase().as_str() {
                        "content-length" => len = v.trim().parse().unwrap_or(0),
                        "authorization" => auth = Some(v.trim().to_string()),
                        _ => {}
                    }
                }
                let mut body = vec![0u8; len];
                rd.read_exact(&mut body).unwrap();
                let req = Seen { method, path, auth, body: String::from_utf8_lossy(&body).into_owned() };
                let (code, ctype, out) = handler(&req);
                log.lock().unwrap().push(req);
                let head = format!("HTTP/1.1 {code} X\r\nContent-Type: {ctype}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", out.len());
                let _ = s.write_all(head.as_bytes());
                let _ = s.write_all(&out);
            }
        });
        (addr, seen)
    }

    fn json(code: u16, body: &str) -> Reply {
        (code, "application/json", body.as_bytes().to_vec())
    }
    fn tmp(tag: &str) -> std::path::PathBuf {
        let d = std::env::temp_dir().join(format!("parlor-romm-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        d
    }

    #[test]
    fn heartbeat_and_not_romm() {
        let (a, _) = serve(|_| json(200, HEARTBEAT));
        assert_eq!(Client::new(a, "u", "p").heartbeat().unwrap(), "2.3.1");
        let (a, _) = serve(|_| (404, "text/plain", vec![]));
        assert_eq!(Client::new(a, "u", "p").heartbeat(), Err(RommError::NotRomm));
        let (a, _) = serve(|_| (200, "text/html", b"<html>hello</html>".to_vec()));
        assert_eq!(Client::new(a, "u", "p").heartbeat(), Err(RommError::NotRomm));
    }

    #[test]
    fn sign_in_then_bearer_and_the_password_only_in_the_token_call() {
        let (a, seen) = serve(|r| if r.path == "/api/token" { json(200, TOKEN) } else { json(200, PLATFORMS) });
        let c = Client::new(a, "ann", "p@ss word&=");
        assert_eq!(c.platforms().unwrap().len(), 6);
        let seen = seen.lock().unwrap();
        let token = seen.iter().find(|r| r.path == "/api/token").unwrap();
        assert_eq!(token.method, "POST");
        assert!(token.body.contains("grant_type=password") && token.body.contains("username=ann"), "{}", token.body);
        assert!(token.body.contains("scope=me.read%20roms.read%20platforms.read"), "{}", token.body);
        assert!(token.body.contains("password=p%40ss%20word%26%3D"), "{}", token.body);
        let call = seen.iter().find(|r| r.path == "/api/platforms").unwrap();
        assert_eq!(call.auth.as_deref(), Some("Bearer AT-1"));
        assert!(!call.path.contains("ss") && call.body.is_empty(), "no password outside the token call");
        assert_eq!(seen.iter().filter(|r| r.path == "/api/token").count(), 1);
    }

    #[test]
    fn wrong_password_and_disabled_account() {
        let (a, _) = serve(|_| json(401, r#"{"detail":"Incorrect username or password"}"#));
        assert_eq!(Client::new(a, "u", "p").sign_in(), Err(RommError::BadCredentials));
        let (a, _) = serve(|_| json(403, r#"{"detail":"Inactive user"}"#));
        assert_eq!(Client::new(a, "u", "p").sign_in(), Err(RommError::AccountDisabled));
    }

    #[test]
    fn a_rejected_token_signs_in_once_more_then_retries() {
        let n = Arc::new(Mutex::new(0));
        let n2 = n.clone();
        let (a, _) = serve(move |r| {
            if r.path == "/api/token" {
                let mut k = n2.lock().unwrap();
                *k += 1;
                json(200, if *k == 1 { TOKEN } else { TOKEN2 })
            } else if r.auth.as_deref() == Some("Bearer AT-2") {
                json(200, PLATFORMS)
            } else {
                json(401, r#"{"detail":"expired"}"#)
            }
        });
        assert_eq!(Client::new(a, "u", "p").platforms().unwrap().len(), 6);
        assert_eq!(*n.lock().unwrap(), 2);
        // a server that keeps refusing does not loop
        let (a, seen) = serve(|r| if r.path == "/api/token" { json(200, TOKEN) } else { json(401, "{}") });
        assert_eq!(Client::new(a, "u", "p").platforms(), Err(RommError::BadCredentials));
        assert_eq!(seen.lock().unwrap().iter().filter(|r| r.path == "/api/token").count(), 2);
    }

    #[test]
    fn roms_page_uses_the_filter_query_and_decodes() {
        let (a, seen) = serve(|r| if r.path == "/api/token" { json(200, TOKEN) } else { json(200, ROMS_PAGE) });
        let page = Client::new(a, "u", "p").roms(Some(1), "mario", 0).unwrap();
        assert_eq!(page.items.len(), 4);
        let seen = seen.lock().unwrap();
        let p = &seen.iter().find(|r| r.path.starts_with("/api/roms")).unwrap().path;
        for want in ["platform_ids=1", "search_term=mario", "with_files=true", "with_total=true", "limit=100"] {
            assert!(p.contains(want), "{p}");
        }
    }

    #[test]
    fn bad_json_and_server_errors() {
        let (a, _) = serve(|r| if r.path == "/api/token" { json(200, TOKEN) } else { (200, "text/plain", b"not json".to_vec()) });
        assert_eq!(Client::new(a, "u", "p").platforms(), Err(RommError::BadResponse));
        let (a, _) = serve(|r| if r.path == "/api/token" { json(200, TOKEN) } else { json(403, "{}") });
        assert_eq!(Client::new(a, "u", "p").platforms(), Err(RommError::Forbidden));
        let (a, _) = serve(|r| if r.path == "/api/token" { json(200, TOKEN) } else { json(500, "{}") });
        assert_eq!(Client::new(a, "u", "p").platforms(), Err(RommError::Server(500)));
    }

    #[test]
    fn a_redirect_is_not_followed() {
        let (a, seen) = serve(|r| if r.path == "/api/token" { json(200, TOKEN) } else { (302, "text/plain", vec![]) });
        assert_eq!(Client::new(a, "u", "p").platforms(), Err(RommError::Server(302)));
        assert!(seen.lock().unwrap().len() <= 3);
    }

    #[test]
    fn unreachable_server_is_mapped() {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let a = Address::parse(&format!("http://127.0.0.1:{}", l.local_addr().unwrap().port())).unwrap();
        drop(l);
        assert!(matches!(Client::new(a, "u", "p").heartbeat(), Err(RommError::Unreachable(_))));
    }

    #[test]
    fn covers_come_only_from_this_server() {
        let png = vec![1u8, 2, 3, 4];
        let p2 = png.clone();
        let (a, seen) = serve(move |r| if r.path == "/api/token" { json(200, TOKEN) } else { (200, "image/webp", p2.clone()) });
        let c = Client::new(a, "u", "p");
        assert_eq!(c.cover("/assets/romm/resources/roms/1/101/cover/small.webp?ts=2026-01-01 10:00:00"), Some(png));
        assert_eq!(c.cover("https://images.igdb.com/x.jpg"), None);
        assert_eq!(seen.lock().unwrap().iter().filter(|r| r.path.starts_with("/assets/")).count(), 1);
        let (a, _) = serve(|r| if r.path == "/api/token" { json(200, TOKEN) } else { json(404, "{}") });
        assert_eq!(Client::new(a, "u", "p").cover("/assets/missing.webp"), None);
    }

    #[test]
    fn download_single_file_and_zip() {
        let bytes: Vec<u8> = (0..200_000u32).map(|i| i as u8).collect();
        let b2 = bytes.clone();
        let (a, seen) = serve(move |r| if r.path == "/api/token" { json(200, TOKEN) } else { (200, "application/octet-stream", b2.clone()) });
        let c = Client::new(a, "u", "p");
        let dir = tmp("single");
        let last = Mutex::new(0f32);
        let f = c.download(&rom(101), &dir, &AtomicBool::new(false), &|p| *last.lock().unwrap() = p).unwrap();
        assert_eq!(f.file_name().unwrap(), "Super Mario World (USA).sfc");
        assert_eq!(std::fs::read(&f).unwrap(), bytes);
        assert_eq!(*last.lock().unwrap(), 1.0);
        assert_eq!(std::fs::read_dir(&dir).unwrap().count(), 1, "no .part file is left behind");
        assert_eq!(seen.lock().unwrap().last().unwrap().path, "/api/roms/101/content/Super%20Mario%20World%20%28USA%29.sfc");
        let z = c.download(&rom(102), &dir, &AtomicBool::new(false), &|_| {}).unwrap();
        assert_eq!(z.file_name().unwrap(), "Final Fantasy VII (USA).zip");
        assert_eq!(seen.lock().unwrap().last().unwrap().path, "/api/roms/102/content/Final%20Fantasy%20VII%20%28USA%29");
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn download_errors_and_cancel() {
        let dir = tmp("errs");
        let (a, _) = serve(|r| if r.path == "/api/token" { json(200, TOKEN) } else { json(404, "{}") });
        let c = Client::new(a, "u", "p");
        assert_eq!(c.download(&rom(101), &dir, &AtomicBool::new(false), &|_| {}), Err(RommError::NoFile));
        assert_eq!(c.download(&rom(104), &dir, &AtomicBool::new(false), &|_| {}), Err(RommError::NoFile)); // physical-only: nothing to fetch
        let (a, _) = serve(|r| if r.path == "/api/token" { json(200, TOKEN) } else { (200, "text/html", b"<html>login</html>".to_vec()) });
        assert_eq!(Client::new(a, "u", "p").download(&rom(101), &dir, &AtomicBool::new(false), &|_| {}), Err(RommError::BadResponse));
        let (a, _) = serve(|r| if r.path == "/api/token" { json(200, TOKEN) } else { (200, "application/octet-stream", vec![0u8; 100_000]) });
        assert_eq!(Client::new(a, "u", "p").download(&rom(101), &dir, &AtomicBool::new(true), &|_| {}), Err(RommError::Cancelled));
        let left: Vec<_> = std::fs::read_dir(&dir).map(|d| d.flatten().collect()).unwrap_or_default();
        assert!(left.is_empty(), "a cancelled download leaves nothing behind");
        let _ = std::fs::remove_dir_all(dir);
    }
}
