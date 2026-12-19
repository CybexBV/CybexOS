pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "OsBaseHelpers.js" as Helpers

// Which base this Cybex OS runs on (NixOS or Arch Linux) and what it can do,
// from /etc/cybexos/release.json (OsBaseHelpers.js). Views that word or
// route something differently per base read it here; NixOS stays the
// default whenever the record is missing, so NixOS machines never change.
Singleton {
    id: root

    property var release: ({})
    readonly property string base: Helpers.base(release)
    readonly property bool arch: base === "arch"
    readonly property var capabilities: Helpers.capabilities(release)
    // "NixOS" or "Arch Linux": a product name, never translated.
    readonly property string label: Helpers.label(base)
    // Where the machine's own settings live: /etc/nixos or machine.json.
    readonly property string machineConfig: Helpers.machineConfig(base)
    // Cybex OS's shared files: /run/current-system/sw/share/cybexos on NixOS,
    // /usr/share/cybexos on Arch Linux.
    readonly property string shareDir: Helpers.shareDir(base)

    // Read once, before the first view asks. Silent: a missing record is
    // the live ISO and source previews' normal case, and the activation
    // health check rejects a shell whose journal shows file errors.
    FileView {
        path: Quickshell.env("CYBEXOS_RELEASE_FILE") || "/etc/cybexos/release.json"
        printErrors: false
        blockLoading: true
        onLoaded: root.release = Helpers.parse(text())
        onLoadFailed: root.release = ({})
    }
}
