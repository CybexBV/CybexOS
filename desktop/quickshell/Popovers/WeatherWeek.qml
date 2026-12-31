pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/WeatherHelpers.js" as Forecast

Column {
    id: root

    required property var week
    required property string today
    required property string selected
    readonly property var range: Forecast.weekRange(week, Weather.temp)
    signal choose(string date)

    function rangeColor(value) {
        const part = Forecast.rangeFraction(range, value);
        const mid = Qt.tint(Theme.wxRain, Qt.alpha(Theme.ok, 0.6));
        return part < 0.5 ? Qt.tint(Theme.wxRain, Qt.alpha(mid, part * 2))
            : Qt.tint(mid, Qt.alpha(Theme.wxSun, part * 2 - 1));
    }

    Item {
        width: parent.width
        height: Theme.px(30)
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("7-day forecast")
            color: Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.title
            font.weight: Theme.weightBold
            Accessible.role: Accessible.Heading
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            text: I18n.tr("Low / High")
            color: Theme.textFaint
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
        }
    }

    TextMetrics {
        id: todayInk
        font.family: Theme.fontMenu
        font.weight: Theme.weightBold
        font.pixelSize: Theme.typography.primary
        text: I18n.tr("Today")
    }
    TextMetrics {
        id: numberInk
        font.family: Theme.fontNumeric
        font.pixelSize: Theme.typography.secondary
        text: Forecast.degrees(-10)
    }

    Repeater {
        model: root.week
        delegate: WeatherButton {
            id: row
            required property var modelData
            required property int index
            readonly property bool today: modelData.date === root.today
            readonly property string rain: modelData.rain >= Forecast.DAY_RAIN_SHOWN_AT
                ? modelData.rain + "%" : ""
            objectName: "weatherDay" + index
            width: root.width
            height: Theme.px(28)
            selected: !today && modelData.date === root.selected
            enabled: today || !!Weather.byDate[modelData.date]
            label: I18n.formatDate(new Date(modelData.date + "T12:00:00"), "dddd") + ", "
                + Weather.describe(modelData.code) + ", "
                + I18n.format("low %1, high %2", [Forecast.degrees(modelData.lo), Forecast.degrees(modelData.hi)])
                + (rain ? ", " + I18n.format("%1 chance of rain", [rain]) : "")
            onClicked: root.choose(today ? "" : modelData.date)

            Rectangle {
                visible: row.index > 0
                width: parent.width
                height: 1
                color: Theme.hairlineSoft
            }
            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.px(4)

                Text {
                    id: nameText
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(Theme.px(54), Math.ceil(todayInk.advanceWidth) + 3)
                    text: row.today ? I18n.tr("Today") : row.modelData.day
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: row.selected || row.today ? Theme.weightBold : Theme.weightMedium
                    color: row.selected || row.today ? Theme.textHi : Theme.textLow
                    elide: Text.ElideRight
                }
                Sym {
                    id: mark
                    anchors.verticalCenter: parent.verticalCenter
                    name: Weather.symbol(row.modelData.code, true)
                    size: Theme.type(20)
                    color: Weather.glyphColor(row.modelData.code, true)
                }
                Text {
                    id: chance
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.type(34)
                    text: row.rain
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightSemibold
                    color: Theme.wxRain
                }
                Text {
                    id: low
                    objectName: "weatherLow" + row.index
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.ceil(numberInk.advanceWidth)
                    horizontalAlignment: Text.AlignRight
                    text: Forecast.degrees(row.modelData.lo)
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textFaint
                }

                // Clip one continuous temperature scale to the day's range.
                // The same temperature has the same position and hue every day.
                Item {
                    id: track
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(1, row.width - nameText.width - mark.width - chance.width
                        - 2 * low.width - 5 * parent.spacing)
                    height: Theme.px(5)
                    readonly property real start: Forecast.rangeFraction(root.range, row.modelData.lo) * width
                    readonly property real end: Forecast.rangeFraction(root.range, row.modelData.hi) * width
                    Rectangle {
                        anchors.fill: parent
                        radius: height / 2
                        color: Theme.chip
                    }
                    Rectangle {
                        x: Math.min(track.start, track.width - width)
                        width: Math.max(track.height, track.end - track.start)
                        height: track.height
                        radius: height / 2
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0; color: root.rangeColor(row.modelData.lo) }
                            GradientStop { position: 0.5; color: root.rangeColor((row.modelData.lo + row.modelData.hi) / 2) }
                            GradientStop { position: 1; color: root.rangeColor(row.modelData.hi) }
                        }
                    }
                    Rectangle {
                        visible: row.today && Weather.ready
                        width: Theme.px(12)
                        height: width
                        radius: width / 2
                        x: Forecast.rangeFraction(root.range, Weather.temp) * track.width - width / 2
                        anchors.verticalCenter: parent.verticalCenter
                        color: Theme.textHi
                        border.width: Theme.px(2)
                        border.color: Theme.popoutBg
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: low.width
                    text: Forecast.degrees(row.modelData.hi)
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                    color: Theme.textHi
                }
            }
        }
    }
}
