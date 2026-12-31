pragma ComponentBehavior: Bound
import QtQuick
import "../Bar" as Bar
import "../Common"
import "Drawer"

// Everything that is on, in one list with a way to open it or turn it off. The
// island opens it from "+2" and from the marks of the camera and microphone.
Surface {
    id: root

    required property Bar.Bar bar
    padding: Theme.px(20)
    spacing: 0
    implicitWidth: Math.min(availableWidth || Theme.px(480), Theme.px(480))

    // The same things the marks beside the clock stand for.
    readonly property var items: {
        const list = [];
        const add = (on, glyph, label, note, run, detail) => {
            if (on)
                list.push({ glyph: glyph, label: label, note: note ?? "", run: run ?? null, detail: detail ?? "" });
        };
        const meeting = IslandAgenda.meeting;
        if (meeting) {
            const start = Qt.formatDateTime(new Date(meeting.startMs), Settings.timeFormat);
            const end = Qt.formatDateTime(new Date(meeting.endMs), Settings.timeFormat);
            const location = Privacy.masking || !meeting.location ? "" : " · " + meeting.location;
            add(true, "event", IslandAgenda.title, start + " – " + end + location,
                () => root.page("calendar"), IslandAgenda.when);
            add(!!IslandAgenda.url, "videocam", I18n.tr("Join"), "", () => IslandAgenda.join());
            add(true, "close", I18n.tr("Dismiss countdown"), "", () => IslandAgenda.dismiss());
        }
        for (const task of IslandJobs.tasks) {
            add(true, task.failed ? "warning" : task.done ? "check" : "download", task.title, task.detail,
                () => root.openJob(task.key), I18n.tr("Open"));
            add(task.failed, "close", I18n.tr("Dismiss"), task.title, () => IslandJobs.remove(task.key));
        }
        const live = bar ? bar.liveActivity : null;
        add(Privacy.sharing || Privacy.masking, "security", Privacy.sharing ? I18n.tr("Sharing your screen")
            : I18n.tr("Private details hidden"), I18n.tr("Privacy settings"),
            () => Settings.showPanel("bar", bar.outputName, "islandPrivacy"));
        add(Privacy.watching, "videocam", I18n.tr("Camera in use"), Privacy.watchers.join(", "));
        add(Privacy.listening || Privacy.muted, Privacy.muted ? "mic_off" : "mic",
            Privacy.muted ? I18n.tr("Muted") : I18n.tr("Microphone in use"), Privacy.listeners.join(", "),
            () => Privacy.toggleMute(), Privacy.muted ? I18n.tr("Unmute microphone") : I18n.tr("Mute microphone"));
        for (const item of live ? live.activities : []) {
            if (item.kind !== "awake")
                add(true, item.glyph ?? "assistant", item.label, item.tooltip, () => live.open(item, root));
        }
        add(Media.hasTrack && Media.playing, "music_note", Media.player ? Media.player.trackTitle : "",
            Media.player ? Media.player.trackArtist : "", () => root.page("media"));
        add(IslandItems.offline, "wifi_off", I18n.tr("No internet connection"), "", () => root.page("wifi"));
        add(IslandItems.batteryLow, IslandItems.glyphs.batt, I18n.tr("Battery"), IslandItems.level + "%", () => root.page("battery"));
        add(IslandItems.missed > 0, "notifications_active", I18n.tr("Notifications"), String(IslandItems.missed),
            () => root.page("notifications"));
        add(IslandItems.telling.shelf, "inbox", I18n.tr("Shelf"), IslandItems.notes.shelf, () => root.page("shelf"));
        add(IslandItems.telling.bt, "bluetooth", I18n.tr("Bluetooth connected"), "", () => root.page("bluetooth"));
        add(Audio.muted, "volume_off", I18n.tr("Volume"), "", () => Audio.toggleMuted(), I18n.tr("Unmute"));
        add(SysInfo.idleInhibitEffective, "coffee", I18n.tr("Stay awake"), SysInfo.idleInhibitStatus,
            () => SysInfo.toggleIdleInhibited(), I18n.tr("Turn off"));
        add(Notifs.dnd, "notifications_off", I18n.tr("Focus"), Notifs.dndStatus, () => Notifs.toggleDefaultDnd(), I18n.tr("Turn off"));
        add(SysInfo.nightLightEffective, "sunset", I18n.tr("Night light"), "", () => SysInfo.toggleNightLight(), I18n.tr("Turn off"));
        add(GameMode.active, "sports_esports", I18n.tr("Game mode"), "", () => GameMode.turnOff(), I18n.tr("Turn off"));
        return list;
    }
    function openJob(key) {
        if (key === "shelf") {
            page("shelf");
            return;
        }
        Popouts.close();
        if (key === "backup")
            Settings.showPanel("backup", bar.outputName, "", "backups");
        else
            Software.show();
    }
    function page(name) {
        Popouts.openPanel(name, "center", undefined, bar.outputName);
    }

    Item {
        width: parent.width
        height: Math.min(content.implicitHeight, Math.max(1, root.availableHeight - 2 * root.padding))

        Flickable {
            id: scroll
            anchors.fill: parent
            contentHeight: content.implicitHeight
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            clip: interactive

            Column {
                id: content
                width: scroll.width

                Repeater {
                    model: root.items
                    delegate: PanelRow {
                        required property var modelData
                        required property int index
                        objectName: "activityItem" + index
                        reach: Theme.px(8)
                        glyph: modelData.glyph
                        label: modelData.label
                        note: modelData.note
                        detail: modelData.detail
                        pressable: modelData.run !== null
                        onPressed: modelData.run()
                    }
                }
                DrawerEmptyState {
                    visible: root.items.length === 0
                    glyph: "check"
                    title: I18n.tr("All quiet")
                    detail: I18n.tr("What is on, playing or being recorded shows up here.")
                }
            }
        }
        ScrollChrome {
            anchors.fill: parent
            target: scroll
            edgeColor: root.surfaceColor
        }
    }
}
