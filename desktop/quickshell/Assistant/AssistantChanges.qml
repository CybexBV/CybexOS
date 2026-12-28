pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Common/PageColours.js" as PageColours
import "../Common/SettingsSearchData.js" as SettingsSearchData
import "../Popovers"

// What an answer changed, one line each, with its own Undo (docs/assistant.md):
// a preference named as Settings names it, in its page's colour, with its old
// and new value (a default resolved to what it was), a file, a widget, an app
// or a routine. A line that cannot be undone any more says why. With more than
// one, the last line undoes every one that still can, newest first.
AssistantTile {
    id: root

    property var changes: []
    // Changes another card already shows with its own Undo: an app install's
    // card (AssistantInstall), given its turn's installs' `change` ids.
    property var hidden: []
    readonly property var rows: changes.filter(change => (hidden || []).indexOf(change.id) < 0)
        .map(change => AssistantHelpers.changeRow(change, SettingsSearchData.ROWS, Settings.defaults))
    readonly property var undoable: rows.filter(row => row.undoable)

    visible: rows.length > 0
    height: visible ? implicitHeight : 0
    topInset: Theme.scaled(4)

    function why(row) {
        switch (row.status) {
        case "undone": return I18n.tr("Undone");
        case "blocked": return I18n.tr("Changed again later");
        case "changed": return I18n.tr("Changed since");
        default: return "";
        }
    }

    function detail(row) {
        if (row.kind === "setting")
            return "";
        switch (row.detail) {
        case "created": return I18n.tr("created");
        case "modified": return I18n.tr("changed");
        case "deleted": return I18n.tr("removed");
        case "removed": return I18n.tr("removed");
        case "installed": return I18n.tr("installed");
        default: return row.detail;
        }
    }

    function tint(row) {
        return row.kind === "setting" ? PageColours.of(row.page) : row.kind === "plugin" ? PageColours.of("plugins")
            : row.kind === "app" ? PageColours.of("applications") : row.kind === "routine" ? PageColours.of("assistant")
            : PageColours.of("home");
    }

    Repeater {
        model: root.rows

        delegate: AssistantFact {
            id: row
            required property var modelData
            required property int index
            readonly property bool setting: modelData.kind === "setting"
            // A preference wears its page's own mark, as the Settings sidebar
            // draws it.
            glyph: setting && modelData.page !== "" ? Settings.pageInfo(modelData.page).glyph || modelData.glyph
                : modelData.glyph
            tint: root.tint(modelData)
            // Settings' own name for it, as the Settings window shows it.
            label: setting ? I18n.tr(modelData.label) : modelData.label
            detail: root.detail(modelData)
            before: setting && modelData.before !== modelData.after ? Assistant.changeValueWord(modelData.before) : ""
            after: setting ? Assistant.changeValueWord(modelData.after) : ""
            undone: modelData.status === "undone"
            divided: index > 0
            Accessible.role: Accessible.StaticText
            Accessible.name: [label, modelData.place, before !== "" ? before + " → " + after : after || detail]
                .filter(part => part !== "").join(", ")

            PanelButton {
                visible: row.modelData.undoable
                label: Assistant.undoVerb(row.modelData)
                accessibleName: Assistant.undoVerb(row.modelData) + ": "
                    + (row.setting ? I18n.tr(row.modelData.label) : row.modelData.label)
                onTriggered: Assistant.undoChanges([row.modelData.id])
            }

            Text {
                anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                visible: !row.modelData.undoable && text !== ""
                text: root.why(row.modelData)
                color: row.modelData.status === "undone" ? Theme.textDim : Theme.amber
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
            }
        }
    }

    Item {
        width: parent.width
        visible: root.undoable.length > 1
        height: visible ? Theme.scaled(36) : 0

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.hairlineSoft
        }

        PanelButton {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            objectName: "assistantUndoAll"
            label: root.undoable.length === 2 && root.rows.length === 2 ? I18n.tr("Undo both") : I18n.tr("Undo all")
            onTriggered: Assistant.undoChanges(root.undoable.map(row => row.id))
        }
    }
}
