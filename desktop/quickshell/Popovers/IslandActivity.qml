pragma ComponentBehavior: Bound
import QtQuick
import "../Bar" as Bar
import "../Common"
import "../Common/AgentHelpers.js" as Helpers
import "Drawer"

// Everything that is going on, in one list: the person's Claude Code and Codex
// sessions with what each is doing, and then what else is on. The island opens
// it from the marks that stand for more than one thing.
Surface {
    id: root

    required property Bar.Bar bar
    padding: Theme.px(20)
    spacing: 0
    implicitWidth: Math.min(availableWidth || Theme.px(480), Theme.px(480))

    readonly property double now: WallClock.date.getTime()
    readonly property var programs: ["claude", "codex"].filter(agent => Agents.program(agent).installed)
    readonly property var unconnected: programs.filter(agent => !Agents.program(agent).connected)
    readonly property bool nothing: programs.length === 0 && others.length === 0
    onVisibleChanged: if (visible) Agents.check()
    Component.onCompleted: if (visible) Agents.check()

    function told(session) {
        const minutes = Helpers.minutes(Helpers.stateOf(session, Agents.asks) === "working" ? session.started : session.since,
            Math.max(now, Date.now()));
        switch (Helpers.stateOf(session, Agents.asks)) {
        case "waiting": return I18n.tr("Waits for your answer");
        case "working": return line(minutes < 1 ? I18n.tr("Just started") : I18n.format("At work for %1 min", [minutes]), session.prompt);
        case "failed": return line(I18n.tr("Stopped"), session.last);
        case "finished": return line(minutes < 1 ? I18n.tr("Done just now") : I18n.format("Done %1 min ago", [minutes]), session.last);
        }
        return I18n.tr("Ready for the next question");
    }
    function line(first, rest) {
        const words = String(rest || "").replace(/\s+/g, " ").trim();
        return words ? first + " · " + words : first;
    }

    // The same things the marks beside the clock stand for.
    readonly property var others: {
        const list = [];
        const add = (on, glyph, label, note, run, detail) => {
            if (on)
                list.push({ glyph: glyph, label: label, note: note ?? "", run: run ?? null, detail: detail ?? "" });
        };
        const live = bar ? bar.liveActivity : null;
        add(Privacy.watching, "videocam", I18n.tr("Camera in use"), Privacy.watchers.join(", "));
        add(Privacy.listening, "mic", I18n.tr("Microphone in use"), Privacy.listeners.join(", "));
        for (const item of live ? live.activities : []) {
            if (item.kind !== "agent" && item.kind !== "awake")
                add(true, item.glyph ?? "assistant", item.label, item.tooltip, () => live.open(item, root));
        }
        add(Media.hasTrack && Media.playing, "music_note", Media.player ? Media.player.trackTitle : "",
            Media.player ? Media.player.trackArtist : "", () => root.page("nowplaying"));
        add(SysInfo.idleInhibitEffective, "coffee", I18n.tr("Stay awake"), SysInfo.idleInhibitStatus,
            () => SysInfo.toggleIdleInhibited(), I18n.tr("Turn off"));
        add(Notifs.dnd, "notifications_off", I18n.tr("Focus"), Notifs.dndStatus, () => Notifs.toggleDefaultDnd(), I18n.tr("Turn off"));
        add(SysInfo.nightLightEffective, "sunset", I18n.tr("Night light"), "", () => SysInfo.toggleNightLight(), I18n.tr("Turn off"));
        add(GameMode.active, "sports_esports", I18n.tr("Game mode"), "", () => GameMode.turnOff(), I18n.tr("Turn off"));
        return list;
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

                PanelCaption {
                    visible: root.programs.length > 0
                    topPadding: 0
                    text: root.programs.map(agent => Helpers.NAMES[agent]).join(" · ")
                }
                Repeater {
                    model: Agents.connected ? Agents.ordered : []
                    delegate: PanelRow {
                        id: row
                        required property var modelData
                        readonly property string doing: Helpers.stateOf(modelData, Agents.asks)
                        readonly property bool here: Agents.asks.some(ask => ask.key === modelData.key)
                        objectName: "islandSession"
                        reach: Theme.px(8)
                        brand: Helpers.BRANDS[modelData.agent]
                        label: Helpers.title(modelData)
                        note: root.told(modelData)
                        selected: doing === "waiting"
                        ticked: doing === "finished"
                        pressable: here || Agents.canOpen(modelData.key)
                        onPressed: {
                            if (here) {
                                Popouts.close();
                                Agents.unfold(root.bar.outputName, modelData.key);
                            } else {
                                Popouts.close();
                                Agents.open(modelData.key);
                            }
                        }
                        ActionButton {
                            visible: row.here
                            anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                            primary: true
                            label: I18n.tr("Answer")
                            onTriggered: row.pressed()
                        }
                        Sym {
                            visible: !row.here && row.pressable
                            anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                            name: "chevron_right"
                            size: Theme.iconMedium
                            color: Theme.textLow
                        }
                    }
                }
                PanelRow {
                    visible: Agents.connected && Agents.count === 0
                    reach: Theme.px(8)
                    glyph: "terminal"
                    tone: Theme.textLow
                    label: I18n.tr("No sessions open")
                    note: I18n.tr("Start one in a terminal and it shows up here")
                    pressable: false
                }
                PanelRow {
                    visible: Agents.program("codex").connected && !Agents.heard.codex
                    reach: Theme.px(8)
                    glyph: "info"
                    tone: Theme.textLow
                    label: I18n.tr("Codex asks for your trust once")
                    note: I18n.tr("Type /hooks in Codex and trust the ones from Cybex OS")
                    pressable: false
                }
                Repeater {
                    model: root.unconnected
                    delegate: PanelRow {
                        id: offer
                        required property string modelData
                        reach: Theme.px(8)
                        brand: Helpers.BRANDS[modelData]
                        label: I18n.format("Follow %1 here", [Helpers.NAMES[modelData]])
                        note: Agents.program(modelData).error || I18n.tr("See it work, answer it and hear when it is done")
                        pressable: false
                        ActionButton {
                            objectName: "islandConnect" + offer.modelData
                            anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                            label: I18n.tr("Connect")
                            enabled: Agents.busyWith === ""
                            onTriggered: Agents.connectTo(offer.modelData)
                        }
                    }
                }

                PanelCaption {
                    visible: root.others.length > 0
                    topPadding: root.programs.length > 0 ? Theme.px(16) : 0
                    text: I18n.tr("Also on")
                }
                Repeater {
                    model: root.others
                    delegate: PanelRow {
                        required property var modelData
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
                    visible: root.nothing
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
