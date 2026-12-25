//! Exercise the actual Slint tree and controller, without display devices.
use cybexos_installer::{
    client::Client,
    protocol::{State, Static},
    ui::App,
    InstallerWindow, Store,
};
use slint::platform::software_renderer::{MinimalSoftwareWindow, RepaintBufferType};
use slint::platform::{Key, Platform, WindowAdapter, WindowEvent};
use slint::{ComponentHandle, Model, PhysicalSize};
use std::{cell::Cell, rc::Rc, time::Duration};

thread_local! {
    // Slint's clock stands still unless a test advances it, so timers and
    // the activity tick run only when a test asks for them.
    static CLOCK: Cell<Duration> = const { Cell::new(Duration::ZERO) };
}

struct Headless(Rc<MinimalSoftwareWindow>);
impl Platform for Headless {
    fn create_window_adapter(&self) -> Result<Rc<dyn WindowAdapter>, slint::PlatformError> {
        Ok(self.0.clone())
    }

    fn duration_since_start(&self) -> Duration {
        CLOCK.with(Cell::get)
    }
}

fn setup() -> (
    InstallerWindow,
    cybexos_installer::ui::Shared,
    Rc<MinimalSoftwareWindow>,
) {
    let surface = MinimalSoftwareWindow::new(RepaintBufferType::NewBuffer);
    slint::platform::set_platform(Box::new(Headless(surface.clone()))).unwrap();
    surface.set_size(PhysicalSize::new(1280, 800));
    let ui = InstallerWindow::new().unwrap();
    ui.show().unwrap();
    let app = App::new(&ui, Client::offline());
    app.borrow_mut().apply_static(Static {
        languages: vec![
            ("en_US.UTF-8".into(), "English".into()),
            ("de_DE.UTF-8".into(), "German".into()),
        ],
        layouts: vec![("us".into(), "US".into(), "us".into())],
        features: vec![("docker".into(), "Docker".into(), "Container engine".into())],
        ..Static::default()
    });
    app.borrow_mut().apply_state(State {
        phase: "setup".into(),
        ..State::default()
    });
    draw(&surface);
    (ui, app, surface)
}

fn draw(surface: &MinimalSoftwareWindow) {
    slint::platform::update_timers_and_animations();
    let mut pixels = vec![slint::Rgb8Pixel::default(); 1280 * 800];
    surface.draw_if_needed(|r| {
        r.render(&mut pixels, 1280);
    });
}

fn key(
    ui: &InstallerWindow,
    surface: &MinimalSoftwareWindow,
    text: impl Into<slint::SharedString>,
) {
    let text = text.into();
    ui.window()
        .dispatch_event(WindowEvent::KeyPressed { text: text.clone() });
    ui.window()
        .dispatch_event(WindowEvent::KeyReleased { text });
    draw(surface);
}

#[test]
fn close_is_reachable_and_tab_stays_in_every_sheet() {
    let (ui, _app, surface) = setup();
    let store = ui.global::<Store>();
    let background = Rc::new(Cell::new(0));
    let count = background.clone();
    store.on_start(move || count.set(count.get() + 1));
    for sheet in [
        "log", "wifi", "keyboard", "language", "checks", "disks", "hostname", "summary", "apps", "gpu", "timezone",
    ] {
        store.invoke_open_sheet(sheet.into());
        draw(&surface);
        // Initial sheet scope -> first interactive control, Close.
        key(&ui, &surface, Key::Tab);
        key(&ui, &surface, Key::Return);
        assert!(
            store.get_sheet().is_empty(),
            "Close not reachable in {sheet}"
        );
        // From any tab position Escape still closes, and background actions
        // cannot receive focus under the modal.
        store.invoke_open_sheet(sheet.into());
        draw(&surface);
        for _ in 0..45 {
            key(&ui, &surface, Key::Tab);
        }
        key(&ui, &surface, Key::Escape);
        assert!(
            store.get_sheet().is_empty(),
            "Escape not handled in {sheet}"
        );
        store.invoke_open_sheet(sheet.into());
        draw(&surface);
        ui.window().dispatch_event(WindowEvent::KeyPressed {
            text: Key::Shift.into(),
        });
        for _ in 0..45 {
            key(&ui, &surface, Key::Tab);
        }
        ui.window().dispatch_event(WindowEvent::KeyReleased {
            text: Key::Shift.into(),
        });
        key(&ui, &surface, Key::Escape);
        assert!(store.get_sheet().is_empty(), "Shift+Tab escaped {sheet}");
    }
    assert_eq!(background.get(), 0);
}

#[test]
fn snapshots_preserve_list_identity_and_selection_focus() {
    let (ui, app, surface) = setup();
    let store = ui.global::<Store>();
    store.invoke_open_sheet("language".into());
    draw(&surface);
    key(&ui, &surface, Key::Tab); // Close
    key(&ui, &surface, Key::Tab); // English
    key(&ui, &surface, Key::Tab); // German
    let before = store.get_languages();
    let mut next = State {
        phase: "setup".into(),
        ..State::default()
    };
    next.network.busy = true;
    app.borrow_mut().apply_state(next.clone());
    draw(&surface);
    assert!(
        before == store.get_languages(),
        "model was replaced on network update"
    );
    let picked = Rc::new(Cell::new(false));
    let result = picked.clone();
    store.on_choose_language(move |language| result.set(language == "de_DE.UTF-8"));
    key(&ui, &surface, Key::Return);
    assert!(picked.get(), "snapshot lost focus on German row");
    // Updating the selection also preserves the model and focused delegate.
    next.draft.locale = "de_DE.UTF-8".into();
    app.borrow_mut().apply_state(next);
    assert!(before == store.get_languages());
}

#[test]
fn repeated_enter_cannot_activate_install_or_other_actions() {
    let (ui, _app, surface) = setup();
    let store = ui.global::<Store>();
    store.set_screen("review".into());
    draw(&surface);
    let installs = Rc::new(Cell::new(0));
    let count = installs.clone();
    store.on_install(move || count.set(count.get() + 1));
    // Tab through every control while simulating the repeat from a held Enter.
    for _ in 0..25 {
        key(&ui, &surface, Key::Tab);
        ui.window().dispatch_event(WindowEvent::KeyPressRepeated {
            text: Key::Return.into(),
        });
        draw(&surface);
    }
    assert_eq!(installs.get(), 0);
}

#[test]
fn unchanged_snapshots_do_not_repaint_the_screen() {
    let (_ui, app, surface) = setup();
    let state = State {
        phase: "setup".into(),
        ..State::default()
    };
    app.borrow_mut().apply_state(state.clone());
    draw(&surface);
    let started = std::time::Instant::now();
    let mut frames = 0;
    let mut pixels = vec![slint::Rgb8Pixel::default(); 1280 * 800];
    for _ in 0..100 {
        app.borrow_mut().apply_state(state.clone());
        slint::platform::update_timers_and_animations();
        surface.draw_if_needed(|renderer| {
            frames += 1;
            renderer.render(&mut pixels, 1280);
        });
    }
    eprintln!(
        "100 unchanged snapshots: {} ms, {frames} frames",
        started.elapsed().as_millis()
    );
    assert_eq!(
        frames, 0,
        "unchanged state should not schedule a framebuffer repaint"
    );
}

fn log_pixels(surface: &MinimalSoftwareWindow) -> Vec<slint::Rgb8Pixel> {
    surface.request_redraw();
    let mut pixels = vec![slint::Rgb8Pixel::default(); 1280 * 800];
    surface.draw_if_needed(|renderer| {
        renderer.render(&mut pixels, 1280);
    });
    (220..400)
        .flat_map(|y| pixels[y * 1280 + 100..y * 1280 + 700].iter().copied())
        .collect()
}

#[test]
fn log_scrolls_with_keyboard_and_refresh_keeps_the_reading_position() {
    let (ui, _app, surface) = setup();
    let store = ui.global::<Store>();
    let mut text: String = (0..250)
        .map(|i| format!("Log line {i:03}: installation diagnostics\n"))
        .collect();
    store.set_details(text.clone().into());
    store.invoke_open_sheet("log".into());
    draw(&surface);
    key(&ui, &surface, Key::Home);
    let head = log_pixels(&surface);
    key(&ui, &surface, Key::End);
    let tail = log_pixels(&surface);
    assert!(
        head != tail,
        "Home and End must scroll the actual rendered log"
    );
    key(&ui, &surface, Key::PageUp);
    assert!(tail != log_pixels(&surface), "Page Up must scroll the log");
    key(&ui, &surface, Key::Home);
    text.push_str("New diagnostics while reading\n");
    store.set_details(text.into());
    draw(&surface);
    assert!(
        head == log_pixels(&surface),
        "refresh moved the reader to the end"
    );
}

#[test]
fn log_scrolls_with_wheel_content_drag_and_scrollbar_drag() {
    let (ui, _app, surface) = setup();
    let store = ui.global::<Store>();
    store.set_details((0..250).map(|i| format!("Log line {i:03}: installation diagnostics\n")).collect::<String>().into());
    store.invoke_open_sheet("log".into());
    draw(&surface);
    key(&ui, &surface, Key::Home);
    let head = log_pixels(&surface);
    let position = slint::LogicalPosition::new(300.0, 300.0);
    ui.window().dispatch_event(WindowEvent::PointerMoved { position });
    ui.window().dispatch_event(WindowEvent::PointerScrolled { position, delta_x: 0.0, delta_y: -240.0 });
    draw(&surface);
    CLOCK.with(|clock| clock.set(clock.get() + Duration::from_millis(250)));
    draw(&surface);
    assert!(head != log_pixels(&surface), "wheel must move the rendered log");
    key(&ui, &surface, Key::Home);
    ui.window().dispatch_event(WindowEvent::PointerPressed { position, button: slint::platform::PointerEventButton::Left });
    ui.window().dispatch_event(WindowEvent::PointerMoved { position: slint::LogicalPosition::new(300.0, 230.0) });
    draw(&surface);
    ui.window().dispatch_event(WindowEvent::PointerReleased { position: slint::LogicalPosition::new(300.0, 230.0), button: slint::platform::PointerEventButton::Left });
    draw(&surface);
    assert!(head != log_pixels(&surface), "content drag must move the rendered log");
    key(&ui, &surface, Key::Home);
    // The log panel is wide, with the scrollbar at its right content edge.
    let thumb = slint::LogicalPosition::new(1216.0, 142.0);
    ui.window().dispatch_event(WindowEvent::PointerPressed { position: thumb, button: slint::platform::PointerEventButton::Left });
    ui.window().dispatch_event(WindowEvent::PointerMoved { position: slint::LogicalPosition::new(1216.0, 430.0) });
    ui.window().dispatch_event(WindowEvent::PointerReleased { position: slint::LogicalPosition::new(1216.0, 430.0), button: slint::platform::PointerEventButton::Left });
    draw(&surface);
    assert!(head != log_pixels(&surface), "scrollbar drag must move the rendered log");
}

#[test]
fn network_panel_stays_available_while_installation_waits_for_reconnection() {
    let (ui, app, surface) = setup();
    let store = ui.global::<Store>();
    let mut state = State {
        phase: "installing".into(),
        stage: 4,
        message: "Connection interrupted. Reconnect Ethernet or Wi-Fi; installation will resume automatically.".into(),
        ..State::default()
    };
    app.borrow_mut().apply_state(state.clone());
    draw(&surface);
    press(&ui, &surface, "Network: Offline");
    assert_eq!(store.get_sheet(), "wifi", "the network chip was disabled during installation");
    state.elapsed = 30;
    state.network.busy = true;
    app.borrow_mut().apply_state(state.clone());
    draw(&surface);
    assert_eq!(store.get_sheet(), "wifi", "a background snapshot closed network recovery");
    assert!(store.get_install_waiting(), "the screen should say it waits for the network");
    state.message = "Connection restored. Resuming installation…".into();
    app.borrow_mut().apply_state(state);
    assert!(!store.get_install_waiting());
}

/// Click a button by its name.
fn press(ui: &InstallerWindow, surface: &MinimalSoftwareWindow, label: &str) {
    let (x, y) = node(ui, AccessibleRole::Button, label).origin();
    click(ui, surface, x + 14.0, y + 14.0);
}

