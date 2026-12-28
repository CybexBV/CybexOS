pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import ".."

// Sleep, log out, restart and shut down. Sleep acts at once. The others end
// the session, so they are held for a moment while they fill, by the pointer
// or by Return or Space; letting go early changes nothing. For whoever cannot
// hold a button (a screen reader's press), the line under them asks instead.
Column {
    id: root

    // What a finished update waits for: "reboot", "shutdown" or "".
    property string wanted: ""
    // The Cybex OS release it installs, for the sentence that says so.
    property string release: ""
    // The action the line under the buttons asks about, "" while it doesn't.
    property string asking: ""
    readonly property int holdLength: Theme.seconds(0.9)

    width: parent ? parent.width : 0
    spacing: Theme.scaled(5)

    onVisibleChanged: if (!visible) asking = ""

    readonly property var actions: [
        { id: "sleep", glyph: "moon", label: I18n.tr("Sleep"), hold: false },
        { id: "logout", glyph: "logout", label: I18n.tr("Log out"), hold: true },
        { id: "reboot", glyph: "restart_alt", label: I18n.tr("Restart"), hold: true },
        { id: "shutdown", glyph: "power_settings_new", label: I18n.tr("Shut down"), hold: true }
    ]

    function run(action) {
        Popouts.close();
        if (action === "sleep")
            Session.suspend();
        else if (action === "logout")
            Session.logout();
        else if (action === "shutdown")
            Session.shutdown();
        else if (action === "reboot")
            Session.reboot();
    }

    function ask(action) {
        asking = action;
        Qt.callLater(() => {
            if (root.asking !== "")
                cancel.forceActiveFocus();
        });
    }

    // Escape answers the question first (DrawerPopover.handleEscape).
    function dismiss() {
        if (asking === "")
            return false;
        asking = "";
        return true;
    }

    Row {
        id: row
        width: parent.width
        spacing: Theme.scaled(5)

        Repeater {
            model: root.actions

            delegate: Rectangle {
                id: action

                required property var modelData
                readonly property bool next: root.wanted === modelData.id
                property bool holding: false
                property real filled: 0

                objectName: "session-" + modelData.id
                width: (row.width - row.spacing * 3) / 4
                height: Math.max(Theme.scaled(66), content.implicitHeight + Theme.scaled(22))
                radius: Theme.controlMarkRadius
                color: actionMouse.containsMouse ? Theme.controlTileHover : Theme.controlTile
                border.width: activeFocus && Theme.focusVisible ? Theme.focusRingWidth : next ? 2 : 0
                border.color: activeFocus && Theme.focusVisible ? Theme.focusRing : Theme.accent
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: modelData.label
                Accessible.description: modelData.hold ? I18n.tr("Hold to confirm") : ""
                Accessible.onPressAction: modelData.hold ? root.ask(modelData.id) : root.run(modelData.id)

                function hold() {
                    if (holding)
                        return;
                    if (!modelData.hold) {
                        root.run(modelData.id);
                        return;
                    }
                    root.asking = "";
                    holding = true;
                }

                function release() {
                    holding = false;
                }

                onActiveFocusChanged: if (!activeFocus) release()
                onVisibleChanged: if (!visible) release()

                states: State {
                    when: action.holding
                    PropertyChanges { action.filled: 1 }
                }
                transitions: [
                    Transition {
                        to: ""
                        NumberAnimation { property: "filled"; duration: Theme.quick }
                    },
                    Transition {
                        NumberAnimation { property: "filled"; duration: root.holdLength }
                    }
                ]
                onFilledChanged: {
                    if (filled >= 1 && holding) {
                        holding = false;
                        root.run(modelData.id);
                    }
                }

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                        if (!event.isAutoRepeat)
                            action.hold();
                        event.accepted = true;
                    }
                }
                Keys.onReleased: event => {
                    if (!event.isAutoRepeat && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                            || event.key === Qt.Key_Space)) {
                        action.release();
                        event.accepted = true;
                    }
                }

                Item {
                    width: Math.round(parent.width * action.filled)
                    height: parent.height
                    clip: true

                    Rectangle {
                        width: action.width
                        height: action.height
                        radius: action.radius
                        color: "#cf3540"
                    }
                }

                Column {
                    id: content
                    anchors.centerIn: parent
                    width: parent.width - Theme.scaled(6)
                    spacing: Theme.scaled(6)

                    Sym {
                        anchors.horizontalCenter: parent.horizontalCenter
                        name: action.modelData.glyph
                        size: Theme.scaled(18, Theme.typeScale)
                        color: action.filled > 0.5 ? "#ffffff" : Theme.textMid
                    }

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: action.modelData.label
                        elide: Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        font.weight: Theme.weightSemibold
                        color: action.filled > 0.5 ? "#ffffff" : Theme.textHi
                        Accessible.ignored: true
                    }
                }

                MouseArea {
                    id: actionMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    // Sleep waits for the click; the rest start filling at
                    // the press.
                    onPressed: {
                        action.forceActiveFocus();
                        if (action.modelData.hold)
                            action.hold();
                    }
                    onClicked: if (!action.modelData.hold) action.hold()
                    onReleased: action.release()
                    onCanceled: action.release()
                    onExited: action.release()
                }
            }
        }
    }

    Item {
        width: parent.width
        height: Math.max(hint.implicitHeight + Theme.scaled(8), root.asking !== "" ? Theme.inlineActionHeight : 0)

        Text {
            id: hint
            objectName: "sessionHint"
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(6)
            anchors.right: answers.visible ? answers.left : parent.right
            anchors.rightMargin: Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter
            wrapMode: Text.Wrap
            text: root.asking === "logout" ? I18n.tr("Log out? Unsaved work may be lost.")
                : root.asking === "reboot" ? I18n.tr("Restart now?")
                : root.asking === "shutdown" ? I18n.tr("Shut down now?")
                : root.wanted === "shutdown" ? I18n.tr("Hold Shut down to finish the update.")
                : root.wanted === "reboot" ? (root.release !== ""
                    ? I18n.format("Hold Restart to install Cybex OS %1.", [root.release])
                    : I18n.tr("Hold Restart to finish the update."))
                : I18n.tr("Press and hold Log out, Restart or Shut down.")
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: root.asking !== "" ? Theme.textHi : Theme.textMid
            Accessible.role: root.asking !== "" ? Accessible.AlertMessage : Accessible.StaticText
            Accessible.name: text
        }

        Row {
            id: answers
            visible: root.asking !== ""
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(2)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(5)

            ActionButton {
                id: cancel
                objectName: "sessionCancel"
                label: I18n.tr("Cancel")
                tint: Theme.textHi
                onTriggered: root.asking = ""
            }
            ActionButton {
                objectName: "sessionConfirm"
                label: root.asking === "logout" ? I18n.tr("Log out")
                    : root.asking === "shutdown" ? I18n.tr("Shut down") : I18n.tr("Restart")
                fill: Theme.redBg
                tint: Theme.redText
                onTriggered: root.run(root.asking)
            }
        }
    }
}
