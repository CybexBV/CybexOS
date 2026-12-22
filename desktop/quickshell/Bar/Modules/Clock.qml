import QtQuick
import Quickshell
import ".."
import "../../Common"

// The clock, and the date when there is room for it. Its transparent-resting
// pill is the calendar's independent pointer target.
BarModule {
    id: root

    moduleId: "clock"
    spacing: 0
    // Measure the configured date even while compact. `showDate` includes the
    // compact state and would otherwise erase the saving needed to restore it.
    detailSaving: Settings.modOpts.clock.showDate
        ? clockDate.implicitWidth + dateSeparator.width : 0

    // Named once: the date and the space before it are one decision, and binding
    // the spacer to the date's `visible` would make it depend on effective
    // visibility rather than on the thing that actually decides.
    readonly property bool showDate: Settings.modOpts.clock.showDate && !compact

    // Minute precision reads WallClock (CLOCK_REALTIME timerfd + logind
    // resume), so waking from sleep or an NTP clock step updates the menubar
    // immediately instead of waiting out a paused monotonic QTimer. Seconds
    // precision runs a SystemClock only while enabled and resyncs it on wake.
    readonly property bool showSeconds: Settings.modOpts.clock.seconds
    readonly property date currentDate: showSeconds ? secondsClock.date : WallClock.date

    SystemClock {
        id: secondsClock
        precision: SystemClock.Seconds
        enabled: root.showSeconds
    }

    Connections {
        target: WallClock

        function onJumped() {
            if (root.showSeconds)
                WallClock.resync(secondsClock);
        }
    }

    BarChip {
        id: chip

        host: root.host
        shape: root.inPill ? "inner" : "pill"
        panelName: "calendar"
        isle: root.isle
        anchorItem: root.groupAnchor ?? chip
        spacing: 0
        tooltip: I18n.tr("Calendar")

        RollingText {
            anchors.verticalCenter: parent.verticalCenter
            way: 1
            length: Theme.calm
            animateChange: !Settings.modOpts.clock.seconds && !WallClock.snapping
            text: Qt.formatDateTime(root.currentDate, Settings.clock24
                ? (Settings.modOpts.clock.seconds ? "HH:mm:ss" : "HH:mm")
                : (Settings.modOpts.clock.seconds ? "h:mm:ss AP" : "h:mm AP"))
            // The time is an instrument reading: Geist Mono, per the
            // edge-drawer design's numeric face.
            font.family: Theme.fontNumeric
            font.pixelSize: Theme.typography.bar
            font.weight: Theme.weightBold
            font.letterSpacing: 0.3
            font.features: Theme.tabularNumberFeatures
            color: Theme.barTextHi
        }

        Divider {
            id: dateSeparator
            kind: "space"
            visible: root.showDate
        }

        Text {
            id: clockDate
            visible: root.showDate
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.formatDate(root.currentDate, Settings.modOpts.clock.dateFormat)
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.bar
            font.weight: Theme.weightSemibold
            font.features: Theme.tabularNumberFeatures
            color: Theme.barTextMid
        }
    }
}
