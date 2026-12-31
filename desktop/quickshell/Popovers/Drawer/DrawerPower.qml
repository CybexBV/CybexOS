pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import Quickshell.Io
import ".."
import "../../Common"
import "../../Common/BatteryHistoryModel.js" as HistoryModel
import "../../Common/BatteryViewHelpers.js" as BatteryView
import "ControlHelpers.js" as ControlHelpers

// The battery page, on the Control Center and in the menubar icon's own panel:
// what is left and for how long, how the last day went, the power profile, and
// whether charging stops early to keep the battery healthy. Without a battery
// to read it says why in the shared empty-state pattern (DrawerEmptyState) —
// this computer has none, or the power service is not running — and keeps the
// power profile, which works either way.
Column {
    id: root

    // UPower answers for the display device once it is running.
    readonly property bool serviceReady: displayDevice !== null && displayDevice.ready === true
    // "" while there is a battery to show; otherwise why there is not.
    readonly property string emptyKind: !serviceReady ? "service"
        : !Battery.isLaptop ? "battery" : ""

    readonly property var displayDevice: Battery.device
    readonly property int level: Math.round(Battery.percent)
    readonly property bool low: !Battery.pluggedIn && level <= Settings.modOpts.batt.warnAt
    readonly property var line: ControlHelpers.batteryLine({ charging: Battery.charging, pluggedIn: Battery.pluggedIn,
        seconds: !displayDevice ? 0 : Battery.charging ? displayDevice.timeToFull : displayDevice.timeToEmpty })
    readonly property string headline: line.kind === "left"
        ? I18n.format("%1 left", [BatteryView.formatDuration(line.seconds)])
        : line.kind === "full" ? I18n.format("Full in %1", [BatteryView.formatDuration(line.seconds)])
        : Battery.statusText
    // What it uses, or takes in, right now.
    readonly property string rateText: {
        const watts = displayDevice ? Math.abs(Number(displayDevice.changeRate) || 0) : 0;
        if (watts < 0.2)
            return "";
        return Battery.pluggedIn ? I18n.format("Charging with %1", [BatteryView.formatW(watts)])
            : I18n.format("Using %1", [BatteryView.formatW(watts)]);
    }

    property string cycleCountText: BatteryView.MISSING

    width: parent ? parent.width : 0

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

    IslandPanes {
        id: panes
        split: Island.active && root.width >= Theme.px(620) && root.emptyKind === ""
        fraction: 0.47
        spacing: 0
        trailing: PanelCaption {
            visible: panes.split
            text: I18n.tr("Battery level")
        }
    }

    Column {
        parent: panes.firstColumn
        width: parent.width
        // ---- what is left -----------------------------------------------------------
        Item {
            visible: root.emptyKind === ""
            width: parent.width
            height: number.implicitHeight - Theme.px(8)

            Text {
                id: number
                objectName: "batteryLevel"
                x: -Theme.px(3)
                y: -Theme.px(6)
                text: String(root.level) + (panes.split ? "%" : "")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.type(panes.split ? 56 : 68)
                font.weight: Theme.weightBold
                font.letterSpacing: -3.4
                font.features: Theme.tabularNumberFeatures
                lineHeight: 0.92
                color: root.low ? Theme.amber : Theme.textHi
                Accessible.name: I18n.format("%1 percent", [root.level])
            }

            Column {
                anchors.left: number.right
                anchors.leftMargin: Theme.px(18)
                anchors.right: parent.right
                anchors.verticalCenter: number.verticalCenter
                anchors.verticalCenterOffset: Theme.px(3)

                Text {
                    width: parent.width
                    text: root.headline
                    wrapMode: Text.Wrap
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.type(16)
                    font.weight: Theme.weightMedium
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textHi
                }

                Text {
                    width: parent.width
                    visible: text !== ""
                    text: root.rateText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textMid
                }
            }
        }

        Item {
            id: compactHistory
            visible: !panes.split
            width: parent.width
            height: visible ? history.height : 0
        }

        // ---- power profile ---------------------------------------------------
        Item { width: 1; height: Theme.px(16) }

        PanelSegments {
            accessibleName: I18n.tr("Power mode")
            current: PowerProfileState.profile
            enabled: PowerProfileState.ready
            model: [
                { value: PowerProfileState.powerSaverValue, label: I18n.tr("Saver") },
                { value: PowerProfileState.balancedValue, label: I18n.tr("Balanced") }
            ].concat(PowerProfileState.hasPerformanceProfile
                ? [{ value: PowerProfileState.performanceValue, label: I18n.tr("Performance") }] : [])
            onChosen: value => PowerProfileState.setProfile(value)
        }

        // ---- battery health --------------------------------------------------
        Item {
            visible: Battery.isLaptop && (BatteryHealth.supported || !BatteryHealth.known)
            width: parent.width
            height: health.implicitHeight + Theme.px(18)

            Column {
                id: health
                anchors.left: parent.left
                anchors.right: healthToggle.left
                anchors.rightMargin: Theme.controlSpacing
                anchors.bottom: parent.bottom

                Text {
                    width: parent.width
                    text: I18n.tr("Protect the battery")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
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
                        return parts.join(", ");
                    }
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    color: BatteryHealth.error !== ""
                        ? Theme.redText : Theme.textMid
                    elide: Text.ElideRight
                }
            }

            Toggle {
                id: healthToggle
                anchors.right: parent.right
                anchors.rightMargin: (trackWidth - width) / 2
                anchors.verticalCenter: health.verticalCenter
                metrics: Theme.switchCompact
                checked: BatteryHealth.enabled
                enabled: BatteryHealth.known && BatteryHealth.supported
                    && !BatteryHealth.busy
                accessibleName: I18n.tr("Protect the battery")
                onToggled: value => BatteryHealth.setEnabled(value)
            }
        }
    }

    // ---- history ---------------------------------------------------------
    // The last 24 hours, oldest on the left (BatteryHistory): the charge at
    // each hour's end as one line over a faint fill, ending in a red point
    // that is now. It is fainter where the laptop was asleep or off and the
    // level is estimated between the readings either side. Pointing at an hour
    // gives its charge and what it did, over the line.
    Column {
        parent: panes.split ? panes.secondColumn : compactHistory
        id: history

        readonly property var chart: BatteryHistory.chart
        readonly property int hoveredIndex: chartMouse.containsMouse
            ? Math.max(0, Math.min(chart.columns.length - 1,
                Math.floor(chartMouse.mouseX / Math.max(1, chartArea.slot)))) : -1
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
        topPadding: Theme.px(14)

        Claim {
            active: root.visible && root.emptyKind === ""
            onClaimed: BatteryHistory.acquire()
            onReleased: BatteryHistory.release()
        }

        Text {
            objectName: "batteryReading"
            width: parent.width
            elide: Text.ElideRight
            text: history.hovered !== null ? history.hourText(history.hovered)
                : I18n.format("Last 24 hours, screen on %1", [history.screenText])
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.features: Theme.tabularNumberFeatures
            color: Theme.textMid
        }

        Item { width: 1; height: Theme.px(10) }

        Item {
            id: chartArea

            readonly property var columns: history.chart.columns
            readonly property real slot: width / Math.max(1, columns.length)
            readonly property int levelHeight: Theme.px(panes.split ? 108 : 72)

            width: parent.width
            height: levelHeight + axis.height
            Accessible.role: Accessible.Chart
            Accessible.name: I18n.tr("Battery history")
            Accessible.description: I18n.format("Last 24 hours: screen on %1, %2% of the battery used",
                [history.screenText, String(Math.round(history.chart.used))])

            Rectangle {
                visible: history.hoveredIndex >= 0
                x: Math.round((history.hoveredIndex + 0.5) * chartArea.slot)
                width: 1
                height: chartArea.levelHeight
                color: Theme.textMid
            }

            // One line through the hours; a gap where there is no reading. A
            // shape rather than a canvas: a canvas paints a moment after the
            // panel is there, and longer when the computer is busy.
            readonly property var line: ControlHelpers.chargeLine(columns, width, levelHeight)

            Shape {
                width: parent.width
                height: chartArea.levelHeight
                preferredRendererType: Shape.CurveRenderer

                ShapePath {
                    strokeColor: "transparent"
                    fillColor: Qt.rgba(Theme.textHi.r, Theme.textHi.g, Theme.textHi.b, 0.14)
                    PathMultiline { paths: chartArea.line.areas.map(run => run.map(at => Qt.point(at[0], at[1]))) }
                }
                ShapePath {
                    strokeColor: Qt.rgba(Theme.textHi.r, Theme.textHi.g, Theme.textHi.b, 0.38)
                    strokeWidth: Theme.px(2.5)
                    fillColor: "transparent"
                    capStyle: ShapePath.FlatCap
                    joinStyle: ShapePath.RoundJoin
                    PathMultiline { paths: chartArea.line.guessed.map(run => run.map(at => Qt.point(at[0], at[1]))) }
                }
                ShapePath {
                    strokeColor: Theme.textHi
                    strokeWidth: Theme.px(2.5)
                    fillColor: "transparent"
                    capStyle: ShapePath.FlatCap
                    joinStyle: ShapePath.RoundJoin
                    PathMultiline { paths: chartArea.line.read.map(run => run.map(at => Qt.point(at[0], at[1]))) }
                }
            }

            // Now.
            Rectangle {
                readonly property var last: chartArea.columns.length > 0
                    ? chartArea.columns[chartArea.columns.length - 1] : null
                visible: last !== null && last.level >= 0
                width: Theme.px(7)
                height: width
                radius: width / 2
                x: parent.width - width / 2
                y: last ? 1 + (chartArea.levelHeight - 2) * (1 - last.level / 100) - height / 2 : 0
                color: Theme.red
            }

            Item {
                id: axis
                y: chartArea.levelHeight
                width: parent.width
                height: axisText.implicitHeight + Theme.px(8)

                Text {
                    id: axisText
                    visible: false
                    text: "0"
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                }

                Repeater {
                    model: 5

                    delegate: Text {
                        required property int index
                        readonly property var hour: chartArea.columns[
                            Math.min(chartArea.columns.length - 1, index * 6)]

                        y: Theme.px(8)
                        x: index === 4 ? axis.width - width : index === 0 ? 0
                            : Math.round(axis.width * index / 4 - width / 2)
                        text: index === 4 ? I18n.tr("Now") : hour ? history.clock(hour.start) : ""
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        font.features: Theme.tabularNumberFeatures
                        color: Theme.textDim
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
    }

    PanelRule {}

    PanelLink {
        objectName: "powerSettings"
        text: I18n.tr("Power settings")
        onClicked: Settings.showPanel("power", Popouts.hostScreenName)
    }
}
