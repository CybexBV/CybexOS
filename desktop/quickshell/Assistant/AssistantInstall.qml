pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Popovers"
import "../Software" as SoftwareUi

// An app the person approved on its review card (AssistantApproval), once
// Install was pressed: one entry of a turn's `installs`
// (desktop/assistant/cybexos_assistant/desktop_tools.py). It follows the
// install through Software's own Flathub worker:
//
// - installing: the app and a running meter;
// - failed: why, in Flathub's words, and Try again when that can help;
// - done: where it came from, with Undo and Open <name>;
// - removing / undone: Undo at work, then that it is gone.
//
// Open starts the installed app as Software does; Undo removes it through
// the change log, the same Undo as Settings → Assistant → Changes; Try
// again installs the same app again (`app.retry`), without asking the agent.
AssistantTile {
    id: root

    // One entry of turn.installs, and the turn it belongs to (for Try again).
    property var install: ({})
    property string turnId: ""
    readonly property var app: install && install.app ? install.app : ({})
    readonly property string appName: app.name || app.id || ""
    readonly property string stage: install && install.state ? install.state : ""
    readonly property bool busy: stage === "installing" || stage === "removing"
    // A button's request is on its way; the next update shows what it did.
    property bool sent: false

    objectName: "assistantInstallCard"
    visible: stage !== ""
    height: visible ? implicitHeight : 0
    topInset: Theme.scaled(6)
    spacing: Theme.scaled(4)

    onStageChanged: sent = false

    function retry() {
        if (sent)
            return;
        Assistant.focusRequested = true;
        sent = true;
        Assistant.request("app.retry", { turn: root.turnId, id: root.install.id }, (result, error) => {
            if (error) {
                if (root)
                    root.sent = false;
                Assistant.notice = error.message;
            }
        });
    }

    function undo() {
        if (sent || !install.change)
            return;
        Assistant.focusRequested = true;
        sent = true;
        Assistant.undoChanges([install.change], () => { if (root) root.sent = false; });
    }

    function open() {
        // The desktop entry Flatpak exported for it, else `flatpak run`.
        if (Software.launchFlathub(install.desktop || app.id, appName))
            Assistant.closeBox();
    }

    function title() {
        switch (stage) {
        case "installing": return I18n.format("Installing %1…", [appName]);
        case "failed": return I18n.format("Couldn't install %1", [appName]);
        case "done": return I18n.format("%1 is ready", [appName]);
        case "removing": return I18n.format("Removing %1…", [appName]);
        case "undone": return I18n.format("%1 removed", [appName]);
        default: return appName;
        }
    }

    AssistantFact {
        objectName: "assistantInstallTitle"
        label: root.title()
        detail: root.stage === "done" ? I18n.tr("Installed for you from Flathub") : ""
        height: Math.max(implicitHeight, Theme.scaled(49))

        lead: SoftwareUi.AppIcon {
            anchors.centerIn: parent
            url: root.app.icon || ""
            name: root.appName
            size: Theme.scaled(36)
        }

        PanelButton {
            objectName: "assistantInstallUndo"
            visible: root.stage === "done" && root.install.undoable === true
            enabled: !root.sent
            label: I18n.tr("Undo")
            accessibleName: I18n.tr("Undo") + ": " + root.appName
            onTriggered: root.undo()
        }

        PanelButton {
            objectName: "assistantInstallOpen"
            visible: root.stage === "done"
            primary: true
            label: I18n.format("Open %1", [root.appName])
            onTriggered: root.open()
        }

        PanelButton {
            objectName: "assistantInstallRetry"
            visible: root.stage === "failed" && root.install.retry === true
            enabled: !root.sent
            primary: true
            label: I18n.tr("Try again")
            accessibleName: I18n.tr("Try again") + ": " + I18n.format("Install %1", [root.appName])
            onTriggered: root.retry()
        }
    }

    // There is no percentage to show: Flatpak's worker reports only that it
    // runs, so the meter moves without one.
    Rectangle {
        objectName: "assistantInstallMeter"
        width: parent.width
        height: Theme.scaled(5)
        visible: root.busy
        radius: height / 2
        color: Theme.controlWell
        clip: true

        Rectangle {
            id: sweep
            width: parent.width * 0.3
            height: parent.height
            radius: height / 2
            color: Theme.accent
            x: Theme.reducedMotion ? (parent.width - width) / 2 : -width

            NumberAnimation on x {
                running: root.busy && root.visible && !Theme.reducedMotion
                loops: Animation.Infinite
                from: -sweep.width
                to: sweep.parent.width
                duration: Theme.sweep
                easing.type: Easing.InOutQuad
            }
        }
    }

    // Why it failed, or why Undo could not remove it: Flathub's own words.
    Text {
        objectName: "assistantInstallError"
        width: parent.width
        visible: text !== ""
        bottomPadding: Theme.scaled(5)
        text: root.stage === "failed" ? (root.install.error || "")
            : root.stage === "done" ? (root.install.undoError || "") : ""
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        color: root.stage === "failed" ? Theme.textMid : Theme.amber
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.control
    }

    Item {
        width: 1
        height: Theme.scaled(4)
        visible: root.busy
    }
}
