// SPDX-License-Identifier: AGPL-3.0-or-later
//! Core options as a libretro core declares them: the v0 `SET_VARIABLES` strings, the v1 option definitions
//! (plain and INTL) and the v2 definitions with categories, plus the per-option visibility the core sends
//! with `SET_CORE_OPTIONS_DISPLAY`. The host keeps no user data here; the app owns every saved value and pushes
//! the ones it wants through `set_option`. This module only knows what the core *offers*.
use libc::c_char;
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::ffi::CStr;

/// `RETRO_NUM_CORE_VALUES_MAX`.
const MAX_VALUES: usize = 128;

pub(crate) fn cstr(p: *const c_char) -> String {
    if p.is_null() {
        String::new()
    } else {
        unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
    }
}

// ---- C layouts (libretro.h) ----

#[repr(C)]
pub(crate) struct OptionValue {
    pub value: *const c_char,
    pub label: *const c_char,
}
/// `struct retro_core_option_definition` (v1).
#[repr(C)]
pub(crate) struct OptionDefinition {
    pub key: *const c_char,
    pub desc: *const c_char,
    pub info: *const c_char,
    pub values: [OptionValue; MAX_VALUES],
    pub default_value: *const c_char,
}
#[repr(C)]
pub(crate) struct CategoryV2 {
    pub key: *const c_char,
    pub desc: *const c_char,
    pub info: *const c_char,
}
/// `struct retro_core_option_v2_definition`.
#[repr(C)]
pub(crate) struct DefinitionV2 {
    pub key: *const c_char,
    pub desc: *const c_char,
    pub desc_categorized: *const c_char,
    pub info: *const c_char,
    pub info_categorized: *const c_char,
    pub category_key: *const c_char,
    pub values: [OptionValue; MAX_VALUES],
    pub default_value: *const c_char,
}
#[repr(C)]
pub(crate) struct OptionsV2 {
    pub categories: *const CategoryV2,
    pub definitions: *const DefinitionV2,
}
/// `struct retro_core_option_display`.
#[repr(C)]
pub(crate) struct DisplayEntry {
    pub key: *const c_char,
    pub visible: bool,
}
/// `struct retro_variable` (v0 SET_VARIABLES entries).
#[repr(C)]
pub(crate) struct Variable {
    pub key: *const c_char,
    pub value: *const c_char,
}
/// `struct retro_core_options_update_display_callback`.
#[repr(C)]
pub(crate) struct UpdateDisplayCallback {
    pub callback: Option<extern "C" fn() -> bool>,
}

// ---- model ----

#[derive(Clone, Debug, PartialEq)]
pub struct OptValue {
    pub value: String,
    pub label: String,
}
#[derive(Clone, Debug, PartialEq)]
pub struct OptCategory {
    pub key: String,
    pub desc: String,
    pub info: String,
}
#[derive(Clone, Debug, PartialEq)]
pub struct OptDecl {
    pub key: String,
    pub desc: String,
    pub info: String,
    pub category: String,
    pub default: String,
    pub values: Vec<OptValue>,
    pub visible: bool,
}

/// Whether the core re-reads an option while it runs. Learned by watching the core after a change.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Apply {
    Unknown,
    Live,
    Restart,
}
impl Apply {
    fn name(self) -> &'static str {
        match self {
            Apply::Unknown => "unknown",
            Apply::Live => "live",
            Apply::Restart => "restart",
        }
    }
}

fn pick_default(default: &str, values: &[OptValue]) -> String {
    if !default.is_empty() {
        default.to_string()
    } else {
        values.first().map(|v| v.value.clone()).unwrap_or_default()
    }
}

/// v0: `key` with `"Description; opt1|opt2|opt3"`. The first option is the default. Returns None for a malformed string.
pub fn parse_v0(key: &str, spec: &str) -> Option<OptDecl> {
    let (desc, list) = spec.split_once(';')?;
    let values: Vec<OptValue> = list
        .trim()
        .split('|')
        .map(|v| v.trim())
        .filter(|v| !v.is_empty())
        .map(|v| OptValue { value: v.to_string(), label: v.to_string() })
        .collect();
    if key.is_empty() || values.is_empty() {
        return None;
    }
    let default = values[0].value.clone();
    Some(OptDecl { key: key.to_string(), desc: desc.trim().to_string(), info: String::new(), category: String::new(), default, values, visible: true })
}

