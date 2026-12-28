pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Panes"

// An installed app or package: what it is or who brought it, Open, and a bin
// where it can go from here (Software's own choices and this account's
// Flathub apps).
PaneRow {
    id: root

    // From SoftwareHelpers.installedGroups() or flathubInstalledRows().
    property var row: ({})
    readonly property var app: row.app || null
    readonly property var flatpak: row.flatpak || null
    readonly property string queuedAction: Software.queued(row.attribute || "")
    readonly property string flathubMode: flatpak ? Software.flathubMode({ id: flatpak.id }) : ""
    readonly property bool removable: flatpak ? flatpak.installation === "user"
        : row.owner === "software" && (row.attribute || "") !== ""
    readonly property bool launches: (row.desktopIds || []).length > 0 || flatpak !== null
    readonly property bool openable: flatpak ? true : app ? Software.canOpenApp(app)
        : launches && Software.canOpen(row.desktopIds, row.name)
    readonly property bool leaving: queuedAction === "remove"
    property bool confirmRemove: false

    function about() {
        if (leaving)
            return I18n.tr("Goes with the change below");
        const version = row.version || "";
        if (flatpak)
            return [flatpak.installation === "user" ? I18n.tr("From Flathub, for you") : I18n.tr("From Flathub, for everyone"),
                version].filter(part => part !== "").join(", ");
        if (launches && row.owner === "personal")
            return I18n.tr("From your configuration");
        if (launches && row.owner !== "software")
            return I18n.tr("Came with Cybex OS");
        const what = app ? Software.label(Software.subcategoryName(app) || (Software.category(app) || {}).name || "")
            : row.description || "";
        return [what, version].filter(part => part !== "").join(", ");
    }

    title: row.name || ""
    detail: about()
    detailLines: launches ? 2 : 1
    pressable: app !== null || flatpak !== null
    lead: Component {
        AppIcon {
            app: root.app || root.row.catalogue || null
            icon: root.row.icon || ""
            name: root.row.name || ""
            size: Theme.scaled(26)
        }
    }
    onPressed: {
        if (root.flatpak)
            Software.openFlathub(root.flatpak.id, { name: root.row.name });
        else if (root.app)
            Software.openApp(root.app.id);
    }

    Timer {
        id: confirmTimeout
        interval: 4000
        onTriggered: root.confirmRemove = false
    }

    SoftwareButton {
        objectName: "softwareInstalledOpen"
        anchors.verticalCenter: parent.verticalCenter
        visible: root.launches
        enabled: root.openable && root.flathubMode !== "removing"
        text: I18n.tr("Open")
        accessibleName: I18n.format("Open %1", [root.row.name || ""])
        onTriggered: {
            if (root.flatpak)
                Software.launchFlathub(root.flatpak.id, root.row.name);
            else if (root.app)
                Software.openApplication(root.app);
            else
                Software.launch(root.row.desktopIds, root.row.name);
        }
    }
    // An app from NixOS joins what you added: nothing goes before Remove
    // there. A Flathub app goes right away, so its first press asks.
    SoftwareButton {
        objectName: root.flatpak ? "softwareInstalledFlathubRemove" : "softwareInstalledRemove"
        anchors.verticalCenter: parent.verticalCenter
        visible: root.removable
        quiet: !root.confirmRemove && !root.leaving
        danger: root.confirmRemove
        busy: root.flathubMode === "removing"
        enabled: root.flatpak ? !Software.flathubBusy : !Software.queueFrozen
        glyph: root.leaving ? "arrow-back-up" : root.confirmRemove ? "" : "trash"
        glyphSize: Theme.iconSmall
        text: root.confirmRemove ? I18n.tr("Remove now") : ""
        accessibleName: root.leaving ? I18n.format("Keep %1", [root.row.name || ""])
            : root.confirmRemove ? I18n.format("Confirm removing %1", [root.row.name || ""])
            : I18n.format("Remove %1", [root.row.name || ""])
        onTriggered: {
            if (!root.flatpak) {
                Software.toggleRemove(root.row.attribute);
            } else if (!root.confirmRemove) {
                root.confirmRemove = true;
                confirmTimeout.restart();
            } else {
                root.confirmRemove = false;
                Software.removeFlathub(root.flatpak.id, root.row.name);
            }
        }
    }
    // Open stands in one line, bin or no bin.
    Item {
        visible: root.launches && !root.removable
        width: Theme.scaled(26)
        height: 1
    }
}
