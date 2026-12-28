pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import "../../Common"
import "../../Common/WeatherHelpers.js" as WeatherHelpers
import ".."

// The forecast, under the day: the temperature hour by hour with the chance
// of rain, the week, and what it feels like outside. Times are the place's
// own (Weather.qml), never moved to this computer's time zone.
Column {
    id: root

    readonly property var today: Weather.days.length > 0 ? Weather.days[0] : null
    readonly property var week: Weather.days.slice(0, 7)
    readonly property var temps: Weather.hours.map(hour => hour.temp)
    readonly property real least: Math.min(...temps)
    readonly property real most: Math.max(...temps)
    property bool searching: false

    function placeClock(text) {
        const parts = WeatherHelpers.clockParts(text);
        return parts ? Qt.formatTime(new Date(2000, 0, 1, parts.hours, parts.minutes), Settings.timeFormat) : "—";
    }

    function compassName(direction) {
        switch (direction) {
        case "N": return I18n.tr("N");
        case "NE": return I18n.tr("NE");
        case "E": return I18n.tr("E");
        case "SE": return I18n.tr("SE");
        case "S": return I18n.tr("S");
        case "SW": return I18n.tr("SW");
        case "W": return I18n.tr("W");
        case "NW": return I18n.tr("NW");
        }
        return "";
    }

    function rain(chance, from) {
        return chance !== null && chance !== undefined && chance >= from ? chance + "%" : "";
    }

    // Searching for another place is one step inside the tray.
    function dismiss(): bool {
        if (!searching)
            return false;
        searching = false;
        return true;
    }

    onVisibleChanged: if (!visible) searching = false

    width: parent ? parent.width : 0
    topPadding: Theme.scaled(4)
    bottomPadding: Theme.scaled(4)
    spacing: Theme.scaled(10)

    // ---- hour by hour -------------------------------------------------------
    Item {
        id: chart
        objectName: "todayHours"
        visible: Weather.locationSet && Weather.hours.length > 1
        width: parent.width
        height: Theme.scaled(104)

        readonly property real column: width / Math.max(1, Weather.hours.length)
        readonly property real above: Theme.scaled(22)
        readonly property real swing: Theme.scaled(30)

        function yOf(temp) {
            return above + (root.most > root.least ? (root.most - temp) / (root.most - root.least) : 0.5) * swing;
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                strokeColor: Theme.accentText
                strokeWidth: 2
                fillColor: "transparent"
                joinStyle: ShapePath.RoundJoin
                capStyle: ShapePath.RoundCap

                PathPolyline {
                    path: root.temps.map((temp, index) => Qt.point((index + 0.5) * chart.column, chart.yOf(temp)))
                }
            }
        }

        Repeater {
            model: Weather.hours

            delegate: Item {
                id: hour

                required property var modelData
                required property int index
                readonly property string chance: root.rain(modelData.rain, WeatherHelpers.HOUR_RAIN_SHOWN_AT)
                readonly property string name: index === 0 ? I18n.tr("Now") : WeatherHelpers.hourLabel(modelData.hour, Settings.clock24)

                x: index * chart.column
                width: chart.column
                height: chart.height
                Accessible.role: Accessible.StaticText
                Accessible.name: [index === 0 ? name : root.placeClock(modelData.time), Weather.describe(modelData.code), modelData.temp + "°",
                    chance !== "" ? I18n.format("%1 chance of rain", [chance]) : ""].filter(Boolean).join(", ")

                Rectangle {
                    readonly property real size: Theme.scaled(hour.index === 0 ? 9 : 6)
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: chart.yOf(hour.modelData.temp) - height / 2
                    width: size
                    height: size
                    radius: size / 2
                    color: Theme.accentText
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.horizontalCenterOffset: Theme.scaled(2)
                    y: chart.yOf(hour.modelData.temp) - height - Theme.scaled(6)
                    text: hour.modelData.temp + "°"
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightSemibold
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textHi
                    Accessible.ignored: true
                }

                Rectangle {
                    id: bar
                    visible: hour.chance !== ""
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: label.top
                    anchors.bottomMargin: Theme.scaled(4)
                    width: Theme.scaled(16)
                    height: Math.max(Theme.scaled(3), Theme.scaled(16) * (hour.modelData.rain || 0) / 100)
                    radius: Theme.scaled(3)
                    color: Theme.wxRain
                    opacity: 0.75
                }

                Text {
                    visible: hour.chance !== ""
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: bar.top
                    anchors.bottomMargin: 1
                    text: hour.chance
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightSemibold
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.wxRain
                    Accessible.ignored: true
                }

                Text {
                    id: label
                    anchors.bottom: parent.bottom
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: hour.name
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textMid
                    Accessible.ignored: true
                }
            }
        }
    }

    // ---- the week ------------------------------------------------------------
    Row {
        id: days
        visible: Weather.locationSet && root.week.length > 0
        width: parent.width
        spacing: Theme.scaled(5)

        Repeater {
            model: root.week

            delegate: Rectangle {
                id: day

                required property var modelData
                required property int index
                readonly property string chance: root.rain(modelData.rain, WeatherHelpers.DAY_RAIN_SHOWN_AT)
                readonly property var date: new Date(modelData.date + "T12:00:00")

                width: (days.width - days.spacing * (root.week.length - 1)) / root.week.length
                height: dayColumn.implicitHeight + Theme.scaled(14)
                radius: Theme.controlRowRadius
                color: Theme.controlTile
                Accessible.role: Accessible.StaticText
                Accessible.name: [I18n.formatDate(date, "dddd"), Weather.describe(modelData.code),
                    I18n.format("low %1°, high %2°", [modelData.lo, modelData.hi]),
                    chance !== "" ? I18n.format("%1 chance of rain", [chance]) : ""].filter(Boolean).join(", ")

                component Line: Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textHi
                    Accessible.ignored: true
                }

                Column {
                    id: dayColumn
                    y: Theme.scaled(7)
                    width: parent.width
                    spacing: 1

                    Line { text: day.index === 0 ? I18n.tr("Today") : I18n.formatDate(day.date, "ddd") }
                    Item {
                        width: parent.width
                        height: glyph.height + Theme.scaled(5)

                        Sym {
                            id: glyph
                            anchors.centerIn: parent
                            name: Weather.symbol(day.modelData.code, true)
                            size: Theme.scaled(19, Theme.typeScale)
                            color: Weather.glyphColor(day.modelData.code, true)
                        }
                    }
                    Line { text: day.modelData.hi + "°" }
                    Line {
                        text: day.modelData.lo + "°"
                        font.weight: Theme.weightMedium
                        color: Theme.textDim
                    }
                    // Always laid out, so the days keep one height.
                    Line {
                        text: day.chance !== "" ? day.chance : " "
                        font.pixelSize: Theme.typography.metadata
                        color: Theme.wxRain
                    }
                }
            }
        }
    }

    Text {
        visible: Weather.locationSet && Weather.hours.length <= 1 && root.week.length === 0
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        topPadding: Theme.scaled(8)
        text: Weather.offline ? I18n.tr("The forecast loads as soon as Open-Meteo can be reached.") : I18n.tr("Loading…")
        wrapMode: Text.Wrap
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: Theme.textMid
    }

    // ---- the rest, and the place ------------------------------------------------
    component Fact: Row {
        property string label: ""
        property string value: ""
        spacing: Theme.scaled(4)
        Accessible.role: Accessible.StaticText
        Accessible.name: label + " " + value

        Text {
            text: parent.label
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            Accessible.ignored: true
        }
        Text {
            text: parent.value
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
            font.features: Theme.tabularNumberFeatures
            color: Theme.textHi
            Accessible.ignored: true
        }
    }

    Item {
        visible: Weather.locationSet && !root.searching
        width: parent.width
        height: Math.max(facts.height, change.height)

        Flow {
            id: facts
            anchors.left: parent.left
            anchors.right: change.left
            anchors.rightMargin: Theme.scaled(12)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(14)

            Fact {
                visible: Weather.ready && Weather.wind >= 0
                label: I18n.tr("Wind")
                value: [Weather.wind, Weather.imperial ? "mph" : I18n.tr("km/h"), root.compassName(Weather.windDir)].filter(part => part !== "").join(" ")
            }
            Fact {
                visible: Weather.ready && Weather.humidity >= 0
                label: I18n.tr("Humidity")
                value: Weather.humidity + "%"
            }
            Fact {
                visible: root.today !== null && root.today.sunrise !== ""
                label: I18n.tr("Sun")
                value: root.today ? root.placeClock(root.today.sunrise) + " – " + root.placeClock(root.today.sunset) : ""
            }
            Text {
                visible: Weather.ready
                text: Weather.offline ? I18n.format("Offline · updated %1", [Qt.formatTime(new Date(Weather.updatedAt), Settings.timeFormat)])
                    : "Open-Meteo" // i18n: untranslated
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textDim
            }
        }

        LinkText {
            id: change
            objectName: "todayChangePlace"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Change place")
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
            onClicked: root.searching = true
        }
    }

    Loader {
        width: parent.width
        active: root.searching || !Weather.locationSet
        visible: active
        sourceComponent: PlaceSearch {
            onDone: root.searching = false
            Component.onCompleted: Qt.callLater(focusField)
        }
    }
}
