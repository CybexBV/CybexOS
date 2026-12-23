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
    /// When this screen left Review: a snapshot from just before still says
    /// "review" and must not bring it back.
    leaving_review: Option<Instant>,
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
            leaving_review: None,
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

    fn draft(&self, values: Value) {
        self.send(json!({"action": "draft", "values": values}));
    }

    // ── the red button ───────────────────────────────────────────────────────

    /// Whether erasing may start now: the reviewed plan is on screen, nothing
    /// covers it and the service can install it.
    fn may_erase(&self, store: &Store) -> bool {
        self.state.as_ref().is_some_and(|state| state.phase == "review" && !state.review_pending && !state.power.busy)
            && store.get_connected()
            && store.get_screen() == "review"
            && store.get_sheet().is_empty()
            && !store.get_review_busy()
            && !store.get_offline()
    }

    /// The button went down. It erases after a full second, by the clock and
    /// not by the fill's animation, and only if it is still down once input
    /// that waited behind a slow frame has been read (`HOLD_SETTLE`).
    pub(crate) fn press_erase(app: &Shared) {
        let this = app.borrow();
        let Some(window) = this.window() else { return };
        let store = window.global::<Store>();
        if !this.may_erase(&store) {
            return;
        }
        store.set_erase_held(true);
        let weak = Rc::downgrade(app);
        this.hold.start(TimerMode::SingleShot, HOLD, move || {
            let Some(app) = weak.upgrade() else { return };
            let again = Rc::downgrade(&app);
            app.borrow().hold.start(TimerMode::SingleShot, HOLD_SETTLE, move || {
                let Some(app) = again.upgrade() else { return };
                let this = app.borrow();
                let Some(window) = this.window() else { return };
                let store = window.global::<Store>();
                let held = store.get_erase_held();
                this.release_erase(&store);
                if held && this.may_erase(&store) {
                    this.send(json!({"action": "install"}));
                }
            });
        });
    }

    /// Let go, covered, disabled or used: the next hold starts from nothing.
    pub(crate) fn release_erase(&self, store: &Store) {
        self.hold.stop();
        store.set_erase_held(false);
    }

    pub fn handle(app: &Shared, event: Event) {
        match event {
            Event::Connected => {
                let mut this = app.borrow_mut();
                this.synced_account = false;
                this.details_pending = false;
                this.send(json!({"action": "hello", "client": "screen"}));
            }
            Event::Disconnected => {
                let this = app.borrow();
                if let Some(window) = this.window() {
                    window.global::<Store>().set_connected(false);
                    this.release_erase(&window.global::<Store>());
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
        self.zones = Some(ZoneDb::new(&statics.zones, &statics.countries, &statics.aliases, &statics.tzdata));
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
        if state.phase != "review" {
            self.leaving_review = None;
        } else if self.leaving_review.is_some_and(|since| since.elapsed() < Duration::from_secs(2)) {
            return;
        }
        // A refusal that repeats itself is the same snapshot, but an answer.
        store.set_review_busy(state.review_pending);
        if self.state.as_ref() == Some(&state) {
            return;
        }
        self.state = Some(state.clone());
        let draft = &state.draft;
        store.set_power_busy(state.power.busy);
        let power_text = [lang::t("Powering off…"), lang::t("Restarting into firmware settings…"), lang::t("Restarting…")];
        store.set_power_message(s(if !state.power.error.is_empty() {
            &state.power.error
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
        let screen = match state.phase.as_str() {
            "setup" => match draft.screen.as_str() {
                "system" | "disk" | "account" | "software" => draft.screen.clone(),
                _ => "welcome".into(),
            },
            "review" => "review".into(),
            "installing" => "installing".into(),
            "complete" => "done".into(),
            "error" if state.disk_touched => "failed".into(),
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
        lang::choose(&draft.locale);
        if matches!(state.phase.as_str(), "installing" | "complete") && !store.get_sheet().is_empty()
            && store.get_sheet() != "log" && store.get_sheet() != "tools" && store.get_sheet() != "wifi"
        {
            store.set_sheet(s(""));
        }

        // Language and keyboard.
        let language = self.statics.languages.iter().find(|l| l.0 == draft.locale);
        store.set_language_name(s(language.map_or(draft.locale.as_str(), |l| l.1.as_str())));
        let layout = self.statics.layouts.iter().find(|l| l.0 == draft.layout);
        store.set_layout_name(s(layout.map_or(draft.layout.as_str(), |l| l.1.as_str())));
        store.set_layout_code(s(layout_code(&draft.layout)));
        store.set_keep_network(draft.keep_network);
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
                    label: s(label),
                    detail: s(if key == console { key.clone() } else { format!("{key} · {console}") }),
                    selected: *key == draft.layout,
                })
                .collect(),
        ));

        self.apply_welcome(&store, &state);
        self.apply_disks(&store, &state);
        self.apply_account(&store, &state);
        self.apply_software(&store, &state);
        self.apply_review(&store, &state);
        self.apply_progress(&store, &state);
        self.apply_network(&store, &state);
        if store.get_erase_held() && !self.may_erase(&store) {
            self.release_erase(&store);
        }
        self.sync_art(&store);
        if screen == "account" {
            self.apply_zone_line(&store, &state);
        }

        // A finished detection moves an open picker to the detected zone.
        if state.region.detected != self.region_seen {
            self.region_seen = state.region.detected.clone();
            if store.get_sheet() == "timezone" && !state.region.detected.is_empty() {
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
        let running = store.get_busy() || state.phase == "installing" || state.network.busy && !state.network.connected;
        if running {
            store.set_tick((store.get_tick() + 1) % 1000);
        }
        if state.phase == "installing" {
            let (base, at) = this.elapsed_base;
            store.set_elapsed(s(format_elapsed(base + at.elapsed().as_secs() as i64)));
        }
        // Clocks: the card changes once a minute, the picker's clock every second.
        if store.get_screen() == "account" {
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