/// Frames drawn while Slint's clock runs `ms` milliseconds ahead.
fn frames_over(surface: &MinimalSoftwareWindow, ms: u64) -> usize {
    let mut frames = 0;
    let mut pixels = vec![slint::Rgb8Pixel::default(); 1280 * 800];
    for _ in 0..ms / 40 {
        CLOCK.with(|clock| clock.set(clock.get() + Duration::from_millis(40)));
        slint::platform::update_timers_and_animations();
        surface.draw_if_needed(|renderer| {
            frames += 1;
            renderer.render(&mut pixels, 1280);
        });
    }
    frames
}

#[test]
fn hardware_preflight_distinguishes_detection_and_blocks_unsupported_graphics() {
    let (ui, app, surface) = setup();
    let store = ui.global::<Store>();
    let mut ready = State {
        phase: "setup".into(),
        memory: 16 << 30,
        hardware: serde_json::from_value(serde_json::json!({
            "nvidia": true, "nvidiaSelection": {"open": false, "closed": true},
            "graphicsDetail": "Driver selected for the detected IDs",
            "support": {"profileId": "fixture-xps", "profileName": "Fixture XPS", "status": "experimental",
                "summary": "Physical tests have not run.", "limitations": ["Built-in IPU7 camera is unsupported."]},
            "networkIssues": ["Network adapter 14e4:43a0 has no active driver"], "blockers": []
        })).unwrap(),
        ..State::default()
    };
    ready.firmware.uefi = true;
    ready.network.connected = true;
    ready.draft.nvidia_open = false;
    app.borrow_mut().apply_state(ready.clone());
    draw(&surface);
    let graphics = store.get_checks().iter().find(|c| c.label == "Graphics").unwrap();
    assert_eq!(graphics.state, 2, "detected graphics are not a desktop qualification pass");
    let network = store.get_checks().iter().find(|c| c.label == "Network").unwrap();
    assert_eq!(network.state, 3, "a second broken adapter must remain visible when connected");
    assert!(network.detail.contains("14e4:43a0"));
    assert!(!store.get_nvidia_open_available());
    assert!(store.get_nvidia_closed_available());
    assert!(store.get_can_start());
    let support = store.get_checks().iter().find(|c| c.label == "Hardware").unwrap();
    assert_eq!(support.state, 2, "profile detection is not a feature pass");
    assert!(support.value.contains("fixture-xps"));
    assert!(support.value.contains("experimental"));
    assert!(support.detail.contains("IPU7 camera is unsupported"));
    assert!(store.get_hardware_detail().contains("IPU7 camera is unsupported"));
    assert!(store.get_hardware_identity().contains("Fixture XPS"));

    ready.hardware.insert("blockers".into(), serde_json::json!(["No packaged NVIDIA driver supports all detected GPUs"]));
    app.borrow_mut().apply_state(ready.clone());
    assert!(!store.get_can_start());
    let graphics = store.get_checks().iter().find(|c| c.label == "Graphics").unwrap();
    assert_eq!(graphics.state, 4);
    assert!(graphics.detail.contains("No packaged NVIDIA driver"));

    ready.phase = "preflight".into();
    ready.firmware.secure_boot = true;
    ready.error = "Secure Boot is enabled".into();
    app.borrow_mut().apply_state(ready);
    assert!(store.get_stop_steps().iter().any(|step| step == "Turn Secure Boot off, often under Security or Boot."));
    assert_eq!(store.get_stop_action(), "firmware");
}

#[test]
fn an_accepted_test_build_never_reads_as_a_verified_release() {
    let (ui, app, surface) = setup();
    let store = ui.global::<Store>();
    let release = |unreleased: bool, phase: &str| {
        let fixture = serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": phase,
            "unreleased": unreleased, "network": {"connected": true}, "firmware": {"uefi": true}, "memory": 17179869184u64,
            "draft": {"screen": "software", "disk": "/dev/vda", "username": "ada"},
            "disks": [{"path": "/dev/vda", "size": 85899345920u64, "available": true, "model": "QA"}]});
        app.borrow_mut().apply_state(state_from(fixture));
        draw(&surface);
        let check = store.get_checks().iter().find(|c| c.label == "Release").unwrap();
        let rows = store.get_summary_right();
        let row = (0..rows.row_count()).map(|i| rows.row_data(i).unwrap()).find(|r| r.label == "System").unwrap();
        (check, row)
    };
    // The medium's own release: verified, and green.
    let (check, row) = release(false, "setup");
    assert_eq!((check.value.as_str(), check.detail.as_str(), check.state), ("Cybex OS ", "Bundled installation source, verified", 0));
    assert!(!row.warn && row.detail == "on this stick, checked");
    assert_eq!(store.get_check_line(), "");
    // An unreleased build after consent keeps its warning in the system check
    // and on the review, but the first screen does not ask again.
    let (check, row) = release(true, "setup");
    assert!(check.value.starts_with("Test build"));
    assert_eq!(check.state, 3);
    assert_eq!(store.get_check_line(), "");
    assert!(row.warn && row.value.starts_with("NixOS · Test build") && row.detail.contains("not a published release"));
    let (_, row) = release(true, "review");
    assert!(row.warn);
}

#[test]
fn the_first_screen_says_where_it_stands_in_one_line_and_holds_still() {
    use cybexos_installer::protocol::{Disk, Preflight};
    let (ui, app, surface) = setup();
    let store = ui.global::<Store>();
    app.borrow_mut().apply_state(State { phase: "loading".into(), ..State::default() });
    draw(&surface);
    assert!(store.get_busy() && !store.get_can_start());
    // The checks themselves are a sheet, with a 1 Hz tick while they run.
    store.invoke_open_sheet("checks".into());
    frames_over(&surface, 1000); // the words have come in
    let checking = frames_over(&surface, 3000);
    assert!((1..=4).contains(&checking), "checking drew {checking} frames in 3 s");
    store.invoke_close_sheet();
    let mut ready = State {
        phase: "setup".into(),
        memory: 16 << 30,
        disks: vec![Disk { path: "/dev/vda".into(), available: true, ..Disk::default() }],
        ..State::default()
    };
    ready.firmware.uefi = true;
    ready.network.connected = true;
    app.borrow_mut().apply_state(ready.clone());
    draw(&surface);
    frames_over(&surface, 2000);
    assert!(!store.get_busy() && store.get_can_start());
    assert_eq!(store.get_check_line(), "");
    assert_eq!(frames_over(&surface, 10_000), 0, "a finished check should hold still");
    // A warning is said in one line; a problem leads.
    ready.memory = 4 << 30;
    app.borrow_mut().apply_state(ready.clone());
    assert!(store.get_check_line().contains("Under 8 GB"));
    ready.hardware.insert("blockers".into(), serde_json::json!(["No packaged NVIDIA driver supports all detected GPUs"]));
    app.borrow_mut().apply_state(ready.clone());
    assert!(!store.get_can_start());
    // Only the network is missing: that is the next step, not an error.
    let offline = |kind: &str| State {
        phase: "preflight".into(),
        error: "DNS could not resolve cache.nixos.org.".into(),
        preflight: Some(Preflight { kind: kind.into() }),
        ..State::default()
    };
    app.borrow_mut().apply_state(offline("network"));
    draw(&surface);
    assert_eq!(store.get_screen(), "welcome");
    assert!(store.get_needs_network());
    assert_eq!(store.get_preflight_error(), "");
    assert!(store.get_checks().iter().any(|c| c.label == "Release" && c.state == 0), "the stick itself is fine");
    frames_over(&surface, 2000);
    assert_eq!(frames_over(&surface, 10_000), 0, "a waiting question should hold still");
    // Anything else about the medium is an error, with its own words.
    app.borrow_mut().apply_state(offline("medium"));
    assert!(!store.get_needs_network());
    assert!(store.get_preflight_error().contains("DNS could not resolve"));
}

#[test]
fn the_installation_counts_real_packages_and_a_failure_says_what_to_do() {
    use cybexos_installer::protocol::{Failed, Progress};
    let (ui, app, surface) = setup();
    let store = ui.global::<Store>();
    let mut state = State { phase: "installing".into(), stage: 2, disk_touched: Some(true), ..State::default() };
    state.network.connected = true;
    app.borrow_mut().apply_state(state.clone());
    draw(&surface);
    assert_eq!((store.get_count().as_str(), store.get_share()), ("", 0.0));
    assert_eq!(store.get_stage_title(), "Creating filesystems and encryption");
    frames_over(&surface, 2000);
    let installing = frames_over(&surface, 3000);
    assert!(installing <= 4, "installing drew {installing} frames in 3 s");
    state.stage = 4;
    state.progress = Some(Progress { done: 1250, total: 2500, name: "firefox-151.0".into() });
    app.borrow_mut().apply_state(state.clone());
    draw(&surface);
    assert_eq!((store.get_count().as_str(), store.get_count_of().as_str(), store.get_count_name().as_str()), ("1,250", "2,500", "firefox-151.0"));
    assert!((store.get_share() - 0.485).abs() < 0.001);
    // Every package is there, but the account and the boot loader are not.
    state.stage = 5;
    state.progress = Some(Progress { done: 2500, total: 2500, name: String::new() });
    app.borrow_mut().apply_state(state.clone());
    assert_eq!(store.get_count(), "");
    assert!(store.get_share() < 1.0);
    assert_eq!(store.get_stage_title(), "Setting up your account and keyboard");

    state.phase = "error".into();
    state.error = "Command nixos-install failed (exit 1).".into();
    state.progress = Some(Progress { done: 1250, total: 2500, name: "firefox-151.0".into() });
    state.failure = Some(Failed { code: "download".into(), retry: true, stage: 4, elapsed: 372 });
    app.borrow_mut().apply_state(state.clone());
    draw(&surface);
    assert_eq!(store.get_screen(), "failed");
    assert_eq!(store.get_fail_reason(), "One download kept failing.");
    assert_eq!(store.get_fail_where(), "1,250 of 2,500 packages · Stopped after 6:12");
    assert_eq!(store.get_fail_message(), "Command nixos-install failed (exit 1).");
    node(&ui, AccessibleRole::Button, "Try again");
    node(&ui, AccessibleRole::Button, "Save the log");
    // Without a way to try again, starting over is the first thing offered.
    state.failure = None;
    app.borrow_mut().apply_state(state);
    draw(&surface);
    assert!(nodes(&ui, AccessibleRole::Button).iter().all(|n| n.label() != "Try again"));
    node(&ui, AccessibleRole::Button, "Start over");
}

#[test]
fn wifi_submission_keeps_keyboard_focus_in_the_network_panel() {
    use cybexos_installer::protocol::WifiNetwork;
    let (ui, app, surface) = setup();
    let store = ui.global::<Store>();
    let mut state = State { phase: "setup".into(), ..State::default() };
    state.network.wifi.interface = "wlan0".into();
    state.network.wifi.networks = vec![WifiNetwork {
        ssid: "Test network".into(), security: "WPA2".into(), ..WifiNetwork::default()
    }];
    app.borrow_mut().apply_state(state);
    store.invoke_open_sheet("wifi".into());
    draw(&surface);
    for _ in 0..3 { key(&ui, &surface, Key::Tab); }
    // Choosing a network puts the cursor in its password.
    key(&ui, &surface, Key::Return);
    for letter in "testsecret".chars() { key(&ui, &surface, letter.to_string()); }
    key(&ui, &surface, Key::Return);
    assert_eq!(store.get_wifi_selected(), -1);
    draw(&surface);
    key(&ui, &surface, Key::Escape);
    assert_eq!(store.get_sheet(), "", "submitting removed the focused field and stranded Escape");
}

#[test]
fn wifi_refresh_preserves_credentials_but_reordering_clears_selection() {
    use cybexos_installer::protocol::WifiNetwork;
    use std::cell::RefCell;
    let (ui, app, surface) = setup();
    let store = ui.global::<Store>();
    let mut state = State {
        phase: "setup".into(),
        ..State::default()
    };
    state.network.wifi.interface = "wlan0".into();
    state.network.wifi.networks = vec![WifiNetwork {
        ssid: "Test network".into(),
        security: "WPA2".into(),
        signal: 80,
        ..WifiNetwork::default()
    }];
    app.borrow_mut().apply_state(state.clone());
    store.invoke_open_sheet("wifi".into());
    draw(&surface);
    for _ in 0..3 {
        key(&ui, &surface, Key::Tab);
    } // Close, Refresh, network
    key(&ui, &surface, Key::Return);
    assert_eq!(store.get_wifi_selected(), 0);
    for letter in "testsecret".chars() {
        key(&ui, &surface, letter.to_string());
    }
    state.network.wifi.networks[0].signal = 70;
    app.borrow_mut().apply_state(state.clone());
    draw(&surface);
    let password = Rc::new(RefCell::new(String::new()));
    let observed = password.clone();
    store.on_wifi_connect(move |_, secret, _| *observed.borrow_mut() = secret.to_string());
    key(&ui, &surface, Key::Return);
    assert_eq!(*password.borrow(), "testsecret");
    state.network.wifi.networks.insert(
        0,
        WifiNetwork {
            ssid: "Other network".into(),
            ..WifiNetwork::default()
        },
    );
    app.borrow_mut().apply_state(state);
    assert_eq!(
        store.get_wifi_selected(),
        -1,
        "credentials could move to another SSID"
    );
}

