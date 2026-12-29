pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Services.Notifications
import "../../Common"
import "../../Common/MotionHelpers.js" as MotionHelpers
import "../../Common/NotifPolicy.js" as NotifPolicy

// The drawer's Notifications tab: the recent hour's cards, an EARLIER block
// for the rest, newest first, and the Focus switch — the same Focus as the
// Overview's tile. Cards reuse the shared NotifCard anatomy the toasts draw,
// app on each card's meta line; its expand and dismiss buttons are drawn at
// 24 px and answer to a 32 px target (NotifCard's hitInset). An arrival
// while the tab is showing lands at the top, briefly lit; one that came
// while another tab was showing was counted on the tab instead
// (DrawerArrival, NotifPolicy.drawerRoute). Dismissing a card from the
// keyboard hands focus to its neighbour.
//
// Repeated notifications from one app fold into one row (2026-11-24 review),
// as the toast stack groups them: the newest card with the count, and a
// click shows them all (NotifPolicy.historyFold). A critical notification
// never folds away. Folding is presentation only: unread counts, the arrival
// strip and the critical banner read Notifs' entries as before.
Column {
    id: root

    property double nowMs: Date.now()
    readonly property var entries: Notifs.entries
    // Entries are newest first, so the recent hour is a prefix. The clock
    // tick only moves this int; the lists below re-slice when it actually
    // changes, not every 30 s, and the ScriptModels keep each surviving
    // card (its expansion and focus) across a re-slice.
    readonly property int recentCount: {
        const index = entries.findIndex(entry =>
            root.nowMs - entry.arrived >= 3600 * 1000);
        return index === -1 ? entries.length : index;
    }
    readonly property var recent: entries.slice(0, recentCount)
    readonly property var earlier: entries.slice(recentCount)
    // Source keys of the groups the person opened, for this visit.
    property var openGroups: ({})
    // The same entry objects, each source's run together, and what each card
    // shows; the models below hold entries, so a card survives a refold.
    readonly property var recentFold: NotifPolicy.historyFold(recent, openGroups,
        NotificationUrgency.Critical)
    readonly property var earlierFold: NotifPolicy.historyFold(earlier, openGroups,
        NotificationUrgency.Critical)
    // The entries each list draws: those of its fold, and for a moment those
    // just dismissed, which slide out before the others close up. `leaving`
    // holds those by key, with when each starts to go and to close.
    property var recentRows: []
    property var earlierRows: []
    property var leaving: ({})
    readonly property bool anyLeaving: Object.keys(leaving).length > 0
    // Several gone at once (Clear all) go one after the other.
    readonly property int leaveStep: 38

    onRecentFoldChanged: recentRows = follow(recentRows, recentFold)
    onEarlierFoldChanged: earlierRows = follow(earlierRows, earlierFold)

    function rowOf(key) {
        for (const list of [recentCards, earlierCards]) {
            for (let i = 0; i < list.count; i++) {
                const row = list.itemAt(i);
                if (row && row.modelData.key === key)
                    return row;
            }
        }
        return null;
    }

    function follow(rows, fold) {
        if (!visible || Theme.reducedMotion)
            return fold.entries;
        const here = {};
        for (const entry of entries)
            here[entry.key] = true;
        const next = {};
        for (const entry of fold.entries)
            next[entry.key] = entry;
        // Gone for good, from either list, and not just folded or moved on.
        const gone = recentRows.concat(earlierRows).filter(entry => !here[entry.key]
            && (leaving[entry.key] || (rowOf(entry.key) && rowOf(entry.key).visible))).map(entry => entry.key);
        const now = Object.assign({}, leaving);
        gone.forEach((key, index) => {
            if (!now[key])
                now[key] = { wait: Math.min(index, 12) * leaveStep,
                    close: 90 + Math.min(gone.length - 1, 12) * leaveStep };
        });
        if (Object.keys(now).length !== Object.keys(leaving).length)
            leaving = now;
        const drawn = {};
        for (const entry of rows) {
            if (now[entry.key] && !next[entry.key])
                drawn[entry.key] = entry;
        }
        return MotionHelpers.withLeaving(rows.map(entry => entry.key).filter(key => drawn[key] || next[key]),
            fold.entries.map(entry => entry.key)).map(key => next[key] || drawn[key]);
    }

    // A dismissed row has moved out.
    function forget(key) {
        const now = Object.assign({}, leaving);
        delete now[key];
        leaving = now;
        recentRows = recentRows.filter(entry => entry.key !== key || recentFold.fold[key]);
        earlierRows = earlierRows.filter(entry => entry.key !== key || earlierFold.fold[key]);
    }

    // Visible (non-folded) rank across recent + earlier combined so only the
    // first screenful of actually shown cards builds synchronously on open.
    readonly property var visibleRanks: {
        const ranks = {};
        let rank = 0;
        for (const entry of recentFold.entries) {
            const f = recentFold.fold[entry.key];
            if (!f || !f.hidden)
                ranks[entry.key] = rank++;
        }
        for (const entry of earlierFold.entries) {
            const f = earlierFold.fold[entry.key];
            if (!f || !f.hidden)
                ranks[entry.key] = rank++;
        }
        return ranks;
    }
    // Cards for entries that arrive after this moment are new to the person
    // looking at the list. Updated whenever the tab becomes visible so a
    // prewarmed hidden tab never flags older arrivals as fresh.
    property double shownAt: Date.now()
    // Build only visible cards immediately on first open; off-fold or deep
    // cards beyond the first screenful load asynchronously AFTER frame 1
    // swaps onto the screen so Super+N never stalls building 50-200 NotifCards.
    property bool deferredReady: false
    Connections {
        target: root.Window.window
        enabled: root.visible && !root.deferredReady
        function onFrameSwapped() {
            root.deferredReady = true;
        }
    }
    onVisibleChanged: {
        if (visible) {
            shownAt = Date.now();
            if (!deferredReady && !root.Window.window)
                Qt.callLater(() => { deferredReady = true; });
        } else {
            leaving = ({});
            recentRows = recentFold.entries;
            earlierRows = earlierFold.entries;
            // Reset so a burst of new notifications arriving while closed still
            // defers off-screen card builds past frame 1 on the next open.
            deferredReady = false;
        }
    }
    Component.onCompleted: {
        recentRows = recentFold.entries;
        earlierRows = earlierFold.entries;
        if (visible && !root.Window.window)
            Qt.callLater(() => { deferredReady = true; });
    }

    readonly property var cardStyle: ({
        face: Theme.fontMenu,
        header: Theme.typography.notification,
        body: Theme.typography.notification,
        bodyColor: Theme.textMid,
        bodyLines: 3,
        bodyLeading: 1.25,
        stampFace: Theme.fontNumeric,
        stampSize: Theme.fontCaption,
        target: Theme.scaled(24),
        closeAlways: true,
        close: Theme.iconMedium,
        closeColor: Theme.textMid,
        pill: Theme.fontCaption
    })

    // The cards on show, top to bottom: folded cards are not among them.
    function shownCards() {
        const cards = [];
        for (const list of [recentCards, earlierCards]) {
            for (let i = 0; i < list.count; i++) {
                const row = list.itemAt(i);
                if (row && row.visible && !row.leave)
                    cards.push(row.card);
            }
        }
        return cards;
    }

    // The card at `index` in the list as it now stands — the one after a
    // dismissed card, or the last — else the Focus switch.
    function focusCardAt(index) {
        const cards = shownCards().filter(Boolean);
        const card = index < 0 ? null : cards[Math.min(index, cards.length - 1)];
        if (card)
            card.forceActiveFocus();
        else
            focusSwitch.forceActiveFocus();
    }

    // A folded row's × clears its whole group, as the toast stack's does.
    function dismiss(row) {
        const refocus = row.card ? row.card.holdsFocus : false;
        const index = shownCards().indexOf(row.card);
        const members = (row.folded ? row.fold.members : [row.modelData]).slice();
        for (const entry of members)
            Notifs.dismiss(entry);
        if (refocus)
            Qt.callLater(() => root.focusCardAt(index));
    }

    function toggleGroup(source, refocus) {
        const next = Object.assign({}, openGroups);
        if (next[source])
            delete next[source];
        else
            next[source] = true;
        openGroups = next;
        // Show less hides with the header it sits in; the group's card
        // takes the focus it held.
        if (refocus)
            Qt.callLater(() => {
                const target = refocus.item || refocus;
                if (target && target.visible)
                    target.forceActiveFocus();
            });
    }

    width: parent ? parent.width : 0
    spacing: Theme.scaled(14)

    Timer {
        interval: 30000
        running: root.visible
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            const now = Date.now();
            if (now - root.nowMs >= 15000)
                root.nowMs = now;
        }
    }

    // One history row: an open group's header on its newest card, then the
    // card. Folded members stay in the model, invisible, and defer building
    // their NotifCard behind a Loader until unfolded, so 50-200 notifications
    // only instantiate the visible leads on open.
    component HistoryRow: Column {
        id: row

        required property var modelData
        required property int index
        property bool older: false
        readonly property var liveFold: (older ? root.earlierFold : root.recentFold).fold[modelData.key] ?? null
        // A dismissed row keeps showing what it was.
        property var lastFold: null
        onLiveFoldChanged: if (liveFold) lastFold = liveFold
        readonly property var fold: liveFold || lastFold
            || ({ source: "", lead: true, count: 1, hidden: false, open: false, members: [modelData] })
        // The newest of a closed group: it stands for the rest.
        readonly property bool folded: fold.lead && fold.count > 1 && !fold.open
        readonly property int visibleRank: {
            const rank = root.visibleRanks[modelData.key];
            return rank === undefined ? 9999 : rank;
        }
        readonly property var card: rowCard.item
        // Lit for a moment when it arrives while the list is open.
        property bool fresh: !older && modelData.arrived > root.shownAt

        visible: !fold.hidden
        width: parent ? parent.width : 0
        spacing: 4
        // The gap to the next row is part of the row, so it closes with it.
        bottomPadding: 4

        // Dismissed: it slides off to the side, then its place closes.
        readonly property var leave: root.leaving[modelData.key] ?? null
        property real gone: 0
        property real room: 1
        enabled: leave === null
        opacity: 1 - gone
        height: implicitHeight * room
        transform: Translate { x: row.gone * Theme.leaveTravel }

        Loader {
            active: row.leave !== null
            visible: false
            sourceComponent: Item {
                ParallelAnimation {
                    running: true
                    onFinished: root.forget(row.modelData.key)

                    SequentialAnimation {
                        PauseAnimation { duration: row.leave ? row.leave.wait : 0 }
                        NumberAnimation {
                            target: row
                            property: "gone"
                            to: 1
                            duration: Theme.leaveDuration
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.easeInCurve
                        }
                    }
                    SequentialAnimation {
                        PauseAnimation { duration: row.leave ? row.leave.close : 0 }
                        NumberAnimation {
                            target: row
                            property: "room"
                            to: 0
                            duration: Theme.closeUpDuration
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.easeOutCurve
                        }
                    }
                }
            }
        }

        Loader {
            active: row.fold.open && row.fold.lead
            visible: active
            width: parent.width
            sourceComponent: Item {
                implicitHeight: Math.max(Theme.inlineActionHeight, groupLabel.implicitHeight)

                Text {
                    id: groupLabel
                    anchors.left: parent.left
                    anchors.leftMargin: 4
                    anchors.right: showLess.left
                    anchors.rightMargin: Theme.controlSpacing
                    anchors.verticalCenter: parent.verticalCenter
                    text: [row.modelData.displayAppName || "",
                        I18n.format("%1 notifications", [row.fold.count])].filter(Boolean).join(" · ")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightSemibold
                    color: Theme.textLow
                }

                NotifButton {
                    id: showLess
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.tr("Show less")
                    onTriggered: root.toggleGroup(row.fold.source, rowCard)
                }
            }
        }

        Loader {
            id: rowCard
            readonly property var entry: row.modelData
            // Once an entry's card has been unfolded and built, keep it alive
            // across group fold/unfold so inline reply drafts and "show more"
            // state are preserved, while unvisited folded entries never build.
            property bool everLoaded: false
            onLoaded: everLoaded = true
            width: parent.width
            active: everLoaded || (!row.fold.hidden && (row.visibleRank < 4 || root.deferredReady))
            visible: !row.fold.hidden
            asynchronous: row.visibleRank >= 4
            sourceComponent: NotifCard {
                id: cardItem

                entry: row.modelData
                style: root.cardStyle
                nowMs: root.nowMs
                groupCount: row.folded ? row.fold.count : 1
                allowTextExpansion: true
                keyboardEnabled: true
                showIcon: true
                framedIcon: true
                iconWell: row.older ? Theme.chip : Theme.chipHover
                iconExtent: Theme.scaled(32)
                iconSize: Theme.scaled(22, Theme.typeScale)
                width: rowCard.width
                radius: 10
                opacity: row.older ? 0.75 : 1
                padV: row.older ? 8 : 12
                color: cardItem.urgent && !row.older ? Theme.redBgSoft
                    : row.fresh ? Theme.selectedFill
                    : cardItem.hovered ? Theme.chipHover
                    : row.older ? "transparent" : Theme.chip
                // A new arrival keeps its accent hairline; resting cards take
                // light mode's card edge so they do not melt into the drawer.
                border.width: row.fresh ? 1 : row.older ? 0 : Theme.cardEdgeWidth
                border.color: row.fresh ? Theme.selectedMark : Theme.cardEdge
                onActivated: {
                    if (row.folded)
                        root.toggleGroup(row.fold.source, null);
                    else
                        Notifs.activate(rowCard.entry);
                }
                onCloseRequested: root.dismiss(row)
            }
        }

        Timer {
            running: row.fresh
            interval: 1600
            onTriggered: row.fresh = false
        }
    }

    // ---- header ----------------------------------------------------------
    Item {
        width: parent.width
        height: Math.max(Theme.scaled(28), focusRow.implicitHeight)

        Row {
            anchors.left: parent.left
            anchors.leftMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            // One message per state (2026-11-24 review): how many are new,
            // or "Nothing new" over older ones. An empty list says it once,
            // in its empty state, so the header stays quiet.
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: text !== ""
                text: root.recent.length > 0
                    ? I18n.format("%1 new", [root.recent.length])
                    : Notifs.count > 0 ? I18n.tr("Nothing new") : ""
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.title
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.earlier.length > 0
                text: I18n.format("%1 earlier", [root.earlier.length])
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textFaint
            }
        }

        // Focus, labelled, as a switch: the Overview's tile and the bar's
        // indicators read the same Notifs.dnd.
        Row {
            id: focusRow
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.controlSpacing + 2

            // The label toggles too, as a settings row's does.
            Item {
                anchors.verticalCenter: parent.verticalCenter
                width: focusLabels.implicitWidth
                height: focusLabels.implicitHeight

                Column {
                    id: focusLabels

                    Text {
                        anchors.right: parent.right
                        text: I18n.tr("Focus")
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.control
                        font.weight: Theme.weightSemibold
                        color: Theme.textHi
                    }

                    Text {
                        anchors.right: parent.right
                        text: I18n.tr("Silences notifications")
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        color: Theme.textMid
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Notifs.setDnd(!Notifs.dnd)
                }
            }

            Toggle {
                id: focusSwitch
                anchors.verticalCenter: parent.verticalCenter
                metrics: Theme.switchCompact
                checked: Notifs.dnd
                accessibleName: I18n.tr("Focus: silences notifications")
                onToggled: value => Notifs.setDnd(value)
            }
        }
    }

    NotifSnoozes { width: parent.width }

    // ---- cards -----------------------------------------------------------
    Column {
        width: parent.width
        // Without the last row's own gap.
        height: Math.max(0, implicitHeight - (Notifs.count > 0 ? 4 : 0))

        Repeater {
            id: recentCards

            model: ScriptModel {
                values: root.recentRows
            }

            delegate: HistoryRow {}
        }

        // Nothing kept at all: the drawer's one empty state (DrawerEmptyState)
        // where the cards would be. With Focus on, it says new ones arrive
        // quietly and offers to turn Focus off.
        // After the last dismissed card it takes their place as they close.
        DrawerEmptyState {
            id: emptyState
            objectName: "notificationsEmpty"
            visible: Notifs.count === 0
            property real shown: 1
            height: implicitHeight * shown
            opacity: shown
            transform: Translate { y: (1 - emptyState.shown) * Theme.scaled(6) }
            onVisibleChanged: {
                emptyArrives.stop();
                shown = 1;
                if (visible && root.anyLeaving) {
                    shown = 0;
                    emptyArrives.start();
                }
            }

            SequentialAnimation {
                id: emptyArrives
                PauseAnimation {
                    duration: Math.max(0, ...Object.values(root.leaving).map(row => row.close))
                }
                NumberAnimation {
                    target: emptyState
                    property: "shown"
                    to: 1
                    duration: Theme.closeUpDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.easeOutCurve
                }
            }
            glyph: Notifs.dnd ? "notifications_off" : "notifications"
            title: I18n.tr("You're all caught up.")
            detail: Notifs.dnd ? I18n.tr("Focus is on. New notifications arrive quietly.") : ""
            actionText: Notifs.dnd ? I18n.tr("Turn off Focus") : ""
            onAction: Notifs.setDnd(false)
        }

        Item {
            visible: root.earlier.length > 0
            width: parent.width
            height: 30

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 4
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 8
                text: I18n.tr("EARLIER")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.section
                font.weight: Theme.weightSemibold
                font.letterSpacing: 0.6
                color: Theme.textFaint
            }
        }

        Repeater {
            id: earlierCards

            model: ScriptModel {
                values: root.earlierRows
            }

            delegate: HistoryRow {
                older: true
            }
        }
    }

    // Nothing kept, nothing to say or clear: the empty state ends the tab.
    DrawerFooter {
        visible: opacity > 0
        opacity: Notifs.count > 0 ? 1 : 0
        Behavior on opacity {
            enabled: root.anyLeaving
            NumberAnimation { duration: Theme.chipFadeDuration }
        }
        info: Notifs.count === 0 ? ""
            : Notifs.count === 1 ? I18n.tr("1 notification kept")
            : I18n.format("%1 notifications kept", [Notifs.count])
        actionText: Notifs.count > 0 ? I18n.tr("Clear all") : ""
        onActionClicked: Notifs.clearAll()
    }
}
