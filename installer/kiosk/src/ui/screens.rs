//! Screen-specific snapshot projections (welcome, disk, account, software, review, progress, network).

use std::collections::HashMap;
use std::time::Instant;

use serde_json::{json, Value};
use slint::{Image, Model, ModelRc, VecModel};

use crate::lang::{number, said, t, tf};
use crate::names;
use crate::protocol::{human_size, Disk, State};
use crate::software;
use crate::{AppTile, Check, CustomRow, DiskPart, DiskRow, ProfileCard, Store, SummaryRow, WifiRow};

use super::{filesystem_label, format_elapsed, model, s, App};

const STAGES: [&str; 6] = [
    text!("Preparing the disk"),
    text!("Creating filesystems and encryption"),
    text!("Recording hardware and your configuration"),
    text!("Building and installing your desktop"),
    text!("Setting up your account and keyboard"),
    text!("Keeping the tested sources and finishing"),
];

// The worker's Arch Linux stages (installer/cybexos-install, install_arch).
const ARCH_STAGES: [&str; 6] = [
    text!("Preparing the disk"),
    text!("Creating snapshots and encryption"),
    text!("Downloading and installing Arch Linux"),
    text!("Recording hardware and your configuration"),
    text!("Setting up your account and keyboard"),
    text!("Installing the boot loader and first snapshot"),
];

const TIPS: [(&[&str], &str); 6] = [
    (&["Super", "Space"], text!("opens the launcher: apps, files, calculator and web apps in one place.")),
    (&["Super", "Return"], text!("opens a terminal. Fish is already set up.")),
    (&["Super", "K"], text!("shows every keyboard shortcut the desktop actually has.")),
    (&["Super", "Tab"], text!("opens the window overview with live thumbnails.")),
    (&["Super", "I"], text!("opens Ask Cybex, the assistant. Hold it to dictate.")),
    (&["Super", "Ctrl", "V"], text!("opens clipboard history. Ctrl+P pins an entry.")),
];

impl App {
    pub(super) fn apply_welcome(&self, store: &Store, state: &State) {
        let phase = state.phase.as_str();
        store.set_unreleased(state.unreleased || phase == "development");
        store.set_disk_stale(phase == "setup" && state.disk_changed);
        let started = !matches!(phase, "loading" | "development" | "preflight");
        let mut checks = Vec::new();
        let firmware = if !state.firmware.uefi {
            Check { label: s(t("Firmware")), value: s(t("Legacy BIOS boot")), detail: s(t("Start the installer in UEFI mode")), state: 4 }
        } else if state.firmware.secure_boot {
            Check { label: s(t("Firmware")), value: s(t("UEFI · Secure Boot on")), detail: s(t("Turn it off in the firmware settings to install")), state: 4 }
        } else {
            Check { label: s(t("Firmware")), value: s(t("UEFI · Secure Boot off")), detail: s(""), state: 0 }
        };
        checks.push(firmware);
        let net = &state.network;
        let network_issue = state.hardware.get("networkIssues").and_then(Value::as_array)
            .and_then(|issues| issues.first()).and_then(Value::as_str).unwrap_or("");
        checks.push(if net.connected {
            let kind = if net.kind == "wifi" { format!("Wi-Fi · {}", net.name) } else { format!("Ethernet · {}", net.interface) };
            let address = if net.address.is_empty() { String::new() } else { format!(" · {}", net.address) };
            Check { label: s(t("Network")), value: s(format!("{kind}{address}")), detail: s(network_issue), state: if network_issue.is_empty() { 0 } else { 3 } }
        } else if net.busy && net.wifi.interface.is_empty() && !net.ethernet_cable {
            Check { label: s(t("Network")), value: s(t("Looking for a connection…")), detail: s(""), state: 1 }
        } else {
            Check {
                label: s(t("Network")),
                value: s(t(if net.ethernet_cable { text!("Cable connected, no address yet") } else { text!("Not connected") })),
                detail: s(if state.network_boot {
                    t("Keep the network cable connected until installation finishes.")
                } else if network_issue.is_empty() {
                    t("Needed to download parts of your desktop")
                } else {
                    network_issue.to_string()
                }),
                state: 3,
            }
        });
        checks.push(match phase {
            "loading" => Check { label: s(t("Release")), value: s(t("Verifying this installation medium…")), detail: s(&net.message), state: 1 },
            "development" => Check { label: s(t("Release")), value: s(t("Unreleased development build")), detail: s(t("Use only on a disposable or backed-up disk")), state: 3 },
            "preflight" if state.preflight.as_ref().is_some_and(|p| p.kind == "network") => {
                Check { label: s(t("Release")), value: s(format!("Cybex OS {}", self.statics.version)), detail: s(t("Bundled installation source, verified")), state: 0 }
            }
            "preflight" => Check { label: s(t("Release")), value: s(t("Could not be verified")), detail: s(t("The first screen says why")), state: 4 },
            // An accepted test build stays a warning; it never reads as a release.
            _ if state.unreleased => Check { label: s(t("Release")), value: s(tf("Test build {}", &[&self.statics.version])), detail: s(t("Unreleased, for a disposable or backed-up disk")), state: 3 },
            _ => Check { label: s(t("Release")), value: s(format!("Cybex OS {}", self.statics.version)), detail: s(t("Bundled installation source, verified")), state: 0 },
        });
        let available = state.disks.iter().filter(|d| d.available).count();
        checks.push(if !started {
            Check { label: s(t("Disks")), value: s(t("Checked after the release")), detail: s(""), state: 2 }
        } else if state.scanning {
            Check { label: s(t("Disks")), value: s(t("Looking for disks…")), detail: s(""), state: 1 }
        } else if state.disk_changed {
            Check { label: s(t("Disks")), value: s(t("The disk you chose changed")), detail: s(t("Search again on the disk step")), state: 3 }
        } else if available == 0 {
            // The first disk's own reason says more than the size every disk needs.
            let reason = state.disks.first().filter(|d| !d.reason.is_empty()).map(|d| said(&d.reason));
            let needed = || tf("Needs a disk of at least {} GiB", &[&self.statics.layout.get("minimumDiskGiB").and_then(Value::as_i64).unwrap_or(64).to_string()]);
            Check { label: s(t("Disks")), value: s(tf("{} found · none can be used", &[&state.disks.len().to_string()])), detail: s(reason.unwrap_or_else(needed)), state: 3 }
        } else {
            Check { label: s(t("Disks")), value: s(tf("{} found · {} can be used", &[&state.disks.len().to_string(), &available.to_string()])), detail: s(""), state: 0 }
        });
        let graphics = if state.graphics.is_empty() { t("Basic display") } else { state.graphics.join(" + ") };
        let graphics_blocker = state.hardware.get("blockers").and_then(Value::as_array)
            .and_then(|items| items.first()).and_then(Value::as_str).unwrap_or("");
        let graphics_detail = state.hardware.get("graphicsDetail").and_then(Value::as_str)
            .map_or_else(|| t("Not tested on this computer"), str::to_string);
        checks.push(Check {
            label: s(t("Graphics")),
            value: s(graphics),
            detail: s(if graphics_blocker.is_empty() { graphics_detail } else { graphics_blocker.to_string() }),
            state: if graphics_blocker.is_empty() { 2 } else { 4 },
        });
        let (support_identity, support_detail) = state.hardware_support();
        store.set_hardware_identity(s(&support_identity));
        store.set_hardware_detail(s(&support_detail));
        checks.push(Check {
            label: s(t("Hardware")), value: s(support_identity), detail: s(support_detail), state: 2,
        });
        let gib = state.memory as f64 / 1_073_741_824.0;
        checks.push(Check {
            label: s(t("Memory")),
            value: s(format!("{:.0} GB", (state.memory as f64 / 1e9).round())),
            detail: s(if gib < 7.5 { t("Under 8 GB: the installation can be slow") } else { String::new() }),
            state: if gib < 7.5 { 3 } else { 0 },
        });
        let running = checks.iter().any(|c| c.state == 1);
        // A missing connection alone is a step, not a fault: the screen asks
        // for Wi-Fi. Older services report it as an unverified medium.
        let needs_network = !net.connected
            && match &state.preflight {
                Some(preflight) => preflight.kind == "network",
                None => phase == "preflight",
            };
        let line = if !graphics_blocker.is_empty() {
            // Its own words stand above Start.
            t("Check this computer")
        } else {
            checks.iter().find(|c| c.state >= 3 && !(started && c.label == t("Release"))).map_or(String::new(), |c| {
            if c.detail.is_empty() || c.state == 4 { c.value.to_string() } else { format!("{} · {}", c.value, c.detail) }
            })
        };
        store.set_check_line(s(line));
        store.set_needs_network(needs_network);
        store.set_checks(model(store.get_checks(), checks));
        store.set_busy(running);
        store.set_hardware_blocker(s(if phase == "setup" { t(graphics_blocker) } else { String::new() }));
        store.set_can_start(phase == "setup" && !state.scanning && graphics_blocker.is_empty());
        store.set_offline(!net.connected);
        store.set_development(phase == "development");
        store.set_development_message(s(t(if state.message.is_empty() { "This is an unreleased development build." } else { state.message.as_str() })));
        store.set_preflight_error(s(if phase == "preflight" && !needs_network { said(&state.error) } else { String::new() }));
    }