const SOFTWARE: &str = r#"{"type":"static","schema":"cybexos.installer-state.v1",
    "layouts":[["us","US","us"]],"languages":[["en_US.UTF-8","English"]],
    "features":[["docker","Docker","Container engine"],["proprietary","Proprietary applications","Vendor apps"]],
    "software":{"profiles":[
        {"id":"development","name":"Software Development","short":"Development","icon":"code","default":true,"onMedium":true,
         "includes":[{"name":"Docker","icon":""}],"apps":["zed"],"features":["developer","docker"],"downloadBytes":0,"vendor":0},
        {"id":"office","name":"Office & Productivity","short":"Office","icon":"briefcase","apps":["writer"],"downloadBytes":90000000,"vendor":0},
        {"id":"chat","name":"Chat & Meetings","short":"Chat","icon":"messages","apps":["slack"],"downloadBytes":5,"vendor":1}],
     "apps":{"zed":{"name":"Zed","free":true,"icon":"","downloadBytes":1},
             "writer":{"name":"Writer","free":true,"icon":"","downloadBytes":1},
             "slack":{"name":"Slack","free":false,"icon":"","downloadBytes":0}}}}"#;

/// A recording controller on the Software step with the given draft and network.
fn software_setup(
    draft: serde_json::Value,
    online: bool,
) -> (InstallerWindow, cybexos_installer::ui::Shared, Rc<MinimalSoftwareWindow>, cybexos_installer::client::Recorder) {
    use cybexos_installer::protocol::{parse, Message};
    let surface = MinimalSoftwareWindow::new(RepaintBufferType::NewBuffer);
    slint::platform::set_platform(Box::new(Headless(surface.clone()))).unwrap();
    surface.set_size(PhysicalSize::new(1280, 800));
    let ui = InstallerWindow::new().unwrap();
    ui.show().unwrap();
    let (client, recorder) = Client::recording();
    let app = App::new(&ui, client);
    let Some(Message::Static(statics)) = parse(SOFTWARE) else { panic!("static fixture") };
    app.borrow_mut().apply_static(*statics);
    let mut state = serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "setup",
        "network": {"connected": online}, "draft": {"screen": "software", "profiles": ["development"], "disk": "/dev/vda"},
        "disks": [{"path": "/dev/vda", "size": 85899345920u64, "available": true, "model": "QA"}],
        "software": {"profiles": ["development"], "online": online}});
    for (key, value) in draft.as_object().unwrap() {
        state["draft"][key] = value.clone();
    }
    app.borrow_mut().apply_state(state_from(state));
    draw(&surface);
    recorder.take();
    (ui, app, surface, recorder)
}

fn state_from(value: serde_json::Value) -> State {
    use cybexos_installer::protocol::{parse, Message};
    let Some(Message::State(state)) = parse(&value.to_string()) else { panic!("state fixture") };
    *state
}

fn click(ui: &InstallerWindow, surface: &MinimalSoftwareWindow, x: f32, y: f32) {
    let position = slint::LogicalPosition::new(x, y);
    for event in [
        WindowEvent::PointerPressed { position, button: slint::platform::PointerEventButton::Left },
        WindowEvent::PointerReleased { position, button: slint::platform::PointerEventButton::Left },
    ] {
        ui.window().dispatch_event(event);
    }
    draw(surface);
}

#[test]
fn restart_click_reports_pending_and_failed_power_requests() {
    let (ui, app, surface, sent) = software_setup(serde_json::json!({}), true);
    let store = ui.global::<Store>();
    let mut state = serde_json::json!({"phase": "complete",
        "result": {"username": "ada", "hostname": "ada-cybexos", "encrypted": true}});
    app.borrow_mut().apply_state(serde_json::from_value(state.clone()).unwrap());
    draw(&surface);
    press(&ui, &surface, "Restart");
    assert_eq!(sent.take(), vec![serde_json::json!({"action": "power", "kind": "reboot"})]);

    state["power"] = serde_json::json!({"busy": true, "kind": "reboot", "error": ""});
    app.borrow_mut().apply_state(serde_json::from_value(state.clone()).unwrap());
    draw(&surface);
    assert!(store.get_power_busy());
    assert_eq!(store.get_power_message(), "Restarting…");
    press(&ui, &surface, "Restart");
    store.invoke_power("poweroff".into());
    assert!(sent.take().is_empty(), "shutdown pending must disable repeated power actions");

    state["power"] = serde_json::json!({"busy": false, "kind": "reboot",
        "error": "The power request failed. Please retry."});
    app.borrow_mut().apply_state(serde_json::from_value(state).unwrap());
    draw(&surface);
    assert!(!store.get_power_busy());
    assert_eq!(store.get_power_message(), "The power request failed. Please retry.");
    assert_eq!(store.get_screen(), "done", "power errors must retain the successful installation");
    press(&ui, &surface, "Restart");
    assert_eq!(sent.take(), vec![serde_json::json!({"action": "power", "kind": "reboot"})]);
}

#[test]
fn the_software_step_holds_the_password_until_its_continue() {
    let (ui, _app, surface, sent) = software_setup(serde_json::json!({"screen": "account", "username": "ada"}), true);
    let store = ui.global::<Store>();
    store.set_screen("account".into());
    store.set_username("ada".into());
    store.set_password("correct horse battery".into());
    store.set_confirm("correct horse battery".into());
    store.invoke_passwords_edited();
    store.invoke_finish_step("software".into());
    assert_eq!(store.get_screen(), "software");
    let requests = sent.take();
    assert_eq!(requests, [serde_json::json!({"action": "draft", "values": {"screen": "software"}})],
               "the account step sends no password");
    draw(&surface);
    // Enter on the Software step asks for the review with the held password.
    key(&ui, &surface, Key::Return);
    let requests = sent.take();
    assert_eq!(requests.len(), 1);
    assert_eq!(requests[0]["action"], "review");
    assert_eq!(requests[0]["password"], "correct horse battery");
    // A restarted screen (a new keyboard layout) lost the password: back to You.
    store.set_password("".into());
    store.set_confirm("".into());
    store.set_review_busy(false);
    store.invoke_continue_software();
    assert_eq!(store.get_screen(), "account");
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"screen": "account"}})]);
}

#[test]
fn profile_cards_toggle_and_need_the_internet_unless_on_the_medium() {
    let (ui, app, surface, sent) = software_setup(serde_json::json!({}), true);
    let store = ui.global::<Store>();
    let cards = store.get_profiles();
    assert_eq!(cards.row_count(), 3);
    let development = cards.row_data(0).unwrap();
    assert!(development.selected);
    assert_eq!(development.size, "On this stick");
    assert_eq!(store.get_software_note(), "All on this stick");
    // The second card, Office & Productivity.
    click(&ui, &surface, 293.0, 400.0);
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"profiles": ["development", "office"]}})]);
    click(&ui, &surface, 133.0, 400.0);
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"profiles": []}})]);

    // Offline, a chosen download profile stays chosen and can be dropped;
    // one not chosen can't be added. Review waits for the connection.
    let offline = serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "setup",
        "network": {"connected": false}, "draft": {"screen": "software", "profiles": ["development", "office"]},
        "software": {"profiles": ["development", "office"], "online": false}});
    app.borrow_mut().apply_state(state_from(offline));
    draw(&surface);
    let office = store.get_profiles().row_data(1).unwrap();
    assert!(!office.available && office.selected);
    assert_eq!(office.size, "Needs internet");
    assert!(store.get_offline());
    store.invoke_toggle_profile("chat".into());
    assert!(sent.take().is_empty(), "a download profile was added offline");
    store.invoke_toggle_profile("office".into());
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"profiles": ["development"]}})]);
    store.invoke_install();
    assert!(sent.take().is_empty(), "install was sent offline");
}

#[test]
fn customize_switches_apps_and_system_features_from_the_keyboard() {
    let (ui, app, surface, sent) = software_setup(serde_json::json!({"profiles": ["development", "chat"]}), true);
    let store = ui.global::<Store>();
    store.invoke_open_sheet("apps".into());
    draw(&surface);
    let rows: Vec<_> = (0..store.get_custom_rows().row_count()).map(|i| store.get_custom_rows().row_data(i).unwrap()).collect();
    let titles: Vec<&str> = rows.iter().map(|r| r.title.as_str()).collect();
    assert_eq!(titles, ["Software Development", "Zed", "Also includes Docker.", "Chat & Meetings", "Slack",
                        "System features", "Docker", "Proprietary applications"]);
    key(&ui, &surface, Key::Tab); // Close
    key(&ui, &surface, Key::Tab); // Zed
    key(&ui, &surface, " ");
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"appsOff": ["zed"]}})]);
    store.invoke_toggle_feature("proprietary".into());
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"features": {"proprietary": false}}})]);

    // Without proprietary applications, unfree apps cannot be switched on.
    let state = serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "setup",
        "network": {"connected": true}, "draft": {"screen": "software", "profiles": ["development", "chat"],
        "appsOff": ["zed"], "features": {"proprietary": false}},
        "software": {"profiles": ["development", "chat"], "online": true, "withheld": 1}});
    app.borrow_mut().apply_state(state_from(state));
    draw(&surface);
    let rows: Vec<_> = (0..store.get_custom_rows().row_count()).map(|i| store.get_custom_rows().row_data(i).unwrap()).collect();
    let zed = rows.iter().find(|r| r.title == "Zed").unwrap();
    assert!(zed.enabled && !zed.on);
    let slack = rows.iter().find(|r| r.title == "Slack").unwrap();
    assert!(!slack.enabled && !slack.on);
    assert!(rows.iter().any(|r| r.kind == 3 && r.warn && r.title.contains("Codex still comes along")));
    key(&ui, &surface, Key::Escape);
    assert_eq!(store.get_sheet(), "");
}

#[test]
fn review_back_and_change_return_to_the_software_step() {
    let (ui, app, surface, sent) = software_setup(serde_json::json!({}), true);
    let store = ui.global::<Store>();
    let review = serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "review",
        "network": {"connected": true}, "draft": {"screen": "software", "profiles": ["development"], "disk": "/dev/vda"},
        "disks": [{"path": "/dev/vda", "size": 85899345920u64, "available": true, "model": "QA"}],
        "software": {"profiles": ["development"], "online": true}});
    app.borrow_mut().apply_state(state_from(review));
    draw(&surface);
    assert_eq!(store.get_screen(), "review");
    let rows = store.get_summary_right();
    let software = (0..rows.row_count()).map(|i| rows.row_data(i).unwrap()).find(|r| r.label == "Software").unwrap();
    assert_eq!((software.value.as_str(), software.action.as_str()), ("Code", "software"));
    key(&ui, &surface, Key::Escape);
    assert_eq!(sent.take(), [serde_json::json!({"action": "back"})]);
    store.set_editing(false);
    store.set_screen("review".into());
    store.invoke_change("software".into());
    assert_eq!(sent.take(), [serde_json::json!({"action": "back"}), serde_json::json!({"action": "draft", "values": {"screen": "software"}})]);
    store.set_screen("review".into());
    store.invoke_change("account".into());
    assert_eq!(sent.take(), [serde_json::json!({"action": "back"}), serde_json::json!({"action": "draft", "values": {"screen": "account"}})]);
}

// ── screen readers, focus rings and reduced motion (2026-11-24 review) ─────

use i_slint_core::accessibility::{AccessibilityAction, AccessibleStringProperty as Said};
use i_slint_core::item_tree::ItemRc;
use i_slint_core::items::AccessibleRole;

/// One control as Slint's accessibility bridges describe it.
struct Node(ItemRc);

