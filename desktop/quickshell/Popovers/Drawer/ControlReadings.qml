pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/SysInfoHelpers.js" as SysInfoHelpers
import "ControlHelpers.js" as ControlHelpers

// How the computer is doing, as four numbers. A press opens the busiest apps
// behind them. A number that needs a look turns amber, one that needs doing
// something about it red. Storage is decimal and memory binary
// (docs/shell-states.md).
Item {
    id: root

    property bool open: false
    property bool vertical: false
    readonly property var shown: [
        { label: I18n.tr("Processor"), value: SysInfo.cpuUsageKnown ? Math.round(SysInfo.cpuUsage) + "%" : "–", severity: 0 },
        { label: I18n.tr("Memory"), value: SysInfo.memKnown ? SysInfoHelpers.formatIecBytes(SysInfo.memUsedBytes) : "–",
            severity: SysInfo.memKnown ? ControlHelpers.severity(SysInfo.memUsage, 85, 95) : 0 },
        { label: I18n.tr("Disk free"), value: SysInfo.rootFsKnown
            ? SysInfoHelpers.formatStorageBytes(SysInfo.rootFsAvailableBytes) : "–",
            severity: SysInfo.rootFsKnown ? ControlHelpers.severity(SysInfo.rootFsUsage, 80, 90) : 0 },
        { label: I18n.tr("Heat"), value: SysInfo.cpuTempKnown ? SysInfo.cpuTemp + "°" : "",
            severity: SysInfo.cpuTempKnown ? ControlHelpers.severity(SysInfo.cpuTemp, 90, 97) : 0 }
    ]
    signal pressed()
    readonly property bool charts: vertical || (Island.active && width >= Theme.px(620))
    // Only keep readings observed while visible. There is no background sampler.
    property var samples: [[], [], [], []]
    Timer {
        interval: 1500
        running: root.visible && root.charts
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            const values = [SysInfo.cpuUsageKnown ? SysInfo.cpuUsage : null,
                SysInfo.memKnown ? SysInfo.memUsage : null,
                SysInfo.rootFsKnown ? 100 - SysInfo.rootFsUsage : null,
                SysInfo.cpuTempKnown ? SysInfo.cpuTemp : null];
            root.samples = values.map((value, i) => value === null ? [] : root.samples[i].slice(-19).concat(value));
        }
    }

    width: parent ? parent.width : 0
    height: row.implicitHeight + Theme.px(charts ? 20 : 14)
    activeFocusOnTab: visible && !vertical
    Accessible.role: vertical ? Accessible.StaticText : Accessible.Button
    Accessible.name: vertical ? I18n.tr("System readings") : open ? I18n.tr("Hide the busiest apps") : I18n.tr("Show the busiest apps")
    Accessible.description: shown.filter(item => item.value !== "").map(item => item.label + " " + item.value).join(", ")
    Accessible.onPressAction: root.pressed()

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.pressed();
            event.accepted = true;
        }
    }

    Grid {
        id: row
        columns: root.vertical ? 1 : 4
        spacing: root.vertical ? Theme.px(16) : 0
        y: Theme.px(12)
        width: parent.width

        Repeater {
            model: 4

            delegate: Item {
                id: cell
                required property int index
                readonly property var reading: root.shown[index]
                readonly property color ink: reading.severity === 2 ? Theme.redText
                    : reading.severity === 1 ? Theme.amber : Theme.textHi
                width: row.width / row.columns
                opacity: reading.value === "" ? 0 : 1

                height: number.height + label.height + Theme.px(3)
                readonly property real inset: root.charts && !root.vertical && index > 0 ? Theme.px(14) : 0
                Rectangle {
                    visible: root.charts && !root.vertical && cell.index > 0
                    width: 1
                    height: parent.height
                    color: Theme.hairlineSoft
                }
                Canvas {
                    readonly property var dataPoints: root.samples[cell.index]
                    readonly property color ink: [Island.ink, Theme.dark ? "#ccb3ff" : "#6a4fb5", Theme.ok, Theme.amber][cell.index]
                    visible: root.charts && width > Theme.px(28)
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.max(label.contentWidth, number.contentWidth) + cell.inset + Theme.px(12)
                    width: Math.max(0, parent.width - x - Theme.px(14))
                    height: Theme.px(28)
                    onDataPointsChanged: requestPaint()
                    onInkChanged: requestPaint()
                    onWidthChanged: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d");
                        ctx.reset();
                        const n = dataPoints.length;
                        if (!n)
                            return;
                        ctx.fillStyle = ink;
                        if (cell.index === 2 || n < 2) {
                            for (let i = 0; i < 15; ++i) {
                                ctx.globalAlpha = i < Math.round(15 * dataPoints[n - 1] / 100) ? 1 : 0.18;
                                ctx.fillRect(width * i / 15, height * 0.25, width / 24, height / 2);
                            }
                            return;
                        }
                        const min = Math.max(0, Math.min(...dataPoints) - 3);
                        const span = Math.max(12, Math.max(...dataPoints) - min + 3);
                        ctx.strokeStyle = ink;
                        ctx.lineWidth = Theme.px(1.5);
                        ctx.beginPath();
                        for (let j = 0; j < n; ++j) {
                            const y = height * (1 - (dataPoints[j] - min) / span);
                            if (j === 0)
                                ctx.moveTo(0, y);
                            else
                                ctx.lineTo(j * width / (n - 1), y);
                        }
                        ctx.stroke();
                        ctx.lineTo(width, height);
                        ctx.lineTo(0, height);
                        ctx.globalAlpha = 0.14;
                        ctx.fill();
                    }
                }
                Text {
                    id: number
                    x: cell.inset
                    y: root.charts ? label.height + Theme.px(3) : 0
                    width: parent.width - x
                    text: cell.reading.value
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.type(17)
                    font.weight: Theme.weightBold
                    font.letterSpacing: -0.2
                    font.features: Theme.tabularNumberFeatures
                    color: cell.ink
                    Accessible.ignored: true
                }

                Text {
                    id: label
                    x: cell.inset
                    y: root.charts ? 0 : number.height
                    width: parent.width - x
                    text: cell.reading.label
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.type(12.5)
                    color: mouse.containsMouse ? Theme.textHi : Theme.textMid
                    Accessible.ignored: true
                }
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -Theme.px(4)
        radius: Theme.px(10)
        color: "transparent"
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: Theme.focusRing
    }

    MouseArea {
        id: mouse
        enabled: !root.vertical
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.pressed();
        }
    }
}
