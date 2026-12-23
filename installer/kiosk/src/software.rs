//! The Software step's wording: card tiles and tags, the footer note, the
//! Customize rows and the review summary. The daemon decides what installs
//! (`State::software`); this only describes it.

use crate::lang::{t, tf};
use crate::protocol::{Draft, Profile, Software, SoftwareSummary};

/// Software that is always installed. Proprietary ones need that switch.
/// Google Chrome is the default browser with them, Firefox without; the strip
/// has room for "Chrome" only.
const ALWAYS: [(&str, bool); 14] = [
    ("Chrome", true),
    ("Firefox", false),
    ("Files", false),
    ("Text Editor", false),
    ("Documents", false),
    ("Images", false),
    ("mpv", false),
    ("Calculator", false),
    ("LocalSend", false),
    ("1Password", true),
    ("Claude Code", true),
    ("Codex", false),
    ("Ask Cybex", false),
    ("terminal tools", false),
];

/// Tabler icons for the system feature switches.
pub fn feature_icon(key: &str) -> &'static str {
    match key {
        "docker" => "brand-docker",
        "podman" => "box",
        "tailscale" => "topology-star-3",
        "localNetworkServices" => "radar-2",
        "connectedWidgets" => "layout-dashboard",
        "proprietary" => "license",
        _ => "",
    }
}

pub fn always_included(proprietary: bool) -> String {
    ALWAYS.iter().filter(|(_, unfree)| proprietary || !unfree).map(|(name, _)| *name).collect::<Vec<_>>().join(" · ")
}

/// A two-character badge for software without an icon: "T3 Code" → "T3",
/// "Claude Code" → "CC", "Docker" → "DO".
pub fn monogram(name: &str) -> String {
    let words: Vec<&str> = name.split(|c: char| c.is_whitespace() || c == ',').filter(|w| !w.is_empty()).collect();
    let first = words.first().copied().unwrap_or("");
    let text: String = if first.chars().count() <= 3 && first.chars().any(|c| c.is_ascii_digit()) {
        first.into()
    } else if words.len() > 1 {
        words.iter().take(2).filter_map(|w| w.chars().next()).collect()
    } else {
        first.chars().take(2).collect()
    };
    text.to_uppercase()
}

/// A card's tiles, at most five: what the profile brings (includes) and its
/// apps, alternately, leading with the first include.
pub fn tiles<'a>(profile: &'a Profile, software: &'a Software) -> Vec<Tile<'a>> {
    let mut includes = profile.includes.iter().map(|item| Tile {
        name: &item.name,
        icon: &item.icon,
        mono: item.icon.is_empty(),
    });
    let mut apps = profile.apps.iter().filter_map(|id| software.apps.get(id)).map(|app| Tile {
        name: &app.name,
        icon: &app.icon,
        mono: app.icon.is_empty(),
    });
    let mut result = Vec::new();
    loop {
        let before = result.len();
        result.extend(includes.next());
        result.extend(apps.next());
        if result.len() == before || result.len() >= 5 {
            break;
        }
    }
    result.truncate(5);
    result
}

#[derive(Debug, PartialEq)]
pub struct Tile<'a> {
    pub name: &'a str,
    pub icon: &'a str,
    pub mono: bool,
}

/// The one word under a group's beam.
pub fn beam(profile: &Profile) -> &str {
    match profile.id.as_str() {
        "development" => "Code",
        "office" => "Office",
        "graphics" => "Design",
        "media" => "Video, audio",
        "gaming" => "Games",
        "chat" => "Chat",
        _ => &profile.short,
    }
}

/// What the chosen groups cost, beside the question.
pub fn note(software: &Software, summary: &SoftwareSummary, arch: bool) -> String {
    let chosen: Vec<&Profile> = software.profiles.iter().filter(|p| summary.profiles.contains(&p.id)).collect();
    if chosen.is_empty() {
        t("Just the basics. Add apps any time.")
    } else if arch {
        t("Downloads while it installs")
    } else if summary.download_bytes == 0 || chosen.iter().all(|p| p.on_medium) {
        t("All on this stick")
    } else {
        tf("{} to download", &[&gigabytes(summary.download_bytes)])
    }
}

/// The chosen groups inside the review's sentence: "code and games apps".
pub fn plan(software: &Software, summary: &SoftwareSummary) -> String {
    let names: Vec<String> = software.profiles.iter().filter(|p| summary.profiles.contains(&p.id)).map(|p| t(beam(p)).to_lowercase()).collect();
    match names.split_last() {
        None => t("just the basic apps"),
        Some((only, [])) => tf("{} apps", &[only]),
        Some((last, rest)) => tf("{} and {} apps", &[&rest.join(", "), last]),
    }
}

pub fn gigabytes(bytes: u64) -> String {
    if bytes == 0 {
        "no download".into()
    } else if bytes < 50_000_000 {
        "< 0.1 GB".into()
    } else {
        format!("{:.1} GB", bytes as f64 / 1e9)
    }
}

