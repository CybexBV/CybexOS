pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import "../../Common"
import "../../Common/CalendarHelpers.js" as CalendarHelpers
import "../../Common/DayHelpers.js" as DayHelpers
import "../../Common/SettingsHelpers.js" as SettingsHelpers
import ".."

// One day on its hours: events in their calendar's colour, reminders where
// they ring, and on today a line at what time it is. What has passed is
// faded. Free hours take a press too: an event there.
Item {
    id: root

    required property double dayMs
    required property double todayMs
    // Read every minute (WallClock).
    required property double nowMs
    property var events: []
    property var reminders: []
    // The event whose details are out.
    property var chosen: null
    property bool canAdd: false
    // What an empty day says.
    property string emptyText: ""
    signal opened(var event)
    signal joined(string url)
    signal removed(var reminder)
    signal picked(int minutes)

    readonly property bool today: dayMs === todayMs
    readonly property double endMs: {
        const next = new Date(dayMs);
        return new Date(next.getFullYear(), next.getMonth(), next.getDate() + 1).getTime();
    }
    readonly property real hour: Theme.scaled(42)
    readonly property real laneX: Theme.scaled(51)
    readonly property real laneWidth: width - laneX - Theme.scaled(11)
    readonly property real nowY: today ? DayHelpers.hourOf(nowMs) * hour : -1
    readonly property var spread: DayHelpers.layout(events, reminders, dayMs, endMs,
        { hour: hour, block: Theme.scaled(21), pill: Theme.scaled(24), gap: Theme.scaled(3), now: nowY })
    readonly property bool empty: spread.blocks.length === 0 && spread.pills.length === 0
    // The delegates follow their key, so a minute that passes moves what is
    // there instead of making it again.
    readonly property var blockOf: root.keyed(spread.blocks, block => root.eventKey(block.event))
    readonly property var pillOf: root.keyed(spread.pills, pill => String(pill.reminder.id))

    function eventKey(event) {
        return event.id + "@" + event.startMs;
    }

    function keyed(list, key) {
        const out = {};
        list.forEach(item => { out[key(item)] = item; });
        return out;
    }

    function clock(ms) {
        return Qt.formatTime(new Date(ms), Settings.timeFormat);
    }

    // Brings that time to a little below the top, unless it is in view as it
    // is. -1: now on today, and otherwise the first thing on the day.
    function show(minutes, animate) {
        let at = minutes / 60;
        if (minutes < 0) {
            const first = Math.min(...spread.blocks.map(block => block.top), ...spread.pills.map(pill => pill.top));
            at = today ? nowY / hour - 0.8 : Number.isFinite(first) ? first / hour : 9;
        }
        const y = at * hour - flick.contentY;
        if (minutes >= 0 && y > Theme.scaled(16) && y < flick.height - hour)
            return;
        const target = Math.max(0, Math.min(flick.contentHeight - flick.height, (at - 0.5) * hour));
        glide.stop();
        if (animate && !Theme.reducedMotion && Math.abs(target - flick.contentY) > 1) {
            glide.to = target;
            glide.start();
        } else {
            flick.contentY = target;
        }
    }

    NumberAnimation {
        id: glide
        target: flick
        property: "contentY"
        duration: Theme.calm
        easing.type: Easing.OutCubic
    }

    // What scrolls under the edges fades out there. The mask is the panel's
    // own, so nothing has to know what the glass behind it looks like.
    Item {
        id: masked
        anchors.fill: parent
        layer.enabled: GraphicsInfo.api !== GraphicsInfo.Software && GraphicsInfo.api !== GraphicsInfo.Unknown
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: mask
        }

        Flickable {
            id: flick
            objectName: "todayTimeline"
            anchors.fill: parent
            contentWidth: width
            contentHeight: sheet.height
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            clip: true

            Item {
                id: sheet
                width: flick.width
                height: 24 * root.hour + Theme.scaled(18)

                // ---- a free hour ------------------------------------------
                MouseArea {
                    id: free
                    x: root.laneX
                    y: hours.y
                    width: root.laneWidth
                    height: 24 * root.hour
                    enabled: root.canAdd
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    readonly property int slot: DayHelpers.slotAt(mouseY, root.hour)
                    onClicked: root.picked(slot)

                    Rectangle {
                        visible: free.containsMouse && !flick.moving
                        y: free.slot / 60 * root.hour + 1
                        width: parent.width
                        height: root.hour / 2 - 2
                        radius: Theme.controlRowRadius
                        color: Theme.controlTile

                        Row {
                            anchors.left: parent.left
                            anchors.leftMargin: Theme.scaled(9)
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Theme.scaled(5)

                            Sym {
                                anchors.verticalCenter: parent.verticalCenter
                                name: "add"
                                size: Theme.iconSmall
                                color: Theme.textMid
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.clock(new Date(root.dayMs).setHours(0, free.slot))
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.secondary
                                font.features: Theme.tabularNumberFeatures
                                color: Theme.textMid
                            }
                        }
                    }
                }

                Item {
                    id: hours
                    y: Theme.scaled(9)
                    width: parent.width
                    height: 24 * root.hour

                    Repeater {
                        model: 25

                        delegate: Item {
                            id: line
                            required property int index
                            y: index * root.hour
                            width: hours.width

                            Text {
                                x: Theme.scaled(13)
                                anchors.verticalCenter: parent.top
                                visible: root.nowY < 0 || Math.abs(root.nowY - line.y) > Theme.scaled(13)
                                text: root.clock(new Date(2000, 0, 1, line.index))
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.metadata
                                font.features: Theme.tabularNumberFeatures
                                color: Theme.textDim
                                Accessible.ignored: true
                            }
                            Rectangle {
                                x: root.laneX
                                width: root.laneWidth
                                height: 1
                                color: Theme.hairlineSoft
                            }
                        }
                    }

                    // ---- events -------------------------------------------
                    Repeater {
                        model: ScriptModel { values: root.spread.blocks.map(block => root.eventKey(block.event)) }

                        delegate: EventBlock {}
                    }

                    // ---- reminders ----------------------------------------
                    Repeater {
                        model: ScriptModel { values: root.spread.pills.map(pill => String(pill.reminder.id)) }

                        delegate: ReminderPill {}
                    }

                    // ---- now ----------------------------------------------
                    Item {
                        visible: root.today
                        y: Math.round(root.nowY)
                        width: parent.width
                        z: 2
                        Accessible.role: Accessible.StaticText
                        Accessible.name: I18n.format("It is %1", [nowText.text])

                        Rectangle {
                            x: nowTag.x + nowTag.width / 2
                            width: parent.width - x
                            height: 2
                            y: -1
                            color: Theme.redText
                        }
                        Rectangle {
                            id: nowTag
                            x: Theme.scaled(9)
                            anchors.verticalCenter: parent.top
                            width: nowText.implicitWidth + Theme.scaled(11)
                            height: nowText.implicitHeight + Theme.scaled(3)
                            radius: Theme.scaled(6)
                            color: Theme.redText

                            Text {
                                id: nowText
                                objectName: "todayNow"
                                anchors.centerIn: parent
                                text: root.clock(root.nowMs)
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.metadata
                                font.weight: Theme.weightBold
                                font.features: Theme.tabularNumberFeatures
                                color: SettingsHelpers.foregroundFor(Theme.redText.toString())
                                Accessible.ignored: true
                            }
                        }
                    }

                    Text {
                        visible: root.empty && root.emptyText !== ""
                        x: root.laneX
                        y: (root.today ? root.nowY : 9 * root.hour) + Theme.scaled(60)
                        width: root.laneWidth
                        horizontalAlignment: Text.AlignHCenter
                        text: root.emptyText
                        wrapMode: Text.Wrap
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.title
                        font.weight: Theme.weightSemibold
                        color: Theme.textMid
                    }
                }
            }
        }
    }

    Rectangle {
        id: mask
        anchors.fill: parent
        visible: false
        layer.enabled: masked.layer.enabled
        readonly property real edge: Theme.scaled(16) / Math.max(1, height)
        gradient: Gradient {
            GradientStop { position: 0; color: flick.atYBeginning ? "#ffffffff" : "#00ffffff" }
            GradientStop { position: mask.edge; color: "#ffffffff" }
            GradientStop { position: 1 - mask.edge; color: "#ffffffff" }
            GradientStop { position: 1; color: flick.atYEnd ? "#ffffffff" : "#00ffffff" }
        }
    }

    // What the keyboard reaches comes into view.
    function reveal(item) {
        if (!FocusModality.keyboard)
            return;
        const top = item.mapToItem(sheet, 0, 0).y;
        const room = Theme.scaled(20);
        if (top - room < flick.contentY || top + item.height + room > flick.contentY + flick.height)
            root.show(Math.max(0, top / root.hour * 60), true);
    }

    component EventBlock: Rectangle {
        id: block

        required property string modelData
        readonly property var place: root.blockOf[modelData] || null
        readonly property var event: place ? place.event : null
        readonly property bool past: event !== null && root.today && event.endMs <= root.nowMs
        readonly property bool out: event !== null && root.chosen !== null && root.eventKey(root.chosen) === modelData
        readonly property bool low: height < Theme.scaled(32)
        readonly property string meeting: event && !past ? CalendarHelpers.meetingUrl(event) : ""
        readonly property real lane: root.laneWidth * (place && place.narrow ? 0.58 : 1)
        readonly property color shade: event ? event.color : Theme.accent
        readonly property color ink: Theme.textHi
        readonly property string when: event ? root.clock(event.startMs) + "–" + root.clock(event.endMs) : ""

        objectName: "event-" + (event ? event.summary : "")
        visible: place !== null
        x: root.laneX + (place ? place.column * lane / place.columns : 0)
        y: place ? place.top + 1 : 0
        width: place ? lane / place.columns - (place.column < place.columns - 1 ? Theme.scaled(3) : 0) : 0
        height: place ? place.height : 0
        radius: Math.min(Theme.controlRowRadius, height / 2)
        opacity: past ? 0.5 : 1
        // Solid: the hour lines run behind it.
        color: Qt.tint(Theme.dark ? Qt.rgba(Theme.popBg.r, Theme.popBg.g, Theme.popBg.b, 1) : "#ffffff",
            Qt.rgba(shade.r, shade.g, shade.b, (Theme.dark ? 0.46 : 0.24) + (mouse.containsMouse ? 0.08 : 0)))
        border.width: out ? Theme.selectedBorderWidth : Theme.focusWidth(activeFocus) > 0 ? Theme.focusWidth(activeFocus) : Theme.cardEdgeWidth
        border.color: out ? Qt.tint(shade, Qt.rgba(ink.r, ink.g, ink.b, 0.4)) : activeFocus ? Theme.focusRing : Theme.cardEdge
        activeFocusOnTab: true
        onActiveFocusChanged: if (activeFocus) root.reveal(block)
        Accessible.role: Accessible.Button
        Accessible.name: event ? event.summary : ""
        Accessible.description: event ? [when, event.location, event.calendar].filter(Boolean).join(", ") : ""
        Accessible.onPressAction: root.opened(block.event)

        Keys.onPressed: key => {
            if (key.key === Qt.Key_Return || key.key === Qt.Key_Enter || key.key === Qt.Key_Space) {
                root.opened(block.event);
                key.accepted = true;
            }
        }

        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                block.forceActiveFocus();
                root.opened(block.event);
            }
        }

        Column {
            id: words
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(10)
            anchors.right: join.visible ? join.left : parent.right
            anchors.rightMargin: Theme.scaled(8)
            y: block.low ? Math.round((block.height - height) / 2) : Theme.scaled(5)

            Row {
                width: parent.width
                spacing: Theme.scaled(7)

                Text {
                    id: title
                    width: Math.min(implicitWidth, parent.width)
                    text: block.event ? block.event.summary : ""
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                    color: block.ink
                    Accessible.ignored: true
                }
                Text {
                    visible: block.low && words.width - title.width > Theme.scaled(38)
                    anchors.baseline: title.baseline
                    width: Math.min(implicitWidth, parent.width - title.width - parent.spacing)
                    text: block.event ? root.clock(block.event.startMs) : ""
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.features: Theme.tabularNumberFeatures
                    color: Qt.rgba(block.ink.r, block.ink.g, block.ink.b, 0.82)
                    Accessible.ignored: true
                }
            }

            Text {
                visible: !block.low
                width: parent.width
                text: block.event ? [block.when, block.event.calendar, /^https?:/.test(block.event.location) ? "" : block.event.location]
                    .filter(Boolean).join(" · ") : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                font.features: Theme.tabularNumberFeatures
                color: Qt.rgba(block.ink.r, block.ink.g, block.ink.b, 0.82)
                Accessible.ignored: true
            }
        }

        PanelButton {
            id: join
            visible: block.meeting !== "" && !block.low && block.width > implicitWidth * 2.2
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(8)
            y: Math.min(Theme.scaled(7), Math.round((block.height - height) / 2))
            primary: true
            glyph: "videocam"
            label: I18n.tr("Join")
            onTriggered: root.joined(block.meeting)
        }
    }

    component ReminderPill: Rectangle {
        id: pill

        required property string modelData
        readonly property var place: root.pillOf[modelData] || null
        readonly property var reminder: place ? place.reminder : null
        readonly property double due: reminder ? Number(reminder.due) * 1000 : 0
        readonly property string message: reminder && reminder.message ? reminder.message : I18n.tr("Reminder")
        readonly property real lane: root.laneWidth * (place && place.beside ? 0.42 : 1)
        // Counted from the clock itself: the minute read above may be half
        // over, and "in 16 min" would answer a "15 min" just typed.
        readonly property string when: {
            void root.nowMs;
            const left = due - Date.now();
            if (!root.today || left <= 0 || left > 4 * 3600000)
                return root.clock(due);
            const parts = DayHelpers.remaining(left);
            return parts.hours > 0 ? (parts.minutes > 0 ? I18n.format("in %1 h %2 min", [parts.hours, parts.minutes])
                : I18n.format("in %1 h", [parts.hours])) : I18n.format("in %1 min", [parts.minutes]);
        }

        objectName: "reminder-" + message
        visible: place !== null
        x: root.laneX + (place && place.beside ? root.laneWidth - width : 0)
        y: place ? place.top : 0
        z: 1
        width: Math.min(lane, bell.width + text.implicitWidth + time.implicitWidth + remove.width + Theme.scaled(27))
        height: Theme.scaled(24)
        radius: height / 2
        color: Theme.dark ? Qt.tint(Qt.rgba(Theme.popBg.r, Theme.popBg.g, Theme.popBg.b, 1), Theme.chipHover) : "#ffffff"
        border.width: Theme.cardEdgeWidth
        border.color: Theme.cardEdge
        Accessible.role: Accessible.StaticText
        Accessible.name: message + ", " + when

        Sym {
            id: bell
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            name: "notifications"
            size: Theme.iconSmall
            color: Theme.amber
        }
        Text {
            id: text
            anchors.left: bell.right
            anchors.leftMargin: Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, time.x - x - Theme.scaled(6))
            text: pill.message
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.ignored: true
        }
        Text {
            id: time
            anchors.right: remove.left
            anchors.rightMargin: Theme.scaled(3)
            anchors.verticalCenter: parent.verticalCenter
            text: pill.when
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.features: Theme.tabularNumberFeatures
            color: Theme.textMid
            Accessible.ignored: true
        }
        Rectangle {
            id: remove
            objectName: "remove-" + pill.message
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(3)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(18)
            height: width
            radius: width / 2
            color: removeMouse.containsMouse ? Theme.chipHover : "transparent"
            border.width: Theme.focusWidth(activeFocus)
            border.color: Theme.focusRing
            activeFocusOnTab: true
            onActiveFocusChanged: if (activeFocus) root.reveal(pill)
            Accessible.role: Accessible.Button
            Accessible.name: I18n.format("Cancel %1", [pill.message])
            Accessible.onPressAction: root.removed(pill.reminder)

            Keys.onPressed: key => {
                if (key.key === Qt.Key_Return || key.key === Qt.Key_Enter || key.key === Qt.Key_Space || key.key === Qt.Key_Delete) {
                    root.removed(pill.reminder);
                    key.accepted = true;
                }
            }

            Sym {
                anchors.centerIn: parent
                name: "close"
                size: Theme.iconTiny
                color: removeMouse.containsMouse ? Theme.textHi : Theme.textDim
            }
            MouseArea {
                id: removeMouse
                anchors.fill: parent
                anchors.margins: -Theme.scaled(3)
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.removed(pill.reminder)
            }
        }
    }
}