impl Node {
    fn said(&self, what: Said) -> String {
        self.0.accessible_string_property(what).map(|s| s.to_string()).unwrap_or_default()
    }
    fn label(&self) -> String {
        self.said(Said::Label)
    }
    fn checked(&self) -> bool {
        self.said(Said::Checkable) == "true" && self.said(Said::Checked) == "true"
    }
    fn activate(&self) {
        self.0.accessible_action(&AccessibilityAction::Default);
    }
    /// Its top-left corner on the canvas.
    fn origin(&self) -> (f32, f32) {
        let at = self.0.map_to_window(self.0.geometry().origin);
        (at.x, at.y)
    }
}

/// Every visible element with this role, in the tree's order.
fn nodes(ui: &InstallerWindow, role: AccessibleRole) -> Vec<Node> {
    let root = ItemRc::new_root(i_slint_core::window::WindowInner::from_pub(ui.window()).component());
    let mut found = Vec::new();
    root.visit_descendants(|item| {
        if item.is_visible() && item.accessible_role() == role {
            found.push(Node(item.clone()));
        }
        std::ops::ControlFlow::<()>::Continue(())
    });
    found
}

fn node(ui: &InstallerWindow, role: AccessibleRole, label: &str) -> Node {
    let all = nodes(ui, role);
    let labels: Vec<String> = all.iter().map(Node::label).collect();
    all.into_iter().find(|n| n.label() == label).unwrap_or_else(|| panic!("no {role:?} {label:?} among {labels:?}"))
}

/// The disk step with two disks, the first chosen and encrypted.
fn disk_setup() -> (InstallerWindow, cybexos_installer::ui::Shared, Rc<MinimalSoftwareWindow>, cybexos_installer::client::Recorder) {
    let (ui, app, surface, sent) = software_setup(serde_json::json!({}), true);
    app.borrow_mut().apply_state(state_from(serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1",
        "phase": "setup", "network": {"connected": true},
        "draft": {"screen": "disk", "disk": "/dev/vda", "encrypted": true, "profiles": ["development"]},
        "software": {"profiles": ["development"], "online": true},
        "disks": [{"path": "/dev/vda", "model": "Alpha", "size": 85899345920u64, "available": true, "bus": "NVMe", "filesystems": ["ntfs"]},
                  {"path": "/dev/vdb", "model": "Beta", "size": 500107862016u64, "available": true, "bus": "SATA"}]})));
    draw(&surface);
    sent.take();
    (ui, app, surface, sent)
}

#[test]
fn screen_readers_hear_every_control_and_its_state() {
    let (ui, app, surface, sent) = disk_setup();
    let store = ui.global::<Store>();
    // What happens to the disk is said, not only drawn.
    node(&ui, AccessibleRole::Text, "Cybex OS erases all files and partitions on this disk.");
    assert_eq!(store.get_disk_contents(), "Found on this disk · Windows (NTFS)");
    press(&ui, &surface, "Details and other disks");
    // Which disk is chosen: radio buttons named by model and size.
    let disks = nodes(&ui, AccessibleRole::RadioButton);
    assert_eq!(disks.iter().map(Node::label).collect::<Vec<_>>(), ["Alpha, 86 GB", "Beta, 500 GB"]);
    assert_eq!(disks.iter().map(Node::checked).collect::<Vec<_>>(), [true, false]);
    assert_eq!(disks[0].said(Said::Description), "/dev/vda · no serial number · 80 GiB · NVMe · has Windows (NTFS)");
    disks[1].activate();
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"disk": "/dev/vdb"}})]);
    assert_eq!(store.get_sheet(), "", "a chosen disk is shown on the step itself");
    draw(&surface);
    // Whether encryption is on: a named switch.
    let encryption = node(&ui, AccessibleRole::Switch, "Lock it with my password");
    assert!(encryption.checked());
    encryption.activate();
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"encrypted": false}})]);
    // The top bar's chips say what they are, not just "US".
    node(&ui, AccessibleRole::Button, "Network: Ethernet");
    node(&ui, AccessibleRole::Button, "Keyboard layout: US");

    // Software profiles are checkboxes.
    store.set_screen("software".into());
    draw(&surface);
    let development = node(&ui, AccessibleRole::Checkbox, "Code");
    assert!(development.checked());
    assert!(development.said(Said::Description).contains("On this stick"));
    let office = node(&ui, AccessibleRole::Checkbox, "Office");
    assert!(!office.checked());
    office.activate();
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"profiles": ["development", "office"]}})]);

    // Sheet lists: the chosen language is the selected item.
    store.invoke_open_sheet("language".into());
    draw(&surface);
    let english = node(&ui, AccessibleRole::ListItem, "English");
    assert_eq!(english.said(Said::ItemSelected), "true");
    english.activate();
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"locale": "en_US.UTF-8"}})]);

    // The ⋯ chip opens the menu, whose Reduce motion switch says its state.
    store.invoke_close_sheet();
    draw(&surface);
    node(&ui, AccessibleRole::Button, "Installer menu").activate();
    assert_eq!(store.get_sheet(), "tools");
    draw(&surface);
    let motion = node(&ui, AccessibleRole::Switch, "Reduce motion");
    assert!(!motion.checked());
    motion.activate();
    assert!(store.get_reduced_motion() && motion.checked());
    assert_eq!(store.get_sheet(), "tools", "the menu closed under the switch");
    let _ = app;
}

#[test]
fn focus_rings_show_after_keys_and_hide_after_clicks() {
    let (ui, _app, surface, sent) = disk_setup();
    let store = ui.global::<Store>();
    frames_over(&surface, 3000); // the words have come in and the disk is taken over
    let frame = || {
        surface.request_redraw();
        let mut pixels = vec![slint::Rgb8Pixel::default(); 1280 * 800];
        surface.draw_if_needed(|renderer| {
            renderer.render(&mut pixels, 1280);
        });
        pixels
    };
    // The accent ring stands 2 to 4 px clear of a control's left edge.
    let ring = |pixels: &[slint::Rgb8Pixel], (x, y): (f32, f32), height: f32| {
        let p = pixels[(y + height / 2.0) as usize * 1280 + x as usize - 3];
        p.b > 200 && p.r > 200
    };
    let switch = node(&ui, AccessibleRole::Switch, "Lock it with my password").origin();
    let second = node(&ui, AccessibleRole::Button, "Details and other disks").origin();
    // A click focuses and flips the switch without drawing a ring.
    click(&ui, &surface, switch.0 + 24.0, switch.1 + 14.0);
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"encrypted": false}})]);
    assert!(!store.get_keyboard_modality());
    assert!(!ring(&frame(), switch, 36.0), "a click drew a keyboard focus ring");
    // Any key shows where focus is.
    key(&ui, &surface, Key::Shift);
    assert!(store.get_keyboard_modality());
    assert!(ring(&frame(), switch, 36.0), "a key did not show the focused switch");
    // A click on another control moves focus there, still without a ring.
    click(&ui, &surface, second.0 + 30.0, second.1 + 14.0);
    assert_eq!(store.get_sheet(), "disks");
    store.invoke_close_sheet();
    draw(&surface);
    let pixels = frame();
    assert!(!store.get_keyboard_modality());
    assert!(!ring(&pixels, switch, 36.0) && !ring(&pixels, second, 34.0));
    // Tab always shows where it went.
    key(&ui, &surface, Key::Tab);
    assert!(store.get_keyboard_modality());
}

#[test]
fn reduced_motion_stops_the_activity_tick_and_every_movement() {
    let (ui, app, surface) = setup();
    let store = ui.global::<Store>();
    app.borrow_mut().apply_state(State { phase: "loading".into(), ..State::default() });
    store.invoke_open_sheet("checks".into());
    draw(&surface);
    assert!(frames_over(&surface, 3000) >= 2, "the activity marks should blink while checking");
    store.invoke_toggle_reduced_motion();
    assert!(store.get_reduced_motion());
    draw(&surface);
    let still = frames_over(&surface, 3000);
    assert!(still <= 1, "the activity marks blinked with reduced motion on ({still} frames)");
    store.invoke_close_sheet();
    // The line jumps to the next step and Cybex OS is on the disk at once.
    let disk = serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "setup",
        "network": {"connected": true}, "draft": {"screen": "disk", "disk": "/dev/vda"},
        "disks": [{"path": "/dev/vda", "size": 85899345920u64, "available": true, "model": "QA", "filesystems": ["ntfs"]}]});
    app.borrow_mut().apply_state(state_from(disk));
    draw(&surface);
    draw(&surface);
    let moved = frames_over(&surface, 3000);
    assert!(moved <= 1, "the disk step moved with reduced motion on ({moved} frames)");
}

// ── the base system: NixOS or Arch Linux (2026-12-19) ───────────────────────

/// The rows of one review column.
fn summary(rows: slint::ModelRc<cybexos_installer::SummaryRow>) -> Vec<cybexos_installer::SummaryRow> {
    (0..rows.row_count()).map(|i| rows.row_data(i).unwrap()).collect()
}

#[test]
fn choose_the_system_between_welcome_and_disk() {
    let (ui, app, surface, sent) = software_setup(serde_json::json!({"screen": "welcome"}), true);
    let store = ui.global::<Store>();
    let screen = |name| serde_json::json!({"action": "draft", "values": {"screen": name}});
    let arch = serde_json::json!({"action": "draft", "values": {"base": "arch"}});
    let nixos = serde_json::json!({"action": "draft", "values": {"base": "nixos"}});
    let refresh = |base: &str| {
        app.borrow_mut().apply_state(state_from(serde_json::json!({
            "type": "state", "schema": "cybexos.installer-state.v1", "phase": "setup",
            "network": {"connected": true}, "draft": {"screen": "system", "base": base}
        })));
        draw(&surface);
    };

    key(&ui, &surface, Key::Return);
    assert_eq!(sent.take(), [screen("system")]);
    refresh("nixos");
    assert_eq!(store.get_screen(), "system");
    let bases = nodes(&ui, AccessibleRole::RadioButton);
    assert_eq!(bases.iter().map(Node::label).collect::<Vec<_>>(), ["NixOS", "Arch Linux"]);
    assert_eq!(bases.iter().map(Node::checked).collect::<Vec<_>>(), [true, false]);
    assert!(bases[0].said(Said::Description).contains("Most apps change twice a year"));
    assert!(bases[1].said(Said::Description).contains("Fresh versions every week"));
    assert!(bases[1].said(Said::Description).contains("Downloads everything"));
    bases[0].activate();
    assert!(sent.take().is_empty());
    key(&ui, &surface, Key::RightArrow);
    assert_eq!(sent.take(), [arch.clone()]);
    refresh("arch");
    assert!(store.get_arch());
    assert_eq!(nodes(&ui, AccessibleRole::RadioButton).iter().map(Node::checked).collect::<Vec<_>>(), [false, true]);
    key(&ui, &surface, Key::LeftArrow);
    assert_eq!(sent.take(), [nixos]);
    refresh("nixos");
    click(&ui, &surface, 900., 400.);
    assert_eq!(sent.take(), [arch]);
    refresh("arch");
    node(&ui, AccessibleRole::Button, "Continue").activate();
    draw(&surface);
    assert_eq!(sent.take(), [screen("disk")]);
    key(&ui, &surface, Key::Escape);
    assert_eq!(sent.take(), [screen("system")]);
    assert!(store.get_arch());
    key(&ui, &surface, Key::Escape);
    assert_eq!(sent.take(), [screen("welcome")]);
    node(&ui, AccessibleRole::Button, "Start").activate();
    draw(&surface);
    assert_eq!(sent.take(), [screen("system")]);
    key(&ui, &surface, Key::Return);
    assert_eq!(sent.take(), [screen("disk")]);
    node(&ui, AccessibleRole::Button, "Back").activate();
    assert_eq!(sent.take(), [screen("system")]);
}

