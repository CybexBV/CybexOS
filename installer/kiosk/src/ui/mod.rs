//! The controller: daemon snapshots in, Store properties out, requests back.
//!
//! The daemon's draft is authoritative. The only things kept here are what a
//! screen needs between snapshots: the time zone picker's search, the Wi-Fi
//! row being joined, clocks and the rendered maps.

mod handlers;
mod screens;
mod timezone;

use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};
use slint::{ComponentHandle, Image, Model, ModelRc, SharedString, Timer, TimerMode, VecModel};

use crate::art::{self, Cue, Director};
use crate::client::{Client, Event};
use crate::lang;
use crate::map::LandMask;
use crate::protocol::{human_size, Details, Message, State, Static, Usb};
use crate::zones::{Hit, ZoneDb};
use crate::{AppTile, Choice, InstallerWindow, Store, UsbRow};

/// What a filesystem type means to someone about to erase it.
pub fn filesystem_label(kind: &str) -> String {
    lang::t(match kind {
        "ntfs" => "Windows (NTFS)",
        "vfat" | "fat" | "fat16" | "fat32" => "FAT/EFI",
        "exfat" => "exFAT",
        "ext4" => "Linux (ext4)",
        "ext3" | "ext2" => "Linux (ext)",
        "btrfs" => "Linux (Btrfs)",
        "xfs" => "Linux (XFS)",
        "swap" => "swap",
        "crypto_LUKS" => text!("encrypted data (LUKS)"),
        "LVM2_member" => text!("LVM volumes"),
        "zfs_member" => "ZFS",
        "linux_raid_member" => text!("RAID data"),
        "apfs" => "macOS (APFS)",
        "hfsplus" => "macOS (HFS+)",
        "iso9660" | "udf" => text!("an installer image"),
        other => other,
    })
}

pub fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

fn s(text: impl AsRef<str>) -> SharedString {
    SharedString::from(text.as_ref())
}

fn model<T: Clone + PartialEq + 'static>(current: ModelRc<T>, items: Vec<T>) -> ModelRc<T> {
    let Some(rows) = current.as_any().downcast_ref::<VecModel<T>>() else {
        return ModelRc::new(VecModel::from(items));
    };
    for (i, item) in items.iter().enumerate() {
        if i >= rows.row_count() {
            rows.push(item.clone());
        } else if rows.row_data(i).as_ref() != Some(item) {
            rows.set_row_data(i, item.clone());
        }
    }
    while rows.row_count() > items.len() {
        rows.remove(rows.row_count() - 1);
    }
    current
}

pub struct App {
    window: slint::Weak<InstallerWindow>,
    client: Client,
    statics: Static,
    zones: Option<ZoneDb>,
    state: Option<State>,
    mask: LandMask,
    reserved: Vec<String>,
    synced_account: bool,
    user_edited: bool,
    host_edited: bool,
    tz_pick: String,
    tz_hits: Vec<Hit>,
    tz_minute: i64,
    big_key: String,
    region_seen: String,
    elapsed_base: (i64, Instant),
    toast_until: Option<Instant>,
    sheet_opened: Option<Instant>,
    details_pending: bool,
    timers: Vec<Timer>,
    preview_now: Option<i64>,
    /// App icons by path, and each profile's card tiles, built once per
    /// static message so unchanged cards keep comparing equal.
    icons: HashMap<String, Image>,
    tiles: HashMap<String, ModelRc<AppTile>>,
    /// Times the red button while it is held.
    hold: Timer,
    /// The review whose two presses are open (`confirm_by_presses`).
    presses_for: Option<String>,
    /// Pairs a review request with its answer: until the service has seen the
    /// awaited number, its snapshots are from before the request and must not
    /// unlock the fields.
    review_serial: u64,
    awaiting_review: Option<u64>,
    /// This screen left Review: a snapshot from just before still says
    /// "review" and must not bring it back.
    leaving_review: bool,
    /// A failed installation is being checked again.
    retrying: bool,
    /// The pictures behind the screens; none in tests and previews.
    art: Option<Director>,
    art_shown: Option<(String, bool, bool, u8)>,
    /// Where the Reduce motion switch outlasts a restart (src/motion.rs).
    motion_file: Option<std::path::PathBuf>,
}

