//! Messages from `cybexos-installerd` (`cybexos.installer-state.v1`).
//!
//! Every field is optional and unknown fields are ignored, so an older screen
//! keeps working against a newer daemon. A message with another schema is
//! rejected; the screen then shows its reconnecting state.

use crate::lang::t;
use std::collections::HashMap;

use serde::Deserialize;
use serde_json::Value;

pub const SCHEMA: &str = "cybexos.installer-state.v1";

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(default)]
pub struct Static {
    pub schema: String,
    pub zones: Vec<(String, String, f64, f64, String)>,
    pub countries: HashMap<String, String>,
    pub aliases: HashMap<String, String>,
    pub tzdata: String,
    /// `[xkb layout, name, console keymap]`
    pub layouts: Vec<(String, String, String)>,
    /// `[locale, name]`
    pub languages: Vec<(String, String)>,
    /// `[id, name, description]` of the system features on the Customize sheet.
    pub features: Vec<(String, String, String)>,
    /// `[key, name, description]` of the base operating systems, NixOS first.
    pub bases: Vec<(String, String, String)>,
    pub defaults: HashMap<String, bool>,
    pub software: Software,
    pub reserved: Vec<String>,
    pub version: String,
    pub layout: HashMap<String, Value>,
}

/// The base systems a daemon without its own list offers (lifecycle/cybexos/install_features.py).
const BASES: [(&str, &str, &str); 2] = [
    ("nixos", "NixOS", "Software versions are tested together and stay consistent between releases. Choose this if you prefer fewer changes."),
    ("arch", "Arch Linux", "Get newer software and drivers sooner. Frequent changes can mean occasional issues after an update."),
];

impl Static {
    /// The base systems to offer: the daemon's, else the two this screen knows.
    pub fn base_choices(&self) -> Vec<(String, String, String)> {
        if self.bases.is_empty() {
            BASES.iter().map(|(k, n, d)| (k.to_string(), n.to_string(), d.to_string())).collect()
        } else {
            self.bases.clone()
        }
    }
}

/// The release's software profiles, from its catalogue (desktop/software).
#[derive(Debug, Clone, Default, Deserialize)]
#[serde(default)]
pub struct Software {
    pub profiles: Vec<Profile>,
    pub apps: HashMap<String, SoftwareApp>,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(default)]
pub struct Profile {
    pub id: String,
    pub name: String,
    pub short: String,
    pub summary: String,
    /// A Tabler icon name.
    pub icon: String,
    pub default: bool,
    /// The medium carries this profile's free apps.
    #[serde(rename = "onMedium")]
    pub on_medium: bool,
    /// What the profile brings besides its apps, such as Docker or Steam.
    pub includes: Vec<Included>,
    pub apps: Vec<String>,
    pub features: Vec<String>,
    #[serde(rename = "downloadBytes")]
    pub download_bytes: u64,
    /// Apps and software that come from their vendors under unfree licenses.
    pub vendor: u32,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(default)]
pub struct Included {
    pub name: String,
    /// An absolute path to its 128 px PNG icon, or empty.
    pub icon: String,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(default)]
pub struct SoftwareApp {
    pub name: String,
    pub free: bool,
    /// An absolute path to the app's 128 px PNG icon, or empty.
    pub icon: String,
    #[serde(rename = "downloadBytes")]
    pub download_bytes: u64,
}

/// What the daemon's draft installs now (offline, only what the medium carries).
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct SoftwareSummary {
    pub profiles: Vec<String>,
    pub packages: u32,
    #[serde(rename = "downloadBytes")]
    pub download_bytes: u64,
    /// Apps of the chosen profiles that were turned off.
    #[serde(rename = "appsOff")]
    pub apps_off: u32,
    /// Unfree apps left out because proprietary applications are off.
    pub withheld: u32,
    pub vendor: u32,
    pub online: bool,
}

#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct Part {
    pub label: String,
    pub kind: String,
    pub size: u64,
}

/// Packages copied, built and downloaded so far: counted, never estimated.
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct Progress {
    pub done: u64,
    pub total: u64,
    pub name: String,
}

/// Why the start waits: `network` (the medium is fine) or `medium`.
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct Preflight {
    pub kind: String,
}

