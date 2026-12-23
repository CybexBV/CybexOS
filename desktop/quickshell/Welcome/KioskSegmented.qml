pragma ComponentBehavior: Bound
import QtQuick

// A choice between a few words on one rule, which is lit under the chosen
// word, as the step line is up to the current step. Each word is a tab stop.
Item {
    id: root
    // [{ value, label, icon? }]
    property var model: []
    property string current: ""
    property string label: ""
    signal picked(string value)
    implicitWidth: segments.implicitWidth
    implicitHeight: Kiosk.px(46)
    Accessible.role: Accessible.Grouping
    Accessible.name: label
    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: Math.max(1, Kiosk.px(2))
        color: Kiosk.line
    }
    Row {
        id: segments
        height: parent.height
        spacing: Kiosk.px(26)
        Repeater {
            model: root.model
            delegate: Item {
                id: segment
                required property var modelData
                readonly property bool chosen: root.current === modelData.value
                implicitWidth: segmentRow.implicitWidth
                height: parent.height
                activeFocusOnTab: root.enabled && root.visible
                Accessible.role: Accessible.RadioButton
                Accessible.name: modelData.label
                Accessible.checkable: true
                Accessible.checked: chosen
                Accessible.onPressAction: root.picked(modelData.value)
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                        if (!event.isAutoRepeat)
                            root.picked(segment.modelData.value);
                        event.accepted = true;
                    }
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: Math.max(1, Kiosk.px(2))
                    visible: segment.chosen
                    color: Kiosk.ink
                }
                KioskFocusRing { visible: segment.activeFocus; gap: 6; baseRadius: Kiosk.px(4) }
                Row {
                    id: segmentRow
                    anchors.centerIn: parent
                    spacing: Kiosk.px(9)
                    KioskIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !!segment.modelData.icon
                        name: segment.modelData.icon || ""
                        designSize: 20
                        color: words.color
                    }
                    KioskText {
                        id: words
                        anchors.verticalCenter: parent.verticalCenter
                        text: segment.modelData.label
                        size: 19
                        font.weight: Font.Medium
                        tone: segment.chosen || segmentMouse.containsMouse ? "ink" : "fog"
                    }
                }
                MouseArea {
                    id: segmentMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.picked(segment.modelData.value)
                }
            }
        }
    }
}
