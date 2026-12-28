pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import ".."

// The choices behind a switch's chevron: how long Focus or Stay awake lasts,
// and when Night light is on and how warm. Choosing one turns the switch on.
Column {
    id: root

    // "focus", "night" or "awake".
    required property string kind

    width: parent ? parent.width : 0
    topPadding: Theme.scaled(4)
    bottomPadding: Theme.scaled(kind === "focus" ? 0 : 4)
    spacing: Theme.scaled(4)

    // Focus is kept as the moment it ends: on the hour in the evening or the
    // morning it was asked for until then, otherwise for an hour.
    readonly property string focusMode: {
        if (!Notifs.dnd)
            return "";
        const until = Settings.notifDndUntilMs;
        if (until <= 0)
            return "always";
        const end = new Date(until);
        return until % 3600000 === 0 && (end.getHours() === 18 || end.getHours() === 8) ? "evening"
            : until - WallClock.date.getTime() <= 3660000 ? "1h" : "";
    }

    SegmentedChoice {
        x: Theme.scaled(4)
        width: parent.width - 2 * x
        visible: root.kind === "focus"
        accessibleName: I18n.tr("Focus")
        current: root.focusMode
        model: [
            { value: "1h", label: I18n.tr("For 1 hour") },
            { value: "evening", label: WallClock.date.getHours() < 17
                ? I18n.tr("Until this evening") : I18n.tr("Until tomorrow") },
            { value: "always", label: I18n.tr("Until I turn it off") }
        ]
        onChosen: value => Notifs.setDndMode(value)
    }

    SegmentedChoice {
        x: Theme.scaled(4)
        width: parent.width - 2 * x
        visible: root.kind === "awake"
        accessibleName: I18n.tr("Stay awake")
        current: SysInfo.idleInhibitMode
        model: [
            { value: "30m", label: I18n.tr("For 30 minutes") },
            { value: "2h", label: I18n.tr("For 2 hours") },
            { value: "always", label: I18n.tr("Until I turn it off") }
        ]
        onChosen: value => SysInfo.setIdleInhibitMode(value)
    }

    SegmentedChoice {
        x: Theme.scaled(4)
        width: parent.width - 2 * x
        visible: root.kind === "night"
        accessibleName: I18n.tr("Night light")
        current: SysInfo.nightLight ? Settings.nightLightSchedule : ""
        model: [
            { value: "sunset", label: I18n.tr("Sunset to sunrise") },
            { value: "always", label: I18n.tr("Always") }
        ]
        onChosen: value => {
            Settings.set("nightLightSchedule", value);
            SysInfo.setNightLight(true);
        }
    }

    // Kelvin runs from cool to warm, so the slider runs the other way: right
    // is warmer.
    Item {
        visible: root.kind === "night"
        width: parent.width
        height: Theme.scaled(36)

        Sym {
            id: cool
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            name: "light_mode"
            size: Theme.iconMedium
            color: Theme.textMid
        }

        ThinSlider {
            anchors.left: cool.right
            anchors.right: warm.left
            anchors.leftMargin: Theme.scaled(10)
            anchors.rightMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            value: (4500 - Settings.warmth) / 2600
            step: 100 / 2600
            fill: "#ffb765"
            accessibleName: I18n.tr("Warmth")
            onMoved: value => Settings.set("warmth", Math.round((4500 - value * 2600) / 50) * 50)
        }

        Sym {
            id: warm
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            name: "sunset"
            size: Theme.iconMedium
            color: Theme.textMid
        }
    }

    TrayFoot {
        visible: root.kind === "focus"
        linkText: I18n.tr("Choose apps")
        onLinkClicked: Settings.showPanel("notifications", Popouts.hostScreenName)

        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            elide: Text.ElideRight
            text: I18n.tr("Silences notifications")
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
        }
    }
}
