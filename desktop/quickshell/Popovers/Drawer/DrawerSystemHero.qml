pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Io
import "../../Common"
import "../../Common/SysInfoHelpers.js" as SysInfoHelpers
import "DrawerFormat.js" as DrawerFormat
import ".."

// Overview's system summary: which system this is, then how its core
// resources are doing. It stays independent of drawer section settings:
// opening the Cybex OS button always answers both.
//
// One identity line ("Cybex OS 1.0.17 · NixOS 26.11", as Settings Home
// writes it), the machine with its uptime, and one plain line of how busy it
// is ("CPU 6% · Memory 34% · Disk 62%"), a reading turning amber or red when
// it needs attention. Everything else waits behind "Show details" (2026-11
// UI council: diagnostics took most of the Overview): CPU, memory and disk
// as two-line meters, a label and its full reading over a segmented meter,
// so the reading never has to be cut short; the model, processor, kernel,
// filesystem and swap; and, below this card, the top processes. Storage is
// decimal and memory binary (docs/shell-states.md).
Rectangle {
    id: root

    // View state, not a setting: the details stay as they were left while
    // the shell runs (DrawerViewState), and DrawerOverview shows the top
    // processes by the same switch.
    readonly property bool detailsOpen: DrawerViewState.overviewDetails
    property string releaseVersion: ""

    width: parent ? parent.width : 0
    height: implicitHeight
    implicitHeight: heroContent.implicitHeight + Theme.scaled(24)
    radius: Theme.rowRadius + 2
    color: Theme.chip
    // Light mode's card edge; dark mode draws none (docs/shell-states.md).
    border.width: Theme.cardEdgeWidth
    border.color: Theme.cardEdge

    readonly property int logoSize: Theme.scaled(32)
    readonly property bool cybexosIdentity:
        (SysInfo.osId.toLowerCase() === "nixos" || OsBase.arch) && SysInfo.osName !== ""
    readonly property string osRelease:
        [SysInfo.osName, SysInfo.osVersion].filter(Boolean).join(" ")
    readonly property string identityLine: cybexosIdentity
        ? [root.releaseVersion !== "" ? "Cybex OS " + root.releaseVersion : "Cybex OS",
            root.osRelease].filter(Boolean).join(" · ")
        : root.osRelease !== "" ? root.osRelease
        : I18n.tr("System information unavailable")
    readonly property string fullModel:
        DrawerFormat.fullModel(SysInfo.deviceVendor, SysInfo.deviceModel)
    readonly property string machineModel:
        DrawerFormat.compactModel(SysInfo.deviceVendor, SysInfo.deviceModel)
    readonly property string machineLine: [
        root.machineModel || I18n.tr("Device model unavailable"),
        SysInfo.uptimeKnown
            ? I18n.format("up %1", [DrawerFormat.shortUptime(SysInfo.uptimeSecs)]) : ""
    ].filter(Boolean).join(" · ")

    readonly property string cpuReading: SysInfo.cpuUsageKnown
        ? Math.round(SysInfo.cpuUsage) + "%" : I18n.tr("Unavailable")
    readonly property string memoryReading: {
        if (!SysInfo.memKnown)
            return I18n.tr("Memory unavailable");
        const used = DrawerFormat.pair(SysInfoHelpers.formatIecBytes(SysInfo.memUsedBytes),
            SysInfoHelpers.formatIecBytes(SysInfo.memTotalBytes));
        if (!SysInfo.swapKnown)
            return used;
        if (SysInfo.swapTotalBytes === 0)
            return used + " · " + I18n.tr("no swap");
        return used + " · " + I18n.format("swap %1",
            [SysInfoHelpers.formatIecBytes(SysInfo.swapUsedBytes)]);
    }
    readonly property string diskReading: SysInfo.rootFsKnown
        ? DrawerFormat.pair(SysInfoHelpers.formatStorageBytes(SysInfo.rootFsUsedBytes),
            SysInfoHelpers.formatStorageBytes(SysInfo.rootFsTotalBytes))
            + " · " + I18n.format("%1 free",
                [SysInfoHelpers.formatStorageBytes(SysInfo.rootFsAvailableBytes)])
        : I18n.tr("Storage unavailable")
    readonly property string swapDetail: !SysInfo.swapKnown ? ""
        : SysInfo.swapTotalBytes === 0 ? I18n.tr("No swap")
        : I18n.format("%1 used of %2", [SysInfoHelpers.formatIecBytes(SysInfo.swapUsedBytes),
            SysInfoHelpers.formatIecBytes(SysInfo.swapTotalBytes)])

    // How serious each reading is: 0 fine, 1 worth a look, 2 act now. The
    // meters tint their rows and the summary colours its readings by it.
    readonly property int cpuSeverity: !SysInfo.cpuTempKnown ? 0
        : SysInfo.cpuTemp >= 80 ? 2 : SysInfo.cpuTemp >= 65 ? 1 : 0
    readonly property int memorySeverity: !SysInfo.memKnown ? 0
        : SysInfo.memUsage >= 95 ? 2 : SysInfo.memUsage >= 85 ? 1 : 0
    readonly property int diskSeverity: !SysInfo.rootFsKnown ? 0
        : SysInfo.rootFsUsage >= 90 ? 2 : SysInfo.rootFsUsage >= 80 ? 1 : 0

    // The collapsed card's one line: each known reading, in plain words.
    // Keyed rather than listed, so a new sample updates the readings in
    // place instead of rebuilding them.
    readonly property var summary: ({
        cpu: SysInfo.cpuUsageKnown ? {
            text: cpuSeverity > 0
                ? I18n.format("CPU %1% · %2 °C", [Math.round(SysInfo.cpuUsage), SysInfo.cpuTemp])
                : I18n.format("CPU %1%", [Math.round(SysInfo.cpuUsage)]),
            severity: cpuSeverity
        } : null,
        memory: SysInfo.memKnown ? {
            text: I18n.format("Memory %1%", [Math.round(SysInfo.memUsage)]),
            severity: memorySeverity
        } : null,
        disk: SysInfo.rootFsKnown ? {
            text: diskSeverity > 0
                ? I18n.format("Disk %1% · %2 free", [Math.round(SysInfo.rootFsUsage),
                    SysInfoHelpers.formatStorageBytes(SysInfo.rootFsAvailableBytes)])
                : I18n.format("Disk %1%", [Math.round(SysInfo.rootFsUsage)]),
            severity: diskSeverity
        } : null
    })
    readonly property var summaryShown: ["cpu", "memory", "disk"]
        .filter(key => summary[key] !== null)

    function toggleDetails() {
        DrawerViewState.overviewDetails = !DrawerViewState.overviewDetails;
    }

    // What the details list; a fact the system did not report is left out.
    readonly property var details: [
        { label: I18n.tr("Model"), value: root.fullModel !== root.machineModel ? root.fullModel : "" },
        { label: I18n.tr("Processor"), value: SysInfo.cpuModel },
        { label: I18n.tr("Kernel"), value: SysInfo.kernelRelease },
        { label: I18n.tr("Filesystem"), value: SysInfo.rootFsType },
        { label: I18n.tr("Swap"), value: root.swapDetail }
    ].filter(row => row.value !== "")

    // Rolling 20-sample in-memory sparkline history collected ONLY while this
    // card is visible (zero background work when closed).
    property var cpuHistory: []
    property var memHistory: []

    function pushSample(series, value) {
        const next = series.concat([Math.max(0, Math.min(100, Number(value) || 0))]);
        return next.length > 20 ? next.slice(next.length - 20) : next;
    }

    function recordPulse() {
        if (!root.visible)
            return;
        if (SysInfo.cpuUsageKnown)
            cpuHistory = pushSample(cpuHistory, SysInfo.cpuUsage);
        if (SysInfo.memKnown)
            memHistory = pushSample(memHistory, SysInfo.memUsage);
    }

    onVisibleChanged: if (visible) recordPulse()

    Connections {
        target: SysInfo
        enabled: root.visible
        function onCpuUsageChanged() { root.recordPulse(); }
    }

    readonly property string powerDrawText: {
        if (!Battery.isLaptop || !Battery.device || !Battery.device.ready)
            return "";
        const watts = Math.abs(Number(Battery.device.changeRate) || 0);
        if (watts < 0.2)
            return "";
        return Battery.charging
            ? I18n.format("+%1 W", [watts.toFixed(1)])
            : I18n.format("-%1 W", [watts.toFixed(1)]);
    }

    // The installed release, read the way Settings Home reads it.
    FileView {
        path: "/etc/cybexos/release.json"
        printErrors: false
        blockLoading: true
        onLoaded: {
            try {
                root.releaseVersion = String(JSON.parse(text()).version || "");
            } catch (error) {
                root.releaseVersion = "";
            }
        }
        onLoadFailed: root.releaseVersion = ""
    }

    component MetricRow: Rectangle {
        id: metric

        required property string label
        required property bool known
        required property real percent
        required property string reading
        property string status: ""
        property color statusColor: Theme.textMid
        property color meterColor: Theme.accent
        property int severity: 0
        property string accessibleDescription: ""
        required property string accessibleName

        // The reading moves under its label only when both no longer fit
        // on one line (a large text size, a narrow drawer).
        readonly property bool stacked: metricLabel.implicitWidth + Theme.controlSpacing
            + metricReadingRow.implicitWidth > metricContent.width

        width: parent ? parent.width : 0
        height: implicitHeight
        implicitHeight: metricContent.implicitHeight + Theme.scaled(10)
        radius: Theme.rowRadius
        color: severity >= 2 ? Theme.redBgSoft
            : severity === 1 ? Theme.amberBgSoft : "transparent"

        Accessible.role: Accessible.StaticText
        Accessible.name: metric.accessibleName
        Accessible.description: metric.accessibleDescription

        Column {
            id: metricContent

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: Theme.scaled(4)
            anchors.rightMargin: Theme.scaled(4)
            anchors.topMargin: Theme.scaled(5)
            spacing: Theme.scaled(5)

            Item {
                width: parent.width
                height: metric.stacked
                    ? metricLabel.implicitHeight + Theme.scaled(2) + metricReadingRow.height
                    : Math.max(metricLabel.implicitHeight, metricReadingRow.height)

                Text {
                    id: metricLabel
                    y: metric.stacked ? 0
                        : (parent.height - implicitHeight) / 2
                    text: metric.label
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightSemibold
                    font.letterSpacing: 0.7
                    color: Theme.textMid
                    Accessible.ignored: true
                }

                Row {
                    id: metricReadingRow

                    x: metric.stacked ? 0 : parent.width - width
                    y: metric.stacked ? metricLabel.implicitHeight + Theme.scaled(2)
                        : (parent.height - height) / 2
                    spacing: Theme.scaled(5)

                    Text {
                        id: metricReading

                        width: Math.min(implicitWidth, metricContent.width)
                        text: metric.reading
                        wrapMode: Text.Wrap
                        font.family: Theme.fontNumeric
                        font.pixelSize: Theme.typography.secondary
                        font.weight: Theme.weightMedium
                        font.features: Theme.tabularNumberFeatures
                        color: metric.known ? Theme.textHi : Theme.textMid
                        Accessible.ignored: true
                    }

                    Text {
                        visible: metric.status !== ""
                        text: "· " + metric.status
                        font.family: Theme.fontNumeric
                        font.pixelSize: Theme.typography.secondary
                        font.weight: Theme.weightMedium
                        font.features: Theme.tabularNumberFeatures
                        color: metric.statusColor
                        Accessible.ignored: true
                    }
                }
            }

            BlockMeter {
                width: parent.width
                height: Theme.scaled(6)
                value: metric.known ? metric.percent / 100 : 0
                fillColor: metric.meterColor
                trackColor: Theme.hairline
                dimmed: !metric.known
                Accessible.ignored: true
            }
        }
    }

    Column {
        id: heroContent

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Theme.scaled(12)
        spacing: Theme.scaled(8)

        Item {
            width: parent.width
            height: Math.max(root.logoSize, identity.implicitHeight)

            Item {
                id: mark
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: root.logoSize
                height: root.logoSize

                BrandIcon {
                    anchors.fill: parent
                    name: "cybexos"
                    visible: root.cybexosIdentity
                }

                Rectangle {
                    anchors.fill: parent
                    visible: !root.cybexosIdentity
                    radius: Theme.rowRadius
                    color: Theme.chipHover

                    Sym {
                        anchors.centerIn: parent
                        name: "computer"
                        size: Theme.iconLarge
                        color: Theme.accentText
                    }
                }
            }

            Column {
                id: identity
                anchors.left: mark.right
                anchors.leftMargin: Theme.scaled(10)
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.scaled(2)

                Text {
                    width: parent.width
                    text: root.identityLine
                    wrapMode: Text.Wrap
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightSemibold
                    color: Theme.textHi
                }

                Text {
                    width: parent.width
                    text: root.machineLine
                    wrapMode: Text.Wrap
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textMid
                }

                // Wraps reading by reading at a larger text size; a reading
                // that needs attention takes the status colour.
                Flow {
                    id: summaryLine
                    visible: !root.detailsOpen && root.summaryShown.length > 0
                    width: parent.width
                    spacing: Theme.iconTextSpacing
                    Accessible.role: Accessible.StaticText
                    Accessible.name: root.summaryShown.map(key => root.summary[key].text).join(", ")

                    Repeater {
                        model: ["cpu", "memory", "disk"]

                        delegate: Row {
                            id: reading

                            required property string modelData
                            readonly property var entry: root.summary[modelData]

                            visible: entry !== null
                            spacing: Theme.iconTextSpacing

                            Text {
                                visible: root.summaryShown.indexOf(reading.modelData) > 0
                                text: "·"
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.secondary
                                color: Theme.textMid
                                Accessible.ignored: true
                            }

                            Text {
                                text: reading.entry ? reading.entry.text : ""
                                font.family: Theme.fontNumeric
                                font.pixelSize: Theme.typography.secondary
                                font.weight: reading.entry && reading.entry.severity > 0
                                    ? Theme.weightSemibold : Theme.weightMedium
                                font.features: Theme.tabularNumberFeatures
                                color: !reading.entry ? Theme.textMid
                                    : reading.entry.severity >= 2 ? Theme.redText
                                    : reading.entry.severity === 1 ? Theme.amber : Theme.textMid
                                Accessible.ignored: true
                            }
                        }
                    }
                }
            }
        }

        // Compact live pulse sparkline strip (CPU bars + laptop power draw)
        // when the overview card is open — updates only from live SysInfo ticks.
        Item {
            id: pulseStrip
            visible: !root.detailsOpen && root.cpuHistory.length > 1
            width: parent.width
            height: Theme.scaled(22)

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                height: Theme.scaled(16)

                Repeater {
                    model: root.cpuHistory

                    delegate: Rectangle {
                        required property real modelData
                        anchors.bottom: parent.bottom
                        width: Theme.scaled(4)
                        height: Math.max(2, Math.round((modelData / 100) * Theme.scaled(16)))
                        radius: 1
                        color: modelData >= 85 ? Theme.redText
                            : modelData >= 65 ? Theme.amber
                            : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.72)
                    }
                }
            }

            Text {
                visible: root.powerDrawText !== ""
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: root.powerDrawText
                font.family: Theme.fontNumeric
                font.pixelSize: Theme.typography.metadata
                font.weight: Theme.weightMedium
                font.features: Theme.tabularNumberFeatures
                color: Battery.charging ? Theme.accentText : Theme.textMid
            }
        }

        Column {
            visible: root.detailsOpen
            width: parent.width
            spacing: 0

            MetricRow {
                label: I18n.tr("CPU")
                known: SysInfo.cpuUsageKnown
                percent: SysInfo.cpuUsage
                reading: root.cpuReading
                // Temperature joins the reading only when a sensor reports it.
                status: SysInfo.cpuTempKnown ? SysInfo.cpuTemp + " °C" : ""
                statusColor: SysInfo.cpuTemp >= 80 ? Theme.redText
                    : SysInfo.cpuTemp >= 65 ? Theme.amber : Theme.textHi
                severity: root.cpuSeverity
                // Whole phrases, one per fact, so each reads in the session's language.
                accessibleName: [
                    I18n.tr("CPU"),
                    SysInfo.cpuUsageKnown
                        ? I18n.format("%1 percent utilization", [Math.round(SysInfo.cpuUsage)])
                        : I18n.tr("utilization unavailable"),
                    SysInfo.cpuModel !== "" ? SysInfo.cpuModel : I18n.tr("processor model unavailable"),
                    SysInfo.cpuTempKnown
                        ? I18n.format("%1 degrees Celsius", [SysInfo.cpuTemp])
                        : I18n.tr("temperature unavailable")
                ].join(", ")
            }

            MetricRow {
                label: I18n.tr("MEMORY")
                known: SysInfo.memKnown
                percent: SysInfo.memUsage
                reading: root.memoryReading
                meterColor: !SysInfo.memKnown ? Theme.accent
                    : SysInfo.memUsage >= 95 ? Theme.red
                    : SysInfo.memUsage >= 85 ? Theme.amber : Theme.accent
                severity: root.memorySeverity
                accessibleName: [I18n.tr("Memory")].concat(SysInfo.memKnown ? [
                    I18n.format("%1 percent", [Math.round(SysInfo.memUsage)]),
                    I18n.format("%1 used of %2", [SysInfoHelpers.formatIecBytes(SysInfo.memUsedBytes),
                        SysInfoHelpers.formatIecBytes(SysInfo.memTotalBytes)])
                ] : [I18n.tr("unavailable")], [
                    !SysInfo.swapKnown ? I18n.tr("swap unavailable")
                        : SysInfo.swapTotalBytes === 0 ? I18n.tr("no swap")
                        : I18n.format("%1 swap used of %2", [SysInfoHelpers.formatIecBytes(SysInfo.swapUsedBytes),
                            SysInfoHelpers.formatIecBytes(SysInfo.swapTotalBytes)])
                ]).join(", ")
            }

            MetricRow {
                label: I18n.tr("DISK")
                known: SysInfo.rootFsKnown
                percent: SysInfo.rootFsUsage
                reading: root.diskReading
                meterColor: !SysInfo.rootFsKnown ? Theme.accent
                    : SysInfo.rootFsUsage >= 90 ? Theme.red
                    : SysInfo.rootFsUsage >= 80 ? Theme.amber : Theme.accent
                severity: root.diskSeverity
                accessibleName: [I18n.tr("Disk")].concat(SysInfo.rootFsKnown ? [
                    I18n.format("%1 percent", [Math.round(SysInfo.rootFsUsage)]),
                    I18n.format("%1 used of %2", [SysInfoHelpers.formatStorageBytes(SysInfo.rootFsUsedBytes),
                        SysInfoHelpers.formatStorageBytes(SysInfo.rootFsTotalBytes)]),
                    I18n.format("%1 available", [SysInfoHelpers.formatStorageBytes(SysInfo.rootFsAvailableBytes)]),
                    I18n.format("filesystem %1", [SysInfo.rootFsType])
                ] : [I18n.tr("unavailable")].concat(SysInfo.rootFsError !== "" ? [SysInfo.rootFsError] : []))
                    .join(", ")
                accessibleDescription: SysInfo.rootFsError
            }
        }

        // A label lane as wide as the longest label, then values that wrap.
        Column {
            id: detailList
            visible: root.detailsOpen && root.details.length > 0
            width: parent.width
            spacing: Theme.scaled(3)

            // Reading the font ties the lane to the text size as well.
            readonly property real lane: detailMetrics.font.pixelSize > 0
                ? Math.ceil(root.details.reduce((widest, row) =>
                    Math.max(widest, detailMetrics.advanceWidth(row.label)), 0))
                : 0

            FontMetrics {
                id: detailMetrics
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
            }

            Repeater {
                model: root.details

                delegate: Item {
                    id: detailRow

                    required property var modelData

                    width: detailList.width
                    height: Math.max(detailLabel.implicitHeight, detailValue.implicitHeight)
                    Accessible.role: Accessible.StaticText
                    Accessible.name: modelData.label + ", " + modelData.value

                    Text {
                        id: detailLabel
                        width: detailList.lane
                        text: detailRow.modelData.label
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        color: Theme.textMid
                        Accessible.ignored: true
                    }

                    Text {
                        id: detailValue
                        x: detailList.lane + Theme.controlSpacing
                        width: Math.max(0, parent.width - x)
                        text: detailRow.modelData.value
                        wrapMode: Text.Wrap
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        color: Theme.textHi
                        Accessible.ignored: true
                    }
                }
            }
        }

        // ---- details -----------------------------------------------------
        // Tertiary tier (docs/shell-states.md): text with a chevron in a
        // 32 px hit box, at the card's foot whether it is open or not.
        Rectangle {
            id: detailsToggle
            objectName: "overviewDetailsToggle"
            x: -Theme.scaled(6)
            width: detailsRow.implicitWidth + Theme.scaled(12)
            height: Math.max(Theme.inlineActionHeight, detailsRow.implicitHeight + Theme.scaled(8))
            radius: Theme.chipRadius
            color: "transparent"
            border.width: Theme.focusWidth(activeFocus)
            border.color: Theme.focusRing
            activeFocusOnTab: visible
            Accessible.role: Accessible.Button
            Accessible.name: root.detailsOpen ? I18n.tr("Hide details") : I18n.tr("Show details")
            Accessible.description: I18n.tr("Usage meters, system facts and top processes")
            Accessible.onPressAction: root.toggleDetails()

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                        || event.key === Qt.Key_Space) {
                    root.toggleDetails();
                    event.accepted = true;
                }
            }

            StateLayer {
                anchors.fill: parent
                radius: parent.radius
                hovered: detailsMouse.containsMouse
                pressed: detailsMouse.pressed
                pressPoint: Qt.point(detailsMouse.mouseX, detailsMouse.mouseY)
            }

            Row {
                id: detailsRow
                anchors.centerIn: parent
                spacing: Theme.scaled(4)

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.detailsOpen ? I18n.tr("Hide details") : I18n.tr("Show details")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                    font.weight: Theme.weightMedium
                    color: Theme.accentText
                    Accessible.ignored: true
                }

                Sym {
                    anchors.verticalCenter: parent.verticalCenter
                    name: root.detailsOpen ? "expand_less" : "expand_more"
                    size: Theme.iconSmall
                    color: Theme.accentText
                }
            }

            MouseArea {
                id: detailsMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    detailsToggle.forceActiveFocus();
                    root.toggleDetails();
                }
            }
        }
    }
}