/// The size tag and its tone: on the medium, the download, or needs internet.
pub fn size_tag(profile: &Profile, online: bool) -> (String, &'static str) {
    size_tag_for(profile, online, false)
}

/// The size tag on a base system. Arch Linux takes nothing from the medium,
/// and the medium's sizes are NixOS's, so its apps simply download.
pub fn size_tag_for(profile: &Profile, online: bool, arch: bool) -> (String, &'static str) {
    if arch {
        if online { ("Downloads".into(), "") } else { ("Needs internet".into(), "amber") }
    } else if profile.on_medium {
        ("On this stick".into(), "")
    } else if !online {
        ("Needs internet".into(), "amber")
    } else {
        (gigabytes(profile.download_bytes), "")
    }
}

pub fn vendor_tag(profile: &Profile, online: bool, proprietary: bool) -> String {
    vendor_tag_for(profile, online, proprietary, false)
}

pub fn vendor_tag_for(profile: &Profile, online: bool, proprietary: bool, arch: bool) -> String {
    match profile.vendor {
        _ if !online && (arch || !profile.on_medium) => String::new(),
        0 => "All open source".into(),
        _ if !proprietary => "Vendor apps off".into(),
        n => format!("{n} from vendor"),
    }
}

fn names(profiles: &[&Profile], full: bool) -> String {
    profiles.iter().map(|p| if full { p.name.as_str() } else { p.short.as_str() }).collect::<Vec<_>>().join(", ")
}

/// The footer note: a bold part and the rest, plus a Tabler icon name.
pub fn footer(software: &Software, summary: &SoftwareSummary) -> (String, String, &'static str) {
    footer_for(software, summary, false)
}

/// The footer note on a base system; Arch Linux downloads everything.
pub fn footer_for(software: &Software, summary: &SoftwareSummary, arch: bool) -> (String, String, &'static str) {
    let chosen: Vec<&Profile> = software.profiles.iter().filter(|p| summary.profiles.contains(&p.id)).collect();
    if !summary.online {
        return ("Offline:".into(), "Connect to the internet to continue. Your choices are kept.".into(), "wifi-off");
    }
    if chosen.is_empty() {
        return ("Essentials only.".into(), "You can add apps any time in Software.".into(), "cloud-download");
    }
    if arch {
        return (names(&chosen, false), "· download from Arch Linux and Cybex OS during installation".into(), "cloud-download");
    }
    if chosen.iter().all(|p| p.on_medium) {
        let verb = if chosen.len() == 1 { "is" } else { "are" };
        return (names(&chosen, false), format!("{verb} on this USB stick: no download needed"), "usb");
    }
    let size = gigabytes(summary.download_bytes);
    let size = if summary.download_bytes == 0 { "no prebuilt download".to_string() } else { format!("downloads {size}") };
    (names(&chosen, false), format!("· {size} of prebuilt apps during installation"), "cloud-download")
}

/// The review page's Software row: its value and detail.
pub fn review(software: &Software, summary: &SoftwareSummary, proprietary: bool) -> (String, String) {
    review_for(software, summary, proprietary, false)
}

/// The Software row on a base system; Arch Linux downloads everything.
pub fn review_for(software: &Software, summary: &SoftwareSummary, proprietary: bool, arch: bool) -> (String, String) {
    let chosen: Vec<&Profile> = software.profiles.iter().filter(|p| summary.profiles.contains(&p.id)).collect();
    if chosen.is_empty() {
        return ("Essentials only".into(), "add apps any time in Software".into());
    }
    let mut value = names(&chosen, false);
    let mut detail = if arch {
        "downloads while installing".to_string()
    } else if chosen.iter().all(|p| p.on_medium) {
        "on this USB stick · no download".to_string()
    } else {
        format!("{} download", gigabytes(summary.download_bytes))
    };
    if summary.apps_off > 0 {
        let off = format!("{} app{} off", summary.apps_off, if summary.apps_off == 1 { "" } else { "s" });
        // The row's value has room for about 36 characters.
        if value.chars().count() + off.len() + 3 <= 36 {
            value = format!("{value} · {off}");
        } else {
            detail = format!("{off} · {detail}");
        }
    }
    if summary.vendor > 0 {
        detail += &format!(" · {} from vendor", summary.vendor);
    }
    if !proprietary {
        detail += " · no proprietary apps";
    }
    (value, detail)
}

