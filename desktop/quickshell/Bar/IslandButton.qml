pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Shapes
import "../Common"

// One hit target per action for its entire life. Only the clock can open
// on hover, so an active indicator is safe to point at for as long as needed.
Item {
    id: root

    required property Bar host
    PointerCheck {
        id: pointer
        host: root.host
        target: root
        hovered: mouse.containsMouse
    }
    required property string glyph
    required property string label
    property bool tooltipEnabled: true
    property bool selected: false
    property color selectionInk: Island.barInk
    property bool checkable: false
    property bool on: false
    property bool filled: false
    property bool recording: false
    // Words beside the mark: the time left, how many, what is being done.
    // They fold away with `noteShown`, and the mark moves to the middle.
    property string note: ""
    property real noteShown: 1
    property real noteLimit: Theme.px(120)
    property color noteColor: Theme.barTextMid
    // The mark's own colour, for what asks for attention.
    property color tone: "transparent"
    // How much of its time is left, drawn around the mark; -1 for none.
    property real ring: -1
    property bool busyRing: false
    // The mark's middle, from that of the button: words push it aside.
    readonly property real markOffset: (face.width - row.width) / 2
    // A picture instead of the glyph, such as a cover.
    property Component art: null
    readonly property bool over: pointer.over
    // Something new is behind it.
    property bool dot: false
    property bool bottomEdge: false
    property bool allowRightClick: false
    signal pointed(bool over)
    onOverChanged: pointed(over)
    signal triggered(int button)
    signal turned(real steps)

    activeFocusOnTab: true
    Accessible.role: checkable ? Accessible.CheckBox : Accessible.Button
    Accessible.checked: checkable && on
    Accessible.name: label
    Accessible.description: note
    Accessible.onPressAction: triggered(Qt.LeftButton)
    Accessible.onToggleAction: triggered(Qt.LeftButton)
    Keys.onPressed: event => {
        if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
            root.triggered(Qt.LeftButton);
            event.accepted = true;
        }
    }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(root.width - 3, Math.max(height, row.width + Theme.px(10)))
        height: Math.min(root.height - 2, Theme.px(34))
        radius: Theme.px(10)
        color: root.filled ? Theme.barTextHi
            : root.selected ? Qt.alpha(root.selectionInk, pointer.over ? 0.24 : 0.15)
            : pointer.over ? Theme.barChipHover : "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
        Behavior on color { ColorAnimation { duration: Theme.chipFadeDuration } }
    }

    Item {
        id: row
        // Measured apart: text that elides and wasn't in view yet says 0.
        readonly property real noteWidth: root.note !== "" ? Math.min(Math.ceil(measure.advanceWidth), root.noteLimit) : 0
        anchors.centerIn: parent
        width: face.width + (noteWidth > 0 ? (gap + noteWidth) * root.noteShown : 0)
        height: parent.height
        readonly property real gap: face.width > 0 ? Theme.px(5) : 0
        scale: mouse.pressed && !Theme.reducedMotion ? 0.91 : 1
        Behavior on scale { NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic } }
        Item {
            id: face
            width: root.recording ? Theme.px(10) : root.ring >= 0 ? Theme.px(21) : root.art ? Theme.px(22) : root.glyph !== "" ? Theme.type(18) : 0
            height: parent.height

            Sym {
                id: mark
                anchors.centerIn: parent
                visible: !root.recording && !root.art && root.glyph !== ""
                name: root.glyph
                size: root.ring >= 0 ? Theme.type(12) : Theme.type(18)
                blend: true
                color: root.filled ? Theme.barBg
                    : root.selected ? root.selectionInk
                    : pointer.over ? Theme.barTextHi
                    : root.tone.a > 0 ? root.tone : root.on ? Theme.barTextHi : Theme.barTextMid
            }
            Loader {
                anchors.centerIn: parent
                width: parent.width
                height: width
                active: root.ring >= 0
                sourceComponent: Shape {
                    id: dial
                    RotationAnimator on rotation {
                        running: root.busyRing && root.visible && !Theme.reducedMotion
                        from: 0
                        to: 360
                        duration: Theme.turn
                        loops: Animation.Infinite
                    }
                    readonly property real radius: width / 2 - Theme.px(1)
                    preferredRendererType: Shape.CurveRenderer
                    property real part: Math.max(0.02, root.ring)
                    Behavior on part {
                        enabled: !Theme.reducedMotion
                        NumberAnimation { duration: Theme.calm; easing.type: Easing.OutCubic }
                    }
                    ShapePath {
                        strokeWidth: Theme.px(2)
                        strokeColor: Theme.barDotDim
                        fillColor: "transparent"
                        PathAngleArc {
                            centerX: dial.width / 2
                            centerY: dial.height / 2
                            radiusX: dial.radius
                            radiusY: dial.radius
                            sweepAngle: 360
                        }
                    }
                    // It empties the way a clock turns.
                    ShapePath {
                        strokeWidth: Theme.px(2)
                        strokeColor: Theme.barTextHi
                        fillColor: "transparent"
                        capStyle: ShapePath.RoundCap
                        PathAngleArc {
                            centerX: dial.width / 2
                            centerY: dial.height / 2
                            radiusX: dial.radius
                            radiusY: dial.radius
                            startAngle: -90
                            sweepAngle: -360 * dial.part
                        }
                    }
                }
            }
            Loader {
                anchors.centerIn: parent
                width: parent.width
                height: width
                active: root.art !== null
                sourceComponent: root.art
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: -1
                    radius: Theme.px(7)
                    color: "transparent"
                    visible: root.selected && root.art !== null
                    border.width: Theme.px(2)
                    border.color: root.selectionInk
                }
            }
            Rectangle {
                anchors.centerIn: parent
                visible: root.recording
                width: Theme.px(10)
                height: width
                radius: pointer.over ? 2 : width / 2
                color: Theme.barRedText
            }
            Rectangle {
                visible: root.dot
                x: parent.width - width
                y: (parent.height - mark.height) / 2
                width: Theme.px(7)
                height: width
                radius: width / 2
                color: Theme.barAccent
                border.width: 1
                border.color: Theme.barBg
            }
        }
        TextMetrics {
            id: measure
            font: words.font
            text: root.note
        }
        Text {
            id: words
            visible: text !== "" && opacity > 0
            opacity: Math.max(0, 2 * root.noteShown - 1)
            x: face.width + row.gap
            width: row.noteWidth
            anchors.verticalCenter: parent.verticalCenter
            text: root.note
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: root.noteColor
            font.family: Theme.fontMenu
            font.features: Theme.tabularNumberFeatures
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | (root.allowRightClick ? Qt.RightButton : 0)
        onClicked: event => {
            root.forceActiveFocus();
            root.triggered(event.button);
        }
        onWheel: wheel => root.turned(wheel.angleDelta.y ? wheel.angleDelta.y / 120 : wheel.pixelDelta.y / 40)
    }
    Controls.ToolTip {
        visible: root.tooltipEnabled && pointer.over && root.visible && root.enabled && root.label !== ""
        delay: 440
        timeout: 1750
        text: root.label
        y: root.bottomEdge ? -height - 5 : root.height + 5
    }
}
