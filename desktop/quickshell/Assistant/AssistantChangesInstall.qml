pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Software" as SoftwareUi

// An app the person approved on its review card (AssistantApproval), once
// Install was pressed: one entry of a turn's `installs`
// (desktop/assistant/cybexos_assistant/desktop_tools.py). It follows the
// install through Software's own Flathub worker:
//
// - installing: the app, "Installing <name>…" and a running meter;
// - failed: why, in Flathub's words, and Try again when that can help;
// - done: "<name> is ready", with Undo, Done and Open <name>;
// - removing / undone: Undo at work, then "<name> removed".
//
// Open starts the installed app as Software does; Undo removes it through
// the change log, the same Undo as Settings → Assistant → Changes; Try
// again installs the same app again (`app.retry`), without asking the agent.
Rectangle {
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

    property bool flat: false
    property bool offerAside: false
    signal askAside()
    signal dismissed()

    objectName: "assistantInstallCard"
    visible: stage !== ""
    implicitHeight: visible ? column.implicitHeight + Theme.scaled(24) : 0
    radius: Theme.assistantBlockRadius
    color: flat ? "transparent" : Theme.cardFill
    border.width: flat ? 0 : 1
    border.color: stage === "failed" ? Theme.amberBorder : Theme.hairline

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
            dismiss();
    }

    function dismiss() {
        dismissed();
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

    Column {
        id: column
        x: Theme.scaled(12)
        y: Theme.scaled(12)
        width: parent.width - Theme.scaled(24)
        spacing: Theme.scaled(12)

        Item {
            width: parent.width
            implicitHeight: Math.max(icon.height, lines.implicitHeight)

            SoftwareUi.AppIcon {
                id: icon
                anchors.verticalCenter: parent.verticalCenter
                url: root.app.icon || ""
                name: root.appName
                size: Theme.scaled(root.stage === "done" || root.stage === "failed" ? 40 : 32)
            }

            Column {
                id: lines
                anchors.left: icon.right
                anchors.leftMargin: Theme.scaled(12)
                anchors.right: askButton.visible ? askButton.left : hideButton.visible ? hideButton.left : parent.right
                anchors.rightMargin: hideButton.visible ? Theme.scaled(8) : 0
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.scaled(6)

                Text {
                    objectName: "assistantInstallTitle"
                    width: parent.width
                    text: root.title()
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: root.stage === "undone" ? Theme.textMid : Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: root.busy || root.stage === "undone" ? Theme.typography.secondary
                        : Theme.typography.heading
                    font.weight: root.busy || root.stage === "undone" ? Theme.weightMedium : Theme.weightSemibold
                }

                // There is no percentage to show: Flatpak's worker reports
                // only that it runs, so the meter moves without one.
                Rectangle {
                    objectName: "assistantInstallMeter"
                    width: parent.width
                    height: Theme.scaled(3)
                    visible: root.busy
                    radius: height / 2
                    color: Theme.hairline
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

                Row {
                    visible: root.stage === "done"
                    spacing: Theme.scaled(5)

                    Sym {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "circle-check"
                        size: Theme.iconSmall
                        color: Theme.ok
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.tr("Installed for you from Flathub")
                        color: Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                    }
                }
            }

            AssistantButton {
                id: askButton
                objectName: "assistantInstallAside"
                anchors.right: hideButton.left
                anchors.verticalCenter: parent.verticalCenter
                visible: root.offerAside
                glyph: "add"
                accessibleName: I18n.tr("Ask another question")
                color: "transparent"
                onTriggered: root.askAside()
            }

            // The install goes on with the panel closed; the menu bar shows it.
            AssistantButton {
                id: hideButton
                objectName: "assistantInstallMinimise"
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                visible: root.busy
                glyph: "minus"
                accessibleName: I18n.tr("Move to menu bar")
                controlHeight: Theme.scaled(28)
                color: "transparent"
                onTriggered: root.dismiss()
            }
        }

        Text {
            visible: root.busy && Assistant.appOnly
            width: parent.width
            text: I18n.tr("You can ask another question when Software finishes.")
            wrapMode: Text.Wrap
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
        }

        // Why it failed, or why Undo could not remove it: Flathub's own words.
        Text {
            objectName: "assistantInstallError"
            width: parent.width
            visible: text !== ""
            text: root.stage === "failed" ? (root.install.error || "")
                : root.stage === "done" ? (root.install.undoError || "") : ""
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: root.stage === "failed" ? Theme.textHi : Theme.amber
            font.family: Theme.fontMenu
            font.pixelSize: root.stage === "failed" ? Theme.typography.primary : Theme.typography.metadata
        }

        Item {
            width: parent.width
            visible: root.stage === "failed" || root.stage === "done"
            implicitHeight: Math.max(leftActions.implicitHeight, rightActions.implicitHeight)

            Row {
                id: leftActions
                anchors.left: parent.left
                anchors.leftMargin: -Theme.scaled(6)
                anchors.verticalCenter: parent.verticalCenter

                AssistantButton {
                    objectName: "assistantInstallUndo"
                    visible: root.stage === "done" && root.install.undoable === true
                    enabled: !root.sent
                    glyph: "arrow-back-up"
                    label: I18n.tr("Undo")
                    accessibleName: I18n.tr("Undo") + ": " + root.appName
                    color: "transparent"
                    onTriggered: root.undo()
                }

                AssistantButton {
                    visible: root.stage === "failed"
                    label: I18n.tr("Close")
                    color: "transparent"
                    onTriggered: root.dismiss()
                }
            }

            Row {
                id: rightActions
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.scaled(6)

                AssistantButton {
                    visible: root.stage === "done"
                    label: I18n.tr("Done")
                    color: "transparent"
                    onTriggered: root.dismiss()
                }

                AssistantButton {
                    objectName: "assistantInstallOpen"
                    visible: root.stage === "done"
                    primary: true
                    label: I18n.format("Open %1", [root.appName])
                    onTriggered: root.open()
                }

                AssistantButton {
                    objectName: "assistantInstallRetry"
                    visible: root.stage === "failed" && root.install.retry === true
                    enabled: !root.sent
                    primary: true
                    glyph: "refresh"
                    label: I18n.tr("Try again")
                    accessibleName: I18n.tr("Try again") + ": " + I18n.format("Install %1", [root.appName])
                    onTriggered: root.retry()
                }
            }
        }
    }
}
