import QtQuick
import "../../Common"
import ".."

// Search, in the place of the panel's name.
WellField {
    id: root

    readonly property bool active: input.activeFocus
    signal leftDown()

    glyph: "search"
    placeholder: I18n.tr("Search notes")
    input.objectName: "noteQuery"
    input.Accessible.searchEdit: true

    function takeFocus() {
        input.forceActiveFocus();
    }

    Keys.onDownPressed: root.leftDown()
}
