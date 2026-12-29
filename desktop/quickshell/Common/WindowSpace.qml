pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The strip along the clock's island, kept by Hyprland per workspace instead
// of by the bar for the whole screen (desktop/hypr/window_space.lua). Each
// island says what it wants for its own output; `keeps` says when Hyprland has
// taken it over, and the bar reserves nothing from then on. When it can't, the
// bar goes on reserving the strip as every other style does.
Singleton {
    id: root

    // { "DP-1": { strip, edge, free: [2, 5] } }
    property var wanted: ({})
    property var kept: ({})
    property var told: ({})

    function keeps(output) {
        return kept[output] === true;
    }

    function set(output, value) {
        if (output === "" || JSON.stringify(wanted[output] ?? null) === JSON.stringify(value))
            return;
        const next = Object.assign({}, wanted);
        if (value)
            next[output] = value;
        else
            delete next[output];
        wanted = next;
        // The bar takes the strip back before Hyprland lets go of it.
        if (!value)
            mark(output, false);
        tell();
    }

    function mark(output, value) {
        if (keeps(output) !== value)
            kept = Object.assign({}, kept, { [output]: value });
    }

    function expression(output, value) {
        if (!/^[\w.-]+$/.test(output))
            return "";
        return 'require("window_space").set("' + output + '"' + (value
            ? ", { strip = " + Math.round(value.strip) + ', edge = "' + value.edge + '", free = { '
                + value.free.map(id => Math.round(id)).join(", ") + " } }" : "") + ")";
    }

    property string asked: ""
    function tell() {
        if (teller.running)
            return;
        for (const output of new Set([...Object.keys(wanted), ...Object.keys(told)])) {
            const line = expression(output, wanted[output]);
            if (line === "" || line === told[output])
                continue;
            told[output] = line;
            if (!wanted[output])
                delete told[output];
            asked = output;
            // eval takes no answer; assert() makes a refusal an error.
            teller.command = ["hyprctl", "eval", "assert(" + line + ")"];
            teller.running = true;
            return;
        }
    }

    Process {
        id: teller
        stdout: StdioCollector { id: answer }
        onExited: code => {
            const ok = code === 0 && answer.text.trim() === "ok";
            root.mark(root.asked, ok && root.wanted[root.asked] !== undefined);
            Qt.callLater(root.tell);
        }
    }

    // Hyprland starts afresh with each configuration it reads (shell.qml).
    function compositorReloaded() {
        told = {};
        tell();
    }
}