pub type Shared = Rc<RefCell<App>>;

/// How long the red button is held, and the moment after it in which a release
/// that is still waiting to be read counts.
const HOLD: Duration = Duration::from_millis(1100);
const HOLD_SETTLE: Duration = Duration::from_millis(60);

impl App {
    pub fn new(window: &InstallerWindow, client: Client) -> Shared {
        let app = Rc::new(RefCell::new(App {
            window: window.as_weak(),
            client,
            statics: Static::default(),
            zones: None,
            state: None,
            mask: LandMask::embedded(),
            reserved: vec!["root".into(), "nixos".into()],
            synced_account: false,
            user_edited: false,
            host_edited: false,
            tz_pick: String::new(),
            tz_hits: Vec::new(),
            tz_minute: -1,
            big_key: String::new(),
            region_seen: String::new(),
            elapsed_base: (0, Instant::now()),
            toast_until: None,
            sheet_opened: None,
            details_pending: false,
            timers: Vec::new(),
            preview_now: None,
            icons: HashMap::new(),
            tiles: HashMap::new(),
            hold: Timer::default(),
            presses_for: None,
            review_serial: SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_nanos() as u64,
            awaiting_review: None,
            leaving_review: false,
            retrying: false,
            art: None,
            art_shown: None,
            motion_file: None,
        }));
        handlers::bind(&app, window);
        let timer = Timer::default();
        let weak = Rc::downgrade(&app);
        timer.start(TimerMode::Repeated, Duration::from_secs(1), move || {
            if let Some(app) = weak.upgrade() {
                App::second(&app);
            }
        });
        app.borrow_mut().timers.push(timer);
        app
    }

    /// Reduced motion as the session left it, or as the environment asks,
    /// and where the menu's switch keeps its choice.
    pub fn init_motion(&mut self, file: Option<std::path::PathBuf>, env: Option<&str>) {
        let on = crate::motion::initial(file.as_deref(), env);
        self.motion_file = file;
        if let Some(window) = self.window() {
            window.global::<Store>().set_reduced_motion(on);
        }
    }

    /// The background's player, once the window knows its size.
    pub fn set_art(&mut self, director: Director) {
        self.art = Some(director);
        self.art_shown = None;
        if let Some(window) = self.window() {
            self.sync_art(&window.global::<Store>());
        }
    }

    /// Show what belongs behind the current screen, moving from the last one.
    pub(crate) fn sync_art(&mut self, store: &Store) {
        let (screen, arch, online) = (store.get_screen().to_string(), store.get_arch(), !store.get_needs_network());
        let rows = art::rows(store.get_share());
        let next = (screen.clone(), arch, online, if matches!(screen.as_str(), "installing" | "failed") { rows } else { 0 });
        if self.art_shown.as_ref() == Some(&next) {
            return;
        }
        let last = self.art_shown.replace(next).map_or(String::new(), |shown| shown.0);
        let cue = match screen.as_str() {
            "installing" | "failed" if last == "review" => Cue::Fly { name: "review-install", reverse: false, then: "offline" },
            "installing" | "failed" => Cue::Rows(rows),
            same if same == last => Cue::Fade(art::still(&screen, arch, online)),
            _ => art::cue(&last, &screen, arch, online),
        };
        if let Some(director) = &self.art {
            director.play(if store.get_reduced_motion() { cue.still() } else { cue });
        }
    }

    /// The picture the current screen rests on, for previews.
    pub fn resting_art(store: &Store) -> Cue {
        match store.get_screen().as_str() {
            "installing" | "failed" => Cue::Rows(art::rows(store.get_share())),
            screen => Cue::Cut(art::still(screen, store.get_arch(), !store.get_needs_network())),
        }
    }