    pub(super) fn apply_disks(&self, store: &Store, state: &State) {
        let (usable, unusable): (Vec<&Disk>, Vec<&Disk>) = state.disks.iter().partition(|d| d.available);
        let rows: Vec<DiskRow> = usable
            .into_iter()
            .chain(unusable)
            .map(|d| {
                let labels = disk_labels(d);
                let contents = if labels.is_empty() { t("empty or unrecognised") } else { tf("has {}", &[&labels.join(", ")]) };
                DiskRow {
                    path: s(&d.path),
                    model: s(if d.model.is_empty() { t("Disk") } else { d.model.clone() }),
                    size: s(human_size(d.size)),
                    bus: s(&d.bus),
                    contents: s(contents),
                    serial: s(format!("{} · {} GiB", serial(d), d.size / 1_073_741_824)),
                    available: d.available,
                    reason: s(said(&d.reason)),
                    selected: d.path == state.draft.disk,
                    removable: d.bus == "USB",
                }
            })
            .collect();
        store.set_disks(model(store.get_disks(), rows));
        store.set_hidden_disks(state.disks.iter().filter(|d| !d.available).count() as i32);
        store.set_encrypted(state.draft.encrypted);
        store.set_disk_chosen(!state.scanning && state.disks.iter().any(|d| d.available && d.path == state.draft.disk));
        if let Some(disk) = state.disks.iter().find(|d| d.available && d.path == state.draft.disk) {
            store.set_disk_size(s(human_size(disk.size)));
            store.set_disk_name(s(disk_name(disk)));
            store.set_disk_bus(s(device(disk)));
            // What was recognised is there. What wasn't can still be somebody's
            // files, so an unreadable disk is never called empty.
            let labels = disk_labels(disk);
            store.set_disk_contents(s(if labels.is_empty() {
                t("Nothing on this disk was recognised")
            } else {
                tf("Found on this disk · {}", &[&labels.join(", ")])
            }));
            store.set_disk_takes(s(t("erases all files and partitions on this disk.")));
            store.set_disk_parts(model(store.get_disk_parts(), parts(disk)));
        }
        store.set_other_disks(state.disks.iter().filter(|d| d.available && d.path != state.draft.disk).count() as i32);
        store.set_base_error(s(if state.phase == "setup" && state.draft.screen == "system" { said(&state.error) } else { String::new() }));
        store.set_disk_error(s(if state.phase == "setup" && state.draft.screen == "disk" { said(&state.error) } else { String::new() }));
    }