/// Whether Arch Linux can be installed today.
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct Arch {
    pub state: String,
    pub reason: String,
}

/// What went wrong, in a form the screen can explain (`error` has the detail).
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct Failed {
    pub code: String,
    pub retry: bool,
    pub stage: i64,
    pub elapsed: i64,
}

#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct Disk {
    /// What is on it, in disk order: a name people know, the filesystem, bytes.
    pub parts: Vec<Part>,
    pub path: String,
    pub serial: String,
    pub model: String,
    pub size: u64,
    pub available: bool,
    pub reason: String,
    pub filesystems: Vec<String>,
    pub bus: String,
}

#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct WifiNetwork {
    pub ssid: String,
    pub signal: i64,
    pub security: String,
    pub connected: bool,
    pub known: bool,
    pub uuid: String,
}

#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct Wifi {
    pub interface: String,
    pub networks: Vec<WifiNetwork>,
}

#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct Network {
    pub busy: bool,
    pub error: String,
    pub message: String,
    pub connected: bool,
    pub kind: String,
    pub interface: String,
    pub name: String,
    pub address: String,
    #[serde(rename = "ethernetCable")]
    pub ethernet_cable: bool,
    pub wifi: Wifi,
}

#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct Region {
    pub busy: bool,
    pub message: String,
    pub detected: String,
}

#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct Firmware {
    pub uefi: bool,
    #[serde(rename = "secureBoot")]
    pub secure_boot: bool,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
#[serde(default)]
pub struct Draft {
    pub screen: String,
    /// The base operating system: `nixos` (the default) or `arch`.
    pub base: String,
    pub disk: String,
    pub encrypted: bool,
    #[serde(rename = "fullName")]
    pub full_name: String,
    pub username: String,
    #[serde(rename = "userEdited")]
    pub user_edited: bool,
    pub hostname: String,
    #[serde(rename = "hostEdited")]
    pub host_edited: bool,
    pub timezone: String,
    #[serde(rename = "tzSource")]
    pub tz_source: String,
    pub locale: String,
    pub layout: String,
    pub profiles: Vec<String>,
    #[serde(rename = "appsOff")]
    pub apps_off: Vec<String>,
    /// The system feature switches, such as docker or proprietary.
    pub features: HashMap<String, bool>,
    #[serde(rename = "nvidiaOpen")]
    pub nvidia_open: bool,
    /// Give the installed system the Wi-Fi network joined here.
    #[serde(rename = "keepNetwork")]
    pub keep_network: bool,
}

impl Draft {
    /// Arch Linux: everything downloads while installing, onto Btrfs snapshots.
    pub fn arch(&self) -> bool {
        self.base == "arch"
    }

    /// A system feature switch; absent ones keep the medium's default, on.
    pub fn feature(&self, key: &str) -> bool {
        self.features.get(key).copied().unwrap_or(true)
    }
}

impl Default for Draft {
    fn default() -> Self {
        Draft {
            screen: "welcome".into(),
            base: "nixos".into(),
            disk: String::new(),
            encrypted: true,
            full_name: String::new(),
            username: String::new(),
            user_edited: false,
            hostname: String::new(),
            host_edited: false,
            timezone: "UTC".into(),
            tz_source: "default".into(),
            locale: "en_US.UTF-8".into(),
            layout: "us".into(),
            profiles: Vec::new(),
            apps_off: Vec::new(),
            features: HashMap::new(),
            nvidia_open: true,
            keep_network: true,
        }
    }
}

#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct InstallResult {
    pub username: String,
    pub hostname: String,
    pub encrypted: bool,
}

#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct Power {
    pub busy: bool,
    pub kind: String,
    pub error: String,
}

