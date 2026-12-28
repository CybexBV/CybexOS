pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Io
import "../Common"
import "../Common/PageColours.js" as PageColours
import "../Common/SysInfoHelpers.js" as SysInfoHelpers
import "../Panes"
import "LocalTime.js" as LocalTime

// Home: this computer at a glance, and what needs the person. Four tiles say
// how full, how charged, how safe and how connected it is, each a way to its
// page. Then what there is to look at — unapplied changes, a system change to
// review or restart into, backups that are not set up, the read-only system
// check's findings — each with a mark in the colour of how pressing it is and
// the one action that settles it. Then the computer itself, the settings
// changed lately, each with Undo, and Reset all.
SettingsPage {
    id: page
    objectName: "settingsHomePage"

    property string releaseVersion: ""
    property double nowMs: Date.now()

    // What a mark says before its words are read: red for a problem, amber for
    // something to do, blue for a next step, green for all well.
    readonly property var marks: ({ red: "#d33953", amber: "#c97a14", info: "#286dd7", ok: "#16864b", neutral: "#525c72" })
    readonly property string healthTone: !ShellHealth.serviceActive ? "red"
        : !ShellHealth.healthy || ShellHealth.issueCount > 0 ? "amber" : "ok"
    summary: {
        const count = attention.length;
        const things = count === 1 ? I18n.tr("1 thing to look at") : I18n.format("%1 things to look at", [count]);
        if (Doctor.report === null || attention.some(item => item.tone === "red"))
            return count > 0 ? things : "";
        return count === 0 ? I18n.tr("Everything works") : I18n.tr("Everything works") + ". " + things;
    }

    readonly property string systemName: [SysInfo.osName, SysInfo.osVersion].filter(Boolean).join(" ")
    readonly property string hardwareLine: {
        const vendor = SysInfo.deviceVendor, model = SysInfo.deviceModel;
        const device = model.toLowerCase().startsWith(vendor.toLowerCase()) ? model
            : [vendor, model].filter(Boolean).join(" ");
        const cpu = SysInfo.cpuModel.replace(/\((R|TM|tm|r)\)/g, "").replace(/\s+CPU\b.*$/, "")
            .replace(/\s+\d+-Core Processor$/, "").replace(/\s+/g, " ").trim();
        return [device, cpu, page.memoryTotal].filter(Boolean).join(" · ");
    }
    // Memory in binary units, labelled as such, and as a whole number: a
    // total reads the way the RAM was bought ("31 GiB"), where the drawer's
    // live readings keep their decimal.
    readonly property string memoryTotal: SysInfo.memTotalBytes > 0
        ? SysInfoHelpers.formatIecBytes(Math.round(SysInfo.memTotalBytes / 1073741824) * 1073741824) : ""

    // One short line for the update state, most urgent first.
    // "Updates not checked yet" rather than "Not checked yet": the system
    // check's row below can say the same words about something else.
    readonly property string updateLabel: Updates.rebootRecommended ? I18n.tr("Restart to finish")
        : Updates.ready ? (Updates.deployment.changeKind === "update" ? I18n.tr("Update ready to install")
            : I18n.tr("System change ready"))
        : Updates.runActive ? I18n.tr("Preparing…")
        : Updates.hasUpdates ? I18n.tr("Updates available")
        : Updates.restartSuggested ? I18n.tr("Restart recommended")
        : Updates.sourcesLoaded ? I18n.tr("Up to date")
        : I18n.tr("Updates not checked yet")

    // What there is to look at, most urgent first. Each entry carries its
    // words, its colour and the one action that settles it. The header's
    // Changes chip steps back on Home (SettingsView), so the waiting changes'
    // Review is here alone.
    readonly property var attention: {
        const list = [];
        const changes = SettingsChanges.count;
        if (SettingsChanges.deploymentState === "restart")
            list.push({ id: "restart", tone: "info", glyph: "power",
                title: I18n.tr("Restart to finish the system change"),
                detail: I18n.tr("It is built and checked. The previous system stays as a recovery point."),
                action: I18n.tr("Software Update…") });
        else if (SettingsChanges.deploymentState === "review")
            list.push({ id: "review", tone: "info", glyph: "list-check",
                title: I18n.tr("A system change is ready to review"),
                detail: I18n.tr("Review it in Software Update, then restart to use it."),
                action: I18n.tr("Review…") });
        else if (SettingsChanges.deploymentState === "preparing")
            list.push({ id: "preparing", tone: "neutral", glyph: "refresh",
                title: I18n.tr("Preparing a system change"),
                detail: Updates.runPhaseLabel || I18n.tr("You can keep working or close Settings."), action: "" });
        if (changes > 0)
            list.push({ id: "changes", tone: "info", glyph: "list-check",
                title: changes === 1 ? I18n.tr("1 change waiting to be applied")
                    : I18n.format("%1 changes waiting to be applied", [changes]),
                detail: SettingsChanges.pages.map(id => Settings.pageInfo(id).label).join(", "),
                action: I18n.tr("Review…") });
        if (Backup.status.valid && !Backup.configured)
            list.push({ id: "backup", tone: "amber", glyph: "database",
                title: I18n.tr("Personal files aren’t backed up"),
                detail: I18n.tr("Back up to a drive or an SSH server, protected by a recovery key."),
                action: I18n.tr("Set up…") });
        for (const check of Doctor.attention)
            // A finding keeps the colour Welcome's Ready step gives it: red
            // for a problem, amber for a suggestion.
            list.push({ id: "check:" + check.id, tone: check.state === "problem" ? "red" : "amber",
                glyph: check.id === "firmware-updates" ? "download" : "alert-triangle",
                title: Doctor.sentence(check),
                detail: check.state === "problem" ? I18n.tr("A problem, found by the system check")
                    : I18n.tr("A suggestion from the system check"),
                action: page.checkAction(check.id) });
        return list;
    }
    // One way into Software Update at a time: while something above already
    // opens it (a restart, a ready change, firmware), the version's own row
    // only says where updates stand.
    readonly property bool attentionOpensUpdates: attention.some(item =>
        item.id === "restart" || item.id === "review" || item.id === "check:firmware-updates")

    function checkAction(id) {
        switch (id) {
        case "firmware-updates": return I18n.tr("Software Update…");
        case "storage": return I18n.tr("Disk space…");
        case "battery": return I18n.tr("Power…");
        case "audio": return I18n.tr("Sound…");
        case "time": return I18n.tr("Region…");
        }
        return Assistant.connected ? I18n.tr("Ask Cybex") : "";
    }

    function show(target, tab, key) {
        if (tab)
            Settings.setTab(target, tab);
        Settings.page = target;
        if (key) {
            Settings.highlightKey = "";
            Settings.highlightKey = key;
        }
    }

    function act(item) {
        switch (item.id) {
        case "restart":
        case "review":
            Updates.show();
            return;
        case "changes":
            SettingsChanges.reviewRequested();
            return;
        case "backup":
            page.show("backup", "backups");
            return;
        case "check:firmware-updates":
            Updates.show();
            return;
        case "check:storage":
            page.show("backup", "storage");
            return;
        case "check:battery":
            page.show("power");
            return;
        case "check:audio":
            page.show("sound");
            return;
        case "check:time":
            page.show("region");
            return;
        }
        if (item.id.startsWith("check:") && Assistant.connected)
            Assistant.checkSystem();
    }

    function openConfig() {
        Settings.saveNow();
        Qt.callLater(() => {
            Settings.closePanel();
            AppEnvironment.openDefault(Settings.filePath);
        });
    }

    Claim {
        active: page.visible && Settings.panelOpen
        onClaimed: SysInfo.acquire()
        onReleased: SysInfo.release()
    }
    Binding {
        target: Backup
        property: "watched"
        value: page.visible && Settings.panelOpen
    }
    // Defer background probe subprocesses to the next event-loop turn so
    // Settings paints frame 1 before spawning helper processes, and never run
    // probes while HomePage is prewarmed behind a hidden Settings window.
    property bool initialRefreshDone: false
    // The first time it is seen it asks for the backup too. It may have been
    // made, out of sight, a moment earlier (SettingsView.prepare).
    property bool seen: false
    function scheduleProbes(includeBackup) {
        Qt.callLater(() => {
            if (!page.visible || !Settings.panelOpen)
                return;
            ShellHealth.refresh();
            Doctor.refreshIfStale();
            if (includeBackup)
                Backup.refresh();
        });
    }
    Component.onCompleted: {
        initialRefreshDone = true;
        if (page.visible && Settings.panelOpen) {
            scheduleProbes(true);
            seen = true;
        }
    }
    onVisibleChanged: {
        if (visible && Settings.panelOpen && initialRefreshDone) {
            scheduleProbes(!seen);
            seen = true;
        }
    }
    Connections {
        target: Settings
        function onPanelOpenChanged() {
            if (Settings.panelOpen && page.visible)
                page.scheduleProbes(true);
        }
    }
    Timer {
        interval: 60000
        running: page.visible && Settings.panelOpen
        repeat: true
        onTriggered: page.nowMs = Date.now()
    }
    FileView {
        path: "/etc/cybexos/release.json"
        printErrors: false
        blockLoading: true
        onLoaded: {
            try {
                page.releaseVersion = String(JSON.parse(text()).version || "");
            } catch (error) {
                page.releaseVersion = "";
            }
        }
    }

    Column {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top

        // Two by two. The two of a row share its height.
        Grid {
            id: glance
            width: parent.width
            columns: page.columnWidth < Theme.scaled(330, Theme.typeScale) ? 1 : 2
            spacing: Theme.controlGap
            readonly property real cellWidth: (width - spacing * (columns - 1)) / columns

            PaneTile {
                width: glance.cellWidth
                glyph: "device-floppy"
                tint: PageColours.of("wallpaper")
                title: SysInfo.rootFsKnown
                    ? I18n.format("%1 free", [SysInfoHelpers.formatStorageBytes(SysInfo.rootFsAvailableBytes)]) : I18n.tr("Storage")
                detail: SysInfo.rootFsKnown
                    ? I18n.format("of %1 on this computer", [SysInfoHelpers.formatStorageBytes(SysInfo.rootFsTotalBytes)]) : "—"
                readonly property bool full: SysInfo.rootFsKnown && SysInfo.rootFsUsage > 90
                level: SysInfo.rootFsKnown ? SysInfo.rootFsUsage / 100 : 0
                levelColor: full ? Theme.amber : tint
                Accessible.description: I18n.format("Opens %1", [Settings.pageInfo("backup").label])
                onPressed: page.show("backup", "storage")
            }
            PaneTile {
                width: glance.cellWidth
                visible: Battery.isLaptop
                glyph: Battery.charging ? "battery-charging" : "battery-4"
                tint: PageColours.of("power")
                title: I18n.format("%1%", [Math.round(Battery.percent)])
                detail: Battery.statusText
                readonly property bool low: Battery.percent < 15 && !Battery.pluggedIn
                detailColor: low ? Theme.amber : Theme.textMid
                level: Battery.percent / 100
                levelColor: low ? Theme.amber : tint
                Accessible.description: I18n.format("Opens %1", [Settings.pageInfo("power").label])
                onPressed: page.show("power")
            }
            PaneTile {
                width: glance.cellWidth
                visible: !Battery.isLaptop
                glyph: "cpu"
                tint: PageColours.of("displays")
                // Memory has no page of its own to open.
                pressable: false
                title: SysInfo.memKnown
                    ? I18n.format("%1 in use", [SysInfoHelpers.formatIecBytes(Math.round(SysInfo.memTotalBytes * SysInfo.memUsage / 100 / 1073741824) * 1073741824)])
                    : I18n.tr("Memory")
                detail: page.memoryTotal !== "" ? I18n.format("of %1 memory", [page.memoryTotal]) : "—"
                level: SysInfo.memKnown ? SysInfo.memUsage / 100 : 0
                levelColor: SysInfo.memUsage > 90 ? Theme.amber : tint
            }
            PaneTile {
                width: glance.cellWidth
                glyph: "cloud"
                tint: PageColours.of("backup")
                readonly property bool backed: Backup.status.valid && Backup.configured && Backup.status.lastSuccess !== ""
                title: !Backup.status.valid ? I18n.tr("Backups")
                    : !Backup.configured ? I18n.tr("Not backed up")
                    : Backup.running ? I18n.tr("Backing up…")
                    : backed ? I18n.tr("Backed up") : I18n.tr("No backup yet")
                detail: !Backup.status.valid ? "—"
                    : !Backup.configured ? I18n.tr("Your personal files")
                    : backed && !Backup.running ? I18n.format("%1, to %2", [
                        LocalTime.fromText(Backup.status.lastSuccess, page.nowMs, Settings.clock24, I18n.tr("Done")),
                        Backup.status.destination.display])
                    : Backup.status.destination.display
                detailColor: Backup.status.valid && (!Backup.configured || Backup.status.stale) ? Theme.amber : Theme.textMid
                Accessible.description: I18n.format("Opens %1", [Settings.pageInfo("backup").label])
                onPressed: page.show("backup", "backups")
            }
            PaneTile {
                width: glance.cellWidth
                glyph: NetworkStatus.known && !NetworkStatus.online ? "wifi-off" : WifiState.connected ? "wifi" : "network"
                tint: PageColours.of("network")
                title: WifiState.connected ? WifiState.name
                    : NetworkStatus.online ? I18n.tr("Online") : I18n.tr("Offline")
                detail: WifiState.connected ? (WifiState.signal >= 65 ? I18n.tr("Strong signal")
                        : WifiState.signal >= 35 ? I18n.tr("Good signal") : I18n.tr("Weak signal"))
                    : NetworkStatus.online ? I18n.tr("Over a cable") : I18n.tr("Not connected to a network")
                detailColor: NetworkStatus.known && !NetworkStatus.online ? Theme.amber : Theme.textMid
                Accessible.description: I18n.format("Opens %1", [Settings.pageInfo("network").label])
                onPressed: page.show("network")
            }
        }

        PaneCaption {
            visible: page.attention.length > 0
            text: I18n.tr("To look at")
        }
        PaneGroup {
            visible: page.attention.length > 0

            Repeater {
                model: page.attention
                delegate: PaneRow {
                    id: attentionRow
                    required property var modelData
                    glyph: modelData.glyph
                    tint: page.marks[modelData.tone]
                    title: modelData.title
                    detail: modelData.detail

                    SettingsAction {
                        visible: attentionRow.modelData.action !== ""
                        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                        text: attentionRow.modelData.action
                        secondary: true
                        Accessible.name: attentionRow.modelData.action + ", " + attentionRow.modelData.title
                        onTriggered: page.act(attentionRow.modelData)
                    }
                }
            }
        }

        PaneCaption {
            text: I18n.tr("This computer")
        }
        PaneGroup {
            PaneRow {
                glyph: "device-desktop"
                tint: "#3a4356"
                title: page.releaseVersion !== "" ? "Cybex OS " + page.releaseVersion : "Cybex OS"
                detail: [page.updateLabel, page.systemName].filter(Boolean).join(", ")

                SettingsAction {
                    visible: !page.attentionOpensUpdates
                    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                    text: I18n.tr("Software Update")
                    onTriggered: Updates.show()
                }
            }
            PaneRow {
                glyph: "cpu"
                tint: "#3a4356"
                title: SysInfo.host !== "" ? SysInfo.host : I18n.tr("This computer")
                detail: page.hardwareLine
            }
            // What the check found is listed above, in its own colour; only a
            // run that failed is amber here.
            PaneRow {
                property string searchAnchor: "home-checks"
                highlighted: Settings.highlightKey === searchAnchor
                readonly property bool failed: !Doctor.running && Doctor.report === null && Doctor.error !== ""
                glyph: failed ? "alert-triangle" : Doctor.report !== null && !Doctor.running ? "check" : "activity"
                tint: failed ? page.marks.amber : Doctor.report !== null && !Doctor.running ? page.marks.ok : page.marks.neutral
                title: I18n.tr("System check")
                detail: Doctor.running ? I18n.tr("Checking…")
                    : failed ? I18n.tr("Could not run") + ". " + Doctor.error
                    : Doctor.report === null ? I18n.tr("Not checked yet")
                    : I18n.format("%1, %2", [LocalTime.fromText(Doctor.report.checkedAt, page.nowMs, Settings.clock24, ""),
                        Doctor.attention.length === 0 ? I18n.tr("everything looks good")
                        : Doctor.attention.length === 1 ? I18n.tr("all good but one")
                        : I18n.format("all good but %1", [Doctor.attention.length])])

                SettingsAction {
                    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                    text: Doctor.running ? I18n.tr("Checking") : I18n.tr("Check again")
                    enabled: !Doctor.running
                    onTriggered: Doctor.refresh()
                }
            }
            PaneRow {
                glyph: "layout-dashboard"
                tint: page.healthTone === "ok" ? PageColours.of("bar") : page.marks[page.healthTone]
                title: I18n.tr("Desktop shell")
                detail: [ShellHealth.busy ? I18n.tr("Checking…") : ShellHealth.statusLabel,
                    ShellHealth.issueCount > 0 ? ShellHealth.recentWarnings[0] || ""
                    : ShellHealth.serviceActive
                    ? "PID " + ShellHealth.servicePid + ", " + I18n.format("up %1", [ShellHealth.uptimeLabel()])
                        + (ShellHealth.deploymentId !== ""
                            ? ", " + I18n.format("deployment %1 %2", [ShellHealth.deploymentId.slice(0, 10), ShellHealth.deploymentStatus]) : "")
                        + (ShellHealth.deploymentCheckedAt
                            ? ", " + I18n.format("checked %1", [LocalTime.fromText(ShellHealth.deploymentCheckedAt,
                                page.nowMs, Settings.clock24, ShellHealth.deploymentCheckedAt)]) : "")
                    : (ShellHealth.refreshError || I18n.tr("Inactive"))].filter(Boolean).join(". ")

                SettingsAction {
                    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                    text: ShellHealth.busy ? I18n.tr("Checking") : I18n.tr("Refresh")
                    Accessible.name: I18n.tr("Refresh shell health")
                    onTriggered: ShellHealth.refresh()
                }
            }
            PaneRow {
                glyph: "flag"
                tint: PageColours.of("assistant")
                title: I18n.tr("Welcome guide")
                detail: I18n.tr("Go through it again, or go on where you left off")
                endGlyph: "chevron-right"
                pressable: true
                accessibleName: I18n.tr("Open the welcome guide")
                onPressed: Welcome.show("")
            }
            PaneRow {
                glyph: "file-text"
                tint: "#525c72"
                title: I18n.tr("Settings file")
                detail: "~/.config/cybexos/shell.json"
                endGlyph: "external-link"
                pressable: true
                accessibleName: I18n.tr("Open the settings file")
                onPressed: page.openConfig()
            }
        }

        PaneCaption {
            visible: SettingsRecent.rows.length > 0
            text: I18n.tr("Changed lately")
        }
        PaneGroup {
            visible: SettingsRecent.rows.length > 0

            Repeater {
                model: SettingsRecent.rows.slice(0, 5)
                delegate: PaneRow {
                    id: recentRow
                    required property var modelData
                    glyph: Settings.pageInfo(modelData.page).glyph
                    tint: PageColours.of(modelData.page)
                    title: modelData.label
                    detail: [modelData.values ? modelData.before + " → " + modelData.after : "",
                        modelData.pageLabel, modelData.when].filter(Boolean).join(", ")

                    SettingsAction {
                        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                        text: I18n.tr("Show")
                        Accessible.name: I18n.format("Show %1", [recentRow.modelData.label])
                        onTriggered: {
                            if (recentRow.modelData.widget !== "")
                                Settings.openWidgetSettings(recentRow.modelData.widget);
                            page.show(recentRow.modelData.page, recentRow.modelData.tab, recentRow.modelData.anchor);
                        }
                    }
                    SettingsAction {
                        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                        secondary: true
                        text: I18n.tr("Undo")
                        Accessible.name: I18n.format("Undo %1", [recentRow.modelData.label])
                        onTriggered: SettingsRecent.undo(recentRow.modelData)
                    }
                }
            }
        }

        // On a tile of its own rather than under what is opened, where a slip
        // would land on it; the header's Undo still covers it.
        PaneCaption {
            text: I18n.tr("Start over")
        }
        PaneGroup {
            PaneRow {
                glyph: "arrow-back-up"
                tint: "#525c72"
                title: I18n.tr("Reset all settings")
                detail: I18n.tr("Every page back to its defaults. You can undo for 8 seconds.")

                SettingsAction {
                    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                    text: I18n.tr("Reset all")
                    danger: true
                    onTriggered: Settings.resetAll()
                }
            }
        }
    }
}