unsafe fn read_values(values: &[OptionValue; MAX_VALUES]) -> Vec<OptValue> {
    let mut out = Vec::new();
    for v in values.iter() {
        if v.value.is_null() {
            break;
        }
        let value = cstr(v.value);
        let label = if v.label.is_null() { value.clone() } else { cstr(v.label) };
        out.push(OptValue { value, label });
    }
    out
}

/// v0 table: array of `retro_variable` ending with a NULL key.
pub(crate) unsafe fn read_v0(mut p: *const Variable) -> Vec<OptDecl> {
    let mut out = Vec::new();
    while !p.is_null() && !(*p).key.is_null() {
        if let Some(d) = parse_v0(&cstr((*p).key), &cstr((*p).value)) {
            out.push(d);
        }
        p = p.add(1);
    }
    out
}

/// v1 table: array of `retro_core_option_definition` ending with a NULL key.
pub(crate) unsafe fn read_v1(mut p: *const OptionDefinition) -> Vec<OptDecl> {
    let mut out = Vec::new();
    while !p.is_null() && !(*p).key.is_null() {
        let d = &*p;
        let values = read_values(&d.values);
        let default = pick_default(&cstr(d.default_value), &values);
        out.push(OptDecl { key: cstr(d.key), desc: cstr(d.desc), info: cstr(d.info), category: String::new(), default, values, visible: true });
        p = p.add(1);
    }
    out
}

/// v2: categories plus definitions. The categorized description and info are preferred when the option sits in a category.
pub(crate) unsafe fn read_v2(o: *const OptionsV2) -> (Vec<OptCategory>, Vec<OptDecl>) {
    let mut cats = Vec::new();
    let mut decls = Vec::new();
    if o.is_null() {
        return (cats, decls);
    }
    let mut c = (*o).categories;
    while !c.is_null() && !(*c).key.is_null() {
        cats.push(OptCategory { key: cstr((*c).key), desc: cstr((*c).desc), info: cstr((*c).info) });
        c = c.add(1);
    }
    let mut p = (*o).definitions;
    while !p.is_null() && !(*p).key.is_null() {
        let d = &*p;
        let category = cstr(d.category_key);
        let values = read_values(&d.values);
        let default = pick_default(&cstr(d.default_value), &values);
        let (desc, info) = if !category.is_empty() {
            (
                if d.desc_categorized.is_null() { cstr(d.desc) } else { cstr(d.desc_categorized) },
                if d.info_categorized.is_null() { cstr(d.info) } else { cstr(d.info_categorized) },
            )
        } else {
            (cstr(d.desc), cstr(d.info))
        };
        decls.push(OptDecl { key: cstr(d.key), desc, info, category, default, values, visible: true });
        p = p.add(1);
    }
    (cats, decls)
}

/// Everything the host knows about the loaded core's options.
#[derive(Default)]
pub(crate) struct OptionsState {
    /// "none", "v0", "v1" or "v2".
    pub format: &'static str,
    pub categories: Vec<OptCategory>,
    pub decls: Vec<OptDecl>,
    defaults: BTreeMap<String, String>,
    /// The catalog, a visibility flag or a learned apply state changed since the app last asked.
    pub changed: bool,
    apply: BTreeMap<String, Apply>,
    /// Keys changed while the core runs: (frames since, core has seen the update flag).
    pending: BTreeMap<String, (u32, bool)>,
    /// The core wants to be asked to refresh option visibility after a change (v2 update-display callback).
    pub display_cb: Option<extern "C" fn() -> bool>,
    pub display_cb_due: bool,
}

impl OptionsState {
    pub fn set_catalog(&mut self, format: &'static str, cats: Vec<OptCategory>, mut decls: Vec<OptDecl>) {
        // A core that declares again (some do after the game loads) keeps the visibility it already told us about.
        for d in decls.iter_mut() {
            if let Some(old) = self.decls.iter().find(|o| o.key == d.key) {
                d.visible = old.visible;
            }
        }
        self.format = format;
        self.categories = cats;
        self.defaults = decls.iter().map(|d| (d.key.clone(), d.default.clone())).collect();
        self.decls = decls;
        self.changed = true;
    }

    pub fn default_of(&self, key: &str) -> Option<&String> {
        self.defaults.get(key)
    }

    pub fn set_visible(&mut self, key: &str, visible: bool) {
        if let Some(d) = self.decls.iter_mut().find(|d| d.key == key) {
            if d.visible != visible {
                d.visible = visible;
                self.changed = true;
            }
        }
    }