#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
#[serde(default)]
pub struct State {
    pub schema: String,
    pub phase: String,
    pub message: String,
    pub error: String,
    pub power: Power,
    pub stage: i64,
    pub stages: i64,
    /// What the stage does now, when that has a name of its own.
    pub step: String,
    pub elapsed: i64,
    /// The worker installs an unreleased test source (consented to, or named
    /// for a test), not the medium's own verified release.
    pub unreleased: bool,
    pub disks: Vec<Disk>,
    pub hardware: HashMap<String, Value>,
    pub network: Network,
    pub region: Region,
    pub firmware: Firmware,
    pub memory: u64,
    pub graphics: Vec<String>,
    pub review: Option<HashMap<String, Value>>,
    /// Names the finished review that may be confirmed; empty while there is none.
    #[serde(rename = "reviewId")]
    pub review_id: String,
    pub result: Option<InstallResult>,
    /// Whether a disk was written to since this computer started; None when
    /// another installer may be doing it right now.
    #[serde(rename = "diskTouched")]
    pub disk_touched: Option<bool>,
    #[serde(rename = "onBattery")]
    pub on_battery: bool,
    /// The disks are being read.
    pub scanning: bool,
    /// The chosen disk is not what was shown any more: it is chosen again.
    #[serde(rename = "diskChanged")]
    pub disk_changed: bool,
    /// The medium itself comes over the network.
    #[serde(rename = "networkBoot")]
    pub network_boot: bool,
    /// A failure left the disk in use, or nobody knows how it ended.
    #[serde(rename = "restartRequired")]
    pub restart_required: bool,
    pub draft: Draft,
    pub software: SoftwareSummary,
    #[serde(rename = "reviewPending")]
    pub review_pending: bool,
    /// The last review request the service has seen (App::send_review).
    #[serde(rename = "reviewRequest")]
    pub review_request: Option<u64>,
    /// Goes up when the service dropped the password and this screen must too.
    #[serde(rename = "passwordReset")]
    pub password_reset: u64,
    pub preflight: Option<Preflight>,
    pub progress: Option<Progress>,
    pub arch: Arch,
    pub failure: Option<Failed>,
}

impl State {
    pub fn hardware_support(&self) -> (String, String) {
        let support = self.hardware.get("support");
        let field = |key| support.and_then(|s| s.get(key)).and_then(Value::as_str).unwrap_or("");
        let name = if field("profileName").is_empty() { t("Generic PC") } else { field("profileName").to_string() };
        let status = if field("status").is_empty() { t("not on the tested list") } else { field("status").to_string() };
        let id = field("profileId");
        let identity = if id.is_empty() { name } else { format!("{name} ({id})") };
        let mut detail = vec![if field("summary").is_empty() {
            t("Nobody has tested this model yet.")
        } else { field("summary").to_string() }];
        if let Some(limits) = support.and_then(|s| s.get("limitations")).and_then(Value::as_array) {
            detail.extend(limits.iter().filter_map(Value::as_str).map(str::to_string));
        }
        detail.push(t("Finding a part doesn't mean every feature of it works."));
        (format!("{identity} · {status}"), detail.join("\n"))
    }

    pub fn nvidia(&self) -> bool {
        self.hardware.get("nvidia").and_then(Value::as_bool).unwrap_or(false)
    }
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(default)]
pub struct Details {
    pub text: String,
    pub truncated: bool,
    pub error: String,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(default)]
pub struct UsbTarget {
    pub device: String,
    pub label: String,
    pub size: u64,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(default)]
pub struct Usb {
    pub targets: Vec<UsbTarget>,
    pub error: String,
    pub saved: String,
}

#[derive(Debug, Clone)]
pub enum Message {
    Static(Box<Static>),
    State(Box<State>),
    Details(Details),
    Usb(Usb),
    Restart,
}

pub fn parse(line: &str) -> Option<Message> {
    let value: Value = serde_json::from_str(line).ok()?;
    let kind = value.get("type")?.as_str()?.to_string();
    match kind.as_str() {
        "static" | "state" => {
            if value.get("schema").and_then(Value::as_str) != Some(SCHEMA) {
                return None;
            }
            if kind == "static" {
                serde_json::from_value(value).ok().map(|s| Message::Static(Box::new(s)))
            } else {
                serde_json::from_value(value).ok().map(|s| Message::State(Box::new(s)))
            }
        }
        "details" => serde_json::from_value(value).ok().map(Message::Details),
        "usb" => serde_json::from_value(value).ok().map(Message::Usb),
        "restart" => Some(Message::Restart),
        _ => None,
    }
}