    /// Previews render a fixed moment.
    pub fn set_preview_time(&mut self, time: i64) {
        self.preview_now = Some(time);
    }

    fn now(&self) -> i64 {
        self.preview_now.unwrap_or_else(now)
    }

    fn window(&self) -> Option<InstallerWindow> {
        self.window.upgrade()
    }

    fn send(&self, request: Value) {
        self.client.send(request);
    }

    /// Send a request that ends in a review, and lock the choices until its answer.
    fn send_review(&mut self, store: &Store, mut request: Value) {
        // The number only pairs the two. The single-use token that authorizes
        // writing never leaves the service.
        loop {
            self.review_serial = self.review_serial % i64::MAX as u64 + 1;
            if self.state.as_ref().is_none_or(|s| s.review_request != Some(self.review_serial)) {
                break;
            }
        }
        request["reviewRequest"] = json!(self.review_serial);
        self.awaiting_review = Some(self.review_serial);
        self.leaving_review = false;
        store.set_review_busy(true);
        store.set_show_password(false);
        self.drop_confirmation(store);
        self.send(request);
    }

    fn draft(&mut self, values: Value) {
        let Some(window) = self.window() else { return };
        let store = window.global::<Store>();
        if store.get_review_busy() {
            return;
        }
        let request = json!({"action": "draft", "values": values});
        if store.get_screen() == "review" {
            // A choice changed on Review is reviewed again.
            self.send_review(&store, request);
        } else {
            self.send(request);
        }
    }

    // ── the red button ───────────────────────────────────────────────────────

    /// Whether erasing may start now: what is on the screen is the plan the
    /// worker reviewed, nothing covers it and the service can install it.
    fn may_erase(&self, store: &Store) -> bool {
        self.state.as_ref().is_some_and(|state| {
            state.phase == "review" && !state.review_id.is_empty() && !state.review_pending && !state.power.busy
                && !state.scanning && !state.restart_required
                && state.review.as_ref().is_some_and(|plan| {
                    let (text, draft) = (|key: &str| plan.get(key).and_then(Value::as_str), &state.draft);
                    !draft.disk.is_empty()
                        && text("disk") == Some(draft.disk.as_str())
                        && text("username") == Some(draft.username.as_str())
                        && text("base").unwrap_or("nixos") == draft.base
                        && plan.get("encrypted").and_then(Value::as_bool) == Some(draft.encrypted)
                })
        }) && store.get_connected()
            && store.get_disk_chosen()
            && store.get_screen() == "review"
            && store.get_sheet().is_empty()
            && !store.get_review_busy()
            && !store.get_offline()
    }

    /// The review on the screen, which a confirmation has to name. The service
    /// installs no other, however alike the two look.
    fn review_id(&self) -> String {
        self.state.as_ref().map_or(String::new(), |state| state.review_id.clone())
    }

    /// The button went down. It erases after a full second, by the clock and
    /// not by the fill's animation, and only if it is still down once input
    /// that waited behind a slow frame has been read (`HOLD_SETTLE`). It counts
    /// for the review it went down on, and while it is the way to confirm.
    pub(crate) fn press_erase(app: &Shared) {
        let this = app.borrow();
        let Some(window) = this.window() else { return };
        let store = window.global::<Store>();
        if !this.may_erase(&store) || store.get_two_step() {
            return;
        }
        store.set_erase_held(true);
        let (weak, id) = (Rc::downgrade(app), this.review_id());
        this.hold.start(TimerMode::SingleShot, HOLD, move || {
            let Some(app) = weak.upgrade() else { return };
            let (again, id) = (Rc::downgrade(&app), id.clone());
            app.borrow().hold.start(TimerMode::SingleShot, HOLD_SETTLE, move || {
                let Some(app) = again.upgrade() else { return };
                let this = app.borrow();
                let Some(window) = this.window() else { return };
                let store = window.global::<Store>();
                let held = store.get_erase_held();
                this.release_erase(&store);
                if held && !store.get_two_step() && this.may_erase(&store) && this.review_id() == id {
                    this.send(json!({"action": "install", "review": id}));
                }
            });
        });
    }

