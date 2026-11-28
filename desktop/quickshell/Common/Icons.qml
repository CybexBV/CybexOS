pragma Singleton
import QtQuick
import Quickshell

// Icon theme lookups, remembered. Quickshell.iconPath(name, true) asks Qt
// whether the theme has a name, and Qt answers by searching every icon
// folder: for a name it can't find, hundreds of file checks a folder. Qt
// keeps only its last hundred or so answers, and lists rebuild their rows
// many times while the shell starts, so the same names were searched again
// and again before the first frame. Answers are kept here; names without an
// icon are asked again once the installed applications change. (iconPath(name,
// fallback) checks nothing until its image loads, so its callers need no
// memory.)
Singleton {
    id: root

    // Name -> image URL ("" when the theme has no such icon), and how many
    // names it holds. No prototype, so a name such as "__proto__" is just
    // another name. Lookups only add to it, which notifies nothing: bindings
    // that look an icon up read this property, and only replacing it
    // updates them.
    property var memo: ({ names: Object.create(null), count: 0 })

    // Like Quickshell.iconPath(name, true): the icon's URL, or "". Names may
    // be missing (undefined), so the parameter has no type to coerce it.
    function path(name) {
        const key = String(name || "");
        if (key === "")
            return "";
        const memo = root.memo;
        if (key in memo.names)
            return memo.names[key];
        const url = Quickshell.iconPath(key, true);
        // Notifications bring names of their own: start afresh rather than
        // grow without end. Answers already shown stay correct.
        if (memo.count >= 2000) {
            memo.names = Object.create(null);
            memo.count = 0;
        }
        memo.names[key] = url;
        memo.count++;
        return url;
    }

    // Everything is asked again (a plugin's refreshIcons()).
    function forget(): void {
        root.memo = { names: Object.create(null), count: 0 };
    }

    // Names that had no icon and that an application's entry uses are asked
    // again: a new application brings its own. Each costs a search of every
    // folder, so other names (a notification's, say) wait for forget(). The
    // lists showing them update only if one has an icon now.
    function recheck(): void {
        const wanted = Object.create(null);
        for (const entry of DesktopEntries.applications.values)
            wanted[String(entry.icon || "")] = true;
        const old = root.memo.names;
        const names = Object.create(null);
        let count = 0;
        let found = false;
        for (const key in old) {
            let url = old[key];
            if (url === "" && key in wanted) {
                url = Quickshell.iconPath(key, true);
                found = found || url !== "";
            }
            names[key] = url;
            count++;
        }
        if (found)
            root.memo = { names: names, count: count };
    }

    // A newly installed application can bring an icon a name lacked before.
    // Entries arrive one at a time, so wait until they stop changing. Until
    // the first frame has passed, they are the ones the shell starts with,
    // which the answers so far already saw. (Qt keeps its own last hundred
    // or so answers, misses too, and nothing here can clear them: a name it
    // missed lately can stay missing until newer names push it out.)
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() { if (FirstFrame.passed) settle.restart(); }
    }

    Timer {
        id: settle
        interval: 2000
        onTriggered: root.recheck()
    }
}
