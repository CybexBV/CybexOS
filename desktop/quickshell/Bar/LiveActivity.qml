pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AgentHelpers.js" as AgentHelpers

// What background work the menubar should report right now: recording,
// dictation, assistant turns, Software Update, upcoming reminders and timed
// stay-awake holds. One per bar. The clock pill shows it in a fixed-width
// segment (LiveActivitySegment, placed by Cluster); LiveActivityPill shows it
// on its own only when there is no clock to sit in. Reads only singletons that
// are already live, so it adds no polling of its own.
QtObject {
    id: root

    required property Bar host

    readonly property bool recordingOn: Recorder.active
    readonly property bool dictationDownload: Dictation.download === "running"
    readonly property bool dictationOn: Dictation.sessionActive || (Dictation.busy && !Assistant.listening && !Assistant.transcribing) || dictationDownload
    readonly property bool assistantWaiting: Assistant.available && Assistant.waiting && !Assistant.present
    readonly property bool assistantWorking: Assistant.available && (Assistant.busy || Assistant.sideBusy) && !Assistant.present
    readonly property bool updateRunning: Updates.runActive
    readonly property bool updateReady: !Updates.runActive && Updates.ready
    readonly property bool reminderSoon: Reminders.count > 0 && Reminders.nextDueLabel !== ""
    // The person's own Claude Code and Codex sessions, away from their window.
    readonly property var agents: Agents.summary
    readonly property bool stayAwakeTimed: SysInfo.idleInhibited && SysInfo.idleInhibitRemainingSecs > 0

    // `pulse` marks work in progress: the segment shows a small breathing dot
    // after the label rather than lighting up the whole pill.
    readonly property var activities: {
        const list = [];
        if (recordingOn) {
            list.push({
                kind: "recording",
                tone: "red",
                glyph: "radio_button_checked",
                label: Recorder.elapsedLabel !== ""
                    ? I18n.format("REC %1", [Recorder.elapsedLabel]) : I18n.tr("Recording"),
                tooltip: I18n.tr("Recording in progress · Click to stop"),
                blink: true,
                pulse: false
            });
        }
        if (dictationOn) {
            list.push({
                kind: "dictation",
                tone: "accent",
                glyph: "mic",
                label: dictationDownload
                    ? I18n.format("Voice %1%", [Math.round(Dictation.downloadProgress)])
                    : Dictation.transcribing ? I18n.tr("Transcribing")
                    : Dictation.phase === "tidying" ? I18n.tr("Polishing")
                    : I18n.tr("Listening"),
                tooltip: I18n.tr("Voice dictation active · Click to toggle"),
                blink: false,
                pulse: !dictationDownload
            });
        }
        if (assistantWaiting) {
            list.push({
                kind: "assistant-wait",
                tone: "amber",
                glyph: "priority_high",
                label: I18n.tr("Needs answer"),
                tooltip: I18n.tr("Assistant is waiting for your reply"),
                blink: false,
                pulse: false
            });
        } else if (assistantWorking) {
            const app = ((Assistant.turn && Assistant.turn.installs) || []).find(item =>
                item.state === "installing" || item.state === "removing");
            const step = app ? (app.state === "removing" ? I18n.format("Removing %1…", [app.app.name])
                : I18n.format("Installing %1…", [app.app.name]))
                : Assistant.turn && Assistant.turn.step ? String(Assistant.turn.step) : "";
            list.push({
                kind: "assistant-busy",
                tone: "accent",
                orb: AssistantOrb.Thinking,
                label: step !== "" ? step : I18n.tr("Working"),
                tooltip: step !== ""
                    ? I18n.format("Assistant: %1 · Click to open", [step])
                    : I18n.tr("Assistant is working · Click to open"),
                blink: false,
                pulse: false
            });
        } else if (Assistant.available && !Assistant.present && (Assistant.unread || Assistant.attentionConversation !== "")) {
            list.push({
                kind: "assistant-ready",
                tone: "accent",
                orb: AssistantOrb.Ready,
                label: Assistant.unread ? I18n.tr("Reply ready") : I18n.tr("Check routine"),
                tooltip: I18n.tr("Ask Cybex"),
                blink: false,
                pulse: false
            });
        }
        if (["waiting", "finished", "failed"].includes(agents.state)) {
            const session = agents.sessions[0], name = AgentHelpers.SHORT[session.agent];
            list.push({
                kind: "agent",
                tone: agents.state === "waiting" ? "amber" : agents.state === "failed" ? "red" : "accent",
                glyph: "smart_toy",
                label: agents.state === "waiting" ? I18n.format("%1 asks", [name])
                    : agents.state === "failed" ? I18n.format("%1 stopped", [name]) : I18n.format("%1 is done", [name]),
                tooltip: I18n.format("%1 · Click to open", [AgentHelpers.title(session)]),
                blink: false,
                pulse: false
            });
        }
        if (updateRunning) {
            list.push({
                kind: "update-run",
                tone: "accent",
                glyph: "deployed_code_update",
                label: Updates.runPhaseLabel !== "" ? Updates.runPhaseLabel : I18n.tr("Updating"),
                tooltip: I18n.tr("Software Update running · Click to view"),
                blink: false,
                pulse: true
            });
        } else if (updateReady) {
            list.push({
                kind: "update-ready",
                tone: "accent",
                glyph: "deployed_code_update",
                label: I18n.tr("Update ready"),
                tooltip: I18n.tr("Update ready to install · Open Software Update"),
                blink: false,
                pulse: false
            });
        }
        if (reminderSoon) {
            list.push({
                kind: "reminder",
                tone: "neutral",
                glyph: "alarm",
                label: Reminders.nextDueLabel,
                tooltip: Reminders.tooltip !== "" ? Reminders.tooltip : I18n.tr("Upcoming reminder"),
                blink: false,
                pulse: false
            });
        }
        if (stayAwakeTimed) {
            const mins = Math.max(1, Math.ceil(SysInfo.idleInhibitRemainingSecs / 60));
            list.push({
                kind: "awake",
                tone: "neutral",
                glyph: "coffee",
                label: I18n.format("%1m awake", [mins]),
                tooltip: I18n.tr("Stay awake timer active · Click to open Control Center"),
                blink: false,
                pulse: false
            });
        }
        return list;
    }

    readonly property bool active: activities.length > 0
    readonly property var current: active ? activities[0] : null
    readonly property int extraCount: Math.max(0, activities.length - 1)
    // Colour lives on the mark alone; the pill keeps the bar's own chip fill.
    readonly property color toneColor: !current ? Theme.barIcon
        : current.tone === "red" ? Theme.barRed
        : current.tone === "amber" ? Theme.barAmber
        : current.tone === "accent" ? Theme.barAccent
        : Theme.barIcon

    // `anchor` is the item a popout opened from here hangs under.
    function trigger(anchor) {
        if (current)
            open(current, anchor);
    }

    function open(activity, anchor) {
        if (activity.kind === "recording") {
            Recorder.toggle("region");
        } else if (activity.kind === "dictation") {
            Dictation.toggle();
        } else if (activity.kind === "assistant-wait" || activity.kind === "assistant-busy" || activity.kind === "assistant-ready") {
            Assistant.toggleWork(host.outputName);
        } else if (activity.kind === "agent") {
            Agents.open(agents.sessions[0].key);
        } else if (activity.kind === "update-run" || activity.kind === "update-ready") {
            Updates.show();
        } else if (activity.kind === "reminder") {
            const pos = anchor.mapToItem(host.contentItem, 0, 0);
            Popouts.toggle("reminders", "center", Qt.rect(pos.x, pos.y, anchor.width, anchor.height), host.outputName);
        } else if (activity.kind === "awake") {
            Popouts.openPanel("control", "right", undefined, host.outputName);
        }
    }
}
