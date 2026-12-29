pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"

// Sleep, log out, restart and shut down. Sleep acts at once. Log out and
// Restart ask first, in their own row. Shutting down is held for a moment
// while the button fills, by the pointer or by Return or Space; letting go
// early changes nothing. For whoever cannot hold a button (a screen reader's
// press) it asks as well.
Column {
    id: root

    // What a finished update waits for: "reboot", "shutdown" or "".
    property string wanted: ""
    // The Cybex OS release it installs, for the line that says so.
    property string release: ""
    // The action being asked about, "" while none is.
    property string asking: ""
    readonly property int holdLength: Theme.seconds(0.9)
    readonly property string updateNote: wanted === "" ? ""
        : release !== "" ? I18n.format("Finishes the update to Cybex OS %1", [release]) : I18n.tr("Finishes the update")

    width: parent ? parent.width : 0

    onVisibleChanged: if (!visible) asking = ""

    function run(action) {
        asking = "";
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

    PanelRow {
        objectName: "session-sleep"
        glyph: "bedtime"
        label: I18n.tr("Sleep")
        onPressed: root.run("sleep")
    }
    PanelRow {
        objectName: "session-logout"
        glyph: "logout"
        label: I18n.tr("Log out")
        selected: root.asking === "logout"
        ticked: false
        onPressed: root.ask("logout")
    }
    PanelRow {
        objectName: "session-reboot"
        glyph: "restart_alt"
        label: I18n.tr("Restart")
        note: root.wanted === "reboot" ? root.updateNote : ""
        selected: root.asking === "reboot"
        ticked: false
        onPressed: root.ask("reboot")
    }

    // ---- the question ---------------------------------------------------------
    Column {
        visible: root.asking !== ""
        width: parent.width
        topPadding: Theme.px(12)
        spacing: Theme.px(12)

        Text {
            objectName: "sessionQuestion"
            width: parent.width
            wrapMode: Text.Wrap
            text: root.asking === "logout" ? I18n.tr("Log out? Unsaved work may be lost.")
                : root.asking === "shutdown" ? I18n.tr("Shut down now? Your open apps are asked to close first.")
                : I18n.tr("Restart now? Your open apps are asked to close first.")
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            color: Theme.textHi
            Accessible.role: Accessible.AlertMessage
            Accessible.name: text
        }

        Row {
            spacing: Theme.px(8)

            PanelButton {
                objectName: "sessionConfirm"
                main: true
                label: root.asking === "logout" ? I18n.tr("Log out")
                    : root.asking === "shutdown" ? I18n.tr("Shut down") : I18n.tr("Restart")
                onClicked: root.run(root.asking)
            }
            PanelButton {
                id: cancel
                objectName: "sessionCancel"
                label: I18n.tr("Cancel")
                onClicked: root.asking = ""
            }
        }
    }

    Item { width: 1; height: Theme.px(14) }

    // ---- shut down -------------------------------------------------------------
    Rectangle {
        id: shutdown

        property bool holding: false
        property real filled: 0

        objectName: "session-shutdown"
        width: parent.width
        height: Theme.px(50)
        radius: height / 2
        color: "#8a1127"
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: I18n.tr("Shut down")
        Accessible.description: I18n.tr("Hold to confirm")
        Accessible.onPressAction: root.ask("shutdown")

        function hold() {
            root.asking = "";
            holding = true;
        }

        function release() {
            holding = false;
        }

        onActiveFocusChanged: if (!activeFocus) release()
        onVisibleChanged: if (!visible) release()

        states: State {
            when: shutdown.holding
            PropertyChanges { shutdown.filled: 1 }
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
                root.run("shutdown");
            }
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                if (!event.isAutoRepeat)
                    shutdown.hold();
                event.accepted = true;
            }
        }
        Keys.onReleased: event => {
            if (!event.isAutoRepeat && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Space)) {
                shutdown.release();
                event.accepted = true;
            }
        }

        // What has been held so far, in the brand's own red.
        Item {
            width: Math.round(parent.width * shutdown.filled)
            height: parent.height
            clip: true

            Rectangle {
                width: shutdown.width
                height: shutdown.height
                radius: shutdown.radius
                color: "#dc1e37"
            }
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: -(Theme.focusRingWidth + 1)
            radius: height / 2
            color: "transparent"
            border.width: Theme.focusWidth(shutdown.activeFocus)
            border.color: Theme.focusRing
        }

        Row {
            anchors.centerIn: parent
            spacing: Theme.px(9)

            Sym {
                anchors.verticalCenter: parent.verticalCenter
                name: "power_settings_new"
                size: Theme.type(18)
                color: "#ffffff"
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.tr("Hold to shut down")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightMedium
                color: "#ffffff"
                Accessible.ignored: true
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onPressed: {
                shutdown.forceActiveFocus();
                shutdown.hold();
            }
            onReleased: shutdown.release()
            onCanceled: shutdown.release()
            onExited: shutdown.release()
        }
    }

    Text {
        visible: root.wanted === "shutdown"
        width: parent.width
        topPadding: Theme.px(10)
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: root.updateNote
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: Theme.textMid
    }
}
