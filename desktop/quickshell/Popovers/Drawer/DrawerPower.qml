pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Io
import "../../Common"
import "../../Common/BatteryHistoryModel.js" as HistoryModel
import "../../Common/BatteryViewHelpers.js" as BatteryView
import ".."
import "DrawerFormat.js" as DrawerFormat

// The drawer's Power tab: the charge reading and its meter, the power
// profile, battery preservation and stay-awake. Without a battery to read it
// says why in the drawer's one empty-state pattern (DrawerEmptyState) —
// this computer has none, or the power service is not running — and keeps
// the power mode and Stay awake below it, which work either way.
Column {
    id: root

    // UPower answers for the display device once it is running.
    readonly property bool serviceReady: displayDevice !== null && displayDevice.ready === true
    // "" while there is a battery to show; otherwise why there is not.
    readonly property string emptyKind: !serviceReady ? "service"
        : !Battery.isLaptop ? "battery" : ""

    readonly property var displayDevice: Battery.device
    readonly property int level: Math.round(Battery.percent)
    readonly property bool discharging: !Battery.pluggedIn
    readonly property bool critical: discharging
        && level <= Settings.modOpts.batt.critAt
    readonly property bool warning: discharging
        && level <= Settings.modOpts.batt.warnAt
    readonly property color levelColor: critical ? Theme.red
        : warning ? Theme.amber : Theme.accent
    readonly property real estimateSeconds: !displayDevice ? 0
        : Battery.charging ? displayDevice.timeToFull
        : discharging ? displayDevice.timeToEmpty : 0
    readonly property string statusLine: {
        const parts = [Battery.statusText];
        if (estimateSeconds > 0)
            parts.push(BatteryView.formatDuration(estimateSeconds));
        if (displayDevice && displayDevice.changeRate > 0)
            parts.push(BatteryView.formatW(displayDevice.changeRate));
        return parts.join(" · ");
    }

    property string cycleCountText: BatteryView.MISSING

    width: parent ? parent.width : 0
    spacing: Theme.scaled(14)

    Claim {
        active: root.visible
        onClaimed: {
            Battery.ensure();
            PowerProfileState.ensure();
            BatteryHealth.acquire();
            cycleCountProcess.running = true;
        }
        onReleased: BatteryHealth.release()
    }

    // cycle_count is not exposed by UPower; read the packs directly, the way
    // the old battery popover did.
    Process {
        id: cycleCountProcess
        command: ["sh", "-c",
            "printf '%s\\n' /sys/class/power_supply/BAT*/cycle_count | LC_ALL=C sort | while IFS= read -r file; do [ -e \"$file\" ] || continue; value=; IFS= read -r value < \"$file\"; printf '%s\\n' \"$value\"; done"]
        stdout: StdioCollector {
            onStreamFinished: root.cycleCountText = BatteryView.parseCycleCounts(text)
        }
    }

    DrawerEmptyState {
        visible: root.emptyKind !== ""
        glyph: root.serviceReady ? "plug" : "battery_alert"
        title: root.emptyKind === "service" ? I18n.tr("Power service isn't running")
            : I18n.tr("No battery")
        detail: root.emptyKind === "service"
            ? I18n.tr("Battery level can't be read until it starts.")
            : I18n.tr("This computer runs on mains power.")
    }

    // ---- charge ----------------------------------------------------------
    Item {
        visible: root.emptyKind === ""
        width: parent.width
        height: 56

        Column {
            anchors.left: parent.left
            anchors.leftMargin: 4
            anchors.right: heroGlyph.left
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 5

            Row {
                spacing: 2

                Text {
                    text: String(root.level)
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.displayLarge
                    font.weight: Theme.weightSemibold
                    font.letterSpacing: -1.5
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textHi
                }

                Text {
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 5
                    text: "%"
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.subtitle
                    color: Theme.textFaint
                }
            }

            Text {
                text: root.statusLine
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textFaint
            }
        }

        Sym {
            id: heroGlyph
            anchors.right: parent.right
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            name: Battery.charging ? "battery_charging_full"
                : root.critical ? "battery_alert"
                : root.level >= 95 ? "battery_full"
                : root.level >= 80 ? "battery_6_bar"
                : root.level >= 65 ? "battery_5_bar"
                : root.level >= 50 ? "battery_4_bar"
                : root.level >= 35 ? "battery_3_bar"
                : root.level >= 20 ? "battery_2_bar" : "battery_1_bar"
            size: 30
            color: Theme.textMid
        }
    }

    Rectangle {
        visible: root.emptyKind === ""
        width: parent.width - 8
        x: 4
        height: 8
        radius: 4
        color: Theme.hairline

        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: parent.width * Math.max(0, Math.min(100, root.level)) / 100
            radius: 4
            color: root.levelColor
        }
    }

    // ---- history ---------------------------------------------------------
    // The last 24 hours, oldest on the left (BatteryHistory): the charge at
    // each hour's end as a bar against faint 50% and 100% lines, fainter
    // where the laptop was asleep or off and the level is estimated between
    // the readings either side, over a strip for the part of the hour on
    // external power. Pointing at an hour gives its charge and what it did
    // in the label's place.
    Column {
        id: history

        readonly property var chart: BatteryHistory.chart
        readonly property int hoveredIndex: chartMouse.containsMouse
            ? Math.max(0, Math.min(chart.columns.length - 1,
                Math.floor(chartMouse.mouseX / chartArea.slot))) : -1
        readonly property var hovered: hoveredIndex >= 0 ? chart.columns[hoveredIndex] : null

        function clock(seconds) {
            return Qt.formatTime(new Date(seconds * 1000), Settings.timeFormat);
        }

        readonly property string screenText: chart.screen >= 60
            ? BatteryView.formatDuration(chart.screen) : I18n.tr("0 min")

        function hourText(hour) {
            const span = I18n.format("%1–%2", [clock(hour.start), clock(hour.start + 3600)]);
            if (hour.level < 0)
                return I18n.format("%1: no reading", [span]);
            const level = String(Math.round(hour.level));
            if (!hour.measured)
                return I18n.format("%1: about %2%, asleep or off", [span, level]);
            if (hour.change === null)
                return I18n.format("%1: %2%", [span, level]);
            const change = HistoryModel.roundChange(hour.change);
            if (change === 0)
                return I18n.format("%1: %2%, no change", [span, level]);
            if (change > 0)
                return I18n.format("%1: %2%, charged %3%", [span, level, String(change)]);
            return I18n.format("%1: %2%, used %3%", [span, level, String(-change)]);
        }

        visible: root.emptyKind === "" && BatteryHistory.available && chart.hasData
        width: parent.width
        spacing: 8

        Claim {
            active: root.visible && root.emptyKind === ""
            onClaimed: BatteryHistory.acquire()
            onReleased: BatteryHistory.release()
        }

        SectionLabel {
            width: parent.width
            text: I18n.tr("BATTERY HISTORY")
            detail: history.hovered !== null ? history.hourText(history.hovered)
                : I18n.tr("Last 24 hours")
        }

        Item {
            id: chartArea

            readonly property real slot: width / Math.max(1, history.chart.columns.length)
            readonly property int levelHeight: Theme.scaled(44)
            readonly property int stripHeight: 3

            x: 4
            width: parent.width - 8
            height: levelHeight + 4 + stripHeight
            Accessible.role: Accessible.Chart
            Accessible.name: I18n.tr("Battery history")
            Accessible.description: I18n.format("Last 24 hours: screen on %1, %2% of the battery used",
                [history.screenText, String(Math.round(history.chart.used))])

            // 100% and 50%, so a bar's height reads as the charge.
            Repeater {
                model: [1, 0.5]

                delegate: Rectangle {
                    required property real modelData

                    y: Math.round(chartArea.levelHeight * (1 - modelData))
                    width: chartArea.width
                    height: 1
                    color: Theme.hairlineSoft
                }
            }

            Repeater {
                model: history.chart.columns

                delegate: Item {
                    id: hourColumn

                    required property var modelData
                    required property int index

                    x: Math.round(index * chartArea.slot)
                    width: Math.round((index + 1) * chartArea.slot) - x - 2
                    height: chartArea.height

                    Rectangle {
                        visible: history.hoveredIndex === hourColumn.index
                        x: -1
                        y: -2
                        width: parent.width + 2
                        height: parent.height + 4
                        radius: 3
                        color: Theme.chipHover
                    }

                    Rectangle {
                        visible: hourColumn.modelData.level >= 0
                        y: chartArea.levelHeight - height
                        width: parent.width
                        height: Math.max(2, Math.round(chartArea.levelHeight
                            * hourColumn.modelData.level / 100))
                        radius: 2
                        color: Theme.accent
                        opacity: hourColumn.modelData.measured ? 1 : 0.32
                    }

                    Rectangle {
                        y: chartArea.height - height
                        width: parent.width
                        height: chartArea.stripHeight
                        radius: 1
                        color: Theme.chip

                        Rectangle {
                            width: Math.round(parent.width * hourColumn.modelData.plugged / 3600)
                            height: parent.height
                            radius: 1
                            color: Theme.accent
                        }
                    }
                }
            }

            MouseArea {
                id: chartMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
            }
        }

        Row {
            id: stats

            x: 4
            width: parent.width - 8
            spacing: Theme.scaled(16)

            Repeater {
                model: [
                    { label: I18n.tr("Screen on"),
                        value: history.screenText },
                    { label: I18n.tr("Battery used"),
                        value: Math.round(history.chart.used) + "%" }
                ]

                delegate: Item {
                    id: stat

                    required property var modelData

                    width: (stats.width - stats.spacing) / 2
                    height: statValue.implicitHeight

                    Text {
                        anchors.left: parent.left
                        anchors.right: statValue.left
                        anchors.rightMargin: 8
                        anchors.baseline: statValue.baseline
                        text: stat.modelData.label
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        color: Theme.textFaint
                        elide: Text.ElideRight
                    }

                    Text {
                        id: statValue
                        anchors.right: parent.right
                        text: stat.modelData.value
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        font.weight: Theme.weightMedium
                        font.features: Theme.tabularNumberFeatures
                        color: Theme.textHi
                    }
                }
            }
        }
    }

    // ---- power profile ---------------------------------------------------
    // One segmented radio group, reached with Tab at the chosen profile (or
    // the first, while none is); the arrows, Home and End move and choose,
    // Enter and Space choose the focused one (DrawerFormat.segmentTarget,
    // the way Settings/PillRow answers). Focus moves before the profile does:
    // activeFocusOnTab follows the choice, and Qt will not clear it on the
    // item that still holds focus.
    Rectangle {
        id: profileGroup

        readonly property var profiles: PowerProfileState.hasPerformanceProfile
            ? [
                { profile: PowerProfileState.powerSaverValue, glyph: "eco", label: I18n.tr("Saver") },
                { profile: PowerProfileState.balancedValue, glyph: "balance", label: I18n.tr("Balanced") },
                { profile: PowerProfileState.performanceValue, glyph: "speed", label: I18n.tr("Performance") }
            ]
            : [
                { profile: PowerProfileState.powerSaverValue, glyph: "eco", label: I18n.tr("Saver") },
                { profile: PowerProfileState.balancedValue, glyph: "balance", label: I18n.tr("Balanced") }
            ]
        readonly property bool anyChosen: profiles.some(
            entry => entry.profile === PowerProfileState.profile)

        function choose(index) {
            const entry = profiles[index];
            if (entry !== undefined)
                PowerProfileState.setProfile(entry.profile);
        }

        width: parent.width
        height: 38
        radius: 10
        color: Theme.chip
        border.width: Theme.cardEdgeWidth
        border.color: Theme.cardEdge
        Accessible.role: Accessible.Grouping
        Accessible.name: I18n.tr("Power mode")

        Row {
            anchors.fill: parent
            anchors.margins: 3
            spacing: 3

            Repeater {
                id: profileRepeater

                model: profileGroup.profiles

                delegate: Rectangle {
                    id: profileChoice

                    required property var modelData
                    required property int index
                    readonly property bool on:
                        PowerProfileState.profile === modelData.profile

                    width: (parent.width - 3 * (profileGroup.profiles.length - 1))
                        / profileGroup.profiles.length
                    height: parent.height
                    radius: Theme.concentricRadius(profileGroup.radius, 3)
                    color: on ? Theme.segmentSelected : "transparent"
                    activeFocusOnTab: on || (!profileGroup.anyChosen && index === 0)
                    border.width: Theme.focusWidth(activeFocus)
                    border.color: Theme.focusRing

                    Behavior on color {
                        ColorAnimation { duration: Theme.chipFadeDuration }
                    }

                    Keys.onPressed: event => {
                        const next = DrawerFormat.segmentTarget(event.key, index,
                            profileRepeater.count);
                        if (next < 0)
                            return;
                        if (next !== index)
                            profileRepeater.itemAt(next).forceActiveFocus();
                        else
                            profileState.pulseCenter();
                        profileGroup.choose(next);
                        event.accepted = true;
                    }

                    StateLayer {
                        id: profileState
                        anchors.fill: parent
                        radius: parent.radius
                        hovered: profileMouse.containsMouse
                        pressed: profileMouse.pressed
                        tint: Theme.textHi
                        pressPoint: Qt.point(profileMouse.mouseX, profileMouse.mouseY)
                    }

                    Row {
                        anchors.centerIn: parent
                        spacing: 6

                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            name: profileChoice.modelData.glyph
                            size: 16
                            color: profileChoice.on ? Theme.textHi : Theme.textFaint
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: profileChoice.modelData.label
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            font.weight: profileChoice.on
                                ? Theme.weightSemibold : Theme.weightMedium
                            color: profileChoice.on ? Theme.textHi : Theme.textFaint
                        }
                    }

                    MouseArea {
                        id: profileMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            profileChoice.forceActiveFocus();
                            PowerProfileState.setProfile(profileChoice.modelData.profile);
                        }
                    }

                    Accessible.role: Accessible.RadioButton
                    Accessible.checked: profileChoice.on
                    Accessible.name: I18n.format("%1 power profile", [profileChoice.modelData.label])
                    Accessible.onPressAction: profileGroup.choose(profileChoice.index)
                }
            }
        }
    }

    // ---- switches --------------------------------------------------------
    Column {
        width: parent.width
        spacing: 2

        Item {
            visible: Battery.isLaptop && (BatteryHealth.supported || !BatteryHealth.known)
            width: parent.width
            height: 40

            Sym {
                id: healthMark
                anchors.left: parent.left
                anchors.leftMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                name: "battery_saver"
                size: 18
                color: BatteryHealth.enabled ? Theme.accentText : Theme.textMid
            }

            Column {
                anchors.left: healthMark.right
                anchors.leftMargin: 12
                anchors.right: healthToggle.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1

                Text {
                    width: parent.width
                    text: I18n.tr("Preserve battery health")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                    font.weight: Theme.weightMedium
                    color: Theme.textHi
                    elide: Text.ElideRight
                }

                Text {
                    width: parent.width
                    text: {
                        const parts = [];
                        if (BatteryHealth.error !== "")
                            parts.push(BatteryHealth.error);
                        else
                            parts.push(BatteryHealth.enabled
                                ? BatteryHealth.limitText : I18n.tr("Charge to 100%"));
                        if (root.cycleCountText !== BatteryView.MISSING)
                            parts.push(I18n.format("%1 cycles", [root.cycleCountText]));
                        return parts.join(" · ");
                    }
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    color: BatteryHealth.error !== ""
                        ? Theme.redText : Theme.textFaint
                    elide: Text.ElideRight
                }
            }

            Toggle {
                id: healthToggle
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                metrics: Theme.switchCompact
                checked: BatteryHealth.enabled
                enabled: BatteryHealth.known && BatteryHealth.supported
                    && !BatteryHealth.busy
                accessibleName: I18n.tr("Preserve battery health")
                onToggled: value => BatteryHealth.setEnabled(value)
            }
        }

        // Grows with its subtitle, which wraps at a larger text size.
        Item {
            width: parent.width
            height: Math.max(40, awakeCopy.implicitHeight + Theme.scaled(8))

            Sym {
                id: awakeMark
                anchors.left: parent.left
                anchors.leftMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                name: "coffee"
                size: 18
                color: SysInfo.idleInhibited ? Theme.accentText : Theme.textMid
            }

            Column {
                id: awakeCopy
                anchors.left: awakeMark.right
                anchors.leftMargin: 12
                anchors.right: awakeToggle.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1

                Text {
                    width: parent.width
                    text: I18n.tr("Stay awake")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                    font.weight: Theme.weightMedium
                    color: Theme.textHi
                    elide: Text.ElideRight
                }

                // What it means for the screen, in plain words.
                Text {
                    width: parent.width
                    text: SysInfo.idleInhibitError !== "" ? SysInfo.idleInhibitError
                        : !SysInfo.idleInhibited ? I18n.tr("The screen can sleep when idle")
                        : SysInfo.idleInhibitMode === "always" ? I18n.tr("Keeping the screen on")
                        : SysInfo.idleInhibitMode === "unplugged"
                        ? I18n.tr("Keeping the screen on until unplugged")
                        : I18n.format("Keeping the screen on for %1 min",
                            [Math.max(1, Math.ceil(SysInfo.idleInhibitRemainingSecs / 60))])
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    color: SysInfo.idleInhibitError !== ""
                        ? Theme.redText : Theme.textMid
                    wrapMode: Text.Wrap
                }
            }

            Toggle {
                id: awakeToggle
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                metrics: Theme.switchCompact
                // As the Overview's tile: whether the inhibitor holds, the
                // request while it changes, and a press after a failed start
                // retries it rather than withdrawing the request.
                checked: SysInfo.idleInhibitPending ? SysInfo.idleInhibited : SysInfo.idleInhibitEffective
                accessibleName: I18n.tr("Stay awake")
                onToggled: value => value === SysInfo.idleInhibited
                    ? SysInfo.syncIdleInhibit() : SysInfo.toggleIdleInhibited()
            }
        }
    }

    DrawerFooter {
        info: {
            const parts = [];
            if (root.displayDevice && root.displayDevice.energyCapacity > 0)
                parts.push(BatteryView.formatWh(root.displayDevice.energyCapacity));
            if (root.cycleCountText !== BatteryView.MISSING)
                parts.push(I18n.format("%1 cycles", [root.cycleCountText]));
            return parts.join(" · ");
        }
        actionText: I18n.tr("Power settings")
        onActionClicked: Settings.showSetting("power", "idleLockMins",
            Popouts.hostScreenName)
    }
}
