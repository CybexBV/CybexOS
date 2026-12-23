//! The Apps step's wording: the beams and their sizes, what the choice costs,
//! the single apps and the review. The daemon decides what installs
//! (`State::software`); this only describes it.

use crate::lang::{t, tf};
use crate::protocol::{Draft, Profile, Software, SoftwareSummary};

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
        "development" => text!("Code"),
        "office" => text!("Office"),
        "graphics" => text!("Design"),
        "media" => text!("Video, audio"),
        "gaming" => text!("Games"),
        "chat" => text!("Chat"),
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
        Some((_, rest)) if rest.len() > 2 => tf("{} and {} more apps", &[&rest[..2].join(", "), &(names.len() - 2).to_string()]),
        Some((last, rest)) => tf("{} and {} apps", &[&rest.join(", "), last]),
    }
}

pub fn gigabytes(bytes: u64) -> String {
    if bytes == 0 {
        t("no download")
    } else if bytes < 50_000_000 {
        "< 0.1 GB".into()
    } else {
        format!("{:.1} GB", bytes as f64 / 1e9)
    }
}

/// A beam's size and its tone: on the medium, the download, or needs internet.
/// Arch Linux takes nothing from the medium, and the medium's sizes are
/// NixOS's, so its apps simply download.
pub fn size_tag(profile: &Profile, online: bool, arch: bool) -> (String, &'static str) {
    if !online && (arch || !profile.on_medium) {
        (t("Needs internet"), "amber")
    } else if arch {
        (t("Downloads"), "")
    } else if profile.on_medium {
        (t("On this stick"), "")
    } else {
        (gigabytes(profile.download_bytes), "")
    }
}

/// The Software row of every choice: its value and detail.
pub fn review(software: &Software, summary: &SoftwareSummary, proprietary: bool, arch: bool) -> (String, String) {
    let chosen: Vec<&Profile> = software.profiles.iter().filter(|p| summary.profiles.contains(&p.id)).collect();
    if chosen.is_empty() {
        return (t("Just the basics"), t("add apps any time in Software"));
    }
    let value = chosen.iter().map(|p| t(beam(p))).collect::<Vec<_>>().join(", ");
    let mut details = vec![if arch {
        t("downloads while it installs")
    } else if chosen.iter().all(|p| p.on_medium) {
        t("all on this stick")
    } else {
        tf("{} to download", &[&gigabytes(summary.download_bytes)])
    }];
    match summary.apps_off {
        0 => {}
        1 => details.insert(0, t("1 app off")),
        n => details.insert(0, tf("{} apps off", &[&n.to_string()])),
    }
    if summary.vendor > 0 {
        details.push(tf("{} straight from the maker", &[&summary.vendor.to_string()]));
    }
    if !proprietary {
        details.push(t("no proprietary apps"));
    }
    (value, details.join(" · "))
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
    fn sizes_and_the_plan_follow_the_medium_the_network_and_the_base() {
        let software = catalogue();
        let (development, graphics) = (&software.profiles[0], &software.profiles[1]);
        assert_eq!(size_tag(development, false, false), ("On this stick".into(), ""));
        assert_eq!(size_tag(graphics, true, false), ("1.6 GB".into(), ""));
        assert_eq!(size_tag(graphics, false, false), ("Needs internet".into(), "amber"));
        // Arch Linux takes nothing from the medium: every group downloads.
        assert_eq!(size_tag(development, true, true), ("Downloads".into(), ""));
        assert_eq!(size_tag(development, false, true), ("Needs internet".into(), "amber"));
        let summary = |profiles: &[&str], bytes| SoftwareSummary {
            profiles: profiles.iter().map(|p| p.to_string()).collect(), download_bytes: bytes, online: true, ..SoftwareSummary::default()
        };
        assert_eq!(note(&software, &summary(&["development"], 0), false), "All on this stick");
        assert_eq!(note(&software, &summary(&["development", "graphics"], 1_577_781_783), false), "1.6 GB to download");
        assert_eq!(note(&software, &summary(&["development"], 0), true), "Downloads while it installs");
        assert_eq!(note(&software, &summary(&[], 0), false), "Just the basics. Add apps any time.");
        assert_eq!(plan(&software, &summary(&[], 0)), "just the basic apps");
        assert_eq!(plan(&software, &summary(&["development"], 0)), "code apps");
        assert_eq!(plan(&software, &summary(&["development", "graphics"], 1)), "code and design apps");
        let mut two_off = summary(&["development", "graphics"], 1_577_781_783);
        two_off.apps_off = 2;
        assert_eq!(review(&software, &two_off, true, false), ("Code, Design".into(), "2 apps off · 1.6 GB to download".into()));
        two_off.apps_off = 1;
        assert_eq!(review(&software, &two_off, false, false).1, "1 app off · 1.6 GB to download · no proprietary apps");
        assert_eq!(review(&software, &summary(&["development"], 0), true, true).1, "downloads while it installs");
        assert_eq!(review(&software, &summary(&[], 0), true, false).0, "Just the basics");
    }
}
