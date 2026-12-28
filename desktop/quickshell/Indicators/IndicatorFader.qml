pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/SettingsHelpers.js" as SettingsHelpers

// A level as an on-screen indicator: the Control Center's fader lying down,
// with what it is and how much it is written in it. A press puts the level
// where the pointer is.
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
    // Still, for a level that just took another's place.
    property bool eased: true
    signal moved(real value)
    signal wheeled(real steps)

    readonly property alias held: drag.pressed
    readonly property real level: Math.max(0, Math.min(1, value))
    readonly property color face: off ? Theme.controlTileHover : Settings.highContrast ? Theme.textHi : tint
    readonly property color ink: off ? Theme.textMid : Settings.highContrast ? Theme.background
        : Qt.colorEqual(tint, Theme.accent) ? Theme.textOnAccent
        : SettingsHelpers.foregroundFor(tint.toString()) === "#ffffff" ? "#ffffff" : "#10151f"

    implicitHeight: Theme.scaled(42)
    implicitWidth: Theme.scaled(260)
    Accessible.role: Accessible.Slider
    Accessible.name: name
    Accessible.description: number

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

        Face {
            ink: root.ink
        }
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

        onPressed: mouse => put(mouse)
        onPositionChanged: mouse => put(mouse)
        onWheel: wheel => root.wheeled(wheel.angleDelta.y / 120)
    }
}
