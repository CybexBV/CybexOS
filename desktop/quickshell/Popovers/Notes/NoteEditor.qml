pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/NotesHelpers.js" as NotesHelpers
import "../Drawer"
import "../Drawer/DrawerFormat.js" as DrawerFormat
import ".."

// A note being changed, on its own colour, where the write box is. It is
// saved while it is typed; Done, Escape, Ctrl+Enter, another card and closing
// the panel all leave it the same way.
Rectangle {
    id: root

    required property NoteTones tones
    // As tall as all of it may get before its text scrolls.
    property real most: Infinity
    readonly property real mostText: Math.max(Theme.scaled(34), most - written.y - Theme.scaled(4) - tools.height - Theme.scaled(7))

    property string noteId: ""
    // From begin() to leave(). The fields keep what they show after that: the
    // panel may still be fading out with them.
    property bool writing: false
    property bool touched: false
    property bool renaming: false
    property string seenTitle: ""
    property string colorName: ""
    readonly property var tone: tones.tone(colorName)
    readonly property bool helped: Settings.modOpts.notes.titleProvider !== "off"
    readonly property bool titlePending: writing && Notes.titlePending(noteId)
    readonly property string titleError: writing ? Notes.titleError(noteId) : ""

    signal done()
    signal deleted()

    radius: Theme.controlTileRadius
    color: tone.face
    border.width: Settings.highContrast ? 1 : Theme.cardEdgeWidth
    border.color: Settings.highContrast ? Theme.stroke : Theme.cardEdge
    implicitHeight: tools.y + tools.height + Theme.scaled(7)

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    function showTitle(text) {
        seenTitle = text;
        heading.text = NotesHelpers.isUntitled(text) ? "" : text;
        heading.cursorPosition = heading.text.length;
    }

    function begin(id) {
        const note = Notes.record(id);
        if (note === null)
            return false;
        noteId = id;
        colorName = NotesHelpers.noteColor(note);
        showTitle(note.title);
        written.set(note.body);
        touched = false;
        writing = true;
        return true;
    }

    function takeFocus() {
        written.takeFocus();
    }

    // A note cannot be empty: until it says something again it stays as it was.
    function save() {
        saveTimer.stop();
        if (writing && !NotesHelpers.isBlank(written.text))
            Notes.update(noteId, written.text);
    }

    function leave() {
        if (!writing)
            return;
        // What was typed in the last moment is not in Notes yet.
        save();
        writing = false;
        if (NotesHelpers.isBlank(written.text))
            Notes.remove(noteId);
        else if (touched && NotesHelpers.shouldAutoGenerateTitle(heading.text, Settings.modOpts.notes.titleProvider, written.text))
            Notes.requestTitle(noteId);
        Notes.flush();
    }

    function remove() {
        saveTimer.stop();
        writing = false;
        Notes.remove(noteId);
        Notes.flush();
        deleted();
    }

    function rename() {
        renaming = true;
        touched = true;
        Notes.updateTitle(noteId, heading.text);
        const note = Notes.record(noteId);
        seenTitle = note ? note.title : "";
        renaming = false;
    }

    function askTitle() {
        save();
        written.takeFocus();
        if (Notes.titleError(noteId) !== "")
            Notes.retryTitle(noteId);
        else
            Notes.requestTitle(noteId);
    }

    function paint(index) {
        const color = NotesHelpers.COLORS[index];
        if (color === undefined)
            return;
        colorName = color.name;
        Notes.setStyle(noteId, { color: color.name });
    }

    function leaves(event) {
        const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter;
        if (!enter || !(event.modifiers & Qt.ControlModifier))
            return false;
        done();
        event.accepted = true;
        return true;
    }

    Keys.onPressed: event => root.leaves(event)

    // Saves follow a pause in typing: each one copies and sorts every note.
    Timer {
        id: saveTimer
        interval: 250
        onTriggered: root.save()
    }

    // The title helper answers while the note is open.
    Connections {
        target: Notes
        enabled: root.writing && !root.renaming

        function onRecordsChanged() {
            const note = Notes.record(root.noteId);
            if (note && note.title !== root.seenTitle)
                root.showTitle(note.title);
        }
    }

    component Tool: DrawerIconButton {
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        width: tools.size
        height: tools.size
        radius: Theme.scaled(9)
        glyphSize: Theme.scaled(15.4, Theme.typeScale)
        tint: root.tone.mid
        // Ctrl+Enter is Done on every one of them.
        Keys.forwardTo: [root]
    }

    TextInput {
        id: heading
        objectName: "noteTitle"
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(12)
        anchors.right: namer.visible ? namer.left : parent.right
        anchors.rightMargin: namer.visible ? Theme.scaled(4) : Theme.scaled(12)
        y: Theme.scaled(10)
        height: Math.max(implicitHeight, Theme.scaled(21))
        verticalAlignment: TextInput.AlignVCenter
        maximumLength: NotesHelpers.MAX_TITLE_LENGTH
        selectByMouse: true
        activeFocusOnTab: true
        clip: true
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.title
        font.weight: Theme.weightSemibold
        color: root.tone.hi
        selectionColor: Theme.accentBg
        selectedTextColor: root.tone.hi
        Accessible.role: Accessible.EditableText
        Accessible.name: I18n.tr("Note title")
        onTextEdited: root.rename()

        Keys.onPressed: event => {
            if (!root.leaves(event) && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Down)) {
                written.takeFocus();
                event.accepted = true;
            }
        }

        Text {
            anchors.fill: parent
            verticalAlignment: Text.AlignVCenter
            visible: heading.text === "" && heading.preeditText === ""
            text: I18n.tr("Title")
            font: heading.font
            color: root.tone.dim
            Accessible.ignored: true
        }
    }

    DrawerIconButton {
        id: namer
        objectName: "noteNamer"
        visible: root.helped
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(7)
        anchors.verticalCenter: heading.verticalCenter
        width: tools.size
        height: tools.size
        radius: Theme.scaled(9)
        glyph: root.titlePending ? "" : "auto_awesome"
        glyphSize: Theme.scaled(15.4, Theme.typeScale)
        tint: root.titleError !== "" ? root.tone.red : root.tone.mid
        enabled: !root.titlePending
        accessibleName: root.titlePending ? I18n.tr("Generating note title")
            : root.titleError !== "" ? I18n.tr("Retry title generation") : I18n.tr("Generate note title")
        Keys.forwardTo: [root]
        onClicked: root.askTitle()

        Sym {
            visible: root.titlePending
            anchors.centerIn: parent
            name: "progress_activity"
            size: Theme.scaled(15.4, Theme.typeScale)
            color: root.tone.mid

            RotationAnimation on rotation {
                running: root.titlePending && root.visible && !Theme.reducedMotion
                from: 0
                to: 360
                duration: Theme.turn
                loops: Animation.Infinite
            }
        }
    }

    Text {
        id: feedback
        objectName: "noteFeedback"
        anchors.left: heading.left
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(12)
        anchors.top: heading.bottom
        visible: root.titlePending || root.titleError !== ""
        height: visible ? implicitHeight : 0
        text: root.titlePending ? I18n.tr("Generating title…") : root.titleError
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.metadata
        color: root.titleError !== "" ? root.tone.red : root.tone.dim
        Accessible.role: root.titleError !== "" ? Accessible.AlertMessage : Accessible.StaticText
        Accessible.name: text
        Accessible.description: root.titleError !== "" ? I18n.tr("Use the sparkle button to retry") : ""
    }

    NoteText {
        id: written
        objectName: "noteBody"
        anchors.left: heading.left
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(12)
        anchors.top: feedback.bottom
        anchors.topMargin: Theme.scaled(5)
        height: implicitHeight
        least: Math.min(Theme.scaled(92), root.mostText)
        most: root.mostText
        ink: root.tone.hi
        hint: root.tone.dim
        placeholder: I18n.tr("Write something down…")
        accessibleName: I18n.tr("Edit note body")
        onTyped: {
            root.touched = true;
            saveTimer.restart();
        }
        onKeyed: event => root.leaves(event)
    }

    Item {
        id: tools

        // Six of these, the bin and five colours fit beside Done at any width
        // the panel can have.
        readonly property real size: Math.min(Theme.scaled(28),
            (width - doneButton.width - gap * 11 - Theme.scaled(6)) / (7 + 5 * 0.71))
        readonly property real gap: Theme.scaled(1.8)

        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(7)
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(7)
        anchors.top: written.bottom
        anchors.topMargin: Theme.scaled(4)
        height: Math.max(size, doneButton.height)

        Row {
            height: parent.height
            spacing: tools.gap

            Tool {
                objectName: "noteBold"
                glyph: "format_bold"
                accessibleName: I18n.tr("Bold, Ctrl+B")
                onClicked: written.format("bold")
            }
            Tool {
                objectName: "noteItalic"
                glyph: "format_italic"
                accessibleName: I18n.tr("Italic, Ctrl+I")
                onClicked: written.format("italic")
            }
            Tool {
                objectName: "noteBullets"
                glyph: "format_list_bulleted"
                accessibleName: I18n.tr("Bulleted list")
                onClicked: written.format("bullet")
            }
            Tool {
                objectName: "noteChecklist"
                glyph: "check_box"
                accessibleName: I18n.tr("Checklist")
                onClicked: written.format("checklist")
            }
            Tool {
                objectName: "noteLink"
                glyph: "link"
                accessibleName: I18n.tr("Link, Ctrl+K")
                onClicked: written.format("link")
            }
            Tool {
                objectName: "noteCode"
                glyph: "code"
                accessibleName: I18n.tr("Inline code")
                onClicked: written.format("code")
            }
        }

        // Five colours, one of them the note's: a radio group for the
        // keyboard, as SegmentedChoice.
        Row {
            id: colors
            anchors.right: bin.left
            anchors.rightMargin: Theme.scaled(2)
            height: parent.height
            spacing: tools.gap
            Accessible.role: Accessible.Grouping
            Accessible.name: I18n.tr("Colour")

            Repeater {
                id: swatches
                model: NotesHelpers.COLORS

                delegate: Item {
                    id: swatch

                    required property var modelData
                    required property int index
                    readonly property bool on: modelData.name === root.colorName

                    objectName: "noteColor-" + modelData.name
                    width: tools.size * 0.71
                    height: colors.height
                    activeFocusOnTab: on
                    Accessible.role: Accessible.RadioButton
                    Accessible.name: I18n.tr(modelData.label)
                    Accessible.checked: on
                    Accessible.onPressAction: root.paint(index)

                    Keys.forwardTo: [root]
                    Keys.onPressed: event => {
                        const next = DrawerFormat.segmentTarget(event.key, index, swatches.count);
                        if (next < 0)
                            return;
                        // Before the choice does: Qt keeps the focus where a
                        // tab stop just went away.
                        swatches.itemAt(next).forceActiveFocus();
                        root.paint(next);
                        event.accepted = true;
                    }

                    // The chosen one's ring, and the keyboard's around that.
                    Rectangle {
                        anchors.centerIn: parent
                        width: disc.width + 4
                        height: width
                        radius: width / 2
                        color: swatch.on ? root.tone.hi : "transparent"
                    }
                    Rectangle {
                        visible: swatch.activeFocus && Theme.focusVisible
                        anchors.centerIn: parent
                        width: disc.width + 10
                        height: width
                        radius: width / 2
                        color: "transparent"
                        border.width: Theme.focusRingWidth
                        border.color: Theme.focusRing
                    }
                    Rectangle {
                        id: disc
                        anchors.centerIn: parent
                        width: Theme.scaled(swatchMouse.containsMouse && !swatch.on ? 15 : 13)
                        height: width
                        radius: width / 2
                        color: swatch.modelData.hex
                    }

                    MouseArea {
                        id: swatchMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            swatch.forceActiveFocus();
                            root.paint(swatch.index);
                        }
                    }
                }
            }
        }

        Tool {
            id: bin
            objectName: "noteDelete"
            anchors.right: doneButton.left
            anchors.rightMargin: Theme.scaled(2)
            glyph: "delete"
            accessibleName: I18n.tr("Delete note")
            onClicked: root.remove()
        }

        PanelButton {
            id: doneButton
            objectName: "noteDone"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            height: Theme.scaled(27)
            primary: true
            label: I18n.tr("Done")
            Accessible.name: I18n.tr("Done editing note")
            onTriggered: root.done()
        }
    }
}