    /// Let go, covered, disabled or used: the next hold starts from nothing.
    pub(crate) fn release_erase(&self, store: &Store) {
        self.hold.stop();
        store.set_erase_held(false);
    }

    /// Switch between holding the button and pressing twice, for the review on
    /// the screen. A hold ends here: its button is gone before it can say so.
    pub(crate) fn confirm_by_presses(&mut self, store: &Store, presses: bool) {
        self.release_erase(store);
        self.presses_for = (presses && self.may_erase(store)).then(|| self.review_id());
        store.set_two_step(self.presses_for.is_some());
    }

    /// The second press.
    pub(crate) fn install_by_presses(&self, store: &Store) {
        if self.may_erase(store) && store.get_two_step() && self.presses_for == Some(self.review_id()) {
            self.send(json!({"action": "install", "review": self.review_id()}));
        }
    }

    /// The review changed, or is left: whatever was under way confirmed the old one.
    fn drop_confirmation(&mut self, store: &Store) {
        self.confirm_by_presses(store, false);
    }

    pub fn handle(app: &Shared, event: Event) {
        match event {
            Event::Connected => {
                let mut this = app.borrow_mut();
                this.synced_account = false;
                this.awaiting_review = None;
                this.leaving_review = false;
                this.details_pending = false;
                this.send(json!({"action": "hello", "client": "screen"}));
            }
            Event::Disconnected => {
                let mut this = app.borrow_mut();
                if let Some(window) = this.window() {
                    let store = window.global::<Store>();
                    store.set_connected(false);
                    // Nobody knows whether the service still got them: type them again.
                    store.set_show_password(false);
                    store.set_password(s(""));
                    store.set_confirm(s(""));
                    store.set_wifi_secret(s(""));
                    this.drop_confirmation(&store);
                }
            }
            Event::Message(message) => App::message(app, message),
        }
    }

    pub fn message(app: &Shared, message: Message) {
        match message {
            Message::Static(statics) => app.borrow_mut().apply_static(*statics),
            Message::State(state) => app.borrow_mut().apply_state(*state),
            Message::Details(details) => app.borrow_mut().apply_details(details),
            Message::Usb(usb) => app.borrow_mut().apply_usb(usb),
            Message::Restart => {
                // The daemon wrote the new keymap; systemd starts us again
                // with it. Nothing on screen needs saving.
                let _ = slint::quit_event_loop();
                std::process::exit(0);
            }
        }
    }

    // ── static data ──────────────────────────────────────────────────────────

    pub fn apply_static(&mut self, statics: Static) {
        let mut zones = ZoneDb::new(&statics.zones, &statics.countries, &statics.aliases, &statics.tzdata);
        zones.localize_countries(&statics.countries);
        self.zones = Some(zones);
        self.reserved = statics.reserved.clone();
        self.statics = statics;
        self.big_key.clear();
        self.load_software();
        let Some(window) = self.window() else { return };
        let store = window.global::<Store>();
        store.set_version(s(&self.statics.version));
        store.set_tz_data(s(&self.statics.tzdata));
        if let Some(esp) = self.statics.layout.get("espGiB").and_then(Value::as_i64) {
            store.set_esp_gib(s(esp.to_string()));
        }
        if let Some(minimum) = self.statics.layout.get("minimumDiskGiB").and_then(Value::as_i64) {
            store.set_minimum_gib(s(minimum.to_string()));
        }
        if let Some(state) = self.state.take() {
            self.apply_state(state);
        }
    }

    // ── state ────────────────────────────────────────────────────────────────

