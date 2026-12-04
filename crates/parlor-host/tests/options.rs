// SPDX-License-Identifier: AGPL-3.0-or-later
//! Core options through the real host: every built core declares a usable catalog, a change reaches a running core and
//! the host learns whether the core applied it live. Skipped for cores that are not built under build/cores/macosx.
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

#[test]
fn every_built_core_declares_a_well_formed_catalog() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let names = [
        "mgba", "mupen64plus_next", "ppsspp", "melonds", "melonds_ds", "pcsx_rearmed", "bsnes", "clownmdemu", "fceumm", "gearsystem", "handy", "pce_fast", "prosystem", "stella",
    ];
    let mut seen = 0;
    for n in names {
        let Some(path) = core(n) else { continue };
        let h = Host::open(&path, "/tmp", "/tmp").expect("open");
        let c = catalog(&h);
        let opts = c["options"].as_array().unwrap();
        eprintln!("{n}: format {} options {} categories {} dynamic {}", c["format"], opts.len(), c["categories"].as_array().unwrap().len(), c["dynamic"]);
        // PARLOR_DUMP_OPTIONS=<dir> writes each core's catalog there (used to write the allow/deny table in docs/CORE-QA.md).
        if let Ok(dir) = std::env::var("PARLOR_DUMP_OPTIONS") {
            std::fs::create_dir_all(&dir).unwrap();
            std::fs::write(format!("{dir}/{n}.json"), serde_json::to_string_pretty(&c).unwrap()).unwrap();
        }
        let mut keys = std::collections::BTreeSet::new();
        for o in opts {
            assert!(keys.insert(o["key"].as_str().unwrap().to_string()), "{n}: duplicate key {}", o["key"]);
            let values: Vec<&str> = o["values"].as_array().unwrap().iter().map(|v| v["value"].as_str().unwrap()).collect();
            assert!(!values.is_empty(), "{n}: {} has no values", o["key"]);
            assert!(values.contains(&o["default"].as_str().unwrap()), "{n}: default of {} is not an allowed value", o["key"]);
            assert_eq!(o["value"], o["default"], "{n}: nothing set yet, so the current value is the default");
        }
        seen += 1;
        drop(h);
    }
    if seen == 0 {
        eprintln!("skip: no cores built");
    }
}

#[test]
fn a_running_core_learns_a_changed_option_and_reset_restores_the_default() {
    let _g = ONE_CORE.lock().unwrap_or_else(|e| e.into_inner());
    let (Some(path), rom) = (core("mgba"), root().join("Showcase/roms/gb/tobu.gb")) else { eprintln!("skip: mgba not built"); return };
    if !rom.exists() {
        return;
    }
    let mut h = Host::open(&path, "/tmp", "/tmp").expect("open");
    let c = catalog(&h);
    assert!(!c["options"].as_array().unwrap().is_empty());
    assert!(h.take_options_changed(), "a fresh catalog is reported once");
    assert!(!h.take_options_changed());
    // mGBA re-reads these in retro_run when the host says an option changed.
    let key = "mgba_frameskip";
    let def = opt(&c, key)["default"].as_str().unwrap().to_string();
    let other = opt(&c, key)["values"].as_array().unwrap().iter().map(|v| v["value"].as_str().unwrap().to_string()).find(|v| *v != def).unwrap();
    let data = std::fs::read(&rom).unwrap();
    h.load(rom.to_str().unwrap(), &data).expect("load");
    for _ in 0..5 {
        h.run_frame();
    }
    assert_eq!(opt(&catalog(&h), key)["apply"], "unknown");
    h.set_option(key, &other);
    assert_eq!(h.option_value(key).as_deref(), Some(other.as_str()));
    for _ in 0..8 {
        h.run_frame();
    }
    let c2 = catalog(&h);
    assert_eq!(opt(&c2, key)["value"], other.as_str());
    assert_eq!(opt(&c2, key)["apply"], "live", "mGBA reads the option again after the change");
    assert!(h.take_options_changed(), "learning the apply state is reported");
    assert!(h.reset_option(key));
    assert_eq!(h.option_value(key).as_deref(), Some(def.as_str()));
    assert!(!h.reset_option(key), "nothing left to reset");
    assert_eq!(opt(&catalog(&h), key)["value"], def.as_str());
}
