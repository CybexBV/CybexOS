import QtQuick
import "../Common"

// One scrolling settings page. Its content is a single column of bounded
// width, centered in the pane, so a wide window does not push the controls a
// long way from their labels (2026-09 redesign).
//
// A top-level page sets `pageReset` and gains a "Reset <Page> to defaults"
// action at its foot while any of its values differs from the default; the
// window header no longer carries that action. `overlay` holds items pinned
// over the scrolling content — a preview kept in view at the top, an Apply
// bar at the bottom — and `topInset`/`bottomInset` keep the content clear
// of them.
//
// A page laid inside another page's scroll (a widget's options in the Bar
// page's sheet) sets `embedded`: it grows to its content and leaves scrolling,
// clipping, the scroll gutter and the edge fades to the page around it, so
// the sheet reads as one page with one right-hand edge (2026-11-24 review).
Flickable {
    id: root
    default property alias content: contentRoot.data
    property alias overlay: overlayLayer.data
    property int spacing: Theme.settingsGroupSpacing
    // Up to the window it opens in; in a wider one the column stays in the
    // middle, with its controls near their labels.
    property int maxContentWidth: Theme.scaled(760, Theme.typeScale)
    // What the page says on the window's first line ("Headphones, 46").
    property string summary: ""
    property real topInset: 0
    property real bottomInset: 0
    property bool pageReset: false
    property bool embedded: false
    // The surface under the page, which the edge fades blend into: a page in
    // a sheet sits on the sheet's colour, not the window's.
    property color edgeColor: Theme.appSurface
    property string resetSection: Settings.page
    property string resetText: I18n.format("Reset %1 to defaults", [I18n.tr(Settings.pageInfo(resetSection).label)])
    readonly property bool resetShown: pageReset && Settings.revision >= 0
        && Settings.sectionDirty(resetSection)
    // The window's margin, where the scrollbar goes. Always reserved: tying it
    // to whether the scrollbar shows loops, because the narrower content
    // re-wraps taller, which flips it.
    readonly property int scrollGutter: embedded ? 0 : Theme.panelPadding
    readonly property alias columnWidth: contentRoot.width
    // Below ~560 px of column a page reflows rather than elides: Home moves
    // its update state under the identity, pairs its readings two by two and
    // stacks its attention items; the theme gallery shrinks its previews.
    readonly property int compactWidth: Theme.scaled(560, Theme.typeScale)
    readonly property bool compact: columnWidth < compactWidth

    contentWidth: width
    contentHeight: contentRoot.height + (embedded ? 0 : Theme.panelPadding)
        + (resetShown ? Theme.settingsGroupSpacing + resetFooter.height : 0)
    topMargin: topInset
    bottomMargin: bottomInset
    boundsBehavior: Flickable.StopAtBounds
    interactive: !embedded && contentHeight > height - topInset - bottomInset
    clip: !embedded
    flickDeceleration: 3000

    // A search jump lands on a preference row or a non-preference
    // searchAnchor matching Settings.highlightKey. Preference rows draw
    // their own accent wash; both destinations scroll into view. Depth-first over the visual tree because rows sit inside
    // groups, columns and revealers at varying depths.
    function rowForKey(item, key) {
        if (!item)
            return null;
        if ((item.settingKey !== undefined && item.settingKey === key)
                || (item.searchAnchor !== undefined && item.searchAnchor === key))
            return item;
        for (const child of item.children) {
            const hit = rowForKey(child, key);
            if (hit)
                return hit;
        }
        return null;
    }

    property bool alive: true

    signal revealing(Item row)

    function revealHighlight() {
        if (!alive || !contentRoot || Settings.highlightKey === "")
            return;
        const row = rowForKey(contentRoot, Settings.highlightKey);
        if (row) {
            revealing(row);
            revealFocus(row);
        }
    }

    // A freshly loaded page is still growing when the jump first measures
    // it: revealers open to their natural height over expandDuration. Measure
    // once more after they settle so a row near the bottom is not left
    // below the fold.
    Timer {
        id: highlightSettle
        interval: Theme.expandDuration + 50
        onTriggered: root.revealHighlight()
    }

    Connections {
        target: Settings
        function onHighlightKeyChanged() {
            root.revealHighlight();
            highlightSettle.restart();
        }
    }

    // Pages incubate after the jump has already set the key; one layout pass
    // later the rows have real geometry to scroll to.
    // A QObject-bound callback is canceled if a loader destroys this page first.
    Component.onCompleted: {
        Qt.callLater(root.revealHighlight);
        highlightSettle.restart();
    }
    Component.onDestruction: {
        alive = false;
        highlightSettle.stop();
    }

    function revealFocus(item) {
        // The scrolling page around an embedded one brings focus into view.
        if (!item || root.embedded)
            return;
        // Window focus also moves to navigation and search outside this page.
        let ancestor = item;
        while (ancestor && ancestor !== contentRoot && ancestor !== resetFooter)
            ancestor = ancestor.parent;
        if (!ancestor)
            return;
        // A focused control inside a settings row brings the whole row into
        // view, hint line included, as long as the row fits the viewport.
        const viewport = height - topInset - bottomInset;
        for (let row = item; row && row !== contentRoot; row = row.parent) {
            if (row.hintTone !== undefined && row.lineHeight !== undefined) {
                if (row.height <= viewport - 8)
                    item = row;
                break;
            }
        }
        const point = item.mapToItem(root.contentItem, 0, 0);
        const top = point.y;
        const bottom = top + item.height;
        const first = contentY + topInset;
        const last = contentY + height - bottomInset;
        const minY = -topInset;
        const maxY = Math.max(minY, contentHeight - height + bottomInset);
        // A group taller than the viewport lands at its heading.
        if (item.height > viewport)
            contentY = Math.max(minY, Math.min(maxY, top - topInset - 4));
        else if (top < first)
            contentY = Math.max(minY, top - topInset - 4);
        else if (bottom > last)
            contentY = Math.max(minY, Math.min(maxY, bottom - height + bottomInset + 4));
    }

    Connections {
        target: root.Window.window
        enabled: target !== null
        function onActiveFocusItemChanged() {
            const item = root.Window.window ? root.Window.window.activeFocusItem : null;
            if (item)
                root.revealFocus(item);
        }
    }

    Item {
        id: contentRoot
        width: Math.min(root.maxContentWidth, Math.max(0, root.width - root.scrollGutter))
        x: Math.max(0, Math.floor((root.width - root.scrollGutter - width) / 2))
        height: childrenRect.height
    }

    // The page's own reset, at its foot: it names what it resets and only
    // appears while there is something to reset. Undo follows in the rail.
    Item {
        id: resetFooter
        visible: root.resetShown
        x: contentRoot.x
        y: contentRoot.height + Theme.settingsGroupSpacing
        width: contentRoot.width
        height: Theme.chipHeight

        SettingsAction {
            anchors.right: parent.right
            text: root.resetText
            glyph: "undo"
            onTriggered: Settings.resetSection(root.resetSection)
        }
    }

    Item {
        id: overlayLayer
        // Flickable normally reparents declarative children to contentItem;
        // pinned items stay fixed to the viewport while the page moves.
        parent: root
        anchors.fill: parent
        z: 2
    }

    ScrollChrome {
        // Flickable normally reparents declarative children to contentItem;
        // this overlay must stay fixed to the viewport while the page moves.
        parent: root
        anchors.fill: parent
        z: 3
        target: root
        visible: overflow && !root.embedded
        edgeColor: root.edgeColor
    }
}
