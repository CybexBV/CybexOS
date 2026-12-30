pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"

// The volume, the brightness and small news take the whole line for a moment:
// the time rolls up and away and comes back (IslandLine.qml).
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
    property string activity: ""
    required property bool expanded
    required property bool pinned
    property bool blocked: false
    // A card or another action has the island. Don't arm a hover preview.
    property bool busy: false
    readonly property bool over: pointer.over
    // How wide the line would like the clock to be, 0 while the time shows.
    readonly property alias lineWidth: line.wanted
    readonly property bool lineOn: line.on
    readonly property alias lineShown: line.shown
    readonly property alias lineMoving: line.moving
    readonly property alias notice: line.line
    readonly property bool seconds: Settings.modOpts.clock.seconds
    readonly property date now: seconds ? secondClock.date : WallClock.date
    readonly property int workspace: DesktopWorkspaces.activeWorkspaceId(outputName)
    property point settled: Qt.point(0, 0)
    property real wheelSum: 0

    signal peek()
    signal activate()
    signal settings()
    signal visit(string panel)

    readonly property real dateGap: Theme.px(21)
    implicitWidth: time.width + (dateLabel.text ? dateGap + dateLabel.implicitWidth : 0) + Theme.px(18)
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

    Rectangle {
        anchors.fill: parent
        color: "transparent"
        radius: Theme.chipRadius
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }

    IslandLine {
        id: line
        anchors.fill: parent
        screenName: root.outputName
        // An open page keeps the clock at its own width.
        tight: root.expanded
    }

    // The time and the date keep their own width while the line has more.
    Item {
        id: face
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(root.width, root.implicitWidth)
        height: parent.height
        opacity: 1 - line.shown
        visible: opacity > 0
        transform: Translate { y: -line.shown * line.travel }

        // Fonts without tabular digits must not move the clock or its
        // neighbours as the minute changes.
        TextMetrics {
            id: timeSlot
            font: time.font
            text: (root.seconds ? "00:00:00" : "00:00") + (Settings.clock24 ? "" : " PM")
        }
        RollingText {
            id: time
            width: Math.ceil(timeSlot.advanceWidth)
            horizontalAlignment: Text.AlignHCenter
            x: Theme.px(9)
            anchors.verticalCenter: parent.verticalCenter
            way: 1
            length: Theme.calm
            animateChange: !root.seconds && !WallClock.snapping
            text: Qt.formatDateTime(root.now, root.seconds
                ? (Settings.clock24 ? "HH:mm:ss" : "h:mm:ss AP") : Settings.timeFormat)
            font.family: Theme.fontMenu
            font.pixelSize: Theme.type(15)
            font.weight: Theme.weightBold
            font.features: Theme.tabularNumberFeatures
            color: Theme.barTextHi
        }

        Rectangle {
            visible: dateLabel.width > 0 && dateLabel.text !== ""
            anchors.verticalCenter: parent.verticalCenter
            x: time.x + time.width + (root.dateGap - width) / 2
            width: Theme.px(3)
            height: width
            radius: width / 2
            color: Theme.barTextDim
        }

        Text {
            id: dateLabel
            x: time.x + time.width + root.dateGap
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, face.width - x - time.x)
            text: root.activity || (Settings.modOpts.clock.showDate ? I18n.formatDate(root.now, Settings.modOpts.clock.dateFormat) : "")
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightMedium
            color: root.activity ? Island.barInk : Theme.barTextMid
            elide: Text.ElideRight
        }
    }

    // Only the clock arms dwell. Aiming past the clock at a tab restarts
    // the wait. Once dismissed it cannot reopen under a resting pointer.
    function arm(x, y) {
        if (expanded || blocked || busy || line.on || mouse.pressed)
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
        onTriggered: if (pointer.over && !mouse.pressed && !root.blocked && !root.busy && !line.on
            && !Popouts.open)
            root.peek()
    }
    function turn(wheel) {
        dismiss();
        wheelSum += wheel.angleDelta.y ? wheel.angleDelta.y / 120 : wheel.pixelDelta.y / 40;
        const steps = Math.trunc(wheelSum);
        wheelSum -= steps;
        wheel.accepted = true;
        if (line.level) {
            if (steps !== 0)
                line.turn(steps);
            return;
        }
        for (let i = 0; i < Math.min(10, Math.abs(steps)); i++)
            DesktopWorkspaces.next(steps > 0 ? -1 : 1, outputName);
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
            } else if (line.on && line.panel !== "") {
                root.visit(line.panel);
            } else {
                root.activate();
            }
        }
        onWheel: wheel => root.turn(wheel)
    }
}
