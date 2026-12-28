pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/NotesHelpers.js" as NotesHelpers

// A note at a glance: its title, about five lines of it, and when it was
// changed. Its checkboxes are real ones. A press anywhere else opens it.
Rectangle {
    id: root

    // Gone from Notes a moment before its card is.
    property var record
    readonly property var note: record || ({ id: "", title: "", body: "", updatedAt: 0 })
    required property NoteTones tones
    property double now: 0
    // Where it lies, which its columns say; it goes there by itself after the
    // first time.
    property bool glides: false
    property int side: 0

    signal opened()
    signal removed()
    signal pinToggled()
    signal ticked(int line)
    signal stepped(int key)
    signal reached()

    readonly property var tone: tones.tone(NotesHelpers.noteColor(note))
    readonly property string body: note.body
    readonly property string title: NotesHelpers.isUntitled(note.title) ? "" : note.title
    readonly property var content: NotesHelpers.cardParts(body, title)
    readonly property string name: title !== "" ? title : content.parts.length > 0 ? content.parts[0].text.split("\n")[0]
        : body.trim().slice(0, 60)
    readonly property bool pinned: note.pinned === true
    readonly property bool naming: Notes.titlePending(note.id)
    readonly property string namingError: Notes.titleError(note.id)
    property int focusedBox: -1
    readonly property bool holdsFocus: activeFocus || pin.activeFocus || focusedBox >= 0
    readonly property string changed: {
        const date = new Date(note.updatedAt);
        const when = NotesHelpers.changedWhen(note.updatedAt, now);
        const said = when === "today" ? I18n.tr("Today") : when === "yesterday" ? I18n.tr("Yesterday")
            : I18n.formatDate(date, when === "weekday" ? "dddd" : when === "date" ? "d MMM" : "d MMM yyyy");
        // A Dutch weekday starts small, and here it starts the line.
        return said.charAt(0).toUpperCase() + said.slice(1);
    }

    function settle() {
        stack.forceLayout();
    }

    function press(event) {
        const key = event.key;
        if (key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Space)
            root.opened();
        else if (key === Qt.Key_Delete)
            root.removed();
        else if ([Qt.Key_Up, Qt.Key_Down, Qt.Key_Left, Qt.Key_Right].includes(key))
            root.stepped(key);
        else
            return;
        event.accepted = true;
    }

    implicitHeight: stack.y + stack.implicitHeight + Theme.scaled(8)
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: hover.hovered ? tone.lit : tone.face
    border.width: activeFocus && Theme.focusVisible ? Theme.focusRingWidth : Settings.highContrast ? 1 : Theme.cardEdgeWidth
    border.color: activeFocus && Theme.focusVisible ? Theme.focusRing : Settings.highContrast ? Theme.stroke : Theme.cardEdge
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: I18n.format("Edit note: %1", [name])
    Accessible.description: {
        const modified = I18n.format("Modified %1", [new Date(note.updatedAt).toLocaleString()]);
        return naming ? I18n.format("%1. Generating title", [modified])
            : namingError !== "" ? I18n.format("%1. Title generation failed: %2", [modified, namingError]) : modified;
    }
    Accessible.onPressAction: root.opened()
    Keys.onPressed: event => root.press(event)
    onHoldsFocusChanged: if (holdsFocus) reached()

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }
    Behavior on x {
        enabled: root.glides && !Theme.reducedMotion
        NumberAnimation { duration: Theme.closeUpDuration; easing.type: Easing.OutCubic }
    }
    Behavior on y {
        enabled: root.glides && !Theme.reducedMotion
        NumberAnimation { duration: Theme.closeUpDuration; easing.type: Easing.OutCubic }
    }

    HoverHandler {
        id: hover
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.opened()
    }

    Column {
        id: stack
        x: Theme.scaled(12)
        y: Theme.scaled(11)
        width: root.width - x * 2

        Text {
            width: parent.width - Theme.scaled(20)
            visible: root.title !== ""
            text: root.title
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            bottomPadding: Theme.scaled(4)
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: root.tone.hi
            Accessible.ignored: true
        }

        Repeater {
            id: parts

            // By number and read live: a tick changes a box in place, under
            // the pointer that pressed it.
            model: root.content.parts.length

            delegate: Item {
                id: part

                required property int index
                readonly property var shown: root.content.parts[index] || ({ kind: "text", text: "", lines: 1 })
                readonly property bool check: shown.kind === "check"
                // Clear of the pin, which has no title to stand beside.
                readonly property real kept: index === 0 && root.title === "" ? Theme.scaled(20) : 0

                objectName: check ? root.objectName + "-check-" + shown.line : ""
                width: stack.width
                height: words.implicitHeight + Theme.scaled(check ? 5 : 1)
                activeFocusOnTab: check
                Accessible.ignored: !check
                Accessible.role: Accessible.CheckBox
                Accessible.name: shown.text
                Accessible.checked: shown.done === true
                Accessible.onToggleAction: root.ticked(shown.line)
                onActiveFocusChanged: {
                    if (activeFocus)
                        root.focusedBox = index;
                    else if (root.focusedBox === index)
                        root.focusedBox = -1;
                }

                Keys.onPressed: event => {
                    if (check && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space)) {
                        root.ticked(shown.line);
                        event.accepted = true;
                    } else {
                        root.press(event);
                    }
                }

                Rectangle {
                    visible: part.activeFocus && Theme.focusVisible
                    anchors.fill: parent
                    anchors.leftMargin: -Theme.scaled(3)
                    anchors.rightMargin: -Theme.scaled(3)
                    radius: Theme.scaled(7)
                    color: "transparent"
                    border.width: Theme.focusRingWidth
                    border.color: Theme.focusRing
                }

                Rectangle {
                    id: box
                    visible: part.check
                    y: words.y + (words.lineHeight - height) / 2 - 1
                    width: Theme.scaled(15.4)
                    height: width
                    radius: Theme.scaled(5.4)
                    color: part.shown.done !== true ? "transparent" : Settings.highContrast ? Theme.textHi : root.tone.hex
                    border.width: part.shown.done === true ? 0 : 1.5
                    border.color: root.tone.mid

                    Sym {
                        visible: part.shown.done === true
                        anchors.centerIn: parent
                        name: "check"
                        size: Theme.scaled(12, Theme.typeScale)
                        color: Settings.highContrast ? Theme.background : "#10151f"
                    }
                }

                Text {
                    id: words
                    x: part.check ? box.width + Theme.scaled(7) : 0
                    y: Theme.scaled(part.check ? 3.6 : 1)
                    width: parent.width - x - part.kept
                    text: part.shown.text
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    elide: Text.ElideRight
                    maximumLineCount: part.check ? 2 : Math.max(1, part.shown.lines)
                    lineHeightMode: Text.FixedHeight
                    lineHeight: Theme.scaled(16.3)
                    font.family: Theme.fontMenu
                    font.pixelSize: part.check ? Theme.typography.primary : Theme.typography.secondary
                    font.strikeout: part.shown.done === true
                    // A note that is only its text says it in full ink.
                    color: part.shown.done === true ? root.tone.dim
                        : part.check || root.title === "" ? root.tone.hi : root.tone.mid
                    Accessible.ignored: true
                }

                MouseArea {
                    anchors.fill: parent
                    enabled: part.check
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.ticked(part.shown.line)
                }
            }
        }

        Text {
            objectName: root.objectName + "-changed"
            width: parent.width
            // A row of boxes ends closer to its words than a text does.
            topPadding: Theme.scaled(root.content.parts.length > 0 && root.content.parts[root.content.parts.length - 1].kind === "check" ? 7 : 5.4)
            text: root.naming ? I18n.tr("Generating title…") : root.namingError !== "" ? I18n.tr("Title failed")
                : root.changed + (root.content.more > 0 ? " · " + I18n.format("%1 more", [root.content.more]) : "")
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            color: root.namingError !== "" && !root.naming ? root.tone.red : root.tone.dim
            Accessible.ignored: true
        }
    }

    // Only there when it says something or is within reach.
    Rectangle {
        id: pin
        objectName: root.objectName + "-pin"
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(6)
        anchors.top: parent.top
        anchors.topMargin: Theme.scaled(6)
        width: Theme.scaled(23.5)
        height: width
        radius: Theme.scaled(8)
        color: pinMouse.containsMouse ? Theme.chipHover : "transparent"
        opacity: root.pinned || hover.hovered || root.holdsFocus ? 1 : 0
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: root.pinned ? I18n.tr("Unpin") : I18n.tr("Pin to top")
        Accessible.description: root.name
        Accessible.onPressAction: root.pinToggled()

        Behavior on opacity {
            NumberAnimation { duration: Theme.chipFadeDuration }
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                root.pinToggled();
                event.accepted = true;
            }
        }

        Sym {
            anchors.centerIn: parent
            name: "pin"
            size: Theme.scaled(14.5, Theme.typeScale)
            color: root.pinned ? root.tone.mark : pinMouse.containsMouse ? root.tone.hi : root.tone.dim
        }

        MouseArea {
            id: pinMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.pinToggled()
        }
    }
}