#[test]
fn arch_downloads_every_profile_and_the_review_changes_its_base_in_place() {
    // Offline on Arch Linux, even the medium's own profile needs the internet.
    let (ui, app, surface, sent) = software_setup(serde_json::json!({"base": "arch", "profiles": []}), false);
    let store = ui.global::<Store>();
    let cards = store.get_profiles();
    let development = (0..cards.row_count()).map(|i| cards.row_data(i).unwrap()).find(|c| c.id == "development").unwrap();
    assert!(!development.available, "Arch takes nothing from the medium");
    assert_eq!(development.size.as_str(), "Needs internet");
    store.invoke_toggle_profile("development".into());
    assert_eq!(sent.take(), Vec::<serde_json::Value>::new());

    let review = |base: &str| serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "review",
        "network": {"connected": true}, "draft": {"screen": "software", "base": base, "profiles": ["development"], "disk": "/dev/vda"},
        "disks": [{"path": "/dev/vda", "size": 85899345920u64, "available": true, "model": "QA"}],
        "software": {"profiles": ["development"], "online": true}});
    app.borrow_mut().apply_state(state_from(review("arch")));
    draw(&surface);
    assert_eq!(store.get_screen(), "review");
    let right = summary(store.get_summary_right());
    let system = &right[0];
    assert_eq!((system.label.as_str(), system.value.as_str()), ("System", "Arch Linux"));
    assert_eq!((system.action.as_str(), system.action_label.as_str()), ("system", "Change"));
    assert!(system.detail.contains("checked while it installs") && !system.warn);
    // Four rows a side: the base replaces the release row instead of adding one.
    assert_eq!((summary(store.get_summary_left()).len(), right.len()), (3, 4));
    assert!(right.iter().all(|r| r.label != "Release"));
    let software = right.iter().find(|r| r.label == "Software").unwrap();
    assert_eq!(software.detail.as_str(), "downloads while it installs");
    // Change opens the step itself, and its Continue comes back here.
    store.invoke_change("system".into());
    assert_eq!(store.get_screen(), "system");
    assert!(store.get_editing());
    sent.take();
    let mut step = review("nixos");
    (step["phase"], step["draft"]["screen"]) = ("setup".into(), "system".into());
    app.borrow_mut().apply_state(state_from(step));
    app.borrow_mut().apply_state(state_from(review("nixos")));
    draw(&surface);
    let system = summary(store.get_summary_right()).remove(0);
    assert_eq!(system.label.as_str(), "System");
    assert!(system.value.starts_with("NixOS · Cybex OS") && system.detail == "on this stick, checked");
    assert_eq!(summary(store.get_summary_right()).iter().find(|r| r.label == "Software").unwrap().detail.as_str(),
               "all on this stick");
}

#[test]
fn arch_installations_show_their_own_stages() {
    let (ui, app, surface, _sent) = software_setup(serde_json::json!({}), true);
    let store = ui.global::<Store>();
    let installing = |base: &str| serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "installing",
        "stage": 3, "network": {"connected": true}, "diskTouched": true, "draft": {"base": base}});
    app.borrow_mut().apply_state(state_from(installing("arch")));
    draw(&surface);
    assert_eq!(store.get_stage_title(), "Downloading and installing Arch Linux");
    // pacman's two steps per package: first the downloads, then the installs.
    for (done, count, what) in [(300, "300", "of 671 packages downloaded"), (671, "0", "of 671 packages installed"), (1000, "329", "of 671 packages installed")] {
        let mut state = installing("arch");
        state["progress"] = serde_json::json!({"done": done, "total": 1342, "name": "hyprland-0.57.1"});
        app.borrow_mut().apply_state(state_from(state));
        assert_eq!((store.get_count().as_str(), store.get_count_what().as_str()), (count, what));
    }
    app.borrow_mut().apply_state(state_from(installing("nixos")));
    draw(&surface);
    assert_eq!(store.get_stage_title(), "Recording hardware and your configuration");
}

// ── the red button, changes from Review and an Arch hold (2026-12-23) ──────

fn on_review() -> (InstallerWindow, cybexos_installer::ui::Shared, Rc<MinimalSoftwareWindow>, cybexos_installer::client::Recorder) {
    let (ui, app, surface, sent) = software_setup(serde_json::json!({"username": "ada", "fullName": "Ada Lovelace"}), true);
    let store = ui.global::<Store>();
    store.set_password("correct horse battery".into());
    store.set_confirm("correct horse battery".into());
    app.borrow_mut().apply_state(state_from(serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1",
        "phase": "review", "reviewId": "review-1", "reviewRequest": 0,
        "review": {"disk": "/dev/vda", "username": "ada", "encrypted": true}, "network": {"connected": true},
        "draft": {"screen": "software", "profiles": ["development"], "disk": "/dev/vda", "username": "ada", "fullName": "Ada Lovelace"},
        "disks": [{"path": "/dev/vda", "size": 85899345920u64, "available": true, "model": "QA", "filesystems": ["ntfs"]}],
        "software": {"profiles": ["development"], "online": true}})));
    draw(&surface);
    frames_over(&surface, 1000);
    sent.take();
    (ui, app, surface, sent)
}

fn hold(ui: &InstallerWindow, surface: &MinimalSoftwareWindow, (x, y): (f32, f32), ms: u64) {
    let position = slint::LogicalPosition::new(x + 60.0, y + 38.0);
    let button = slint::platform::PointerEventButton::Left;
    ui.window().dispatch_event(WindowEvent::PointerPressed { position, button });
    frames_over(surface, ms);
    ui.window().dispatch_event(WindowEvent::PointerReleased { position, button });
    frames_over(surface, 400);
}

#[test]
fn erasing_takes_a_full_second_of_holding() {
    let (ui, _app, surface, sent) = on_review();
    let red = node(&ui, AccessibleRole::Button, "Hold to erase and install").origin();
    hold(&ui, &surface, red, 1400);
    // The confirmation says which review it was given to.
    assert_eq!(sent.take(), [serde_json::json!({"action": "install", "review": "review-1"})]);
}

#[test]
fn short_presses_and_enter_erase_nothing() {
    let (ui, _app, surface, sent) = on_review();
    let store = ui.global::<Store>();
    assert_eq!(store.get_erase_heading().iter().collect::<Vec<_>>(), ["Erase this disk?"]);
    assert_eq!(store.get_plan_disk(), "86 GB · QA");
    assert_eq!(store.get_disk_contents(), "Found on this disk · Windows (NTFS)");
    let red = node(&ui, AccessibleRole::Button, "Hold to erase and install").origin();
    // A click, or letting go halfway, erases nothing.
    click(&ui, &surface, red.0 + 60.0, red.1 + 38.0);
    hold(&ui, &surface, red, 600);
    assert!(sent.take().is_empty(), "a short press started the installation");
    // Nor does Enter, wherever the keyboard is.
    for _ in 0..14 {
        key(&ui, &surface, Key::Return);
        key(&ui, &surface, Key::Tab);
    }
    assert!(sent.take().iter().all(|request| request["action"] != "install"));
}

#[test]
fn whoever_cannot_hold_a_button_presses_twice() {
    let (ui, _app, surface, sent) = on_review();
    press(&ui, &surface, "Confirm without holding");
    assert!(sent.take().is_empty());
    frames_over(&surface, 900); // too soon could be the same double click
    press(&ui, &surface, "Yes, erase the disk and install");
    assert_eq!(sent.take(), [serde_json::json!({"action": "install", "review": "review-1"})]);
}

#[test]
fn a_change_from_review_goes_straight_back_to_it() {
    let (ui, app, surface, sent) = on_review();
    let store = ui.global::<Store>();
    press(&ui, &surface, "Disk: 86 GB · QA. Change");
    assert_eq!(store.get_screen(), "disk");
    assert_eq!(sent.take(), [serde_json::json!({"action": "back"}), serde_json::json!({"action": "draft", "values": {"screen": "disk"}})]);
    app.borrow_mut().apply_state(state_from(serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1",
        "phase": "setup", "network": {"connected": true},
        "draft": {"screen": "disk", "profiles": ["development"], "disk": "/dev/vda", "username": "ada", "fullName": "Ada Lovelace"},
        "disks": [{"path": "/dev/vda", "size": 85899345920u64, "available": true, "model": "QA", "filesystems": ["ntfs"]}],
        "software": {"profiles": ["development"], "online": true}})));
    draw(&surface);
    press(&ui, &surface, "Back to Review");
    let requests = sent.take();
    assert_eq!((requests.len(), &requests[0]["action"]), (1, &serde_json::json!("review")), "{requests:?}");
}

#[test]
fn arch_on_hold_cannot_be_chosen_and_says_so() {
    let (ui, app, surface, sent) = software_setup(serde_json::json!({"screen": "system"}), true);
    let state = |arch: &str| state_from(serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "setup",
        "network": {"connected": true}, "draft": {"screen": "system"}, "arch": {"state": arch, "reason": "test"}}));
    app.borrow_mut().apply_state(state("hold"));
    draw(&surface);
    sent.take();
    let bases = nodes(&ui, AccessibleRole::RadioButton);
    assert!(bases[1].said(Said::Description).contains("On hold today"));
    assert_eq!(bases[1].said(Said::Enabled), "false");
    click(&ui, &surface, 900., 400.);
    key(&ui, &surface, Key::RightArrow);
    assert!(sent.take().iter().all(|r| r["values"]["base"] != "arch"));
    app.borrow_mut().apply_state(state("ok"));
    draw(&surface);
    click(&ui, &surface, 900., 400.);
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"base": "arch"}})]);
}

#[test]
fn caps_lock_is_said_beside_the_password() {
    let (ui, _app, surface, _sent) = software_setup(serde_json::json!({"screen": "account", "username": "ada"}), true);
    let store = ui.global::<Store>();
    draw(&surface);
    key(&ui, &surface, "a");
    assert!(!store.get_caps_lock());
    key(&ui, &surface, Key::CapsLock);
    assert!(store.get_caps_lock());
    // A capital without Shift says the same, whatever key was missed.
    key(&ui, &surface, "a");
    assert!(!store.get_caps_lock());
    key(&ui, &surface, "Q");
    assert!(store.get_caps_lock());
    // Typing with Shift is not Caps Lock.
    ui.window().dispatch_event(WindowEvent::KeyPressed { text: Key::Shift.into() });
    key(&ui, &surface, "Q");
    ui.window().dispatch_event(WindowEvent::KeyReleased { text: Key::Shift.into() });
    assert!(!store.get_caps_lock());
    key(&ui, &surface, "1");
    assert!(!store.get_caps_lock());
}

// ── what an independent review of the red button found (2026-12-23) ────────

fn advance(ms: u64) { CLOCK.with(|c| c.set(c.get() + Duration::from_millis(ms))); }
fn paint(surface: &MinimalSoftwareWindow) -> bool {
    let mut pixels = vec![slint::Rgb8Pixel::default(); 1280 * 800];
    surface.draw_if_needed(|r| { r.render(&mut pixels, 1280); })
}
/// Slint allows one platform a thread: run `f` on a thread of its own.
fn alone<T: Send + 'static>(f: impl FnOnce() -> T + Send + 'static) -> T { std::thread::spawn(f).join().unwrap() }
/// One pass of the KMS loop: clock, timers, change handlers, drawing.
fn pass(surface: &MinimalSoftwareWindow) { slint::platform::update_timers_and_animations(); paint(surface); }
/// The KMS loop left alone for `ms`: it wakes for timers, and every 16 ms while something animates.
fn idle(ui: &InstallerWindow, surface: &MinimalSoftwareWindow, ms: u64) {
    let mut left = ms;
    loop {
        pass(surface);
        let mut step = slint::platform::duration_until_next_timer_update().map_or(u64::MAX, |d| d.as_millis() as u64);
        if ui.window().has_active_animations() { step = step.min(16); }
        if step == 0 { step = 1; }
        if step >= left { advance(left); return; }   // input arrives now, before another pass
        advance(step);
        left -= step;
    }
}
fn down(ui: &InstallerWindow, t: impl Into<slint::SharedString>) { ui.window().dispatch_event(WindowEvent::KeyPressed { text: t.into() }); }
fn up(ui: &InstallerWindow, t: impl Into<slint::SharedString>) { ui.window().dispatch_event(WindowEvent::KeyReleased { text: t.into() }); }
fn installs(sent: &cybexos_installer::client::Recorder) -> usize { sent.take().iter().filter(|r| r["action"] == "install").count() }
fn focused_label(ui: &InstallerWindow) -> String {
    let w = i_slint_core::window::WindowInner::from_pub(ui.window());
    let item = w.focus_item.borrow().upgrade();
    let Some(mut item) = item else { return "<none>".into() };
    loop {
        if let Some(l) = item.accessible_string_property(Said::Label) { if !l.is_empty() { return l.to_string(); } }
        match item.parent_item(i_slint_core::item_tree::ParentItemTraversalMode::StopAtPopups) { Some(p) => item = p, None => return "<page>".into() }
    }
}
fn focus_red(ui: &InstallerWindow, surface: &MinimalSoftwareWindow) {
    for _ in 0..40 { if focused_label(ui) == "Hold to erase and install" { return; } key(ui, surface, Key::Tab); }
    panic!("never reached the red button; at {}", focused_label(ui));
}
fn review_state(extra: serde_json::Value) -> State {
    let mut v = serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1",
        "phase": "review", "reviewId": "review-1", "reviewRequest": 0,
        "review": {"disk": "/dev/vda", "username": "ada", "encrypted": true}, "network": {"connected": true},
        "draft": {"screen": "software", "profiles": ["development"], "disk": "/dev/vda", "username": "ada", "fullName": "Ada Lovelace"},
        "disks": [{"path": "/dev/vda", "size": 85899345920u64, "available": true, "model": "QA", "filesystems": ["ntfs"]}],
        "software": {"profiles": ["development"], "online": true}});
    for (k, x) in extra.as_object().unwrap() { v[k] = x.clone(); }
    state_from(v)
}
/// Whether a press of `held` milliseconds erases, `idle_ms` after the loop last woke up.
fn try_hold(space: bool, idle_ms: u64, held: u64) -> bool {
    alone(move || {
        let (ui, _app, surface, sent) = on_review();
        if space { focus_red(&ui, &surface); }
        sent.take();
        let (x, y) = node(&ui, AccessibleRole::Button, "Hold to erase and install").origin();
        let position = slint::LogicalPosition::new(x + 60.0, y + 38.0);
        let button = slint::platform::PointerEventButton::Left;
        loop { pass(&surface); let d = slint::platform::duration_until_next_timer_update().unwrap().as_millis() as u64; if d >= 995 { break; } advance(d.min(5).max(1)); }
        idle(&ui, &surface, idle_ms);
        if space { down(&ui, " "); } else { ui.window().dispatch_event(WindowEvent::PointerPressed { position, button }); }
        idle(&ui, &surface, held);
        if space { up(&ui, " "); } else { ui.window().dispatch_event(WindowEvent::PointerReleased { position, button }); }
        idle(&ui, &surface, 600);
        installs(&sent) > 0
    })
}


