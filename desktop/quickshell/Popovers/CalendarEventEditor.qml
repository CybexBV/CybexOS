pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// Lazy-loaded event create/edit form for DaySheetPopover. Inline date and time
// pickers are themselves lazy-loaded so editing stays fast and only builds the
// picker the user clicks, with themed ScrollChrome throughout.
FocusScope {
    id: root

    required property var sheet

    function syncInputs() {
        titleInput.text = sheet.draftSummary;
        locationInput.text = sheet.draftLocation;
        notesEdit.syncing = true;
        notesEdit.text = sheet.draftDescription;
        notesEdit.syncing = false;
    }

    function ensureActivePickerVisible() {
        if (sheet.activePicker === "")
            return;
        const section = (sheet.activePicker === "startDate"
            || sheet.activePicker === "startTime") ? startSection : endSection;
        const top = section.y;
        const bottom = section.y + section.height + Theme.scaled(8);
        const maxY = Math.max(0, formFlick.contentHeight - formFlick.height);
        if (bottom > formFlick.contentY + formFlick.height)
            formFlick.contentY = Math.min(maxY, Math.max(0, bottom - formFlick.height));
        else if (top < formFlick.contentY)
            formFlick.contentY = Math.max(0, top);
    }

    Component.onCompleted: {
        syncInputs();
        Qt.callLater(() => {
            if (root.visible && root.sheet.editing)
                titleInput.forceActiveFocus();
        });
    }

    Connections {
        target: root.sheet

        function onDraftGenerationChanged() {
            root.syncInputs();
            formFlick.contentY = 0;
            Qt.callLater(() => {
                if (root.visible && root.sheet.editing)
                    titleInput.forceActiveFocus();
            });
        }

        function onActivePickerChanged() {
            if (root.sheet.activePicker !== "")
                Qt.callLater(root.ensureActivePickerVisible);
        }
    }

    Keys.onPressed: event => {
        if ((event.modifiers & Qt.ControlModifier)
                && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            root.sheet.saveForm();
            event.accepted = true;
        }
    }

    component PickerPill: Rectangle {
        id: pill

        property string symbol: ""
        property string valueText: ""
        property string accessibleName: ""
        property bool open: false
        property bool numeric: false
        signal triggered()

        height: Theme.scaled(34)
        radius: Theme.rowRadius
        color: open ? Theme.selectedFill
            : pillMouse.containsMouse ? Theme.chipHover : Theme.tile
        border.width: Theme.focusWidth(activeFocus) > 0
            ? Theme.focusWidth(activeFocus)
            : open ? Theme.selectedBorderWidth : Theme.cardEdgeWidth
        border.color: Theme.focusWidth(activeFocus) > 0
            ? Theme.focusRing
            : open ? Theme.selectedMark : Theme.cardEdge
        activeFocusOnTab: enabled && visible
        Accessible.role: Accessible.Button
        Accessible.name: accessibleName + (valueText !== "" ? ": " + valueText : "")
        Accessible.onPressAction: pill.triggered()

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Space) {
                pill.triggered();
                event.accepted = true;
            }
        }

        Sym {
            id: pillLead
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(9)
            anchors.verticalCenter: parent.verticalCenter
            name: pill.symbol
            size: Theme.iconSmall + 1
            color: pill.open ? Theme.accentText : Theme.textFaint
        }

        Text {
            anchors.left: pillLead.right
            anchors.leftMargin: Theme.scaled(6)
            anchors.right: pillChevron.left
            anchors.rightMargin: Theme.scaled(4)
            anchors.verticalCenter: parent.verticalCenter
            text: pill.valueText
            elide: Text.ElideRight
            font.family: pill.numeric ? Theme.fontNumeric : Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: pill.open ? Theme.weightSemibold : Theme.weightMedium
            font.features: pill.numeric ? Theme.tabularNumberFeatures : ({})
            color: Theme.textHi
        }

        Sym {
            id: pillChevron
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(7)
            anchors.verticalCenter: parent.verticalCenter
            name: pill.open ? "expand_less" : "expand_more"
            size: Theme.iconSmall
            color: pill.open ? Theme.accentText : Theme.textFaint
        }

        MouseArea {
            id: pillMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                pill.forceActiveFocus();
                pill.triggered();
            }
        }
    }

    Column {
        id: editorShell
        anchors.fill: parent
        spacing: Theme.scaled(10)

        Item {
            id: editorHeader
            width: parent.width
            height: Theme.inlineActionHeight

            ActionButton {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                label: I18n.tr("Cancel")
                enabled: !Calendar.mutating
                onTriggered: root.sheet.cancelForm()
            }

            Text {
                anchors.centerIn: parent
                text: root.sheet.viewMode === "edit"
                    ? I18n.tr("Edit event") : I18n.tr("New event")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }

            ActionButton {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                label: Calendar.mutating ? I18n.tr("Saving…") : I18n.tr("Save")
                primary: true
                enabled: !Calendar.mutating && Calendar.writableCalendars.length > 0
                onTriggered: root.sheet.saveForm()
            }
        }

        Item {
            width: parent.width
            height: Math.max(1, editorShell.height - editorHeader.height - editorShell.spacing)

            Flickable {
                id: formFlick
                anchors.fill: parent
                contentWidth: width
                contentHeight: formColumn.implicitHeight + Theme.scaled(8)
                flickableDirection: Flickable.VerticalFlick
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height
                clip: true

                Column {
                    id: formColumn
                    width: Math.max(0, formFlick.width - Theme.scaled(10))
                    spacing: Theme.scaled(10)

                    // Validation / backend error
                    Rectangle {
                        visible: root.sheet.effectiveFormError !== ""
                        width: parent.width
                        height: formErrorText.implicitHeight + Theme.scaled(14)
                        radius: Theme.cardRadius
                        color: Theme.redBgSoft
                        border.width: 1
                        border.color: Theme.redBorder

                        Text {
                            id: formErrorText
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.margins: Theme.scaled(8)
                            text: root.sheet.effectiveFormError
                            wrapMode: Text.Wrap
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            color: Theme.redText
                        }
                    }

                    // Title
                    Column {
                        width: parent.width
                        spacing: Theme.scaled(4)

                        Text {
                            text: I18n.tr("Title")
                            font.family: Theme.fontLabel
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                            font.capitalization: Font.AllUppercase
                            color: Theme.textFaint
                        }

                        Rectangle {
                            width: parent.width
                            height: Theme.scaled(34)
                            radius: Theme.rowRadius
                            color: titleInput.activeFocus ? Theme.chipHover : Theme.tile
                            border.width: titleInput.activeFocus ? 1 : Theme.cardEdgeWidth
                            border.color: titleInput.activeFocus
                                ? Theme.accentText : Theme.cardEdge

                            TextInput {
                                id: titleInput
                                anchors.fill: parent
                                anchors.leftMargin: Theme.scaled(10)
                                anchors.rightMargin: Theme.scaled(10)
                                verticalAlignment: TextInput.AlignVCenter
                                onTextEdited: {
                                    root.sheet.draftSummary = text;
                                    root.sheet.formError = "";
                                }
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.control
                                color: Theme.textHi
                                selectionColor: Theme.accentBg
                                selectByMouse: true
                                activeFocusOnTab: true
                                clip: true
                                Accessible.role: Accessible.EditableText
                                Accessible.name: I18n.tr("Event title")

                                Text {
                                    visible: titleInput.text === ""
                                    anchors.fill: parent
                                    verticalAlignment: Text.AlignVCenter
                                    text: I18n.tr("Event title")
                                    font: titleInput.font
                                    color: Theme.textFaint
                                }
                            }
                        }
                    }

                    // Writable calendar picker
                    Column {
                        width: parent.width
                        spacing: Theme.scaled(4)

                        Text {
                            text: I18n.tr("Calendar")
                            font.family: Theme.fontLabel
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                            font.capitalization: Font.AllUppercase
                            color: Theme.textFaint
                        }

                        Flow {
                            width: parent.width
                            spacing: Theme.scaled(6)

                            Repeater {
                                model: Calendar.writableCalendars

                                delegate: Rectangle {
                                    id: calChip
                                    required property var modelData
                                    readonly property bool chosen:
                                        root.sheet.draftCalendarUid === modelData.uid

                                    height: Theme.scaled(30)
                                    width: calChipRow.implicitWidth + Theme.scaled(18)
                                    radius: Theme.chipRadius
                                    color: chosen ? Theme.selectedFill
                                        : calChipMouse.containsMouse ? Theme.chipHover : Theme.tile
                                    border.width: Theme.focusWidth(activeFocus) > 0
                                        ? Theme.focusWidth(activeFocus)
                                        : chosen ? Theme.selectedBorderWidth
                                        : Theme.cardEdgeWidth
                                    border.color: Theme.focusWidth(activeFocus) > 0
                                        ? Theme.focusRing
                                        : chosen ? Theme.selectedMark : Theme.cardEdge
                                    activeFocusOnTab: true
                                    Accessible.role: Accessible.RadioButton
                                    Accessible.checked: chosen
                                    Accessible.name: modelData.name
                                    Accessible.onPressAction:
                                        root.sheet.draftCalendarUid = calChip.modelData.uid

                                    Keys.onPressed: event => {
                                        if (event.key === Qt.Key_Return
                                                || event.key === Qt.Key_Enter
                                                || event.key === Qt.Key_Space) {
                                            root.sheet.draftCalendarUid = calChip.modelData.uid;
                                            event.accepted = true;
                                        }
                                    }

                                    Row {
                                        id: calChipRow
                                        anchors.centerIn: parent
                                        spacing: Theme.scaled(6)

                                        Rectangle {
                                            width: Theme.scaled(7)
                                            height: Theme.scaled(7)
                                            radius: width / 2
                                            color: calChip.modelData.color
                                            anchors.verticalCenter: parent.verticalCenter
                                        }

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: calChip.modelData.name
                                            font.family: Theme.fontMenu
                                            font.pixelSize: Theme.typography.secondary
                                            font.weight: calChip.chosen
                                                ? Theme.weightSemibold : Theme.weightMedium
                                            color: calChip.chosen ? Theme.textHi : Theme.textMid
                                        }
                                    }

                                    MouseArea {
                                        id: calChipMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            calChip.forceActiveFocus();
                                            root.sheet.draftCalendarUid = calChip.modelData.uid;
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // All day toggle
                    Item {
                        width: parent.width
                        height: Theme.scaled(32)

                        Text {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.tr("All day")
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.primary
                            font.weight: Theme.weightMedium
                            color: Theme.textHi
                        }

                        Toggle {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            checked: root.sheet.draftAllDay
                            accessibleName: I18n.tr("All day")
                            onToggled: value => {
                                root.sheet.draftAllDay = value;
                                if (value && (root.sheet.activePicker === "startTime"
                                        || root.sheet.activePicker === "endTime"))
                                    root.sheet.activePicker = "";
                                root.sheet.formError = "";
                            }
                        }
                    }

                    // Start date & time pickers (lazy-loaded on click)
                    Column {
                        id: startSection
                        width: parent.width
                        spacing: Theme.scaled(6)

                        Text {
                            text: I18n.tr("Starts")
                            font.family: Theme.fontLabel
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                            font.capitalization: Font.AllUppercase
                            color: Theme.textFaint
                        }

                        Row {
                            width: parent.width
                            spacing: Theme.scaled(6)

                            PickerPill {
                                width: root.sheet.draftAllDay
                                    ? parent.width
                                    : Math.max(Theme.scaled(120),
                                        parent.width - Theme.scaled(114) - parent.spacing)
                                symbol: "event"
                                valueText: root.sheet.formatPickerDate(root.sheet.draftStartDate)
                                accessibleName: I18n.tr("Start date")
                                open: root.sheet.activePicker === "startDate"
                                onTriggered: root.sheet.togglePicker("startDate")
                            }

                            PickerPill {
                                visible: !root.sheet.draftAllDay
                                width: Theme.scaled(114)
                                symbol: "schedule"
                                valueText: root.sheet.draftStartTime
                                accessibleName: I18n.tr("Start time")
                                open: root.sheet.activePicker === "startTime"
                                numeric: true
                                onTriggered: root.sheet.togglePicker("startTime")
                            }
                        }

                        Loader {
                            active: root.sheet.activePicker === "startDate"
                            visible: active
                            width: parent.width
                            sourceComponent: startDatePickerComponent
                        }

                        Loader {
                            active: !root.sheet.draftAllDay
                                && root.sheet.activePicker === "startTime"
                            visible: active
                            width: parent.width
                            sourceComponent: startTimePickerComponent
                        }
                    }

                    // End date & time pickers (lazy-loaded on click)
                    Column {
                        id: endSection
                        width: parent.width
                        spacing: Theme.scaled(6)

                        Text {
                            text: I18n.tr("Ends")
                            font.family: Theme.fontLabel
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                            font.capitalization: Font.AllUppercase
                            color: Theme.textFaint
                        }

                        Row {
                            width: parent.width
                            spacing: Theme.scaled(6)

                            PickerPill {
                                width: root.sheet.draftAllDay
                                    ? parent.width
                                    : Math.max(Theme.scaled(120),
                                        parent.width - Theme.scaled(114) - parent.spacing)
                                symbol: "event"
                                valueText: root.sheet.formatPickerDate(root.sheet.draftEndDate)
                                accessibleName: I18n.tr("End date")
                                open: root.sheet.activePicker === "endDate"
                                onTriggered: root.sheet.togglePicker("endDate")
                            }

                            PickerPill {
                                visible: !root.sheet.draftAllDay
                                width: Theme.scaled(114)
                                symbol: "schedule"
                                valueText: root.sheet.draftEndTime
                                accessibleName: I18n.tr("End time")
                                open: root.sheet.activePicker === "endTime"
                                numeric: true
                                onTriggered: root.sheet.togglePicker("endTime")
                            }
                        }

                        Loader {
                            active: root.sheet.activePicker === "endDate"
                            visible: active
                            width: parent.width
                            sourceComponent: endDatePickerComponent
                        }

                        Loader {
                            active: !root.sheet.draftAllDay
                                && root.sheet.activePicker === "endTime"
                            visible: active
                            width: parent.width
                            sourceComponent: endTimePickerComponent
                        }
                    }

                    // Quick duration presets (timed events): one segmented
                    // control. The matching length is a raised segment, not
                    // an accent fill, so only Save reads as a button.
                    Rectangle {
                        id: durationTrack
                        visible: !root.sheet.draftAllDay
                        width: parent.width
                        height: Theme.inlineActionHeight
                        // The track's corner sits 2 px out from a chip's, so
                        // its 3 px-inset segments keep a concentric 6 px.
                        radius: Theme.chipRadius + 2
                        color: Theme.tile
                        Accessible.role: Accessible.Grouping
                        Accessible.name: I18n.tr("Duration")

                        readonly property var presets: [
                            { minutes: 15, label: I18n.format("%1 min", [15]) },
                            { minutes: 30, label: I18n.format("%1 min", [30]) },
                            { minutes: 45, label: I18n.format("%1 min", [45]) },
                            { minutes: 60, label: I18n.tr("1 hour") },
                            { minutes: 120, label: I18n.format("%1 hours", [2]) }
                        ]

                        Row {
                            anchors.fill: parent
                            anchors.margins: 3
                            spacing: 3

                            Repeater {
                                model: durationTrack.presets

                                delegate: Rectangle {
                                    id: durChip
                                    required property var modelData
                                    readonly property bool chosen:
                                        root.sheet.draftDurationMinutes === modelData.minutes

                                    width: (parent.width - 3 * (durationTrack.presets.length - 1))
                                        / durationTrack.presets.length
                                    height: parent.height
                                    radius: Theme.concentricRadius(durationTrack.radius, 3)
                                    color: chosen ? Theme.segmentSelected : "transparent"
                                    border.width: Theme.focusWidth(activeFocus)
                                    border.color: Theme.focusRing
                                    activeFocusOnTab: true
                                    Accessible.role: Accessible.Button
                                    Accessible.checkable: true
                                    Accessible.checked: chosen
                                    Accessible.name: modelData.label
                                    Accessible.onPressAction:
                                        root.sheet.chooseDuration(durChip.modelData.minutes)

                                    Behavior on color {
                                        ColorAnimation { duration: Theme.chipFadeDuration }
                                    }

                                    Keys.onPressed: event => {
                                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                                                || event.key === Qt.Key_Space) {
                                            root.sheet.chooseDuration(durChip.modelData.minutes);
                                            event.accepted = true;
                                        }
                                    }

                                    StateLayer {
                                        anchors.fill: parent
                                        radius: parent.radius
                                        hovered: durMouse.containsMouse
                                        pressed: durMouse.pressed
                                        tint: Theme.textHi
                                        pressPoint: Qt.point(durMouse.mouseX, durMouse.mouseY)
                                    }

                                    Text {
                                        id: durText
                                        anchors.centerIn: parent
                                        width: Math.min(implicitWidth, parent.width - 4)
                                        text: durChip.modelData.label
                                        elide: Text.ElideRight
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.secondary
                                        font.weight: durChip.chosen
                                            ? Theme.weightSemibold : Theme.weightMedium
                                        color: durChip.chosen ? Theme.textHi : Theme.textLow
                                    }

                                    MouseArea {
                                        id: durMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            durChip.forceActiveFocus();
                                            root.sheet.chooseDuration(durChip.modelData.minutes);
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Recurring scope when modifying a repeating event
                    Rectangle {
                        visible: root.sheet.viewMode === "edit" && root.sheet.draftRecurring
                        width: parent.width
                        height: Theme.scaled(36)
                        radius: Theme.cardRadius
                        color: Theme.tile

                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.scaled(10)
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.tr("Apply to")
                            font.family: Theme.fontLabel
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                            font.capitalization: Font.AllUppercase
                            color: Theme.textFaint
                        }

                        Row {
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.scaled(4)
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Theme.scaled(4)

                            Repeater {
                                model: [
                                    { value: "this", label: I18n.tr("This event") },
                                    { value: "all", label: I18n.tr("All events") }
                                ]

                                delegate: Rectangle {
                                    id: scopeChip
                                    required property var modelData
                                    readonly property bool chosen:
                                        root.sheet.recurScope === modelData.value

                                    height: Theme.scaled(28)
                                    width: scopeText.implicitWidth + Theme.scaled(16)
                                    radius: Theme.concentricRadius(Theme.cardRadius, 2)
                                    color: chosen ? Theme.segmentSelected : "transparent"
                                    border.width: Theme.focusWidth(activeFocus)
                                    border.color: Theme.focusRing
                                    activeFocusOnTab: true
                                    Accessible.role: Accessible.RadioButton
                                    Accessible.checked: chosen
                                    Accessible.name: modelData.label
                                    Accessible.onPressAction:
                                        root.sheet.recurScope = scopeChip.modelData.value

                                    Keys.onPressed: event => {
                                        if (event.key === Qt.Key_Return
                                                || event.key === Qt.Key_Enter
                                                || event.key === Qt.Key_Space) {
                                            root.sheet.recurScope = scopeChip.modelData.value;
                                            event.accepted = true;
                                        }
                                    }

                                    Text {
                                        id: scopeText
                                        anchors.centerIn: parent
                                        text: scopeChip.modelData.label
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.metadata
                                        font.weight: scopeChip.chosen
                                            ? Theme.weightSemibold : Theme.weightMedium
                                        color: scopeChip.chosen ? Theme.textHi : Theme.textFaint
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            scopeChip.forceActiveFocus();
                                            root.sheet.recurScope = scopeChip.modelData.value;
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Location
                    Column {
                        width: parent.width
                        spacing: Theme.scaled(4)

                        Text {
                            text: I18n.tr("Location")
                            font.family: Theme.fontLabel
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                            font.capitalization: Font.AllUppercase
                            color: Theme.textFaint
                        }

                        Rectangle {
                            width: parent.width
                            height: Theme.scaled(34)
                            radius: Theme.rowRadius
                            color: locationInput.activeFocus ? Theme.chipHover : Theme.tile
                            border.width: locationInput.activeFocus ? 1 : Theme.cardEdgeWidth
                            border.color: locationInput.activeFocus
                                ? Theme.accentText : Theme.cardEdge

                            TextInput {
                                id: locationInput
                                anchors.fill: parent
                                anchors.leftMargin: Theme.scaled(10)
                                anchors.rightMargin: Theme.scaled(10)
                                verticalAlignment: TextInput.AlignVCenter
                                onTextEdited: root.sheet.draftLocation = text
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.control
                                color: Theme.textHi
                                selectionColor: Theme.accentBg
                                selectByMouse: true
                                activeFocusOnTab: true
                                clip: true
                                Accessible.role: Accessible.EditableText
                                Accessible.name: I18n.tr("Location")

                                Text {
                                    visible: locationInput.text === ""
                                    anchors.fill: parent
                                    verticalAlignment: Text.AlignVCenter
                                    text: I18n.tr("Add location or link")
                                    font: locationInput.font
                                    color: Theme.textFaint
                                }
                            }
                        }
                    }

                    // Notes (auto-growing inside formFlick so only the themed
                    // ScrollChrome scrollbar appears)
                    Column {
                        width: parent.width
                        spacing: Theme.scaled(4)

                        Text {
                            text: I18n.tr("Notes")
                            font.family: Theme.fontLabel
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                            font.capitalization: Font.AllUppercase
                            color: Theme.textFaint
                        }

                        Rectangle {
                            id: notesBox
                            width: parent.width
                            height: Math.max(Theme.scaled(72),
                                notesEdit.contentHeight + Theme.scaled(16))
                            radius: Theme.rowRadius
                            color: notesEdit.activeFocus ? Theme.chipHover : Theme.tile
                            border.width: notesEdit.activeFocus ? 1 : Theme.cardEdgeWidth
                            border.color: notesEdit.activeFocus
                                ? Theme.accentText : Theme.cardEdge

                            TextEdit {
                                id: notesEdit
                                property bool syncing: false
                                anchors.fill: parent
                                anchors.margins: Theme.scaled(8)
                                onTextChanged: {
                                    if (!syncing)
                                        root.sheet.draftDescription = text;
                                }
                                wrapMode: TextEdit.Wrap
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.secondary
                                color: Theme.textHi
                                selectionColor: Theme.accentBg
                                selectByMouse: true
                                activeFocusOnTab: true
                                Accessible.role: Accessible.EditableText
                                Accessible.name: I18n.tr("Notes")

                                onCursorRectangleChanged: {
                                    if (!activeFocus)
                                        return;
                                    const top = notesBox.parent.y + notesBox.y
                                        + cursorRectangle.y + Theme.scaled(8);
                                    const bottom = top + cursorRectangle.height + Theme.scaled(12);
                                    if (top < formFlick.contentY)
                                        formFlick.contentY = Math.max(0, top);
                                    else if (bottom > formFlick.contentY + formFlick.height) {
                                        const maxY = Math.max(0,
                                            formFlick.contentHeight - formFlick.height);
                                        formFlick.contentY = Math.min(maxY,
                                            bottom - formFlick.height);
                                    }
                                }

                                Text {
                                    visible: notesEdit.text === ""
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    text: I18n.tr("Add details…")
                                    font: notesEdit.font
                                    color: Theme.textFaint
                                }
                            }
                        }
                    }
                }
            }

            ScrollChrome {
                anchors.fill: formFlick
                target: formFlick
                edgeColor: root.sheet.surfaceColor
                thumbColor: Theme.accent
            }
        }
    }

    Component {
        id: startDatePickerComponent
        CalendarDatePicker {
            selectedDate: root.sheet.draftStartDateObj
            today: root.sheet.clockDate
            events: Calendar.enabled ? Calendar.events : []
            onPicked: date => root.sheet.pickStartDate(date)
        }
    }

    Component {
        id: startTimePickerComponent
        CalendarTimePicker {
            timeText: root.sheet.draftStartTime
            edgeColor: root.sheet.surfaceColor
            onPicked: (hours, minutes, closePicker) =>
                root.sheet.pickStartTime(hours, minutes, closePicker)
        }
    }

    Component {
        id: endDatePickerComponent
        CalendarDatePicker {
            selectedDate: root.sheet.draftEndDateObj
            today: root.sheet.clockDate
            events: Calendar.enabled ? Calendar.events : []
            onPicked: date => root.sheet.pickEndDate(date)
        }
    }

    Component {
        id: endTimePickerComponent
        CalendarTimePicker {
            timeText: root.sheet.draftEndTime
            referenceStartMinutes: root.sheet.sameDayEndReferenceMinutes
            edgeColor: root.sheet.surfaceColor
            onPicked: (hours, minutes, closePicker) =>
                root.sheet.pickEndTime(hours, minutes, closePicker)
        }
    }
}
