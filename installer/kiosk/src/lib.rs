//! Cybex OS installer screen: a stateless Slint kiosk for the installation ISO.
//!
//! It draws `cybexos-installerd`'s state snapshots straight to KMS/DRM and
//! sends the user's requests back. It owns no installation logic: the daemon
//! keeps the draft plan and drives the one disk-writing worker.

slint::include_modules!();

// First: its `text!` marks the other modules' words for the catalogue.
#[macro_use]
pub mod lang;
pub mod art;
pub mod client;
pub mod map;
pub mod motion;
pub mod names;
pub mod protocol;
pub mod software;
pub mod ui;
pub mod zones;
pub mod zoom;
