pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import "../Common"

// installer/kiosk/ui/app.slint, Line and Steps: one rule across the whole
// screen, lit up to the current step with a short red tip that glows. The
// steps' names stand under it; one already done goes back to it. Back is at
// the end. Hello has the rule unlit, Ready lit from edge to edge.
Item {
    id: root
    // [{ id, label }]
    property var steps: []
    // 1-based, as in the installer; 0 is Hello, one past the last is Ready.
    property int current: 0
    readonly property bool finished: current > steps.length
    signal chosen(string id)
    signal back()

    KioskText {
        id: measure
        visible: false
        text: root.current > 0 && !root.finished ? root.steps[root.current - 1].label : ""
        size: 17
        font.weight: Font.Medium
    }
    Rectangle {
        id: rule
        // Where the light ends, in design pixels from the canvas's edge, so
        // it travels between steps and not when the canvas is resized.
        readonly property real beside: Kiosk.margin / Kiosk.zoom
        property real end: root.current < 1 ? -beside : root.finished ? 1280 + beside
            : 56 + (root.current - 1) * 180 + measure.implicitWidth / Kiosk.zoom + 8
        Behavior on end {
            NumberAnimation {
                duration: Theme.guideLineDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.5, 0, 0.2, 1, 1, 1]
            }
        }
        x: -Kiosk.margin
        y: Kiosk.px(716)
        width: root.width + 2 * Kiosk.margin
        height: Kiosk.rule
        color: Kiosk.line
        Rectangle {
            width: Math.round(Kiosk.margin + Kiosk.px(rule.end))
            height: parent.height
            color: Kiosk.ink
            Item {
                visible: root.current > 0 && !root.finished
                anchors.right: parent.right
                width: Kiosk.px(26)
                height: parent.height
                Shape {
                    anchors.centerIn: parent
                    width: Kiosk.px(84)
                    height: width
                    ShapePath {
                        strokeWidth: -1
                        fillGradient: RadialGradient {
                            centerX: Kiosk.px(42)
                            centerY: centerX
                            focalX: centerX
                            focalY: centerY
                            centerRadius: Kiosk.px(59)
                            GradientStop { position: 0; color: Qt.alpha(Kiosk.red, 0.38) }
                            GradientStop { position: 0.38; color: Qt.alpha(Kiosk.red, 0.12) }
                            GradientStop { position: 0.7; color: Qt.alpha(Kiosk.red, 0) }
                        }
                        PathRectangle { width: Kiosk.px(84); height: Kiosk.px(84) }
                    }
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: parent.width
                    height: Math.max(3, Kiosk.px(5))
                    color: Kiosk.red
                }
            }
        }
    }
    Repeater {
        model: root.finished ? [] : root.steps
        delegate: KioskText {
            id: step
            required property var modelData
            required property int index
            readonly property bool done: index + 1 < root.current
            readonly property bool here: index + 1 === root.current
            x: Kiosk.px(56 + index * 180)
            y: Kiosk.px(736)
            height: Kiosk.px(44)
            verticalAlignment: Text.AlignVCenter
            text: modelData.label
            size: 17
            font.weight: Font.Medium
            tone: here || done && stepMouse.containsMouse ? "ink" : done ? "fog" : "faint"
            activeFocusOnTab: done
            Accessible.role: Accessible.Button
            Accessible.name: modelData.label
            Accessible.description: done ? I18n.tr("Done. Goes back to this step.")
                : here ? I18n.tr("This step") : I18n.tr("Still to come")
            Accessible.onPressAction: if (step.done) root.chosen(step.modelData.id)
            Keys.onPressed: event => {
                if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) {
                    if (!event.isAutoRepeat)
                        root.chosen(step.modelData.id);
                    event.accepted = true;
                }
            }
            KioskFocusRing {
                visible: step.activeFocus
                gap: 0
                anchors.leftMargin: -Kiosk.px(8)
                anchors.rightMargin: -Kiosk.px(8)
                anchors.topMargin: Kiosk.px(4)
                anchors.bottomMargin: Kiosk.px(4)
                baseRadius: Kiosk.px(10)
            }
            MouseArea {
                id: stepMouse
                anchors.fill: parent
                anchors.leftMargin: -Kiosk.px(8)
                anchors.rightMargin: -Kiosk.px(8)
                enabled: step.done
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.chosen(step.modelData.id)
            }
        }
    }
    KioskLink {
        visible: root.current > 0
        anchors.right: parent.right
        anchors.rightMargin: Kiosk.px(56)
        y: Kiosk.px(736)
        height: Kiosk.px(44)
        verticalAlignment: Text.AlignVCenter
        quiet: true
        size: 17
        text: I18n.tr("Back")
        onClicked: root.back()
    }
}
