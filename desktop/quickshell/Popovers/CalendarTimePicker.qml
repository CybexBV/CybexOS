pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/CalendarHelpers.js" as CalendarHelpers

// Compact inline time picker for event editing: steppers and direct typing on
// top (respecting 12/24-hour preference), paired with a 15-minute slot list
// using Cybex OS's themed ScrollChrome scrollbar.
Rectangle {
    id: root

    property string timeText: ""
    // When >= 0 (picking an end time on the same day as the start), show the
    // resulting duration beside each later slot (e.g. "30 min", "1 h").
    property int referenceStartMinutes: -1
    property color edgeColor: Theme.popoutSurface
    signal picked(int hours, int minutes, bool closePicker)

    readonly property var parsed: CalendarHelpers.parseTimeText(timeText)
    readonly property int currentHours: parsed ? parsed.hours : 9
    readonly property int currentMinutes: parsed ? parsed.minutes : 0
    readonly property int currentTotalMinutes: currentHours * 60 + currentMinutes
    readonly property var slots: CalendarHelpers.timeSlots(15)
    readonly property int slotHeight: Theme.scaled(30)
    readonly property int slotSpacing: Theme.scaled(2)

    function commitStep(deltaMinutes) {
        const next = CalendarHelpers.stepTimeMinutes(currentHours, currentMinutes, deltaMinutes);
        root.picked(next.hours, next.minutes, false);
    }

    function commitTyped(closeAfter) {
        const next = CalendarHelpers.parseTimeText(directInput.text);
        if (!next) {
            directInput.text = CalendarHelpers.formatHoursMinutes(
                currentHours, currentMinutes, Settings.clock24);
            return;
        }
        root.picked(next.hours, next.minutes, closeAfter);
    }

    function toggleMeridiem(isPm) {
        const h12 = currentHours % 12;
        const nextHours = isPm ? h12 + 12 : h12;
        if (nextHours !== currentHours)
            root.picked(nextHours, currentMinutes, false);
    }

    function durationTag(slotMinutes) {
        if (referenceStartMinutes < 0 || slotMinutes <= referenceStartMinutes)
            return "";
        const diff = slotMinutes - referenceStartMinutes;
        const hrs = Math.floor(diff / 60);
        const mins = diff % 60;
        if (hrs === 0)
            return I18n.format("%1 min", [mins]);
        if (mins === 0)
            return I18n.format("%1 h", [hrs]);
        return I18n.format("%1 h %2 m", [hrs, mins]);
    }

    function scrollToCurrentSlot() {
        const targetIndex = Math.max(0, Math.min(slots.length - 1,
            Math.floor(currentTotalMinutes / 15)));
        const rowPitch = slotHeight + slotSpacing;
        const idealY = targetIndex * rowPitch - Math.round((slotFlick.height - slotHeight) / 2);
        const maxY = Math.max(0, slotFlick.contentHeight - slotFlick.height);
        slotFlick.contentY = Math.max(0, Math.min(maxY, idealY));
    }

    onTimeTextChanged: {
        if (!directInput.activeFocus) {
            directInput.text = CalendarHelpers.formatHoursMinutes(
                currentHours, currentMinutes, Settings.clock24);
        }
    }

    onVisibleChanged: {
        if (visible) {
            directInput.text = CalendarHelpers.formatHoursMinutes(
                currentHours, currentMinutes, Settings.clock24);
            Qt.callLater(scrollToCurrentSlot);
        }
    }

    implicitHeight: pickerCol.implicitHeight + Theme.scaled(16)
    radius: Theme.cardRadius
    color: Theme.tile
    border.width: 1
    border.color: Theme.hairlineSoft

    Column {
        id: pickerCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Theme.scaled(8)
        spacing: Theme.scaled(8)

        // Stepper + direct-entry bar
        Row {
            width: parent.width
            spacing: Theme.scaled(6)

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                symbol: "remove"
                tint: Theme.textMid
                controlSize: Theme.scaled(30)
                accessibleName: I18n.tr("15 minutes earlier")
                onTriggered: root.commitStep(-15)
            }

            Rectangle {
                width: Math.max(Theme.scaled(84),
                    parent.width - Theme.scaled(30) * 2 - parent.spacing * 2
                    - (meridiemRow.visible ? meridiemRow.width + parent.spacing : 0))
                height: Theme.scaled(32)
                radius: Theme.rowRadius
                color: directInput.activeFocus ? Theme.chipHover : Theme.chip
                border.width: directInput.activeFocus ? 1 : Theme.cardEdgeWidth
                border.color: directInput.activeFocus ? Theme.accentText : Theme.cardEdge

                TextInput {
                    id: directInput
                    anchors.fill: parent
                    anchors.leftMargin: Theme.scaled(8)
                    anchors.rightMargin: Theme.scaled(8)
                    horizontalAlignment: TextInput.AlignHCenter
                    verticalAlignment: TextInput.AlignVCenter
                    inputMethodHints: Qt.ImhTime
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textHi
                    selectionColor: Theme.accentBg
                    selectByMouse: true
                    activeFocusOnTab: true
                    clip: true
                    Accessible.role: Accessible.EditableText
                    Accessible.name: I18n.tr("Custom time")

                    Component.onCompleted: {
                        text = CalendarHelpers.formatHoursMinutes(
                            root.currentHours, root.currentMinutes, Settings.clock24);
                    }

                    onEditingFinished: root.commitTyped(false)
                    Keys.onReturnPressed: event => {
                        if (event.modifiers & Qt.ControlModifier) {
                            root.commitTyped(false);
                            event.accepted = false;
                            return;
                        }
                        root.commitTyped(true);
                    }
                    Keys.onEnterPressed: event => {
                        if (event.modifiers & Qt.ControlModifier) {
                            root.commitTyped(false);
                            event.accepted = false;
                            return;
                        }
                        root.commitTyped(true);
                    }
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Up) {
                            root.commitStep(15);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Down) {
                            root.commitStep(-15);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_PageUp) {
                            root.commitStep(60);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_PageDown) {
                            root.commitStep(-60);
                            event.accepted = true;
                        }
                    }

                    WheelHandler {
                        property real travel: 0
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: event => {
                            travel += event.angleDelta.y;
                            while (Math.abs(travel) >= 120) {
                                root.commitStep(travel > 0 ? 15 : -15);
                                travel -= travel > 0 ? 120 : -120;
                            }
                        }
                    }
                }
            }

            IconButton {
                anchors.verticalCenter: parent.verticalCenter
                symbol: "add"
                tint: Theme.textMid
                controlSize: Theme.scaled(30)
                accessibleName: I18n.tr("15 minutes later")
                onTriggered: root.commitStep(15)
            }

            Row {
                id: meridiemRow
                visible: !Settings.clock24
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                Repeater {
                    model: [
                        { pm: false, label: "AM" },
                        { pm: true, label: "PM" }
                    ]

                    delegate: Rectangle {
                        id: meridiemBtn
                        required property var modelData
                        readonly property bool chosen: (root.currentHours >= 12) === modelData.pm

                        width: Theme.scaled(34)
                        height: Theme.scaled(30)
                        radius: Theme.chipRadius
                        color: chosen ? Theme.selectedFill
                            : meridiemMouse.containsMouse ? Theme.chipHover : Theme.chip
                        border.width: Theme.focusWidth(activeFocus) > 0
                            ? Theme.focusWidth(activeFocus)
                            : chosen ? Theme.selectedBorderWidth : 0
                        border.color: Theme.focusWidth(activeFocus) > 0
                            ? Theme.focusRing : Theme.selectedMark
                        activeFocusOnTab: true
                        Accessible.role: Accessible.RadioButton
                        Accessible.checked: chosen
                        Accessible.name: modelData.label
                        Accessible.onPressAction: root.toggleMeridiem(meridiemBtn.modelData.pm)

                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                                    || event.key === Qt.Key_Space) {
                                root.toggleMeridiem(meridiemBtn.modelData.pm);
                                event.accepted = true;
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            text: meridiemBtn.modelData.label
                            font.family: Theme.fontNumeric
                            font.pixelSize: Theme.typography.metadata
                            font.weight: meridiemBtn.chosen
                                ? Theme.weightSemibold : Theme.weightMedium
                            color: meridiemBtn.chosen ? Theme.textHi : Theme.textFaint
                        }

                        MouseArea {
                            id: meridiemMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.toggleMeridiem(meridiemBtn.modelData.pm)
                        }
                    }
                }
            }
        }

        HDivider {
            width: parent.width
        }

        // Scrollable 15-minute slot list with themed ScrollChrome
        Item {
            width: parent.width
            height: Theme.scaled(164)

            Flickable {
                id: slotFlick
                anchors.fill: parent
                contentWidth: width
                contentHeight: slotColumn.implicitHeight
                flickableDirection: Flickable.VerticalFlick
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height
                clip: true

                Column {
                    id: slotColumn
                    width: Math.max(0, slotFlick.width - Theme.scaled(10))
                    spacing: root.slotSpacing

                    Repeater {
                        model: root.slots

                        delegate: Rectangle {
                            id: slotRow
                            required property var modelData
                            readonly property bool chosen:
                                modelData.totalMinutes === root.currentTotalMinutes
                            readonly property string durationText:
                                root.durationTag(modelData.totalMinutes)
                            readonly property string formattedTime:
                                CalendarHelpers.formatHoursMinutes(
                                    modelData.hours, modelData.minutes, Settings.clock24)

                            width: slotColumn.width
                            height: root.slotHeight
                            radius: Theme.chipRadius
                            color: chosen ? Theme.selectedFill
                                : slotMouse.containsMouse ? Theme.chipHover : "transparent"
                            border.width: Theme.focusWidth(activeFocus)
                            border.color: Theme.focusRing
                            activeFocusOnTab: true
                            Accessible.role: Accessible.Button
                            Accessible.name: durationText !== ""
                                ? formattedTime + ", " + durationText : formattedTime
                            Accessible.onPressAction: root.picked(
                                slotRow.modelData.hours, slotRow.modelData.minutes, true)

                            Keys.onPressed: event => {
                                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                                        || event.key === Qt.Key_Space) {
                                    root.picked(slotRow.modelData.hours,
                                        slotRow.modelData.minutes, true);
                                    event.accepted = true;
                                }
                            }

                            Rectangle {
                                visible: slotRow.chosen
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.selectedEdgeWidth
                                height: Theme.scaled(16)
                                radius: 2
                                color: Theme.selectedMark
                            }

                            Text {
                                anchors.left: parent.left
                                anchors.leftMargin: Theme.scaled(10)
                                anchors.verticalCenter: parent.verticalCenter
                                text: slotRow.formattedTime
                                font.family: Theme.fontNumeric
                                font.pixelSize: Theme.typography.secondary
                                font.weight: slotRow.chosen
                                    ? Theme.weightSemibold : Theme.weightMedium
                                font.features: Theme.tabularNumberFeatures
                                color: slotRow.chosen ? Theme.textHi : Theme.textMid
                            }

                            Text {
                                visible: slotRow.durationText !== ""
                                anchors.right: chosenCheck.visible
                                    ? chosenCheck.left : parent.right
                                anchors.rightMargin: Theme.scaled(8)
                                anchors.verticalCenter: parent.verticalCenter
                                text: slotRow.durationText
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.metadata
                                color: Theme.textFaint
                            }

                            Sym {
                                id: chosenCheck
                                visible: slotRow.chosen
                                anchors.right: parent.right
                                anchors.rightMargin: Theme.scaled(8)
                                anchors.verticalCenter: parent.verticalCenter
                                name: "check"
                                size: Theme.iconSmall
                                color: Theme.accentText
                            }

                            MouseArea {
                                id: slotMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    slotRow.forceActiveFocus();
                                    root.picked(slotRow.modelData.hours,
                                        slotRow.modelData.minutes, true);
                                }
                            }
                        }
                    }
                }
            }

            ScrollChrome {
                anchors.fill: slotFlick
                target: slotFlick
                edgeColor: root.edgeColor
                thumbColor: Theme.accent
            }
        }
    }
}
