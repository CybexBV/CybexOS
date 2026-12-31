pragma Singleton
import QtQuick
import Quickshell

// Keep drafts only in memory. An app can replace the sender, contents
// or available actions under the same key. Never reuse that draft.
Singleton {
    id: root
    property var drafts: ({})
    property var pending: []
    readonly property bool canUndo: pending.length > 0

    function draftId(entry) {
        return entry?.live && entry.notif?.hasInlineReply ? entry.key + "/" + entry.revision : "";
    }
    function draft(entry) {
        return drafts[draftId(entry)] || "";
    }
    function remember(entry, text) {
        const id = draftId(entry);
        if (!id)
            return;
        const next = Object.assign({}, drafts);
        if (text)
            next[id] = text;
        else
            delete next[id];
        drafts = next;
    }
    function prune() {
        const ids = Notifs.entries.concat(pending).map(item => draftId(item));
        const next = {};
        for (const id of Object.keys(drafts)) {
            if (ids.includes(id))
                next[id] = drafts[id];
        }
        drafts = next;
    }
    Connections {
        target: Notifs
        function onEntriesChanged() { if (Object.keys(root.drafts).length) root.prune(); }
    }
    function markAll() {
        Notifs.entries = Notifs.entries.map(item => item.read || item.reminder
            ? item : Object.assign({}, item, { read: true }));
    }

    // Only send the irreversible dismissal after Undo expires. Restore
    // into the inbox, never as a second banner.
    function dismiss(items) {
        // Reminders go through their own answer protocol immediately.
        for (const item of items.filter(item => item.reminder))
            Notifs.dismiss(item);
        const messages = items.filter(item => !item.reminder);
        if (!messages.length)
            return;
        commit();
        pending = messages;
        for (const item of pending)
            Notifs.removeEntry(item.key);
        if (pending.length)
            timeout.restart();
    }
    function replace(notif, changes) {
        pending = pending.map(item => item.notif === notif ? Object.assign({}, item, changes) : item);
        prune();
    }
    function withdraw(notif) {
        if (pending.length) {
            pending = pending.filter(item => item.notif !== notif);
            prune();
        }
    }
    function commit() {
        timeout.stop();
        const removed = pending;
        pending = [];
        for (const item of removed) {
            if (item.live && item.notif)
                item.notif.dismiss();
        }
        prune();
    }
    function undo() {
        timeout.stop();
        const restored = pending.concat(Notifs.entries).sort((a, b) => b.arrived - a.arrived);
        Notifs.entries = restored;
        pending = [];
        Notifs.pruneHistory();
    }
    Timer { id: timeout; interval: 8000; onTriggered: root.commit() }
}
