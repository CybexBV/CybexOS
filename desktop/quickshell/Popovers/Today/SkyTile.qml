pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/WeatherHelpers.js" as WeatherHelpers

// The weather as a piece of sky: what it is, what changes, and the next
// hours. It moves as the weather does while Optical effects are on. A press
// opens the forecast under the day. Without a place it is a quiet tile that
// asks for one.
Rectangle {
    id: root

    property bool open: false
    signal pressed()

    readonly property bool placed: Weather.locationSet
    readonly property bool ready: placed && Weather.ready
    readonly property var today: Weather.days.length > 0 ? Weather.days[0] : null
    readonly property var turn: WeatherHelpers.turn(Weather.hours)
    readonly property var sky: WeatherHelpers.skyColours(ready ? Weather.code : 3, ready ? Weather.isDay : !Theme.dark)
    readonly property color ink: placed ? "#ffffff" : Theme.textHi
    readonly property color inkQuiet: placed ? Qt.rgba(1, 1, 1, 0.92) : Theme.textMid
    readonly property bool lively: Theme.opticalEffects && root.visible && root.ready
        && GraphicsInfo.api !== GraphicsInfo.Software && GraphicsInfo.api !== GraphicsInfo.Unknown

    function hourText(hour) {
        return WeatherHelpers.hourLabel(hour, Settings.clock24);
    }

    readonly property string headline: {
        if (!placed)
            return I18n.tr("The weather here");
        if (!ready)
            return Weather.offline ? I18n.tr("Offline") : I18n.tr("Loading…");
        const at = turn.index >= 0 ? hourText(Weather.hours[turn.index].hour) : "";
        switch (turn.kind) {
        case "until": return turn.snow ? I18n.format("Snow until %1", [at]) : I18n.format("Rain until %1", [at]);
        case "from": return turn.snow ? I18n.format("Snow from %1", [at]) : I18n.format("Rain from %1", [at]);
        }
        return Weather.condition;
    }
    readonly property string detail: {
        if (!placed)
            return I18n.tr("Choose a place to see it.");
        if (!ready)
            return Weather.offline ? I18n.tr("The forecast loads once you are online.") : "";
        const most = today ? I18n.format("%1° at most", [today.hi]) : "";
        return turn.kind === "until"
            ? [Weather.describe(Weather.hours[turn.index].code), most].filter(Boolean).join(", ") : most;
    }

    implicitHeight: Theme.scaled(136)
    radius: Theme.controlTileRadius
    color: Theme.controlTile
    gradient: placed ? air : null
    activeFocusOnTab: true
    Accessible.role: Accessible.ButtonMenu
    Accessible.name: ready ? I18n.format("%1°, %2", [Weather.temp, headline]) : headline
    Accessible.description: [detail, place.text].filter(Boolean).join(", ")
    Accessible.onPressAction: root.pressed()

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.pressed();
            event.accepted = true;
        }
    }

    Loader {
        anchors.fill: parent
        active: root.lively
        sourceComponent: ShaderEffect {
            id: shader
            readonly property vector2d u_size: Qt.vector2d(width, height)
            property real u_time: 0
            readonly property real u_kind: WeatherHelpers.skyKind(Weather.code)
            readonly property real u_isDay: Weather.isDay ? 1 : 0
            readonly property real u_radius: root.radius

            fragmentShader: Qt.resolvedUrl("../../Shaders/weather_sky.frag.qsb")

            UniformAnimator {
                target: shader
                uniform: "u_time"
                from: 0
                to: 62.83185
                duration: Theme.seconds(62.832)
                loops: Animation.Infinite
                running: root.lively
            }
        }
    }

    Gradient {
        id: air
        GradientStop { position: 0; color: root.sky[0] }
        GradientStop { position: 0.6; color: root.sky[1] }
        GradientStop { position: 1; color: root.sky[2] }
    }

    component Line: Text {
        width: parent ? parent.width : 0
        visible: text !== ""
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: root.inkQuiet
        Accessible.ignored: true
    }

    Sym {
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(13)
        y: Theme.scaled(13)
        name: root.ready ? Weather.symbol(Weather.code, Weather.isDay) : root.placed && Weather.offline ? "cloud_off" : "cloud"
        size: Theme.scaled(28, Theme.typeScale)
        color: root.placed ? root.ink : root.inkQuiet
    }

    Column {
        id: now
        x: Theme.scaled(13)
        y: Theme.scaled(root.ready ? 7 : 13)
        width: parent.width - 2 * x

        Text {
            visible: root.ready
            text: Weather.temp + "°"
            font.family: Theme.fontMenu
            font.pixelSize: Theme.fontDayNumber
            font.weight: Theme.weightRegular
            font.letterSpacing: -2
            color: "#ffffff"
            Accessible.ignored: true
        }

        Line {
            objectName: "todaySkyHeadline"
            text: root.headline
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: root.ink
            // Beside the mark, where there is no large number above it.
            rightPadding: root.ready ? 0 : Theme.scaled(30)
        }

        Line {
            text: root.detail
            wrapMode: root.ready ? Text.NoWrap : Text.Wrap
            maximumLineCount: root.ready ? 1 : 3
        }
    }

    // The next hours, where the day beside it leaves room for them.
    Row {
        id: hours
        readonly property real above: now.y + now.height
        x: Theme.scaled(8)
        width: parent.width - 2 * x
        y: Math.round((above + foot.y - height) / 2)
        visible: root.ready && Weather.hours.length > 5 && foot.y - above > height + Theme.scaled(10)

        Repeater {
            model: 5

            delegate: Column {
                id: hour
                required property int index
                readonly property var entry: Weather.hours[index + 1] || null

                width: hours.width / 5
                Accessible.ignored: true

                Line {
                    horizontalAlignment: Text.AlignHCenter
                    text: hour.entry ? hour.entry.temp + "°" : ""
                    font.weight: Theme.weightSemibold
                    font.features: Theme.tabularNumberFeatures
                    color: "#ffffff"
                }
                Line {
                    horizontalAlignment: Text.AlignHCenter
                    text: hour.entry ? root.hourText(hour.entry.hour) : ""
                    font.pixelSize: Theme.typography.metadata
                    font.features: Theme.tabularNumberFeatures
                }
            }
        }
    }

    Item {
        id: foot
        x: Theme.scaled(13)
        width: parent.width - 2 * x
        height: place.implicitHeight
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(9)

        Line {
            id: place
            anchors.left: parent.left
            anchors.right: chevron.left
            anchors.rightMargin: Theme.scaled(4)
            width: undefined
            text: !root.placed ? "" : !root.ready ? Weather.place
                : [Weather.place, I18n.format("feels like %1°", [Weather.feels])].filter(Boolean).join(" · ")
        }

        Sym {
            id: chevron
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            name: root.open ? "expand_less" : "expand_more"
            blend: true
            size: Theme.iconMedium
            color: root.inkQuiet
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: parent.radius
        color: !mouse.containsMouse ? "transparent" : root.placed ? Qt.rgba(1, 1, 1, 0.07) : Theme.hoverFill
        border.width: root.open ? Theme.selectedBorderWidth : Theme.focusWidth(root.activeFocus) > 0 ? Theme.focusWidth(root.activeFocus)
            : root.placed ? 0 : Theme.cardEdgeWidth
        border.color: root.placed ? "#ffffff" : root.open ? Theme.selectedMark : root.activeFocus ? Theme.focusRing : Theme.cardEdge
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.pressed();
        }
    }
}
