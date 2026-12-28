pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Io
import "../../Common"
import "../../Common/BatteryHistoryModel.js" as HistoryModel
import "../../Common/BatteryViewHelpers.js" as BatteryView
import ".."

// The tray under the battery: the power profile, how the last day went, and
// whether charging stops early to keep the battery healthy. Without a battery
// to read it says why in the Control Center's one empty-state pattern
// (DrawerEmptyState) — this computer has none, or the power service is not
// running — and keeps the power profile, which works either way.
Column {
    id: root

    // UPower answers for the display device once it is running.
    readonly property bool serviceReady: displayDevice !== null && displayDevice.ready === true
    // "" while there is a battery to show; otherwise why there is not.
    readonly property string emptyKind: !serviceReady ? "service"
        : !Battery.isLaptop ? "battery" : ""

    readonly property var displayDevice: Battery.device
    // What it uses, or takes in, right now.
    readonly property string rateText: {
        const watts = displayDevice ? Math.abs(Number(displayDevice.changeRate) || 0) : 0;
        if (watts < 0.2)
            return Battery.statusText;
        return Battery.pluggedIn ? I18n.format("Charging with %1", [BatteryView.formatW(watts)])
            : I18n.format("Uses %1 now", [BatteryView.formatW(watts)]);
    }

    property string cycleCountText: BatteryView.MISSING

    width: parent ? parent.width : 0
    spacing: Theme.scaled(4)
    topPadding: Theme.scaled(4)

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

    // ---- power profile ---------------------------------------------------
    SegmentedChoice {
        x: Theme.scaled(4)
        width: parent.width - 2 * x
        accessibleName: I18n.tr("Power mode")
        current: PowerProfileState.profile
        enabled: PowerProfileState.ready
        opacity: enabled ? 1 : 0.5
        model: [
            { value: PowerProfileState.powerSaverValue, label: I18n.tr("Saver") },
            { value: PowerProfileState.balancedValue, label: I18n.tr("Balanced") }
        ].concat(PowerProfileState.hasPerformanceProfile
            ? [{ value: PowerProfileState.performanceValue, label: I18n.tr("Performance") }] : [])
        onChosen: value => PowerProfileState.setProfile(value)
    }

    // ---- history ---------------------------------------------------------
    // The last 24 hours, oldest on the left (BatteryHistory): the charge at
    // each hour's end as one line over a faint fill, against 100%, 50% and
    // 0%. It is fainter where the laptop was asleep or off and the level is
    // estimated between the readings either side. Pointing at an hour gives
    // its charge and what it did, in the rate's place.
    Column {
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
        spacing: Theme.scaled(4)
        topPadding: Theme.scaled(3)

        Claim {
            active: root.visible && root.emptyKind === ""
            onClaimed: BatteryHistory.acquire()
            onReleased: BatteryHistory.release()
        }

        Item {
            x: Theme.scaled(8)
            width: parent.width - 2 * x
            height: caption.implicitHeight + Theme.scaled(4)

            Text {
                id: caption
                anchors.left: parent.left
                text: I18n.tr("Last 24 hours")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }

            Text {
                objectName: "batteryReading"
                anchors.right: parent.right
                anchors.left: caption.right
                anchors.leftMargin: Theme.controlSpacing
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideRight
                text: history.hovered !== null ? history.hourText(history.hovered)
                    : [root.rateText, I18n.format("screen on %1", [history.screenText])].join(" · ")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.features: Theme.tabularNumberFeatures
                color: Theme.textMid
            }
        }

        Item {
            id: chartArea

            readonly property var columns: history.chart.columns
            readonly property real slot: width / Math.max(1, columns.length)
            readonly property int levelHeight: Theme.scaled(76)

            x: Theme.scaled(8)
            width: parent.width - x - Theme.scaled(40)
            height: levelHeight + axis.height
            Accessible.role: Accessible.Chart
            Accessible.name: I18n.tr("Battery history")
            Accessible.description: I18n.format("Last 24 hours: screen on %1, %2% of the battery used",
                [history.screenText, String(Math.round(history.chart.used))])

            onColumnsChanged: curve.requestPaint()

            Repeater {
                model: [100, 50, 0]

                delegate: Item {
                    id: line

                    required property int modelData

                    y: Math.round((chartArea.levelHeight - 1) * (1 - modelData / 100))
                    width: chartArea.width
                    height: 1

                    Rectangle {
                        anchors.fill: parent
                        color: Theme.hairlineSoft
                    }

                    Text {
                        anchors.left: parent.right
                        anchors.leftMargin: Theme.scaled(7)
                        anchors.verticalCenter: parent.verticalCenter
                        text: line.modelData + "%"
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        font.features: Theme.tabularNumberFeatures
                        color: Theme.textDim
                    }
                }
            }

            Rectangle {
                visible: history.hoveredIndex >= 0
                x: Math.round((history.hoveredIndex + 0.5) * chartArea.slot)
                width: 1
                height: chartArea.levelHeight
                color: Theme.textMid
            }

            // One line through the hours; a gap where there is no reading.
            Canvas {
                id: curve

                readonly property color ink: Theme.ok
                onInkChanged: requestPaint()
                onWidthChanged: requestPaint()

                width: parent.width
                height: chartArea.levelHeight
                renderStrategy: Canvas.Cooperative

                function at(index) {
                    const hour = chartArea.columns[index];
                    return hour && hour.level >= 0 ? {
                        x: (index + 0.5) * chartArea.slot,
                        y: 1 + (height - 2) * (1 - hour.level / 100),
                        measured: hour.measured
                    } : null;
                }

                onPaint: {
                    const context = getContext("2d");
                    context.clearRect(0, 0, width, height);
                    context.lineWidth = 2;
                    context.lineJoin = "round";
                    context.lineCap = "round";
                    const last = chartArea.columns.length - 1;
                    for (let index = 0; index <= last; index++) {
                        const from = at(index), to = at(index + 1);
                        if (from === null)
                            continue;
                        const ends = to || { x: from.x + (index === last ? chartArea.slot / 2 : 0), y: from.y,
                            measured: from.measured };
                        const starts = index === 0 ? 0 : from.x;
                        const faint = from.measured && ends.measured ? 1 : 0.38;
                        context.fillStyle = Qt.rgba(ink.r, ink.g, ink.b, 0.16);
                        context.beginPath();
                        context.moveTo(starts, height);
                        context.lineTo(starts, from.y);
                        context.lineTo(from.x, from.y);
                        context.lineTo(ends.x, ends.y);
                        context.lineTo(ends.x, height);
                        context.fill();
                        context.strokeStyle = Qt.rgba(ink.r, ink.g, ink.b, faint);
                        context.beginPath();
                        context.moveTo(starts, from.y);
                        context.lineTo(from.x, from.y);
                        context.lineTo(ends.x, ends.y);
                        context.stroke();
                    }
                }
            }

            Item {
                id: axis
                y: chartArea.levelHeight
                width: parent.width
                height: axisText.implicitHeight + Theme.scaled(5)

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

                        y: Theme.scaled(4)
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

    // ---- battery health --------------------------------------------------
    TrayFoot {
        visible: Battery.isLaptop && (BatteryHealth.supported || !BatteryHealth.known)

        Column {
            anchors.left: parent.left
            anchors.right: healthToggle.left
            anchors.rightMargin: Theme.controlSpacing
            anchors.verticalCenter: parent.verticalCenter

            Text {
                width: parent.width
                text: I18n.tr("Preserve battery health")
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
                    return parts.join(" · ");
                }
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                color: BatteryHealth.error !== ""
                    ? Theme.redText : Theme.textDim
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

    TrayFoot {
        visible: root.emptyKind !== ""
        linkText: I18n.tr("Power settings")
        onLinkClicked: Settings.showSetting("power", "idleLockMins",
            Popouts.hostScreenName)
    }
}
