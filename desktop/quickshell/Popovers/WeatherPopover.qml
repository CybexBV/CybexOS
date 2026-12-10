pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"

// Weather popover for the optional bar weather pill: current sky, atmospheric
// shader backdrop, 5-day forecast, and a prompt to set a location when no
// coordinates are configured.
Surface {
    id: root

    padding: Theme.scaled(20)
    spacing: Theme.scaled(12)
    implicitWidth: availableWidth > 0
        ? Math.min(Theme.scaled(320, Theme.contentScale), availableWidth)
        : Theme.scaled(320, Theme.contentScale)

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
        enabled: root.visible
    }

    Connections {
        target: WallClock
        enabled: root.visible

        function onJumped() {
            WallClock.resync(clock);
        }
    }

    readonly property var forecast: Weather.days.slice(0, 5).map((day, offset) => {
        const date = new Date(clock.date.getFullYear(), clock.date.getMonth(),
            clock.date.getDate() + offset);
        return { date: date, code: day.code, hi: day.hi, lo: day.lo };
    })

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

    backdropMaskGradient: Gradient {
        GradientStop { position: 0.0; color: "#ffffff" }
        GradientStop { position: 0.55; color: "#ffffff" }
        GradientStop { position: 0.85; color: "#00ffffff" }
        GradientStop { position: 1.0; color: "#00ffffff" }
    }

    backdrop: Item {
        id: skyBackdrop

        readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
            && GraphicsInfo.api !== GraphicsInfo.Unknown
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
                    duration: 62832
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

    Column {
        id: weatherColumn
        visible: Weather.locationSet
        width: parent.width
        spacing: Theme.scaled(8)

        Text {
            visible: Weather.place !== ""
            width: parent.width
            text: Weather.place
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textMid
        }

        Row {
            width: parent.width
            spacing: Theme.scaled(10)

            Sym {
                anchors.verticalCenter: parent.verticalCenter
                name: Weather.symbol(Weather.code, Weather.isDay)
                size: Theme.iconHero
                color: Weather.ready
                    ? Weather.glyphColor(Weather.code, Weather.isDay)
                    : Theme.textMid
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Weather.ready ? Weather.temp + "°" : "--"
                font.family: Theme.fontNumeric
                font.pixelSize: Theme.typography.display
                font.weight: Theme.weightSemibold
                font.features: Theme.tabularNumberFeatures
                color: Theme.textHi
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, weatherColumn.width - x)
                spacing: 2

                Text {
                    width: parent.width
                    elide: Text.ElideRight
                    text: !Weather.ready
                        ? (Weather.offline ? I18n.tr("Offline") : I18n.tr("Loading…"))
                        : Weather.condition
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightMedium
                    color: Theme.textHi
                }

                Text {
                    visible: Weather.ready && Weather.days.length > 0
                    width: parent.width
                    elide: Text.ElideRight
                    text: Weather.days.length > 0
                        ? Weather.days[0].hi + "° / " + Weather.days[0].lo + "° · "
                            + I18n.format("Feels like %1°", [Weather.feels])
                        : ""
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textFaint
                }
            }
        }

        Row {
            visible: Weather.ready && root.forecast.length > 1
            width: parent.width
            topPadding: Theme.scaled(4)
            spacing: 0

            Repeater {
                model: root.forecast

                delegate: Column {
                    id: forecastDay

                    required property var modelData
                    required property int index

                    width: weatherColumn.width / 5
                    spacing: 3

                    Accessible.role: Accessible.StaticText
                    Accessible.name: I18n.formatDate(modelData.date, "dddd") + ", "
                        + modelData.hi + "° / " + modelData.lo + "°"

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: forecastDay.index === 0 ? I18n.tr("Today")
                            : I18n.formatDate(forecastDay.modelData.date, "ddd")
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        font.weight: Theme.weightSemibold
                        color: forecastDay.index === 0 ? Theme.accentText : Theme.textFaint
                    }

                    Sym {
                        anchors.horizontalCenter: parent.horizontalCenter
                        name: Weather.symbol(forecastDay.modelData.code, true)
                        size: Theme.iconMedium
                        color: Weather.glyphColor(forecastDay.modelData.code, true)
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: forecastDay.modelData.hi + "°"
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

    Rectangle {
        id: locationPrompt

        visible: !Weather.locationSet
        width: parent.width
        height: promptColumn.implicitHeight + Theme.scaled(12) * 2
        radius: Theme.cardRadius
        color: Theme.chip

        Accessible.role: Accessible.Grouping
        Accessible.name: I18n.tr("Weather needs a location")

        Sym {
            id: promptGlyph
            x: Theme.scaled(12)
            y: Theme.scaled(12)
            name: "place"
            size: Theme.iconLarge
            color: Theme.accentText
        }

        Column {
            id: promptColumn
            x: promptGlyph.x + promptGlyph.width + Theme.scaled(10)
            y: Theme.scaled(12)
            width: Math.max(0, parent.width - x - Theme.scaled(12))
            spacing: Theme.scaled(8)

            Text {
                width: parent.width
                text: I18n.tr("Add your location to see the weather here.")
                wrapMode: Text.Wrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }

            ActionButton {
                label: I18n.tr("Set location")
                hPadding: 24
                tint: Theme.accentText
                fill: Theme.accentBgSoft
                onTriggered: {
                    Settings.openWidgetSettings("weather");
                    Settings.showPanel("bar", Popouts.hostScreenName);
                }
            }
        }
    }
}
