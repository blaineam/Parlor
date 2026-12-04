// SPDX-License-Identifier: AGPL-3.0-or-later
//! Online play (docs/ONLINE.md): the network options Parlor sets from its Online play screen exist in the built PPSSPP core with the
//! values Parlor sends, the core is off by default, and a change made while a game runs is read again by the core (so it reaches it).
use parlor_host::Host;
use serde_json::Value;
use std::path::PathBuf;
use std::sync::Mutex;

static ONE_CORE: Mutex<()> = Mutex::new(());

fn core(name: &str) -> Option<String> {
    let p = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../build/cores/macosx").join(format!("{name}_libretro.dylib"));
    p.exists().then(|| p.to_string_lossy().into_owned())
}
fn root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..")
}
fn catalog(h: &Host) -> Value {
    serde_json::from_str(&h.options_json()).expect("catalog is JSON")
}
fn opt<'a>(c: &'a Value, key: &str) -> &'a Value {
    c["options"].as_array().unwrap().iter().find(|o| o["key"] == key).unwrap_or_else(|| panic!("no option {key}"))
}
fn has(o: &Value, v: &str) -> bool {
    o["values"].as_array().unwrap().iter().any(|x| x["value"] == v)
}

#[test]
fn ppsspp_network_options_exist_default_off_and_reach_the_running_core() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let (Some(path), rom) = (core("ppsspp"), root().join("Showcase/roms/psp/mazethingie.PBP")) else {
        eprintln!("skip: ppsspp not built");
        return;
    };
    let mut h = Host::open(&path, "/tmp", "/tmp").expect("open");
    let c = catalog(&h);
    // Off by default in the core itself; Parlor's own defaults say so too (CoreDefaults.swift).
    for key in ["ppsspp_enable_wlan", "ppsspp_enable_builtin_pro_ad_hoc_server", "ppsspp_enable_upnp"] {
        assert_eq!(opt(&c, key)["default"], "disabled", "{key} must default to off");
    }
    // The values Parlor sends are values the core accepts.
    let server = opt(&c, "ppsspp_change_pro_ad_hoc_server_address");
    assert!(has(server, "socom.cc") && has(server, "IP address") && has(server, "localhost"), "server choices: {server}");
    for i in 1..=12 {
        let d = opt(&c, &format!("ppsspp_pro_ad_hoc_server_address{i:02}"));
        for digit in 0..=9 {
            assert!(has(d, &digit.to_string()), "digit {i} lacks {digit}");
        }
    }
    if !rom.exists() {
        return;
    }
    let data = std::fs::read(&rom).unwrap();
    h.load(rom.to_str().unwrap(), &data).expect("load");
    for _ in 0..20 {
        h.run_frame();
    }
    // Turn networking on with an IP-address server while the game runs: the core must read the new values (live), not ignore them.
    h.set_option("ppsspp_change_pro_ad_hoc_server_address", "IP address");
    for (i, d) in "051091124042".chars().enumerate() {
        h.set_option(&format!("ppsspp_pro_ad_hoc_server_address{:02}", i + 1), &d.to_string());
    }
    h.set_option("ppsspp_enable_wlan", "enabled");
    for _ in 0..30 {
        h.run_frame();
    }
    let after = catalog(&h);
    assert_eq!(opt(&after, "ppsspp_enable_wlan")["value"], "enabled");
    assert_eq!(opt(&after, "ppsspp_enable_wlan")["apply"], "live", "PPSSPP re-reads its options after a change");
    assert_eq!(opt(&after, "ppsspp_pro_ad_hoc_server_address12")["value"], "2");
}
