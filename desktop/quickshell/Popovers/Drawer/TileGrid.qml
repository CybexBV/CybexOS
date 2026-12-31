pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../../Common"
import "../../Common/ControlTiles.js" as ControlTiles
import "DrawerFormat.js" as DrawerFormat

// The Control Center's tiles (Settings.shownTiles, chosen in Settings). A
// press switches one, or does its one thing. What a tile shows is what is in
// effect, not what was asked for: one backed by a process (Night light, Stay
// awake) turns while it changes and says so when it fails.
Grid {
    id: root

    readonly property var ids: Settings.shownTiles.filter(id => id !== "dictate" || Dictation.available)
    readonly property real cellWidth: (width - columnSpacing * (columns - 1)) / columns
    property real cellHeight: Theme.px(74)
    readonly property string recordingMode: Settings.modOpts.indicators.recordingMode

    width: parent ? parent.width : 0
    columns: 4
    columnSpacing: Theme.px(8)
    rowSpacing: Theme.px(8)

    // A tile at rest is the thinnest tint of the ink there is on a panel, so the
    // ones that are on stand out in both modes.
    function wash(strength) {
        return Qt.rgba(Theme.textHi.r, Theme.textHi.g, Theme.textHi.b, strength);
    }

    function isOn(id) {
        switch (id) {
        case "dark": return Theme.dark;
        case "focus": return Notifs.dnd;
        case "night": return SysInfo.nightLightEffective;
        case "awake": return SysInfo.idleInhibitEffective;
        case "record": return Recorder.active;
        case "game": return GameMode.active;
        case "dictate": return Dictation.busy;
        }
        return false;
    }

    // One tool at a time, once the Control Center is out of its way.
    function tool(command) {
        Popouts.capture(command);
    }

    function press(id, target) {
        switch (id) {
        case "dark":
            Settings.set("themeMode", Theme.dark ? "light" : "dark");
            break;
        case "focus":
            Notifs.setDnd(!Notifs.dnd);
            break;
        case "night":
            // Asking again for what is already asked for retries it.
            if (target === SysInfo.nightLight)
                SysInfo.syncNightLight();
            else
                SysInfo.toggleNightLight();
            break;
        case "awake":
            if (target === SysInfo.idleInhibited)
                SysInfo.syncIdleInhibit();
            else
                SysInfo.toggleIdleInhibited();
            break;
        case "game":
            Quickshell.execDetached([GameMode.helper, "toggle"]);
            break;
        case "screenshot":
            tool(["screenshot", "region"]);
            break;
        case "record":
            if (Recorder.active)
                Recorder.toggle();
            else
                tool([Recorder.script, recordingMode]);
            break;
        case "colour":
            tool(["color-picker"]);
            break;
        case "ocr":
            tool(["screen-ocr"]);
            break;
        case "dictate":
            Popouts.close();
            Dictation.toggle();
            break;
        case "shortcuts":
            Session.toggleKeys();
            break;
        }
    }

    function tileAt(index: int): var {
        return tiles.itemAt(index);
    }

    // A name that needs two lines makes every tile as tall.
    function measure() {
        let tallest = Theme.px(Island.active ? 84 : 74);
        for (let i = 0; i < tiles.count; i++) {
            const item = tileAt(i);
            if (item)
                tallest = Math.max(tallest, item.naturalHeight);
        }
        cellHeight = tallest;
    }

    Repeater {
        id: tiles

        model: ScriptModel {
            values: root.ids
        }

        delegate: Rectangle {
            id: tile

            required property string modelData
            readonly property var kind: ControlTiles.tile(modelData)
            readonly property bool on: root.isOn(modelData)
            readonly property color ink: on ? Island.onAccent : Theme.textHi

            // ---- a switch backed by a process ----
            readonly property bool requested: modelData === "night" ? SysInfo.nightLight
                : modelData === "awake" ? SysInfo.idleInhibited : on
            readonly property bool pending: modelData === "night" ? SysInfo.nightLightPending
                : modelData === "awake" ? SysInfo.idleInhibitPending : false
            readonly property string error: modelData === "night" ? SysInfo.nightLightError
                : modelData === "awake" ? SysInfo.idleInhibitError : ""
            // A failure shows for four seconds, then the tile shows the actual
            // state again. One from before the Control Center opened is no news.
            property bool settled: false
            property bool failureShown: false
            readonly property string phase: DrawerFormat.togglePhase(on, requested, pending, failureShown)
            readonly property bool failing: phase === "failedOn" || phase === "failedOff"
            readonly property string stateText: phase === "turningOn" ? I18n.tr("Turning on…")
                : phase === "turningOff" ? I18n.tr("Turning off…")
                : failing ? I18n.tr("Failed") : ""
            readonly property string explanation: error !== ""
                ? (requested ? I18n.format("Didn't turn on: %1", [error]) : I18n.format("Didn't turn off: %1", [error]))
                : modelData === "focus" ? I18n.tr("Focus: silences notifications") : ""

            readonly property real naturalHeight: mark.height + words.implicitHeight + Theme.px(28)

            function press() {
                root.press(modelData, DrawerFormat.toggleTarget(on, requested, pending));
            }

            Component.onCompleted: {
                settled = true;
                root.measure();
            }
            onNaturalHeightChanged: root.measure()
            onErrorChanged: {
                failureShown = settled && error !== "";
                if (failureShown)
                    failureTimer.restart();
                else
                    failureTimer.stop();
            }

            Timer {
                id: failureTimer
                interval: 4000
                onTriggered: tile.failureShown = false
            }

            objectName: "tile-" + modelData
            width: root.cellWidth
            height: root.cellHeight
            radius: Theme.px(16)
            color: on ? Island.appAccent : root.wash(mouse.containsMouse ? 0.105 : 0.055)
            scale: mouse.pressed && !Theme.reducedMotion ? 0.97 : 1
            activeFocusOnTab: true
            Accessible.role: kind.tool ? Accessible.Button : Accessible.CheckBox
            Accessible.checked: on
            Accessible.name: I18n.tr(kind.label)
            Accessible.description: [stateText, explanation].filter(Boolean).join(". ")
            Accessible.onToggleAction: tile.press()
            Accessible.onPressAction: tile.press()

            Behavior on color {
                ColorAnimation { duration: Theme.chipFadeDuration }
            }
            Behavior on scale {
                NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
            }

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    tile.press();
                    event.accepted = true;
                }
            }

            Rectangle {
                anchors.fill: parent
                anchors.margins: tile.on ? Theme.px(3) : 0
                radius: Theme.concentricRadius(tile.radius, anchors.margins)
                color: "transparent"
                border.width: Theme.focusWidth(tile.activeFocus)
                border.color: tile.on ? Theme.textOnAccent : Theme.focusRing
            }

            Sym {
                id: mark
                x: Island.active ? (parent.width - width) / 2 : Theme.px(11)
                y: Island.active ? (tile.height - words.implicitHeight - height - Theme.px(9)) / 2 : Theme.px(11)
                name: tile.failing ? "error" : tile.pending ? "progress_activity" : tile.kind.glyph
                size: Theme.type(Island.active ? 23 : 20)
                color: tile.failing ? Theme.redText : tile.ink

                RotationAnimator on rotation {
                    running: tile.pending && root.visible && !Theme.reducedMotion
                    from: 0
                    to: 360
                    duration: Theme.turn
                    loops: Animation.Infinite
                    onRunningChanged: if (!running) mark.rotation = 0
                }
            }

            Text {
                id: words
                x: Island.active ? Theme.px(2) : Theme.px(11)
                width: parent.width - Theme.px(Island.active ? 4 : 17)
                horizontalAlignment: Island.active ? Text.AlignHCenter : Text.AlignLeft
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Island.active ? mark.y : Theme.px(9)
                text: tile.failing ? I18n.tr("Failed") : tile.modelData === "record" && tile.on
                    ? Recorder.elapsedLabel : I18n.tr(tile.kind.label)
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                lineHeight: 1
                font.family: Theme.fontMenu
                font.pixelSize: Theme.type(Island.active ? 12 : 12.5)
                font.weight: Theme.weightMedium
                font.features: Theme.tabularNumberFeatures
                color: tile.failing ? Theme.redText : tile.ink
                Accessible.ignored: true
            }

            MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    tile.forceActiveFocus();
                    tile.press();
                }
            }
        }
    }
}
