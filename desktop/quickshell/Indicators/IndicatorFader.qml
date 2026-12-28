pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/SettingsHelpers.js" as SettingsHelpers
import "../Popovers/Drawer"

// A level as an on-screen indicator: the Control Center's fader lying down,
// with what it is and how much it is written in it. A press puts the level
// where the pointer is. In Settings, where it stays (`keyed`), it takes the
// keyboard too.
Item {
    id: root

    property real value: 0
    property real least: 0
    property string name: ""
    property string glyph: ""
    // The mark keeps its lines while its level changes (Sym.blend).
    property bool blend: false
    // An app's own volume wears the app's icon.
    property var player: null
    property string number: ""
    property color tint: Theme.accent
    // Muted: the level stays visible, without its colour.
    property bool off: false
    // How loud it is right now, as a part of what is let through.
    property real peak: 0
    property bool keyed: false
    property real step: 0.05
    // Its glyph turns it off and on ("Mute output"); "" for one that can't.
    property string switchName: ""
    signal switched()
    // Still, for a level that just took another's place.
    property bool eased: true
    signal moved(real value)
    signal wheeled(real steps)

    readonly property alias held: drag.pressed
    readonly property real level: Math.max(0, Math.min(1, value))
    readonly property color face: off ? Theme.chipHover : Settings.highContrast ? Theme.textHi : tint
    readonly property color ink: off ? Theme.textMid : Settings.highContrast ? Theme.background
        : Qt.colorEqual(tint, Theme.accent) ? Theme.textOnAccent
        : SettingsHelpers.foregroundFor(tint.toString()) === "#ffffff" ? "#ffffff" : "#10151f"

    implicitHeight: Theme.scaled(42)
    implicitWidth: Theme.scaled(260)
    Accessible.role: Accessible.Slider
    Accessible.name: name
    Accessible.description: number
    Accessible.onIncreaseAction: if (keyed) nudge(step)
    Accessible.onDecreaseAction: if (keyed) nudge(-step)
    activeFocusOnTab: keyed && enabled && visible
    opacity: enabled ? 1 : 0.45

    function nudge(by) {
        const next = Math.max(root.least, Math.min(1, root.value + by));
        if (next !== root.value)
            root.moved(next);
    }

    Keys.onPressed: event => {
        // Alt+Left is the window's way back.
        if (!root.keyed || event.modifiers & Qt.AltModifier)
            return;
        if (event.key === Qt.Key_Right || event.key === Qt.Key_Up)
            root.nudge(root.step);
        else if (event.key === Qt.Key_Left || event.key === Qt.Key_Down)
            root.nudge(-root.step);
        else if (event.key === Qt.Key_PageUp)
            root.nudge(root.step * 4);
        else if (event.key === Qt.Key_PageDown)
            root.nudge(-root.step * 4);
        else if (event.key === Qt.Key_Home)
            root.nudge(-1);
        else if (event.key === Qt.Key_End)
            root.nudge(1);
        else
            return;
        event.accepted = true;
    }

    component Face: Item {
        id: words

        property color ink: Theme.textHi

        width: root.width
        height: root.height

        Sym {
            visible: root.player === null
            x: Theme.scaled(12)
            anchors.verticalCenter: parent.verticalCenter
            name: root.glyph
            blend: root.blend
            size: Theme.scaled(18, Theme.typeScale)
            color: words.ink
        }

        MediaArt {
            visible: root.player !== null
            x: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(23)
            height: width
            markSize: width
            player: root.player
            markOnly: true
            appIcon: true
            tile: false
            markColor: words.ink
        }

        Text {
            x: Theme.scaled(root.player === null ? 39 : 42)
            anchors.verticalCenter: parent.verticalCenter
            width: figure.x - x - Theme.scaled(9)
            text: root.name
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: words.ink
            Accessible.ignored: true
        }

        Text {
            id: figure
            x: parent.width - width - Theme.scaled(14)
            anchors.verticalCenter: parent.verticalCenter
            text: root.number
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.osd
            font.weight: Theme.weightSemibold
            font.features: Theme.tabularNumberFeatures
            color: words.ink
            Accessible.ignored: true
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.controlMarkRadius
        color: Theme.controlWell
    }

    Face {
        ink: root.off ? Theme.textMid : Theme.textHi
    }

    // The fill is the fader's own shape, seen up to the level, with the same
    // words in the ink that reads on it.
    Item {
        width: Math.round(root.level * root.width)
        height: parent.height
        clip: true

        Behavior on width {
            enabled: root.eased && !drag.pressed
            NumberAnimation {
                duration: Theme.chipFadeDuration
                easing.type: Easing.OutCubic
            }
        }

        Rectangle {
            width: root.width
            height: parent.height
            radius: Theme.controlMarkRadius
            gradient: Gradient {
                GradientStop { position: 0; color: root.off ? root.face : Qt.tint(root.face, Qt.rgba(1, 1, 1, 0.1)) }
                GradientStop { position: 1; color: root.face }
            }
        }

        Item {
            visible: root.peak > 0
            width: Math.round(parent.width * Math.min(1, root.peak))
            height: parent.height
            clip: true

            Rectangle {
                width: root.width
                height: parent.height
                radius: Theme.controlMarkRadius
                color: Qt.rgba(1, 1, 1, 0.3)
            }
        }

        Face {
            ink: root.ink
        }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -(Theme.focusRingWidth + 1)
        radius: Theme.controlMarkRadius + Theme.focusRingWidth + 1
        color: "transparent"
        visible: root.keyed && border.width > 0
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }

    MouseArea {
        id: drag
        anchors.fill: parent
        cursorShape: Qt.SizeHorCursor
        preventStealing: true

        function put(mouse) {
            const next = Math.max(root.least, Math.min(1, mouse.x / width));
            if (next !== root.value)
                root.moved(next);
        }

        onPressed: mouse => {
            if (root.keyed)
                root.forceActiveFocus();
            put(mouse);
        }
        onPositionChanged: mouse => put(mouse)
        onWheel: wheel => root.wheeled(wheel.angleDelta.y / 120)
    }

    Rectangle {
        id: toggle
        visible: root.switchName !== ""
        x: Theme.scaled(5)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(32)
        height: width
        radius: Theme.concentricRadius(Theme.controlMarkRadius, Theme.scaled(5))
        color: toggleMouse.containsMouse ? Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.14) : "transparent"
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        activeFocusOnTab: visible && root.enabled
        Accessible.role: Accessible.CheckBox
        Accessible.name: root.switchName
        Accessible.checkable: true
        Accessible.checked: root.off
        Accessible.onToggleAction: root.switched()
        Accessible.onPressAction: root.switched()

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                root.switched();
                event.accepted = true;
            }
        }

        MouseArea {
            id: toggleMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.switched()
        }

        ControlTip {
            text: root.switchName
            wanted: toggleMouse.containsMouse || (toggle.activeFocus && FocusModality.keyboard)
        }
    }
}