    pub(super) fn apply_account(&mut self, store: &Store, state: &State) {
        let draft = &state.draft;
        if !self.synced_account {
            // After a (re)connect the daemon's draft fills the fields once;
            // from then on typing here is the source and is sent as drafts.
            self.synced_account = true;
            self.user_edited = draft.user_edited;
            self.host_edited = draft.host_edited;
            store.set_full_name(s(&draft.full_name));
            store.set_username(s(&draft.username));
            store.set_hostname(s(if draft.host_edited && !draft.hostname.is_empty() {
                draft.hostname.clone()
            } else {
                names::hostname_for(&draft.username)
            }));
            self.update_account(store, "", "");
        }
        store.set_unlock_note(s(if draft.encrypted {
            t("Use at least 8 characters. You’ll also need this password to unlock the disk.")
        } else {
            t("At least 8 characters.")
        }));
        let error = if state.phase == "setup" && state.draft.screen == "account" { said(&state.error) } else { String::new() };
        store.set_account_error(s(&error));
    }

    pub(super) fn update_account(&self, store: &Store, user_note: &str, host_note: &str) {
        let username = store.get_username().to_string();
        let hostname = store.get_hostname().to_string();
        let full_name = store.get_full_name().to_string();
        store.set_name_help(s(t(names::full_name_problem(&full_name).unwrap_or(""))));
        let reserved = self.reserved.iter().any(|r| *r == username) || username.starts_with("nixbld");
        let (help, tone) = if !user_note.is_empty() {
            (user_note.to_string(), 3)
        } else if username.is_empty() {
            (t("Lowercase letters, digits and hyphens. Starts with a letter."), 0)
        } else if reserved {
            (tf("“{}” is reserved by the system.", &[&username]), 2)
        } else {
            (String::new(), 1)
        };
        store.set_username_help(s(help));
        store.set_username_tone(tone);
        let trailing_hyphen = hostname.ends_with('-');
        let host_reserved = matches!(hostname.as_str(), "root" | "nixos");
        let host_valid = names::is_valid(&hostname) && !trailing_hyphen && !host_reserved;
        let (host_help, host_tone) = if trailing_hyphen {
            (t("The computer name can't end with a hyphen."), 2)
        } else if host_reserved {
            (tf("“{}” is reserved by the system.", &[&hostname]), 2)
        } else if !host_note.is_empty() {
            (host_note.to_string(), 3)
        } else if !host_valid {
            (t("Lowercase letters, digits and hyphens. Starts with a letter."), if hostname.is_empty() { 0 } else { 2 })
        } else if self.state.as_ref().is_none_or(|st| st.draft.feature("localNetworkServices")) {
            (tf("Visible on your network as {}.local", &[&hostname]), 0)
        } else {
            (String::new(), 0)
        };
        store.set_hostname_help(s(host_help));
        store.set_hostname_tone(host_tone);
        let password = store.get_password();
        let confirm = store.get_confirm();
        let length = password.chars().count();
        // The same limits as the service's (lifecycle/cybexos/credentials.py).
        let too_long = password.len() > 256;
        let forbidden = password.as_str().contains(['\0', '\n', '\r']);
        store.set_password_too_long(too_long);
        let (confirm_help, confirm_tone) = if too_long {
            (text!("Use a shorter password: 256 characters at most, fewer with accents or symbols."), 2)
        } else if forbidden {
            (text!("Use a password without line breaks."), 2)
        } else if length < 8 && (length > 0 || !confirm.is_empty()) {
            (text!("At least 8 characters."), if confirm.is_empty() { 0 } else { 2 })
        } else if confirm.is_empty() {
            ("", 0)
        } else if confirm == password {
            ("", 1)
        } else if !password.starts_with(confirm.as_str()) {
            (text!("The two passwords differ."), 2)
        } else {
            (text!("Finish repeating your password."), 0)
        };
        store.set_confirm_help(s(t(confirm_help)));
        store.set_confirm_tone(confirm_tone);
        store.set_can_review(
            names::is_valid(&username)
                && !reserved
                && host_valid
                && names::full_name_problem(&full_name).is_none()
                && length >= 8
                && !too_long
                && !forbidden
                && confirm == password,
        );
    }

    /// Back from Review, to a step or to Apps, or stop a check that is still running.
    pub(super) fn leave_review(&mut self, store: &Store) {
        self.drop_confirmation(store);
        self.leaving_review = true;
        store.set_review_busy(false);
        self.send(json!({"action": "back"}));
    }

    /// The computer name the service has, or the one that follows the username.
    pub(super) fn restore_hostname(&mut self, store: &Store) {
        let Some(draft) = self.state.as_ref().map(|state| state.draft.clone()) else { return };
        self.host_edited = draft.host_edited;
        store.set_hostname(s(if draft.host_edited && !draft.hostname.is_empty() {
            draft.hostname
        } else {
            names::hostname_for(&store.get_username())
        }));
        self.update_account(store, "", "");
    }