/// The profiles the Customize sheet lists: the chosen ones. A dropped
/// connection keeps them; review and install wait for it instead.
pub fn customized<'a>(software: &'a Software, draft: &Draft) -> Vec<&'a Profile> {
    software.profiles.iter().filter(|p| draft.profiles.contains(&p.id)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::{Included, SoftwareApp};

    fn catalogue() -> Software {
        let app = |name: &str, free: bool, icon: &str| SoftwareApp { name: name.into(), free, icon: icon.into(), download_bytes: 1 };
        let include = |name: &str, icon: &str| Included { name: name.into(), icon: icon.into() };
        let mut software = Software::default();
        software.apps.insert("zed".into(), app("Zed", true, "/icons/zed.png"));
        software.apps.insert("dbeaver".into(), app("DBeaver Community", true, "/icons/dbeaver.png"));
        software.apps.insert("gimp".into(), app("GIMP", true, ""));
        software.profiles = vec![
            Profile {
                id: "development".into(), name: "Software Development".into(), short: "Development".into(),
                on_medium: true,
                includes: vec![include("T3 Code", ""), include("Claude Code", ""), include("Codex", ""), include("Docker", "/icons/docker.png")],
                apps: vec!["zed".into(), "dbeaver".into()], ..Profile::default()
            },
            Profile {
                id: "graphics".into(), name: "Graphics & Design".into(), short: "Graphics".into(),
                apps: vec!["gimp".into()], download_bytes: 1_577_781_783, ..Profile::default()
            },
        ];
        software
    }

    #[test]
    fn tiles_lead_with_what_the_profile_brings_then_alternate() {
        let software = catalogue();
        let names: Vec<&str> = tiles(&software.profiles[0], &software).iter().map(|t| t.name).collect();
        assert_eq!(names, ["T3 Code", "Zed", "Claude Code", "DBeaver Community", "Codex"]);
        let docker = Profile { includes: software.profiles[0].includes[3..].to_vec(), ..Profile::default() };
        assert_eq!(tiles(&docker, &software), [Tile { name: "Docker", icon: "/icons/docker.png", mono: false }],
                   "what a profile includes shows its icon too");
        let gimp = tiles(&software.profiles[1], &software);
        assert_eq!(gimp, [Tile { name: "GIMP", icon: "", mono: true }], "an app without an icon gets a monogram");
    }

    #[test]
    fn monograms_read_like_the_name() {
        assert_eq!(monogram("T3 Code"), "T3");
        assert_eq!(monogram("Claude Code"), "CC");
        assert_eq!(monogram("Docker"), "DO");
        assert_eq!(monogram("Node.js, Bun, Rust"), "NB");
        assert_eq!(monogram(""), "");
    }

    #[test]
    fn tags_and_notes_follow_the_medium_and_the_network() {
        let software = catalogue();
        let (development, graphics) = (&software.profiles[0], &software.profiles[1]);
        assert_eq!(size_tag(development, false), ("On this stick".into(), ""));
        assert_eq!(size_tag(graphics, true), ("1.6 GB".into(), ""));
        assert_eq!(size_tag(graphics, false), ("Needs internet".into(), "amber"));
        assert_eq!(vendor_tag(graphics, true, true), "All open source");
        let summary = |profiles: &[&str], bytes, online| SoftwareSummary {
            profiles: profiles.iter().map(|p| p.to_string()).collect(), download_bytes: bytes, online, ..SoftwareSummary::default()
        };
        assert_eq!(footer(&software, &summary(&["development"], 0, true)),
                   ("Development".into(), "is on this USB stick: no download needed".into(), "usb"));
        assert_eq!(footer(&software, &summary(&["development", "graphics"], 1_577_781_783, true)),
                   ("Development, Graphics".into(), "· downloads 1.6 GB of prebuilt apps during installation".into(), "cloud-download"));
        assert_eq!(footer(&software, &summary(&[], 0, true)).0, "Essentials only.");
        assert_eq!(footer(&software, &summary(&["development"], 0, false)),
                   ("Offline:".into(), "Connect to the internet to continue. Your choices are kept.".into(), "wifi-off"));
        let mut two_off = summary(&["development", "graphics"], 1_577_781_783, true);
        two_off.apps_off = 2;
        assert_eq!(review(&software, &two_off, true), ("Development, Graphics · 2 apps off".into(), "1.6 GB download".into()));
        let mut long = software.clone();
        long.profiles[1].short = "Graphics, Audio & Video".into();
        assert_eq!(review(&long, &two_off, false),
                   ("Development, Graphics, Audio & Video".into(), "2 apps off · 1.6 GB download · no proprietary apps".into()));
        assert_eq!(review(&software, &summary(&[], 0, true), false).0, "Essentials only");
        // Arch Linux takes nothing from the medium: every profile downloads.
        assert_eq!(size_tag_for(development, true, true), ("Downloads".into(), ""));
        assert_eq!(size_tag_for(development, false, true), ("Needs internet".into(), "amber"));
        assert_eq!(footer_for(&software, &summary(&["development"], 0, true), true).1,
                   "· download from Arch Linux and Cybex OS during installation");
        assert_eq!(review_for(&software, &summary(&["development"], 0, true), true, true).1, "downloads while installing");
    }

    #[test]
    fn proprietary_applications_decide_what_is_always_included() {
        assert!(always_included(true).starts_with("Chrome · Firefox"));
        assert!(always_included(true).contains("Claude Code · Codex"));
        let free = always_included(false);
        assert!(free.starts_with("Firefox"));
        assert!(!free.contains("Chrome") && !free.contains("1Password") && !free.contains("Claude Code"));
        assert!(!always_included(true).contains("Brave"), "Brave is an option in Software, not included");
        assert!(free.contains("Codex · Ask Cybex · terminal tools"));
    }
}