    pub fn apply_state(&mut self, state: State) {
        let Some(window) = self.window() else { return };
        let store = window.global::<Store>();
        store.set_connected(true);
        // Snapshots can be on their way before a review request or Back reaches
        // the service. They never unlock the fields or bring back a review that
        // was left, however slow the computer. What the worker does or how it
        // ended always counts.
        if matches!(state.phase.as_str(), "setup" | "review") {
            // A service that says no number at all has nothing to wait for.
            if self.awaiting_review.is_some_and(|id| state.review_request.is_some_and(|seen| seen != id)) {
                return;
            }
            if self.leaving_review && (state.phase == "review" || state.review_pending) {
                return;
            }
        }
        self.awaiting_review = None;
        self.leaving_review = false;
        store.set_review_busy(state.review_pending);
        if self.state.as_ref() == Some(&state) {
            return;
        }
        if self.review_id() != state.review_id {
            self.drop_confirmation(&store);
        }
        // The installation has the password, or nobody knows whether it does: it is not kept here.
        let forget_password = matches!(state.phase.as_str(), "installing" | "complete" | "error")
            || self.state.as_ref().is_some_and(|old| old.password_reset != state.password_reset);
        let following_region = self.state.as_ref().is_some_and(|old| self.tz_pick == old.draft.timezone);
        self.state = Some(state.clone());
        let draft = &state.draft;
        let changed_language = lang::choose(&draft.locale);
        if changed_language {
            if let Some(zones) = self.zones.as_mut() {
                zones.localize_countries(&self.statics.countries);
            }
        }
        store.set_power_busy(state.power.busy);
        store.set_network_boot(state.network_boot);
        store.set_on_battery(state.on_battery);
        // Only a certain "no" counts: unsure is not untouched.
        store.set_disk_untouched(state.disk_touched == Some(false));
        store.set_zone_default(draft.timezone == "UTC" && draft.tz_source == "default");
        store.set_restart_required(state.restart_required);
        store.set_scanning(state.scanning);
        let power_text = [lang::t("Powering off…"), lang::t("Restarting into firmware settings…"), lang::t("Restarting…")];
        let power_error = lang::t(&state.power.error);
        store.set_power_message(s(if !state.power.error.is_empty() {
            &power_error
        } else if state.power.busy {
            match state.power.kind.as_str() {
                "poweroff" => &power_text[0],
                "firmware" => &power_text[1],
                _ => &power_text[2],
            }
        } else {
            ""
        }));

        // Routing: the worker's phase decides, the draft picks the setup step.
        let other_installer = state.failure.as_ref().is_some_and(|f| f.code == "other-installer");
        let screen = match state.phase.as_str() {
            "setup" => match draft.screen.as_str() {
                "system" | "disk" | "account" | "software" => draft.screen.clone(),
                _ => "welcome".into(),
            },
            "review" => "review".into(),
            "installing" => "installing".into(),
            "complete" => "done".into(),
            "error" if (state.disk_touched == Some(true) || state.restart_required) && !other_installer => "failed".into(),
            "error" | "cancelled" => "stopped".into(),
            // A second try checks everything first: the failure stays until
            // Review is back.
            "loading" if self.retrying => "failed".into(),
            _ => "welcome".into(),
        };
        self.retrying &= state.phase == "loading";
        store.set_retrying(self.retrying);
        if store.get_screen() != screen.as_str() {
            store.set_screen(s(&screen));
        }
        if !matches!(screen.as_str(), "system" | "disk" | "account" | "software") {
            store.set_editing(false);
        }
        if changed_language && self.synced_account {
            self.update_account(&store, "", "");
        }
        if screen != "account" {
            store.set_show_password(false);
        }
        // A sheet must not cover a problem with the disk or offer a choice that is locked now.
        let sheet = store.get_sheet();
        if state.disk_changed || state.scanning && sheet == "disks"
            || (state.review_pending || other_installer || state.restart_required)
                && !matches!(sheet.as_str(), "tools" | "log" | "wifi") {
            store.set_sheet(s(""));
        }
        if matches!(state.phase.as_str(), "installing" | "complete") && !store.get_sheet().is_empty()
            && store.get_sheet() != "log" && store.get_sheet() != "tools" && store.get_sheet() != "wifi"
        {
            store.set_sheet(s(""));
        }

        // Language and keyboard.
        let language = self.statics.languages.iter().find(|l| l.0 == draft.locale);
        store.set_language_name(s(language.map_or(draft.locale.as_str(), |l| l.1.as_str())));
        let layout = self.statics.layouts.iter().find(|l| l.0 == draft.layout);
        store.set_layout_name(s(lang::t(layout.map_or(draft.layout.as_str(), |l| l.1.as_str()))));
        store.set_layout_code(s(layout_code(&draft.layout)));
        store.set_keep_network(draft.keep_network);
        // From the confirmation on, the worker has the answer (the service's drafts).
        store.set_keep_network_open(!state.review_pending
            && matches!(state.phase.as_str(), "loading" | "development" | "preflight" | "setup" | "review" | "cancelled"));
        store.set_arch_state(s(match state.arch.state.as_str() { "hold" => "hold", "unreachable" => "unreachable", _ => "" }));
        let bases = self.statics.base_choices();
        store.set_arch(draft.arch());
        store.set_bases(model(store.get_bases(),
            bases
                .iter()
                .map(|(key, label, detail)| Choice { key: s(key), label: s(label), detail: s(detail), selected: *key == draft.base })
                .collect(),
        ));
        store.set_languages(model(store.get_languages(),
            self.statics
                .languages
                .iter()
                .map(|(key, label)| Choice { key: s(key), label: s(label), detail: s(key), selected: *key == draft.locale })
                .collect(),
        ));
        store.set_layouts(model(store.get_layouts(),
            self.statics
                .layouts
                .iter()
                .map(|(key, label, console)| Choice {
                    key: s(key),
                    label: s(lang::t(label)),
                    detail: s(if key == console { key.clone() } else { format!("{key} · {console}") }),
                    selected: *key == draft.layout,
                })
                .collect(),
        ));

        self.apply_welcome(&store, &state);
        self.apply_disks(&store, &state);
        if forget_password && !(store.get_password().is_empty() && store.get_confirm().is_empty()) {
            store.set_password(s(""));
            store.set_confirm(s(""));
            self.update_account(&store, "", "");
        }
        self.apply_account(&store, &state);
        self.apply_software(&store, &state);
        self.apply_review(&store, &state);
        self.apply_progress(&store, &state, other_installer);
        self.apply_network(&store, &state);
        if (store.get_erase_held() || store.get_two_step()) && !self.may_erase(&store) {
            self.drop_confirmation(&store);
        }
        self.sync_art(&store);
        if screen == "account" || screen == "welcome" {
            self.apply_zone_line(&store, &state);
        }

        // A finished detection moves an open picker to the detected zone.
        if state.region.detected != self.region_seen {
            self.region_seen = state.region.detected.clone();
            if store.get_sheet() == "timezone" && following_region && store.get_tz_query().is_empty()
                && !state.region.detected.is_empty() && state.region.detected == state.draft.timezone {
                self.tz_pick = state.region.detected.clone();
                self.refresh_picker(&store);
            }
        }
        store.set_tz_detecting(state.region.busy);
        if store.get_sheet() == "timezone" {
            self.refresh_pick_details(&store);
        }
    }

