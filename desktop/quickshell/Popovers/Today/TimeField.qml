pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../Drawer"
import ".."

// A time to type ("930", "9:30", "9:30 pm") or to take up and down by a
// quarter with the arrows, the wheel or the two marks at its end.
WellField {
    id: root

    property string value: ""
    // Takes the text over, and says whether it was a time.
    required property var take
    required property var step

    raised: true

    function commit() {
        invalid = !root.take(text);
        if (!invalid)
            text = root.value;
    }

    function move(minutes) {
        root.take(root.step(root.value, minutes));
        invalid = false;
        text = root.value;
    }

    onValueChanged: if (!input.activeFocus) text = value
    Component.onCompleted: text = value
    onEdited: invalid = false
    onAccepted: commit()
    input.onActiveFocusChanged: if (!input.activeFocus) commit()
    input.font.features: Theme.tabularNumberFeatures
    input.inputMethodHints: Qt.ImhTime

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Up || event.key === Qt.Key_Down)
            root.move(event.key === Qt.Key_Up ? 15 : -15);
        else if (event.key === Qt.Key_PageUp || event.key === Qt.Key_PageDown)
            root.move(event.key === Qt.Key_PageUp ? 60 : -60);
        else
            return;
        event.accepted = true;
    }

    WheelHandler {
        property real travel: 0
        // Anywhere on the field, not only where its marks are.
        parent: root
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: event => {
            travel += event.angleDelta.y;
            while (Math.abs(travel) >= 120) {
                root.move(travel > 0 ? 15 : -15);
                travel -= travel > 0 ? 120 : -120;
            }
        }
    }

    Column {
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined

        Repeater {
            model: [15, -15]

            delegate: DrawerIconButton {
                id: mark
                required property int modelData
                width: Theme.scaled(20)
                height: Theme.scaled(14)
                radius: Theme.scaled(5)
                glyph: modelData > 0 ? "expand_less" : "expand_more"
                glyphSize: Theme.iconTiny
                activeFocusOnTab: false
                accessibleName: modelData > 0 ? I18n.tr("15 minutes later") : I18n.tr("15 minutes earlier")
                onClicked: root.move(mark.modelData)
            }
        }
    }
}