    /// Ask the worker for a review of the plan. The passwords stay here until then.
    pub(super) fn request_review(&mut self, store: &Store) {
        if !store.get_disk_chosen() {
            // The chosen disk is gone or was replaced: there is nothing to review without another choice.
            store.set_screen(s("disk"));
            self.draft(json!({"screen": "disk"}));
            self.sync_art(store);
            return;
        }
        self.update_account(store, "", "");
        if !store.get_can_review() {
            // A restarted screen (a keyboard change) has no password yet.
            store.set_screen(s("account"));
            self.draft(json!({"screen": "account"}));
            self.sync_art(store);
            return;
        }
        // Installing downloads packages, so the review waits for a connection.
        if store.get_offline() {
            return;
        }
        self.send_review(store, json!({
            "action": "review",
            "password": store.get_password().as_str(),
            "confirm": store.get_confirm().as_str(),
        }));
    }

    // ── software ─────────────────────────────────────────────────────────────

    pub(super) fn load_software(&mut self) {
        let software = &self.statics.software;
        let mut icons = HashMap::new();
        let included = software.profiles.iter().flat_map(|profile| profile.includes.iter().map(|item| &item.icon));
        for icon in software.apps.values().map(|app| &app.icon).chain(included) {
            if icon.starts_with('/') && icon.ends_with(".png") && !icons.contains_key(icon) {
                if let Ok(image) = Image::load_from_path(std::path::Path::new(icon)) {
                    icons.insert(icon.clone(), image);
                }
            }
        }
        self.icons = icons;
        self.tiles = software
            .profiles
            .iter()
            .map(|profile| {
                let tiles: Vec<AppTile> = software::tiles(profile, software)
                    .into_iter()
                    .map(|tile| {
                        let icon = self.icons.get(tile.icon).cloned();
                        AppTile {
                            name: s(tile.name),
                            mono: s(if tile.mono || icon.is_none() { software::monogram(tile.name) } else { String::new() }),
                            icon: icon.clone().unwrap_or_default(),
                            dim: icon.map(|icon| grey(&icon)).unwrap_or_default(),
                        }
                    })
                    .collect();
                (profile.id.clone(), ModelRc::new(VecModel::from(tiles)))
            })
            .collect();
    }

    pub(super) fn apply_software(&self, store: &Store, state: &State) {
        let draft = &state.draft;
        let software = &self.statics.software;
        let online = state.network.connected;
        let proprietary = draft.feature("proprietary");
        let arch = draft.arch();
        let cards: Vec<ProfileCard> = software
            .profiles
            .iter()
            .map(|profile| {
                let available = (profile.on_medium && !arch) || online;
                let (size, tone) = software::size_tag(profile, online, arch);
                ProfileCard {
                    id: s(&profile.id),
                    name: s(t(software::beam(profile))),
                    summary: s(t(&profile.summary)),
                    selected: draft.profiles.contains(&profile.id),
                    available,
                    size: s(size),
                    size_tone: s(tone),
                    apps: self.tiles.get(&profile.id).cloned().unwrap_or_default(),
                }
            })
            .collect();
        store.set_profiles(model(store.get_profiles(), cards));
        store.set_software_note(s(software::note(software, &state.software, arch)));
        store.set_software_error(s(if state.phase == "setup" && draft.screen == "software" { said(&state.error) } else { String::new() }));

        // The Customize sheet: each chosen profile's apps, then the switches.
        let row = |kind: i32, id: &str, title: String, detail: String| CustomRow {
            kind,
            id: s(id),
            title: s(title),
            detail: s(detail),
            enabled: true,
            ..CustomRow::default()
        };
        let mut rows = Vec::new();
        let chosen = software::customized(software, draft);
        if chosen.is_empty() {
            rows.push(row(3, "", t("Nothing is chosen yet: only the basics are installed. Turn on a beam first."), String::new()));
        }
        for profile in chosen {
            rows.push(row(0, &profile.id, t(&profile.name), String::new()));
            for id in &profile.apps {
                let Some(app) = software.apps.get(id) else { continue };
                let allowed = app.free || proprietary;
                let detail = match (app.free, proprietary) {
                    (true, _) if arch => text!("Downloads while it installs"),
                    (true, _) => text!("From NixOS"),
                    (false, true) => text!("Straight from the maker · proprietary"),
                    (false, false) => text!("Proprietary · turned off below"),
                };
                let icon = self.icons.get(&app.icon).cloned();
                rows.push(CustomRow {
                    mono: s(if icon.is_none() { software::monogram(&app.name) } else { String::new() }),
                    icon: icon.unwrap_or_default(),
                    on: allowed && !draft.apps_off.contains(id),
                    enabled: allowed,
                    ..row(1, id, app.name.clone(), t(detail))
                });
            }
            if !profile.includes.is_empty() {
                let names: Vec<&str> = profile.includes.iter().map(|item| item.name.as_str()).collect();
                rows.push(row(3, "", tf("Also includes {}.", &[&names.join(" · ")]), String::new()));
            }
        }
        rows.push(row(0, "", t("System features"), String::new()));
        for (key, name, detail) in &self.statics.features {
            rows.push(CustomRow {
                symbol: s(software::feature_icon(key)),
                on: draft.feature(key),
                ..row(2, key, t(name), t(detail))
            });
            if key == "proprietary" && !proprietary {
                let mut note = row(3, "", t("Off: Steam, Chrome, 1Password, Claude Code and other proprietary apps are left out. Codex still comes along."), String::new());
                note.warn = true;
                rows.push(note);
            }
        }
        let height: f32 = rows.iter().map(|r| match r.kind { 0 => 40.0, 3 => 46.0, _ => 52.0 }).sum();
        store.set_custom_height(height);
        store.set_custom_rows(model(store.get_custom_rows(), rows));
    }

