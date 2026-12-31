pragma Singleton
import QtQuick
import Quickshell

// Each owner reports only operations started in this session. Keep progress
// while its page is closed, with no background scan of scheduled jobs.
Singleton {
    id: root
    readonly property bool enabled: Island.active && Settings.islandJobs
    property var tasks: []
    readonly property var lead: tasks.find(item => item.failed) ?? tasks.find(item => !item.done) ?? tasks[0] ?? null
    readonly property string note: lead ? tasks.length > 1 ? I18n.format("%1 tasks", [tasks.length])
        : lead.done || lead.failed ? lead.title + " · " + lead.detail : lead.detail : ""
    onEnabledChanged: if (!enabled) tasks = []

    function start(key, title) {
        if (!enabled)
            return;
        tasks = [{ key: key, title: title, detail: I18n.tr("Working"), fraction: -1,
            failed: false, done: false }].concat(tasks.filter(item => item.key !== key));
    }
    function follows(key) {
        return tasks.some(item => item.key === key && !item.failed && !item.done);
    }
    function progress(key, fraction, step) {
        if (!follows(key))
            return;
        const known = Number.isFinite(fraction) && fraction >= 0 && fraction <= 1;
        const detail = known ? Math.floor(fraction * 100) + "%" : step;
        tasks = tasks.map(item => item.key !== key ? item : Object.assign({}, item,
            { fraction: known ? fraction : -1, detail: detail }));
    }
    function finish(key, success) {
        if (!follows(key))
            return;
        tasks = tasks.map(item => item.key !== key ? item : Object.assign({}, item,
            { failed: !success, done: success, fraction: success ? 1 : -1,
              detail: success ? I18n.tr("Done") : I18n.tr("Failed"), until: Date.now() + 3200 }));
    }
    function remove(key) {
        tasks = tasks.filter(item => item.key !== key);
    }
    Timer {
        interval: 300
        repeat: true
        running: root.tasks.some(item => item.done)
        onTriggered: {
            const remaining = root.tasks.filter(item => !item.done || item.until > Date.now());
            if (remaining.length !== root.tasks.length)
                root.tasks = remaining;
        }
    }
}
