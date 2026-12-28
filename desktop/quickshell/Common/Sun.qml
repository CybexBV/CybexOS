pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "SunHelpers.js" as SunHelpers

// Whether the sun is down here, for Night light's "Sunset to sunrise". Here
// is the weather's place when one is set, otherwise the city the computer's
// time zone is named after, read from the time zone tables. Nothing is asked
// of the network. SysInfo reads this only while Night light follows the sun,
// so nothing is worked out for anyone else.
Singleton {
    id: root

    property var zonePlace: null

    readonly property var place: Weather.locationSet
        ? { lat: Number(Settings.modOpts.weather.lat), lon: Number(Settings.modOpts.weather.lon) }
        : zonePlace
    // Moves with the minute, and at once after sleep or a clock change.
    readonly property var now: SunHelpers.nightAt(WallClock.date.getTime(),
        place ? place.lat : null, place ? place.lon : null)
    readonly property bool night: now.night
    // When that changes, in the clock's format; "" where it doesn't today.
    readonly property string untilText: now.until > 0
        ? Qt.formatTime(new Date(now.until), Settings.timeFormat) : ""

    // /etc/localtime is a link into the zone files; the table beside them
    // gives each zone's coordinates.
    Process {
        running: true
        command: ["sh", "-c", "file=$(readlink -f /etc/localtime) || exit 1; "
            + "case $file in */zoneinfo/*) ;; *) exit 1 ;; esac; "
            + "awk -F '\t' -v zone=\"${file#*/zoneinfo/}\" '$3 == zone { print $2; exit }' \"${file%%/zoneinfo/*}/zoneinfo/zone.tab\""]
        stdout: StdioCollector {
            onStreamFinished: root.zonePlace = SunHelpers.coordinates(text)
        }
    }
}