    pub(super) fn apply_review(&self, store: &Store, state: &State) {
        let draft = &state.draft;
        // Hardware facts remain useful even before a disk has been selected.
        store.set_nvidia(state.nvidia());
        store.set_nvidia_open(draft.nvidia_open);
        let selection = state.hardware.get("nvidiaSelection");
        store.set_nvidia_open_available(selection.and_then(|s| s.get("open")).and_then(Value::as_bool).unwrap_or(true));
        store.set_nvidia_closed_available(selection.and_then(|s| s.get("closed")).and_then(Value::as_bool).unwrap_or(true));
        store.set_gpu_names(s(if state.graphics.is_empty() { t("NVIDIA graphics") } else { state.graphics.join(" + ") }));
        // A finished review always has a name. Without one, the service and this
        // screen are not of the same medium, and no confirmation would count.
        let unnamed = state.phase == "review" && !state.review_pending && state.review_id.is_empty();
        store.set_can_confirm(!unnamed);
        store.set_review_error(s(if unnamed {
            t("Restart from the installation medium.")
        } else if state.phase == "review" {
            said(&state.error)
        } else {
            String::new()
        }));
        let Some(disk) = state.disks.iter().find(|d| d.path == draft.disk) else { return };
        let model_name = if disk.model.is_empty() { tf("Disk {}", &[&disk.path]) } else { disk.model.clone() };
        store.set_erase_heading(model(store.get_erase_heading(), vec![s(t("Erase this disk?"))]));
        store.set_plan_disk(s(format!("{} · {}", human_size(disk.size), disk_name(disk))));
        store.set_plan_device(s(device(disk)));
        store.set_plan_base(s(if draft.arch() { "Arch Linux" } else { "NixOS" }));
        store.set_plan_name(s(names::given_or_user(&draft.full_name, &draft.username)));
        store.set_plan_apps(s(software::plan(&self.statics.software, &state.software)));
        let labels = disk_labels(disk);
        let including = if labels.is_empty() { String::new() } else { tf(", including {}", &[&labels.join(", ")]) };
        store.set_erase_detail(s(tf("Every partition and file on {} ({}) will be deleted{}.", &[&model_name, &format!("{}, {}", disk.path, human_size(disk.size)), &including])));
        let now = self.now();
        let zone_title = self.zones.as_ref().and_then(|z| z.get(&draft.timezone)).map(|z| z.city.clone()).unwrap_or_else(|| draft.timezone.clone());
        let clock = self.zones.as_ref().map(|z| z.clock(&draft.timezone, now, false)).unwrap_or_default();
        let offset = self.zones.as_ref().map(|z| z.long_offset(&draft.timezone, now)).unwrap_or_default();
        let language = self.statics.languages.iter().find(|l| l.0 == draft.locale).map_or(draft.locale.clone(), |l| l.1.clone());
        let layout = self.statics.layouts.iter().find(|l| l.0 == draft.layout);
        let console = layout.map_or(draft.layout.clone(), |l| l.2.clone());
        let hostname = if draft.host_edited && !draft.hostname.is_empty() { draft.hostname.clone() } else { names::hostname_for(&draft.username) };
        let keyboard = tf("{} keyboard", &[&super::layout_code(&draft.layout)]);
        store.set_plan_facts(s(format!("{language} · {keyboard} · {zone_title} · {hostname}")));
        let row = |label: &str, value: String, detail: String, action: &str, action_label: &str, warn: bool, mono: bool| SummaryRow {
            label: s(t(label)),
            value: s(value),
            detail: s(t(&detail)),
            action: s(action),
            action_label: s(t(action_label)),
            warn,
            mono,
        };
        let account = if draft.full_name.trim().is_empty() { draft.username.clone() } else { format!("{} · {}", draft.full_name.trim(), draft.username) };
        let mut left = vec![
            row(
                text!("Account"),
                account,
                format!("{} · /home/{}", if draft.encrypted { t("signed in once the disk opens") } else { t("signs in with the password") }, draft.username),
                "account",
                text!("Change"),
                false,
                false,
            ),
            row(text!("Time zone"), format!("{clock} · {zone_title}"), format!("{} · {offset}", draft.timezone), "timezone", text!("Change"), false, false),
            row(
                text!("Encryption"),
                if draft.encrypted { t("On · LUKS2") } else { t("Off · readable by anyone with the disk") },
                if draft.encrypted { text!("your password opens it at startup").into() } else { String::new() },
                "disk",
                text!("Change"),
                !draft.encrypted,
                false,
            ),
        ];
        if state.nvidia() {
            left.push(row(
                text!("Graphics"),
                format!("NVIDIA · {}", if draft.nvidia_open { t("open driver") } else { t("proprietary driver") }),
                text!("Chosen for this computer's graphics").into(),
                "gpu",
                text!("Change"),
                false,
                false,
            ));
        }
        // The base system and where it comes from share one row, so the
        // review keeps four rows a side and needs no scrolling.
        let system = if draft.arch() {
            row(text!("System"), text!("Arch Linux").into(), text!("new versions every week, checked while it installs").into(), "system", text!("Change"), false, false)
        } else if state.unreleased {
            row(text!("System"), format!("NixOS · {}", tf("Test build {}", &[&self.statics.version])), text!("not a published release").into(), "system", text!("Change"), true, false)
        } else {
            row(text!("System"), format!("NixOS · Cybex OS {}", self.statics.version), text!("on this stick, checked").into(), "system", text!("Change"), false, false)
        };
        let right = vec![
            system,
            row(text!("Computer"), hostname, String::new(), "hostname", text!("Change"), false, true),
            row(text!("Language"), format!("{language} · {}", tf("{} keyboard", &[&t(layout.map_or(draft.layout.as_str(), |l| l.1.as_str()))])), format!("{} · {console}", draft.locale), "language", text!("Change"), false, false),
            {
                let (value, detail) = software::review(&self.statics.software, &state.software, draft.feature("proprietary"), draft.arch());
                row(text!("Software"), value, detail, "software", text!("Change"), false, false)
            },
        ];
        store.set_summary_left(model(store.get_summary_left(), left));
        store.set_summary_right(model(store.get_summary_right(), right));
    }

