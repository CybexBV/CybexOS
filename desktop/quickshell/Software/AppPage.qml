pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/ExternalUrl.js" as ExternalUrl
import "../Common/SoftwareHelpers.js" as Helpers

// One app: who makes it, where it comes from (open source from NixOS, or
// from its maker) in one plain line, what installing it downloads,
// screenshots from Flathub, what it does, the facts, and similar apps.
// "Install" installs it at once while nothing else is queued; otherwise
// "Add to queue" puts it on the install queue (AppAction.direct,
// docs/software-and-defaults.md).
PageScroll {
    id: root

    property var app: ({})
    readonly property var verdict: Software.checks[app.attribute] || null
    readonly property bool vendor: app.free === false
    readonly property string queuedAction: Software.queued(app.attribute || "")
    readonly property var shots: Helpers.screenshots(app)
    readonly property int loadedShots: shotTiles.loaded
    readonly property int failedShots: shotTiles.failed
    readonly property string licence: Helpers.license(app.license)
    readonly property bool removable: app.installed === true && app.owner === "software"
    readonly property bool wide: innerWidth >= Theme.scaled(700)
    readonly property bool viaFlathub: Software.viaFlathub(app)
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

    objectName: "softwareAppPage"
    Component.onCompleted: Software.requestCheck(app.attribute || "")

    function downloadLine() {
        if (viaFlathub)
            return I18n.tr("Installed for you from Flathub");
        if (app.installed) {
            return app.owner === "software" ? I18n.tr("Added by you")
                : app.owner === "personal" ? I18n.tr("From your configuration")
                : I18n.tr("Included with Cybex OS");
        }
        if (queuedAction === "install")
            return I18n.tr("In the queue. Install it from the bar below.");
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
        // The reason sits under the disabled action; the way round it, when
        // Flathub has the app, sits beside it (2026-11-24 review).
        if (state === "compiles")
            return flathubOffer && !viaFlathub
                // The notice below explains Flathub's version; saying it here
                // too repeated it (2026-11-24 review, round 2).
                ? I18n.tr("NixOS hasn't finished building this yet.")
                : I18n.tr("NixOS hasn't finished building this yet. Try again after the next update.");
        if (state === "unavailable")
            return verdict.reason === "unfree" ? I18n.tr("Proprietary apps are turned off on this computer.")
                : I18n.tr("NixOS marks this app as unavailable for this computer.");
        if (vendor)
            return state === "prebuilt" ? I18n.tr("Downloads from its maker, ready to use")
                : I18n.tr("Downloads from its maker · checking…");
        const exact = state === "prebuilt" ? Helpers.size(verdict.downloadBytes) : "";
        const estimate = Helpers.size(app.downloadBytes);
        if (state === "prebuilt")
            return exact !== "" ? I18n.format("Download ≈ %1 · ready to use", [exact])
                : I18n.tr("Already downloaded · ready to use");
        if (state === "error")
            return estimate !== "" ? I18n.format("Download ≈ %1 · couldn't check the download yet", [estimate])
                : I18n.tr("Couldn't check the download. Software checks again before installing.");
        return estimate !== "" ? I18n.format("Download ≈ %1 · checking…", [estimate]) : I18n.tr("Checking the download…");
    }
    // Where the app comes from, in words: the line under the heading.
    function sourceLine() {
        if (archFlathub)
            return I18n.tr("From Flathub, an app store for Linux. It installs right away for your account only, runs in a sandbox and updates separately from the system.");
        if (vendor)
            return app.developer
                ? I18n.format("Made by %1 and downloaded from them, ready to use. It isn't open source, and it updates with Software Update.", [app.developer])
                : I18n.tr("Downloaded from its maker, ready to use. It isn't open source, and it updates with Software Update.");
        // No promise of "ready to use" while NixOS can't deliver it.
        if (OsBase.arch)
            return blocked
                ? I18n.tr("Open source, from Arch Linux, which Cybex OS is built on. It updates with Software Update once it can be installed.")
                : I18n.tr("Open source, from Arch Linux, which Cybex OS is built on. It arrives ready to use and updates with Software Update.");
        if (blocked)
            return I18n.tr("Open source, from NixOS, which Cybex OS is built on. It updates with Software Update once it can be installed.");
        return I18n.tr("Open source, from NixOS, which Cybex OS is built on. It arrives ready to use and updates with Software Update.");
    }
    function downloadFact() {
        if (archFlathub && !app.installed)
            return I18n.tr("From Flathub");
        if (vendor)
            return I18n.tr("From the maker");
        if (app.installed)
            return I18n.tr("Installed");
        const exact = verdict && verdict.state === "prebuilt" ? verdict.downloadBytes : -1;
        if (exact === 0)
            return I18n.tr("Already downloaded");
        const size = Helpers.size(exact > 0 ? exact : app.downloadBytes);
        return size !== "" ? "≈ " + size : "—";
    }

    // ---- heading ------------------------------------------------------------
    Item {
        width: parent.width
        implicitHeight: Math.max(icon.height, info.implicitHeight, actions.implicitHeight)

        AppIcon {
            id: icon
            app: root.app
            size: Theme.scaled(84)
        }
        Column {
            id: info
            anchors.left: icon.right
            anchors.leftMargin: Theme.scaled(18)
            anchors.right: actions.left
            anchors.rightMargin: Theme.scaled(16)
            anchors.verticalCenter: icon.verticalCenter
            spacing: Theme.scaled(3)
            Text {
                objectName: "softwareAppName"
                width: parent.width
                text: root.app.name || ""
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.display
                font.weight: Theme.weightBold
                font.letterSpacing: -0.6
                elide: Text.ElideRight
                textFormat: Text.PlainText
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
            Text {
                width: parent.width
                text: [root.app.developer || "", Software.label(Software.subcategoryName(root.app)
                    || (Software.category(root.app) || {}).name || "")].filter(part => part !== "").join(" · ")
                color: Theme.textDim
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
            Flow {
                width: parent.width
                topPadding: Theme.scaled(5)
                spacing: Theme.scaled(6)
                Tag {
                    tone: root.vendor ? "vendor" : "ok"
                    glyph: root.vendor ? "download" : "code"
                    text: root.vendor ? I18n.tr("From the maker")
                        : root.licence !== "" ? I18n.format("Open source · %1", [root.licence]) : I18n.tr("Open source")
                }
                Tag {
                    visible: root.vendor
                    text: I18n.tr("Proprietary")
                }
                Tag {
                    visible: root.app.installed === true
                    tone: "ok"
                    glyph: "check"
                    text: I18n.tr("Installed")
                }
            }
        }
        Column {
            id: actions
            anchors.right: parent.right
            anchors.verticalCenter: icon.verticalCenter
            width: Math.max(buttons.implicitWidth, Math.min(note.implicitWidth, Theme.scaled(300)))
            spacing: Theme.scaled(7)
            Row {
                id: buttons
                anchors.right: parent.right
                spacing: Theme.scaled(8)
                SoftwareButton {
                    objectName: "softwareAppRemove"
                    visible: root.removable
                    big: true
                    quiet: root.queuedAction !== "remove"
                    queued: root.queuedAction === "remove"
                    glyph: queued ? "check" : "trash"
                    text: root.queuedAction === "remove" ? I18n.tr("Will be removed") : I18n.tr("Remove")
                    accessibleName: root.queuedAction === "remove"
                        ? I18n.format("Keep %1", [root.app.name || ""]) : I18n.format("Remove %1", [root.app.name || ""])
                    onTriggered: Software.toggleRemove(root.app.attribute)
                }
                AppAction {
                    id: primaryAction
                    objectName: "softwareAppPrimary"
                    visible: primaryAction.mode !== "none" && !root.flathubDirect
                    app: root.app
                    big: true
                    prominent: true
                    direct: true
                    // One primary per screen: while the queue bar shows, its
                    // Install is the one, and this action steps back.
                    primary: (primaryAction.mode === "install" || primaryAction.mode === "open")
                        && Software.queue.length === 0 && !Software.flowActive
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
                    // One primary per screen: the queue bar's Install, while it shows.
                    prominent: Software.queue.length === 0 && !Software.flowActive
                }
                // NixOS can't install it yet and Flathub can: the way round
                // stands beside the disabled action, not further down.
                SoftwareButton {
                    objectName: "softwareAppFlathubOpen"
                    visible: root.blocked && root.flathubOffer && !root.viaFlathub && !root.flathubDirect
                    big: true
                    glyph: "shield-lock"
                    text: I18n.tr("Get it from Flathub")
                    accessibleName: I18n.format("Get %1 from Flathub, for your account only", [root.app.name || ""])
                    onTriggered: Software.openFlathub(Helpers.flathubOf(root.app), { name: root.app.name, summary: root.app.summary })
                }
            }
            Text {
                id: note
                objectName: "softwareAppDownload"
                width: parent.width
                text: root.downloadLine()
                color: root.blocked && !root.viaFlathub && !(root.flathubDirect && Software.flathubOn
                    && !["unfree", "unsupported"].includes(flathubAction.mode)) ? Theme.amber : Theme.textDim
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                horizontalAlignment: Text.AlignRight
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }
        }
    }

    // Where it comes from, in one line. An app installed from Flathub
    // instead says so in the notice below.
    Row {
        objectName: "softwareAppSource"
        width: parent.width
        visible: !root.viaFlathub
        spacing: Theme.scaled(8)
        Sym {
            name: root.vendor ? "download" : "code"
            size: Theme.iconSmall
            color: Theme.textDim
        }
        Text {
            objectName: "softwareAppSourceText"
            width: parent.width - x
            text: root.sourceLine()
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
        }
    }

    // An Arch Linux app from Flathub says where it comes from in the line above.
    Notice {
        objectName: "softwareAppFlathub"
        width: parent.width
        visible: root.flathubOffer && (root.viaFlathub || !root.flathubDirect)
        glyph: root.viaFlathub ? "shield-lock" : "download"
        // The offer's button is in the heading, beside the blocked action;
        // this explains what Flathub's version is.
        text: root.viaFlathub
            ? I18n.tr("You installed this app from Flathub. It runs in a sandbox and updates in the Updates tab, separately from the system.")
            : I18n.tr("Flathub has this app too. It installs right away for your account only and runs in a sandbox, separately from system updates.")
        action: root.viaFlathub ? I18n.tr("Manage") : ""
        actionPrimary: false
        actionName: "softwareAppFlathubOpen"
        onTriggered: Software.openFlathub(Helpers.flathubOf(root.app), { name: root.app.name, summary: root.app.summary })
    }

    // An app that can do an everyday job offers to: "Use Firefox as your web
    // browser?", the same switch as Software's home.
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
            width: parent.width
            visible: current || waiting || choice !== null
            glyph: current ? "check" : Helpers.ROLE_GLYPHS[modelData.id] || "apps"
            title: current ? I18n.format("%1 is your %2.", [root.app.name, noun])
                : waiting ? I18n.format("%1 becomes your %2 once it's installed.", [root.app.name, noun])
                : I18n.format("Use %1 as your %2?", [root.app.name, noun])
            text: Software.roleWord(modelData.id, "use")
            action: current ? I18n.tr("Change…") : waiting ? "" : choice && choice.ready ? I18n.format("Use as %1", [noun]) : I18n.tr("Install and use")
            // The heading's action is the page's one primary.
            actionPrimary: false
            actionName: "softwareAppDefaultAction"
            onTriggered: {
                if (current)
                    Software.openPicker(modelData.id);
                else
                    Software.useDefault(modelData.id, root.app.id);
            }
        }
    }

    // ---- screenshots --------------------------------------------------------
    Item {
        id: shotTiles
        property int loaded: 0
        property int failed: 0
        visible: root.shots.length > 0
        width: parent.width
        // A short window keeps About in reach: the gallery is capped at
        // 220 px when the window is under 800 px tall.
        readonly property real cap: root.Window.height > 0 && root.Window.height < Theme.scaled(800)
            ? Theme.scaled(220) : Theme.scaled(300)
        height: visible ? Math.min(cap, width * (root.shots.length >= 3 ? 0.34 : 0.4)) : 0
        readonly property var shown: root.shots.slice(0, 3)
        readonly property real gap: Theme.scaled(8)

        function recount() {
            let ready = 0, broken = 0;
            for (let i = 0; i < tiles.count; i++) {
                const tile = tiles.itemAt(i) as ScreenshotTile;
                if (tile && tile.loaded) ready++;
                if (tile && tile.failed) broken++;
            }
            loaded = ready;
            failed = broken;
        }

        Repeater {
            id: tiles
            model: shotTiles.shown
            delegate: ScreenshotTile {
                id: tile
                required property string modelData
                required property int index
                readonly property int count: shotTiles.shown.length
                readonly property real major: count >= 3 ? (shotTiles.width - shotTiles.gap) * 2 / 3
                    : count === 2 ? (shotTiles.width - shotTiles.gap) / 2 : shotTiles.width
                objectName: "softwareScreenshot"
                url: modelData
                x: index === 0 ? 0 : count === 2 ? major + shotTiles.gap : major + shotTiles.gap
                y: count >= 3 && index === 2 ? (shotTiles.height + shotTiles.gap) / 2 : 0
                width: index === 0 || count === 2 ? major : shotTiles.width - major - shotTiles.gap
                height: count >= 3 && index > 0 ? (shotTiles.height - shotTiles.gap) / 2 : shotTiles.height
                onLoadedChanged: shotTiles.recount()
                onFailedChanged: shotTiles.recount()
                onOpened: Software.viewScreenshots(root.shots, tile.index)
            }
        }
    }
    Row {
        visible: root.shots.length > 0
        spacing: Theme.scaled(6)
        Sym {
            anchors.verticalCenter: parent.verticalCenter
            name: "world"
            size: Theme.iconTiny
            color: Theme.textFaint
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.failedShots > 0 && root.loadedShots === 0
                ? I18n.tr("Screenshots couldn't be loaded from Flathub right now.")
                : I18n.tr("Screenshots load from Flathub when you open an app's page. Icons ship with Cybex OS.")
            color: Theme.textFaint
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            textFormat: Text.PlainText
        }
    }

    // ---- about and facts ----------------------------------------------------
    Item {
        width: parent.width
        implicitHeight: root.wide ? Math.max(about.implicitHeight, facts.implicitHeight)
            : about.implicitHeight + facts.implicitHeight + Theme.scaled(16)

        Column {
            id: about
            // Prose keeps a measure of at most 72 characters a line.
            readonly property real measure: aboutMetrics.averageCharacterWidth * 72
            width: root.wide ? (parent.width - Theme.scaled(20)) * 0.6 : parent.width
            spacing: Theme.scaled(8)
            FontMetrics {
                id: aboutMetrics
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
            }
            SectionTitle {
                width: parent.width
                text: I18n.tr("About")
            }
            Repeater {
                model: Helpers.paragraphs(root.app.description)
                delegate: Item {
                    id: paragraph
                    required property var modelData
                    width: Math.min(about.width, about.measure)
                    implicitHeight: body.implicitHeight
                    Text {
                        visible: paragraph.modelData.bullet
                        text: "•" // i18n: untranslated (list marker)
                        color: Theme.textDim
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                    }
                    Text {
                        id: body
                        x: paragraph.modelData.bullet ? Theme.scaled(16) : 0
                        width: parent.width - x
                        text: paragraph.modelData.text
                        color: Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        lineHeight: Theme.proseLineHeight
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                    }
                }
            }
            Text {
                visible: Helpers.paragraphs(root.app.description).length === 0
                width: Math.min(parent.width, about.measure)
                text: root.app.summary || ""
                color: Theme.textMid
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                lineHeight: Theme.proseLineHeight
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }
        }
        Rectangle {
            id: facts
            x: root.wide ? parent.width - width : 0
            y: root.wide ? Theme.scaled(30) : about.implicitHeight + Theme.scaled(16)
            width: root.wide ? (parent.width - Theme.scaled(20)) * 0.4 : parent.width
            implicitHeight: factColumn.implicitHeight + Theme.scaled(8)
            radius: Theme.chipRadius + 5
            color: Theme.cardFill
            border.width: 1
            border.color: Theme.hairlineSoft
            Column {
                id: factColumn
                x: Theme.scaled(14)
                y: Theme.scaled(4)
                width: parent.width - Theme.scaled(28)
                FactRow {
                    width: parent.width
                    divider: false
                    label: root.app.installed ? I18n.tr("Installed version") : I18n.tr("Version in this system")
                    value: (root.app.installed ? root.app.installedVersion || root.app.version : root.app.version) || "—"
                }
                FactRow {
                    width: parent.width
                    label: I18n.tr("Comes from")
                    value: root.archFlathub ? "Flathub" // i18n: untranslated (a product name)
                        : root.vendor ? (OsBase.arch ? I18n.tr("Its maker, checked by Cybex OS") : I18n.tr("Its maker, via NixOS"))
                        : OsBase.label // i18n: untranslated (a product name)
                    code: root.archFlathub ? Helpers.flathubOf(root.app)
                        : (OsBase.arch ? root.app.archPackage : "") || root.app.attribute || ""
                }
                FactRow {
                    width: parent.width
                    label: I18n.tr("Download")
                    value: root.downloadFact()
                }
                FactRow {
                    width: parent.width
                    label: I18n.tr("Updates")
                    // A Flathub app updates in Software's Updates tab, never with the system.
                    value: root.archFlathub || root.viaFlathub ? I18n.tr("In Software's Updates tab")
                        : I18n.tr("With Software Update")
                }
                FactRow {
                    width: parent.width
                    label: I18n.tr("Licence")
                    value: root.vendor ? I18n.tr("Proprietary") : root.app.license || I18n.tr("Free software")
                }
                FactRow {
                    width: parent.width
                    visible: ExternalUrl.safeHttpUrl(root.app.homepage || "") !== ""
                    label: I18n.tr("Website")
                    value: Helpers.host(root.app.homepage)
                    link: root.app.homepage || ""
                    onLinkClicked: Qt.openUrlExternally(ExternalUrl.safeHttpUrl(root.app.homepage || ""))
                }
            }
        }
    }

    // ---- similar apps -------------------------------------------------------
    SectionTitle {
        width: parent.width
        visible: similar.count > 0
        text: I18n.tr("Similar apps")
    }
    Grid {
        id: similarGrid
        width: parent.width
        visible: similar.count > 0
        columns: Helpers.columns(width, Theme.scaled(220), Theme.scaled(10))
        spacing: Theme.scaled(10)
        Repeater {
            id: similar
            model: Helpers.similar(Software.apps, root.app, similarGrid.columns > 2 ? similarGrid.columns : 4)
            delegate: AppCard {
                required property var modelData
                width: (similarGrid.width - similarGrid.spacing * (similarGrid.columns - 1)) / similarGrid.columns
                app: modelData
            }
        }
    }
}
