pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import "../Common"
import "../Common/CountdownHelpers.js" as Countdown
import "Drawer/DrawerFormat.js" as DrawerFormat

// Native reminder manager (docs/shell-states.md, "Popovers"): the header with
// Clear all, the time as one segmented choice with an Other field beside it,
// the message and the one primary Add, then the canonical records sorted by
// the helper — or, with nothing pending, a quiet dashed box that says how to
// start.
Surface {
    id: root

    implicitWidth: Island.active && availableWidth > 0 ? availableWidth : availableWidth > 0
        ? Math.min(Theme.popWidth, availableWidth) : Theme.popWidth
    padding: Theme.surfacePadding
    spacing: 10
    property bool clearArmed: false

    // The time row. The indicator's default length picks the first choice;
    // until someone picks a preset or types, it follows that setting.
    readonly property var initialChoice:
        Countdown.initialReminderChoice(Settings.modOpts.indicators.reminderMinutes)
    property int lastPreset: initialChoice.preset
    readonly property var choice: Countdown.reminderChoice(lastPreset, otherInput.text)
    readonly property int selectedMinutes: choice.minutes

    // Countdowns read in whole minutes until their final minute, then in
    // seconds. A seconds clock re-read every row once a second for as long as
    // the panel was open, hidden in the popout's back slot included; wake
    // instead when the soonest label next changes, and only while visible.
    property double nowMs: Date.now()

    function scheduleTick() {
        tick.stop();
        nowMs = Date.now();
        if (!visible)
            return;
        const wait = Countdown.soonestChangeMs(
            Reminders.records.map(record => record.due), nowMs);
        if (wait > 0) {
            // Qt's coarse timers may fire a little early; the floor keeps an
            // early wake from spinning before its label has changed.
            tick.interval = Math.max(50, wait);
            tick.start();
        }
    }

    // "14 min", "1 h 5 min", "45 sec": the units the presets spell out, in
    // the steps Countdown.nextChangeMs wakes on.
    function remainingText(due) {
        const left = Countdown.remainingParts(Number(due) * 1000 - nowMs);
        if (left.hours > 0)
            return left.minutes > 0
                ? I18n.format("%1 h %2 min", [left.hours, left.minutes])
                : I18n.format("%1 h", [left.hours]);
        if (left.minutes > 0)
            return I18n.format("%1 min", [left.minutes]);
        return I18n.format("%1 sec", [left.seconds]);
    }

    function presetLabel(minutes) {
        return minutes === 60 ? I18n.tr("1 hour") : I18n.format("%1 min", [minutes]);
    }

    function presetName(minutes) {
        return minutes === 60 ? I18n.tr("1 hour") : I18n.format("%1 minutes", [minutes]);
    }

    // A preset replaces whatever the Other field held.
    function choosePreset(minutes) {
        lastPreset = minutes;
        otherInput.text = "";
    }

    onVisibleChanged: scheduleTick()
    Component.onCompleted: scheduleTick()

    Connections {
        target: Reminders

        function onRecordsChanged() {
            root.scheduleTick();
        }
    }

    Connections {
        target: WallClock
        enabled: root.visible

        function onJumped() {
            root.scheduleTick();
        }
    }

    Timer {
        id: tick
        onTriggered: root.scheduleTick()
    }

    function addReminder() {
        if (selectedMinutes <= 0)
            return;
        Reminders.add(selectedMinutes, messageInput.text.trim());
        messageInput.text = "";
    }

    // The fields' shared shape: the row's height and corner, the tile fill,
    // and a 1 px ring while focused.
    component Field: Rectangle {
        property bool focused: false
        property bool invalid: false

        height: Theme.inlineActionHeight
        radius: Theme.chipRadius
        color: focused ? Theme.chipHover : Theme.tile
        border.width: focused || invalid ? 1 : Theme.cardEdgeWidth
        border.color: invalid ? Theme.red : focused ? Theme.focusRing : Theme.cardEdge
    }

    PopoverHeader {
        id: head
        glyph: "notifications_active"
        glyphColor: panes.split ? Theme.ok : Reminders.count > 0 ? Theme.accentText : Theme.textMid
        title: I18n.tr("Reminders")

        ActionButton {
            id: clearAction
            visible: Reminders.count > 0
            label: root.clearArmed ? I18n.tr("Confirm clear all") : I18n.tr("Clear all")
            tint: Theme.redText
            fill: Theme.redBgSoft
            hPadding: 24
            onTriggered: {
                if (root.clearArmed) {
                    root.clearArmed = false;
                    Reminders.clear();
                } else {
                    root.clearArmed = true;
                    clearGuard.restart();
                }
            }
        }
    }

    IslandPanes {
        id: panes
        split: Island.active && root.width >= Theme.px(710) && Reminders.count > 0
            && root.availableHeight >= Theme.px(430)
        fraction: 0.37
        leading: ReminderDial {
            visible: panes.split
            nowMs: root.nowMs
            remaining: visible ? root.remainingText(Reminders.nextDue) : ""
        }
    }

    Column {
        parent: panes.secondColumn
        width: parent.width
        spacing: root.spacing

        SectionLabel {
            text: I18n.tr("REMIND ME IN")
        }

        Item {
            width: parent.width
            height: Theme.inlineActionHeight

            // The presets as one segmented choice (Drawer/DrawerPower.qml's power
            // mode): the chosen one raised out of the track, never filled with
            // the accent, so only Add reads as a button. A radio group to
            // assistive tech and the arrow keys (DrawerFormat.segmentTarget).
            Rectangle {
                id: presetTrack

                readonly property int inset: 3

                anchors.left: parent.left
                anchors.right: otherField.left
                anchors.rightMargin: Theme.controlSpacing
                height: parent.height
                radius: Theme.chipRadius + inset
                color: Theme.tile
                border.width: Theme.cardEdgeWidth
                border.color: Theme.cardEdge
                Accessible.role: Accessible.Grouping
                Accessible.name: I18n.tr("Remind me in")

                Row {
                    id: presetRow
                    anchors.fill: parent
                    anchors.margins: presetTrack.inset
                    spacing: presetTrack.inset

                    Repeater {
                        id: presetRepeater

                        model: Countdown.PRESET_MINUTES

                        delegate: Rectangle {
                            id: preset

                            required property int modelData
                            required property int index
                            readonly property bool on: root.choice.preset === modelData
                            readonly property int ring: Theme.focusWidth(activeFocus)

                            width: (presetRow.width - presetRow.spacing * (presetRepeater.count - 1))
                                / presetRepeater.count
                            height: presetRow.height
                            radius: Theme.concentricRadius(presetTrack.radius, presetTrack.inset)
                            color: on ? Theme.segmentSelected : "transparent"
                            border.width: ring > 0 ? ring : on ? 1 : 0
                            border.color: ring > 0 ? Theme.focusRing : Theme.hairlineSoft
                            // One stop for the group: the chosen time, or the
                            // first while the Other field holds the time.
                            activeFocusOnTab: on || (root.choice.preset === 0 && index === 0)
                            Accessible.role: Accessible.RadioButton
                            Accessible.checked: on
                            Accessible.name: root.presetName(modelData)
                            Accessible.onPressAction: root.choosePreset(preset.modelData)

                            Behavior on color {
                                ColorAnimation { duration: Theme.chipFadeDuration }
                            }

                            Keys.onPressed: event => {
                                const next = DrawerFormat.segmentTarget(event.key, index,
                                    presetRepeater.count);
                                if (next < 0)
                                    return;
                                if (next !== index)
                                    presetRepeater.itemAt(next).forceActiveFocus();
                                else
                                    presetState.pulseCenter();
                                root.choosePreset(Countdown.PRESET_MINUTES[next]);
                                event.accepted = true;
                            }

                            StateLayer {
                                id: presetState
                                anchors.fill: parent
                                radius: parent.radius
                                hovered: presetMouse.containsMouse && !preset.on
                                pressed: presetMouse.pressed
                                tint: Theme.textHi
                                pressPoint: Qt.point(presetMouse.mouseX, presetMouse.mouseY)
                            }

                            Text {
                                anchors.centerIn: parent
                                width: Math.min(implicitWidth, parent.width - 4)
                                elide: Text.ElideRight
                                text: root.presetLabel(preset.modelData)
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.control
                                font.weight: preset.on ? Theme.weightSemibold : Theme.weightMedium
                                color: preset.on ? Theme.textHi : Theme.textLow
                            }

                            MouseArea {
                                id: presetMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    preset.forceActiveFocus();
                                    root.choosePreset(preset.modelData);
                                }
                            }
                        }
                    }
                }
            }

            // Any other length. Empty while a preset is chosen; a number typed
            // here takes over, and clearing it returns to the last preset.
            Field {
                id: otherField
                anchors.right: parent.right
                // Wider only when larger text or a longer word needs it.
                width: Math.max(Theme.scaled(84), Math.ceil(otherPlaceholder.implicitWidth
                    + unitText.implicitWidth) + 26)
                focused: otherInput.activeFocus
                invalid: otherInput.text.trim() !== "" && root.selectedMinutes <= 0

                TextInput {
                    id: otherInput
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.right: unitText.left
                    anchors.rightMargin: 6
                    height: parent.height
                    verticalAlignment: TextInput.AlignVCenter
                    text: root.initialChoice.other
                    inputMethodHints: Qt.ImhDigitsOnly
                    validator: IntValidator { bottom: 1 }
                    // Four digits fit beside the unit: up to about a week.
                    maximumLength: 4
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.control
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textHi
                    selectionColor: Theme.accentBg
                    activeFocusOnTab: true
                    clip: true
                    Accessible.role: Accessible.EditableText
                    Accessible.name: I18n.tr("Other time, in minutes")
                    Keys.onReturnPressed: root.addReminder()
                    Keys.onEnterPressed: root.addReminder()

                    Text {
                        id: otherPlaceholder
                        visible: otherInput.text === ""
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        text: I18n.tr("Other")
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.control
                        color: Theme.textFaint
                    }
                }

                Text {
                    id: unitText
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.tr("min")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textFaint
                    Accessible.ignored: true
                }
            }
        }

        Item {
            width: parent.width
            height: Theme.inlineActionHeight

            Field {
                anchors.left: parent.left
                anchors.right: addButton.left
                anchors.rightMargin: Theme.controlSpacing
                focused: messageInput.activeFocus

                TextInput {
                    id: messageInput
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                    color: Theme.textHi
                    selectionColor: Theme.accentBg
                    activeFocusOnTab: true
                    clip: true
                    Accessible.role: Accessible.EditableText
                    Accessible.name: I18n.tr("Optional reminder message")
                    Keys.onReturnPressed: root.addReminder()
                    Keys.onEnterPressed: root.addReminder()

                    Text {
                        visible: messageInput.text === ""
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        text: I18n.tr("What for? (optional)")
                        font: messageInput.font
                        color: Theme.textFaint
                    }
                }
            }

            ActionButton {
                id: addButton
                anchors.right: parent.right
                primary: true
                glyph: "add"
                label: I18n.tr("Add")
                enabled: root.selectedMinutes > 0
                Accessible.name: I18n.tr("Add reminder")
                onTriggered: root.addReminder()
            }
        }

        // A step more air above the list than between the controls.
        Item {
            visible: Reminders.count > 0
            width: parent.width
            height: upcomingLabel.height + 4

            SectionLabel {
                id: upcomingLabel
                anchors.bottom: parent.bottom
                text: I18n.tr("UPCOMING")
                detail: String(Reminders.count)
            }
        }

        Flickable {
            id: reminderList
            // What the panel leaves for the list once everything else is placed:
            // past it, the rows scroll.
            readonly property real room: root.availableHeight > 0
                ? Math.max(Theme.scaled(80), root.availableHeight - root.padding * 2 - head.height - root.spacing - y
                    - (errorText.visible ? errorText.height + root.spacing : 0))
                : reminderColumn.implicitHeight
            width: parent.width
            height: Reminders.count > 0
                ? Math.min(reminderColumn.implicitHeight, room, panes.split ? Theme.px(207) : Infinity) : 0
            visible: height > 0
            contentWidth: width
            contentHeight: reminderColumn.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            Column {
                id: reminderColumn
                width: parent.width
                spacing: 6

                Repeater {
                    model: Reminders.records

                    delegate: Rectangle {
                        id: reminderRow
                        required property var modelData
                        required property int index
                        // The helper sorts by due time: the first is the next.
                        readonly property bool soonest: index === 0
                        readonly property string message: String(modelData.message || "").trim()

                        width: parent.width
                        height: Theme.scaled(44)
                        radius: Theme.chipRadius
                        color: Theme.tile

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 12
                            anchors.right: dueText.left
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            text: reminderRow.message !== "" ? reminderRow.message : I18n.tr("Reminder")
                            elide: Text.ElideRight
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.primary
                            font.weight: Theme.weightSemibold
                            color: Theme.textHi
                        }

                        Text {
                            id: dueText
                            anchors.right: leftPill.left
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            text: Qt.formatDateTime(new Date(Number(reminderRow.modelData.due) * 1000),
                                Settings.timeFormat)
                            font.family: Theme.fontNumeric
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightMedium
                            font.features: Theme.tabularNumberFeatures
                            color: Theme.textFaint
                        }

                        // The time left; the next reminder's in the accent.
                        Rectangle {
                            id: leftPill
                            anchors.right: cancelButton.left
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            width: leftText.implicitWidth + 18
                            height: Math.max(Theme.scaled(22), leftText.implicitHeight + 4)
                            radius: height / 2
                            color: reminderRow.soonest ? Theme.accent : Theme.tile

                            Text {
                                id: leftText
                                anchors.centerIn: parent
                                text: root.remainingText(reminderRow.modelData.due)
                                font.family: Theme.fontNumeric
                                font.pixelSize: Theme.typography.metadata
                                font.weight: Theme.weightSemibold
                                font.features: Theme.tabularNumberFeatures
                                color: reminderRow.soonest ? Theme.textOnAccent : Theme.textMid
                            }
                        }

                        // A quiet ×, red only under the pointer.
                        Rectangle {
                            id: cancelButton

                            readonly property bool hot: cancelMouse.containsMouse || activeFocus

                            anchors.right: parent.right
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.scaled(28)
                            height: width
                            radius: width / 2
                            color: hot ? Theme.redBg : "transparent"
                            border.width: Theme.focusWidth(activeFocus)
                            border.color: Theme.focusRing
                            activeFocusOnTab: true
                            Accessible.role: Accessible.Button
                            Accessible.name: reminderRow.message !== ""
                                ? I18n.format("Cancel %1", [reminderRow.message])
                                : I18n.tr("Cancel reminder")
                            Accessible.onPressAction: Reminders.cancel(reminderRow.modelData.id)

                            Behavior on color {
                                ColorAnimation { duration: Theme.chipFadeDuration }
                            }

                            Keys.onPressed: event => {
                                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                                        || event.key === Qt.Key_Space) {
                                    Reminders.cancel(reminderRow.modelData.id);
                                    event.accepted = true;
                                }
                            }

                            Sym {
                                anchors.centerIn: parent
                                name: "close"
                                size: Theme.iconMedium
                                color: cancelButton.hot ? Theme.redText : Theme.textLow
                            }

                            MouseArea {
                                id: cancelMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Reminders.cancel(reminderRow.modelData.id)
                            }
                        }
                    }
                }
            }

            ScrollChrome {
                anchors.fill: parent
                target: reminderList
            }
        }

        // Nothing pending: a dashed edge, so the box reads as a place for
        // reminders to come rather than as one more control.
        Item {
            id: emptyState
            visible: Reminders.count === 0
            width: parent.width
            height: emptyText.implicitHeight + 28

            // The default geometry renderer strokes the dashes
            // (Settings/IdleTimeline.qml).
            Shape {
                anchors.fill: parent

                ShapePath {
                    strokeColor: Theme.hairline
                    strokeWidth: 1
                    strokeStyle: ShapePath.DashLine
                    dashPattern: [3, 3]
                    fillColor: "transparent"

                    PathRectangle {
                        x: 0.5
                        y: 0.5
                        width: Math.max(0, emptyState.width - 1)
                        height: Math.max(0, emptyState.height - 1)
                        radius: Theme.chipRadius
                    }
                }
            }

            Sym {
                id: emptyGlyph
                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                name: "schedule"
                size: Theme.iconLarge + 2
                color: Theme.textDisabled
            }

            Column {
                id: emptyText
                anchors.left: emptyGlyph.right
                anchors.leftMargin: 12
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1

                Text {
                    width: parent.width
                    text: I18n.tr("Nothing scheduled")
                    wrapMode: Text.Wrap
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightSemibold
                    color: Theme.textMid
                }

                Text {
                    width: parent.width
                    text: I18n.tr("Pick a time and press Add.")
                    wrapMode: Text.Wrap
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textFaint
                }
            }
        }

        Text {
            id: errorText
            visible: Reminders.error !== ""
            width: parent.width
            text: Reminders.error
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.redText
        }
    }

    Timer {
        id: clearGuard
        interval: 3500
        onTriggered: root.clearArmed = false
    }
}