    pub(super) fn apply_progress(&mut self, store: &Store, state: &State, other_installer: bool) {
        let stage = state.stage.clamp(0, 6) as i32;
        let stages = if state.draft.arch() { &ARCH_STAGES } else { &STAGES };
        // What happens now, before and after the packages: the worker's name
        // for it when it has one, else the stage's.
        let title = stages[(stage.max(1) as usize - 1).min(stages.len() - 1)];
        let (title, doing) = match step_name(&state.step) {
            Some((name, doing)) => (name, doing),
            None if stage == 0 && state.phase == "installing" => (text!("Checking the disk and your choices"), ""),
            None => (title, ""),
        };
        store.set_stage_title(s(t(title)));
        let step = tf("Step {} of {}", &[&stage.max(1).to_string(), &stages.len().to_string()]);
        store.set_stage_step(s(if stage > 0 {
            step.clone()
        } else if state.disk_touched == Some(false) {
            t("Nothing is erased yet")
        } else {
            t("Getting ready")
        }));
        let copying = if state.draft.arch() { 3 } else { 4 };
        let counted = state.progress.as_ref().filter(|p| p.total > 0);
        let done = counted.map_or(0.0, |p| p.done.min(p.total) as f32 / p.total as f32);
        // The line and the rows are full only when everything is: the last
        // stages keep the last few percent.
        store.set_share(match (state.phase.as_str(), counted) {
            ("complete", _) => 1.0,
            (_, Some(_)) => 0.97 * done,
            _ if stage > copying => 0.97,
            _ => 0.0,
        });
        let counting = stage == copying && counted.is_some_and(|p| p.done < p.total) || state.phase == "error" && counted.is_some();
        // On Arch Linux every package is two steps, downloaded and then
        // installed: the screen counts the packages of one of them.
        let (count, of, name, what) = match counted {
            Some(p) if counting && state.draft.arch() => {
                let packages = p.total / 2;
                let (done, what) = if p.done < packages {
                    (p.done, tf("of {} packages downloaded", &[&number(packages)]))
                } else {
                    (p.done - packages, tf("of {} packages installed", &[&number(packages)]))
                };
                (number(done), number(packages), p.name.clone(), what)
            }
            Some(p) if counting => (number(p.done), number(p.total), p.name.clone(), tf("of {} packages", &[&number(p.total)])),
            _ => Default::default(),
        };
        store.set_count_what(s(what));
        store.set_count(s(&count));
        store.set_count_of(s(&of));
        store.set_count_name(s(if name.is_empty() && state.phase == "installing" { doing } else { &name }));
        // A new tip every twenty seconds.
        let (keys, text) = TIPS[(state.elapsed.max(0) as usize / 20) % TIPS.len()];
        store.set_tip_keys(model(store.get_tip_keys(), keys.iter().map(|k| s(*k)).collect()));
        store.set_tip_text(s(t(text)));
        // The worker waits for a lost connection with this message
        // (lifecycle/cybexos/installer_network.py); the stage card says so.
        store.set_install_waiting(state.phase == "installing" && state.message.starts_with("Connection interrupted"));
        self.elapsed_base = (state.elapsed, Instant::now());
        store.set_elapsed(s(format_elapsed(state.elapsed)));
        if let Some(result) = &state.result {
            store.set_done_name(s(names::given_name(&state.draft.full_name, &result.username)));
            store.set_done_user(s(&result.username));
            store.set_done_host(s(&result.hostname));
            store.set_done_encrypted(result.encrypted);
        }
        // Stopped before any disk change, or failed after it. An installation
        // in another worker has no known outcome yet, so it comes first.
        let error = state.error.clone();
        let (title, body, steps, action): (&str, String, Vec<&str>, &str) = if other_installer {
            (text!("Please wait."), said(&error), vec![], "wait")
        } else if state.phase == "cancelled" {
            (text!("Cancelled."), t("Start again when you are ready, and choose the disk once more."), vec![], "retry")
        } else if !state.firmware.uefi {
            (
                text!("UEFI required."),
                t("This computer started in legacy BIOS mode. Cybex OS installs only in UEFI mode."),
                vec![text!("Restart and open the boot menu (often F12, F11 or Esc)."), text!("Choose the UEFI entry for this USB stick or network."), text!("If there is none, turn UEFI boot on in the firmware settings.")],
                // A BIOS boot cannot request the firmware settings screen.
                "restart",
            )
        } else if state.firmware.secure_boot || error.contains("Secure Boot") {
            (
                text!("Secure Boot is on."),
                t("Cybex OS isn't signed for Secure Boot yet, so it installs only with Secure Boot off. The installer never turns it off for you."),
                vec![text!("Restart into the firmware settings."), text!("Turn Secure Boot off, often under Security or Boot."), text!("Save, then start this installer again.")],
                "firmware",
            )
        } else {
            (text!("Setup stopped."), tf("{}.", &[said(&error).trim_end_matches('.')]), vec![
                text!("Fix the cause, for example the network connection, and choose Try again."),
                text!("Compare the model and serial number before you choose a disk."),
                text!("If it stops again, open Show details and keep the message."),
            ], "retry")
        };
        store.set_stop_title(s(t(title)));
        store.set_stop_body(s(body));
        store.set_stop_steps(model(store.get_stop_steps(), steps.into_iter().map(|step| s(t(step))).collect()));
        store.set_stop_action(s(action));
        let failure = state.failure.clone().unwrap_or_default();
        store.set_fail_reason(s(t(match failure.code.as_str() {
            "network" => text!("The internet stayed away too long."),
            "download" => text!("One download kept failing."),
            "build" => text!("One part of the system couldn't be built."),
            "disk" => text!("Something went wrong with the disk."),
            "space" => text!("The disk is too small for these choices."),
            "account" => text!("Your account couldn't be set up."),
            "arch-hold" => text!("Arch Linux is on hold today."),
            "interrupted" => text!("The installation was interrupted."),
            _ => text!("Something went wrong during the installation."),
        })));
        store.set_fail_next(s(t(if state.restart_required {
            text!("Files may be lost and the disk may not boot. Restart from the installation medium before you try again.")
        } else if failure.retry {
            text!("Files may be lost and the disk may not boot. Try again keeps your choices and asks once more before it erases.")
        } else {
            text!("Files may be lost and the disk may not boot. Start over to choose a disk and review it again.")
        })));
        store.set_fail_retry(failure.retry && !state.restart_required);
        let after = if failure.elapsed > 0 { failure.elapsed } else { state.elapsed };
        // An installation this screen didn't follow has no step or time here.
        let stopped = (after > 0).then(|| tf("Stopped after {}", &[&format_elapsed(after)]));
        let place = if !count.is_empty() { Some(tf("{} of {} packages", &[&count, &of])) } else { (stage > 0).then(|| step.clone()) };
        store.set_fail_where(s(place.into_iter().chain(stopped.clone()).collect::<Vec<_>>().join(" · ")));
        // The facts for whoever helps, beside the log.
        let version = format!("Cybex OS {}", self.statics.version);
        let code = (!failure.code.is_empty() && !other_installer).then(|| tf("Error code {}", &[&failure.code]));
        let facts = [Some(version.trim_end().to_string()), (stage > 0).then_some(step), stopped, code];
        store.set_report(s(if state.phase == "error" { facts.into_iter().flatten().collect::<Vec<_>>().join(" · ") } else { String::new() }));
        store.set_fail_message(s(if error.is_empty() { t("The installation worker stopped.") } else { said(&error) }));
    }