    /// The app changed `key` while a game runs: watch whether the core picks it up.
    pub fn note_changed(&mut self, key: &str, running: bool) {
        if running {
            self.pending.insert(key.to_string(), (0, false));
            if self.display_cb.is_some() {
                self.display_cb_due = true;
            }
        }
    }

    /// `GET_VARIABLE(key)`: a core reading a key it was just told changed applies it live.
    pub fn note_read(&mut self, key: &str) {
        if self.pending.remove(key).is_some() {
            self.apply.insert(key.to_string(), Apply::Live);
            self.changed = true;
        }
    }

    /// `GET_VARIABLE_UPDATE` returned true: the core is now looking at the options.
    pub fn note_update_consumed(&mut self) {
        for v in self.pending.values_mut() {
            v.0 = 0;
            v.1 = true;
        }
    }

    /// After one `retro_run`: a key still unread after the core saw the update flag (or after a long wait) needs a restart.
    pub fn after_frame(&mut self) {
        if self.pending.is_empty() {
            return;
        }
        let mut done = Vec::new();
        for (k, (age, seen)) in self.pending.iter_mut() {
            *age += 1;
            if (*seen && *age >= 3) || *age >= 240 {
                done.push(k.clone());
            }
        }
        for k in done {
            self.pending.remove(&k);
            self.apply.insert(k, Apply::Restart);
            self.changed = true;
        }
    }

    pub fn apply_of(&self, key: &str) -> Apply {
        self.apply.get(key).copied().unwrap_or(Apply::Unknown)
    }

