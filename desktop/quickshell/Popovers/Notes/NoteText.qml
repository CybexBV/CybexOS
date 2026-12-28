pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/NotesHelpers.js" as NotesHelpers

// Markdown being written: it grows with its lines and scrolls after that.
// Ctrl+B, Ctrl+I and Ctrl+K put their signs around what is selected.
Item {
    id: root

    property string placeholder: ""
    property string accessibleName: ""
    property color ink: Theme.textHi
    property color hint: Theme.textDim
    property real least: 0
    property real most: Infinity
    // Not a binding, which would still say what was there when typed() is sent.
    property alias text: edit.text
    readonly property bool active: edit.activeFocus
    readonly property real lineHeight: edit.contentHeight / Math.max(1, edit.lineCount)
    readonly property bool onLastLine: edit.cursorRectangle.y + edit.cursorRectangle.height > edit.contentHeight - 1
    property bool syncing: false
    // Somebody typed, rather than set().
    signal typed()
    // A key before the text gets it.
    signal keyed(var event)

    implicitHeight: Math.max(least, Math.min(most, edit.contentHeight))

    function set(text) {
        syncing = true;
        edit.text = text;
        edit.cursorPosition = edit.text.length;
        syncing = false;
    }

    // The keyboard is here once the panel has it.
    function prepareFocus() {
        edit.focus = true;
    }

    function takeFocus() {
        edit.forceActiveFocus();
    }

    function format(action) {
        const written = NotesHelpers.transformMarkdown(edit.text, edit.selectionStart, edit.selectionEnd, action);
        syncing = true;
        edit.text = written.text;
        edit.cursorPosition = written.cursorPosition;
        edit.select(written.selectionStart, written.selectionEnd);
        syncing = false;
        typed();
        takeFocus();
    }

    Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: Math.max(height, edit.contentHeight)
        interactive: contentHeight > height + 1
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        TextEdit {
            id: edit

            width: flick.width
            height: flick.contentHeight
            wrapMode: TextEdit.Wrap
            textFormat: TextEdit.PlainText
            selectByMouse: true
            persistentSelection: true
            activeFocusOnTab: true
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            color: root.ink
            selectionColor: Theme.accentBg
            selectedTextColor: root.ink
            Accessible.role: Accessible.EditableText
            Accessible.name: root.accessibleName
            Accessible.description: I18n.tr("Markdown note")
            Accessible.multiLine: true

            onTextChanged: if (!root.syncing) root.typed()
            onCursorRectangleChanged: {
                const bottom = cursorRectangle.y + cursorRectangle.height;
                if (bottom > flick.contentY + flick.height)
                    flick.contentY = bottom - flick.height;
                else if (cursorRectangle.y < flick.contentY)
                    flick.contentY = cursorRectangle.y;
            }

            Keys.onPressed: event => {
                root.keyed(event);
                if (event.accepted)
                    return;
                const control = event.modifiers & Qt.ControlModifier;
                const action = !control ? "" : event.key === Qt.Key_B ? "bold"
                    : event.key === Qt.Key_I ? "italic" : event.key === Qt.Key_K ? "link" : "";
                if (action !== "") {
                    root.format(action);
                    event.accepted = true;
                } else if (!control && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
                    // Tab goes on, as everywhere else in the panel.
                    const back = event.key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier);
                    edit.nextItemInFocusChain(!back).forceActiveFocus(back ? Qt.BacktabFocusReason : Qt.TabFocusReason);
                    event.accepted = true;
                }
            }

            Text {
                anchors.left: parent.left
                anchors.right: parent.right
                visible: edit.text === "" && edit.preeditText === ""
                text: root.placeholder
                elide: Text.ElideRight
                font: edit.font
                color: root.hint
                Accessible.ignored: true
            }
        }
    }

    ScrollChrome {
        anchors.fill: parent
        target: flick
        fadeSize: 0
    }
}
