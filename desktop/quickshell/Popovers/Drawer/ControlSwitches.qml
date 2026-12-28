pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../../Common"
import "../../Common/ControlTiles.js" as ControlTiles
import "DrawerFormat.js" as DrawerFormat

// The Control Center's switches (Settings.controlTiles). A press on a tile
// switches it; the chevron of one with choices of its own (for how long, how
// warm) opens those under the row. What a tile shows is what is in effect,
// not what was asked for: one backed by a process (Night light, Stay awake)
// turns while it changes and says so when it fails.
//
// While `editing`, a press takes hold of a tile instead: it moves with the
// pointer or the arrow keys, and its − (or Delete) takes it off.
Item {
    id: root

    property bool editing: false
    property string openTray: ""
    signal trayRequested(string name)

    readonly property var ids: Settings.controlTiles.filter(id => available(id))
    readonly property int columns: width < Theme.scaled(330) ? 3 : 4
    readonly property real cellWidth: (width - Theme.controlGap * (columns - 1)) / columns
    property real cellHeight: Theme.scaled(78)
    readonly property string recordingMode: Settings.modOpts.indicators.recordingMode

    width: parent ? parent.width : 0
    implicitHeight: ids.length === 0 ? 0
        : Math.ceil(ids.length / columns) * (cellHeight + Theme.controlGap) - Theme.controlGap
    height: implicitHeight

    function available(id) {
        return id !== "dictate" || Dictation.available;
    }

    function clock(ms) {
        return Qt.formatTime(new Date(ms), Settings.timeFormat);
    }

    function isOn(id) {
        switch (id) {
        case "dark": return Theme.dark;
        case "focus": return Notifs.dnd;
        case "night": return SysInfo.nightLightEffective || SysInfo.nightLightWaiting;
        case "awake": return SysInfo.idleInhibitEffective;
        case "record": return Recorder.active;
        case "game": return GameMode.active;
        case "dictate": return Dictation.busy;
        }
        return false;
    }

    // The one line under the name.
    function status(id, on) {
        switch (id) {
        case "focus": return !on ? I18n.tr("Off") : Settings.notifDndUntilMs > 0
            ? I18n.format("Until %1", [clock(Settings.notifDndUntilMs)]) : I18n.tr("On");
        case "night": return on ? SysInfo.nightLightStatus : I18n.tr("Off");
        case "awake": return !on ? I18n.tr("Off") : Settings.idleInhibitUntilMs > 0
            ? I18n.format("Until %1", [clock(Settings.idleInhibitUntilMs)])
            : SysInfo.idleInhibitMode === "unplugged" ? I18n.tr("Until unplugged") : I18n.tr("On");
        case "record": return on ? Recorder.elapsedLabel : recordingMode === "window" ? I18n.tr("A window")
            : recordingMode === "screen" ? I18n.tr("The screen") : I18n.tr("An area");
        case "screenshot": return I18n.tr("An area");
        case "dictate": return I18n.tr("Into any app");
        case "colour": return I18n.tr("Copies its code");
        case "ocr": return I18n.tr("From the screen");
        case "shortcuts": return I18n.tr("See them all");
        }
        return on ? I18n.tr("On") : I18n.tr("Off");
    }

    // One tool at a time, once the Control Center is out of its way.
    function tool(command) {
        Popouts.close();
        CaptureStudio.runCapture(command);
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

    function measure() {
        let tallest = Theme.scaled(78);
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
            required property int index
            readonly property var kind: ControlTiles.tile(modelData)
            readonly property color tint: kind.colour
            readonly property bool on: root.isOn(modelData)
            readonly property bool open: root.openTray === modelData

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
            readonly property string statusText: phase === "turningOn" ? I18n.tr("Turning on…")
                : phase === "turningOff" ? I18n.tr("Turning off…")
                : failing ? I18n.tr("Failed") : root.status(modelData, on)
            readonly property string explanation: error !== ""
                ? (requested ? I18n.format("Didn't turn on: %1", [error]) : I18n.format("Didn't turn off: %1", [error]))
                : ""

            readonly property real naturalHeight: mark.height + words.implicitHeight + Theme.scaled(24)

            // ---- moving it ----
            property bool held: false
            property point grab: Qt.point(0, 0)
            property point at: Qt.point(0, 0)
            readonly property real slotX: index % root.columns * (root.cellWidth + Theme.controlGap)
            readonly property real slotY: Math.floor(index / root.columns) * (root.cellHeight + Theme.controlGap)

            function press() {
                if (!root.editing)
                    root.press(modelData, DrawerFormat.toggleTarget(on, requested, pending));
            }

            function move(to) {
                const target = Math.max(0, Math.min(root.ids.length - 1, to));
                if (target !== index)
                    Settings.placeControlTile(modelData, Settings.controlTiles.indexOf(root.ids[target]));
            }

            function carry(x, y) {
                at = Qt.point(x - grab.x, y - grab.y);
                const column = Math.max(0, Math.min(root.columns - 1, Math.floor(x / (root.cellWidth + Theme.controlGap))));
                const row = Math.max(0, Math.floor(y / (root.cellHeight + Theme.controlGap)));
                move(row * root.columns + column);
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

            x: held ? at.x : slotX
            y: held ? at.y : slotY
            z: held ? 2 : 0
            width: root.cellWidth
            height: root.cellHeight
            radius: Theme.controlTileRadius
            color: on ? Theme.dark ? Qt.rgba(tint.r, tint.g, tint.b, 0.36)
                : Qt.tint(Theme.controlTile, Qt.rgba(tint.r, tint.g, tint.b, 0.22))
                : tileMouse.containsMouse || open ? Theme.controlTileHover : Theme.controlTile
            border.width: open ? 2 : Theme.cardEdgeWidth
            border.color: open ? Qt.lighter(tint, Theme.dark ? 1.3 : 1)
                : on ? Qt.rgba(tint.r, tint.g, tint.b, 0.5) : Theme.cardEdge
            scale: held ? 1.04 : tileMouse.pressed && !root.editing && !Theme.reducedMotion ? 0.965 : 1

            Behavior on color {
                ColorAnimation { duration: Theme.chipFadeDuration }
            }
            Behavior on scale {
                NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
            }
            Behavior on x {
                enabled: root.editing && !tile.held && !Theme.reducedMotion
                NumberAnimation { duration: Theme.expandDuration; easing.type: Easing.OutCubic }
            }
            Behavior on y {
                enabled: root.editing && !tile.held && !Theme.reducedMotion
                NumberAnimation { duration: Theme.expandDuration; easing.type: Easing.OutCubic }
            }

            objectName: "tile-" + modelData
            activeFocusOnTab: true
            Accessible.role: kind.tool ? Accessible.Button : Accessible.CheckBox
            Accessible.checked: on
            Accessible.name: I18n.tr(kind.label)
            Accessible.description: root.editing ? I18n.tr("The arrow keys move it, Delete takes it off")
                : [statusText, explanation].filter(Boolean).join(". ")
            Accessible.onToggleAction: tile.press()
            Accessible.onPressAction: tile.press()

            Keys.onPressed: event => {
                if (root.editing) {
                    const step = event.key === Qt.Key_Left ? -1 : event.key === Qt.Key_Right ? 1
                        : event.key === Qt.Key_Up ? -root.columns : event.key === Qt.Key_Down ? root.columns : 0;
                    if (step !== 0)
                        tile.move(tile.index + step);
                    else if (event.key === Qt.Key_Delete || event.key === Qt.Key_Backspace)
                        Settings.placeControlTile(tile.modelData, -1);
                    else
                        return;
                    event.accepted = true;
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    tile.press();
                    event.accepted = true;
                }
            }

            ControlTip {
                text: tile.explanation
                wanted: tileMouse.containsMouse && !root.editing
            }

            MouseArea {
                id: tileMouse
                anchors.fill: parent
                hoverEnabled: true
                preventStealing: root.editing
                cursorShape: !root.editing ? Qt.PointingHandCursor
                    : tile.held ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                onPressed: mouse => {
                    if (!root.editing)
                        return;
                    tile.grab = Qt.point(mouse.x, mouse.y);
                    tile.at = Qt.point(tile.slotX, tile.slotY);
                }
                onPositionChanged: mouse => {
                    if (!root.editing || !pressed)
                        return;
                    if (!tile.held && Math.abs(mouse.x - tile.grab.x) + Math.abs(mouse.y - tile.grab.y) < 6)
                        return;
                    const point = mapToItem(root, mouse.x, mouse.y);
                    tile.held = true;
                    tile.carry(point.x, point.y);
                }
                onReleased: tile.held = false
                onCanceled: tile.held = false
                onClicked: {
                    tile.forceActiveFocus();
                    tile.press();
                }
            }

            ControlMark {
                id: mark
                x: Theme.scaled(9)
                y: Theme.scaled(9)
                width: Theme.scaled(27)
                glyph: tile.pending ? "progress_activity" : tile.kind.glyph
                glyphSize: Theme.scaled(15, Theme.typeScale)
                tint: tile.tint
                on: tile.on

                RotationAnimator on rotation {
                    running: tile.pending && root.visible && !Theme.reducedMotion
                    from: 0
                    to: 360
                    duration: Theme.turn
                    loops: Animation.Infinite
                    onRunningChanged: if (!running) mark.rotation = 0
                }
            }

            Column {
                id: words
                anchors.left: parent.left
                anchors.leftMargin: Theme.scaled(10)
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(5)
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Theme.scaled(8)

                Text {
                    width: parent.width
                    text: I18n.tr(tile.kind.label)
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                    color: Theme.textHi
                    Accessible.ignored: true
                }

                Text {
                    width: parent.width
                    text: tile.statusText
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.features: Theme.tabularNumberFeatures
                    color: tile.failing ? Theme.redText : tile.on ? Theme.textMid : Theme.textDim
                    Accessible.ignored: true
                }
            }

            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                color: "transparent"
                border.width: Theme.focusWidth(tile.activeFocus)
                border.color: Theme.focusRing
            }

            // Its choices.
            Item {
                id: chevron
                objectName: "options"
                visible: tile.kind.options === true && !root.editing
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Theme.scaled(4)
                width: Theme.scaled(29)
                height: Theme.scaled(34)
                activeFocusOnTab: visible
                Accessible.role: Accessible.ButtonMenu
                Accessible.name: I18n.format("%1 options", [I18n.tr(tile.kind.label)])
                Accessible.onPressAction: root.trayRequested(tile.modelData)

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                        root.trayRequested(tile.modelData);
                        event.accepted = true;
                    }
                }

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.controlRowRadius
                    color: chevronMouse.containsMouse ? Theme.chipHover : "transparent"
                    border.width: Theme.focusWidth(chevron.activeFocus)
                    border.color: Theme.focusRing
                }

                Sym {
                    anchors.centerIn: parent
                    name: tile.open ? "expand_less" : "expand_more"
                    size: Theme.iconSmall
                    color: tile.on ? Theme.textMid : Theme.textDim
                }

                MouseArea {
                    id: chevronMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        chevron.forceActiveFocus();
                        root.trayRequested(tile.modelData);
                    }
                }
            }

            Rectangle {
                visible: root.editing
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Theme.scaled(6)
                width: Theme.scaled(21)
                height: width
                radius: width / 2
                color: Theme.textHi
                Accessible.role: Accessible.Button
                Accessible.name: I18n.format("Take %1 off", [I18n.tr(tile.kind.label)])
                Accessible.onPressAction: Settings.placeControlTile(tile.modelData, -1)

                Sym {
                    anchors.centerIn: parent
                    name: "minus"
                    size: Theme.iconSmall
                    color: Theme.background
                }

                MouseArea {
                    objectName: "remove"
                    anchors.fill: parent
                    anchors.margins: -Theme.scaled(5)
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Settings.placeControlTile(tile.modelData, -1)
                }
            }
        }
    }
}
