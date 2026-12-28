pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../Common"
import "../Common/ExternalUrl.js" as ExternalUrl
import "../Common/SoftwareHelpers.js" as Helpers
import "../Panes"

// One app: who makes it, four facts, pictures from Flathub, what it does and
// where it comes from, and apps like it. What stands in the way of adding it
// is said under its name, with the way round where there is one.
PageScroll {
    id: root

    property var app: ({})
    readonly property var verdict: Software.checks[app.attribute] || null
    readonly property bool vendor: app.free === false
    readonly property string queuedAction: Software.queued(app.attribute || "")
    readonly property var shots: Helpers.screenshots(app)
    readonly property string licence: Helpers.license(app.license)
    readonly property bool removable: app.installed === true && app.owner === "software"
    readonly property bool viaFlathub: Software.viaFlathub(app)
    readonly property bool ready: verdict !== null && verdict.state === "prebuilt"
    // NixOS can't install it here yet, for a reason Flathub doesn't share.
    // On Arch Linux an app without an Arch package (desktop/software/
    // arch-packages.json) comes from Flathub, never from the AUR.
    readonly property bool archFlathub: OsBase.arch && (Helpers.archFlathub(app)
        || (verdict !== null && verdict.state === "unavailable" && verdict.reason === "flathub"))
    // Then the page's own action is Flathub's: Install for this account, then
    // Open. It never joins the install queue (pacman); removing it is
    // Flathub's too (Manage).
    readonly property bool flathubDirect: archFlathub && app.installed !== true && Helpers.flathubId(Helpers.flathubOf(app))
    readonly property bool blocked: !app.installed && (archFlathub || (app.unavailable !== undefined && app.unavailable !== ""
        && app.unavailable !== "unfree") || (verdict !== null && (verdict.state === "compiles"
        || (verdict.state === "unavailable" && verdict.reason !== "unfree"))))
    readonly property bool flathubOffer: Software.flathubOn && Helpers.flathubId(Helpers.flathubOf(app))
        && (viaFlathub || blocked)

    // What stands in the way asks for attention; where it comes from doesn't.
    readonly property bool warned: root.blocked && !root.viaFlathub && !(root.flathubDirect && Software.flathubOn
        && !["unfree", "unsupported"].includes(flathubAction.mode))

    objectName: "softwareAppPage"
    Component.onCompleted: Software.requestCheck(app.attribute || "")

    // Why it can't be added, or what else to know first; "" when Add just
    // works.
    function note() {
        if (viaFlathub || app.installed || queuedAction === "install")
            return "";
        if (app.unavailable === "unfree")
            return I18n.tr("Proprietary apps are turned off on this computer.");
        if (archFlathub)
            return Software.flathubLoaded && !Software.flathubOn ? I18n.tr("Flathub isn't available on this computer.")
                : flathubAction.mode === "unfree" ? I18n.tr("Proprietary apps are turned off on this computer.")
                : flathubAction.mode === "unsupported" ? I18n.tr("Flathub doesn't offer this app for this computer.")
                : I18n.tr("On Arch Linux, this app comes from Flathub.");
        if (app.unavailable === "missing")
            return OsBase.arch ? I18n.tr("This app isn't in this computer's Arch Linux repositories.")
                : I18n.tr("This app isn't in this computer's NixOS packages.");
        if (app.unavailable)
            return OsBase.arch ? I18n.tr("Arch Linux has no package of this app for this computer.")
                : I18n.tr("NixOS marks this app as unavailable for this computer.");
        const state = verdict ? verdict.state : "checking";
        if (state === "compiles")
            return flathubOffer ? I18n.tr("NixOS hasn't finished building this yet.")
                : I18n.tr("NixOS hasn't finished building this yet. Try again after the next update.");
        if (state === "unavailable")
            return verdict.reason === "unfree" ? I18n.tr("Proprietary apps are turned off on this computer.")
                : I18n.tr("NixOS marks this app as unavailable for this computer.");
        if (state === "error")
            return I18n.tr("Couldn't check the download. Software checks again before installing.");
        return "";
    }
    // Where it comes from, in words. "Ready to use" only once that is known.
    function sourceLine() {
        if (archFlathub)
            return I18n.tr("From Flathub, an app store for Linux. It installs right away for your account only, runs in a sandbox and updates separately from the system.");
        if (vendor)
            return ready ? I18n.tr("It comes ready to use from its maker, and isn't open source.")
                : I18n.tr("It comes from its maker, and isn't open source.");
        const open = licence !== "" ? I18n.format("Open source, under %1.", [licence]) : I18n.tr("Open source.");
        const from = OsBase.arch
            ? (ready ? I18n.tr("It comes ready to use from Arch Linux, which Cybex OS is built on.")
                : I18n.tr("It comes from Arch Linux, which Cybex OS is built on."))
            : ready ? I18n.tr("It comes ready to use from NixOS, which Cybex OS is built on.")
                : I18n.tr("It comes from NixOS, which Cybex OS is built on.");
        return open + " " + from;
    }
    function owner() {
        return viaFlathub ? I18n.tr("From Flathub") : app.owner === "software" ? I18n.tr("By you")
            : app.owner === "personal" ? I18n.tr("In your configuration") : I18n.tr("With Cybex OS");
    }
    function download() {
        if (archFlathub)
            return I18n.tr("From Flathub");
        const exact = ready ? verdict.downloadBytes : -1;
        const size = Helpers.size(exact > 0 ? exact : app.downloadBytes);
        return vendor ? (size !== "" ? size : I18n.tr("From its maker"))
            : exact === 0 ? I18n.tr("Nothing")
            : size === "" ? "—" : exact > 0 ? size : I18n.format("About %1", [size]);
    }

    PageTitle {
        app: root.app
        titleName: "softwareAppName"
        title: root.app.name || ""
        detail: [root.app.developer || "", Helpers.inline(Software.label(Software.subcategoryName(root.app)
            || (Software.category(root.app) || {}).name || ""))].filter(part => part !== "").join(", ")

        SoftwareButton {
            objectName: "softwareAppRemove"
            visible: root.removable
            big: true
            quiet: root.queuedAction !== "remove"
            glyph: root.queuedAction === "remove" ? "check" : "trash"
            text: root.queuedAction === "remove" ? I18n.tr("Will be removed") : I18n.tr("Remove")
            accessibleName: root.queuedAction === "remove"
                ? I18n.format("Keep %1", [root.app.name || ""]) : I18n.format("Remove %1", [root.app.name || ""])
            enabled: !Software.queueFrozen
            onTriggered: Software.toggleRemove(root.app.attribute)
        }
        AppAction {
            id: primaryAction
            objectName: "softwareAppPrimary"
            visible: primaryAction.mode !== "none" && !root.flathubDirect
            app: root.app
            big: true
            leads: primaryAction.mode === "install" || primaryAction.mode === "open"
        }
        // An Arch Linux app from Flathub: Flathub's own Install and Open.
        FlathubAction {
            id: flathubAction
            objectName: "softwareAppFlathubInstall"
            visible: root.flathubDirect && flathubAction.mode !== "none"
            // AppAction's Flathub metadata (licence, build for this
            // computer), so a proprietary app reads Unavailable while
            // proprietary apps are turned off, never an Install that fails.
            entry: root.flathubDirect ? primaryAction.flathubEntry : null
            big: true
            leads: flathubAction.mode === "install" || flathubAction.mode === "open"
        }
    }

    Column {
        width: parent.width
        spacing: Theme.controlGap

        // Why it can't be added. The way round, when Flathub has the app,
        // stands beside it.
        Notice {
            readonly property bool offer: root.blocked && root.flathubOffer && !root.viaFlathub && !root.flathubDirect
            objectName: "softwareAppDownload"
            visible: title !== ""
            glyph: root.warned ? "alert-triangle" : "info-circle"
            tint: root.warned ? "#b86b12" : "#525c72"
            title: root.note()
            text: offer ? I18n.tr("Flathub has it too: right away, for your account only, in a sandbox and apart from system updates.") : ""
            action: offer ? I18n.tr("Get it from Flathub") : ""
            actionSpoken: I18n.format("Get %1 from Flathub, for your account only", [root.app.name || ""])
            actionName: "softwareAppFlathubOpen"
            onTriggered: Software.openFlathub(Helpers.flathubOf(root.app), { name: root.app.name, summary: root.app.summary })
        }
        Notice {
            objectName: "softwareAppFlathub"
            visible: root.viaFlathub
            glyph: "shield-lock"
            tint: "#0d8185"
            title: I18n.tr("You have it from Flathub")
            text: I18n.tr("It runs in a sandbox and updates here, under Updates, apart from the system.")
            action: I18n.tr("Manage")
            actionName: "softwareAppFlathubOpen"
            onTriggered: Software.openFlathub(Helpers.flathubOf(root.app), { name: root.app.name, summary: root.app.summary })
        }

        FactTiles {
            facts: [
                root.app.installed || root.viaFlathub ? { label: I18n.tr("On this computer"), value: root.owner() }
                    : { label: I18n.tr("To download"), value: root.download() },
                { label: I18n.tr("Version"),
                    value: (root.app.installed ? root.app.installedVersion || root.app.version : root.app.version) || "—" },
                { label: I18n.tr("Licence"), value: root.vendor ? I18n.tr("The maker's own") : I18n.tr("Open source") },
                // A Flathub app updates in Software's Updates tab, never with the system.
                { label: I18n.tr("Updates"), value: root.archFlathub || root.viaFlathub ? I18n.tr("Here, under Updates")
                    : I18n.tr("With the system") }
            ]
        }

        Pictures {
            id: pictures
            urls: Helpers.screenshots(root.app)
        }

        AboutTile {
            description: root.app.description || []
            summary: root.app.summary || ""
            source: root.viaFlathub ? "" : root.sourceLine()
            sourceName: "softwareAppSourceText"
            smallPrint: [
                { label: I18n.tr("Licence"), value: root.vendor ? "" : root.app.license || "" },
                { label: I18n.tr("Package"), value: root.archFlathub ? Helpers.flathubOf(root.app)
                    : (OsBase.arch ? root.app.archPackage : "") || root.app.attribute || "" },
                { label: I18n.tr("Website"), value: ExternalUrl.safeHttpUrl(root.app.homepage || "") !== ""
                    ? Helpers.host(root.app.homepage) : "", link: root.app.homepage || "" },
                { label: I18n.tr("Pictures"), value: pictures.urls.length === 0 ? ""
                    : pictures.failed > 0 && pictures.loaded === 0 ? I18n.tr("couldn't be loaded from Flathub right now")
                    : I18n.tr("from Flathub, loaded when you open this page") }
            ]
            onFollowed: link => Qt.openUrlExternally(ExternalUrl.safeHttpUrl(link))
        }

        // An app that can do an everyday job offers to: "Use Firefox as your
        // web browser?", the same switch as Explore's.
        Repeater {
            model: Software.rolesFor(root.app)
            delegate: Notice {
                required property var modelData
                readonly property string noun: Software.roleWord(modelData.id, "noun")
                readonly property var card: Software.roleCard(modelData.id)
                readonly property bool mine: card.option !== null && card.option.id === root.app.id
                readonly property bool current: mine && card.who !== "switching"
                readonly property bool waiting: mine && card.who === "switching"
                readonly property var choice: Software.roleChoices(modelData.id).find(row => row.option.id === root.app.id) || null

                objectName: "softwareAppDefault"
                visible: current || waiting || choice !== null
                glyph: current ? "check" : Helpers.ROLE_GLYPHS[modelData.id] || "apps"
                tint: current ? "#16864b" : "#3169d7"
                title: current ? I18n.format("%1 is your %2", [root.app.name, noun])
                    : waiting ? I18n.format("%1 becomes your %2 once it's here", [root.app.name, noun])
                    : I18n.format("Use %1 as your %2?", [root.app.name, noun])
                text: Software.roleWord(modelData.id, "use")
                action: current ? I18n.tr("Change") : waiting ? "" : choice && choice.ready ? I18n.tr("Use it") : I18n.tr("Install and use")
                actionName: "softwareAppDefaultAction"
                onTriggered: {
                    if (current)
                        Software.openPicker(modelData.id);
                    else
                        Software.useDefault(modelData.id, root.app.id);
                }
            }
        }
    }

    PaneCaption {
        visible: similar.count > 0
        text: I18n.tr("Something like it")
    }
    CardGrid {
        visible: similar.count > 0
        Repeater {
            id: similar
            model: Helpers.similar(Software.apps, root.app, 4)
            delegate: AppCard {
                required property var modelData
                Layout.fillWidth: true
                Layout.fillHeight: true
                app: modelData
            }
        }
    }
}