    /// The whole catalog as JSON, with each option's current value (`overrides` over the core's default).
    pub fn to_json(&self, overrides: &BTreeMap<String, String>) -> String {
        let cats: Vec<Value> = self.categories.iter().map(|c| json!({"key": c.key, "desc": c.desc, "info": c.info})).collect();
        let opts: Vec<Value> = self
            .decls
            .iter()
            .map(|d| {
                let values: Vec<Value> = d.values.iter().map(|v| json!({"value": v.value, "label": v.label})).collect();
                json!({
                    "key": d.key, "desc": d.desc, "info": d.info, "category": d.category,
                    "default": d.default,
                    "value": overrides.get(&d.key).cloned().unwrap_or_else(|| d.default.clone()),
                    "values": values, "visible": d.visible, "apply": self.apply_of(&d.key).name(),
                })
            })
            .collect();
        json!({"format": self.format, "dynamic": self.display_cb.is_some(), "categories": cats, "options": opts}).to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CString;

    #[test]
    fn v0_strings() {
        let d = parse_v0("core_scale", "Internal scale; 1x| 2x |4x").unwrap();
        assert_eq!((d.desc.as_str(), d.default.as_str()), ("Internal scale", "1x"));
        assert_eq!(d.values.iter().map(|v| v.value.as_str()).collect::<Vec<_>>(), ["1x", "2x", "4x"]);
        assert!(parse_v0("k", "no separator").is_none());
        assert!(parse_v0("k", "Desc; ").is_none());
        assert!(parse_v0("", "Desc; a|b").is_none());
    }

    struct Keep(Vec<CString>);
    impl Keep {
        fn p(&mut self, s: &str) -> *const c_char {
            self.0.push(CString::new(s).unwrap());
            self.0.last().unwrap().as_ptr()
        }
    }
    fn vals(k: &mut Keep, list: &[(&str, Option<&str>)]) -> [OptionValue; MAX_VALUES] {
        let mut arr: [OptionValue; MAX_VALUES] = std::array::from_fn(|_| OptionValue { value: std::ptr::null(), label: std::ptr::null() });
        for (i, (v, l)) in list.iter().enumerate() {
            arr[i] = OptionValue { value: k.p(v), label: l.map(|l| k.p(l)).unwrap_or(std::ptr::null()) };
        }
        arr
    }

    #[test]
    fn v1_definitions_with_labels_and_missing_default() {
        let mut k = Keep(vec![]);
        let defs = [
            OptionDefinition { key: k.p("gfx_res"), desc: k.p("Resolution"), info: k.p("Pixels drawn."), values: vals(&mut k, &[("1x", Some("Native")), ("2x", None)]), default_value: k.p("2x") },
            OptionDefinition { key: k.p("sound"), desc: k.p("Sound"), info: std::ptr::null(), values: vals(&mut k, &[("on", None), ("off", None)]), default_value: std::ptr::null() },
            OptionDefinition { key: std::ptr::null(), desc: std::ptr::null(), info: std::ptr::null(), values: vals(&mut k, &[]), default_value: std::ptr::null() },
        ];
        let d = unsafe { read_v1(defs.as_ptr()) };
        assert_eq!(d.len(), 2);
        assert_eq!((d[0].default.as_str(), d[0].values[0].label.as_str(), d[0].values[1].label.as_str()), ("2x", "Native", "2x"));
        assert_eq!((d[1].default.as_str(), d[1].info.as_str()), ("on", ""));
    }

    #[test]
    fn v2_categories_prefer_categorized_text() {
        let mut k = Keep(vec![]);
        let cats = [
            CategoryV2 { key: k.p("video"), desc: k.p("Video"), info: k.p("Picture options.") },
            CategoryV2 { key: std::ptr::null(), desc: std::ptr::null(), info: std::ptr::null() },
        ];
        let defs = [
            DefinitionV2 {
                key: k.p("a"), desc: k.p("Video > Resolution"), desc_categorized: k.p("Resolution"), info: k.p("long"), info_categorized: std::ptr::null(),
                category_key: k.p("video"), values: vals(&mut k, &[("lo", Some("Low")), ("hi", Some("High"))]), default_value: k.p("hi"),
            },
            DefinitionV2 {
                key: k.p("b"), desc: k.p("Loose"), desc_categorized: k.p("ignored"), info: k.p("i"), info_categorized: std::ptr::null(),
                category_key: std::ptr::null(), values: vals(&mut k, &[("x", None)]), default_value: std::ptr::null(),
            },
            DefinitionV2 {
                key: std::ptr::null(), desc: std::ptr::null(), desc_categorized: std::ptr::null(), info: std::ptr::null(), info_categorized: std::ptr::null(),
                category_key: std::ptr::null(), values: vals(&mut k, &[]), default_value: std::ptr::null(),
            },
        ];
        let o = OptionsV2 { categories: cats.as_ptr(), definitions: defs.as_ptr() };
        let (c, d) = unsafe { read_v2(&o) };
        assert_eq!(c, vec![OptCategory { key: "video".into(), desc: "Video".into(), info: "Picture options.".into() }]);
        assert_eq!((d[0].desc.as_str(), d[0].info.as_str(), d[0].category.as_str(), d[0].default.as_str()), ("Resolution", "long", "video", "hi"));
        assert_eq!((d[1].desc.as_str(), d[1].category.as_str(), d[1].default.as_str()), ("Loose", "", "x"));
    }

    #[test]
    fn visibility_survives_redeclaration_and_json_has_current_values() {
        let mut s = OptionsState::default();
        let d = |k: &str| OptDecl { key: k.into(), desc: k.into(), info: String::new(), category: String::new(), default: "a".into(), values: vec![OptValue { value: "a".into(), label: "A".into() }, OptValue { value: "b".into(), label: "B".into() }], visible: true };
        s.set_catalog("v1", vec![], vec![d("one"), d("two")]);
        s.set_visible("two", false);
        s.set_catalog("v1", vec![], vec![d("one"), d("two")]);
        assert!(!s.decls[1].visible);
        let mut ov = BTreeMap::new();
        ov.insert("one".to_string(), "b".to_string());
        let j: Value = serde_json::from_str(&s.to_json(&ov)).unwrap();
        assert_eq!(j["options"][0]["value"], "b");
        assert_eq!(j["options"][1]["value"], "a");
        assert_eq!(j["options"][1]["visible"], false);
    }

    #[test]
    fn apply_learning_live_and_restart() {
        let mut s = OptionsState::default();
        s.note_changed("live", true);
        s.note_changed("stuck", true);
        s.note_update_consumed();
        s.note_read("live");
        for _ in 0..3 {
            s.after_frame();
        }
        assert_eq!(s.apply_of("live"), Apply::Live);
        assert_eq!(s.apply_of("stuck"), Apply::Restart);
        assert_eq!(s.apply_of("never-changed"), Apply::Unknown);
        // Changing before a game runs teaches nothing.
        s.note_changed("early", false);
        s.after_frame();
        assert_eq!(s.apply_of("early"), Apply::Unknown);
    }
}