    // ── details and USB ──────────────────────────────────────────────────────

    fn request_details(&mut self) {
        if !self.details_pending {
            self.details_pending = true;
            self.sheet_opened = Some(Instant::now());
            self.send(json!({"action": "details"}));
        }
    }

    fn apply_details(&mut self, details: Details) {
        self.details_pending = false;
        let Some(window) = self.window() else { return };
        let store = window.global::<Store>();
        // Keep the screen light: the most recent part of the bounded log.
        let lines: Vec<&str> = details.text.lines().collect();
        let start = lines.len().saturating_sub(400);
        store.set_details(s(lines[start..].join("\n")));
        store.set_details_error(s(&details.error));
        store.set_details_note(s(lang::t(if details.truncated || start > 0 {
            text!("The latest part of /run/cybexos-installer.log. Passwords never appear in it.")
        } else {
            text!("From /run/cybexos-installer.log. Passwords never appear in it.")
        })));
    }

    fn apply_usb(&mut self, usb: Usb) {
        let Some(window) = self.window() else { return };
        let store = window.global::<Store>();
        store.set_usb(model(store.get_usb(),
            usb.targets
                .iter()
                .map(|t| UsbRow { device: s(&t.device), label: s(&t.label), size: s(human_size(t.size)) })
                .collect(),
        ));
        if !usb.saved.is_empty() {
            store.set_usb_message(s(lang::tf("Saved as {} on the USB stick. You can take it out now.", &[&usb.saved])));
        } else if !usb.error.is_empty() {
            store.set_usb_message(s(&usb.error));
        }
    }

