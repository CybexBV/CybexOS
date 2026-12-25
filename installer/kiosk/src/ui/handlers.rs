//! Store callback bindings forwarding user input to the controller and daemon.

use std::collections::HashMap;
use std::rc::Rc;
use std::time::Instant;

use serde_json::json;
use slint::{ComponentHandle, SharedString};

use crate::lang::{t as lang_t, tf};
use crate::names;
use crate::{Filtered, InstallerWindow, Store};

use super::{s, App, Shared};

/// Wire every Store callback to the controller.
pub(super) fn bind(app: &Shared, window: &InstallerWindow) {
    let store = window.global::<Store>();
    macro_rules! on {
        ($method:ident, |$this:ident, $store:ident $(, $arg:ident : $ty:ty)*| $body:block) => {{
            let weak = Rc::downgrade(app);
            let window_weak = window.as_weak();
            store.$method(move |$($arg: $ty),*| {
                let (Some(app), Some(window)) = (weak.upgrade(), window_weak.upgrade()) else { return Default::default() };
                let $store = window.global::<Store>();
                #[allow(unused_mut)]
                let mut $this = app.borrow_mut();
                $body
            });
        }};
    }

    // Back along the steps. From Review it opens one step to change, and that
    // step's Continue returns straight to Review. While a step's choices are
    // being checked, Back only stops the check: they can be changed again.
    on!(on_go_back, |this, store, screen: SharedString| {
        let current = store.get_screen();
        if store.get_review_busy() && current != "review" {
            this.leave_review(&store);
            this.draft(json!({"screen": current.as_str()}));
            return;
        }
        let reviewing = current == "review" || store.get_editing();
        if store.get_editing() && !matches!(screen.as_str(), "system" | "disk" | "account" | "software") {
            // Before the first step a change goes back where it came from.
            this.request_review(&store);
            return;
        }
        if current == "review" {
            this.leave_review(&store);
        }
        store.set_editing(reviewing);
        store.set_screen(screen.clone());
        this.draft(json!({"screen": screen.as_str()}));
        this.sync_art(&store);
    });
    on!(on_finish_step, |this, store, next: SharedString| {
        if store.get_review_busy() || store.get_screen() == "disk" && !store.get_disk_chosen() {
            return;
        }
        if store.get_editing() || next == "review" {
            this.request_review(&store);
            return;
        }
        if next == "software" {
            this.update_account(&store, "", "");
            if !store.get_can_review() {
                return;
            }
        }
        store.set_screen(next.clone());
        this.draft(json!({"screen": next.as_str()}));
        this.sync_art(&store);
    });
    on!(on_toggle_keep_network, |this, store| {
        if store.get_review_busy() || !store.get_keep_network_open() { return; }
        let keep = !store.get_keep_network();
        store.set_keep_network(keep);
        this.draft(json!({"keepNetwork": keep}));
    });
    on!(on_try_again, |this, store| {
        if store.get_restart_required() || store.get_stop_action() == "wait" { return; }
        store.set_sheet(s(""));
        this.retrying = true;
        store.set_retrying(true);
        this.send(json!({"action": "try-again"}));
    });
    on!(on_open_sheet, |this, store, sheet: SharedString| {
        // Nothing is chosen while the plan is checked, or when only a restart helps.
        if (store.get_review_busy() || store.get_restart_required()) && !matches!(sheet.as_str(), "tools" | "log" | "wifi") {
            return;
        }
        match sheet.as_str() {
            "timezone" => this.open_picker(&store),
            "log" => {
                store.set_usb_message(s(""));
                this.sheet_opened = Some(Instant::now());
                this.request_details();
                this.send(json!({"action": "usb-list"}));
            }
            "wifi" => this.send(json!({"action": "network-refresh"})),
            _ => {}
        }
        this.confirm_by_presses(&store, false);
        store.set_sheet(sheet);
    });
    on!(on_close_sheet, |this, store| {
        if store.get_sheet() == "hostname" {
            // Closed without Done: the name stays what it was.
            this.restore_hostname(&store);
        }
        store.set_sheet(s(""));
    });
    on!(on_start, |this, store| {
        if !store.get_can_start() {
            return;
        }
        store.set_screen(s("system"));
        this.draft(json!({"screen": "system"}));
        this.sync_art(&store);
    });
    on!(on_accept_development, |this, store| {
        let _ = &store;
        this.send(json!({"action": "development"}));
    });
    on!(on_retry, |this, store| {
        if store.get_restart_required() || store.get_stop_action() == "wait" { return; }
        this.send(json!({"action": "retry"}));
    });
    on!(on_choose_language, |this, store, key: SharedString| {
        if store.get_review_busy() { return; }
        this.draft(json!({"locale": key.as_str()}));
        store.set_sheet(s(""));
    });
    on!(on_choose_layout, |this, store, key: SharedString| {
        if store.get_review_busy() { return; }
        let current = this.state.as_ref().map(|s| s.draft.layout.clone()).unwrap_or_default();
        store.set_sheet(s(""));
        if key.as_str() != current {
            store.set_password(s(""));
            store.set_confirm(s(""));
            this.send(json!({"action": "keyboard", "layout": key.as_str()}));
        }
    });
    on!(on_choose_base, |this, store, key: SharedString| {
        store.set_sheet(s(""));
        let Some(state) = this.state.as_ref() else { return };
        if key.as_str() != state.draft.base && this.statics.base_choices().iter().any(|b| b.0 == key.as_str()) {
            this.draft(json!({"base": key.as_str()}));
        }
    });
    on!(on_choose_disk, |this, store, path: SharedString| {
        if store.get_restart_required() || store.get_review_busy() || store.get_scanning() { return; }
        let Some(state) = this.state.as_ref() else { return };
        let available: Vec<&str> = state.disks.iter().filter(|d| d.available).map(|d| d.path.as_str()).collect();
        let target = match path.as_str() {
            "+next" | "+previous" if !available.is_empty() => {
                let current = available.iter().position(|p| *p == state.draft.disk);
                let index = match (path.as_str(), current) {
                    ("+next", Some(i)) => (i + 1).min(available.len() - 1),
                    ("+previous", Some(i)) => i.saturating_sub(1),
                    _ => 0,
                };
                available[index].to_string()
            }
            p if available.contains(&p) => p.to_string(),
            _ => return,
        };
        this.draft(json!({"disk": target}));
    });
    on!(on_toggle_encrypted, |this, store| {
        if store.get_review_busy() { return; }
        let encrypted = this.state.as_ref().map(|s| s.draft.encrypted).unwrap_or(true);
        this.draft(json!({"encrypted": !encrypted}));
    });
    on!(on_rescan, |this, store| {
        if store.get_restart_required() || store.get_scanning() || store.get_review_busy() { return; }
        store.set_sheet(s(""));
        store.set_scanning(true);
        store.set_disk_chosen(false);
        this.send(json!({"action": "rescan"}));
    });
    on!(on_full_name_edited, |this, store, text: SharedString| {
        if store.get_review_busy() { return; }
        let mut values = json!({"fullName": text.as_str()});
        if !this.user_edited {
            let suggestion = names::suggest(&text);
            store.set_username(s(&suggestion));
            values["username"] = json!(suggestion);
            values["userEdited"] = json!(false);
            if !this.host_edited {
                store.set_hostname(s(names::hostname_for(&suggestion)));
            }
        }
        if names::full_name_problem(&text).is_none() {
            this.draft(values);
        }
        this.update_account(&store, "", "");
    });
    let filter_store = window.as_weak();
    store.on_filter_name(move |text, caret| {
        let _ = &filter_store;
        let result = names::filter(&text, caret.max(0) as usize);
        Filtered { text: s(result.text), caret: result.caret as i32, note: s(result.note) }
    });
    on!(on_username_edited, |this, store, text: SharedString, note: SharedString| {
        if store.get_review_busy() { return; }
        // The filtered text, before the field shows it.
        store.set_username(text.clone());
        this.user_edited = !text.is_empty();
        if !this.host_edited {
            store.set_hostname(s(names::hostname_for(&text)));
        }
        let edited = this.user_edited;
        this.draft(json!({"username": text.as_str(), "userEdited": edited}));
        this.update_account(&store, &note, "");
    });
    on!(on_hostname_edited, |this, store, text: SharedString, note: SharedString| {
        if store.get_review_busy() { return; }
        store.set_hostname(text.clone());
        this.host_edited = !text.is_empty();
        this.update_account(&store, "", &note);
    });
    // Sent once it is a name: every change of a reviewed plan is reviewed again.
    on!(on_hostname_done, |this, store| {
        if store.get_review_busy() { return; }
        if store.get_hostname_tone() == 2 || store.get_hostname().is_empty() {
            return;
        }
        let edited = this.host_edited;
        this.draft(json!({"hostname": store.get_hostname().as_str(), "hostEdited": edited}));
        store.set_sheet(s(""));
    });
    let pressed = Rc::downgrade(app);
    store.on_erase_press(move || {
        if let Some(app) = pressed.upgrade() {
            App::press_erase(&app);
        }
    });
    on!(on_erase_release, |this, store| {
        this.release_erase(&store);
    });
    on!(on_passwords_edited, |this, store| {
        if store.get_review_busy() { return; }
        this.update_account(&store, "", "");
    });
    on!(on_continue_software, |this, store| {
        if store.get_review_busy() { return; }
        this.update_account(&store, "", "");
        this.request_review(&store);
    });
    on!(on_toggle_profile, |this, store, id: SharedString| {
        let _ = &store;
        let Some(state) = this.state.as_ref() else { return };
        // Offline, a download profile can't be added, but a chosen one stays
        // and can be dropped.
        let chosen = state.draft.profiles.iter().any(|p| p == id.as_str());
        let medium = !state.draft.arch();
        let available = this.statics.software.profiles.iter().any(|p| p.id == id.as_str() && ((medium && p.on_medium) || state.network.connected));
        if !available && !chosen {
            return;
        }
        let mut profiles = state.draft.profiles.clone();
        if let Some(position) = profiles.iter().position(|p| p == id.as_str()) {
            profiles.remove(position);
        } else {
            profiles.push(id.to_string());
        }
        this.draft(json!({"profiles": profiles}));
    });
    on!(on_toggle_feature, |this, store, key: SharedString| {
        let _ = &store;
        let on = this.state.as_ref().is_none_or(|s| s.draft.feature(key.as_str()));
        let mut features = HashMap::new();
        features.insert(key.to_string(), !on);
        this.draft(json!({"features": features}));
    });
    on!(on_tz_query_edited, |this, store, _text: SharedString| {
        this.refresh_picker(&store);
    });
    on!(on_tz_pick, |this, store, id: SharedString| {
        this.pick(&store, &id);
    });
    on!(on_tz_use, |this, store| {
        this.use_pick(&store);
    });
    on!(on_tz_toggle_fixed, |this, store| {
        store.set_tz_fixed(!store.get_tz_fixed());
        this.refresh_picker(&store);
    });
    on!(on_tz_detect, |this, store| {
        if store.get_review_busy() { return; }
        store.set_tz_detecting(true);
        this.send(json!({"action": "detect-region"}));
    });
    on!(on_tz_map_click, |this, store, fx: f32, fy: f32| {
        let (lat, lon) = this.mask.coordinates(fx as f64, fy as f64);
        let id = this.zones.as_ref().and_then(|z| z.nearest(lat, lon)).map(|i| this.zones.as_ref().unwrap().zones[i].id.clone());
        if let Some(id) = id {
            this.pick(&store, &id);
        }
    });
    on!(on_tz_map_hover, |this, store, fx: f32, fy: f32| {
        if fx < 0.0 || fy < 0.0 {
            store.set_tz_hover(s(""));
            return;
        }
        let (lat, lon) = this.mask.coordinates(fx as f64, fy as f64);
        let now = this.now();
        if let Some(zones) = this.zones.as_ref() {
            if let Some(i) = zones.nearest(lat, lon) {
                let zone = &zones.zones[i];
                store.set_tz_hover(s(format!("{} · {}", zone.city, zones.clock(&zone.id, now, false))));
                store.set_tz_hover_x(fx);
                store.set_tz_hover_y(fy);
            }
        }
    });
    on!(on_tz_key, |this, store, key: SharedString| {
        let Some(zones) = this.zones.as_ref() else { return };
        if key.as_str() == "enter" {
            if this.tz_hits.is_empty() { return; }
            if !this.tz_hits.iter().any(|h| zones.zones[h.index].id == this.tz_pick) {
                if let Some(first) = this.tz_hits.first() {
                    this.tz_pick = zones.zones[first.index].id.clone();
                }
            }
            this.use_pick(&store);
            return;
        }
        if this.tz_hits.is_empty() {
            return;
        }
        let current = this.tz_hits.iter().position(|h| zones.zones[h.index].id == this.tz_pick);
        let next = match (key.as_str(), current) {
            ("down", Some(i)) => (i + 1).min(this.tz_hits.len() - 1),
            ("up", Some(i)) => i.saturating_sub(1),
            _ => 0,
        };
        let id = zones.zones[this.tz_hits[next].index].id.clone();
        this.pick(&store, &id);
    });
    on!(on_back_to_software, |this, store| {
        this.leave_review(&store);
    });
    // The two presses of whoever can't hold a button.
    on!(on_confirm_by_presses, |this, store, presses: bool| {
        this.confirm_by_presses(&store, presses);
    });
    on!(on_install, |this, store| {
        this.install_by_presses(&store);
    });
    on!(on_change, |this, store, action: SharedString| {
        if store.get_restart_required() || store.get_review_busy() { return; }
        match action.as_str() {
            "system" | "account" | "disk" | "software" => {
                store.set_sheet(s(""));
                this.leave_review(&store);
                store.set_editing(true);
                store.set_screen(action.clone());
                this.draft(json!({"screen": action.as_str()}));
                this.sync_art(&store);
            }
            "timezone" => {
                this.open_picker(&store);
                store.set_sheet(s("timezone"));
            }
            other => store.set_sheet(s(other)),
        }
    });
    on!(on_toggle_app, |this, store, id: SharedString| {
        let _ = &store;
        let Some(state) = this.state.as_ref() else { return };
        let mut off = state.draft.apps_off.clone();
        if let Some(position) = off.iter().position(|a| a == id.as_str()) {
            off.remove(position);
        } else {
            off.push(id.to_string());
        }
        this.draft(json!({"appsOff": off}));
    });
    on!(on_set_nvidia_open, |this, store, open: bool| {
        if (open && !store.get_nvidia_open_available()) || (!open && !store.get_nvidia_closed_available()) {
            return;
        }
        this.draft(json!({"nvidiaOpen": open}));
    });
    on!(on_wifi_select, |this, store, index: i32| {
        let Some(state) = this.state.as_ref() else { return };
        let Some(network) = state.network.wifi.networks.get(index as usize).cloned() else { return };
        if network.connected {
            return;
        }
        let security = network.security.to_uppercase();
        let open = security.is_empty() || security == "--" || security == "NONE" || security == "OPEN";
        if open || network.known {
            this.send(json!({"action": "network-connect", "network": {
                "ssid": network.ssid, "security": network.security, "uuid": network.uuid, "saved": network.known}}));
            this.toast(&store, &tf("Connecting to {}…", &[&network.ssid]));
        } else {
            store.set_wifi_secret(s(""));
            store.set_wifi_identity(s(""));
            store.set_wifi_selected(index);
        }
    });
    on!(on_wifi_connect, |this, store, index: i32, password: SharedString, identity: SharedString| {
        let Some(state) = this.state.as_ref() else { return };
        let Some(network) = state.network.wifi.networks.get(index as usize).cloned() else { return };
        this.send(json!({"action": "network-connect", "network": {
            "ssid": network.ssid, "security": network.security, "password": password.as_str(), "identity": identity.as_str()}}));
        store.set_wifi_selected(-1);
        store.set_wifi_secret(s(""));
        store.set_wifi_identity(s(""));
        this.toast(&store, &tf("Connecting to {}…", &[&network.ssid]));
    });
    on!(on_network_refresh, |this, store| {
        let _ = &store;
        this.send(json!({"action": "network-refresh"}));
    });
    on!(on_tool, |this, store, tool: SharedString| {
        store.set_sheet(s(""));
        match tool.as_str() {
            "shell" => this.send(json!({"action": "shell"})),
            "text-installer" => this.send(json!({"action": "text-installer"})),
            _ => {}
        }
    });
    on!(on_toggle_reduced_motion, |this, store| {
        let on = !store.get_reduced_motion();
        store.set_reduced_motion(on);
        this.art_shown = None;
        this.sync_art(&store);
        if let Some(file) = this.motion_file.as_deref() {
            crate::motion::save(file, on);
        }
    });
    on!(on_request_details, |this, store| {
        let _ = &store;
        this.request_details();
        this.send(json!({"action": "usb-list"}));
    });
    on!(on_usb_save, |this, store, device: SharedString| {
        store.set_usb_message(s(lang_t("Saving…")));
        this.send(json!({"action": "usb-save", "device": device.as_str()}));
    });
    on!(on_start_over, |this, store| {
        if store.get_restart_required() || store.get_stop_action() == "wait" { return; }
        store.set_sheet(s(""));
        this.send(json!({"action": "start-over"}));
    });
    on!(on_power, |this, store, kind: SharedString| {
        if store.get_power_busy() || store.get_screen() == "stopped" && store.get_stop_action() == "wait" {
            return;
        }
        store.set_sheet(s(""));
        let installing = this.state.as_ref().is_some_and(|s| s.phase == "installing");
        if installing {
            this.toast(&store, &lang_t("Installation is in progress. Keep the computer on until it finishes."));
            return;
        }
        this.send(json!({"action": "power", "kind": kind.as_str()}));
    });
}
