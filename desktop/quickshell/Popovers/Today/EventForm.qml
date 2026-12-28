pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import ".."

// Making or changing an event, under the day. The day is chosen in the month
// above: `picking` says which end of the event that is for. What most events
// don't need (more days, a note) stays behind a link until it is asked for.
Item {
    id: root

    required property var draft
    // "" , "start" or "end": what a day chosen in the month is for.
    property string picking: ""
    property string error: ""
    signal pickRequested(string which)
    signal cancelled()
    signal saveRequested()

    property bool moreDays: false
    property bool noting: false
    readonly property bool days: draft.allDay || draft.severalDays || moreDays
    readonly property var calendars: Calendar.writableCalendars
    readonly property real gap: Theme.scaled(7)
    readonly property real quarter: Math.floor((form.width - 3 * gap) / 4)

    function sync() {
        what.text = draft.title;
        where.text = draft.location;
        note.text = draft.description;
        from.text = draft.startTime;
        until.text = draft.endTime;
        moreDays = draft.severalDays;
        noting = draft.description !== "";
        Qt.callLater(() => {
            if (root.visible)
                what.input.forceActiveFocus();
        });
    }

    function save() {
        if (from.input.activeFocus)
            from.commit();
        if (until.input.activeFocus)
            until.commit();
        if (!from.invalid && !until.invalid)
            root.saveRequested();
    }

    function dayText(date) {
        const now = WallClock.date;
        const ahead = Math.round((new Date(date.getFullYear(), date.getMonth(), date.getDate())
            - new Date(now.getFullYear(), now.getMonth(), now.getDate())) / 86400000);
        return ahead === 0 ? I18n.tr("Today") : ahead === 1 ? I18n.tr("Tomorrow") : I18n.formatDate(date, "ddd d MMM");
    }

    Component.onCompleted: sync()

    Connections {
        target: root.draft
        function onGenerationChanged() {
            root.sync();
        }
    }

    Keys.onPressed: event => {
        if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            root.save();
            event.accepted = true;
        }
    }

    width: parent ? parent.width : 0
    implicitHeight: form.height + Theme.scaled(8)

    // A day of the event: pressing it asks the month for another.
    component DayButton: Rectangle {
        id: button

        property string which: ""
        property var date: new Date()
        property string name: ""
        readonly property bool open: root.picking === which

        width: parent ? parent.width : 0
        height: Theme.scaled(34)
        radius: Theme.controlRowRadius
        color: buttonMouse.containsMouse || open ? Theme.controlTileHover : Theme.controlTile
        border.width: open ? 1.5 : Theme.focusWidth(activeFocus)
        border.color: open ? Theme.selectedMark : Theme.focusRing
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: name + ": " + dayLabel.text
        Accessible.onPressAction: root.pickRequested(which)

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space)
                root.pickRequested(button.which);
            else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down)
                button.move(event.key === Qt.Key_Up ? 1 : -1);
            else
                return;
            event.accepted = true;
        }

        function move(days) {
            const next = new Date(date.getFullYear(), date.getMonth(), date.getDate() + days);
            if (which === "end")
                root.draft.setEndDay(next);
            else
                root.draft.setStartDay(next);
        }

        Text {
            id: dayLabel
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(10)
            anchors.right: calendarMark.left
            anchors.verticalCenter: parent.verticalCenter
            text: root.dayText(button.date)
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            color: Theme.textHi
            Accessible.ignored: true
        }

        Sym {
            id: calendarMark
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(9)
            anchors.verticalCenter: parent.verticalCenter
            name: "calendar"
            size: Theme.iconSmall
            color: button.open ? Theme.accentText : Theme.textDim
        }

        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                button.forceActiveFocus();
                root.pickRequested(button.which);
            }
        }
    }

    Flow {
        id: form
        x: Theme.scaled(4)
        y: Theme.scaled(4)
        width: parent.width - 2 * x
        spacing: root.gap

        FormCell {
            width: root.quarter * 2 + root.gap
            label: I18n.tr("What")
            WellField {
                id: what
                objectName: "todayWhat"
                width: parent.width
                raised: true
                accessibleName: I18n.tr("Event title")
                onEdited: root.draft.title = text
                onAccepted: root.save()
            }
        }

        FormCell {
            width: root.quarter * 2 + root.gap
            label: I18n.tr("Where, or a link")
            WellField {
                id: where
                objectName: "todayWhere"
                width: parent.width
                raised: true
                placeholder: I18n.tr("Optional")
                accessibleName: I18n.tr("Where, or a link")
                onEdited: root.draft.location = text
                onAccepted: root.save()
            }
        }

        FormCell {
            id: startCell
            width: root.quarter
            label: root.days ? I18n.tr("First day") : I18n.tr("Day")
            DayButton {
                objectName: "todayDay"
                which: "start"
                name: startCell.label
                date: root.draft.startDay
            }
        }

        FormCell {
            visible: !root.draft.allDay
            width: root.quarter
            label: I18n.tr("From")
            TimeField {
                id: from
                objectName: "todayFrom"
                width: parent.width
                accessibleName: I18n.tr("Start time")
                value: root.draft.startTime
                take: text => root.draft.setStartTime(text)
                step: (text, minutes) => root.draft.stepped(text, minutes)
            }
        }

        FormCell {
            id: endCell
            visible: root.days
            width: root.quarter
            label: I18n.tr("Last day")
            DayButton {
                objectName: "todayLastDay"
                which: "end"
                name: endCell.label
                date: root.draft.endDay
            }
        }

        FormCell {
            visible: !root.draft.allDay
            width: root.quarter
            label: I18n.tr("Until")
            TimeField {
                id: until
                objectName: "todayUntil"
                width: parent.width
                accessibleName: I18n.tr("End time")
                value: root.draft.endTime
                take: text => root.draft.setEndTime(text)
                step: (text, minutes) => root.draft.stepped(text, minutes)
            }
        }

        // The calendars that can be written to, by colour and name. In the
        // last quarter while they fit there, otherwise on a line of their own.
        FormCell {
            id: calendarCell
            readonly property bool fits: root.calendars.length <= 2 && choice.natural <= root.quarter
                && (root.draft.allDay || !root.days)
            visible: root.calendars.length > 1
            width: fits ? (root.draft.allDay ? root.quarter * 2 + root.gap : root.quarter) : form.width
            label: I18n.tr("Calendar")

            Rectangle {
                id: choice
                readonly property real inset: Theme.scaled(3)
                readonly property real natural: {
                    let most = 0;
                    for (let i = 0; i < choices.count; i++) {
                        const segment = segmentAt(i);
                        most = Math.max(most, segment ? segment.natural : 0);
                    }
                    return most * choices.count + inset * (choices.count + 1);
                }

                function segmentAt(index: int): var {
                    return choices.itemAt(index);
                }

                width: parent.width
                height: calendarFlow.implicitHeight + 2 * inset
                radius: Theme.controlRowRadius
                color: Theme.controlTile
                Accessible.role: Accessible.Grouping
                Accessible.name: I18n.tr("Calendar")

                Flow {
                    id: calendarFlow
                    x: choice.inset
                    y: choice.inset
                    width: parent.width - 2 * x
                    spacing: choice.inset

                    Repeater {
                        id: choices
                        model: root.calendars

                        delegate: Rectangle {
                            id: segment
                            required property var modelData
                            readonly property bool on: root.draft.calendarUid === modelData.uid
                            readonly property real natural: segmentRow.implicitWidth + Theme.scaled(16)

                            objectName: "calendar-" + modelData.name
                            width: calendarCell.fits ? (calendarFlow.width - calendarFlow.spacing * (choices.count - 1)) / choices.count
                                : Math.min(natural, calendarFlow.width)
                            height: Theme.scaled(28)
                            radius: Theme.concentricRadius(choice.radius, choice.inset)
                            color: on || segmentMouse.containsMouse ? Theme.controlTileHover : "transparent"
                            border.width: Theme.focusWidth(activeFocus)
                            border.color: Theme.focusRing
                            activeFocusOnTab: true
                            Accessible.role: Accessible.RadioButton
                            Accessible.checked: on
                            Accessible.name: modelData.name
                            Accessible.onPressAction: root.draft.calendarUid = segment.modelData.uid

                            Keys.onPressed: event => {
                                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                                    root.draft.calendarUid = segment.modelData.uid;
                                    event.accepted = true;
                                }
                            }

                            Row {
                                id: segmentRow
                                anchors.centerIn: parent
                                spacing: Theme.scaled(6)

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Theme.scaled(8)
                                    height: width
                                    radius: Theme.scaled(2.5)
                                    color: segment.modelData.color
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, Theme.scaled(150))
                                    text: segment.modelData.name
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.secondary
                                    font.weight: Theme.weightSemibold
                                    color: segment.on ? Theme.textHi : Theme.textMid
                                    Accessible.ignored: true
                                }
                            }

                            MouseArea {
                                id: segmentMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    segment.forceActiveFocus();
                                    root.draft.calendarUid = segment.modelData.uid;
                                }
                            }
                        }
                    }
                }
            }
        }

        FormCell {
            visible: root.noting
            width: form.width
            label: I18n.tr("Note")

            Rectangle {
                width: parent.width
                height: Math.min(Theme.scaled(120), Math.max(Theme.scaled(52), note.contentHeight + Theme.scaled(18)))
                radius: Theme.controlRowRadius
                color: Theme.controlTile
                border.width: note.activeFocus ? 1.5 : 0
                border.color: Theme.accentText

                Flickable {
                    id: noteFlick
                    anchors.fill: parent
                    anchors.margins: Theme.scaled(9)
                    contentWidth: width
                    contentHeight: note.contentHeight
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true

                    TextEdit {
                        id: note
                        objectName: "todayNote"
                        width: noteFlick.width
                        height: Math.max(noteFlick.height, contentHeight)
                        wrapMode: TextEdit.Wrap
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.control
                        color: Theme.textHi
                        selectionColor: Theme.accentBg
                        selectedTextColor: Theme.textHi
                        selectByMouse: true
                        activeFocusOnTab: true
                        Accessible.role: Accessible.EditableText
                        Accessible.name: I18n.tr("Note")
                        onTextChanged: root.draft.description = text
                        onCursorRectangleChanged: {
                            if (cursorRectangle.y < noteFlick.contentY)
                                noteFlick.contentY = cursorRectangle.y;
                            else if (cursorRectangle.y + cursorRectangle.height > noteFlick.contentY + noteFlick.height)
                                noteFlick.contentY = cursorRectangle.y + cursorRectangle.height - noteFlick.height;
                        }
                        Keys.onPressed: event => {
                            // A tab is a way on, not a character.
                            if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                                const next = note.nextItemInFocusChain(event.key === Qt.Key_Tab);
                                if (next)
                                    next.forceActiveFocus();
                                event.accepted = true;
                            }
                        }
                    }
                }
            }
        }

        Text {
            visible: text !== ""
            width: form.width
            text: root.error !== "" ? root.error : Calendar.mutationError
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.redText
            Accessible.role: Accessible.AlertMessage
            Accessible.name: text
        }

        // ---- the last line --------------------------------------------------
        Item {
            width: form.width
            height: Math.max(extras.height, buttons.height)

            Flow {
                id: extras
                anchors.left: parent.left
                anchors.right: buttons.left
                anchors.rightMargin: Theme.scaled(10)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.scaled(14)

                Row {
                    spacing: Theme.scaled(7)

                    Toggle {
                        id: allDay
                        objectName: "todayAllDay"
                        anchors.verticalCenter: parent.verticalCenter
                        metrics: Theme.switchCompact
                        checked: root.draft.allDay
                        accessibleName: I18n.tr("All day")
                        onToggled: value => root.draft.allDay = value
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.tr("All day")
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        font.weight: Theme.weightMedium
                        color: Theme.textHi
                        Accessible.ignored: true
                    }
                }

                LinkText {
                    objectName: "todayMoreDays"
                    visible: !root.days
                    height: allDay.height
                    verticalAlignment: Text.AlignVCenter
                    text: I18n.tr("More days")
                    font.pixelSize: Theme.typography.secondary
                    onClicked: root.moreDays = true
                }

                LinkText {
                    objectName: "todayAddNote"
                    visible: !root.noting
                    height: allDay.height
                    verticalAlignment: Text.AlignVCenter
                    text: I18n.tr("Add a note")
                    font.pixelSize: Theme.typography.secondary
                    onClicked: {
                        root.noting = true;
                        Qt.callLater(note.forceActiveFocus);
                    }
                }

                SegmentedChoice {
                    visible: root.draft.existing && root.draft.recurring
                    natural: true
                    segmentHeight: Theme.scaled(24)
                    accessibleName: I18n.tr("Apply to")
                    model: [{ value: "this", label: I18n.tr("This event") }, { value: "all", label: I18n.tr("All events") }]
                    current: root.draft.scope
                    onChosen: value => root.draft.scope = value
                }
            }

            Row {
                id: buttons
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.scaled(5)

                TodayButton {
                    enabled: !Calendar.mutating
                    label: I18n.tr("Cancel")
                    onTriggered: root.cancelled()
                }
                TodayButton {
                    objectName: "todaySave"
                    primary: true
                    enabled: !Calendar.mutating
                    label: Calendar.mutating ? I18n.tr("Saving…") : I18n.tr("Save")
                    onTriggered: root.save()
                }
            }
        }
    }
}
