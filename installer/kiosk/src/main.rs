//! cybexos-installer: the installer screen on tty1.
//!
//! Runs unprivileged in a logind session on seat0 (see the NixOS unit), draws
//! with Slint's software renderer straight to KMS/DRM and reads input through
//! libinput. It holds no installation state: `cybexos-installerd` does.
//!
//! Exit codes: 0 asks systemd for a restart (a new keyboard layout), and 75
//! means no usable display, after the daemon was asked to start the text
//! installer on tty1 instead.
//!
//! Environment: CYBEXOS_INSTALLER_SOCKET, CYBEXOS_INSTALLER_ZOOM (number or
//! "auto"), CYBEXOS_INSTALLER_RESOLUTION (WIDTHxHEIGHT), XKB_DEFAULT_LAYOUT,
//! QS_REDUCED_MOTION and XDG_RUNTIME_DIR (src/motion.rs).

use std::cell::RefCell;
use std::rc::Rc;
use std::time::Duration;

use cybexos_installer::client::{Client, Event};
use cybexos_installer::art::{self, Director};
use cybexos_installer::ui::{App, Shared};
use cybexos_installer::{motion, zoom, InstallerWindow, Store};
use slint::ComponentHandle;

const NO_DISPLAY: i32 = 75;

thread_local! {
    static APP: RefCell<Option<Shared>> = const { RefCell::new(None) };
}

fn configure_display() -> u32 {
    if std::env::var_os("SLINT_BACKEND").is_none() {
        std::env::set_var("SLINT_BACKEND", "linuxkms-software");
    }
    // The boot menu's rotation entries (nix/modules/iso-boot.nix).
    match std::env::var("SLINT_KMS_ROTATION") {
        Ok(value) => value.parse().unwrap_or(0),
        Err(_) => {
            let cmdline = std::fs::read_to_string("/proc/cmdline").unwrap_or_default();
            let degrees = zoom::rotation(&cmdline).unwrap_or(0);
            if degrees != 0 {
                std::env::set_var("SLINT_KMS_ROTATION", degrees.to_string());
            }
            degrees
        }
    }
}

/// Fit the canvas to the output the window opened (already rotated). Slint's
/// KMS backend applies SLINT_SCALE_FACTOR when the window is first shown.
fn configure_zoom(window: &InstallerWindow, degrees: u32) {
    if std::env::var_os("SLINT_SCALE_FACTOR").is_some() {
        return;
    }
    let factor = match std::env::var("CYBEXOS_INSTALLER_ZOOM") {
        Ok(value) if value != "auto" => value.parse().unwrap_or(1.0),
        _ => {
            let size = window.window().size();
            let opened = Some((size.width, size.height)).filter(|&(w, h)| w > 0 && h > 0);
            zoom::zoom_for(zoom::rotated(zoom::resolution_override(), degrees).or(opened))
        }
    };
    std::env::set_var("SLINT_SCALE_FACTOR", format!("{factor}"));
    eprintln!("cybexos-installer: display zoom {factor}");
}

/// The pictures behind the screens, made on their own thread at the canvas's
/// size on this panel and handed to the window one at a time.
fn director(window: &InstallerWindow) -> Director {
    let scale = std::env::var("SLINT_SCALE_FACTOR").ok().and_then(|v| v.parse().ok()).unwrap_or(1.0_f32);
    let size = ((zoom::CANVAS.0 * scale).round() as usize, (zoom::CANVAS.1 * scale).round() as usize);
    let window = window.as_weak();
    Director::start(art::directory(), size, move |frame, taken| {
        let _ = window.upgrade_in_event_loop(move |window| {
            window.global::<Store>().set_art(slint::Image::from_rgb8(frame));
            taken.store(true, std::sync::atomic::Ordering::SeqCst);
        });
    })
}

fn request_text_installer() {
    use std::io::Write;
    if let Ok(mut stream) = std::os::unix::net::UnixStream::connect(cybexos_installer::client::socket_path()) {
        let _ = stream.write_all(b"{\"action\":\"text-installer\"}\n");
    }
}

/// Tell systemd (Type=notify) that the first frame is on the screen: the boot
/// splash stays until then (nix/modules/installer.nix).
fn notify_ready() {
    use std::os::linux::net::SocketAddrExt;
    use std::os::unix::net::{SocketAddr, UnixDatagram};
    let Some(path) = std::env::var_os("NOTIFY_SOCKET") else {
        return;
    };
    let address = match path.as_encoded_bytes().strip_prefix(b"@") {
        Some(name) => SocketAddr::from_abstract_name(name),
        None => SocketAddr::from_pathname(&path),
    };
    let sent = UnixDatagram::unbound().and_then(|socket| socket.send_to_addr(b"READY=1", &address?));
    if let Err(error) = sent {
        eprintln!("cybexos-installer: could not notify systemd ({error})");
    }
}

fn main() {
    let degrees = configure_display();
    // A native GPU driver can still be binding when the unit starts; retry
    // before concluding that this machine has no usable display.
    let mut window = None;
    for attempt in 0..4 {
        match InstallerWindow::new() {
            Ok(created) => {
                window = Some(created);
                break;
            }
            Err(error) => {
                eprintln!("cybexos-installer: display unavailable ({error}), attempt {}", attempt + 1);
                std::thread::sleep(Duration::from_secs(2));
            }
        }
    }
    let Some(window) = window else {
        eprintln!("cybexos-installer: no usable display; switching tty1 to the text installer");
        request_text_installer();
        std::process::exit(NO_DISPLAY);
    };
    configure_zoom(&window, degrees);
    let client = Client::start(|event: Event| {
        APP.with(|app| {
            if let Some(app) = app.borrow().as_ref() {
                App::handle(app, event);
            }
        });
    });
    let app = App::new(&window, client);
    app.borrow_mut().init_motion(
        motion::session_file(std::env::var_os("XDG_RUNTIME_DIR").as_deref()),
        std::env::var(motion::ENV).ok().as_deref(),
    );
    app.borrow_mut().set_art(director(&window));
    APP.with(|slot| *slot.borrow_mut() = Some(Rc::clone(&app)));
    // Each pass of the event loop fires due timers, then draws. A timer started
    // by the first pass's timer fires in the second, after the first frame.
    slint::Timer::single_shot(Duration::ZERO, || slint::Timer::single_shot(Duration::ZERO, notify_ready));
    if let Err(error) = window.run() {
        eprintln!("cybexos-installer: event loop stopped ({error})");
        std::process::exit(1);
    }
}
