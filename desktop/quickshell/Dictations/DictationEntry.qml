pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/DictationHistoryHelpers.js" as History
import "../Popovers"
import "../Popovers/Drawer"

// One dictation: what it went into, its words, and what can be done with it
// once the pointer or the keyboard is there. It is changed where it is, and a
// deleted one leaves a way back in its place.
Rectangle {
    id: root

    property var entry: ({})
    property string icon: ""
    property bool deleted: false
    property bool editing: false
    property string draft: ""
    // All of its words rather than the first lines.
    property bool unfolded: false
    property bool justCopied: false
    property bool rereading: false
    // The one the keyboard goes to.
    property bool current: false

    signal typed()
    signal copied()
    signal changed()
    signal played()
    signal reread()
    signal removed()
    signal restored()
    signal folded()
    signal drafted(string text)
    signal saved()
    signal dropped()
    signal stepped(int key)
    signal reached()

    readonly property bool untyped: History.untyped(entry)
    readonly property string time: Qt.formatTime(new Date((entry.time || 0) * 1000), Settings.timeFormat)
    readonly property string about: [entry.app || "", time,
        rereading ? I18n.tr("Transcribing…") : untyped ? ""
            : entry.words === 1 ? I18n.tr("1 word") : I18n.format("%1 words", [(entry.words || 0).toLocaleString(I18n.dateLocale, "f", 0)]),
        entry.status === "copied" ? I18n.tr("copied") : ""].filter(Boolean).join(" · ")
    readonly property bool cut: words.truncated || unfolded
    readonly property bool holdsFocus: activeFocus || tools.held || undo.activeFocus || editor.activeFocus
        || save.activeFocus || cancel.activeFocus
    readonly property bool lit: hover.hovered || holdsFocus && Theme.focusVisible
    readonly property int ringWidth: Theme.focusWidth(activeFocus)
    readonly property real lead: Theme.scaled(17.2)

    function takeFocus() {
        if (editing)
            editor.forceActiveFocus();
        else if (deleted)
            undo.forceActiveFocus();
        else
            root.forceActiveFocus();
    }

    implicitHeight: deleted ? Theme.scaled(45) : Theme.scaled(20)
        + Math.max(face.height, (editing ? editor.height + Theme.scaled(8) : words.implicitHeight) + Theme.scaled(3.6) + foot.height)
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Theme.controlTile
    border.width: ringWidth > 0 ? ringWidth : Settings.highContrast ? 1 : Theme.cardEdgeWidth
    border.color: ringWidth > 0 ? Theme.focusRing : Settings.highContrast ? Theme.stroke : Theme.cardEdge
    activeFocusOnTab: current && !editing && !deleted
    Accessible.role: Accessible.ListItem
    Accessible.name: deleted ? I18n.tr("Deleted") : entry.text || ""
    Accessible.description: deleted ? "" : [about, untyped ? I18n.tr("Not typed") : ""].filter(Boolean).join(". ")
    onHoldsFocusChanged: if (holdsFocus) reached()
    // A row built or reused for the one being changed takes up its draft.
    onEditingChanged: if (editing) editor.text = draft
    Component.onCompleted: if (editing) editor.text = draft

    Keys.onPressed: event => {
        const plain = event.modifiers === Qt.NoModifier || event.modifiers === Qt.KeypadModifier;
        if ([Qt.Key_Up, Qt.Key_Down, Qt.Key_Home, Qt.Key_End].includes(event.key) && plain && !editor.activeFocus)
            root.stepped(event.key);
        else if (!root.activeFocus)
            return;
        else if (event.key === Qt.Key_Delete)
            root.removed();
        else if (event.matches(StandardKey.Copy))
            root.copied();
        else if (root.cut && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space))
            root.folded();
        else
            return;
        event.accepted = true;
    }

    HoverHandler {
        id: hover
    }

    MouseArea {
        anchors.fill: parent
        enabled: root.cut && !root.editing && !root.deleted
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.folded()
    }

    // ---- what it went into ------------------------------------------------------
    Item {
        id: face
        visible: !root.deleted
        x: Theme.scaled(11)
        y: Theme.scaled(10)
        width: Theme.scaled(27)
        height: width

        Image {
            id: picture
            anchors.fill: parent
            source: root.icon
            sourceSize: Qt.size(width * 2, height * 2)
            asynchronous: true
        }

        ControlMark {
            anchors.fill: parent
            visible: root.icon === "" || picture.status === Image.Error
            glyph: "mic"
            glyphSize: Theme.scaled(15, Theme.typeScale)
        }
    }

    // ---- its words ------------------------------------------------------------------
    Text {
        id: words
        visible: !root.deleted && !root.editing
        anchors.left: face.right
        anchors.leftMargin: Theme.scaled(10)
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(11)
        y: face.y
        text: root.entry.text || ""
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        elide: Text.ElideRight
        maximumLineCount: root.unfolded ? 10000 : 5
        lineHeightMode: Text.FixedHeight
        lineHeight: root.lead
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        color: Theme.textHi
        Accessible.ignored: true
    }

    Rectangle {
        visible: root.editing
        anchors.fill: editor
        anchors.margins: -Theme.scaled(6)
        radius: Theme.controlRowRadius
        color: Theme.controlWell
        border.width: 1.5
        border.color: Theme.accentText
    }

    TextEdit {
        id: editor
        objectName: root.objectName + "-editor"
        visible: root.editing
        anchors.left: words.left
        anchors.right: words.right
        y: words.y
        wrapMode: TextEdit.Wrap
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        color: Theme.textHi
        selectionColor: Theme.accentBg
        selectedTextColor: Theme.textHi
        selectByMouse: true
        activeFocusOnTab: root.editing
        Accessible.role: Accessible.EditableText
        Accessible.name: I18n.tr("Correct the dictation")
        onTextChanged: if (root.editing) root.drafted(text)
        Keys.onPressed: event => {
            if ((event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter) || event.modifiers & Qt.ShiftModifier)
                return;
            root.saved();
            event.accepted = true;
        }
    }

    // ---- about it, and what can be done with it ------------------------------------------
    Item {
        id: foot
        visible: !root.deleted
        anchors.left: words.left
        anchors.right: words.right
        y: root.height - Theme.scaled(10) - height
        height: Math.max(Theme.scaled(23.5), facts.implicitHeight, root.editing ? hint.implicitHeight : 0)

        Text {
            id: facts
            visible: !root.editing
            width: Math.min(implicitWidth, parent.width - (missed.visible ? missed.width : 0) - (root.lit ? tools.width : 0))
            anchors.verticalCenter: parent.verticalCenter
            text: root.about + (missed.visible ? " ·" : "")
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textDim
            Accessible.ignored: true
        }

        Text {
            id: missed
            objectName: root.objectName + "-untyped"
            visible: root.untyped && !root.editing && !root.rereading
            anchors.left: facts.right
            leftPadding: Theme.scaled(3.5)
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Not typed")
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
            color: Theme.amber
            Accessible.ignored: true
        }

        Row {
            id: tools
            // Asked of the buttons: a row has no focus of its own.
            readonly property bool held: type.activeFocus || play.activeFocus || again.activeFocus || copy.activeFocus
                || change.activeFocus || bin.activeFocus

            visible: !root.editing
            anchors.right: parent.right
            anchors.rightMargin: -Theme.scaled(4)
            anchors.verticalCenter: parent.verticalCenter
            opacity: root.lit ? 1 : 0

            Behavior on opacity {
                NumberAnimation { duration: Theme.chipFadeDuration }
            }

            Tool {
                id: play
                objectName: root.objectName + "-play"
                visible: root.entry.audio === true
                glyph: "play_arrow"
                accessibleName: I18n.tr("Play recording")
                onTriggered: root.played()
            }
            Tool {
                id: again
                objectName: root.objectName + "-again"
                visible: root.entry.audio === true
                enabled: !root.rereading
                glyph: "language"
                accessibleName: I18n.tr("Transcribe again with the current speech model")
                onTriggered: root.reread()
            }
            Tool {
                id: type
                objectName: root.objectName + "-type"
                glyph: "keyboard"
                accessibleName: root.untyped ? I18n.tr("Type it now") : I18n.tr("Type it again")
                onTriggered: root.typed()
            }
            Tool {
                id: copy
                objectName: root.objectName + "-copy"
                glyph: root.justCopied ? "check" : "copy"
                accessibleName: root.justCopied ? I18n.tr("Copied") : I18n.tr("Copy")
                onTriggered: root.copied()
            }
            Tool {
                id: change
                objectName: root.objectName + "-change"
                glyph: "pencil"
                accessibleName: I18n.tr("Change")
                onTriggered: root.changed()
            }
            Tool {
                id: bin
                objectName: root.objectName + "-delete"
                glyph: "trash"
                accessibleName: I18n.tr("Delete")
                onTriggered: root.removed()
            }
        }

        // ---- while it is changed
        Text {
            id: hint
            visible: root.editing
            anchors.left: parent.left
            anchors.right: decide.left
            anchors.rightMargin: Theme.controlGap
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Fixes you repeat become suggestions.")
            wrapMode: Text.Wrap
            font: facts.font
            color: Theme.textDim
            Accessible.role: Accessible.StaticText
            Accessible.name: text
        }

        Row {
            id: decide
            visible: root.editing
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(5)

            PanelButton {
                id: save
                objectName: root.objectName + "-save"
                primary: true
                enabled: editor.text.trim() !== ""
                label: I18n.tr("Save")
                onTriggered: root.saved()
            }
            PanelButton {
                id: cancel
                objectName: root.objectName + "-cancel"
                quiet: true
                label: I18n.tr("Cancel")
                onTriggered: root.dropped()
            }
        }
    }

    // ---- deleted ----------------------------------------------------------------------------
    Text {
        visible: root.deleted
        x: Theme.scaled(13)
        anchors.verticalCenter: parent.verticalCenter
        text: I18n.tr("Deleted")
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        color: Theme.textMid
        Accessible.ignored: true
    }

    PanelButton {
        id: undo
        objectName: root.objectName + "-undo"
        visible: root.deleted
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(9)
        anchors.verticalCenter: parent.verticalCenter
        label: I18n.tr("Undo")
        onTriggered: root.restored()
    }

    component Tool: PanelButton {
        quiet: true
        activeFocusOnTab: root.current && visible && enabled
        Accessible.role: Accessible.Button
        Accessible.name: accessibleName
        Accessible.description: root.entry.text || ""
    }
}
