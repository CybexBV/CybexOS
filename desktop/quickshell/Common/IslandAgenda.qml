pragma Singleton
import QtQuick
import Quickshell
import "IslandHelpers.js" as Helpers
import "CalendarHelpers.js" as Events

Singleton {
    id: root
    property var dismissed: []
    readonly property double now: WallClock.date.getTime()
    readonly property var meeting: Calendar.followToday && !Calendar.fetchError
        ? Helpers.nextEvent(Calendar.todayEvents.filter(event => !Events.isHabit(event)), now,
            Settings.islandEventMinutes, dismissed) : null
    readonly property int minutes: meeting ? Math.ceil((meeting.startMs - now) / 60000) : 0
    readonly property string title: Privacy.masking ? I18n.tr("Next event") : meeting?.summary ?? ""
    readonly property string when: minutes <= 0 ? I18n.tr("Now") : I18n.format("%1 min", [minutes])
    readonly property string note: meeting ? title + " · " + when : ""
    readonly property string url: meeting && !Privacy.masking && minutes <= 5 ? Events.extractMeetingUrl(meeting) : ""
    function dismiss() {
        if (meeting)
            dismissed = dismissed.slice(-63).concat([Helpers.eventKey(meeting)]);
    }
    function join() {
        if (url !== "") {
            const link = url;
            Popouts.close();
            AppEnvironment.openDefault(link);
        }
    }
}
