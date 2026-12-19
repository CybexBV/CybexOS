// The installation's base operating system and what it can do, read from
// /etc/cybexos/release.json exactly as lifecycle/cybexos/paths.py reads it.
// A missing, unreadable or unknown base is NixOS with NixOS's capabilities,
// so every NixOS machine (and every test without a release file) behaves as
// it always has. No Qt APIs, so Node can test it.

var BASES = ["nixos", "arch"];

var NIXOS_CAPABILITIES = {
    immediateRegion: false,
    separateUpdateSources: true,
    rebootRequiredForUpdates: false,
    supportsRepoRebuildHold: false,
    supportsPrebuiltHold: true,
    immediateMaintenancePolicy: false,
    configModel: "nixos"
};

var ARCH_CAPABILITIES = {
    immediateRegion: true,
    separateUpdateSources: false,
    rebootRequiredForUpdates: true,
    supportsRepoRebuildHold: true,
    supportsPrebuiltHold: false,
    immediateMaintenancePolicy: true,
    configModel: "arch"
};

// Names people read, and where each base keeps the machine's own settings.
var LABELS = { nixos: "NixOS", arch: "Arch Linux" };
var MACHINE_CONFIG = { nixos: "/etc/nixos", arch: "/etc/cybexos/machine.json" };
// Cybex OS's shared, read-only files (Software's catalogue, Whiz's sounds):
// the selected NixOS system's profile, or what pacman installed on Arch.
var SHARE_DIR = { nixos: "/run/current-system/sw/share/cybexos", arch: "/usr/share/cybexos" };

// The release record as an object; anything else reads as none.
function parse(text) {
    try {
        var value = JSON.parse(String(text || ""));
        return value && typeof value === "object" && !(Array.isArray(value) || value instanceof Array) ? value : {};
    } catch (error) {
        return {};
    }
}

function base(release) {
    var value = (release || {}).base;
    return BASES.indexOf(value) >= 0 ? value : "nixos";
}

// The base's defaults, with every declared value of the same type taking
// precedence (paths.capabilities): a release can narrow or extend them, never
// turn a flag into something else.
function capabilities(release) {
    var resolved = base(release);
    var defaults = resolved === "arch" ? ARCH_CAPABILITIES : NIXOS_CAPABILITIES;
    var result = {};
    for (var key in defaults)
        result[key] = defaults[key];
    var declared = (release || {}).capabilities;
    if (declared && typeof declared === "object" && !(Array.isArray(declared) || declared instanceof Array)) {
        for (var name in declared) {
            var value = declared[name];
            if (name in defaults) {
                if (typeof value === typeof defaults[name])
                    result[name] = value;
            } else if (["boolean", "string", "number"].indexOf(typeof value) >= 0) {
                result[name] = value;
            }
        }
    }
    return result;
}

function label(value) {
    return LABELS[value] || LABELS.nixos;
}

function machineConfig(value) {
    return MACHINE_CONFIG[value] || MACHINE_CONFIG.nixos;
}

function shareDir(value) {
    return SHARE_DIR[value] || SHARE_DIR.nixos;
}

if (typeof module !== "undefined")
    module.exports = { BASES: BASES, NIXOS_CAPABILITIES: NIXOS_CAPABILITIES, ARCH_CAPABILITIES: ARCH_CAPABILITIES,
        LABELS: LABELS, MACHINE_CONFIG: MACHINE_CONFIG, SHARE_DIR: SHARE_DIR, parse: parse, base: base,
        capabilities: capabilities, label: label, machineConfig: machineConfig, shareDir: shareDir };
