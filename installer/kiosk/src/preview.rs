#![recursion_limit = "256"]
//! installer-preview: headless PNG renders of every screen for design review.
//!
//!   installer-preview <static.json> <out-dir> [WIDTHxHEIGHT] [scale] [scenario…] [locale=nl_NL.UTF-8] [--reduce-motion]
//!
//! `static.json` comes from `cybexos-installerd --dump-static`. The renders use
//! the real controller, Slint UI and software renderer with fixture snapshots
//! at a fixed moment, after their movements; nothing contacts the daemon.

use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

use cybexos_installer::art;
use cybexos_installer::client::{Client, Event};
use cybexos_installer::protocol::{parse, Message};
use cybexos_installer::ui::App;
use cybexos_installer::{InstallerWindow, Store};
use serde_json::{json, Value};
use slint::platform::software_renderer::{MinimalSoftwareWindow, RepaintBufferType};
use slint::platform::{Platform, WindowAdapter, WindowEvent};
use slint::{ComponentHandle, PhysicalSize, Rgb8Pixel, SharedString};

/// 2026-10-23 19:00 UTC, two days before Europe's clocks go back.
const MOMENT: i64 = 1_792_782_000;

/// Slint's clock, in seconds: it moves only to let animations finish.
static CLOCK: AtomicU64 = AtomicU64::new(0);

struct Headless {
    window: Rc<MinimalSoftwareWindow>,
}

impl Platform for Headless {
    fn create_window_adapter(&self) -> Result<Rc<dyn WindowAdapter>, slint::PlatformError> {
        Ok(self.window.clone())
    }

    fn duration_since_start(&self) -> Duration {
        Duration::from_secs(CLOCK.load(Ordering::SeqCst))
    }
}

fn base_state() -> Value {
    json!({
        "type": "state", "schema": "cybexos.installer-state.v1", "phase": "setup",
        "message": "", "error": "", "preflight": null, "progress": null, "failure": null,
        "arch": {"state": "ok", "reason": ""}, "stage": 0, "stages": 6, "elapsed": 0,
        "release": "Cybex OS 1.0.0 • bundled source verified", "unreleased": false,
        "disks": [
            {"path": "/dev/nvme0n1", "serial": "S6Z1NJ0W812345L", "model": "Samsung SSD 990 PRO 1TB", "size": 1000204886016u64,
             "available": true, "reason": "", "filesystems": ["ntfs", "vfat"], "bus": "NVMe",
             "parts": [{"label": "", "kind": "vfat", "size": 272629760u64}, {"label": "", "kind": "", "size": 16777216u64},
                       {"label": "Windows", "kind": "ntfs", "size": 930000000000u64}, {"label": "Recovery", "kind": "ntfs", "size": 1100000000u64}]},
            {"path": "/dev/nvme1n1", "serial": "24125A800123", "model": "WD Blue SN580 500GB", "size": 500107862016u64,
             "available": true, "reason": "", "filesystems": ["ext4", "swap"], "bus": "NVMe",
             "parts": [{"label": "", "kind": "ext4", "size": 480000000000u64}, {"label": "", "kind": "swap", "size": 20000000000u64}]},
            {"path": "/dev/sda", "serial": "4C530001230824118312", "model": "SanDisk Ultra USB 3.0", "size": 30752636928u64,
             "available": false, "reason": "This disk is smaller than 64 GiB.", "filesystems": ["iso9660"], "bus": "USB"}
        ],
        "hardware": {"nvidia": true},
        "network": {"busy": false, "error": "", "message": "Internet connection ready.", "connected": true, "kind": "ethernet",
                    "interface": "enp5s0", "name": "Cybex OS Wired", "address": "192.168.1.42", "ethernetCable": true,
                    "wifi": {"interface": "wlp0s20f3", "networks": [
                        {"ssid": "Lovelace-5G", "signal": 92, "security": "WPA2", "connected": false},
                        {"ssid": "Lovelace", "signal": 70, "security": "WPA2", "connected": false},
                        {"ssid": "Café Babbage", "signal": 48, "security": "", "connected": false},
                        {"ssid": "eduroam", "signal": 30, "security": "WPA2 802.1X", "connected": false}]}},
        "region": {"busy": false, "message": "Detected Europe/Amsterdam from your internet connection.", "detected": "Europe/Amsterdam"},
        "firmware": {"uefi": true, "secureBoot": false},
        "memory": 33325867008u64,
        "graphics": ["Intel Arc Graphics", "NVIDIA GeForce RTX 4070"],
        "review": null, "result": null, "diskTouched": false, "reviewPending": false,
        "scanning": false, "diskChanged": false, "networkBoot": false, "onBattery": false, "restartRequired": false, "step": "",
        "draft": {"screen": "welcome", "disk": "/dev/nvme0n1", "encrypted": true, "fullName": "Ada Lovelace", "username": "ada",
                  "userEdited": false, "hostname": "", "hostEdited": false, "timezone": "Europe/Amsterdam", "tzSource": "detected",
                  "locale": "en_US.UTF-8", "layout": "us", "nvidiaOpen": true,
                  "profiles": ["development"], "appsOff": [],
                  "features": {"docker": true, "podman": true, "tailscale": true, "localNetworkServices": true,
                               "connectedWidgets": true, "proprietary": true}},
        "software": {"profiles": ["development"], "packages": 4, "downloadBytes": 0, "appsOff": 0, "withheld": 0, "vendor": 0, "online": true}
    })
}

