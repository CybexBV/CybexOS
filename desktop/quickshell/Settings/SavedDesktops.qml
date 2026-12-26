pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

SettingsGroup {
    id: root

    title: I18n.tr("Saved desktops")
    property string confirming: ""
    property string operation: ""
    readonly property string name: entry.text.trim()
    readonly property bool exists: SavedSessions.sessions.some(row => row.name === name)

    function confirm(action, desktop) {
        operation = action;
        confirming = desktop;
    }
    function run(action, desktop) {
        confirming = "";
        SavedSessions.run(action, desktop);
    }

    Component.onCompleted: SavedSessions.run("list")
    Connections {
        target: SavedSessions
        function onSaved(name) {
            if (root.name === name)
                entry.text = "";
        }
    }

    FieldRow {
        id: entry
        objectName: "desktopName"
        searchAnchor: "saved-desktops"
        width: parent.width
        label: I18n.tr("Save this desktop")
        placeholder: I18n.tr("Name, e.g. Development")
        hint: root.exists ? I18n.tr("Choose another name or replace the saved desktop below.")
            : I18n.tr("Save the apps, layouts and terminal folders on your numbered workspaces. Save your documents separately.")
        enabled: !SavedSessions.busy
        onAccepted: if (save.enabled) save.triggered()

        SettingsAction {
            id: save
            text: I18n.tr("Save")
            glyph: "save"
            primary: true
            enabled: root.name !== "" && !root.exists
            onTriggered: root.run("save", root.name)
        }
    }

    SettingsHint {
        width: parent.width
        text: SavedSessions.message
        tone: SavedSessions.tone
        detail: SavedSessions.detail
    }

    SelectRow {
        objectName: "desktopAtLogin"
        width: parent.width
        visible: SavedSessions.sessions.length > 0
        enabled: !SavedSessions.busy
        label: I18n.tr("Open at sign-in")
        current: SavedSessions.startup
        model: [{ value: "", label: I18n.tr("None") }].concat(SavedSessions.sessions.map(row =>
            ({ value: row.name, label: I18n.format("“%1”", [row.name]) })))
        onPicked: value => root.run("startup", value)
    }

    Repeater {
        model: SavedSessions.sessions

        delegate: ActionRow {
            id: desktop
            required property var modelData
            readonly property string name: modelData.name
            readonly property bool confirm: root.confirming === name
            readonly property bool removing: root.operation === "remove"
            readonly property string windows: modelData.windows === 1 ? I18n.tr("1 window")
                : I18n.format("%1 windows", [modelData.windows])
            readonly property string spaces: modelData.workspaces === 1 ? I18n.tr("1 workspace")
                : I18n.format("%1 workspaces", [modelData.workspaces])

            width: parent.width
            enabled: !SavedSessions.busy
            label: name
            hint: confirm ? (removing ? I18n.tr("Remove this saved desktop? Open windows stay as they are.")
                : I18n.tr("Replace this desktop with your current windows and layouts?"))
                : [windows, spaces, modelData.apps.join(", ")].join(" · ")

            SettingsAction {
                objectName: "openDesktop"
                visible: !desktop.confirm
                text: I18n.tr("Open")
                secondary: true
                onTriggered: root.run("restore", desktop.name)
            }
            SettingsAction {
                objectName: "replaceDesktop"
                visible: !desktop.confirm
                text: I18n.tr("Replace with current desktop")
                glyph: "save"
                compact: true
                onTriggered: root.confirm("replace", desktop.name)
            }
            SettingsAction {
                objectName: "removeDesktop"
                visible: !desktop.confirm
                text: I18n.tr("Remove saved desktop")
                glyph: "delete"
                compact: true
                danger: true
                onTriggered: root.confirm("remove", desktop.name)
            }
            SettingsAction {
                objectName: "cancelDesktop"
                visible: desktop.confirm
                text: I18n.tr("Cancel")
                onTriggered: root.confirming = ""
            }
            SettingsAction {
                objectName: "confirmDesktop"
                visible: desktop.confirm
                text: desktop.removing ? I18n.tr("Remove") : I18n.tr("Replace")
                danger: desktop.removing
                secondary: true
                onTriggered: root.run(root.operation, desktop.name)
            }
        }
    }
}