pub fn human_size(bytes: u64) -> String {
    if bytes >= 1_000_000_000_000 {
        format!("{:.1} TB", bytes as f64 / 1e12).replace(".0 ", " ")
    } else {
        format!("{} GB", (bytes as f64 / 1e9).round() as u64)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn state_parses_with_unknown_fields_and_rejects_other_schemas() {
        let line = r#"{"type":"state","schema":"cybexos.installer-state.v1","phase":"setup","future":1,
            "disks":[{"path":"/dev/vda","size":85899345920,"available":true}],
            "draft":{"username":"ada","fullName":"Ada"},"hardware":{"nvidia":true}}"#;
        let Some(Message::State(state)) = parse(line) else { panic!("state") };
        assert_eq!(state.phase, "setup");
        assert_eq!(state.draft.username, "ada");
        assert!(state.draft.encrypted, "absent fields keep safe defaults");
        assert_eq!(state.draft.base, "nixos", "a daemon without bases installs NixOS");
        assert!(!state.draft.arch());
        assert!(state.nvidia());
        assert!(parse(r#"{"type":"state","schema":"other","phase":"setup"}"#).is_none());
        assert!(parse("not json").is_none());
    }

    #[test]
    fn software_profiles_and_choices_parse() {
        let line = r#"{"type":"static","schema":"cybexos.installer-state.v1",
            "features":[["docker","Docker","Container engine"]],
            "software":{"profiles":[{"id":"development","name":"Software Development","short":"Development","icon":"code",
                "default":true,"onMedium":true,"includes":[{"name":"Docker","icon":"/share/icons/docker.png"},{"name":"Rust","icon":""}],
                "apps":["zed"],"features":["developer"],"downloadBytes":5,"vendor":0}],
                "apps":{"zed":{"name":"Zed","free":true,"icon":"/share/icons/zed.png","downloadBytes":5}}}}"#;
        let Some(Message::Static(statics)) = parse(line) else { panic!("static") };
        let profile = &statics.software.profiles[0];
        assert!(profile.on_medium && profile.default);
        assert_eq!(profile.apps, ["zed"]);
        assert_eq!(profile.includes[0].icon, "/share/icons/docker.png");
        assert_eq!(profile.includes[1].name, "Rust");
        assert_eq!(statics.software.apps["zed"].icon, "/share/icons/zed.png");
        assert_eq!(statics.features[0].0, "docker");
        let line = r#"{"type":"state","schema":"cybexos.installer-state.v1","phase":"setup",
            "draft":{"profiles":["development"],"appsOff":["zed"],"features":{"docker":false}},
            "software":{"profiles":["development"],"downloadBytes":0,"appsOff":1,"online":true}}"#;
        let Some(Message::State(state)) = parse(line) else { panic!("state") };
        assert_eq!(state.draft.apps_off, ["zed"]);
        assert!(!state.draft.feature("docker"));
        assert!(state.draft.feature("tailscale"), "absent switches keep the default");
        assert_eq!(state.software.apps_off, 1);
    }

    #[test]
    fn base_systems_parse_and_default_to_the_built_in_pair() {
        let line = r#"{"type":"static","schema":"cybexos.installer-state.v1",
            "bases":[["nixos","NixOS","Pinned"],["arch","Arch Linux","Rolling"]]}"#;
        let Some(Message::Static(statics)) = parse(line) else { panic!("static") };
        assert_eq!(statics.base_choices()[1], ("arch".into(), "Arch Linux".into(), "Rolling".into()));
        let older = Static::default().base_choices();
        assert_eq!(older.iter().map(|b| b.0.as_str()).collect::<Vec<_>>(), ["nixos", "arch"]);
        let line = r#"{"type":"state","schema":"cybexos.installer-state.v1","phase":"setup","draft":{"base":"arch"}}"#;
        let Some(Message::State(state)) = parse(line) else { panic!("state") };
        assert!(state.draft.arch());
    }

    #[test]
    fn sizes_read_like_the_drive_label() {
        assert_eq!(human_size(1_000_204_886_016), "1 TB");
        assert_eq!(human_size(500_107_862_016), "500 GB");
    }
}
