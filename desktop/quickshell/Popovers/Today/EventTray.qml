pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/CalendarHelpers.js" as CalendarHelpers
import ".."
import "../Drawer"

// An event's details, under the day it is on. Deleting asks first, here,
// because a guest may already have been told.
Item {
    id: root

    property var event: null
    property bool asking: false
    signal editRequested()
    signal deleteRequested(string scope)

    readonly property bool changeable: event !== null && event.readonly !== true
    readonly property string meeting: event ? CalendarHelpers.meetingUrl(event) : ""
    readonly property string link: event && meeting === "" ? CalendarHelpers.extractMeetingUrl(event) : ""

    // Whether a question was taken back.
    function dismiss(): bool {
        const was = asking;
        asking = false;
        return was;
    }

    onEventChanged: asking = false

    function clock(ms) {
        return Qt.formatTime(new Date(ms), Settings.timeFormat);
    }

    readonly property string when: {
        if (!event)
            return "";
        const start = CalendarHelpers.formatDateIso(event.startMs);
        const end = CalendarHelpers.inclusiveEndDateIso(event);
        const several = end !== "" && end !== start;
        const first = I18n.formatDate(new Date(event.startMs), several ? "ddd d MMM" : "dddd d MMMM");
        const last = several ? I18n.formatDate(CalendarHelpers.dateFromIso(end, new Date(event.endMs)), "ddd d MMM") : "";
        if (event.allDay)
            return (several ? first + " – " + last : first) + ", " + I18n.tr("all day");
        return several ? first + " " + clock(event.startMs) + " – " + last + " " + clock(event.endMs)
            : first + ", " + clock(event.startMs) + " – " + clock(event.endMs);
    }

    // A place's name goes on the first line; a link has its own button, and
    // what is long or has lines of its own a line of its own.
    readonly property string where: event && !/^https?:\/\/\S+$/.test(event.location.trim()) ? event.location.trim() : ""
    readonly property bool brief: where.length <= 32 && where.indexOf("\n") < 0

    readonly property string repeats: {
        if (!event || !event.recurring)
            return "";
        switch (CalendarHelpers.recurrenceKind(event.recurrenceRule)) {
        case "daily": return I18n.tr("Repeats daily");
        case "weekdays": return I18n.tr("Repeats on weekdays");
        case "weekly": return I18n.tr("Repeats weekly");
        case "monthly": return I18n.tr("Repeats monthly");
        case "yearly": return I18n.tr("Repeats yearly");
        default: return I18n.tr("Repeating event");
        }
    }

    readonly property string guests: {
        const list = event && event.attendees ? event.attendees : [];
        if (list.length === 0)
            return "";
        const names = list.slice(0, 3).map(guest => guest.name).join(", ");
        return list.length > 3 ? I18n.format("%1 and %2 others", [names, list.length - 3]) : names;
    }

    width: parent ? parent.width : 0
    implicitHeight: Math.max(copy.implicitHeight, actions.height) + Theme.scaled(8)

    component Detail: Text {
        width: parent ? parent.width : 0
        visible: text !== ""
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.features: Theme.tabularNumberFeatures
        color: Theme.textMid
        Accessible.role: Accessible.StaticText
        Accessible.name: text
    }

    Rectangle {
        x: Theme.scaled(5)
        y: Theme.scaled(9)
        width: Theme.scaled(11)
        height: width
        radius: Theme.scaled(3.5)
        color: root.event ? root.event.color : "transparent"
    }

    Column {
        id: copy
        x: Theme.scaled(28)
        y: Theme.scaled(4)
        width: actions.x - x - Theme.scaled(12)
        spacing: Theme.scaled(2)

        Detail {
            objectName: "todayEventTitle"
            text: root.event ? root.event.summary : ""
            font.pixelSize: Theme.typography.title
            font.weight: Theme.weightSemibold
            color: Theme.textHi
        }
        Detail {
            objectName: "todayEventWhen"
            text: [root.when, root.event ? root.event.calendar : "", root.brief ? root.where : "", root.repeats,
                root.changeable ? "" : I18n.tr("Read-only")].filter(Boolean).join(" · ")
        }
        Detail { text: root.brief ? "" : root.where }
        Detail { text: root.guests }
        Detail {
            id: about
            property bool whole: false
            text: root.event ? root.event.description.trim() : ""
            maximumLineCount: whole ? 1000 : 5
            elide: Text.ElideRight
            lineHeight: Theme.proseLineHeight
        }
        LinkText {
            visible: about.truncated || about.whole
            text: about.whole ? I18n.tr("Show less") : I18n.tr("Show all")
            font.pixelSize: Theme.typography.secondary
            onClicked: about.whole = !about.whole
        }
        Detail {
            text: Calendar.mutationError
            color: Theme.redText
        }
    }

    Column {
        id: actions
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(3)
        y: Theme.scaled(3)
        width: Math.max(buttons.width, question.width)
        spacing: Theme.scaled(6)

        Row {
            id: buttons
            visible: !root.asking
            anchors.right: parent.right
            spacing: Theme.scaled(5)

            TodayButton {
                visible: root.meeting !== "" || root.link !== ""
                primary: root.meeting !== ""
                glyph: root.meeting !== "" ? "videocam" : "link"
                label: root.meeting !== "" ? I18n.tr("Join") : I18n.tr("Open link")
                onTriggered: {
                    Popouts.close();
                    AppEnvironment.openDefault(root.meeting !== "" ? root.meeting : root.link);
                }
            }
            TodayButton {
                objectName: "todayEdit"
                visible: root.changeable
                enabled: !Calendar.mutating
                label: I18n.tr("Edit")
                onTriggered: root.editRequested()
            }
            TodayButton {
                objectName: "todayDelete"
                visible: root.changeable
                enabled: !Calendar.mutating
                danger: true
                label: I18n.tr("Delete")
                onTriggered: {
                    Calendar.clearMutationError();
                    root.asking = true;
                }
            }
            DrawerIconButton {
                width: Theme.scaled(25)
                height: width
                glyph: "open_in_new"
                glyphSize: Theme.iconSmall
                accessibleName: I18n.tr("Open in Calendar")
                onClicked: {
                    const at = root.event.startMs;
                    Popouts.close();
                    Calendar.openCalendar(at);
                }
            }
        }

        Column {
            id: question
            visible: root.asking
            anchors.right: parent.right
            spacing: Theme.scaled(6)

            Text {
                anchors.right: parent.right
                text: root.event && root.event.recurring ? I18n.tr("Delete recurring event?") : I18n.tr("Delete this event?")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                Accessible.role: Accessible.AlertMessage
                Accessible.name: text
            }

            Row {
                anchors.right: parent.right
                spacing: Theme.scaled(5)

                TodayButton {
                    visible: root.event !== null && root.event.recurring === true
                    enabled: !Calendar.mutating
                    danger: true
                    label: I18n.tr("This event")
                    onTriggered: root.deleteRequested("this")
                }
                TodayButton {
                    objectName: "todayDeleteYes"
                    enabled: !Calendar.mutating
                    danger: true
                    label: Calendar.mutating ? I18n.tr("Deleting…")
                        : root.event && root.event.recurring ? I18n.tr("All events") : I18n.tr("Delete")
                    onTriggered: root.deleteRequested("all")
                }
                TodayButton {
                    enabled: !Calendar.mutating
                    label: I18n.tr("Cancel")
                    onTriggered: root.asking = false
                }
            }
        }
    }
}
