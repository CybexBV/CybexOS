// The settings search index (turn-3 settings design, the 2026-10 palette):
// every row the search can jump to, described once. `page` must be a
// Settings.pages id and `tab` one of its tabs when it has them; `key` a
// Settings key when the target is a keyed row — the jump highlights that
// row through Settings.highlightKey, and the palette shows its value — or ""
// when the entry only navigates to its page. `anchor` names a destination
// outside the preference schema. An optional `widget` names a widget whose
// settings dialog holds the row; the jump opens it.
//
// ACTIONS are things the palette can do rather than rows it can show: each
// `action` id is run by SettingsPalette, and `page`/`tab`/`anchor`, when
// set, are where it goes first.
//
// Keep this file free of Qt APIs so settings-search.test.cjs can hold it
// against SettingsHelpers' schema under Node.

var ROWS = [
    { page: "home", pageLabel: "Home", group: "Welcome guide", label: "Welcome guide", key: "", terms: "welcome setup tour getting started onboarding" },
    { page: "applications", pageLabel: "Applications", group: "Default applications", label: "Web browser", key: "", anchor: "applications-browser", terms: "default browser chrome google firefox brave ardia zen links web http" },
    { page: "applications", pageLabel: "Applications", group: "Default applications", label: "Password manager", key: "", anchor: "applications-password", terms: "password manager 1password bitwarden keepassxc proton pass vault autofill" },
    { page: "applications", pageLabel: "Applications", group: "Default applications", label: "Terminal", key: "", anchor: "applications-terminal", terms: "default terminal kitty ghostty foot alacritty" },
    { page: "applications", pageLabel: "Applications", group: "Default applications", label: "Text editor", key: "", anchor: "applications-editor", terms: "default editor text nvim code" },
    { page: "applications", pageLabel: "Applications", group: "Default applications", label: "PDF viewer", key: "", anchor: "applications-pdf", terms: "default pdf documents" },
    { page: "applications", pageLabel: "Applications", group: "Default applications", label: "Image viewer", key: "", anchor: "applications-image", terms: "default image photo png jpeg" },
    { page: "applications", pageLabel: "Applications", group: "Default applications", label: "Video player", key: "", anchor: "applications-video", terms: "default video media mp4" },
    { page: "applications", pageLabel: "Applications", group: "Default applications", label: "Music player", key: "", anchor: "applications-music", terms: "default music audio mp3 flac songs" },
    { page: "applications", pageLabel: "Applications", group: "Default applications", label: "File manager", key: "", anchor: "applications-files", terms: "default files folders folio nautilus thunar dolphin super e" },
    { page: "applications", pageLabel: "Applications", group: "Default applications", label: "Email", key: "", anchor: "applications-mail", terms: "default email mail mailto thunderbird gmail outlook" },
    { page: "applications", pageLabel: "Applications", group: "Software", label: "Open Software", key: "", terms: "install remove packages applications software" },
    { page: "applications", pageLabel: "Applications", group: "Default applications", label: "Install other apps for these in Software", key: "", anchor: "applications-software-defaults", terms: "default apps change install firefox ghostty thunderbird" },
    { page: "backup", tab: "storage", pageLabel: "Backup & storage", group: "Disk space", label: "Review cleanup", key: "", terms: "free disk space garbage collection nix store" },
    { page: "backup", tab: "recovery", pageLabel: "Backup & storage", group: "Retention", label: "Automatic weekly cleanup", key: "", anchor: "storage-automatic", terms: "automatic cleanup retention recovery generations pin" },
    { page: "workspaces", pageLabel: "Workspaces & dock", group: "Saved desktops", label: "Save this desktop", key: "", anchor: "saved-desktops", terms: "session reopen restore startup sign-in windows layouts terminal folders" },
    { page: "workspaces", pageLabel: "Workspaces & dock", group: "Workspaces", label: "Workspace mode", key: "", terms: "shared per-monitor display local numbers hotplug external" },
    { page: "workspaces", pageLabel: "Workspaces & dock", group: "Workspace layout", label: "Default workspace layout", key: "", terms: "dwindle tiled scrolling floating desktop" },
    { page: "workspaces", pageLabel: "Workspaces & dock", group: "Floating windows", label: "Floating titlebars", key: "", terms: "decoration close maximize minimize restore dock" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Agent", label: "Answered by", key: "assistantAgent", terms: "ai assistant ask cybex helper claude codex agent chat question" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Agent", label: "Permissions", key: "assistantApprovalPolicy", terms: "ai assistant ask cybex tool permissions approval allow ask first approve flathub install" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Agent", label: "Claude Code model", key: "assistantClaudeModel", terms: "ai assistant ask cybex fable sonnet opus model" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Agent", label: "Codex model", key: "assistantCodexModel", terms: "ai assistant ask cybex openai gpt luna terra sol model" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Agent", label: "Claude Code effort", key: "assistantClaudeEffort", terms: "ai assistant ask cybex claude effort reasoning thinking low medium high max" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Agent", label: "Codex effort", key: "assistantCodexEffort", terms: "ai assistant ask cybex openai codex effort reasoning thinking low medium high max" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Agent", label: "Codex Fast mode", key: "assistantCodexFast", terms: "ai assistant ask cybex openai codex fast speed priority quicker chatgpt plan" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Voice and screen", label: "Speak replies", key: "assistantSpeak", terms: "ai assistant ask cybex voice read aloud speech tts text to speech" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Voice and screen", label: "Screen context", key: "assistantScreenContext", terms: "ai assistant ask cybex screenshot screen capture privacy" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Conversations", label: "Keep conversations", key: "assistantHistory", terms: "ai assistant ask cybex history conversations chats clear delete privacy retention" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Changes and routines", label: "Changes Ask Cybex made", key: "", anchor: "assistant-changes", terms: "ai assistant ask cybex undo revert changes log preferences files" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Changes and routines", label: "Routines", key: "", anchor: "assistant-routines", terms: "ai assistant ask cybex schedule recurring weekly daily check automatic routine" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Behaviour", label: "Notify when an answer is ready", key: "assistantNotify", terms: "ai assistant ask cybex notification done finished reply ready alert" },
    { page: "assistant", tab: "ask", pageLabel: "Assistant", group: "Behaviour", label: "Include the focused window", key: "assistantWindowContext", terms: "ai assistant ask cybex context window title app privacy" },
    { page: "assistant", tab: "dictation", pageLabel: "Assistant", group: "Speech", label: "Dictation language", key: "", terms: "dictate dictation speech voice second language dutch whisper parakeet" },
    { page: "assistant", tab: "dictation", pageLabel: "Assistant", group: "Speech", label: "Speech model", key: "", terms: "dictate dictation model whisper parakeet accurate fast download offline local" },
    { page: "assistant", tab: "dictation", pageLabel: "Assistant", group: "Speech", label: "Live text", key: "", terms: "dictate dictation live words streaming" },
    { page: "assistant", tab: "dictation", pageLabel: "Assistant", group: "Speech", label: "Stop when you stop speaking", key: "", terms: "dictate dictation automatic auto stop silence pause finish end" },
    { page: "assistant", tab: "dictation", pageLabel: "Assistant", group: "Speech", label: "Orb position", key: "", terms: "dictate dictation orb place top center bottom listening pill" },
    { page: "assistant", tab: "dictation", pageLabel: "Assistant", group: "Words", label: "Names and corrections", key: "", terms: "dictate dictation vocabulary names terms corrections replace misheard words spelling" },
    { page: "assistant", tab: "dictation", pageLabel: "Assistant", group: "Tidy up", label: "Tidy up dictation", key: "", terms: "dictate dictation filler um uh repeat stutter punctuation capitals polish rewrite clean claude codex ai" },
    { page: "assistant", tab: "dictation", pageLabel: "Assistant", group: "History", label: "Dictation history", key: "", terms: "dictate dictation history past saved recordings audio retention clear" },
    { page: "notifications", pageLabel: "Notifications", group: "Notification history", label: "Remember notification history", key: "notifHistoryPersist", terms: "persist private retention restart" },
    { page: "notifications", pageLabel: "Notifications", group: "Source snoozes", label: "Source snoozes", key: "", terms: "snooze mute application website unsnooze" },
    { page: "notifications", pageLabel: "Notifications", group: "Grouped popups", label: "Burst limit", key: "notifBurstLimit", terms: "group stack duplicates repeated count" },
    { page: "keyboard", tab: "layouts", pageLabel: "Keyboard", group: "Keyboard layouts", label: "Keyboard layouts", key: "", terms: "input language variant qwerty azerty dvorak colemak" },
    { page: "keyboard", tab: "layouts", pageLabel: "Keyboard", group: "Switch layouts", label: "Layout switching", key: "", terms: "keyboard shortcut caps lock alt shift next layout" },
    { page: "keyboard", tab: "shortcuts", pageLabel: "Keyboard", group: "Keyboard shortcuts", label: "Keyboard shortcuts", key: "", terms: "keybindings hotkeys keys bind remap super shortcut sheet" },
    { page: "keyboard", tab: "shortcuts", pageLabel: "Keyboard", group: "Keyboard shortcuts", label: "Change a shortcut", key: "", terms: "edit record rebind remap disable reset keybinding hotkey" },
    { page: "keyboard", tab: "shortcuts", pageLabel: "Keyboard", group: "Keyboard shortcuts", label: "Add shortcut", key: "", anchor: "shortcuts-add", terms: "custom new launch app website url web app command run keybinding" },
    { page: "keyboard", tab: "shortcuts", pageLabel: "Keyboard", group: "Keyboard shortcuts", label: "Keyboard map", key: "", anchor: "shortcuts-map", terms: "free keys super letters digits layout overview" },
    { page: "keyboard", tab: "shortcuts", pageLabel: "Keyboard", group: "Keyboard shortcuts", label: "Reset all shortcuts", key: "", anchor: "shortcuts-reset", terms: "defaults restore keybindings" },
    { page: "keyboard", tab: "shortcuts", pageLabel: "Keyboard", group: "Keyboard shortcuts", label: "Hand-written shortcuts", key: "", terms: "from user.lua personal lua config bindings hypr user hand written own file" },
    { page: "touchpad", pageLabel: "Touchpad", group: "Touchpad", label: "Tap to click", key: "", terms: "touchpad tapping click input" },
    { page: "touchpad", pageLabel: "Touchpad", group: "Touchpad", label: "Natural scrolling", key: "", terms: "touchpad reverse scroll direction" },
    { page: "touchpad", pageLabel: "Touchpad", group: "Touchpad", label: "Swipe between workspaces", key: "", terms: "touchpad gesture three fingers swipe workspace overview" },
    { page: "touchpad", pageLabel: "Touchpad", group: "Touchpad", label: "Pointer sensitivity", key: "", terms: "touchpad mouse speed acceleration" },
    { page: "region", pageLabel: "Region & language", group: "System timezone", label: "Timezone", key: "", terms: "time zone city country daylight saving clock" },
    { page: "region", pageLabel: "Region & language", group: "System language", label: "System language", key: "", terms: "locale language region lang regional formats" },
    // Appearance
    { page: "network", pageLabel: "Network", group: "Connections", label: "Network connections", key: "", terms: "wifi ethernet saved profile adapter advanced editor" },
    { page: "network", pageLabel: "Network", group: "Connection", label: "Autoconnect and metered", key: "", terms: "automatic join metered data limit background" },
    { page: "network", pageLabel: "Network", group: "IPv4 and IPv6", label: "IP addresses and DNS", key: "", terms: "ipv4 ipv6 dns gateway address manual automatic static dhcp" },
    { page: "network", pageLabel: "Network", group: "VPN", label: "VPN connections", key: "", terms: "vpn openvpn wireguard ovpn conf import tunnel openconnect anyconnect vpnc remove" },
    { page: "network", pageLabel: "Network", group: "Hotspot", label: "Wi-Fi hotspot", key: "", terms: "hotspot tethering share internet access point qr code password network name" },
    { page: "sound", pageLabel: "Sound", group: "Output", label: "Output device and volume", key: "", terms: "audio speaker headphones volume mute balance port network airplay" },
    { page: "sound", pageLabel: "Sound", group: "Input", label: "Input device and volume", key: "", terms: "audio microphone mic level mute" },
    { page: "sound", pageLabel: "Sound", group: "Hardware profiles", label: "Hardware profiles", key: "", terms: "audio card profile pro audio hifi" },
    { page: "sound", pageLabel: "Sound", group: "Applications", label: "Application audio", key: "", terms: "audio routing per-app volume mute mixer pavucontrol" },
    // Displays (Settings -> Displays): monitor rules saved outside shell.json.
    { page: "displays", pageLabel: "Displays", group: "Arrangement", label: "Display arrangement", key: "", terms: "monitor screen layout position multiple external dock" },
    { page: "displays", pageLabel: "Displays", group: "Selected display", label: "Resolution and refresh rate", key: "", terms: "monitor mode hz hertz 4k 120 144 60" },
    { page: "displays", pageLabel: "Displays", group: "Selected display", label: "Display scale", key: "", terms: "monitor hidpi fractional zoom size 125 150 200" },
    { page: "displays", pageLabel: "Displays", group: "Selected display", label: "Rotation", key: "", terms: "monitor transform portrait landscape orientation flip flipped" },
    { page: "displays", pageLabel: "Displays", group: "Selected display", label: "Mirror and turn off displays", key: "", terms: "monitor duplicate projector disable enable lid clamshell" },
    { page: "displays", pageLabel: "Displays", group: "Selected display", label: "Adaptive sync", key: "", terms: "monitor vrr freesync gsync variable refresh" },
    { page: "accounts", pageLabel: "Online accounts", group: "Online accounts", label: "Add account", key: "", terms: "google calendar login sign in reconnect remove credentials" },
    { page: "accounts", pageLabel: "Online accounts", group: "Online accounts", label: "Use calendars", key: "", terms: "calendar events account sync" },
    { page: "appearance", pageLabel: "Appearance", group: "Alpine desktop", label: "Alpine desktop", key: "", anchor: "alpine-desktop", terms: "preset lake aurora wallpaper light dark" },
    { page: "appearance", pageLabel: "Appearance", group: "Colour themes", label: "Theme", key: "theme", terms: "color colour scheme palette preset save share nord gruvbox catppuccin tokyo night rose pine everforest kanagawa" },
    // Security (Settings -> Security): system authentication outside shell.json.
    { page: "security", pageLabel: "Security", group: "Sudo", label: "Sudo without password", key: "", terms: "sudo nopasswd passwordless administrator admin root terminal password prompt" },
    { page: "security", pageLabel: "Security", group: "SSH Server", label: "Enable SSH Server", key: "", terms: "ssh remote login server openssh access password key" },
    { page: "security", pageLabel: "Security", group: "Fingerprint", label: "Add fingerprint", key: "", terms: "fingerprint reader fprintd enrol enroll finger biometric remove" },
    { page: "security", pageLabel: "Security", group: "Fingerprint", label: "Use fingerprint to unlock and authorise", key: "", terms: "fingerprint lock screen sudo polkit password authentication authorize login" },
    { page: "security", pageLabel: "Security", group: "Security keys", label: "Add security key", key: "", terms: "yubikey fido2 u2f hardware token key lock screen sudo polkit two factor remove" },
    { page: "appearance", pageLabel: "Appearance", group: "Theme", label: "Mode", key: "themeMode", terms: "dark light auto system theme" },
    { page: "appearance", pageLabel: "Appearance", group: "Theme", label: "Glass effect", key: "glassEnabled", terms: "blur translucent transparent" },
    { page: "appearance", pageLabel: "Appearance", group: "Motion & effects", label: "Optical effects", key: "opticalEffects", terms: "gpu shader specular lighting caustic rim glow transitions aura weather" },
    { page: "appearance", pageLabel: "Appearance", group: "Text & size", label: "Interface font", key: "font", terms: "typeface figtree mono typography" },
    { page: "appearance", pageLabel: "Appearance", group: "Text & size", label: "Base font size", key: "shellFontSize", terms: "typography font size pixels advanced" },
    { page: "appearance", pageLabel: "Appearance", group: "Text & size", label: "Text size", key: "textScale", terms: "scale large accessibility readability" },
    { page: "appearance", pageLabel: "Appearance", group: "Text & size", label: "Interface scale", key: "shellScale", terms: "ui zoom size accessibility" },
    { page: "appearance", pageLabel: "Appearance", group: "Text & size", label: "Density", key: "interfaceDensity", terms: "control spacing compact comfortable touch row height" },
    { page: "appearance", pageLabel: "Appearance", group: "Colours", label: "Accent source", key: "paletteMode", terms: "wallpaper palette fixed color colour" },
    { page: "appearance", pageLabel: "Appearance", group: "Colours", label: "Accent colour", key: "accent", terms: "color hue swatch preset sky lavender sage sand coral" },
    { page: "appearance", pageLabel: "Appearance", group: "Pointer", label: "Pointer style", key: "pointerTheme", terms: "cursor mouse pointer theme arrow download bibata adwaita whitesur capitaine phinger hackneyed rose pine catppuccin google dot" },
    { page: "appearance", pageLabel: "Appearance", group: "Pointer", label: "Pointer size", key: "pointerSize", terms: "cursor mouse big large bigger accessibility" },
    { page: "appearance", pageLabel: "Appearance", group: "Pointer", label: "Left-handed pointer", key: "pointerLeftHanded", terms: "cursor mouse left hand mirrored" },
    { page: "appearance", pageLabel: "Appearance", group: "Pointer", label: "Hide pointer while typing", key: "pointerHideTyping", terms: "cursor mouse hide typing keyboard" },
    { page: "appearance", pageLabel: "Appearance", group: "Pointer", label: "Hide idle pointer", key: "pointerHideIdle", terms: "cursor mouse hide inactive timeout idle" },
    { page: "appearance", pageLabel: "Appearance", group: "Pointer", label: "Shake to find the pointer", key: "pointerShake", terms: "cursor mouse shake wiggle find locate lost large big enlarge" },
    { page: "appearance", pageLabel: "Appearance", group: "Panels", label: "Panel border", key: "surfaceBorderMode", terms: "accent subtle custom outline" },
    { page: "appearance", pageLabel: "Appearance", group: "Panels", label: "Panel border colour", key: "surfaceBorderColor", terms: "color colour hex" },
    { page: "appearance", pageLabel: "Appearance", group: "Panels", label: "Panel border width", key: "surfaceBorderWidth", terms: "outline" },
    { page: "appearance", pageLabel: "Appearance", group: "Panels", label: "Panel border opacity", key: "surfaceBorderOpacity", terms: "border transparency" },
    { page: "appearance", pageLabel: "Appearance", group: "Panels", label: "Panel corners", key: "surfaceCornerRadius", terms: "radius rounding" },
    { page: "appearance", pageLabel: "Appearance", group: "Omarchy plugins", label: "Match shell style", key: "", terms: "plugin appearance omarchy inherit" },
    { page: "appearance", pageLabel: "Appearance", group: "Omarchy plugins", label: "Plugin interface scale", key: "pluginScale", terms: "ui size font zoom omarchy" },
    { page: "appearance", pageLabel: "Appearance", group: "Omarchy plugins", label: "Plugin border", key: "pluginBorderMode", terms: "accent subtle custom omarchy" },
    { page: "appearance", pageLabel: "Appearance", group: "Omarchy plugins", label: "Plugin border colour", key: "pluginBorderColor", terms: "color colour hex omarchy" },
    { page: "appearance", pageLabel: "Appearance", group: "Omarchy plugins", label: "Plugin border width", key: "pluginBorderWidth", terms: "outline omarchy" },
    { page: "appearance", pageLabel: "Appearance", group: "Omarchy plugins", label: "Plugin border opacity", key: "pluginBorderOpacity", terms: "transparency omarchy" },
    { page: "appearance", pageLabel: "Appearance", group: "Omarchy plugins", label: "Plugin corners", key: "pluginRadius", terms: "radius rounding omarchy" },
    { page: "appearance", pageLabel: "Appearance", group: "Accessibility", label: "High contrast", key: "highContrast", terms: "accessibility opaque borders solid" },
    { page: "appearance", pageLabel: "Appearance", group: "Accessibility", label: "Reduce motion", key: "reducedMotion", terms: "animation accessibility" },

    // Wallpaper
    { page: "wallpaper", pageLabel: "Wallpaper", group: "Library", label: "Wallpaper", key: "wall", terms: "desktop image background picture online wallhaven download topic color colour preview" },
    { page: "wallpaper", pageLabel: "Wallpaper", group: "Folder", label: "Folder", key: "wallDir", terms: "directory pictures" },
    { page: "wallpaper", pageLabel: "Wallpaper", group: "Rotation", label: "Rotate", key: "shuffle", terms: "shuffle slideshow interval" },

    // Bar
    { page: "bar", pageLabel: "Bar & island", group: "Layout", label: "Position", key: "position", terms: "top bottom edge placement" },
    { page: "bar", pageLabel: "Bar & island", group: "Layout", label: "Style", key: "barStyle", terms: "hug floating attached edge shape island clock eiland" },
    { page: "bar", pageLabel: "Bar & island", group: "Layout", label: "Height", key: "barHeight", terms: "size thickness compact classic default roomy custom preset" },
    { page: "bar", pageLabel: "Bar & island", group: "Layout", label: "Edge gap", key: "gap", terms: "margin floating style only" },
    { page: "bar", pageLabel: "Bar & island", group: "Layout", label: "Corner radius", key: "barRadius", terms: "rounding floating style only" },
    { page: "bar", pageLabel: "Bar & island", group: "Beside the clock", label: "What stays beside the clock", key: "islandItems", terms: "island eiland always show hide clock date weather battery volume network wifi bluetooth music unread notifications update reminder shelf icons live information order" },
    { page: "bar", pageLabel: "Bar & island", group: "Island shortcuts and privacy", label: "Hide private details", key: "islandPrivacy", terms: "island private sharing screen recording hide preview" },
    { page: "bar", pageLabel: "Bar & island", group: "Island shortcuts and privacy", label: "Open on hover", key: "islandHoverMs", terms: "island delay mouse click only" },
    { page: "bar", pageLabel: "Bar & island", group: "Island shortcuts and privacy", label: "Next event", key: "islandEventMinutes", terms: "island calendar meeting countdown join" },
    { page: "bar", pageLabel: "Bar & island", group: "Island shortcuts and privacy", label: "Show task progress", key: "islandJobs", terms: "island backups installs shelf jobs" },
    { page: "bar", pageLabel: "Bar & island", group: "For a moment", label: "Show notifications in the island", key: "islandNotices", terms: "island eiland toast message popup banner" },
    { page: "bar", pageLabel: "Bar & island", group: "For a moment", label: "Show volume and brightness in the island", key: "islandLevels", terms: "island eiland osd level sound screen" },
    { page: "bar", pageLabel: "Bar & island", group: "For a moment", label: "Show Spotify tracks in the island", key: "islandTracks", terms: "music song player track artist title skip muziek nummer liedje" },
    { page: "bar", pageLabel: "Bar & island", group: "For a moment", label: "Show devices in the island", key: "islandEvents", terms: "island eiland headphones bluetooth charger power sound output speakers connect" },
    { page: "bar", pageLabel: "Bar & island", group: "For a moment", label: "Screenshots on the shelf", key: "islandShots", terms: "island eiland shelf tray files drop drag screenshot" },
    { page: "bar", pageLabel: "Bar & island", group: "Background", label: "Bar background", key: "barColorMode", terms: "menubar color colour custom black white graphite slate macos hue" },
    { page: "bar", pageLabel: "Bar & island", group: "Behaviour", label: "Auto-hide", key: "autoHide", terms: "hide idle reveal" },
    { page: "bar", pageLabel: "Bar & island", group: "Behaviour", label: "Reserve space", key: "exclusive", terms: "exclusive zone tiled windows" },
    { page: "workspaces", pageLabel: "Workspaces & dock", group: "Dock", label: "Show in all layouts", key: "dock", terms: "dock taskbar pinned running apps launcher bottom floating tiled scrolling" },
    { page: "workspaces", pageLabel: "Workspaces & dock", group: "Dock", label: "Dock auto-hide", key: "dockAutoHide", terms: "dock hide reveal bottom edge" },

    // Bar widgets and their options
    { page: "plugins", pageLabel: "Plugins", group: "Cybex OS plugins", label: "Cybex OS plugins", key: "", terms: "model usage claude codex kimi quota github pull requests issues t3 code hermes agent fusebox remote server ssh widget install" },
    { page: "plugins", pageLabel: "Plugins", group: "Add a plugin", label: "Browse plugins", key: "", terms: "plugins.omarchy.org directory marketplace community find discover website" },
    { page: "plugins", pageLabel: "Plugins", group: "Add a plugin", label: "Source", key: "", terms: "install git url local path add omarchy plugin add command paste trust" },
    { page: "plugins", pageLabel: "Plugins", group: "Installed", label: "Installed plugins", key: "", terms: "enable disable update preview clone remove omarchy manage" },
    { page: "bar", pageLabel: "Bar & island", group: "Widgets", label: "Arrange widgets", key: "", terms: "drag order left center right lane module preview move remove menu notification group grouping status pill separate" },
    { page: "bar", pageLabel: "Bar & island", group: "Widgets", label: "Add widgets", key: "", terms: "tray plugin enable disable remove toggle module clock weather notes battery workspaces media" },
    { page: "bar", pageLabel: "Bar & island", group: "Indicators", label: "Clock-side actions", key: "", terms: "indicator dictate dictation microphone recording ocr scan text clipboard reminder night light do not disturb dnd stay awake idle inhibit order startup duration" },
    { page: "bar", pageLabel: "Bar & island", group: "Notes", label: "AI note titles", key: "", terms: "codex claude model provider effort reasoning generate regenerate privacy" },
    { page: "bar", pageLabel: "Bar & island", group: "Weather", label: "Weather location", key: "", anchor: "weather-location", widget: "weather", terms: "clock city place search country region coordinates latitude longitude forecast" },
    { page: "bar", pageLabel: "Bar & island", group: "Updates", label: "Download updates automatically", key: "", widget: "updates", terms: "background download updates automatic schedule timer nix packages metered power check every interval notify software update finish confirm restart" },
    { page: "bar", pageLabel: "Bar & island", group: "Updates", label: "Install app updates automatically", key: "", widget: "updates", terms: "apps google chrome 1password brave ardia files automatic install background software updates" },
    { page: "bar", pageLabel: "Bar & island", group: "Updates", label: "Update Claude Code and Codex automatically", key: "", widget: "updates", terms: "coding tools automatic install background software updates cli account" },
    { page: "bar", pageLabel: "Bar & island", group: "Updates", label: "Update system packages", key: "", widget: "updates", terms: "nixos packages daily weekly every day week release schedule how often kernel drivers apps software update" },
    { page: "bar", pageLabel: "Bar & island", group: "Updates", label: "Get beta releases", key: "", widget: "updates", terms: "beta stable release channel prerelease early testing preview cybex os version software update" },

    // Control Center (also searchable by its former Drawer name)
    { page: "control", pageLabel: "Control Center", group: "Tiles", label: "Control Center tiles", key: "controlTiles", terms: "drawer switches quick toggles edit add remove reorder dark mode focus night light stay awake screenshot record game mode dictation colour picker" },
    { page: "control", pageLabel: "Control Center", group: "Contents", label: "Control Center contents", key: "", terms: "drawer overview now playing sliders volume brightness tiles updates cpu ram temperature system stats top processes end task manager" },
    { page: "control", pageLabel: "Control Center", group: "Behaviour", label: "Open on hover", key: "drawerHover", terms: "drawer hover switch glyph menu" },
    { page: "control", pageLabel: "Control Center", group: "Behaviour", label: "Width", key: "drawerWidth", terms: "drawer size wide" },
    { page: "control", pageLabel: "Control Center", group: "Button icon", label: "Button icon", key: "controlIcon", terms: "control center logo icon cybexos x nixos snowflake os nerd font glyph menu button prompt terminal" },
    { page: "control", pageLabel: "Control Center", group: "Button icon", label: "Use in terminal prompt", key: "controlIconPrompt", terms: "fish prompt terminal shell icon logo oh-my-posh" },

    // Notifications
    { page: "notifications", pageLabel: "Notifications", group: "Behaviour", label: "Focus", aliases: ["Do Not Disturb"], key: "notifDnd", terms: "dnd silence mute quiet" },
    { page: "notifications", pageLabel: "Notifications", group: "Behaviour", label: "Quiet hours", key: "notifQuiet", terms: "night schedule silence" },
    { page: "notifications", pageLabel: "Notifications", group: "Behaviour", label: "Duration", key: "notifDuration", terms: "toast timeout seconds" },
    { page: "notifications", pageLabel: "Notifications", group: "Behaviour", label: "Position", key: "notifPosition", terms: "toast corner top bottom" },
    { page: "notifications", pageLabel: "Notifications", group: "Style", label: "Density", key: "notifDensity", terms: "compact roomy toast" },
    { page: "notifications", pageLabel: "Notifications", group: "Style", label: "App icons", key: "notifIcons", terms: "sender icon toast" },
    { page: "notifications", pageLabel: "Notifications", group: "Style", label: "Timeout progress", key: "notifProgress", terms: "countdown bar toast" },
    { page: "notifications", pageLabel: "Notifications", group: "Style", label: "Body preview", key: "notifBodyLines", terms: "lines text toast" },

    // Formats, touchpad, night light and power (the old System page)
    { page: "region", pageLabel: "Region & language", group: "Formats", label: "Clock", key: "clock24", terms: "24 12 hour time format" },
    { page: "region", pageLabel: "Region & language", group: "Formats", label: "Temperature", key: "unit", terms: "celsius fahrenheit weather unit" },
    { page: "touchpad", pageLabel: "Touchpad", group: "Touchpad", label: "Scroll speed", key: "scrollFactor", terms: "touchpad mouse wheel input" },
    { page: "displays", pageLabel: "Displays", group: "Night light", label: "Night light", key: "nightLight", terms: "blue light hyprsunset" },
    { page: "displays", pageLabel: "Displays", group: "Night light", label: "Warmth", key: "warmth", terms: "kelvin tint blue light" },
    { page: "power", pageLabel: "Power", group: "Idle", label: "Lock screen", key: "idleLockMins", terms: "timeline idle timeout auto lock hypridle power" },
    { page: "power", pageLabel: "Power", group: "Idle", label: "Screen off", key: "idleScreenOffMins", terms: "timeline idle timeout display dpms blank monitor power" },
    { page: "power", pageLabel: "Power", group: "Idle", label: "Suspend", key: "idleSuspendMins", terms: "timeline idle timeout sleep suspend power" },
    { page: "power", pageLabel: "Power", group: "Idle", label: "Only on battery", key: "idleSuspendBatteryOnly", terms: "idle suspend sleep battery plugged in ac power" },
    { page: "power", pageLabel: "Power", group: "Stay awake", label: "Duration", key: "", terms: "idle inhibit caffeine sleep" },
    { page: "power", pageLabel: "Power", group: "Stay awake", label: "Bar indicator", key: "", terms: "stay awake indicator sign-in widget options" },
    { page: "notifications", pageLabel: "Notifications", group: "On-screen display", label: "Placement", key: "osd", terms: "osd volume brightness popup overlay" },

    // Backup & recovery: backups belong to the cybexos-backup helper, so the
    // rows navigate rather than naming shell.json keys.
    { page: "backup", tab: "backups", pageLabel: "Backup & storage", group: "Backups", label: "Back up personal files", key: "", terms: "backup restic encrypted external drive usb disk ssh sftp server nas home folder copy set up" },
    { page: "backup", tab: "backups", pageLabel: "Backup & storage", group: "Backups", label: "Automatic backups", key: "", terms: "daily schedule timer reminder battery metered" },
    { page: "backup", tab: "backups", pageLabel: "Backup & storage", group: "Backups", label: "Restore files", key: "", terms: "restore recover deleted lost file folder snapshot restored" },
    { page: "backup", tab: "backups", pageLabel: "Backup & storage", group: "Backups", label: "Recovery key", key: "", terms: "backup password keyring encryption key" },
    { page: "backup", tab: "recovery", pageLabel: "Backup & storage", group: "Recovery points", label: "Recovery points", key: "", anchor: "recoveryPoints", terms: "snapshot restore rollback undo update btrfs boot menu grub recovery" },
    { page: "backup", tab: "recovery", pageLabel: "Backup & storage", group: "Recovery points", label: "Factory reset", key: "", terms: "factory reset erase wipe new owner sell give away oem" },

    // About
    { page: "home", pageLabel: "Home", group: "Shell health", label: "Status", key: "", terms: "service deployment journal pid" },
    { page: "home", pageLabel: "Home", group: "Shell health", label: "Last deploy check", key: "", terms: "deploy check refresh health" },
    { page: "home", pageLabel: "Home", group: "Settings file", label: "Settings file", key: "", terms: "json open config shell-settings" },
    { page: "home", pageLabel: "Home", group: "Reset", label: "Reset all settings", key: "", terms: "defaults factory restore" }
];

var ACTIONS = [
    { action: "software-update", label: "Open Updates", crumb: "Software", terms: "software update upgrade check install new version" },
    { action: "system-check", label: "Run the system check", crumb: "Home", page: "home", anchor: "home-checks", terms: "doctor health diagnose problems drivers firmware" },
    { action: "change-password", label: "Change password…", crumb: "Security › Password", page: "security", terms: "passwd login account" },
    { action: "add-fingerprint", label: "Add a fingerprint…", crumb: "Security › Fingerprint", page: "security", terms: "fprint enrol enroll finger reader unlock" },
    { action: "add-shortcut", label: "Add a keyboard shortcut…", crumb: "Keyboard › Shortcuts", page: "keyboard", tab: "shortcuts", anchor: "shortcuts-add", terms: "custom new keybinding hotkey launch app website" },
    { action: "shuffle-wallpaper", label: "Shuffle the wallpaper", crumb: "Wallpaper", terms: "random next background image" },
    { action: "back-up-now", label: "Back up now", crumb: "Backup & storage › Backups", page: "backup", tab: "backups", terms: "backup restic snapshot copy" },
    { action: "welcome", label: "Open the welcome guide", crumb: "Home", terms: "tour setup onboarding getting started" },
    { action: "settings-file", label: "Open the settings file", crumb: "Home", terms: "json config shell.json edit" }
];

// Case-insensitive substring match over the words a user would type. Results
// keep index order — the pages' own order — with label hits ranked above
// hits that only matched hidden search terms. A renamed row lists its former
// names in `aliases`, which rank as labels, so the old name still finds it
// first (Do Not Disturb became Focus in 2026-11).
function search(query, translate) {
    var tr = translate || function(text) { return text; };
    var q = (query || "").trim().toLowerCase();
    if (q === "")
        return [];
    var labelHits = [];
    var termHits = [];
    ROWS.forEach(function(row) {
        var labels = [row.label, row.group, row.pageLabel].concat(row.aliases || []);
        // Follow launcher actions: translated labels plus English aliases.
        var direct = labels.concat(labels.map(function(label) { return tr(label); }))
            .join(" ").toLowerCase().indexOf(q) !== -1;
        if (direct)
            labelHits.push(row);
        else if (row.terms.toLowerCase().indexOf(q) !== -1)
            termHits.push(row);
    });
    return labelHits.concat(termHits);
}

// The palette's actions for a query: label hits, then hidden-term hits.
function searchActions(query, translate) {
    var tr = translate || function(text) { return text; };
    var q = (query || "").trim().toLowerCase();
    if (q === "")
        return [];
    var labelHits = [], termHits = [];
    ACTIONS.forEach(function(entry) {
        if ((entry.label + " " + tr(entry.label) + " " + entry.crumb).toLowerCase().indexOf(q) !== -1)
            labelHits.push(entry);
        else if (entry.terms.toLowerCase().indexOf(q) !== -1)
            termHits.push(entry);
    });
    return labelHits.concat(termHits);
}

var exported = {
    ROWS: ROWS,
    ACTIONS: ACTIONS,
    search: search,
    searchActions: searchActions
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