fn merge(base: &mut Value, patch: Value) {
    match (base, patch) {
        (Value::Object(base), Value::Object(patch)) => {
            for (key, value) in patch {
                if value.is_object() && base.get(&key).is_some_and(Value::is_object) {
                    merge(base.get_mut(&key).unwrap(), value);
                } else {
                    base.insert(key, value);
                }
            }
        }
        (base, patch) => *base = patch,
    }
}

fn state(patch: Value) -> Message {
    let mut value = base_state();
    merge(&mut value, patch);
    if value["phase"] == "review" {
        // The worker reviewed exactly what the draft says.
        let draft = value["draft"].clone();
        value["review"] = json!({"base": draft["base"].as_str().unwrap_or("nixos"), "disk": draft["disk"],
                                 "username": draft["username"], "encrypted": draft["encrypted"]});
        value["reviewId"] = json!("preview");
    }
    parse(&value.to_string()).expect("fixture state")
}

type Setup = fn(&Store);

/// Development, Graphics and Gaming, with Blender and DBeaver turned off.
fn several(mut patch: Value) -> Value {
    merge(&mut patch, json!({
        "draft": {"profiles": ["development", "graphics", "gaming"], "appsOff": ["blender", "dbeaver"]},
        "software": {"profiles": ["development", "graphics", "gaming"], "packages": 10, "downloadBytes": 1_855_843_000u64,
                     "appsOff": 2, "vendor": 1}
    }));
    patch
}

/// Every disk of a computer without a usable one, and why.
fn refused() -> Value {
    json!({"draft": {"screen": "disk", "disk": ""}, "disks": [
        {"path": "/dev/nvme0n1", "serial": "S6Z1NJ0W812345L", "model": "Samsung SSD 990 PRO 1TB", "size": 1000204886016u64, "bus": "NVMe",
         "available": false, "reason": "This disk has active device mappings. Close its encryption, LVM or RAID mappings first."},
        {"path": "/dev/sda", "serial": "4C530001230824118312", "model": "SanDisk Ultra USB 3.0", "size": 30752636928u64, "bus": "USB",
         "available": false, "reason": "This disk is smaller than 64 GiB.", "filesystems": ["iso9660"]}]})
}

fn password(store: &Store, first: &str, second: &str) {
    store.set_password(first.into());
    store.set_confirm(second.into());
    store.invoke_passwords_edited();
}