    pub(super) fn apply_network(&self, store: &Store, state: &State) {
        let net = &state.network;
        store.set_net_connected(net.connected);
        store.set_net_kind(s(&net.kind));
        store.set_net_name(s(&net.name));
        store.set_net_address(s(&net.address));
        store.set_net_busy(net.busy);
        store.set_net_error(s(t(&net.error)));
        store.set_net_message(s(t(&net.message)));
        store.set_wifi_device(!net.wifi.interface.is_empty());
        let rows: Vec<WifiRow> = net
            .wifi
            .networks
            .iter()
            .map(|n| {
                let security = n.security.to_uppercase();
                WifiRow {
                    ssid: s(&n.ssid),
                    bars: ((n.signal + 12) / 25).clamp(0, 4) as i32,
                    secure: !(security.is_empty() || security == "--" || security == "NONE" || security == "OPEN"),
                    enterprise: security.contains("EAP") || security.contains("802.1X"),
                    connected: n.connected,
                }
            })
            .collect();
        let selected = store.get_wifi_selected();
        let previous = (selected >= 0).then(|| store.get_wifi().row_data(selected as usize)).flatten();
        let same_network = previous.as_ref().is_some_and(|old| {
            rows.get(selected as usize).is_some_and(|new| {
                old.ssid == new.ssid && old.secure == new.secure && old.enterprise == new.enterprise
            })
        });
        // Do not retain credentials if a rescan reorders/replaces the network
        // at the selected index. Signal-only changes preserve the input field.
        if rows.iter().any(|r| r.connected) || selected >= 0 && !same_network {
            store.set_wifi_selected(-1);
        }
        store.set_wifi(model(store.get_wifi(), rows));
    }
}

/// An app's icon without its light: grey, a little darker.
fn grey(icon: &Image) -> Image {
    let Some(mut pixels) = icon.to_rgba8() else { return icon.clone() };
    for p in pixels.make_mut_slice() {
        let luma = (u32::from(p.r) * 54 + u32::from(p.g) * 183 + u32::from(p.b) * 19) * 4 / 5 / 256;
        (p.r, p.g, p.b) = (luma as u8, luma as u8, luma as u8);
    }
    Image::from_rgba8(pixels)
}

/// The worker's steps that have a name of their own (its `step`), and what they are busy with.
fn step_name(step: &str) -> Option<(&'static str, &str)> {
    if let Some(app) = step.strip_prefix("Installing ").and_then(|rest| rest.strip_suffix(" from its vendor…")) {
        // The worker names them by their recipes (arch/vendor).
        let name = match app {
            "chrome" => "Google Chrome",
            "1password" => "1Password",
            "claude-code" => "Claude Code",
            "chatgpt" => "ChatGPT",
            other => other,
        };
        return Some((text!("Installing apps from their makers"), name));
    }
    let name = match step {
        "Copying prebuilt packages from the installation medium…" => text!("Copying packages from the installation medium"),
        "Building and downloading packages" => text!("Building and installing your desktop"),
        "Setting up the boot loader…" => text!("Setting up the boot loader"),
        "Building the boot image…" => text!("Building the boot image"),
        "Writing everything to the disk…" => text!("Writing everything to the disk"),
        "Downloading Arch Linux's signed bootstrap…" => text!("Downloading Arch Linux's signed installer"),
        "Refreshing Arch Linux's signing keys…" => text!("Checking Arch Linux's signing keys"),
        "Downloading and checking 1Password…" => text!("Downloading and checking 1Password"),
        _ => return None,
    };
    Some((name, ""))
}

fn serial(disk: &Disk) -> String {
    if disk.serial.is_empty() { t("no serial number") } else { disk.serial.clone() }
}