#[test]
fn a_hold_is_timed_by_the_clock_whenever_it_starts() {
    // Slint's animation clock can be a second old when a key arrives.
    for space in [true, false] {
        for idle_ms in [20u64, 600, 990] {
            assert!(!try_hold(space, idle_ms, 900), "a short press erased (space: {space}, after {idle_ms} ms)");
            assert!(try_hold(space, idle_ms, 1240), "a full hold did nothing (space: {space}, after {idle_ms} ms)");
        }
    }
}

#[test]
fn nothing_erases_once_the_button_is_let_go_covered_or_disabled() {
    let (ui, app, surface, sent) = on_review();
    let store = ui.global::<Store>();
    // Disabled while Space is down, the focus elsewhere, then enabled again.
    focus_red(&ui, &surface);
    down(&ui, " ");
    frames_over(&surface, 300);
    app.borrow_mut().apply_state(review_state(serde_json::json!({"network": {"connected": false}})));
    assert!(!store.get_erase_held());
    press(&ui, &surface, "Network: Offline");
    up(&ui, " ");
    app.borrow_mut().apply_state(review_state(serde_json::json!({})));
    key(&ui, &surface, Key::Escape);
    assert_eq!(store.get_sheet(), "");
    frames_over(&surface, 2500);
    assert_eq!(installs(&sent), 0, "a key nobody holds erased the disk");
    // Space let go with AltGr down comes as a no-break space.
    focus_red(&ui, &surface);
    down(&ui, " ");
    frames_over(&surface, 120);
    up(&ui, "\u{202f}");
    frames_over(&surface, 2500);
    assert_eq!(installs(&sent), 0);
    // A held key that repeats doesn't start a new hold after a refusal.
    down(&ui, " ");
    frames_over(&surface, 1300);
    assert_eq!(installs(&sent), 1);
    for _ in 0..60 {
        ui.window().dispatch_event(WindowEvent::KeyPressRepeated { text: " ".into() });
        frames_over(&surface, 40);
    }
    assert_eq!(installs(&sent), 0);
    up(&ui, " ");
    // The service refused; the next full hold works.
    app.borrow_mut().apply_state(review_state(serde_json::json!({"error": "Checking failed"})));
    let red = node(&ui, AccessibleRole::Button, "Hold to erase and install").origin();
    hold(&ui, &surface, red, 1400);
    assert_eq!(installs(&sent), 1, "the button went dead after a refusal");
    // Sliding off the button is a way out.
    let button = slint::platform::PointerEventButton::Left;
    ui.window().dispatch_event(WindowEvent::PointerPressed { position: slint::LogicalPosition::new(red.0 + 60.0, red.1 + 38.0), button });
    frames_over(&surface, 400);
    ui.window().dispatch_event(WindowEvent::PointerMoved { position: slint::LogicalPosition::new(red.0 + 60.0, red.1 - 60.0) });
    frames_over(&surface, 2000);
    ui.window().dispatch_event(WindowEvent::PointerReleased { position: slint::LogicalPosition::new(red.0 + 60.0, red.1 - 60.0), button });
    assert_eq!(installs(&sent), 0);
    // Losing the service ends a hold too.
    focus_red(&ui, &surface);
    down(&ui, " ");
    frames_over(&surface, 300);
    App::handle(&app, cybexos_installer::client::Event::Disconnected);
    frames_over(&surface, 2000);
    assert_eq!(installs(&sent), 0);
}

#[test]
fn a_double_click_on_the_other_way_erases_nothing() {
    let (ui, _app, surface, sent) = on_review();
    let (x, y) = node(&ui, AccessibleRole::Button, "Confirm without holding").origin();
    for _ in 0..3 {
        click(&ui, &surface, x + 0.5, y + 8.0);
    }
    assert_eq!(installs(&sent), 0);
}

#[test]
fn leaving_review_is_not_undone_by_a_snapshot_from_before() {
    let (ui, app, surface, sent) = on_review();
    let store = ui.global::<Store>();
    store.invoke_change("system".into());
    app.borrow_mut().apply_state(review_state(serde_json::json!({"network": {"connected": true, "busy": true}})));
    assert_eq!((store.get_screen().as_str(), store.get_editing()), ("system", true));
    let step = |extra: serde_json::Value| {
        let mut patch = serde_json::json!({"phase": "setup", "draft": {"screen": "system", "username": "ada", "fullName": "Ada Lovelace", "disk": "/dev/vda"}});
        for (key, value) in extra.as_object().unwrap() { patch[key] = value.clone(); }
        review_state(patch)
    };
    app.borrow_mut().apply_state(step(serde_json::json!({})));
    draw(&surface);
    assert!(store.get_editing());
    sent.take();
    // Offline the plan can't be checked again: the button says why.
    app.borrow_mut().apply_state(step(serde_json::json!({"network": {"connected": false}})));
    draw(&surface);
    assert_eq!(node(&ui, AccessibleRole::Button, "Back to Review").said(Said::Enabled), "false");
    // Back on the first step goes back to Review instead of nowhere.
    app.borrow_mut().apply_state(step(serde_json::json!({"phase": "setup"})));
    draw(&surface);
    // The same refusal twice is still an answer, and Base shows it.
    for _ in 0..2 {
        key(&ui, &surface, Key::Escape);
        let requests = sent.take();
        assert_eq!((requests.len(), &requests[0]["action"]), (1, &serde_json::json!("review")));
        assert!(store.get_review_busy());
        // A snapshot from before the request is no answer.
        app.borrow_mut().apply_state(step(serde_json::json!({"network": {"connected": true, "busy": true}})));
        assert!(store.get_review_busy());
        app.borrow_mut().apply_state(step(serde_json::json!({"error": "Arch Linux updates are on hold.", "reviewRequest": requests[0]["reviewRequest"]})));
        assert!(!store.get_review_busy());
        draw(&surface);
    }
    assert_eq!(store.get_base_error(), "Arch Linux updates are on hold.");
}

#[test]
fn a_computer_name_is_sent_once_it_is_one() {
    let (ui, app, surface, sent) = on_review();
    let store = ui.global::<Store>();
    store.invoke_change("hostname".into());
    draw(&surface);
    for name in ["n", "nixos"] {
        store.invoke_hostname_edited(name.into(), "".into());
    }
    store.invoke_hostname_done();
    assert_eq!(store.get_sheet(), "hostname", "nixos is not a name to use");
    assert!(sent.take().is_empty(), "every letter was sent and reviewed");
    store.invoke_hostname_edited("nixos-pc".into(), "".into());
    store.invoke_hostname_done();
    assert_eq!(store.get_sheet(), "");
    let requests = sent.take();
    assert_eq!((requests.len(), &requests[0]["values"]), (1, &serde_json::json!({"hostname": "nixos-pc", "hostEdited": true})));
    // A name that would stop the build after the disk is erased.
    app.borrow_mut().apply_state(review_state(serde_json::json!({"reviewRequest": requests[0]["reviewRequest"]})));
    store.invoke_change("hostname".into());
    store.invoke_hostname_edited("ada-".into(), "".into());
    assert!(store.get_hostname_help().contains("hyphen"));
    store.invoke_hostname_done();
    assert_eq!(store.get_sheet(), "hostname");
    store.invoke_close_sheet();
    // Closed without Done, the name stays what the service has.
    store.invoke_change("hostname".into());
    store.invoke_hostname_edited("half-a-na".into(), "".into());
    store.invoke_close_sheet();
    assert_eq!(store.get_hostname(), "ada-cybexos");
    assert!(sent.take().is_empty());
}

#[test]
fn keys_work_again_after_a_sheet_and_a_chosen_base_can_go_on_hold() {
    let (ui, app, surface, sent) = software_setup(serde_json::json!({"screen": "system"}), true);
    let store = ui.global::<Store>();
    let state = |arch: &str| state_from(serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "setup",
        "network": {"connected": true}, "draft": {"screen": "system", "base": "arch"}, "arch": {"state": arch, "reason": "test"}}));
    app.borrow_mut().apply_state(state("hold"));
    draw(&surface);
    sent.take();
    assert_eq!(node(&ui, AccessibleRole::Button, "Continue").said(Said::Enabled), "false");
    key(&ui, &surface, Key::Return);
    assert!(sent.take().is_empty(), "went on with a base that is on hold");
    app.borrow_mut().apply_state(state("ok"));
    store.invoke_open_sheet("wifi".into());
    draw(&surface);
    key(&ui, &surface, Key::Escape);
    draw(&surface);
    sent.take();
    key(&ui, &surface, Key::Return);
    assert_eq!(store.get_screen(), "disk", "Enter did nothing after a sheet");
}

#[test]
fn the_start_waits_for_the_first_word_about_the_network_and_a_second_try_says_so() {
    let (ui, app, surface, sent) = software_setup(serde_json::json!({}), true);
    let store = ui.global::<Store>();
    app.borrow_mut().apply_state(state_from(serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "loading",
        "network": {"busy": true}, "firmware": {"uefi": true}, "draft": {}})));
    assert!(!store.get_needs_network(), "nobody knows yet whether there is a network");
    let failed = serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "error", "diskTouched": true,
        "network": {"connected": true}, "failure": {"code": "download", "retry": true}, "error": "curl", "draft": {}});
    app.borrow_mut().apply_state(state_from(failed));
    draw(&surface);
    sent.take();
    press(&ui, &surface, "Try again");
    assert_eq!(sent.take(), [serde_json::json!({"action": "try-again"})]);
    app.borrow_mut().apply_state(state_from(serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "loading",
        "network": {"connected": true}, "draft": {}})));
    draw(&surface);
    assert_eq!(store.get_screen(), "failed");
    assert_eq!(node(&ui, AccessibleRole::Button, "Checking again…").said(Said::Enabled), "false");
}

// ── one plan, one confirmation, and an honest end (2026-12-24) ──────────────

/// Setup on `screen` with everything filled in, and whatever `extra` changes.
fn setup_state(screen: &str, extra: serde_json::Value) -> State {
    let mut patch = serde_json::json!({"phase": "setup", "review": null,
        "draft": {"screen": screen, "profiles": ["development"], "disk": "/dev/vda", "username": "ada", "fullName": "Ada Lovelace"}});
    for (key, value) in extra.as_object().unwrap() { patch[key] = value.clone(); }
    review_state(patch)
}

