pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import "BatteryWarning.js" as Warning

// The battery is nearly empty: an ordinary message at UPower's "low" level,
// and one that stays, also over Focus, at its "critical" level. Each is said
// once until the battery has charged, keeps its numbers true while it is up,
// and goes when the charger goes in. It says what UPower will really do at the
// end, which UPower itself answers: a computer without swap on a disk can't
// keep its memory and turns off.
Singleton {
    id: root

    property string told: ""
    // The message that is up, and which of the two it is.
    property string key: ""
    property string level: ""
    // "PowerOff", "Hibernate", "HybridSleep", "Suspend", "Ignore", or "" until known.
    property string action: ""
    property bool started: false

    readonly property var levels: Warning.levels(settings.text())
    readonly property int percent: Math.round(Battery.percent)
    readonly property bool draining: Battery.isLaptop && !Battery.pluggedIn && percent > 0
    readonly property bool near: draining && percent <= levels.low + 5
    readonly property bool canSave: PowerProfileState.ready && !PowerProfileState.powerSaver
    readonly property string body: near ? Warning.sentences(level, percent, Battery.device ? Battery.device.timeToEmpty : 0, action, levels)
        .map(sentence => I18n.format(sentence[0], sentence[1])).join(" ") : ""

    // Read here, so that whatever changes it is looked at in one go.
    readonly property var reading: ({ laptop: Battery.isLaptop, plugged: Battery.pluggedIn, percent: percent })
    onReadingChanged: Qt.callLater(look)
    onBodyChanged: Qt.callLater(revise)
    onCanSaveChanged: Qt.callLater(revise)
    onNearChanged: if (near) prepare()

    function start() {
        started = true;
        look();
    }

    function prepare() {
        PowerProfileState.ensure();
        if (action === "" && !ask.running)
            ask.running = true;
    }

    function offers() {
        const fine = { id: "fine", text: I18n.tr("Fine for now"), tone: "quiet" };
        return canSave ? [{ id: "save", text: I18n.tr("Save power"), tone: "primary",
            run: () => PowerProfileState.setProfile(PowerProfileState.powerSaverValue) }, fine] : [fine];
    }

    function look() {
        if (!started)
            return;
        const next = Warning.step(told, reading, levels);
        told = next.told;
        if (next.clear || next.raise !== "")
            withdraw();
        if (next.raise === "")
            return;
        level = next.raise;
        const critical = level === "critical";
        key = Notifs.send({ appName: "Battery", summary: I18n.format("%1% left", [percent]), body: body, offers: offers(),
            urgency: critical ? NotificationUrgency.Critical : NotificationUrgency.Normal, through: critical });
    }

    function revise() {
        if (key !== "" && near)
            Notifs.revise(key, { summary: I18n.format("%1% left", [percent]), body: body, offers: offers() });
    }

    function withdraw() {
        if (key !== "")
            Notifs.removeEntry(key);
        key = "";
        level = "";
    }

    FileView {
        id: settings
        path: "/etc/UPower/UPower.conf"
        // A computer without the file has UPower's own levels.
        printErrors: false
        blockLoading: true
    }

    Process {
        id: ask
        command: ["busctl", "--system", "--json=short", "--timeout=10", "call", "org.freedesktop.UPower", "/org/freedesktop/UPower",
            "org.freedesktop.UPower", "GetCriticalAction"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { root.action = JSON.parse(text).data[0]; } catch (error) { root.action = ""; }
            }
        }
    }
}