    fn toast(&mut self, store: &Store, text: &str) {
        store.set_toast(s(text));
        self.toast_until = Some(Instant::now() + Duration::from_millis(2600));
    }

    // ── once a second ────────────────────────────────────────────────────────

    fn second(app: &Shared) {
        let mut this = app.borrow_mut();
        let Some(window) = this.window() else { return };
        let store = window.global::<Store>();
        if this.toast_until.is_some_and(|t| Instant::now() >= t) {
            this.toast_until = None;
            store.set_toast(s(""));
        }
        let state = this.state.clone();
        let Some(state) = state else { return };
        let running = store.get_busy() || store.get_review_busy() || state.phase == "installing" || state.network.busy && !state.network.connected;
        if running {
            store.set_tick((store.get_tick() + 1) % 1000);
        }
        if state.phase == "installing" {
            let (base, at) = this.elapsed_base;
            store.set_elapsed(s(format_elapsed(base + at.elapsed().as_secs() as i64)));
        }
        // Clocks: the card changes once a minute, the picker's clock every second.
        if matches!(store.get_screen().as_str(), "account" | "welcome") {
            this.apply_zone_line(&store, &state);
        }
        if store.get_sheet() == "timezone" {
            let now = this.now();
            if now / 60 != this.tz_minute {
                this.refresh_picker(&store);
            } else if let Some(zones) = this.zones.as_ref() {
                store.set_tz_pick_clock(s(zones.clock(&this.tz_pick, now, true)));
            }
        }
        if store.get_sheet() == "log" && this.sheet_opened.is_some_and(|t| t.elapsed() >= Duration::from_secs(2)) {
            this.sheet_opened = Some(Instant::now());
            this.request_details();
        }
    }
}

/// The keyboard in the top bar: "US", or "US intl" for a variant.
fn layout_code(key: &str) -> String {
    let (layout, variant) = key.split_once(':').unwrap_or((key, ""));
    match variant {
        "intl" => format!("{} Intl", layout.to_uppercase()),
        "altgr-intl" => format!("{} AltGr", layout.to_uppercase()),
        "dvorak" => "Dvorak".into(),
        "colemak" => "Colemak".into(),
        // Lithuanian with digits, Swiss French: the country says enough.
        _ if layout == "lt" || variant.is_empty() => layout.to_uppercase(),
        other => format!("{} {}", layout.to_uppercase(), other.to_uppercase()),
    }
}

pub fn format_elapsed(seconds: i64) -> String {
    let seconds = seconds.max(0);
    if seconds >= 3600 {
        format!("{}:{:02}:{:02}", seconds / 3600, seconds % 3600 / 60, seconds % 60)
    } else {
        format!("{}:{:02}", seconds / 60, seconds % 60)
    }
}

#[cfg(test)]
mod tests {
    use super::format_elapsed;

    #[test]
    fn elapsed_time_reads_naturally() {
        assert_eq!(format_elapsed(0), "0:00");
        assert_eq!(format_elapsed(754), "12:34");
        assert_eq!(format_elapsed(3661), "1:01:01");
    }
}
