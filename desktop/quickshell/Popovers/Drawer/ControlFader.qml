pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/SettingsHelpers.js" as SettingsHelpers
import "ControlHelpers.js" as ControlHelpers

// An upright slider that is its whole tile: brightness and volume on the
// Control Center. It fills from the bottom, and a press anywhere in it puts
// the level there. The wheel and the arrow keys take it up and down in steps
// of five. The mark at its foot is a button where there is something to press
// (mute), and a chevron beside it opens the tray with the rest.
//
// `peak` is how much of the set level is heard right now: the lighter band
// inside the fill.
Item {
    id: root

    property real value: 0
    property real least: 0
    property bool ready: true
    property color fill: Theme.accent
    property color fillFoot: fill
    property real peak: 0
    // Muted: the level stays visible, without its colour.
    property bool off: false
    property string offText: ""
    property string glyph: ""
    // What pressing the mark does; "" leaves it a mark.
    property string glyphAction: ""
    property string trayName: ""
    property bool trayOpen: false
    property string accessibleName: ""
    signal moved(real value)
    signal glyphPressed()
    signal trayRequested()

    readonly property real step: 0.05
    // What the pointer asks for while it is held, before the device answers.
    property real held: -1
    readonly property real level: Math.max(0, Math.min(1, held >= 0 ? held : value))
    readonly property real radius: Theme.controlTileRadius
    readonly property color ink: SettingsHelpers.foregroundFor((off ? Theme.textLow : fill).toString()) === "#ffffff"
        ? "#ffffff" : "#17131f"
    // The marks at the foot stand on the fill once it is as high as they are.
    readonly property bool footFilled: level * height > Theme.scaled(26)

    function ask(next) {
        const clamped = Math.max(least, Math.min(1, next));
        if (ready && clamped !== root.value)
            root.moved(clamped);
        return clamped;
    }

    opacity: ready ? 1 : 0.5
    activeFocusOnTab: ready
    Accessible.role: Accessible.Slider
    Accessible.name: accessibleName
    Accessible.description: off ? offText : Math.round(level * 100) + "%"
    Accessible.onIncreaseAction: ask(value + step)
    Accessible.onDecreaseAction: ask(value - step)

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Up || event.key === Qt.Key_Right)
            root.ask(root.value + root.step);
        else if (event.key === Qt.Key_Down || event.key === Qt.Key_Left)
            root.ask(root.value - root.step);
        else if (event.key === Qt.Key_PageUp)
            root.ask(root.value + root.step * 4);
        else if (event.key === Qt.Key_PageDown)
            root.ask(root.value - root.step * 4);
        else if (event.key === Qt.Key_Home)
            root.ask(root.least);
        else if (event.key === Qt.Key_End)
            root.ask(1);
        else
            return;
        event.accepted = true;
    }

    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: Theme.controlWell
    }

    // The fill is the tile's own shape, seen up to the level.
    Item {
        id: filled
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: Math.round(root.level * root.height)
        clip: true

        Behavior on height {
            enabled: root.held < 0
            NumberAnimation { duration: Theme.chipFadeDuration; easing.type: Easing.OutCubic }
        }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: root.height
            radius: root.radius
            opacity: root.off ? 0.45 : 1
            gradient: Gradient {
                GradientStop { position: 0; color: root.off ? Theme.textLow : root.fill }
                GradientStop { position: 1; color: root.off ? Theme.textLow : root.fillFoot }
            }
        }

        Item {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Math.round(filled.height * Math.max(0, Math.min(1, root.peak)))
            visible: height > 0 && !root.off
            clip: true

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: root.height
                radius: root.radius
                color: Qt.rgba(1, 1, 1, 0.3)
            }
        }

        // Its bright edge, following the corner where the tile curves away.
        Rectangle {
            readonly property real inset: Math.max(
                ControlHelpers.cornerInset(root.height - filled.height + 1, root.radius),
                ControlHelpers.cornerInset(filled.height - 1, root.radius))
            x: Math.ceil(inset)
            width: parent.width - 2 * x
            height: 2
            visible: !root.off && filled.height > 3 && root.level < 0.995
            color: Qt.rgba(1, 1, 1, 0.85)
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }

    Row {
        x: Theme.scaled(12)
        y: Theme.scaled(10)
        spacing: 1

        Text {
            id: reading
            text: root.off ? root.offText : root.ready ? Math.round(root.level * 100) : "–"
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.title
            font.weight: Theme.weightSemibold
            font.features: Theme.tabularNumberFeatures
            color: root.height - filled.height < Theme.scaled(18) && !root.off ? root.ink : Theme.textHi
            Accessible.ignored: true
        }

        Text {
            anchors.baseline: reading.baseline
            visible: !root.off && root.ready
            text: "%"
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightSemibold
            color: reading.color
            opacity: 0.8
            Accessible.ignored: true
        }
    }

    MouseArea {
        id: drag
        anchors.fill: parent
        enabled: root.ready
        cursorShape: Qt.SizeVerCursor
        preventStealing: true

        function put(mouse) {
            root.held = root.ask(1 - mouse.y / height);
        }

        onPressed: mouse => {
            root.forceActiveFocus();
            put(mouse);
        }
        onPositionChanged: mouse => put(mouse)
        onReleased: root.held = -1
        onCanceled: root.held = -1
        onWheel: wheel => {
            root.ask(root.value + wheel.angleDelta.y / 120 * root.step);
            wheel.accepted = true;
        }
    }

    component FootMark: Item {
        id: mark

        property string glyph: ""
        property real glyphSize: Theme.scaled(20, Theme.typeScale)
        property string actionName: ""
        readonly property bool pressable: actionName !== ""
        signal pressed()

        width: Theme.scaled(34)
        height: Theme.scaled(34)
        activeFocusOnTab: pressable
        Accessible.role: Accessible.Button
        Accessible.name: actionName
        Accessible.ignored: !pressable
        Accessible.onPressAction: mark.pressed()

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                mark.pressed();
                event.accepted = true;
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.controlRowRadius
            color: markMouse.containsMouse
                ? (root.footFilled ? Qt.rgba(1, 1, 1, 0.24) : Theme.chipHover) : "transparent"
            border.width: Theme.focusWidth(mark.activeFocus)
            border.color: root.footFilled ? root.ink : Theme.focusRing
        }

        Sym {
            anchors.centerIn: parent
            name: mark.glyph
            blend: true
            size: mark.glyphSize
            color: root.footFilled ? root.ink : Theme.textHi
        }

        ControlTip {
            text: mark.actionName
            wanted: markMouse.containsMouse
        }

        MouseArea {
            id: markMouse
            anchors.fill: parent
            enabled: mark.pressable
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                mark.forceActiveFocus();
                mark.pressed();
            }
        }
    }

    FootMark {
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.margins: Theme.scaled(4)
        glyph: root.glyph
        actionName: root.glyphAction
        onPressed: root.glyphPressed()
    }

    FootMark {
        visible: root.trayName !== ""
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Theme.scaled(4)
        glyph: root.trayOpen ? "expand_less" : "expand_more"
        glyphSize: Theme.iconMedium
        actionName: root.trayName
        onPressed: root.trayRequested()
    }
}
