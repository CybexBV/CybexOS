pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/CalendarHelpers.js" as CalendarHelpers
import "../../Common/Format.js" as Format
import "ControlHelpers.js" as ControlHelpers

// The Control Center's largest tile: what is playing, on its own cover, or
// today's date with the next appointment while nothing is. The cover goes
// grey while it is paused, as the menubar's does.
Item {
    id: root

    readonly property bool music: Media.hasTrack
    readonly property var player: Media.player
    readonly property bool hasCover: art.hasArt
    // What the volume beside it is filled with.
    readonly property color colour: music && hasCover ? cover.colour : Theme.accent

    Claim {
        active: root.visible && !root.music
        onClaimed: Calendar.acquire()
        onReleased: Calendar.release()
    }

    CoverColour {
        id: cover
        source: root.music && root.player ? root.player.trackArtUrl || "" : ""
        fallback: Theme.accent
    }

    component Key: Rectangle {
        id: key

        property string glyph: ""
        property string label: ""
        property bool main: false
        signal pressed()

        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        width: main ? Theme.scaled(34) : Theme.scaled(31)
        height: Theme.scaled(34)
        radius: main ? width / 2 : Theme.controlRowRadius
        color: main ? "#ffffff" : keyMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.16) : "transparent"
        opacity: enabled ? 1 : 0.4
        scale: keyMouse.pressed && !Theme.reducedMotion ? 0.94 : 1
        activeFocusOnTab: enabled
        border.width: Theme.focusWidth(activeFocus)
        border.color: main ? "#22143a" : "#ffffff"
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: key.pressed()

        Behavior on scale {
            NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                key.pressed();
                event.accepted = true;
            }
        }

        Sym {
            anchors.centerIn: parent
            name: key.glyph
            blend: key.main
            size: Theme.scaled(17, Theme.typeScale)
            color: key.main ? "#22143a" : "#ffffff"
        }

        ControlTip {
            text: key.label
            wanted: keyMouse.containsMouse
        }

        MouseArea {
            id: keyMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                key.forceActiveFocus();
                key.pressed();
            }
        }
    }

    component Line: Text {
        width: parent ? parent.width : 0
        visible: text !== ""
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: Theme.textMid
        Accessible.ignored: true
    }

    // ---- playing ----------------------------------------------------------
    Item {
        id: playing
        anchors.fill: parent
        visible: root.music
        Accessible.role: Accessible.Grouping
        Accessible.name: [title.text, artist.text].filter(Boolean).join(", ")

        // Without a cover: the dusk the player's own mark stands in.
        Rectangle {
            anchors.fill: parent
            radius: Theme.controlTileRadius
            visible: !root.hasCover
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.tint("#2c2a45", Theme.accentAlpha(0.34)) }
                GradientStop { position: 1; color: "#14121f" }
            }
        }

        MediaArt {
            id: art
            anchors.fill: parent
            radius: Theme.controlTileRadius
            player: root.player
            tile: false
            markSize: 0
            dimmed: !Media.playing
        }

        MediaArt {
            visible: !root.hasCover
            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.round(parent.height * 0.17)
            width: Theme.scaled(48)
            height: Theme.scaled(48)
            player: root.player
            markOnly: true
            tile: false
            markColor: "#ffffff"
        }

        // The foot is always dark enough for what is written on it.
        Rectangle {
            anchors.fill: parent
            radius: Theme.controlTileRadius
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.rgba(0.04, 0.02, 0.09, 0.10) }
                GradientStop { position: 0.28; color: Qt.rgba(0.04, 0.02, 0.09, 0.10) }
                GradientStop { position: 0.74; color: Qt.rgba(0.04, 0.02, 0.09, 0.76) }
                GradientStop { position: 1; color: Qt.rgba(0.04, 0.02, 0.09, 0.84) }
            }
        }

        // The player's window is behind its cover.
        MouseArea {
            anchors.fill: parent
            enabled: Media.canShow(root.player)
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: {
                const player = root.player;
                Popouts.close();
                Media.show(player);
            }
        }

        MediaArt {
            visible: root.hasCover
            x: Theme.scaled(10)
            y: Theme.scaled(10)
            width: Theme.scaled(22)
            height: Theme.scaled(22)
            player: root.player
            markOnly: true
            tile: false
            markColor: "#ffffff"
        }

        Column {
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(12)
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(12)
            anchors.bottom: transport.top
            anchors.bottomMargin: Theme.scaled(6)
            spacing: 1

            Text {
                id: title
                width: parent.width
                text: root.player ? root.player.trackTitle || "" : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.title
                font.weight: Theme.weightSemibold
                color: "#ffffff"
                Accessible.ignored: true
            }

            Text {
                id: artist
                width: parent.width
                visible: text !== ""
                text: root.player ? root.player.trackArtist || root.player.identity || "" : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Qt.rgba(1, 1, 1, 0.84)
                Accessible.ignored: true
            }
        }

        Row {
            id: transport
            x: Theme.scaled(7)
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.scaled(11)
            height: Theme.scaled(34)
            spacing: Theme.scaled(2)

            Key {
                glyph: "skip_previous"
                label: I18n.tr("Previous track")
                enabled: root.player !== null && root.player.canGoPrevious
                onPressed: root.player.previous()
            }
            Key {
                objectName: "controlPlay"
                main: true
                glyph: Media.playing ? "pause" : "play_arrow"
                label: Media.playing ? I18n.tr("Pause") : I18n.tr("Play")
                onPressed: root.player.togglePlaying()
            }
            Key {
                glyph: "skip_next"
                label: I18n.tr("Next track")
                enabled: root.player !== null && root.player.canGoNext
                onPressed: root.player.next()
            }
        }

        Text {
            visible: Media.length > 0 && parent.width > Theme.scaled(150)
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(11)
            anchors.verticalCenter: transport.verticalCenter
            text: Format.mmss(Media.position)
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightMedium
            font.features: Theme.tabularNumberFeatures
            color: Qt.rgba(1, 1, 1, 0.88)
        }

        // How far along it is, on the tile's own edge; a press goes there.
        Item {
            id: progress
            visible: Media.length > 0
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 3
            clip: true

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: playing.height
                radius: Theme.controlTileRadius
                color: Qt.rgba(1, 1, 1, 0.22)
            }

            Item {
                width: Math.round(parent.width * Media.progress)
                height: parent.height
                clip: true

                Rectangle {
                    anchors.bottom: parent.bottom
                    width: playing.width
                    height: playing.height
                    radius: Theme.controlTileRadius
                    color: "#ffffff"
                }
            }
        }

        MouseArea {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Theme.scaled(10)
            enabled: root.player !== null && root.player.canSeek && Media.length > 0
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: mouse => Media.seek(mouse.x / width * Media.length)
        }
    }

    // ---- nothing playing ----------------------------------------------------
    Rectangle {
        id: today

        readonly property double nowMs: WallClock.date.getTime()
        readonly property var event: ControlHelpers.nextEvent(Calendar.events, nowMs,
            CalendarHelpers.localDayStartMs(nowMs) + 2 * 86400000)
        readonly property bool onNow: event !== null && event.startMs <= nowMs
        readonly property bool tomorrow: event !== null
            && CalendarHelpers.localDayStartMs(event.startMs) !== CalendarHelpers.localDayStartMs(nowMs)
        function clock(ms) {
            return Qt.formatTime(new Date(ms), Settings.timeFormat);
        }
        readonly property string whenLine: event === null ? ""
            : onNow ? I18n.format("Until %1", [clock(event.endMs)])
            : tomorrow ? I18n.format("Tomorrow at %1", [clock(event.startMs)])
            : I18n.format("Next, at %1", [clock(event.startMs)])
        readonly property string moreLine: {
            if (event === null)
                return "";
            const parts = [];
            const minutes = Math.round((event.startMs - nowMs) / 60000);
            if (!onNow && !tomorrow)
                parts.push(minutes < 60 ? I18n.format("In %1 min", [minutes])
                    : minutes % 60 === 0 ? I18n.format("In %1 h", [minutes / 60])
                    : I18n.format("In %1 h %2 min", [Math.floor(minutes / 60), minutes % 60]));
            if (event.location && !/^https?:/.test(event.location))
                parts.push(event.location);
            return parts.join(" · ");
        }
        // Said only where a calendar was read; without one the date is enough.
        readonly property bool free: event === null && Calendar.enabled && Calendar.ready
            && Calendar.available && Calendar.calendars.length > 0

        anchors.fill: parent
        visible: !root.music
        radius: Theme.controlTileRadius
        color: todayMouse.containsMouse ? Theme.controlTileHover : Theme.controlTile
        border.width: activeFocus ? Theme.focusWidth(true) : Theme.cardEdgeWidth
        border.color: Theme.focusWidth(activeFocus) > 0 ? Theme.focusRing : Theme.cardEdge
        activeFocusOnTab: visible
        Accessible.role: Accessible.Button
        Accessible.name: I18n.tr("Open the calendar")
        Accessible.description: [dayName.text, eventWhen.text, eventTitle.text, eventMore.text].filter(Boolean).join(", ")
        Accessible.onPressAction: openCalendar()

        function openCalendar() {
            Popouts.openPanel("calendar");
        }

        Behavior on color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                today.openCalendar();
                event.accepted = true;
            }
        }

        Row {
            x: Theme.scaled(13)
            y: Theme.scaled(8)
            spacing: Theme.scaled(7)

            Text {
                id: dayNumber
                text: WallClock.date.getDate()
                font.family: Theme.fontMenu
                font.pixelSize: Theme.fontDayNumber
                font.weight: Theme.weightRegular
                font.letterSpacing: -2
                color: Theme.textHi
            }

            Text {
                id: dayName
                anchors.baseline: dayNumber.baseline
                text: I18n.dateLocale.toString(WallClock.date, "dddd")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.redText
            }
        }

        Column {
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(13)
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(11)
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.scaled(11)
            spacing: 1

            Line {
                id: eventWhen
                text: today.whenLine
            }
            Line {
                id: eventTitle
                text: today.event !== null ? today.event.summary || I18n.tr("Appointment")
                    : today.free ? I18n.tr("Nothing planned")
                    : I18n.dateLocale.toString(WallClock.date, "MMMM yyyy")
                font.pixelSize: Theme.typography.title
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }
            Line {
                id: eventMore
                text: today.event !== null ? today.moreLine
                    : today.free ? I18n.tr("Today and tomorrow are free") : ""
            }
        }

        MouseArea {
            id: todayMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                today.forceActiveFocus();
                today.openCalendar();
            }
        }
    }
}
