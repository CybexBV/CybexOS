pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

SettingsPage {
    id: page
    summary: {
        const role = DefaultApplications.roles.browser || ({});
        const chosen = (role.choices || []).find(choice => choice.value === role.selected);
        return chosen ? I18n.format("The web opens in %1", [chosen.label]) : "";
    }
    Component.onCompleted: DefaultApplications.refresh()
    // Keep external default changes visible in Settings without enumerating
    // every installed application while this page is closed.
    Timer {
        interval: 30000
        repeat: true
        running: Settings.panelOpen && page.visible
        onTriggered: DefaultApplications.refresh()
    }
    Column {
        width: parent.width
        spacing: Theme.settingsGroupSpacing
        SettingsGroup {
            width: parent.width
            title: I18n.tr("Default applications")
            SettingsHint { width: parent.width; text: I18n.tr("Applies immediately to your account, choosing among the apps already installed. Your own shortcuts and explicit editor overrides keep their choices.") }
            Repeater {
                model: [{id:"browser", label:"Web browser"}, {id:"password", label:"Password manager"}, {id:"terminal", label:"Terminal"},
                    {id:"editor", label:"Text editor"}, {id:"files", label:"File manager"},
                    {id:"mail", label:"Email"}, {id:"music", label:"Music player"},
                    {id:"video", label:"Video player"}, {id:"pdf", label:"PDF viewer"},
                    {id:"image", label:"Image viewer"}]
                delegate: SelectRow {
                    required property var modelData
                    readonly property var role: DefaultApplications.roles[modelData.id] || ({})
                    width: parent.width
                    label: I18n.tr(modelData.label)
                    searchAnchor: "applications-" + modelData.id
                    model: (role.choices || []).map(choice => choice.value === "none.desktop"
                        ? { value: choice.value, label: I18n.tr("None") } : choice)
                    current: role.selected || ""
                    enabled: !DefaultApplications.busy && model.length > 0
                    hint: role.unavailable ? I18n.tr("Your saved application is unavailable. An available fallback is used until you choose another.") : ""
                    onPicked: value => DefaultApplications.select(modelData.id, value)
                }
            }
            ValueRow {
                width: parent.width
                visible: DefaultApplications.extensionUrl !== ""
                label: I18n.tr("Password manager extension")
                SettingsAction {
                    text: I18n.tr("Add to browser…")
                    enabled: !DefaultApplications.busy
                    onTriggered: DefaultApplications.openExtension()
                }
            }
            SettingsHint { width: parent.width; visible: DefaultApplications.error !== ""; text: DefaultApplications.error; tone: "error" }
            ValueRow {
                width: parent.width; label: I18n.tr("Available applications")
                SettingsAction { text: I18n.tr("Refresh"); enabled: !DefaultApplications.busy; onTriggered: DefaultApplications.refresh() }
            }
            ValueRow {
                width: parent.width; label: I18n.tr("Install other apps for these in Software")
                searchAnchor: "applications-software-defaults"
                SettingsAction { text: I18n.tr("Choose in Software…"); glyph: "apps"; onTriggered: Software.showDefaults("") }
            }
        }
        SettingsGroup {
            width: parent.width; title: I18n.tr("Software")
            SettingsHint {
                width: parent.width
                text: {
                    const hint = I18n.tr("Software installs prebuilt apps from NixOS. Each change is checked first and keeps your current system as a fallback.");
                    return OsBase.arch ? hint.split("NixOS").join(OsBase.label) : hint;
                }
            }
            ValueRow {
                width: parent.width; label: I18n.tr("Install and remove applications")
                SettingsAction { text: I18n.tr("Open Software…"); glyph: "apps"; onTriggered: Software.show() }
            }
        }
    }
}
