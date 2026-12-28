pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/ExternalUrl.js" as ExternalUrl
import "../Common/SoftwareHelpers.js" as Helpers
import "../Panes"

// One Flathub app: who makes it, what installing it downloads and may
// access, pictures, and what it does. It installs for this account right
// away and runs in a sandbox. Details load from Flathub when the page opens;
// a search result fills in meanwhile.
PageScroll {
    id: root

    property string appId: ""
    readonly property var app: Software.flathubPage(appId)
    readonly property string pageState: Software.flathubPageState(appId)
    readonly property var installedRow: Software.flathubApp(appId)
    readonly property string mode: Software.flathubMode(app)
    readonly property string failure: Software.flathubFailure(appId)
    readonly property string licence: Helpers.license(app.license)
    readonly property bool mine: installedRow !== null && installedRow.installation === "user"
    readonly property var allowed: Helpers.permissions(app.permissions)
    property bool confirmRemove: false

    objectName: "softwareFlathubPage"
    Component.onCompleted: Software.loadFlathub(appId)

    Timer {
        id: confirmTimeout
        interval: 4000
        onTriggered: root.confirmRemove = false
    }

    // Why it can't be installed here; "" when Install just works.
    function note() {
        return mode === "off" ? I18n.tr("Flathub isn't available on this computer.")
            : mode === "unfree" ? I18n.tr("Proprietary apps are turned off on this computer.")
            : mode === "unsupported" ? I18n.tr("Flathub doesn't offer this app for this computer.") : "";
    }
    function permissionText(key) {
        return key === "files-all" ? I18n.tr("Can read and change all your files")
            : key === "files-home" ? I18n.tr("Can read and change files in your home folder")
            : key === "files-some" ? I18n.tr("Can use some of your folders")
            : key === "devices" ? I18n.tr("Can use devices such as cameras and controllers")
            : key === "host-commands" ? I18n.tr("Can run commands outside its sandbox")
            : key === "x11" ? I18n.tr("Uses the older X11 display system, which isolates apps less")
            : key === "network" ? I18n.tr("Can use the network") : "";
    }
    // In Helpers.PERMISSIONS order.
    function permissionGlyph(key) {
        return ["folder", "home", "folder", "plug", "terminal-2", "app-window", "world"][Helpers.PERMISSIONS.indexOf(key)] || "world";
    }

    PageTitle {
        url: root.app.icon || ""
        icon: root.installedRow ? root.installedRow.icon || "" : ""
        titleName: "softwareFlathubName"
        title: root.app.name || root.appId
        detail: [root.app.developer || "", root.app.verified === true ? I18n.tr("verified by Flathub") : ""]
            .filter(part => part !== "").join(", ")

        SoftwareButton {
            objectName: "softwareFlathubRemove"
            visible: root.mine && root.mode === "open"
            big: true
            quiet: !root.confirmRemove
            danger: root.confirmRemove
            glyph: "trash"
            enabled: !Software.flathubBusy
            text: root.confirmRemove ? I18n.tr("Remove now") : I18n.tr("Remove")
            accessibleName: root.confirmRemove ? I18n.format("Confirm removing %1", [root.app.name || root.appId])
                : I18n.format("Remove %1", [root.app.name || root.appId])
            onTriggered: {
                if (!root.confirmRemove) {
                    root.confirmRemove = true;
                    confirmTimeout.restart();
                    return;
                }
                root.confirmRemove = false;
                Software.removeFlathub(root.appId, root.app.name || "");
            }
        }
        FlathubAction {
            id: primaryAction
            objectName: "softwareFlathubPrimary"
            entry: root.app
            big: true
            leads: primaryAction.mode === "install" || primaryAction.mode === "open"
        }
    }

    Column {
        width: parent.width
        spacing: Theme.controlGap

        Notice {
            visible: title !== ""
            glyph: "alert-triangle"
            tint: "#b86b12"
            title: root.note()
        }
        Notice {
            objectName: "softwareFlathubFailure"
            visible: root.failure !== ""
            glyph: "alert-triangle"
            tint: "#c23b3b"
            title: I18n.tr("That didn't work")
            text: root.failure
        }
        Notice {
            visible: root.app.eol === true
            glyph: "alert-triangle"
            tint: "#b86b12"
            title: I18n.tr("Nobody looks after this app any more")
            text: I18n.tr("Flathub marks it as no longer maintained. It may stop receiving fixes.")
        }
        Notice {
            objectName: "softwareFlathubError"
            visible: root.pageState === "error"
            glyph: "alert-triangle"
            tint: "#b86b12"
            title: I18n.tr("Flathub's details for this app couldn't be loaded")
            text: Software.flathubPageError(root.appId)
            action: I18n.tr("Try again")
            onTriggered: Software.loadFlathub(root.appId)
        }
        BusyLine {
            visible: root.pageState === "loading"
            text: I18n.tr("Loading details from Flathub…")
        }

        FactTiles {
            facts: [
                root.installedRow ? { label: I18n.tr("On this computer"), value: root.mine ? I18n.tr("For you") : I18n.tr("For everyone") }
                    : { label: I18n.tr("To download"), value: Helpers.size(root.app.downloadBytes) || "—" },
                { label: I18n.tr("Version"),
                    value: (root.installedRow ? root.installedRow.version || root.app.version : root.app.version) || "—" },
                { label: I18n.tr("Licence"), value: root.app.free === false ? I18n.tr("The maker's own")
                    : root.app.free === true || root.pageState === "ready" ? I18n.tr("Open source") : "—" },
                { label: I18n.tr("Updates"), value: I18n.tr("Here, under Updates") }
            ]
        }

        Pictures {
            id: pictures
            urls: Helpers.screenshots(root.app)
        }

        AboutTile {
            description: root.app.description || []
            summary: root.app.summary || ""
            source: root.installedRow && !root.mine
                ? I18n.tr("From Flathub, an app store for Linux. An administrator installed it for everyone on this computer; it runs in a sandbox.")
                : I18n.tr("From Flathub, an app store for Linux. It installs right away for your account only, runs in a sandbox and updates separately from the system.")
            sourceName: "softwareFlathubSource"
            smallPrint: [
                { label: I18n.tr("Licence"), value: root.app.free === false ? "" : root.app.license || "" },
                { label: I18n.tr("Package"), value: root.appId },
                { label: I18n.tr("Shared runtime"), value: root.app.runtime || "" },
                { label: I18n.tr("Website"), value: ExternalUrl.safeHttpUrl(root.app.homepage || "") !== ""
                    ? Helpers.host(root.app.homepage) : "", link: root.app.homepage || "" },
                { label: I18n.tr("Pictures"), value: pictures.urls.length === 0 ? ""
                    : pictures.failed > 0 && pictures.loaded === 0 ? I18n.tr("couldn't be loaded from Flathub right now")
                    : I18n.tr("from Flathub, loaded when you open this page") }
            ]
            onFollowed: link => Qt.openUrlExternally(ExternalUrl.safeHttpUrl(link))
        }
    }

    PaneCaption {
        visible: root.pageState === "ready"
        text: root.allowed.length > 0 ? I18n.tr("What it may do outside its sandbox") : I18n.tr("It asks for nothing outside its sandbox")
    }
    PaneGroup {
        visible: root.pageState === "ready" && root.allowed.length > 0
        Repeater {
            model: root.pageState === "ready" ? root.allowed : []
            delegate: PaneRow {
                required property string modelData
                objectName: "softwareFlathubPermission"
                glyph: root.permissionGlyph(modelData)
                tint: ["files-all", "host-commands"].includes(modelData) ? "#b86b12" : "#525c72"
                title: root.permissionText(modelData)
            }
        }
    }
}
