pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import "../Common"
import "../Common/SettingsGuide.js" as Guide

// Show in Settings (docs/assistant.md): while Settings.guideKey names a row,
// a focus ring marks that row on its page. Ask Cybex's settings_show starts
// a guide (Settings.showGuide); it ends when the person changes that
// setting, leaves the page, closes Settings or Settings.guideTimeout passes,
// and here when the row goes away.
//
// The page scrolls the row into view itself (SettingsPage.revealHighlight,
// from the highlightKey the guide sets). The ring settles onto the row once,
// with a soft halo that fades, then holds still: nothing animates or redraws
// until something moves the row. Reduced motion draws it in place at once.
// For a keyboard user the row's first control takes focus, so the setting
// is one key away and a screen reader reads it.
//
// The layer lies over the whole Settings view, under its palette and the
// review sheet; for a row in a dialog it moves to the window's popup overlay,
// above the dialog.
Item {
    id: root

    // The Settings view this guide belongs to: where rows are looked for.
    required property Item view
    readonly property bool motion: !Theme.reducedMotion && !Activity.idle
    readonly property Item overlay: Controls.Overlay.overlay
    // Air between the row's edge and the ring, and how far past the page's
    // sides the ring may draw (the row's wash reaches past them too).
    readonly property int pad: Theme.scaled(4)
    readonly property int bleed: Theme.scaled(8)

    // The row being marked, the page it scrolls in, and the ring's frame.
    property Item row: null
    property Item page: null
    readonly property SettingsPage scrolling: page as SettingsPage
    property var ring: null
    property var viewport: null
    // The ring is on screen, or on its way out.
    property bool shown: false
    property bool leaving: false
    // The row is in view: scrolled away, the ring waits unseen.
    property bool inView: true
    property int tries: 0
    property var lastRect: null
    // The row's control a keyboard user was moved to, if any.
    property Item focusedControl: null

    parent: row && inOverlay(row) ? overlay : view
    anchors.fill: parent
    z: parent === overlay ? 1000 : 0

    function inOverlay(item) {
        for (let node = item; node; node = node.parent) {
            if (node === overlay)
                return true;
        }
        return false;
    }

    // Depth-first over the visible tree, as SettingsPage.rowForKey, but
    // across the whole window: a row may sit in a widget's dialog.
    function findRow(item, key) {
        if (!item || !item.visible || item === root)
            return null;
        if ((item.settingKey !== undefined && item.settingKey === key)
                || (item.searchAnchor !== undefined && item.searchAnchor === key))
            return item;
        for (const child of item.children) {
            const hit = findRow(child, key);
            if (hit)
                return hit;
        }
        if (item.contentItem && item.contentItem !== item && item.children.indexOf(item.contentItem) === -1)
            return findRow(item.contentItem, key);
        return null;
    }

    // The first control of the row a keyboard can reach: a switch, picker,
    // field or button, in reading order.
    function firstControl(item) {
        for (const child of item.children) {
            if (!child.visible || !child.enabled)
                continue;
            if (child.activeFocusOnTab)
                return child;
            const hit = firstControl(child);
            if (hit)
                return hit;
        }
        return null;
    }

    // The scrolling page that holds the row: its viewport is where the ring
    // may draw. A page that does not scroll (Wallpaper) is the view's page
    // itself, the item its page loader holds.
    function pageOf(item: Item): Item {
        for (let node = item ? item.parent : null; node; node = node.parent) {
            const page = node as SettingsPage;
            if (page && !page.embedded)
                return page;
            if (node.parent && node.parent.objectName === "settingsPageLoader")
                return node;
        }
        return null;
    }

    function arriving(item) {
        for (let node = item; node; node = node.parent) {
            if (node.objectName === "settingsPageLoader")
                return node.arriving;
        }
        return false;
    }

    function mapped(item, rect) {
        const point = item.mapToItem(root, rect.x, rect.y);
        return { x: point.x, y: point.y, width: rect.width, height: rect.height };
    }

    function measure() {
        if (!row || !page)
            return null;
        const topInset = scrolling ? scrolling.topInset : 0;
        const bottomInset = scrolling ? scrolling.bottomInset : 0;
        return {
            row: mapped(row, { x: 0, y: 0, width: row.width, height: row.height }),
            viewport: mapped(page, { x: 0, y: topInset, width: page.width,
                height: Math.max(0, page.height - topInset - bottomInset) })
        };
    }

    function place() {
        const input = measure();
        if (!input)
            return;
        viewport = input.viewport;
        // A settings row is read along its control line; any other
        // destination (a group, a gallery) along its first row's height.
        const settingsRow = row as SettingsRow;
        const line = settingsRow ? settingsRow.lineHeight : Theme.panelRowHeight;
        ring = Guide.ring(input.row, input.viewport, root.pad, line);
        inView = ring.inView;
    }

    function schedulePlace() {
        if (shown && !leaving)
            Qt.callLater(root.place);
    }

    function begin() {
        lastRect = null;
        tries = 0;
        finder.restart();
        // A ring already up leaves its old row at once; it lands on the new
        // one when that is found.
        departing.stop();
        shown = false;
        leaving = false;
        row = null;
        page = null;
        ring = null;
        focusedControl = null;
    }

    // Looked for every 100 ms until the row is there and has stopped moving
    // (the page loads off the frame, a folded group opens, the page scrolls
    // to the row), for at most four seconds.
    Timer {
        id: finder
        interval: 100
        repeat: true
        onTriggered: {
            if (Settings.guideKey === "") {
                stop();
                return;
            }
            root.tries++;
            const found = root.findRow(root.view, Settings.guideKey)
                ?? root.findRow(root.overlay, Settings.guideKey);
            const page = found ? root.pageOf(found) : null;
            if (found && page && found.width > 0 && found.height > 0 && !root.arriving(page)) {
                const point = found.mapToItem(null, 0, 0);
                const rect = [point.x, point.y, found.width, found.height].join(",");
                if (rect === root.lastRect) {
                    stop();
                    root.row = found;
                    root.page = page;
                    root.show();
                    return;
                }
                root.lastRect = rect;
            }
            if (root.tries >= 40) {
                stop();
                Settings.endGuide("missing");
            }
        }
    }

    function show() {
        // Moving to another row, the ring is drawn there afresh.
        leaving = false;
        place();
        shown = true;
        marker.arrive();
        // A keyboard user lands on the setting itself.
        focusedControl = null;
        if (Theme.focusVisible) {
            const control = firstControl(row);
            if (control) {
                control.forceActiveFocus(Qt.OtherFocusReason);
                focusedControl = control;
            }
        }
        Settings.guideShown();
    }

    function hide() {
        finder.stop();
        if (!shown)
            return;
        leaving = true;
        if (motion)
            departing.restart();
        else
            gone();
    }

    function gone() {
        departing.stop();
        shown = false;
        leaving = false;
        row = null;
        page = null;
        ring = null;
        viewport = null;
        focusedControl = null;
    }

    Connections {
        target: Settings
        function onGuideSerialChanged() { root.begin(); }
        function onGuideKeyChanged() {
            if (Settings.guideKey === "")
                root.hide();
        }
    }
    Component.onCompleted: {
        // If SettingsView finished incubating after Settings.showGuide bumped
        // guideSerial, pick up the in-flight guide request immediately.
        if (Settings.guideKey !== "" && Settings.guideState === "finding")
            begin();
    }

    // What moves the row on screen moves the ring with it.
    Connections {
        target: root.page
        enabled: root.page !== null
        function onWidthChanged() { root.schedulePlace(); }
        function onHeightChanged() { root.schedulePlace(); }
    }
    Connections {
        target: root.scrolling
        enabled: root.scrolling !== null
        function onContentYChanged() { root.schedulePlace(); }
        function onContentHeightChanged() { root.schedulePlace(); }
    }
    Connections {
        target: root.row
        enabled: root.row !== null
        function onXChanged() { root.schedulePlace(); }
        function onYChanged() { root.schedulePlace(); }
        function onWidthChanged() { root.schedulePlace(); }
        function onHeightChanged() { root.schedulePlace(); }
        // A dialog that closed, a group folded away: the row has gone.
        function onVisibleChanged() {
            if (root.row && !root.row.visible && root.shown && !root.leaving)
                Settings.endGuide("gone");
        }
    }
    onWidthChanged: schedulePlace()
    onHeightChanged: schedulePlace()
    // A page that unloads takes its rows with it.
    onRowChanged: {
        if (row === null && shown && !leaving && !finder.running)
            Settings.endGuide("gone");
    }

    NumberAnimation {
        id: departing
        target: frame
        property: "opacity"
        to: 0
        duration: Theme.brief
        easing.type: Easing.OutQuad
        onFinished: root.gone()
    }

    // The ring, kept inside the page's viewport so it never runs over the
    // tabs or the header.
    Item {
        id: frame
        objectName: "settingsGuideFrame"
        visible: root.shown && root.ring !== null && root.viewport !== null && root.inView
        x: root.viewport ? root.viewport.x - root.bleed : 0
        y: root.viewport ? root.viewport.y : 0
        width: root.viewport ? root.viewport.width + root.bleed * 2 : 0
        height: root.viewport ? root.viewport.height : 0
        clip: true
        Accessible.ignored: true

        Item {
            id: marker
            objectName: "settingsGuideMarker"
            // How far the ring still stands off the row as it settles.
            property real spread: 0
            x: (root.ring ? root.ring.x - frame.x : 0) - spread
            y: (root.ring ? root.ring.y - frame.y : 0) - spread
            width: (root.ring ? root.ring.width : 0) + spread * 2
            height: (root.ring ? root.ring.height : 0) + spread * 2
            // Still once it has settled: no frame drawn while it holds.
            readonly property bool animating: arriving.running || departing.running

            function arrive() {
                departing.stop();
                frame.opacity = 1;
                if (!root.motion) {
                    arriving.stop();
                    spread = 0;
                    halo.opacity = 0;
                    ringRect.opacity = 1;
                    return;
                }
                arriving.restart();
            }

            // A soft wash outside the ring as it lands, gone once it settles.
            Rectangle {
                id: halo
                anchors.fill: parent
                anchors.margins: -Theme.scaled(3)
                radius: ringRect.radius + Theme.scaled(3)
                color: "transparent"
                border.width: Theme.scaled(4)
                border.color: Theme.accentAlpha(0.22)
                opacity: 0
            }

            Rectangle {
                id: ringRect
                objectName: "settingsGuideRing"
                anchors.fill: parent
                radius: Theme.concentricRadius(Theme.controlTileRadius, Theme.scaled(3)) + root.pad
                color: "transparent"
                border.width: Theme.focusRingWidth
                border.color: Theme.accent
                antialiasing: true
            }

            SequentialAnimation {
                id: arriving
                ScriptAction {
                    script: {
                        marker.spread = Theme.scaled(8);
                        ringRect.opacity = 0;
                        halo.opacity = 0;
                    }
                }
                ParallelAnimation {
                    NumberAnimation { target: marker; property: "spread"; to: 0; duration: Theme.steady; easing.type: Easing.OutCubic }
                    NumberAnimation { target: ringRect; property: "opacity"; to: 1; duration: Theme.brief }
                    NumberAnimation { target: halo; property: "opacity"; to: 1; duration: Theme.brief }
                }
                NumberAnimation { target: halo; property: "opacity"; to: 0; duration: Theme.slow; easing.type: Easing.OutQuad }
            }
        }
    }
}