#[test]
fn everything_is_locked_while_the_plan_is_checked_and_back_unlocks_it() {
    let (ui, app, surface, sent) = on_review();
    let store = ui.global::<Store>();
    app.borrow_mut().apply_state(setup_state("software", serde_json::json!({})));
    draw(&surface);
    sent.take();
    key(&ui, &surface, Key::Return);
    let requests = sent.take();
    assert_eq!(requests[0]["action"], "review");
    let id = requests[0]["reviewRequest"].clone();
    // Straight away, on a snapshot from before the request, and once it is on its way.
    for snapshot in [None, Some(serde_json::json!({})), Some(serde_json::json!({"reviewPending": true, "reviewRequest": id}))] {
        if let Some(snapshot) = snapshot { app.borrow_mut().apply_state(setup_state("software", snapshot)); }
        draw(&surface);
        assert!(store.get_review_busy());
        for sheet in ["keyboard", "language", "timezone", "hostname", "disks", "apps", "gpu", "summary"] {
            store.invoke_open_sheet(sheet.into());
            assert_eq!(store.get_sheet(), "", "{sheet} opened over a plan that is being checked");
        }
        store.invoke_choose_layout("de".into());
        store.invoke_choose_language("de_DE.UTF-8".into());
        store.invoke_choose_base("arch".into());
        store.invoke_toggle_encrypted();
        store.invoke_toggle_profile("office".into());
        store.invoke_toggle_feature("docker".into());
        store.invoke_full_name_edited("Eve".into());
        store.invoke_username_edited("eve".into(), "".into());
        store.invoke_rescan();
        store.invoke_continue_software();
        store.invoke_change("disk".into());
        store.invoke_install();
        key(&ui, &surface, Key::Return);
        assert!(sent.take().is_empty(), "a choice changed under the check");
        assert_eq!((store.get_screen().as_str(), store.get_password().as_str()), ("software", "correct horse battery"));
    }
    // Back stops the check and stays: the choices are open again.
    key(&ui, &surface, Key::Escape);
    assert_eq!(sent.take(), [serde_json::json!({"action": "back"}), serde_json::json!({"action": "draft", "values": {"screen": "software"}})]);
    assert!(!store.get_review_busy());
    // What was still on its way brings nothing back, however late it comes.
    app.borrow_mut().apply_state(setup_state("software", serde_json::json!({"reviewPending": true, "reviewRequest": id})));
    app.borrow_mut().apply_state(review_state(serde_json::json!({"reviewRequest": id})));
    assert_eq!((store.get_screen().as_str(), store.get_review_busy()), ("software", false));
    app.borrow_mut().apply_state(setup_state("software", serde_json::json!({"reviewRequest": id})));
    store.invoke_toggle_profile("office".into());
    assert_eq!(sent.take().len(), 1);
}

#[test]
fn only_the_reviewed_plan_can_be_erased() {
    let (ui, app, surface, sent) = on_review();
    let store = ui.global::<Store>();
    let red = node(&ui, AccessibleRole::Button, "Hold to erase and install").origin();
    for review in [serde_json::Value::Null, serde_json::json!({"disk": "/dev/vdb", "username": "ada", "encrypted": true}),
                   serde_json::json!({"disk": "/dev/vda", "username": "ada", "encrypted": false}),
                   serde_json::json!({"disk": "/dev/vda", "username": "eve", "encrypted": true}),
                   serde_json::json!({"disk": "/dev/vda", "username": "ada", "encrypted": true, "base": "arch"})] {
        app.borrow_mut().apply_state(review_state(serde_json::json!({"review": review})));
        draw(&surface);
        hold(&ui, &surface, red, 1400);
        store.invoke_install();
        assert_eq!(installs(&sent), 0, "erased with another plan than the one shown: {review}");
    }
    // A disk that is gone, being read again or being checked again can't be erased either.
    for extra in [serde_json::json!({"disks": []}), serde_json::json!({"scanning": true}), serde_json::json!({"reviewPending": true}),
                  serde_json::json!({"restartRequired": true})] {
        app.borrow_mut().apply_state(review_state(extra.clone()));
        draw(&surface);
        hold(&ui, &surface, red, 1400);
        store.invoke_install();
        assert_eq!(installs(&sent), 0, "{extra}");
    }
    app.borrow_mut().apply_state(review_state(serde_json::json!({})));
    draw(&surface);
    hold(&ui, &surface, red, 1400);
    assert_eq!(installs(&sent), 1);
}

#[test]
fn a_confirmation_never_reaches_another_review() {
    let (ui, app, surface, sent) = on_review();
    let store = ui.global::<Store>();
    // The plan was reviewed again while the button was held. It looks the same, and may be another disk's.
    let red = node(&ui, AccessibleRole::Button, "Hold to erase and install").origin();
    let (position, button) = (slint::LogicalPosition::new(red.0 + 60.0, red.1 + 38.0), slint::platform::PointerEventButton::Left);
    ui.window().dispatch_event(WindowEvent::PointerPressed { position, button });
    frames_over(&surface, 700);
    assert!(store.get_erase_held());
    app.borrow_mut().apply_state(review_state(serde_json::json!({"reviewId": "review-2"})));
    assert!(!store.get_erase_held(), "the hold went on over another review");
    frames_over(&surface, 2500);
    ui.window().dispatch_event(WindowEvent::PointerReleased { position, button });
    assert_eq!(installs(&sent), 0);
    // So does the first of two presses.
    press(&ui, &surface, "Confirm without holding");
    frames_over(&surface, 900);
    app.borrow_mut().apply_state(review_state(serde_json::json!({"reviewId": "review-3"})));
    store.invoke_install();
    draw(&surface);
    assert_eq!(installs(&sent), 0);
    assert!(nodes(&ui, AccessibleRole::Button).iter().all(|n| n.label() != "Yes, erase the disk and install"));
    // Without an identifier there is no finished review to confirm.
    app.borrow_mut().apply_state(review_state(serde_json::json!({"reviewId": ""})));
    draw(&surface);
    hold(&ui, &surface, red, 1400);
    assert_eq!(installs(&sent), 0);
    app.borrow_mut().apply_state(review_state(serde_json::json!({"reviewId": "review-4"})));
    draw(&surface);
    hold(&ui, &surface, red, 1400);
    assert_eq!(sent.take(), [serde_json::json!({"action": "install", "review": "review-4"})]);
}

#[test]
fn a_review_that_cannot_be_confirmed_says_what_to_do() {
    let (ui, app, surface, _sent) = on_review();
    let store = ui.global::<Store>();
    let shown = |extra: serde_json::Value| {
        app.borrow_mut().apply_state(review_state(extra));
        draw(&surface);
        (["Hold to erase and install", "Confirm without holding"].map(|label| node(&ui, AccessibleRole::Button, label).said(Said::Enabled)),
         store.get_review_error().to_string())
    };
    let enabled = |on: bool| [on.to_string(), on.to_string()];
    // A service that names no review would refuse every confirmation, without a word.
    assert_eq!(shown(serde_json::json!({"reviewId": ""})), (enabled(false), "Restart from the installation medium.".to_string()));
    assert_eq!(shown(serde_json::json!({"reviewId": "", "reviewPending": true})), (enabled(false), String::new()), "it is still being checked");
    assert_eq!(shown(serde_json::json!({"reviewId": "review-2"})), (enabled(true), String::new()));
}

#[test]
fn switching_the_way_to_confirm_ends_a_hold() {
    let (ui, _app, surface, sent) = on_review();
    let store = ui.global::<Store>();
    let red = node(&ui, AccessibleRole::Button, "Hold to erase and install").origin();
    for _ in 0..40 {
        if focused_label(&ui) == "Confirm without holding" { break; }
        key(&ui, &surface, Key::Tab);
    }
    assert_eq!(focused_label(&ui), "Confirm without holding");
    // The mouse holds the red button while Enter, on the link beside it, takes the button away.
    let (position, button) = (slint::LogicalPosition::new(red.0 + 60.0, red.1 + 38.0), slint::platform::PointerEventButton::Left);
    ui.window().dispatch_event(WindowEvent::PointerPressed { position, button });
    frames_over(&surface, 300);
    assert!(store.get_erase_held());
    down(&ui, Key::Return);
    assert!(!store.get_erase_held(), "the hold went on without its button");
    up(&ui, Key::Return);
    frames_over(&surface, 2500);
    ui.window().dispatch_event(WindowEvent::PointerReleased { position, button });
    frames_over(&surface, 900);
    assert_eq!(installs(&sent), 0, "erased by a button that was no longer there");
    // Neither does the hold work while the other way is open, whatever asks for it.
    store.invoke_erase_press();
    frames_over(&surface, 2500);
    store.invoke_erase_release();
    assert_eq!(installs(&sent), 0);
    press(&ui, &surface, "Yes, erase the disk and install");
    assert_eq!(installs(&sent), 1);
    // Back to holding: two presses are over, and a full hold counts again.
    press(&ui, &surface, "Hold the button instead");
    store.invoke_install();
    assert_eq!(installs(&sent), 0);
    hold(&ui, &surface, red, 1400);
    assert_eq!(installs(&sent), 1);
}

#[test]
fn a_disk_lost_while_changing_a_step_leads_to_the_disk_step() {
    for button in [false, true] {
        alone(move || {
            let (ui, app, surface, sent) = on_review();
            let store = ui.global::<Store>();
            store.invoke_change("system".into());
            let lost = |screen: &str, disk: &str| setup_state(screen, serde_json::json!({
                "draft": {"screen": screen, "profiles": ["development"], "disk": disk, "username": "ada", "fullName": "Ada Lovelace"}}));
            app.borrow_mut().apply_state(lost("system", ""));
            draw(&surface);
            sent.take();
            // Back and Continue would both ask for a review that can't be.
            if button { press(&ui, &surface, "Back to Review"); } else { key(&ui, &surface, Key::Escape); }
            assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"screen": "disk"}})]);
            assert_eq!((store.get_screen().as_str(), store.get_editing()), ("disk", true));
            // With another disk chosen, Continue is back at the review.
            app.borrow_mut().apply_state(lost("disk", "/dev/vda"));
            draw(&surface);
            press(&ui, &surface, "Back to Review");
            assert_eq!(sent.take()[0]["action"], "review");
        });
    }
}

#[test]
fn keeping_the_wifi_is_fixed_once_the_installation_has_the_plan() {
    let (ui, app, surface, sent) = on_review();
    let store = ui.global::<Store>();
    const SWITCH: &str = "Keep this network after installing";
    app.borrow_mut().apply_state(setup_state("software", serde_json::json!({})));
    store.invoke_open_sheet("wifi".into());
    draw(&surface);
    assert_eq!(node(&ui, AccessibleRole::Switch, SWITCH).said(Said::Enabled), "true");
    store.invoke_toggle_keep_network();
    assert_eq!(sent.take().last().unwrap()["values"], serde_json::json!({"keepNetwork": false}));
    for phase in ["installing", "complete", "error"] {
        app.borrow_mut().apply_state(review_state(serde_json::json!({"phase": phase, "review": null, "reviewId": "", "diskTouched": true})));
        store.invoke_open_sheet("wifi".into());
        draw(&surface);
        let kept = store.get_keep_network();
        assert!(nodes(&ui, AccessibleRole::Switch).iter().all(|n| n.label() != SWITCH), "{phase}");
        store.invoke_toggle_keep_network();
        assert_eq!(store.get_keep_network(), kept, "{phase}: the switch says what the installation doesn't do");
        assert!(sent.take().iter().all(|request| request["action"] != "draft"), "{phase}");
    }
}

#[test]
fn a_password_the_service_dropped_is_gone_here_too() {
    let (ui, app, _surface, _sent) = on_review();
    let store = ui.global::<Store>();
    let typed = |text: &str| { store.set_password(text.into()); store.set_confirm(text.into()); };
    // The installation got it, or nobody knows.
    for phase in ["installing", "error", "complete"] {
        typed("correct horse battery");
        app.borrow_mut().apply_state(review_state(serde_json::json!({"phase": phase, "review": null, "reviewId": ""})));
        assert!(store.get_password().is_empty() && store.get_confirm().is_empty(), "{phase} kept the password");
    }
    // The service asks for it again, once.
    app.borrow_mut().apply_state(setup_state("account", serde_json::json!({})));
    typed("correct horse battery");
    let again = |extra: serde_json::Value| setup_state("account", {
        let mut state = serde_json::json!({"passwordReset": 1, "error": "Type your password again to continue."});
        for (key, value) in extra.as_object().unwrap() { state[key] = value.clone(); }
        state
    });
    app.borrow_mut().apply_state(again(serde_json::json!({})));
    assert!(store.get_password().is_empty() && store.get_confirm().is_empty() && !store.get_can_review());
    typed("another battery");
    app.borrow_mut().apply_state(again(serde_json::json!({"onBattery": true})));
    assert_eq!(store.get_password(), "another battery");
}