fn scenarios() -> Vec<(&'static str, Value, Setup)> {
    let none: Setup = |_| {};
    vec![
        ("01-welcome-checking", json!({"phase": "loading", "message": "Checking this installation medium…", "disks": []}), none),
        ("02-welcome", json!({}), none),
        ("02e-welcome-zone-unknown", json!({"draft": {"timezone": "UTC", "tzSource": "default"},
            "region": {"message": "Your time zone could not be detected. Choose it from the list.", "detected": ""}}), none),
        ("02f-welcome-network-boot", json!({"networkBoot": true}), none),
        ("02g-welcome-unsupported-graphics", json!({"hardware": {"blockers": ["No packaged NVIDIA driver supports all detected GPUs (10de:0fc6). Use a supported graphics card."]}}), none),
        ("02a-system", json!({"draft": {"screen": "system"}}), none),
        ("02c-system-hold", json!({"draft": {"screen": "system"}, "arch": {"state": "hold", "reason": "The daily Arch test has not passed."}}), none),
        ("02d-system-error", json!({"draft": {"screen": "system", "base": "arch"}, "arch": {"state": "unreachable", "reason": ""},
            "error": "The signed Cybex OS repository for Arch Linux is not available: the connection timed out. Install NixOS or try again later. Nothing has been erased."}), none),
        ("02b-system-arch", json!({"draft": {"screen": "system", "base": "arch"},
            "network": {"kind": "wifi", "name": "Lovelace Research Laboratory 5G"}}), none),
        ("03-welcome-development", json!({"phase": "development", "message": "This is an unreleased development build. Use it only for testing on a backed-up or disposable disk.", "disks": []}), none),
        // After consenting to an unreleased build: still marked as a test build.
        ("03a-welcome-test-build", json!({"unreleased": true}), none),
        ("04a-welcome-medium", json!({"phase": "preflight", "error": "The installation source on this USB stick is damaged. Write the stick again, then retry. No disk has been erased.",
            "preflight": {"kind": "medium"}, "disks": []}), none),
        ("04-welcome-offline", json!({"phase": "preflight", "preflight": {"kind": "network"}, "error": "DNS could not resolve cache.nixos.org. Open the network menu and check the DNS provider and any VPN DNS settings, then retry. No disk has been erased.",
            "network": {"connected": false, "ethernetCable": false, "kind": "", "address": ""}, "disks": []}), none),
        ("05-disk", json!({"draft": {"screen": "disk"}}), none),
        ("05a-disk-arch", json!({"draft": {"screen": "disk", "base": "arch"}}), none),
        ("05b-disk-open", json!({"draft": {"screen": "disk", "encrypted": false}}), none),
        ("05c-disk-none", json!({"disks": [], "draft": {"screen": "disk", "disk": ""}}), none),
        ("05f-disk-refused", refused(), none),
        ("05g-disk-identical", json!({"draft": {"screen": "disk", "disk": ""}, "disks": [
            {"path": "/dev/nvme0n1", "serial": "S6Z1NJ0W812345L", "model": "Samsung SSD 990 PRO 1TB", "size": 1000204886016u64, "available": true, "bus": "NVMe", "filesystems": ["ntfs"]},
            {"path": "/dev/nvme1n1", "serial": "S6Z1NJ0W812349B", "model": "Samsung SSD 990 PRO 1TB", "size": 1000204886016u64, "available": true, "bus": "NVMe", "filesystems": ["ext4"]}]}), none),
        ("05h-disk-scanning", json!({"scanning": true, "disks": [], "draft": {"screen": "disk", "disk": ""}}), none),
        ("05i-disk-changed", json!({"diskChanged": true, "disks": [], "draft": {"screen": "disk", "disk": ""},
            "error": "The disk you chose changed. Search again and check it before you continue."}), none),
        ("05d-disk-pick", json!({"draft": {"screen": "disk", "disk": ""}}), none),
        ("05e-disk-usb-two-systems", json!({"draft": {"screen": "disk", "disk": "/dev/sda"}, "disks": [
            {"path": "/dev/sda", "model": "Samsung PSSD T7", "size": 2000398934016u64, "available": true, "bus": "USB", "filesystems": ["ntfs", "ext4"],
             "parts": [{"label": "", "kind": "vfat", "size": 272629760u64}, {"label": "Windows", "kind": "ntfs", "size": 900000000000u64},
                       {"label": "", "kind": "ext4", "size": 1000000000000u64}]}]}), none),
        ("06-disk-details", json!({"draft": {"screen": "disk", "encrypted": false}}), |store| {
            store.invoke_open_sheet(SharedString::from("disks"));
        }),
        ("07-account", json!({"draft": {"screen": "account"}}), |store| password(store, "correct horse battery", "correct horse battery")),
        ("07a-account-empty", json!({"draft": {"screen": "account", "username": "", "fullName": "", "timezone": "UTC", "tzSource": "default"}}), none),
        ("07b-account-mismatch", json!({"draft": {"screen": "account"}}), |store| password(store, "correct horse battery", "correct house battery")),
        ("07c-account-password-too-long", json!({"draft": {"screen": "account"}}), |store| password(store, &"é".repeat(129), &"é".repeat(129))),
        ("07d-account-hostname", json!({"draft": {"screen": "account"}}), |store| {
            password(store, "correct horse battery", "correct horse battery");
            store.invoke_open_sheet("hostname".into());
            store.invoke_hostname_edited("ada-".into(), "".into());
        }),
        ("08-account-lowercase", json!({"draft": {"screen": "account", "fullName": "", "username": ""}}), |store| {
            store.set_full_name(SharedString::from("John Doe"));
            store.invoke_full_name_edited(SharedString::from("John Doe"));
            let filtered = store.invoke_filter_name(SharedString::from("John.Doe"), 8);
            store.set_username(filtered.text.clone());
            store.invoke_username_edited(filtered.text, filtered.note);
            password(store, "hunter22", "hunter2");
        }),
        ("09-timezone-search", json!({"draft": {"screen": "account"}}), |store| {
            store.invoke_open_sheet(SharedString::from("timezone"));
            store.set_tz_query(SharedString::from("kiev"));
            store.invoke_tz_query_edited(SharedString::from("kiev"));
        }),
        ("10-timezone", json!({"draft": {"screen": "account"}}), |store| {
            store.invoke_open_sheet(SharedString::from("timezone"));
        }),
        ("10a-software-development", json!({"draft": {"screen": "software"}}), none),
        ("10b-software-none", json!({"draft": {"screen": "software", "profiles": []},
            "software": {"profiles": [], "packages": 0}}), none),
        ("10c-software-several", several(json!({"draft": {"screen": "software"}})), none),
        ("10d-software-offline", json!({"draft": {"screen": "software", "profiles": ["development", "graphics"]},
            "network": {"connected": false, "kind": "", "address": ""}, "software": {"online": false}}), none),
        ("10e-software-customize", several(json!({"draft": {"screen": "software"}})), |store| {
            store.invoke_open_sheet(SharedString::from("apps"));
        }),
        ("10f-software-no-proprietary-scrolled", json!({"draft": {"screen": "software", "profiles": ["chat"],
            "features": {"proprietary": false}}, "software": {"profiles": ["chat"], "packages": 2, "downloadBytes": 283_620_042u64,
            "withheld": 3}}), |store| {
            store.invoke_open_sheet(SharedString::from("apps"));
        }),
        ("10g-software-arch", json!({"draft": {"screen": "software", "base": "arch"}}), none),
        ("10h-software-checking", json!({"draft": {"screen": "software"}, "reviewPending": true}), none),
        ("11-review", json!({"phase": "review", "draft": {"screen": "software"}}), none),
        ("11g-review-checking", json!({"phase": "review", "reviewPending": true, "draft": {"screen": "software"}}), none),
        ("11h-review-battery-network-boot", several(json!({"phase": "review", "networkBoot": true, "onBattery": true,
            "draft": {"screen": "software", "fullName": "Christopher Alexander van Zuid-Holland"}})), none),
        ("11i-review-open", json!({"phase": "review", "draft": {"screen": "software", "encrypted": false}}), none),
        ("11d-review-arch", json!({"phase": "review", "draft": {"screen": "software", "base": "arch"}}), none),
        ("11e-review-summary", json!({"phase": "review", "draft": {"screen": "software"}}), |store| {
            store.invoke_open_sheet(SharedString::from("summary"));
        }),
        ("11f-review-hostname", json!({"phase": "review", "draft": {"screen": "software"}}), |store| {
            store.invoke_open_sheet(SharedString::from("hostname"));
        }),
        ("11a-review-software", several(json!({"phase": "review", "draft": {"screen": "software"}})), none),
        ("11b-review-test-build", json!({"phase": "review", "unreleased": true, "draft": {"screen": "software"}}), none),
        ("11c-review-offline", json!({"phase": "review", "draft": {"screen": "software"},
            "network": {"connected": false, "kind": "", "address": ""}, "software": {"online": false}}), none),
        ("12-installing", json!({"phase": "installing", "stage": 4, "elapsed": 754, "diskTouched": true,
            "message": "Building and downloading packages", "progress": {"done": 2158, "total": 3376, "name": "firefox-151.0"}}), none),
        ("12d-installing-first-look", json!({"phase": "installing", "stage": 0, "elapsed": 3, "message": "Checking the selected disk…"}), none),
        ("12e-installing-boot-loader", json!({"phase": "installing", "stage": 4, "elapsed": 1130, "diskTouched": true, "networkBoot": true,
            "message": "Building and downloading packages", "step": "Setting up the boot loader…",
            "progress": {"done": 3376, "total": 3376, "name": ""}}), none),
        ("12f-installing-arch-apps", json!({"phase": "installing", "stage": 4, "elapsed": 1130, "diskTouched": true, "onBattery": true,
            "draft": {"base": "arch"}, "step": "Installing chatgpt from its vendor…", "progress": {"done": 1342, "total": 1342, "name": ""}}), none),
        ("12b-installing-prepare", json!({"phase": "installing", "stage": 2, "elapsed": 9, "diskTouched": true,
            "message": "Creating the encrypted disk"}), none),
        ("12c-installing-finish", json!({"phase": "installing", "stage": 5, "elapsed": 1210, "diskTouched": true,
            "message": "Creating your account", "progress": {"done": 3376, "total": 3376, "name": ""}}), none),
        ("12a-installing-arch", json!({"phase": "installing", "stage": 3, "elapsed": 754, "diskTouched": true,
            "draft": {"base": "arch"}, "message": "Downloading and installing Arch Linux and Cybex OS…",
            "progress": {"done": 201, "total": 1342, "name": "hyprland-0.57.1"}}), none),
        ("13-done", json!({"phase": "complete", "stage": 6, "diskTouched": true,
            "result": {"username": "ada", "hostname": "ada-cybexos", "encrypted": true}}), none),
        ("13a-done-unencrypted", json!({"phase": "complete", "stage": 6, "diskTouched": true,
            "result": {"username": "ada", "hostname": "ada-cybexos", "encrypted": false}}), none),
        ("13b-done-network-boot", json!({"phase": "complete", "stage": 6, "diskTouched": true, "networkBoot": true,
            "draft": {"fullName": "Christopher van Zuid-Holland"},
            "result": {"username": "christophervanzuidholland", "hostname": "christopher-cybexos", "encrypted": false}}), none),
        ("14a-stopped-legacy-bios", json!({"phase": "error", "firmware": {"uefi": false, "secureBoot": false},
            "error": "Boot this installer in UEFI mode. Nothing has been erased"}), none),
        ("14-stopped-secure-boot", json!({"phase": "error", "firmware": {"uefi": true, "secureBoot": true},
            "error": "Secure Boot is on. Turn it off in the firmware settings to install Cybex OS; the installer never turns it off for you. Nothing has been erased."}), none),
        ("15-failed", json!({"phase": "error", "diskTouched": true,
            "progress": {"done": 2158, "total": 3376, "name": "firefox-151.0"},
            "failure": {"code": "download", "retry": true, "stage": 4, "elapsed": 1114},
            "error": "Command nixos-install failed (exit 1). See the installation details."}), none),
        ("15a-failed-final", json!({"phase": "error", "diskTouched": true,
            "failure": {"code": "disk", "retry": false, "stage": 2, "elapsed": 31},
            "error": "Command mkfs.ext4 failed (exit 1). See the installation details."}), none),
        ("15b-failed-in-use", json!({"phase": "error", "stage": 6, "diskTouched": true, "restartRequired": true,
            "failure": {"code": "disk", "retry": false, "stage": 6, "elapsed": 953}, "error": "Command umount failed (exit 32)"}), none),
        ("15c-failed-unknown", json!({"phase": "error", "diskTouched": true, "restartRequired": true,
            "failure": {"code": "interrupted", "retry": false}, "error": "The installation ended. Its result is unknown."}), none),
        ("16-wifi", json!({"network": {"connected": false, "kind": ""}}), |store| {
            store.invoke_open_sheet(SharedString::from("wifi"));
            store.invoke_wifi_select(0);
        }),
        ("17-keyboard", json!({}), |store| store.invoke_open_sheet(SharedString::from("keyboard"))),
        ("17a-checks", json!({}), |store| store.invoke_open_sheet(SharedString::from("checks"))),
        ("17b-language", json!({}), |store| store.invoke_open_sheet(SharedString::from("language"))),
        ("17c-gpu", json!({"phase": "review", "draft": {"screen": "software"}}), |store| store.invoke_open_sheet(SharedString::from("gpu"))),
        ("18-tools", json!({"draft": {"screen": "disk"}}), |store| store.invoke_open_sheet(SharedString::from("tools"))),
        ("18a-tools-reduced-motion", json!({"phase": "loading", "message": "Checking this installation medium…", "disks": []}), |store| {
            store.invoke_toggle_reduced_motion();
            store.invoke_open_sheet(SharedString::from("tools"));
        }),
        ("19-log", json!({"phase": "installing", "stage": 4, "elapsed": 754, "diskTouched": true}), |store| {
            store.invoke_open_sheet(SharedString::from("log"));
            store.set_details(SharedString::from(
                "2026-10-23 19:14:02 UTC · Configured DNS servers: 127.0.0.53\n2026-10-23 19:14:03 UTC · Verified HTTPS access to https://cache.nixos.org/nix-cache-info.\n$ sgdisk --zap-all /dev/nvme0n1\n$ cryptsetup luksFormat --type luks2 --batch-mode --key-file - /dev/nvme0n1p2\n$ mkfs.ext4 -L cybexos-root /dev/mapper/cybexos-install-root\n$ nixos-install --root /run/cybexos-install-q3k/target --flake path:/run/…#cybexos --no-root-passwd --no-channel-copy\ncopying path '/nix/store/7xk…-linux-7.2.4' from 'auto'...\ncopying path '/nix/store/m2c…-hyprland-0.56.2' from 'auto'...\ncopying path '/nix/store/s9a…-steam-1.0.0.85' from 'https://cache.nixos.org'...",
            ));
            store.set_details_note(SharedString::from("Private log /run/cybexos-installer.log. Passwords never appear here."));
        }),
        ("19a-log-failure", json!({"phase": "error", "stage": 4, "diskTouched": true,
            "failure": {"code": "build", "retry": false, "stage": 4, "elapsed": 754}, "error": "Command nixos-install failed (exit 1)"}), |store| {
            store.invoke_open_sheet("log".into());
            store.set_details("error: builder for 'initrd.drv' failed with exit code 1".into());
            store.set_details_note("The latest part of /run/cybexos-installer.log. Passwords never appear in it.".into());
        }),
        ("21-reconnecting", json!({}), |store| store.set_connected(false)),
        ("22-installing-waiting", json!({"phase": "installing", "stage": 4, "elapsed": 754, "diskTouched": true,
            "message": "Connection interrupted. Reconnect Ethernet or Wi-Fi; installation will resume automatically.",
            "progress": {"done": 2158, "total": 3376, "name": "firefox-151.0"},
            "network": {"connected": false, "kind": "", "address": "", "ethernetCable": false}}), none),
        ("23a-other-installer", json!({"phase": "error", "diskTouched": null, "failure": {"code": "other-installer", "retry": false},
            "error": "An installation that started before this screen restarted is still running. This screen goes on when it has finished."}), none),
        ("23-stopped-failure", json!({"phase": "error",
            "error": "The installation download service could not be reached. Check the internet connection, proxy and system clock, then retry."}), none),
    ]
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.len() < 2 {
        eprintln!("usage: installer-preview <static.json> <out-dir> [WIDTHxHEIGHT] [scale] [scenario…] [locale=nl_NL.UTF-8] [--reduce-motion]");
        std::process::exit(2);
    }
    let statics = std::fs::read_to_string(&args[0]).expect("read static.json");
    let out = PathBuf::from(&args[1]);
    std::fs::create_dir_all(&out).expect("create output directory");
    let (width, height) = args
        .get(2)
        .and_then(|r| r.split_once('x'))
        .map(|(w, h)| (w.parse().unwrap_or(1280u32), h.parse().unwrap_or(800u32)))
        .unwrap_or((1280, 800));
    let scale: f32 = args.get(3).and_then(|s| s.parse().ok()).unwrap_or(1.0);
    let reduced = args.iter().any(|arg| arg == "--reduce-motion");
    let (locale, only): (Vec<&String>, Vec<&String>) =
        args.iter().skip(4).filter(|arg| *arg != "--reduce-motion").partition(|arg| arg.starts_with("locale="));
    let locale = locale.first().map(|arg| arg["locale=".len()..].to_string());

    let window = MinimalSoftwareWindow::new(RepaintBufferType::NewBuffer);
    slint::platform::set_platform(Box::new(Headless { window: window.clone() })).expect("headless platform");
    window.dispatch_event(WindowEvent::ScaleFactorChanged { scale_factor: scale });
    window.set_size(PhysicalSize::new(width, height));
    let ui = InstallerWindow::new().expect("window");
    ui.show().expect("show");
    let app = App::new(&ui, Client::offline());
    app.borrow_mut().set_preview_time(MOMENT);
    let mut statics = parse(&statics).expect("static message: run cybexos-installerd --dump-static");
    if let Message::Static(data) = &mut statics {
        if data.version.is_empty() {
            data.version = "1.0.0".into(); // Only the medium has a release of its own.
        }
    }
    // Without the catalogue the daemon offers no profiles, and the Software
    // renders would show an empty step instead of the release's cards.
    let selected = |name: &str| only.is_empty() || only.iter().any(|o| name.contains(o.as_str()));
    if let Message::Static(data) = &statics {
        if data.software.profiles.is_empty() && scenarios().iter().any(|&(name, ..)| name.contains("software") && selected(name)) {
            eprintln!("installer-preview: static.json has no software profiles; cybexos-installerd found no \
                       desktop/software/catalogue.json. Dump it from a full checkout or set CYBEXOS_INSTALLER_SOFTWARE.");
            std::process::exit(2);
        }
    }
    App::message(&app, statics);

    for (name, mut patch, setup) in scenarios() {
        if !selected(name) {
            continue;
        }
        // Every picture starts from a new connection: no password or name of the one before.
        App::handle(&app, Event::Disconnected);
        App::handle(&app, Event::Connected);
        let store = ui.global::<Store>();
        store.set_sheet(SharedString::from(""));
        store.set_reduced_motion(reduced);
        if let Some(locale) = &locale {
            merge(&mut patch, json!({"draft": {"locale": locale}}));
        }
        App::message(&app, state(patch));
        store.set_connected(true);
        setup(&store);
        let picture = art::finished(&App::resting_art(&store), (1280.0 * scale) as usize, (800.0 * scale) as usize);
        store.set_art(slint::Image::from_rgb8(picture));
        if name.ends_with("-scrolled") {
            // Show the end of a long sheet, as the mouse wheel would.
            render(&window, width, height, &out.join(format!("{name}.png")));
            window.dispatch_event(WindowEvent::PointerScrolled {
                position: slint::LogicalPosition::new(640.0, 400.0),
                delta_x: 0.0,
                delta_y: -2000.0,
            });
        }
        draw(&window, width, height);
        CLOCK.fetch_add(4, Ordering::SeqCst);
        render(&window, width, height, &out.join(format!("{name}.png")));
    }
}

fn draw(window: &MinimalSoftwareWindow, width: u32, height: u32) -> Vec<Rgb8Pixel> {
    window.request_redraw();
    slint::platform::update_timers_and_animations();
    let mut buffer = vec![Rgb8Pixel::default(); (width * height) as usize];
    window.draw_if_needed(|renderer| {
        renderer.render(&mut buffer, width as usize);
    });
    buffer
}

fn render(window: &MinimalSoftwareWindow, width: u32, height: u32, path: &Path) {
    let buffer = draw(window, width, height);
    let bytes: Vec<u8> = buffer.iter().flat_map(|p| [p.r, p.g, p.b]).collect();
    image::save_buffer(path, &bytes, width, height, image::ColorType::Rgb8).expect("write png");
    println!("{}", path.display());
}
