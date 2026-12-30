pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/WeatherHelpers.js" as WeatherHelpers

// Weather popover for the optional bar weather pill. It hangs next to the
// clock, so it takes the calendar's size: 680 px, two panes, at least the Day
// sheet's pane height, and switching between the two does not jump. The left
// pane is now: the place, a large reading, six detail tiles and where the
// data comes from. The right pane is what comes: the next hours and seven
// days, their lows and highs as bars on one scale for the whole week.
//
// Every time in the forecast is the place's own (Weather.qml asks Open-Meteo
// for `timezone=auto`), so hours and sunrise are shown as the answer gives
// them, never converted through this machine's zone. With no location set it
// is a one-column panel at the popover width that says where to set one.
Surface {
    id: root

    padding: Theme.scaled(18)
    spacing: 0
    readonly property real preferredWidth: Weather.locationSet ? Theme.daySheetWidth : Theme.popWidth
    implicitWidth: availableWidth > 0 ? Math.min(preferredWidth, availableWidth) : preferredWidth

    // The Day sheet's pane geometry (DaySheetPopover.qml), so the two panels
    // share their divider and their height.
    readonly property real innerWidth: Math.max(Theme.scaled(300), width - padding * 2)
    readonly property real paneGap: Theme.scaled(16)
    readonly property real leftWidth: Math.min(Theme.scaled(266), Math.round(innerWidth * 0.43))
    readonly property real rightWidth: Math.max(Theme.scaled(220),
        innerWidth - leftWidth - 1 - paneGap * 2)
    readonly property real paneHeight: Math.max(Theme.daySheetPaneHeight,
        nowPane.naturalHeight, comingPane.implicitHeight)

    readonly property var today: Weather.days.length > 0 ? Weather.days[0] : null
    readonly property var week: Weather.days.slice(0, 7)
    readonly property var weekRange: WeatherHelpers.weekRange(week, Weather.temp)
    readonly property var rainAhead: WeatherHelpers.rainSummary(Weather.hours)
    readonly property string updatedTime: Weather.updatedAt > 0
        ? Qt.formatTime(new Date(Weather.updatedAt), Settings.timeFormat) : ""
    // With nothing loaded the large reading says why instead.
    readonly property string freshness: !Weather.ready ? ""
        : Weather.offline ? I18n.format("Offline · updated %1", [updatedTime])
        : I18n.format("Updated %1", [updatedTime])
    readonly property string rainNote: !rainAhead ? ""
        : rainAhead.index === 0
            ? (rainAhead.snow ? I18n.tr("Snow now") : I18n.tr("Rain now"))
            : rainAhead.snow ? I18n.format("Snow from %1", [placeClock(rainAhead.time)])
            : I18n.format("Rain from %1", [placeClock(rainAhead.time)])
    // What the hours tile says when it has no hours to draw.
    readonly property string hoursEmptyText: Weather.ready ? I18n.tr("No hourly forecast")
        : Weather.offline ? I18n.tr("No forecast while offline") : I18n.tr("Loading…")

    // The bars run from the rain colour to the sun colour, through a softer
    // green between them as the design draws it: the plain midpoint of blue
    // and amber is a muddy grey.
    readonly property color barMid: Qt.tint(
        Qt.rgba((Theme.wxRain.r + Theme.wxSun.r) / 2, (Theme.wxRain.g + Theme.wxSun.g) / 2,
            (Theme.wxRain.b + Theme.wxSun.b) / 2, 1),
        Qt.rgba(Theme.ok.r, Theme.ok.g, Theme.ok.b, 0.45))

    // A place's "08:46" in the session's clock format.
    function placeClock(text) {
        const parts = WeatherHelpers.clockParts(text);
        return parts ? Qt.formatTime(new Date(2000, 0, 1, parts.hours, parts.minutes),
            Settings.timeFormat) : "—";
    }

    // The hours row is narrow: "13" on a 24-hour clock, "1 PM" otherwise.
    function hourLabel(hour) {
        return Settings.clock24 ? (hour < 10 ? "0" : "") + hour
            : Qt.formatTime(new Date(2000, 0, 1, hour, 0), "h AP");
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

    function rainText(chance, from) {
        return chance !== null && chance !== undefined && chance >= from ? chance + "%" : "";
    }

    function setLocation() {
        Settings.openWidgetSettings("weather");
        Settings.showPanel("bar", Popouts.hostScreenName);
    }

    // Maps Open-Meteo WMO codes to the atmospheric sky shader's six regimes:
    // 0 clear, 1 clouds, 2 fog, 3 rain, 4 snow, 5 thunderstorm.
    readonly property real weatherSkyKind: {
        const c = Weather.code;
        if (c <= 1) return 0.0;
        if (c <= 3) return 1.0;
        if (c === 45 || c === 48) return 2.0;
        if ((c >= 51 && c <= 67) || (c >= 80 && c <= 82)) return 3.0;
        if ((c >= 71 && c <= 77) || c === 85 || c === 86) return 4.0;
        if (c >= 95) return 5.0;
        return 1.0;
    }

    // The sky sits behind the place and the large reading and is gone by the
    // detail tiles and the hours, so text over it keeps the plain surface.
    backdropMaskGradient: Gradient {
        GradientStop { position: 0.0; color: "#ffffff" }
        GradientStop { position: 0.3; color: "#ffffff" }
        GradientStop { position: 0.62; color: "#00ffffff" }
        GradientStop { position: 1.0; color: "#00ffffff" }
    }

    backdrop: Item {
        id: skyBackdrop

        readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
            && GraphicsInfo.api !== GraphicsInfo.Unknown && !Theme.softwareRenderer
        readonly property bool activeSky: Theme.opticalEffects && gpuReady
            && root.visible && Weather.locationSet && Weather.ready

        anchors.fill: parent
        visible: activeSky

        Loader {
            anchors.fill: parent
            active: skyBackdrop.activeSky
            sourceComponent: ShaderEffect {
                id: skyShader
                readonly property vector2d u_size: Qt.vector2d(width, height)
                property real u_time: 0.0
                readonly property real u_kind: root.weatherSkyKind
                readonly property real u_isDay: Weather.isDay ? 1.0 : 0.0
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

    // One of the six readings under the large one: a small glyph and label
    // over a mono value with a quieter unit.
    component DetailTile: Rectangle {
        id: tile

        property string glyph: ""
        property string label: ""
        property string value: ""
        property string unit: ""

        implicitHeight: tileColumn.implicitHeight + Theme.scaled(9) * 2
        radius: Theme.scaled(12)
        color: Theme.tile
        border.width: Theme.cardEdgeWidth
        border.color: Theme.cardEdge

        Rectangle {
            visible: Theme.glassActive
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.cardSheenTop }
                GradientStop { position: 0.55; color: "transparent" }
            }
        }

        Accessible.role: Accessible.StaticText
        Accessible.name: tile.label + ", " + tile.value + (tile.unit !== "" ? " " + tile.unit : "")

        Column {
            id: tileColumn
            x: Theme.scaled(10)
            y: Theme.scaled(9)
            width: Math.max(0, tile.width - x * 2)
            spacing: Theme.scaled(4)

            Row {
                width: parent.width
                spacing: Theme.scaled(5)

                Sym {
                    id: tileGlyph
                    anchors.verticalCenter: parent.verticalCenter
                    name: tile.glyph
                    size: Theme.iconSmall
                    color: Theme.textFaint
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, parent.width - tileGlyph.width - parent.spacing)
                    text: tile.label
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    color: Theme.textFaint
                }
            }

            Row {
                width: parent.width
                spacing: Theme.scaled(3)

                Text {
                    id: tileValue
                    text: tile.value
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.title
                    font.weight: Theme.weightSemibold
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textHi
                }

                Text {
                    visible: tile.unit !== ""
                    anchors.baseline: tileValue.baseline
                    width: Math.min(implicitWidth, Math.max(0, parent.width - tileValue.width - parent.spacing))
                    text: tile.unit
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightMedium
                    color: Theme.textLow
                }
            }
        }
    }

    // A pane's section heading, at the size of the calendar's "Schedule",
    // with an optional quiet note on the right.
    component SectionHeading: Item {
        id: heading

        property string text: ""
        property string note: ""
        property real rowHeight: Theme.scaled(28)

        implicitHeight: Math.max(rowHeight, headingText.implicitHeight)

        Text {
            id: headingText
            anchors.left: parent.left
            anchors.right: noteText.left
            anchors.rightMargin: noteText.text !== "" ? Theme.controlSpacing : 0
            anchors.verticalCenter: parent.verticalCenter
            text: heading.text
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.role: Accessible.Heading
            Accessible.name: heading.text
        }

        Text {
            id: noteText
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, heading.width / 2)
            text: heading.note
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightMedium
            color: Theme.textFaint
        }
    }

    // ---- two panes: now on the left, what comes on the right --------------
    Row {
        id: body

        visible: Weather.locationSet
        width: parent.width
        spacing: root.paneGap

        Item {
            id: nowPane

            readonly property real naturalHeight: nowColumn.implicitHeight
                + Theme.scaled(12) + sourceRow.height

            width: root.leftWidth
            height: root.paneHeight

            Column {
                id: nowColumn
                width: parent.width
                spacing: Theme.scaled(12)

                PopoverHeader {
                    glyph: "place"
                    title: Weather.place !== "" ? Weather.place : I18n.tr("Weather")
                    detail: root.freshness
                }

                // The glyph and the reading, the degree sign drawn against the
                // number's ink: a monospaced "°" keeps a digit's full width
                // and would otherwise stand a gap away ("8 °").
                Item {
                    id: hero

                    width: parent.width
                    height: Math.max(heroGlyph.height, Theme.typography.clock)

                    Accessible.role: Accessible.StaticText
                    Accessible.name: Weather.ready
                        ? I18n.format("%1°, %2", [Weather.temp, Weather.condition])
                        : conditionText.text

                    Sym {
                        id: heroGlyph
                        anchors.verticalCenter: parent.verticalCenter
                        name: Weather.ready ? Weather.symbol(Weather.code, Weather.isDay)
                            : Weather.offline ? "cloud_off" : "cloud"
                        size: Theme.scaled(52, Theme.typeScale)
                        color: Weather.ready ? Weather.glyphColor(Weather.code, Weather.isDay)
                            : Theme.textDim
                    }

                    Text {
                        id: heroNumber
                        x: heroGlyph.width + Theme.scaled(14)
                        // The ink, not the line box, centred on the glyph.
                        y: Math.round(hero.height / 2 - baselineOffset - numberInk.tightBoundingRect.y
                            - numberInk.tightBoundingRect.height / 2)
                        text: Weather.ready ? String(Weather.temp) : "--"
                        font.family: Theme.fontNumeric
                        font.pixelSize: Theme.typography.clock
                        font.weight: Theme.weightMedium
                        font.letterSpacing: -Math.round(Theme.typography.clock / 30)
                        font.features: Theme.tabularNumberFeatures
                        color: Weather.ready ? Theme.textHi : Theme.textDim
                    }

                    Text {
                        id: heroDegree
                        visible: Weather.ready
                        x: heroNumber.x + numberInk.tightBoundingRect.x
                            + numberInk.tightBoundingRect.width + Theme.scaled(2)
                            - degreeInk.tightBoundingRect.x
                        y: heroNumber.y
                        text: "°"
                        font: heroNumber.font
                        color: Theme.textHi
                    }

                    TextMetrics {
                        id: numberInk
                        font: heroNumber.font
                        text: heroNumber.text
                    }

                    TextMetrics {
                        id: degreeInk
                        font: heroNumber.font
                        text: "°"
                    }
                }

                Column {
                    width: parent.width
                    spacing: Theme.scaled(2)

                    Text {
                        id: conditionText
                        width: parent.width
                        text: Weather.ready ? Weather.condition
                            : Weather.offline ? I18n.tr("Offline") : I18n.tr("Loading…")
                        elide: Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.heading
                        font.weight: Theme.weightSemibold
                        color: Theme.textHi
                    }

                    Text {
                        visible: Weather.ready && root.today !== null
                        width: parent.width
                        text: root.today
                            ? I18n.format("H %1° · L %2°", [root.today.hi, root.today.lo]) : ""
                        elide: Text.ElideRight
                        font.family: Theme.fontNumeric
                        font.pixelSize: Theme.typography.secondary
                        font.weight: Theme.weightMedium
                        font.features: Theme.tabularNumberFeatures
                        color: Theme.textLow
                    }

                    // Nothing to show yet: what happened in plain words, then
                    // the technical reason, quieter.
                    Text {
                        visible: !Weather.ready && Weather.offline
                        width: parent.width
                        topPadding: Theme.scaled(2)
                        text: I18n.tr("The forecast loads as soon as Open-Meteo can be reached.")
                        wrapMode: Text.Wrap
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textMid
                    }

                    Text {
                        visible: !Weather.ready && Weather.unavailableReason !== ""
                        width: parent.width
                        topPadding: Theme.scaled(4)
                        text: Weather.unavailableReason
                        wrapMode: Text.Wrap
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        color: Theme.textFaint
                    }
                }

                Grid {
                    id: tiles

                    readonly property real tileWidth: (width - columnSpacing) / 2

                    visible: Weather.ready
                    width: parent.width
                    columns: 2
                    columnSpacing: Theme.scaled(6)
                    rowSpacing: Theme.scaled(6)

                    DetailTile {
                        width: tiles.tileWidth
                        glyph: "temperature"
                        label: I18n.tr("Feels like")
                        value: Weather.feels + "°"
                    }

                    DetailTile {
                        width: tiles.tileWidth
                        glyph: "droplet"
                        label: I18n.tr("Humidity")
                        value: Weather.humidity >= 0 ? String(Weather.humidity) : "—"
                        unit: Weather.humidity >= 0 ? "%" : ""
                    }

                    DetailTile {
                        width: tiles.tileWidth
                        glyph: "wind"
                        label: I18n.tr("Wind")
                        value: Weather.wind >= 0 ? String(Weather.wind) : "—"
                        unit: Weather.wind < 0 ? ""
                            : (Weather.imperial ? "mph" : I18n.tr("km/h"))
                                + (Weather.windDir !== "" ? " " + root.compassName(Weather.windDir) : "")
                    }

                    DetailTile {
                        readonly property bool known: root.today !== null && root.today.rain !== null

                        width: tiles.tileWidth
                        glyph: "umbrella"
                        label: I18n.tr("Rain today")
                        value: known ? String(root.today.rain) : "—"
                        unit: known ? "%" : ""
                    }

                    DetailTile {
                        width: tiles.tileWidth
                        glyph: "sunrise"
                        label: I18n.tr("Sunrise")
                        value: root.placeClock(root.today ? root.today.sunrise : "")
                    }

                    DetailTile {
                        width: tiles.tileWidth
                        glyph: "sunset"
                        label: I18n.tr("Sunset")
                        value: root.placeClock(root.today ? root.today.sunset : "")
                    }
                }
            }

            Item {
                id: sourceRow

                anchors.bottom: parent.bottom
                width: parent.width
                height: changePlace.height

                Text {
                    anchors.left: parent.left
                    anchors.right: changePlace.left
                    anchors.rightMargin: Theme.controlSpacing
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Open-Meteo" // i18n: untranslated
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    color: Theme.textFaint
                }

                ActionButton {
                    id: changePlace
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "place"
                    label: I18n.tr("Change place")
                    hPadding: 20
                    onTriggered: root.setLocation()
                }
            }
        }

        Rectangle {
            width: 1
            height: root.paneHeight
            color: Theme.stroke
        }

        Column {
            id: comingPane

            width: root.rightWidth
            spacing: Theme.scaled(10)

            // The header row's height, so "Next hours" lines up with the
            // place across the divider, as "Schedule" does in the calendar.
            SectionHeading {
                width: parent.width
                rowHeight: Theme.inlineActionHeight
                text: I18n.tr("Next hours")
                note: root.rainNote
            }

            Rectangle {
                id: hoursTile

                // With nothing to draw, one invisible column keeps the tile
                // its height and the message sits over it.
                readonly property bool empty: Weather.hours.length === 0

                width: parent.width
                height: hoursRow.implicitHeight + Theme.scaled(10) + Theme.scaled(8)
                radius: Theme.chipRadius
                color: Theme.tile

                Row {
                    id: hoursRow
                    x: Theme.scaled(2)
                    y: Theme.scaled(10)
                    width: parent.width - x * 2

                    Repeater {
                        model: hoursTile.empty
                            ? [{ time: "", hour: 0, code: -1, temp: 0, rain: null, isDay: true }]
                            : Weather.hours

                        delegate: Column {
                            id: hourColumn

                            required property var modelData
                            required property int index
                            readonly property bool now: index === 0
                            readonly property string rain: root.rainText(modelData.rain,
                                WeatherHelpers.HOUR_RAIN_SHOWN_AT)

                            width: hoursRow.width / WeatherHelpers.HOURS_SHOWN
                            spacing: Theme.scaled(6)
                            opacity: hoursTile.empty ? 0 : 1

                            Accessible.role: Accessible.StaticText
                            Accessible.ignored: hoursTile.empty
                            Accessible.name: (now ? I18n.tr("Now") : root.placeClock(modelData.time))
                                + ", " + Weather.describe(modelData.code) + ", " + modelData.temp + "°"
                                + (rain !== "" ? ", " + I18n.format("%1 chance of rain", [rain]) : "")

                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: hourColumn.now ? I18n.tr("Now") : root.hourLabel(hourColumn.modelData.hour)
                                elide: Text.ElideRight
                                font.family: hourColumn.now ? Theme.fontMenu : Theme.fontNumeric
                                font.pixelSize: Theme.typography.metadata
                                font.weight: hourColumn.now ? Theme.weightBold : Theme.weightMedium
                                font.features: Theme.tabularNumberFeatures
                                color: hourColumn.now ? Theme.textHi : Theme.textFaint
                            }

                            Sym {
                                anchors.horizontalCenter: parent.horizontalCenter
                                name: Weather.symbol(hourColumn.modelData.code, hourColumn.modelData.isDay)
                                size: Theme.iconLarge
                                color: Weather.glyphColor(hourColumn.modelData.code, hourColumn.modelData.isDay)
                            }

                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: hourColumn.modelData.temp + "°"
                                font.family: Theme.fontNumeric
                                font.pixelSize: Theme.typography.primary
                                font.weight: Theme.weightSemibold
                                font.features: Theme.tabularNumberFeatures
                                color: Theme.textHi
                            }

                            // Always laid out, so a dry hour keeps the row's height.
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: hourColumn.rain !== "" ? hourColumn.rain : " "
                                font.family: Theme.fontNumeric
                                font.pixelSize: Theme.typography.metadata
                                font.weight: Theme.weightSemibold
                                font.features: Theme.tabularNumberFeatures
                                color: Theme.wxRain
                            }
                        }
                    }
                }

                Text {
                    visible: hoursTile.empty
                    anchors.centerIn: parent
                    width: parent.width - Theme.scaled(24)
                    horizontalAlignment: Text.AlignHCenter
                    text: root.hoursEmptyText
                    wrapMode: Text.Wrap
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textFaint
                }
            }

            SectionHeading {
                visible: root.week.length > 0
                width: parent.width
                text: I18n.tr("7 days")
            }

            Column {
                id: daysList

                // Columns as the design sets them, widened to fit longer
                // words ("Vandaag") and larger text.
                readonly property real gap: Theme.scaled(6)
                readonly property real nameWidth: Math.ceil(Math.max(Theme.scaled(54),
                    todayInk.advanceWidth + 2))
                readonly property real glyphWidth: Theme.scaled(26)
                readonly property real rainWidth: Math.ceil(Math.max(Theme.scaled(38),
                    rainInk.advanceWidth + 2))
                readonly property real tempWidth: Math.ceil(Math.max(Theme.scaled(30),
                    tempInk.advanceWidth + 2))
                readonly property real barWidth: Math.max(Theme.scaled(40), width - nameWidth
                    - glyphWidth - rainWidth - tempWidth * 2 - gap * 5)

                visible: root.week.length > 0
                width: parent.width

                TextMetrics {
                    id: todayInk
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightBold
                    text: I18n.tr("Today")
                }

                TextMetrics {
                    id: rainInk
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightSemibold
                    text: "100%"
                }

                TextMetrics {
                    id: tempInk
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                    text: "-00°"
                }

                Repeater {
                    model: root.week

                    delegate: Item {
                        id: dayRow

                        required property var modelData
                        required property int index
                        readonly property bool isToday: index === 0
                        readonly property var date: new Date(modelData.date + "T12:00:00")
                        readonly property string rain: root.rainText(modelData.rain,
                            WeatherHelpers.DAY_RAIN_SHOWN_AT)

                        width: daysList.width
                        height: Theme.scaled(31)

                        Accessible.role: Accessible.StaticText
                        Accessible.name: I18n.formatDate(date, "dddd") + ", "
                            + Weather.describe(modelData.code) + ", "
                            + I18n.format("low %1°, high %2°", [modelData.lo, modelData.hi])
                            + (rain !== "" ? ", " + I18n.format("%1 chance of rain", [rain]) : "")

                        Rectangle {
                            visible: dayRow.index > 0
                            width: parent.width
                            height: 1
                            color: Theme.hairlineSoft
                        }

                        Row {
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: daysList.gap

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: daysList.nameWidth
                                text: dayRow.isToday ? I18n.tr("Today") : I18n.formatDate(dayRow.date, "ddd")
                                elide: Text.ElideRight
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.primary
                                font.weight: dayRow.isToday ? Theme.weightBold : Theme.weightMedium
                                color: dayRow.isToday ? Theme.textHi : Theme.textMid
                            }

                            Item {
                                anchors.verticalCenter: parent.verticalCenter
                                width: daysList.glyphWidth
                                height: dayGlyph.height

                                Sym {
                                    id: dayGlyph
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    name: Weather.symbol(dayRow.modelData.code, true)
                                    size: Math.round((Theme.iconMedium + Theme.iconLarge) / 2)
                                    color: Weather.glyphColor(dayRow.modelData.code, true)
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: daysList.rainWidth
                                text: dayRow.rain
                                font.family: Theme.fontNumeric
                                font.pixelSize: Theme.typography.metadata
                                font.weight: Theme.weightSemibold
                                font.features: Theme.tabularNumberFeatures
                                color: Theme.wxRain
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: daysList.tempWidth
                                horizontalAlignment: Text.AlignRight
                                text: dayRow.modelData.lo + "°"
                                font.family: Theme.fontNumeric
                                font.pixelSize: Theme.typography.secondary
                                font.weight: Theme.weightMedium
                                font.features: Theme.tabularNumberFeatures
                                color: Theme.textFaint
                            }

                            // The day's span on the week's one scale; today
                            // also marks where the temperature is now.
                            Item {
                                id: rangeBar

                                readonly property real from: WeatherHelpers.rangeFraction(root.weekRange,
                                    dayRow.modelData.lo) * width
                                readonly property real to: WeatherHelpers.rangeFraction(root.weekRange,
                                    dayRow.modelData.hi) * width

                                anchors.verticalCenter: parent.verticalCenter
                                width: daysList.barWidth
                                height: Theme.scaled(5)

                                Rectangle {
                                    anchors.fill: parent
                                    radius: height / 2
                                    color: Theme.chip
                                }

                                Rectangle {
                                    x: Math.min(rangeBar.from, rangeBar.width - width)
                                    width: Math.max(rangeBar.height, rangeBar.to - rangeBar.from)
                                    height: parent.height
                                    radius: height / 2
                                    gradient: Gradient {
                                        orientation: Gradient.Horizontal
                                        GradientStop { position: 0.0; color: Theme.wxRain }
                                        GradientStop { position: 0.45; color: root.barMid }
                                        GradientStop { position: 1.0; color: Theme.wxSun }
                                    }
                                }

                                Rectangle {
                                    visible: dayRow.isToday && Weather.ready
                                    readonly property real ring: Theme.scaled(2)
                                    width: Theme.scaled(9) + ring * 2
                                    height: width
                                    radius: width / 2
                                    x: WeatherHelpers.rangeFraction(root.weekRange, Weather.temp)
                                        * rangeBar.width - width / 2
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: Theme.textHi
                                    border.width: ring
                                    border.color: root.surfaceColor
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: daysList.tempWidth
                                text: dayRow.modelData.hi + "°"
                                font.family: Theme.fontNumeric
                                font.pixelSize: Theme.typography.secondary
                                font.weight: Theme.weightSemibold
                                font.features: Theme.tabularNumberFeatures
                                color: Theme.textHi
                            }
                        }
                    }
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
