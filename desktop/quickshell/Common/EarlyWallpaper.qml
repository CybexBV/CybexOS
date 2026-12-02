pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The early wallpaper (desktop/hypr/early_wallpaper.lua): swaybg showing the
// wallpaper from Hyprland's first frames on, before this shell has loaded.
// Its marker in the runtime directory names its process and the compositor
// that started it.
//
// While it is underneath, each wallpaper window draws nothing until its own
// picture is ready (shell.qml): a frame of flat colour would flash over the
// same picture. Once every wallpaper window has put on screen what it draws,
// the early wallpaper is stopped. A shell started later in the same session
// (a restart, Retry desktop after safe mode) finds it gone and draws as it
// always did. The safe-mode shell never stops it, so the wallpaper stays
// behind the recovery bar.
Singleton {
    id: root

    readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || ""
    readonly property string markerPath: runtimeDir !== ""
        ? runtimeDir + "/cybexos/early-wallpaper" : ""
    readonly property string instance: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || ""
    // The early wallpaper's process, or 0 once it has gone or when this
    // compositor started none.
    property int pid: 0
    readonly property bool underneath: pid > 0
    // Wallpaper windows that are still to show their first picture over it.
    property int waiting: 0
    property bool shown: false
    property bool rechecked: false

    // Stops the process only while the marker still names it, for this
    // compositor, and it is still swaybg (its Nix wrapper execs the real
    // binary, .swaybg-wrapped): a process number seconds old is not trusted
    // on its own.
    readonly property string stopScript: 'pid=$1 instance=$2 marker=$3
read -r named started < "$marker" || exit 0
[ "$named" = "$pid" ] && [ "$started" = "$instance" ] || exit 0
rm -f -- "$marker"
case $(cat "/proc/$pid/comm" 2>/dev/null) in
  swaybg|.swaybg-wrapped) kill -- "$pid" ;;
esac'

    // The process number the marker names for this compositor, or 0.
    function parse(text) {
        const fields = String(text || "").trim().split(/\s+/);
        if (fields.length !== 2 || instance === "" || fields[1] !== instance
                || !/^[1-9][0-9]{0,9}$/.test(fields[0]))
            return 0;
        return Number(fields[0]);
    }

    // A wallpaper window about to draw its first picture: true when it is
    // to wait for it over the early wallpaper, and then calls shown().
    function hold() {
        if (!underneath)
            return false;
        waiting++;
        return true;
    }

    // A window has put its first frame with what it draws on screen, or one
    // that held went before it could.
    function shownBy(held) {
        if (held)
            waiting = Math.max(0, waiting - 1);
        shown = true;
        settle();
    }

    function dropped(held) {
        if (!held)
            return;
        waiting = Math.max(0, waiting - 1);
        settle();
    }

    function settle() {
        if (waiting > 0 || !shown)
            return;
        // A marker written after this shell started (Hyprland writes it
        // first thing, so this is only a safeguard): read it once more, so
        // the early wallpaper never stays under the shell's for the session.
        if (!underneath && !rechecked && markerPath !== "") {
            rechecked = true;
            marker.reload();
        }
        if (!underneath)
            return;
        stopper.command = ["sh", "-c", stopScript, "sh", String(pid), instance, markerPath];
        pid = 0;
        stopper.running = true;
    }

    FileView {
        id: marker
        path: root.markerPath
        blockLoading: true
        printErrors: false
        onLoaded: root.pid = root.parse(text())
        onLoadFailed: root.pid = 0
    }

    Process {
        id: stopper
    }

    // The marker is read before the first wallpaper window asks hold(): the
    // windows' first frames depend on it. text() is the blocking read; it
    // reports loaded or loadFailed before it returns (as Settings does).
    Component.onCompleted: {
        if (markerPath === "")
            return;
        const text = marker.text();
        if (marker.loaded)
            pid = parse(text);
    }
}
