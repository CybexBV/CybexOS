pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/WeatherHelpers.js" as Forecast

Item {
    id: root

    required property var hours
    required property string heading
    required property int current
    required property string emptyText
    property bool temperature: false
    readonly property color ink: temperature ? Theme.wxSun : Theme.wxRain
    signal preview(int index)
    signal choose(int index)

    function probability(hour) {
        return hour.rain === null ? "—" : hour.rain + "%";
    }

    function hourLabel(hour) {
        if (hour.now)
            return I18n.tr("Now");
        return Qt.formatTime(new Date(2000, 0, 1, hour.hour, 0),
            Settings.clock24 ? "HH" : "h AP");
    }

    implicitHeight: Theme.px(225)

    Text {
        anchors.left: parent.left
        anchors.right: modes.left
        anchors.rightMargin: Theme.iconTextSpacing
        y: Math.round((modes.height - height) / 2)
        text: root.heading
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.title
        font.weight: Theme.weightBold
        color: Theme.textHi
        elide: Text.ElideRight
        Accessible.role: Accessible.Heading
    }

    Rectangle {
        id: modes
        anchors.right: parent.right
        height: Theme.px(30)
        width: options.width + Theme.px(4)
        radius: Theme.px(10)
        color: Theme.chip
        visible: root.hours.length > 0

        Row {
            id: options
            anchors.centerIn: parent
            Repeater {
                model: 2
                delegate: WeatherButton {
                    id: choice
                    required property int index
                    readonly property bool temp: index === 1
                    objectName: temp ? "weatherTemp" : "weatherRain"
                    width: caption.implicitWidth + Theme.px(16)
                    height: modes.height - Theme.px(4)
                    label: temp ? I18n.tr("Temperature") : I18n.tr("Chance of rain")
                    tint: root.ink
                    selected: root.temperature === temp
                    onClicked: root.temperature = temp

                    Row {
                        id: caption
                        anchors.centerIn: parent
                        spacing: Theme.px(4)
                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            name: choice.temp ? "temperature" : "droplet"
                            size: Theme.iconSmall
                            color: modeText.color
                        }
                        Text {
                            id: modeText
                            text: choice.temp ? I18n.tr("Temp") : I18n.tr("Rain")
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            font.weight: Theme.weightSemibold
                            color: choice.selected ? root.ink : Theme.textLow
                        }
                    }
                }
            }
        }
    }

    Text {
        anchors.centerIn: parent
        width: parent.width
        visible: root.hours.length === 0
        text: root.emptyText
        color: Theme.textFaint
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        wrapMode: Text.Wrap
        horizontalAlignment: Text.AlignHCenter
    }

    Item {
        id: plot
        anchors.top: modes.bottom
        anchors.topMargin: Theme.px(10)
        anchors.bottom: parent.bottom
        width: parent.width
        readonly property real step: width / Math.max(1, root.hours.length)

        Repeater {
            id: cells
            model: root.hours
            delegate: WeatherButton {
                id: cell
                required property var modelData
                required property int index
                readonly property string time: root.hourLabel(modelData)
                readonly property string temp: Forecast.degrees(modelData.temp)
                readonly property string chance: root.probability(modelData)
                objectName: "weatherHour" + index
                width: plot.step
                x: index * width
                height: plot.height
                corner: Theme.px(11)
                selected: index === root.current
                tint: root.ink
                label: time + ", " + Weather.describe(modelData.code) + ", " + temp
                    + (modelData.rain === null ? "" : ", " + I18n.format("%1 chance of rain", [chance]))
                onHoveredChanged: {
                    if (hovered)
                        root.preview(index);
                    else if (root.current === index)
                        root.preview(-1);
                }
                onClicked: root.choose(index)
                Keys.onLeftPressed: moveTo(index - 1)
                Keys.onRightPressed: moveTo(index + 1)
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Home || event.key === Qt.Key_End) {
                        moveTo(event.key === Qt.Key_Home ? 0 : cells.count - 1);
                        event.accepted = true;
                    }
                }
                function moveTo(i) {
                    const next = cells.itemAt(i);
                    if (next) {
                        next.forceActiveFocus(Qt.TabFocusReason);
                        root.choose(i);
                    }
                }
                Rectangle {
                    visible: cell.selected
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Theme.px(16)
                    height: Theme.px(2)
                    radius: height
                    color: root.ink
                }

                Column {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Theme.px(8)
                    spacing: Theme.px(6)
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: cell.time
                        font.family: cell.modelData.now ? Theme.fontMenu : Theme.fontNumeric
                        font.pixelSize: Theme.typography.metadata
                        font.weight: cell.selected ? Theme.weightBold : Theme.weightMedium
                        color: cell.selected ? Theme.textHi : Theme.textFaint
                    }
                    Sym {
                        anchors.horizontalCenter: parent.horizontalCenter
                        name: Weather.symbol(cell.modelData.code, cell.modelData.isDay)
                        color: Weather.glyphColor(cell.modelData.code, cell.modelData.isDay)
                        size: Theme.iconLarge
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.temperature ? cell.chance : cell.temp
                        font.family: Theme.fontNumeric
                        font.pixelSize: root.temperature ? Theme.typography.metadata : Theme.typography.primary
                        font.weight: Theme.weightSemibold
                        color: Theme.textHi
                    }
                }

                Text {
                    objectName: "weatherPlotValue" + cell.index
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: Theme.px(7)
                    text: root.temperature ? cell.temp : cell.chance
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                    color: root.ink
                }
            }
        }

        // Draw only on a change of readings, selection, palette or size.
        // Missing probabilities split the line instead of drawing a dry hour.
        Canvas {
            id: chart
            y: Theme.px(87)
            width: parent.width
            height: Math.max(1, parent.height - y - Theme.px(31))
            readonly property var points: Forecast.chartPoints(root.hours, root.temperature)
            readonly property int selected: root.current
            readonly property color ink: root.ink
            readonly property color grid: Theme.hairlineSoft
            readonly property color dot: Theme.textHi
            onPointsChanged: requestPaint()
            onSelectedChanged: requestPaint()
            onInkChanged: requestPaint()
            onGridChanged: requestPaint()
            onDotChanged: requestPaint()
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onPaint: {
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                const step = plot.step;
                const margin = Theme.px(8);
                const h = Math.max(1, height - 2 * margin);
                if (!points.length)
                    return;
                ctx.lineWidth = 1;
                ctx.strokeStyle = grid;
                ctx.beginPath();
                for (let i = 1; i < 4; ++i) {
                    const y = Math.round(margin + h * i / 4) + 0.5;
                    for (let x = step / 2; x < width - step / 2; x += 6) {
                        ctx.moveTo(x, y);
                        ctx.lineTo(x + 2, y);
                    }
                }
                ctx.stroke();

                const fill = ctx.createLinearGradient(0, 0, 0, height);
                fill.addColorStop(0, Qt.alpha(ink, 0.36));
                fill.addColorStop(1, Qt.alpha(ink, 0.02));
                ctx.strokeStyle = ink;
                ctx.lineWidth = Theme.px(2);
                for (let i = 0; i < points.length; ++i) {
                    const p = points[i];
                    if (p === null)
                        continue;
                    const x = step * (i + 0.5);
                    const y = margin + p.y * h;
                    const prev = points[i - 1];
                    if (!prev) {
                        ctx.beginPath();
                        ctx.moveTo(x, y);
                    } else {
                        ctx.bezierCurveTo(x - step * 2 / 3, margin + (prev.y + prev.slope / 3) * h,
                            x - step / 3, y - p.slope * h / 3, x, y);
                    }
                    if (!points[i + 1]) {
                        ctx.stroke();
                        ctx.lineTo(x, height);
                        ctx.lineTo((p.start + 0.5) * step, height);
                        ctx.closePath();
                        ctx.fillStyle = fill;
                        ctx.fill();
                    }
                }
                const circle = (x, y, radius, color) => {
                    ctx.beginPath();
                    ctx.arc(x, y, Theme.px(radius), 0, 2 * Math.PI);
                    ctx.fillStyle = color;
                    ctx.fill();
                };
                points.forEach((point, index) => {
                    if (!point)
                        return;
                    const x = step * (index + 0.5);
                    const y = margin + h * point.y;
                    if (index === selected) {
                        circle(x, y, 8, Qt.alpha(ink, 0.25));
                        circle(x, y, 5, ink);
                        circle(x, y, 2, dot);
                    } else {
                        circle(x, y, 3, ink);
                    }
                });
            }
        }
    }
}
