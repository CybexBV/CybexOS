pragma Singleton
import QtQuick
import Quickshell
import "../Popovers/Drawer/ControlHelpers.js" as ControlHelpers

// What the island can keep beside its clock (Settings.islandItems): whether
// each one shows right now, its mark, its words and its colour. The island
// draws from here, and so does its picture in Settings.
Singleton {
    id: root

    readonly property int level: Math.round(Battery.percent)
    readonly property bool batteryLow: Battery.isLaptop && !Battery.pluggedIn && Battery.percent > 0
        && Battery.percent <= Settings.modOpts.batt.warnAt
    readonly property bool offline: NetworkStatus.known && !NetworkStatus.online
    readonly property int missed: Notifs.dnd ? 0 : Notifs.missed.length
    readonly property bool updatesAsk: Updates.showIndicator || Updates.working || Updates.ready
        || Updates.page === "restart" || Software.flathubBusy && (Software.flathubTask || {}).action === "update"
    // While its card is open a screenshot isn't on the shelf yet.
    readonly property bool newShot: Shelf.fresh !== "" && Shelf.fresh !== Shelf.card

    // Nothing to show on this computer, or not yet.
    readonly property var missing: ({
        batt: !Battery.isLaptop,
        assistant: !Settings.assistantConfigured,
        bt: !BluetoothState.adapter
    })
    // Has something to tell, which is when "needed" shows it.
    readonly property var telling: ({
        media: Media.hasTrack && Media.playing,
        reminders: Reminders.close,
        assistant: Assistant.available && !Assistant.present && (Assistant.waiting || Assistant.busy
            || Assistant.sideBusy || Assistant.unread || Assistant.attentionConversation !== ""),
        shelf: newShot || Shelf.placed > 0,
        notifications: missed > 0,
        updates: updatesAsk,
        vol: Audio.muted,
        wifi: offline,
        bt: BluetoothState.connected,
        batt: batteryLow,
        modes: SysInfo.idleInhibitEffective || Notifs.dnd || SysInfo.nightLightEffective || GameMode.active
    })

    function stays(id) {
        return Settings.islandChoices[id] === "always" && !missing[id];
    }
    // Allowed beside the clock at all.
    function may(id) {
        return Settings.islandChoices[id] !== "open" && !missing[id];
    }
    function shown(id) {
        return stays(id) || may(id) && telling[id] === true;
    }

    readonly property string networkGlyph: offline || !EthernetState.connected && !WifiState.connected ? "wifi_off"
        : EthernetState.connected ? "lan"
        : WifiState.signal >= 66 ? "wifi" : WifiState.signal >= 33 ? "network_wifi_2_bar" : "network_wifi_1_bar"
    readonly property var glyphs: ({
        media: "music_note",
        reminders: "alarm",
        assistant: "assistant",
        shelf: "inbox",
        notifications: missed > 0 ? "notifications_active" : "notifications",
        updates: Updates.page === "restart" ? "refresh" : "deployed_code_update",
        weather: Weather.ready || Weather.locationSet && Weather.offline
            ? Weather.symbol(Weather.code, Weather.isDay) : "cloud",
        vol: Audio.muted || Audio.volume === 0 ? "volume_off" : Audio.volume < 50 ? "volume_down" : "volume_up",
        wifi: networkGlyph,
        bt: BluetoothState.enabled ? "bluetooth" : "bluetooth_disabled",
        batt: ControlHelpers.batteryGlyph(level, Battery.charging),
        modes: SysInfo.idleInhibitEffective ? "coffee" : Notifs.dnd ? "notifications_off"
            : SysInfo.nightLightEffective ? "sunset" : "sports_esports"
    })
    readonly property var notes: ({
        notifications: missed > 0 ? String(missed) : "",
        shelf: newShot ? "" : String(Shelf.placed),
        weather: Weather.locationSet && (Weather.ready || Weather.offline) ? Weather.temperature : "",
        vol: Settings.modOpts.vol.showPct ? Audio.volume + "%" : "",
        batt: Settings.modOpts.batt.showPct || batteryLow ? level + "%" : ""
    })
    readonly property color plain: "transparent"
    readonly property color batteryTone: !batteryLow ? plain
        : level <= Settings.modOpts.batt.critAt ? Theme.barRedText : Theme.barAmber
    readonly property var tones: ({
        notifications: missed > 0 ? Island.barInk : plain,
        updates: Island.barInk,
        weather: !Weather.locationSet ? Theme.barWxRain
            : Weather.offline ? Theme.barTextDisabled : Weather.barGlyphColor(Weather.code, Weather.isDay),
        wifi: offline ? Theme.barAmber : plain,
        bt: BluetoothState.connected ? plain : Theme.barTextDisabled,
        batt: batteryTone
    })

    // The wired state is only read while someone asks for it.
    Claim {
        active: Island.active && root.may("wifi")
        onClaimed: EthernetState.acquire()
        onReleased: EthernetState.release()
    }
}
