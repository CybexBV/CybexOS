import QtQuick
import "../Common"

// Software's buttons: one accent-filled primary action per surface, quiet
// outlined ones, and "queued" for an app already in the install queue. Over
// brand artwork a view passes its own `foreground`, and for its main action
// a `solidFill` with `solidInk`: a solid button that contrasts with any
// brand colour, where the accent could be blue on blue (the 2026-11-24
// review tried the accent there and found exactly that).
Rectangle {
    id: root

    property string text: ""
    property string glyph: ""
    property bool primary: false
    property bool quiet: false
    property bool flat: false
    property bool islandAction: false
    property bool queued: false
    property bool big: false
    property bool busy: false
    property color foreground: "transparent"
    property color solidFill: "transparent"
    property color solidInk: "transparent"
    property string accessibleName: text
    signal triggered()

    readonly property bool custom: foreground.a > 0
    readonly property bool solid: solidFill.a > 0
    readonly property color ink: islandAction ? Island.appInk : solid ? solidInk : primary ? Theme.textOnAccent
        : custom ? foreground : queued ? Theme.accentText : Theme.textHi
    // The pointer target reaches 32 px even where the button is drawn smaller.
    readonly property real hitPad: Math.max(0, (Theme.scaled(32) - height) / 2)
    // The keyboard ring (Theme.focusWidth: keyboard modality only) replaces
    // the resting edge while it shows. On the accent fill an accent ring
    // would vanish, so a primary takes textHi.
    readonly property int ring: Theme.focusWidth(activeFocus)

    implicitWidth: content.implicitWidth + Theme.scaled(big ? 36 : 24)
    implicitHeight: Theme.scaled(big ? 38 : 30)
    radius: islandAction ? height / 2 : Theme.chipRadius + (big ? 2 : 0)
    color: flat ? "transparent" : islandAction ? Island.appTint : solid ? solidFill : primary ? Theme.accent
        : custom ? Qt.rgba(foreground.r, foreground.g, foreground.b, quiet ? 0 : 0.14)
        : queued ? Theme.accentAlpha(0.16)
        : quiet ? "transparent" : Theme.hoverFill
    border.width: ring > 0 ? ring : (islandAction || flat) ? 0 : (queued || quiet || (primary && custom)) ? 1 : 0
    border.color: ring > 0 ? (solid ? solidInk : primary ? Theme.textHi : Theme.focusRing)
        : custom ? Qt.rgba(foreground.r, foreground.g, foreground.b, 0.35)
        : queued ? Theme.accentAlpha(0.5) : Theme.stroke
    opacity: enabled ? 1 : 0.45
    scale: mouse.pressed && enabled && !Theme.reducedMotion ? 0.96 : 1.0
    activeFocusOnTab: enabled && visible
    Accessible.role: Accessible.Button
    Accessible.name: root.accessibleName
    Accessible.onPressAction: {
        if (root.enabled)
            root.triggered();
    }

    Behavior on scale {
        NumberAnimation {
            duration: Theme.pressDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.springCurve
        }
    }

    Rectangle {
        visible: root.primary && !root.solid && root.enabled && Theme.opticalEffects
        anchors.fill: parent
        anchors.margins: -3
        z: -1
        radius: parent.radius + 3
        color: Theme.accentAlpha(Theme.dark ? 0.22 : 0.16)
    }

    Rectangle {
        visible: Theme.opticalEffects && root.enabled && !root.quiet && !root.solid && !root.flat && !root.islandAction
        anchors.fill: parent
        radius: parent.radius
        gradient: Gradient {
            GradientStop {
                position: 0.0
                color: root.primary ? Qt.rgba(1, 1, 1, 0.34) : Theme.cardSheenTop
            }
            GradientStop {
                position: 0.55
                color: root.primary ? Qt.rgba(1, 1, 1, 0.04) : "transparent"
            }
            GradientStop {
                position: 1.0
                color: root.primary ? Qt.rgba(0, 0.08, 0.24, 0.22) : "transparent"
            }
        }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            if (root.enabled)
                root.triggered();
            event.accepted = true;
        }
    }

    StateLayer {
        anchors.fill: parent
        radius: parent.radius
        hovered: mouse.containsMouse && root.enabled
        pressed: mouse.pressed
        focused: false
        tint: root.ink
        pressPoint: Qt.point(mouse.mouseX, mouse.mouseY - root.hitPad)
    }

    Row {
        id: content
        anchors.centerIn: parent
        spacing: Theme.scaled(6)
        Spinner {
            visible: root.busy
            anchors.verticalCenter: parent.verticalCenter
            size: root.big ? Theme.iconMedium : Theme.iconSmall
            color: root.ink
        }
        Sym {
            visible: root.glyph !== "" && !root.busy
            anchors.verticalCenter: parent.verticalCenter
            name: root.glyph
            size: root.big ? Theme.iconMedium : Theme.iconSmall
            color: root.ink
        }
        Text {
            visible: root.text !== ""
            anchors.verticalCenter: parent.verticalCenter
            text: root.text
            color: root.ink
            font.family: Theme.fontMenu
            font.pixelSize: root.big ? Theme.typography.control : Theme.typography.secondary
            font.weight: Theme.weightSemibold
            textFormat: Text.PlainText
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        anchors.topMargin: -root.hitPad
        anchors.bottomMargin: -root.hitPad
        hoverEnabled: true
        cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: {
            if (root.enabled)
                root.triggered();
        }
    }
}
