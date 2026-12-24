//! The installer's own language: English, or Dutch when that is the language
//! chosen for the system. One catalogue (lang/) serves the screens (`@tr`)
//! and the words the controller makes. A text without a translation stays
//! English, as on the desktop.

use std::cell::Cell;

include!(concat!(env!("OUT_DIR"), "/dutch.rs"));

/// Marks a text for the catalogue where it is written, when `t` meets it later.
#[macro_export]
macro_rules! text {
    ($text:literal) => {
        $text
    };
}

thread_local! {
    static CURRENT: Cell<&'static str> = const { Cell::new("en") };
}

/// The interface language for a locale such as `nl_NL.UTF-8`.
pub fn for_locale(locale: &str) -> &'static str {
    if locale.starts_with("nl_") { "nl" } else { "en" }
}

/// Switch the screens and the controller; true when anything changed.
pub fn choose(locale: &str) -> bool {
    let language = for_locale(locale);
    if CURRENT.replace(language) == language {
        return false;
    }
    // "" is the language the screens are written in.
    let _ = slint::select_bundled_translation(if language == "en" { "" } else { language });
    true
}

pub fn t(text: &str) -> String {
    if CURRENT.get() == "nl" {
        if let Some((_, dutch)) = DUTCH.iter().find(|(english, _)| *english == text) {
            return dutch.to_string();
        }
    }
    text.to_string()
}

/// `t` for what the service or the worker says. Its failures come without the
/// last period, and without the reassurance that ends them in the catalogue
/// once a disk may have been written to.
pub fn said(text: &str) -> String {
    let known = |whole: &str| Some(t(whole)).filter(|translated| translated != whole);
    if let Some(translated) = known(text) {
        return translated;
    }
    if let Some(translated) = known(&format!("{text}.")) {
        return translated.trim_end_matches('.').to_string();
    }
    let ending = format!(" {}", t("Nothing has been erased."));
    for safe in ["Nothing has been erased.", "No disk has been erased."] {
        if let Some(translated) = known(&format!("{text} {safe}")) {
            return translated.trim_end_matches(&ending).to_string();
        }
        if let Some(translated) = known(&format!("{text}. {safe}")) {
            return translated.trim_end_matches(&ending).trim_end_matches('.').to_string();
        }
    }
    text.to_string()
}

/// `t` with each `{}` filled in, in order.
pub fn tf(text: &str, values: &[&str]) -> String {
    let mut out = String::new();
    let translated = t(text);
    let mut parts = translated.split("{}");
    out.push_str(parts.next().unwrap_or(""));
    for (index, part) in parts.enumerate() {
        out.push_str(values.get(index).copied().unwrap_or(""));
        out.push_str(part);
    }
    out
}

/// A count with the language's thousands separator.
pub fn number(value: u64) -> String {
    let digits = value.to_string();
    let separator = if CURRENT.get() == "nl" { '.' } else { ',' };
    let mut out = String::new();
    for (index, digit) in digits.chars().enumerate() {
        if index > 0 && (digits.len() - index) % 3 == 0 {
            out.push(separator);
        }
        out.push(digit);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn numbers_and_texts_follow_the_language() {
        assert_eq!(number(7), "7");
        assert_eq!(number(3376), "3,376");
        assert_eq!(number(1234567), "1,234,567");
        assert_eq!(tf("{} of {} packages", &["1", "2"]), "1 of 2 packages");
        assert_eq!(t("Not in the catalogue"), "Not in the catalogue");
        CURRENT.set("nl");
        assert_eq!(number(3376), "3.376");
        assert_eq!(t("Not in the catalogue"), "Not in the catalogue");
        CURRENT.set("en");
        assert_eq!((for_locale("nl_NL.UTF-8"), for_locale("de_DE.UTF-8")), ("nl", "en"));
    }

    #[test]
    fn what_the_service_says_is_found_however_it_ends() {
        CURRENT.set("en");
        assert_eq!(said("This disk is smaller than 64 GiB."), "This disk is smaller than 64 GiB.");
        CURRENT.set("nl");
        let whole = "Deze schijf is kleiner dan 64 GiB. Er is niets gewist";
        assert_eq!(said("This disk is smaller than 64 GiB. Nothing has been erased."), format!("{whole}."));
        assert_eq!(said("This disk is smaller than 64 GiB. Nothing has been erased"), whole);
        assert_eq!(said("This disk is smaller than 64 GiB."), "Deze schijf is kleiner dan 64 GiB.");
        assert_eq!(said("This disk is smaller than 64 GiB"), "Deze schijf is kleiner dan 64 GiB");
        let dns = "DNS could not resolve cache.nixos.org. Open the network menu and check the DNS provider and any VPN DNS settings, then retry";
        for (ending, translated) in [(". No disk has been erased.", "opnieuw. Er is niets gewist."), (".", "opnieuw."), ("", "opnieuw")] {
            assert!(said(&format!("{dns}{ending}")).ends_with(translated), "{ending:?}: {}", said(&format!("{dns}{ending}")));
        }
        assert_eq!(said("Command sgdisk failed (exit 2)"), "Command sgdisk failed (exit 2)");
        CURRENT.set("en");
    }
}
