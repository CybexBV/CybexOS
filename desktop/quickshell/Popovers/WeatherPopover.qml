pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/WeatherHelpers.js" as Forecast

// One open page owns its preview. Moving across the chart never changes
// the current conditions shown by the clock or other screens.
Surface {
    id: root

    focus: visible
    // Keep the controls used from outside the scroll view alive across collections.
    readonly property var held: [timeline, changePlace]
    padding: Weather.locationSet ? 0 : Theme.scaled(18)
    spacing: 0
    readonly property real preferredWidth: Weather.locationSet ? Theme.daySheetWidth : Theme.popWidth
    implicitWidth: availableWidth > 0 ? Math.min(preferredWidth, availableWidth) : preferredWidth
    readonly property real gutter: Theme.px(21)
    readonly property bool narrow: width < Theme.type(650)
    readonly property bool small: width < Theme.type(475)

    readonly property var week: Weather.days.slice(0, 7)
    readonly property string today: Weather.currentTime.slice(0, 10) || week[0]?.date || ""
    property string chosenDate: ""
    property int pinned: -1
    property int hovered: -1
    readonly property var hours: chosenDate ? Weather.byDate[chosenDate] || [] : Weather.hours
    readonly property int index: hovered >= 0 ? hovered : pinned
    readonly property var sample: hours[index] && !hours[index].now ? hours[index] : null
    readonly property var reading: sample || Weather
    readonly property string date: sample ? sample.date : today
    readonly property var day: week.find(d => d.date === date)
    readonly property string time: sample ? sample.time : Weather.currentTime
    readonly property string updatedTime: Weather.updatedAt > 0
        ? Qt.formatTime(new Date(Weather.updatedAt), Settings.timeFormat) : ""
    readonly property string freshness: !Weather.ready ? ""
        : Weather.offline ? I18n.format("Offline · updated %1", [updatedTime])
        : I18n.format("Updated %1", [updatedTime])
    readonly property string condition: !Weather.ready
        ? (Weather.offline ? I18n.tr("Offline") : I18n.tr("Loading…"))
        : Weather.describe(reading.code)
    readonly property var rainAhead: Forecast.rainSummary(Weather.hours)
    readonly property string outlook: {
        if (!Weather.ready)
            return Weather.offline ? I18n.tr("The forecast loads as soon as Open-Meteo can be reached.") : "";
        if (sample) {
            const when = (date === today ? "" : I18n.formatDate(new Date(date + "T12:00:00"), "dddd") + " · ")
                + placeClock(time);
            if (sample.rain === null)
                return when;
            return when + "  ·  " + (Forecast.snowy(sample.code)
                ? I18n.format("%1 chance of snow", [sample.rain + "%"])
                : I18n.format("%1 chance of rain", [sample.rain + "%"]));
        }
        if (!rainAhead)
            return Weather.hours.length && Weather.hours.every(h => h.rain !== null && h.rain < Forecast.HOUR_RAIN_SHOWN_AT)
                ? I18n.tr("Low chance of precipitation in the next hours.") : "";
        if (rainAhead.index > 0)
            return rainAhead.snow ? I18n.format("Snow possible from %1", [placeClock(rainAhead.time)])
                : I18n.format("Rain possible from %1", [placeClock(rainAhead.time)]);
        const easing = Forecast.easing(Weather.hours);
        if (easing) {
            const args = [Forecast.HOUR_RAIN_SHOWN_AT + "%", placeClock(easing)];
            return rainAhead.snow ? I18n.format("Snow chance drops below %1 by %2.", args)
                : I18n.format("Rain chance drops below %1 by %2.", args);
        }
        const chance = Weather.hours[0].rain + "%";
        return rainAhead.snow ? I18n.format("%1 chance of snow", [chance])
            : I18n.format("%1 chance of rain", [chance]);
    }

    function chooseDate(value) {
        hovered = -1;
        pinned = -1;
        chosenDate = value;
        if (value) {
            const noon = hours.findIndex(h => h.hour >= 12);
            pinned = noon < 0 ? hours.length - 1 : noon;
        }
    }

    function handleEscape(): bool {
        if (picker.active) {
            picker.dismiss();
            return true;
        }
        if (!chosenDate && pinned < 0)
            return false;
        chooseDate("");
        return true;
    }

    function syncTarget(name: string): void {
        picker.active = false;
        chooseDate("");
        timeline.temperature = false;
        scroll.contentY = 0;
    }

    Connections {
        target: Weather
        function onUpdatedAtChanged() {
            // The first hour may have moved. Never pin a different hour
            // merely because it now has the same index.
            root.chooseDate("");
        }
    }

    function placeClock(text) {
        const parts = Forecast.clockParts(text);
        return parts ? Qt.formatTime(new Date(2000, 0, 1, parts.hours, parts.minutes),
            Settings.timeFormat) : "—";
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
    function setLocation() {
        picker.active = true;
    }

    Loader {
        id: picker
        parent: root
        anchors.fill: parent
        z: 1
        active: false
        focus: active
        function dismiss() {
            active = false;
            changePlace.forceActiveFocus();
        }
        sourceComponent: WeatherPlacePicker {
            onDismissed: picker.dismiss()
        }
    }

    onVisibleChanged: if (!visible) picker.active = false
    // Maps Open-Meteo WMO codes to the atmospheric sky shader's six regimes:
    // 0 clear, 1 clouds, 2 fog, 3 rain, 4 snow, 5 thunderstorm.
    readonly property real weatherSkyKind: {
        const c = reading.code;
        if (c <= 1) return 0.0;
        if (c <= 3) return 1.0;
        if (c === 45 || c === 48) return 2.0;
        if ((c >= 51 && c <= 67) || (c >= 80 && c <= 82)) return 3.0;
        if ((c >= 71 && c <= 77) || c === 85 || c === 86) return 4.0;
        if (c >= 95) return 5.0;
        return 1.0;
    }
    Claim {
        active: root.visible
        onClaimed: {
            Weather.acquire();
        }
        onReleased: {
            Weather.release();
        }
    }

    Flickable {
        id: scroll
        visible: Weather.locationSet
        enabled: !picker.active
        width: parent.width
        height: root.availableHeight > 0 ? Math.min(contentHeight, root.availableHeight) : contentHeight
        contentWidth: width
        contentHeight: body.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        Column {
            id: body
            width: parent.width

            Item {
                id: hero
                width: parent.width
                height: Math.max(Theme.px(161), forecastText.y + forecastText.height + Theme.px(13))
                readonly property color ink: "#f7faff"
                readonly property color muted: "#d4deeb"
                readonly property color blue: "#a6dbff"

                Item {
                    id: skyBackdrop
                    anchors.fill: parent
                    readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
                        && GraphicsInfo.api !== GraphicsInfo.Unknown && !Theme.softwareRenderer
                    readonly property bool activeSky: Theme.opticalEffects && gpuReady
                        && root.visible && Weather.locationSet && Weather.ready
                        && y + height > scroll.contentY

                    Rectangle {
                        anchors.fill: parent
                        color: "#0d1420"
                    }
                    Image {
                        anchors.fill: parent
                        visible: !Settings.highContrast && Weather.ready
                        source: visible ? Qt.resolvedUrl("../assets/weather/"
                            + Forecast.landscape(root.reading.code, root.reading.isDay, root.time, root.day) + ".webp") : ""
                        fillMode: Image.PreserveAspectCrop
                        horizontalAlignment: Image.AlignRight
                        asynchronous: true
                        retainWhileLoading: true
                    }

                    Rectangle {
                        anchors.fill: parent
                        color: root.weatherSkyKind === 2 ? "#839bb7"
                            : root.weatherSkyKind === 5 ? "#212344" : "#c7e1fb"
                        opacity: Settings.highContrast || !Weather.ready ? 0
                            : root.weatherSkyKind === 2 ? 0.53
                            : root.weatherSkyKind === 4 ? 0.27 : root.weatherSkyKind === 5 ? 0.42 : 0
                    }

                    Loader {
                        anchors.fill: parent
                        active: skyBackdrop.activeSky
                        sourceComponent: ShaderEffect {
                            id: skyShader
                            readonly property vector2d u_size: Qt.vector2d(width, height)
                            property real u_time: 0.0
                            readonly property real u_kind: root.weatherSkyKind
                            readonly property real u_isDay: root.reading.isDay ? 1.0 : 0.0
                            readonly property real u_dark: Theme.dark ? 1.0 : 0.0
                            fragmentShader: Qt.resolvedUrl("../Shaders/weather_sky.frag.qsb")

                            UniformAnimator {
                                target: skyShader
                                uniform: "u_time"
                                from: 0.0
                                to: 62.83185
                                duration: Theme.seconds(62.832)
                                loops: Animation.Infinite
                                running: skyBackdrop.activeSky
                            }
                        }
                    }

                    Rectangle {
                        anchors.fill: parent
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0; color: "#fb0d1420" }
                            GradientStop { position: root.small ? 0.60 : 0.34; color: "#de0d1420" }
                            GradientStop { position: root.small ? 1 : 0.69; color: "#000d1420" }
                        }
                    }
                    Rectangle {
                        anchors.fill: parent
                        gradient: Gradient {
                            GradientStop { position: 0; color: Theme.dark ? Theme.popoutBg : "#0d1420" }
                            GradientStop { position: 0.16; color: "#990d1420" }
                            GradientStop { position: 0.36; color: "transparent" }
                            GradientStop { position: 0.68; color: "transparent" }
                            GradientStop { position: 0.85; color: root.narrow ? "#ce0d1420" : "#500d1420" }
                            GradientStop { position: 1; color: Theme.dark ? Theme.popoutBg : "#0d1420" }
                        }
                    }
                }

                WeatherButton {
                    id: changePlace
                    objectName: "weatherPlace"
                    x: root.gutter - Theme.px(5)
                    y: Theme.px(9)
                    label: I18n.tr("Change place") + " · " + city.text
                    width: Math.min(placeRow.implicitWidth + Theme.px(10), hero.width - x * 2 - sourceText.width - Theme.px(12))
                    height: Theme.px(30)
                    onClicked: root.setLocation()

                    Row {
                        id: placeRow
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.px(5)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.iconTextSpacing
                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "place"
                            color: hero.blue
                            size: Theme.type(18)
                        }
                        Text {
                            id: city
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.min(implicitWidth, Math.max(1, hero.width - 2 * root.gutter
                                - sourceText.width - Theme.px(68)))
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: Weather.place || I18n.tr("Weather")
                            objectName: "weatherCity"
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.heading
                            font.weight: Theme.weightBold
                            color: hero.ink
                        }
                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "expand_more"
                            color: hero.muted
                            size: Theme.iconSmall
                        }
                    }
                }

                Text {
                    id: sourceText
                    anchors.right: parent.right
                    anchors.rightMargin: root.gutter
                    anchors.verticalCenter: changePlace.verticalCenter
                    width: Math.min(implicitWidth, hero.width * 0.52)
                    elide: Text.ElideRight
                    text: (root.small ? "" : "Open-Meteo" + (root.freshness ? "  ·  " : "")) + root.freshness
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    color: hero.muted
                }

                Row {
                    id: headline
                    x: root.gutter
                    y: changePlace.y + changePlace.height
                    height: Theme.px(79)
                    spacing: Theme.px(15)

                    Text {
                        id: temperature
                        objectName: "weatherReading"
                        anchors.verticalCenter: parent.verticalCenter
                        text: Weather.ready ? Forecast.degrees(root.reading.temp) : "—"
                        font.family: Theme.fontMenu
                        font.pixelSize: root.small ? Theme.typography.clock : Theme.type(72)
                        font.weight: Theme.weightMedium
                        font.letterSpacing: -Theme.type(3)
                        color: hero.ink
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(1, hero.width - 2 * root.gutter - temperature.width - headline.spacing)
                        spacing: Theme.px(4)
                        Text {
                            width: parent.width
                            text: root.condition
                            font.family: Theme.fontMenu
                            font.pixelSize: root.small ? Theme.typography.heading : Theme.type(23)
                            font.weight: Theme.weightBold
                            color: hero.ink
                            elide: Text.ElideRight
                        }
                        Text {
                            visible: Weather.ready
                            width: parent.width
                            text: (root.reading.feels !== null
                                ? I18n.format("Feels like %1", [Forecast.degrees(root.reading.feels)]) : "")
                                + (root.day && !root.small ? "   ↑ " + Forecast.degrees(root.day.hi)
                                    + "   ↓ " + Forecast.degrees(root.day.lo) : "")
                            color: hero.muted
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            font.weight: Theme.weightMedium
                            elide: Text.ElideRight
                        }
                    }
                }

                Row {
                    id: forecastText
                    x: root.gutter
                    y: headline.y + headline.height + Theme.px(5)
                    spacing: Theme.px(9)
                    visible: root.outlook !== ""

                    Sym {
                        id: hint
                        anchors.verticalCenter: parent.verticalCenter
                        name: !Weather.ready ? "cloud_off"
                            : root.sample ? Weather.symbol(root.sample.code, root.sample.isDay) : "umbrella"
                        color: hero.blue
                        size: Theme.iconMedium
                    }
                    Text {
                        objectName: "weatherOutlook"
                        width: Math.max(1, hero.width - root.gutter * 2 - hint.width - forecastText.spacing)
                        text: root.outlook
                        color: hero.ink
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        font.weight: Theme.weightSemibold
                        wrapMode: Text.Wrap
                    }
                }
            }

            Text {
                x: root.gutter
                width: parent.width - x * 2
                visible: !Weather.ready && Weather.unavailableReason !== ""
                text: Weather.unavailableReason
                textFormat: Text.PlainText
                color: Theme.textLow
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                wrapMode: Text.Wrap
                bottomPadding: Theme.controlSpacing
            }

            Item {
                id: content
                visible: Weather.ready
                x: root.gutter
                width: parent.width - x * 2
                readonly property real gap: Theme.px(17)
                readonly property real inset: Theme.px(14)
                height: Math.max(timeline.y + timeline.height, weekList.visible ? weekList.y + weekList.height : 0) + inset

                WeatherHours {
                    id: timeline
                    y: content.inset
                    width: root.narrow || !weekList.visible ? parent.width
                        : Math.round(parent.width * 0.54) - content.gap
                    height: Math.max(implicitHeight, Theme.type(217))
                    heading: root.chosenDate
                        ? I18n.formatDate(new Date(root.chosenDate + "T12:00:00"), "dddd") : I18n.tr("Hourly")
                    emptyText: Weather.offline ? I18n.tr("No forecast while offline") : I18n.tr("No hourly forecast")
                    hours: root.hours
                    current: root.index >= 0 ? root.index : hours[0]?.now ? 0 : -1
                    onPreview: index => root.hovered = index
                    onChoose: index => {
                        root.hovered = -1;
                        root.pinned = hours[index].now ? -1 : index;
                    }
                }
                Rectangle {
                    visible: weekList.visible
                    x: root.narrow ? 0 : timeline.width + content.gap
                    y: root.narrow ? timeline.y + timeline.height + content.inset : content.inset
                    width: root.narrow ? parent.width : 1
                    height: root.narrow ? 1 : timeline.height
                    color: Theme.stroke
                }
                WeatherWeek {
                    id: weekList
                    visible: root.week.length > 0
                    x: root.narrow ? 0 : timeline.width + 2 * content.gap + 1
                    y: root.narrow ? timeline.y + timeline.height + 2 * content.inset : content.inset
                    width: parent.width - x
                    week: root.week
                    today: root.today
                    selected: root.chosenDate
                    onChoose: date => root.chooseDate(date)
                }
            }

            Rectangle {
                visible: Weather.ready
                x: root.gutter
                width: parent.width - x * 2
                height: 1
                color: Theme.stroke
            }
            Grid {
                id: details
                visible: Weather.ready
                x: root.gutter
                width: parent.width - x * 2
                columns: root.narrow ? 2 : 4
                topPadding: Theme.px(14)
                bottomPadding: Theme.px(17)
                rowSpacing: Theme.px(14)

                component Detail: Item {
                    id: stat
                    required property int index
                    required property string glyph
                    required property string label
                    required property string value
                    property color tint: Theme.textLow
                    property string unit: ""
                    width: details.width / details.columns
                    height: Math.max(Theme.px(36), numbers.implicitHeight)
                    Accessible.role: Accessible.StaticText
                    Accessible.name: label + ", " + value + " " + unit
                    Rectangle {
                        visible: stat.index % details.columns !== 0
                        width: 1
                        height: parent.height
                        color: Theme.stroke
                    }
                    Row {
                        anchors.centerIn: parent
                        spacing: Theme.px(10)
                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            name: stat.glyph
                            size: Theme.iconLarge
                            color: stat.tint
                        }
                        Column {
                            id: numbers
                            Text {
                                text: stat.label
                                color: Theme.textFaint
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.metadata
                            }
                            Row {
                                spacing: Theme.px(4)
                                Text {
                                    id: number
                                    objectName: "weatherStat" + stat.index
                                    text: stat.value
                                    color: Theme.textHi
                                    font.family: Theme.fontNumeric
                                    font.pixelSize: Theme.typography.primary
                                    font.weight: Theme.weightSemibold
                                }
                                Text {
                                    anchors.baseline: number.baseline
                                    text: stat.unit
                                    color: Theme.textLow
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.metadata
                                }
                            }
                        }
                    }
                }

                Detail {
                    index: 0
                    glyph: "wind"
                    label: I18n.tr("Wind")
                    value: root.reading.wind >= 0 ? String(root.reading.wind) : "—"
                    unit: root.reading.wind < 0 ? "" : (Weather.imperial ? "mph" : I18n.tr("km/h"))
                        + (root.reading.windDir ? " " + root.compassName(root.reading.windDir) : "")
                }
                Detail {
                    index: 1
                    glyph: "droplet"
                    label: I18n.tr("Humidity")
                    tint: Theme.wxRain
                    value: root.reading.humidity >= 0 ? root.reading.humidity + "%" : "—"
                }
                Detail {
                    index: 2
                    glyph: "sunrise"
                    label: I18n.tr("Sunrise")
                    tint: Theme.wxSun
                    value: root.placeClock(root.day?.sunrise)
                }
                Detail {
                    index: 3
                    glyph: "sunset"
                    label: I18n.tr("Sunset")
                    tint: Theme.wxSun
                    value: root.placeClock(root.day?.sunset)
                }
            }
        }
    }

    Column {
        id: locationPrompt
        visible: !Weather.locationSet
        width: parent.width
        spacing: Theme.scaled(12)

        Accessible.role: Accessible.Grouping
        Accessible.name: I18n.tr("Weather needs a location")

        PopoverHeader {
            glyph: "place"
            title: I18n.tr("Weather")
        }

        Text {
            width: parent.width
            text: I18n.tr("Add your location to see the weather here.")
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            color: Theme.textMid
        }

        ActionButton {
            primary: true
            label: I18n.tr("Set location")
            onTriggered: {
                Settings.openWidgetSettings("weather");
                Settings.showPanel("bar", Popouts.hostScreenName);
            }
        }
    }
}
