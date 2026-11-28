pragma Singleton
import QtQuick
import Quickshell

// Icon theme lookups, remembered. Quickshell.iconPath(name, true) asks Qt
// whether the theme has a name, and Qt answers by searching every icon
// folder: for a name it can't find, hundreds of file checks a folder. Qt
// keeps only its last hundred or so answers, and lists rebuild their rows
// many times while the shell starts, so the same names were searched again
// and again before the first frame. Answers are kept here until the
// installed applications change. (iconPath(name, fallback) checks nothing
// until its image loads, so its callers need no memory.)
Singleton {
    id: root

    // Name -> image URL, "" when the theme has no such icon. Bindings that
    // look an icon up read this property, so forgetting updates them. No
    // prototype, so a name such as "__proto__" is just another name.
    property var known: Object.create(null)
    property int count: 0

    // Like Quickshell.iconPath(name, true): the icon's URL, or "". Names may
    // be missing (undefined), so the parameter has no type to coerce it.
    function path(name) {
        const key = String(name || "");
        if (key === "")
            return "";
        const answers = root.known;
        if (key in answers)
            return answers[key];
        const url = Quickshell.iconPath(key, true);
        // Notifications bring names of their own; start afresh rather
        // than grow without end.
        if (root.count >= 2000) {
            root.forget();
            root.known[key] = url;
        } else {
            answers[key] = url;
        }
        root.count++;
        return url;
    }

    function forget(): void {
        root.known = Object.create(null);
        root.count = 0;
    }

    // A newly installed application can bring an icon a name lacked before.
    // Entries arrive one at a time while the shell starts, so wait until
    // they stop changing.
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() { settle.restart(); }
    }

    Timer {
        id: settle
        interval: 2000
        onTriggered: root.forget()
    }
}