/// Which disk this is, beside its name: how it is connected when it isn't the
/// computer's own, its path and its serial number.
fn device(disk: &Disk) -> String {
    let place = match disk.bus.as_str() {
        "USB" => t("connected by USB"),
        "SD card" => t("SD card"),
        _ => String::new(),
    };
    [place, disk.path.clone(), serial(disk)].into_iter().filter(|part| !part.is_empty()).collect::<Vec<_>>().join(" · ")
}

/// What was found on a disk, each once, the largest part first. A part that
/// can't be read counts too, unless it is as small as Windows' reserved one.
fn disk_labels(disk: &Disk) -> Vec<String> {
    let mut parts: Vec<_> = disk.parts.iter().collect();
    parts.sort_by_key(|part| std::cmp::Reverse(part.size));
    let unread = |size: u64| if size > disk.size / 50 { t("something unreadable") } else { String::new() };
    let named = parts.iter().map(|part| if part.kind.is_empty() { unread(part.size) } else { filesystem_label(&part.kind) });
    let mut labels: Vec<String> = Vec::new();
    for label in named.chain(disk.filesystems.iter().map(|kind| filesystem_label(kind))) {
        if !label.is_empty() && !labels.contains(&label) {
            labels.push(label);
        }
    }
    labels
}

/// What a person calls this disk: its model without a trailing size.
fn disk_name(disk: &Disk) -> String {
    let words: Vec<&str> = disk.model.split_whitespace()
        .filter(|w| !(w.starts_with(|c: char| c.is_ascii_digit()) && (w.ends_with("GB") || w.ends_with("TB")))).collect();
    if words.is_empty() { tf("Disk {}", &[&disk.path]) } else { words.join(" ") }
}

/// The system a filesystem belongs to, when nothing on the disk says more.
fn system_of(kind: &str) -> Option<&'static str> {
    match kind {
        "ntfs" | "BitLocker" => Some("Windows"),
        "apfs" | "hfsplus" => Some("macOS"),
        "ext4" | "ext3" | "ext2" | "btrfs" | "xfs" => Some("Linux"),
        _ => None,
    }
}

/// A partition's short name for its place on the bar: its label (the service
/// calls Windows by its name), else what it holds.
fn part_name(label: &str, kind: &str) -> String {
    match kind {
        _ if !label.is_empty() => label.to_string(),
        "ntfs" | "BitLocker" | "exfat" => t("Files"),
        "crypto_LUKS" => t("Encrypted data"),
        _ => system_of(kind).unwrap_or("").to_string(),
    }
}

/// The disk as the bar shows it: every part's share, and what is free.
fn parts(disk: &Disk) -> Vec<DiskPart> {
    let whole = disk.size.max(1) as f32;
    let mut parts: Vec<DiskPart> = disk.parts.iter().map(|p| DiskPart {
        label: s(part_name(&p.label, &p.kind)),
        size: s(human_size(p.size)),
        share: (p.size as f32 / whole).clamp(0.0, 1.0),
        system: p.size as f32 / whole > 0.12,
    }).collect();
    if parts.is_empty() {
        // Without partitions there is nothing to divide.
        let label = disk_labels(disk).join(", ");
        return vec![DiskPart { system: !label.is_empty(), label: s(if label.is_empty() { t("Not recognised") } else { label }), size: s(human_size(disk.size)), share: 1.0 }];
    }
    let free = 1.0 - parts.iter().map(|p| p.share).sum::<f32>();
    if free > 0.01 {
        parts.push(DiskPart { label: s(t("Other space")), size: s(human_size((free * whole) as u64)), share: free, system: false });
    }
    parts
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::Part;

    fn disk(parts: &[(&str, &str, u64)]) -> Disk {
        Disk {
            model: "Samsung SSD 990 PRO 1TB".into(), path: "/dev/nvme0n1".into(), size: 1000,
            parts: parts.iter().map(|(label, kind, size)| Part { label: label.to_string(), kind: kind.to_string(), size: *size }).collect(),
            ..Disk::default()
        }
    }

    #[test]
    fn a_disk_is_named_and_shown_as_people_know_it() {
        let windows = disk(&[("", "vfat", 5), ("Windows", "ntfs", 900), ("", "ntfs", 15)]);
        assert_eq!(disk_name(&windows), "Samsung SSD 990 PRO");
        let shown = parts(&windows);
        assert_eq!(shown.iter().map(|p| p.label.to_string()).collect::<Vec<_>>(), ["", "Windows", "Files", "Other space"]);
        assert!((shown.iter().map(|p| p.share).sum::<f32>() - 1.0).abs() < 1e-4);
        assert_eq!(parts(&disk(&[]))[0].label, "Not recognised", "nothing found is not the same as empty");
        assert_eq!(disk_labels(&windows), ["Windows (NTFS)", "FAT/EFI"]);
        // Nobody may think that what can't be read isn't there.
        assert_eq!(disk_labels(&disk(&[("", "", 16), ("Windows", "ntfs", 500), ("", "", 400)])), ["Windows (NTFS)", "something unreadable"]);
        assert!(disk_labels(&disk(&[])).is_empty());
        let stick = Disk { bus: "USB".into(), serial: "S1".into(), path: "/dev/sda".into(), ..Disk::default() };
        assert_eq!(device(&stick), "connected by USB · /dev/sda · S1");
        // A filesystem on the whole disk, which the worker lists without a partition.
        let whole = Disk { filesystems: vec!["ext4".into()], ..disk(&[]) };
        assert_eq!(parts(&whole)[0].label, "Linux (ext4)");
        assert_eq!(disk_name(&Disk { path: "/dev/vda".into(), ..Disk::default() }), "Disk /dev/vda");
    }
}