#[test]
fn a_service_that_never_repeats_the_request_number_is_no_dead_end() {
    let (_ui, app, _surface, sent) = on_review();
    let store = _ui.global::<Store>();
    app.borrow_mut().apply_state(setup_state("software", serde_json::json!({})));
    store.invoke_continue_software();
    assert_eq!(sent.take().last().unwrap()["action"], "review");
    assert!(store.get_review_busy());
    app.borrow_mut().apply_state(setup_state("software", serde_json::json!({"reviewRequest": null, "error": "No."})));
    assert!(!store.get_review_busy(), "the check never ends");
}

#[test]
fn a_dropped_connection_promises_nothing_about_the_disk() {
    let (ui, app, surface) = setup();
    app.borrow_mut().apply_state(State { phase: "installing".into(), stage: 4, disk_touched: Some(true),
        message: "Connection interrupted. Reconnect Ethernet or Wi-Fi; installation will resume automatically.".into(), ..State::default() });
    draw(&surface);
    let said: Vec<String> = nodes(&ui, AccessibleRole::Text).iter().map(Node::label).collect();
    assert!(said.iter().any(|text| text.starts_with("The internet dropped.")), "{said:?}");
    assert!(said.iter().all(|text| !text.contains("Nothing is lost") && !text.contains("erased")), "{said:?}");
}

#[test]
fn a_changed_disk_is_looked_for_and_chosen_again() {
    let (ui, app, surface, sent) = on_review();
    let store = ui.global::<Store>();
    store.invoke_open_sheet("summary".into());
    let changed = setup_state("disk", serde_json::json!({"diskChanged": true, "disks": [], "error": "The disk you chose changed.",
        "draft": {"screen": "disk", "disk": "", "username": "ada"}}));
    app.borrow_mut().apply_state(changed);
    draw(&surface);
    assert_eq!((store.get_screen().as_str(), store.get_sheet().as_str(), store.get_disk_chosen()), ("disk", "", false));
    assert!(nodes(&ui, AccessibleRole::Button).iter().all(|n| n.label() != "Continue"), "nothing to continue with");
    store.invoke_finish_step("account".into());
    assert_eq!(store.get_screen(), "disk");
    sent.take();
    press(&ui, &surface, "Search again");
    store.invoke_rescan();
    assert_eq!(sent.take(), [serde_json::json!({"action": "rescan"})], "one search at a time");
    assert!(store.get_scanning());
    // The arrows choose from a list, and never swap a disk that is chosen.
    app.borrow_mut().apply_state(setup_state("disk", serde_json::json!({})));
    draw(&surface);
    key(&ui, &surface, Key::DownArrow);
    assert!(sent.take().is_empty());
}

#[test]
fn a_lost_service_takes_the_passwords_with_it() {
    let (ui, app, _surface, _sent) = on_review();
    let store = ui.global::<Store>();
    store.set_wifi_secret("private".into());
    App::handle(&app, cybexos_installer::client::Event::Disconnected);
    assert!(store.get_password().is_empty() && store.get_confirm().is_empty() && store.get_wifi_secret().is_empty());
}

#[test]
fn passwords_are_checked_as_the_new_system_will_use_them() {
    let (ui, _app, _surface, _sent) = software_setup(serde_json::json!({"screen": "account", "username": "ada"}), true);
    let store = ui.global::<Store>();
    let enter = |first: &str, second: &str| {
        store.set_password(first.into());
        store.set_confirm(second.into());
        store.invoke_passwords_edited();
        (store.get_can_review(), store.get_confirm_help().to_string(), store.get_confirm_tone())
    };
    assert_eq!(enter("short", ""), (false, "At least 8 characters.".into(), 0));
    assert_eq!(enter("correct horse", "correct"), (false, "Finish repeating your password.".into(), 0));
    assert_eq!(enter("correct horse", "correct house"), (false, "The two passwords differ.".into(), 2));
    assert_eq!(enter("correct horse", "correct horse"), (true, String::new(), 1));
    let longest = "é".repeat(128);
    assert!(enter(&longest, &longest).0);
    let too_long = format!("{longest}x");
    assert!(enter(&too_long, &too_long).1.starts_with("Use a shorter password"));
    assert!(!enter(&too_long, &too_long).0 && !enter("line\nbreak", "line\nbreak").0);
}

#[test]
fn how_it_ended_is_said_only_as_far_as_it_is_known() {
    let (ui, app, surface, sent) = on_review();
    let store = ui.global::<Store>();
    let buttons = |app: &cybexos_installer::ui::Shared, extra: serde_json::Value| {
        let mut patch = serde_json::json!({"phase": "error", "review": null, "firmware": {"uefi": true}, "error": "It stopped."});
        for (key, value) in extra.as_object().unwrap() { patch[key] = value.clone(); }
        app.borrow_mut().apply_state(review_state(patch));
        draw(&surface);
        nodes(&ui, AccessibleRole::Button).iter().map(Node::label).collect::<Vec<_>>()
    };
    // Untouched, as the service is certain of it.
    buttons(&app, serde_json::json!({"diskTouched": false}));
    assert_eq!(store.get_screen(), "stopped");
    assert!(store.get_disk_untouched());
    assert_eq!((store.get_stop_title().as_str(), store.get_stop_steps().row_count()), ("Setup stopped.", 3));
    // Touched and released: from here a person can start over.
    let shown = buttons(&app, serde_json::json!({"diskTouched": true, "failure": {"code": "build", "retry": false, "stage": 4, "elapsed": 95}}));
    assert_eq!(store.get_screen(), "failed");
    assert!(["Start over", "Restart", "Power off", "Show details"].iter().all(|label| shown.iter().any(|b| b == label)), "{shown:?}");
    assert!(store.get_fail_next().starts_with("Files may be lost"));
    assert!(store.get_report().contains("Error code build"));
    // Still in use, or nobody knows: only a restart helps.
    let shown = buttons(&app, serde_json::json!({"diskTouched": true, "restartRequired": true, "failure": {"code": "interrupted", "retry": true}}));
    assert_eq!(store.get_screen(), "failed");
    assert!(shown.iter().all(|b| b != "Start over" && b != "Try again"), "{shown:?}");
    assert!(store.get_fail_next().contains("Restart from the installation medium"));
    sent.take();
    store.invoke_start_over();
    store.invoke_try_again();
    store.invoke_change("disk".into());
    assert!(sent.take().is_empty());
    press(&ui, &surface, "Restart");
    assert_eq!(sent.take(), [serde_json::json!({"action": "power", "kind": "reboot"})]);
    // Another installer may be writing: wait, and leave the computer on.
    let shown = buttons(&app, serde_json::json!({"diskTouched": null, "failure": {"code": "other-installer", "retry": false}}));
    assert_eq!((store.get_screen().as_str(), store.get_stop_action().as_str(), store.get_stop_title().as_str()), ("stopped", "wait", "Please wait."));
    assert!(!store.get_disk_untouched());
    assert!(shown.iter().all(|b| b != "Restart" && b != "Power off" && b != "Try again"), "{shown:?}");
    store.invoke_open_sheet("tools".into());
    draw(&surface);
    assert!(nodes(&ui, AccessibleRole::ListItem).iter().chain(&nodes(&ui, AccessibleRole::Button)).all(|n| n.label() != "Power off"));
    store.invoke_power("poweroff".into());
    store.invoke_start_over();
    assert!(sent.take().is_empty());
}

#[test]
fn each_step_after_the_packages_has_a_name() {
    let (ui, app, surface, _sent) = on_review();
    let store = ui.global::<Store>();
    let show = |stage: i64, step: &str, touched: bool| {
        app.borrow_mut().apply_state(review_state(serde_json::json!({"phase": "installing", "review": null, "stage": stage, "step": step,
            "diskTouched": touched, "message": "Building and downloading packages"})));
        draw(&surface);
        [store.get_stage_step(), store.get_stage_title(), store.get_count_name()].map(|text| text.to_string())
    };
    assert_eq!(show(0, "", false), ["Nothing is erased yet", "Checking the disk and your choices", ""]);
    assert_eq!(show(0, "Downloading Arch Linux's signed bootstrap…", true), ["Getting ready", "Downloading Arch Linux's signed installer", ""]);
    assert_eq!(show(4, "", true), ["Step 4 of 6", "Building and installing your desktop", ""]);
    assert_eq!(show(4, "Setting up the boot loader…", true)[1], "Setting up the boot loader");
    assert_eq!(show(4, "Installing chatgpt from its vendor…", true), ["Step 4 of 6", "Installing apps from their makers", "ChatGPT"]);
    // A name the screen doesn't know never reaches it.
    assert_eq!(show(5, "sgdisk --zap-all /dev/vda", true)[1], "Setting up your account and keyboard");
}

#[test]
fn the_picker_and_the_country_names_follow_the_language() {
    use cybexos_installer::protocol::{parse, Message};
    let (ui, app, surface, sent) = software_setup(serde_json::json!({"screen": "account"}), true);
    let store = ui.global::<Store>();
    let statics = r#"{"type":"static","schema":"cybexos.installer-state.v1","layouts":[["us","English (US)","us"]],
        "languages":[["en_US.UTF-8","English"]],"zones":[["Europe/Amsterdam","NL",52.3,4.9,""]],"countries":{"NL":"Netherlands"}}"#;
    let Some(Message::Static(statics)) = parse(statics) else { panic!("static fixture") };
    app.borrow_mut().apply_static(*statics);
    let show = |timezone: &str, source: &str, locale: &str| {
        app.borrow_mut().apply_state(state_from(serde_json::json!({"type": "state", "schema": "cybexos.installer-state.v1", "phase": "setup",
            "network": {"connected": true}, "draft": {"screen": "account", "timezone": timezone, "tzSource": source, "locale": locale}})));
        draw(&surface);
        sent.take();
    };
    show("UTC", "default", "en_US.UTF-8");
    assert!(store.get_zone_default());
    // UTC is a choice too, once somebody makes it.
    store.invoke_open_sheet("timezone".into());
    store.invoke_tz_use();
    assert_eq!(sent.take(), [serde_json::json!({"action": "draft", "values": {"timezone": "UTC", "tzSource": "manual"}})]);
    show("UTC", "manual", "nl_NL.UTF-8");
    assert!(!store.get_zone_default());
    assert_eq!(store.get_layout_name(), "Engels (VS)");
    store.invoke_open_sheet("timezone".into());
    for (query, title) in [("nergens", ""), ("Nederland", "Amsterdam, Nederland")] {
        store.set_tz_query(query.into());
        store.invoke_tz_query_edited(query.into());
        if title.is_empty() {
            store.invoke_tz_key("enter".into());
            assert!(sent.take().is_empty() && store.get_sheet() == "timezone", "Enter chose a zone that isn't in the list");
        } else {
            assert_eq!(store.get_tz_pick_title(), title);
        }
    }
}

/// scripts/qualify-installations --interactive presses these places of the
/// 1280×800 canvas on a real ISO's screen. What moves here moves there too.
#[test]
fn the_install_test_on_a_real_iso_presses_the_right_places() {
    let (ui, app, surface, _sent) = on_review();
    let store = ui.global::<Store>();
    let covers = |role: AccessibleRole, label: &str, (x, y): (f32, f32)| {
        let control = node(&ui, role, label);
        let ((left, top), size) = (control.origin(), control.0.geometry().size);
        assert!((left..left + size.width).contains(&x) && (top..top + size.height).contains(&y),
                "{label} is at {left},{top} and {}×{} large, not under {x},{y}", size.width, size.height);
    };
    covers(AccessibleRole::Button, "Hold to erase and install", (226.0, 644.0));
    app.borrow_mut().apply_state(setup_state("software", serde_json::json!({})));
    draw(&surface);
    covers(AccessibleRole::Button, "Pick single apps", (1160.0, 592.0));
    covers(AccessibleRole::Button, "Review", (1140.0, 656.0));
    app.borrow_mut().apply_state(setup_state("disk", serde_json::json!({})));
    draw(&surface);
    assert!(store.get_encrypted());
    covers(AccessibleRole::Switch, "Lock it with my password", (88.0, 572.0));
}
