pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import "../Common"
import "../Common/WorkspaceHelpers.js" as WorkspaceHelpers

// The workspace borrows the date's slot for one second. Neither half of
// the clock measures that temporary content, even on a burst of switches.
Item {
    id: root

    required property Bar host
    readonly property string outputName: host.outputName
    PointerCheck {
        id: pointer
        host: root.host
        target: root
        hovered: mouse.containsMouse
    }
    required property bool expanded
    required property bool pinned
    property bool blocked: false
    // A message shows under it: passing over the clock on the way to its
    // buttons must not open a page in its place.
    property bool busy: false
    // Windows have the strip beside the island: only the time stays.
    property bool compact: false
    readonly property bool dated: dateLabel.text !== "" && !compact
    readonly property bool over: pointer.over
    readonly property bool flashing: flash.running
    readonly property bool seconds: Settings.modOpts.clock.seconds
    readonly property date now: seconds ? secondClock.date : WallClock.date
    readonly property int workspace: DesktopWorkspaces.activeWorkspaceId(outputName)
    property int previous: 0
    property point settled: Qt.point(0, 0)
    property real wheelSum: 0

    signal peek()
    signal activate()
    signal settings()

    implicitWidth: time.implicitWidth + (dated ? Theme.px(10) + dateLabel.implicitWidth : 0) + Theme.px(18)
    readonly property real slimWidth: time.implicitWidth + Theme.px(18)
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: time.text + " " + dateLabel.text
    Accessible.description: pinned ? I18n.tr("Close") : I18n.tr("Click to keep open")
    Accessible.onPressAction: activate()
    Keys.onPressed: event => {
        if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
            root.activate();
            event.accepted = true;
        }
    }

    SystemClock {
        id: secondClock
        precision: SystemClock.Seconds
        enabled: root.seconds
    }
    Connections {
        target: WallClock
        function onJumped() {
            if (root.seconds)
                WallClock.resync(secondClock);
        }
    }

    // With no dock a minimized window flies towards its workspace. The
    // permanent clock is the only stable destination in this layout. Report
    // its centre in the full bar layer's coordinates, even on a bottom bar.
    property string placedOn: ""
    readonly property string placement: [outputName, workspace, host.width, host.height,
        host.barY, host.hidden, Theme.barHeight, Theme.chipInnerHeight].join(" ")
    onPlacementChanged: Qt.callLater(root.placeClock)
    function placeClock() {
        if (placedOn && placedOn !== outputName)
            WindowFlights.setBar(placedOn, null);
        placedOn = outputName;
        if (!placedOn || workspace <= 0 || !host.islandMode)
            return;
        const y = host.hidden ? (Settings.position === "bottom" ? host.height - 1 : 1)
            : host.barY + Theme.barHeight / 2;
        WindowFlights.setBar(placedOn, { size: Theme.chipInnerHeight,
            places: [{ id: workspace, x: host.width / 2, y: y }] });
    }
    Component.onDestruction: if (placedOn) WindowFlights.setBar(placedOn, null)

    Component.onCompleted: previous = workspace
    onWorkspaceChanged: {
        if (previous > 0 && workspace > 0 && previous !== workspace) {
            flash.restart();
            host.revealWorkspace();
        }
        previous = workspace;
    }
    Timer { id: flash; interval: 1100 }

    Spring {
        id: roll
        to: flash.running ? 1 : 0
        near: 0.002
        length: Theme.brief
    }

    Rectangle {
        anchors.fill: parent
        color: "transparent"
        radius: Theme.chipRadius
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }

    RollingText {
        id: time
        x: Theme.px(9)
        anchors.verticalCenter: parent.verticalCenter
        way: 1
        length: Theme.calm
        animateChange: !root.seconds && !WallClock.snapping
        text: Qt.formatDateTime(root.now, root.seconds
            ? (Settings.clock24 ? "HH:mm:ss" : "h:mm:ss AP") : Settings.timeFormat)
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.bar
        font.weight: Theme.weightSemibold
        font.features: Theme.tabularNumberFeatures
        color: Theme.barTextHi
        opacity: root.dated ? 1 : 1 - roll.value
    }

    Item {
        x: root.dated ? time.x + time.width + Theme.px(10) : 0
        width: Math.max(0, root.width - x - (root.dated ? time.x : 0))
        height: parent.height
        clip: true

        Text {
            id: dateLabel
            width: parent.width
            y: (parent.height - height) / 2 - roll.value * height
            property real shown: root.dated ? 1 : 0
            Behavior on shown { NumberAnimation { duration: Theme.chipFadeDuration } }
            opacity: root.dated ? shown * (1 - roll.value) : 0
            text: Settings.modOpts.clock.showDate ? I18n.formatDate(root.now, Settings.modOpts.clock.dateFormat) : ""
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightMedium
            color: Theme.barTextDim
            elide: Text.ElideRight
        }

        Row {
            id: places
            anchors.horizontalCenter: parent.horizontalCenter
            y: (parent.height - height) / 2 + (1 - roll.value) * height
            opacity: roll.value
            visible: opacity > 0
            spacing: Theme.px(6)
            readonly property var entries: visible ? WorkspaceHelpers.barEntries(DesktopWorkspaces.snapshot,
                root.outputName, Hyprland.workspaces.values, Settings.modOpts.ws.minSlots,
                Settings.modOpts.ws.hideEmpty, root.workspace) : []
            readonly property int current: entries.findIndex(item => item.id === root.workspace)
            readonly property int count: Math.min(3, entries.length,
                Math.max(0, Math.floor((parent.width - number.width - spacing) / Theme.px(15))))
            readonly property int first: Math.max(0, Math.min(current - 1, entries.length - count))
            Text {
                id: number
                text: String(places.entries[places.current]?.label || root.workspace)
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
                color: Theme.barTextHi
                Accessible.name: I18n.format("Workspace %1", [text])
            }
            Repeater {
                model: places.current >= 0 ? places.count : 0
                delegate: Item {
                    id: dot
                    required property int index
                    readonly property int key: places.entries[places.first + index]?.id ?? 0
                    readonly property bool current: key === root.workspace
                    readonly property bool occupied: current || DesktopWorkspaces.minimizedOn(key) > 0
                        || Hyprland.workspaces.values.some(ws => ws.id === key && WorkspaceHelpers.occupied(ws))
                    width: Theme.px(9)
                    height: number.height
                    Rectangle {
                        anchors.centerIn: parent
                        width: dot.current ? Theme.px(12) : height
                        height: Theme.px(7)
                        radius: height / 2
                        color: dot.current ? Theme.barTextHi : dot.occupied ? Theme.barTextDim : "transparent"
                        border.width: dot.occupied ? 0 : 1
                        border.color: Theme.barTextDim
                    }
                }
            }
        }
    }

    // Only the clock arms dwell. Aiming past the clock at a tab restarts
    // the wait. Once dismissed it cannot reopen under a resting pointer.
    function arm(x, y) {
        if (expanded || blocked || busy || mouse.pressed)
            return;
        settled = Qt.point(x, y);
        dwell.restart();
    }
    function dismiss() {
        dwell.stop();
        blocked = pointer.over;
    }
    Timer {
        id: dwell
        interval: 215
        onTriggered: if (pointer.over && !mouse.pressed && !root.blocked && !root.busy && !Popouts.open)
            root.peek()
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onEntered: root.arm(mouseX, mouseY)
        onExited: {
            dwell.stop();
            root.blocked = false;
        }
        onPositionChanged: event => {
            if (Math.hypot(event.x - root.settled.x, event.y - root.settled.y) > 4)
                root.arm(event.x, event.y);
        }
        onPressed: dwell.stop()
        onClicked: event => {
            if (event.button === Qt.MiddleButton) {
                root.dismiss();
                if (Media.player && Media.player.canTogglePlaying)
                    Media.player.togglePlaying();
            } else if (event.button === Qt.RightButton) {
                root.settings();
            } else {
                root.activate();
            }
        }
        onWheel: wheel => {
            root.dismiss();
            root.wheelSum += wheel.angleDelta.y ? wheel.angleDelta.y / 120 : wheel.pixelDelta.y / 40;
            const steps = Math.trunc(root.wheelSum);
            root.wheelSum -= steps;
            for (let i = 0; i < Math.min(10, Math.abs(steps)); i++)
                DesktopWorkspaces.next(steps > 0 ? -1 : 1, root.outputName);
            wheel.accepted = true;
        }
    }
}
