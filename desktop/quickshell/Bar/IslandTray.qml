pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Services.Notifications
import "../Common"
import "../Common/Format.js" as Format
import "../Common/IslandHelpers.js" as Helpers

// The room that opens under the clock for something that happens now: the
// volume or the brightness for as long as its keys are pressed, what Claude
// Code or Codex asks, and one message at a time. The island makes the room and draws the surface
// (ClockIsland.qml); this decides what is in it and for how long.
//
// A message waits for the pointer, for the level that is in its place and for
// a critical one to be handled. When its time is up it folds into the clock,
// where the bell counts it until the list is opened.
Item {
    id: root

    required property Bar host
    // The widest it may be.
    required property real limit
    // How far the room is open, from the island's spring.
    required property real drawn
    property bool bottomEdge: false

    readonly property string screenName: host.outputName
    readonly property bool levelOn: Osd.active && Island.showsLevels(screenName)
    readonly property var ask: Agents.current && Agents.current.screen === screenName && Island.inView(screenName)
        ? Agents.current : null
    readonly property string moment: levelOn ? "level" : ask !== null ? "ask" : notice !== null ? "notice" : ""
    readonly property bool active: moment !== ""
    readonly property real wantedWidth: moment === "level" ? level.width + 2 * Theme.px(24)
        : moment !== "" ? cardWidth + 2 * margin : 0
    readonly property real wantedHeight: moment === "level" ? Theme.px(46)
        : moment === "ask" ? question.implicitHeight + above
        : moment === "notice" ? card.height + above + (more > 0 ? rest.height : margin) : 0
    readonly property real margin: Theme.px(8)
    // The clock's own line leaves enough air above it.
    readonly property real above: Theme.px(1)
    readonly property real cardWidth: Math.max(1, Math.min(limit - 2 * margin, Theme.px(430)))

    // ---- which message ----------------------------------------------------
    readonly property var toasts: Island.showsNotices(screenName)
        ? Notifs.toasts.filter(entry => entry.screenName === screenName) : []
    property var turn: ({ key: "", since: 0, seen: [] })
    readonly property var notice: toasts.find(entry => entry.key === turn.key) ?? null
    readonly property bool critical: notice !== null && notice.urgency === NotificationUrgency.Critical
    // Drawn until the room has closed around it.
    property var entry: null
    // Nothing is taken away from under the pointer.
    readonly property bool held: over.hovered || swipe.active || levelOn || ask !== null
    // The others that wait here, and those the group bounds kept off.
    readonly property int more: notice ? toasts.length - 1 + (Notifs.toastOverflow[screenName] || 0) : 0
    readonly property int repeats: notice ? notice.occurrences || 1 : 0

    onToastsChanged: Qt.callLater(root.advance)
    onHeldChanged: {
        pace();
        if (!held)
            Qt.callLater(root.advance);
    }
    onRepeatsChanged: if (repeats > 1) begin()

    function advance() {
        if (held && notice)
            return;
        const next = Helpers.nextNotice(toasts.map(item => ({ key: item.key, sourceKey: item.sourceKey,
            critical: item.urgency === NotificationUrgency.Critical })), turn, Date.now());
        again.stop();
        if (next.wait > 0) {
            again.interval = next.wait;
            again.start();
        }
        const other = next.key !== turn.key;
        turn = { key: next.key, since: next.since, seen: next.seen };
        if (other)
            begin();
        for (const key of next.retire)
            retire(key);
    }

    function retire(key) {
        const gone = Notifs.toasts.find(item => item.key === key);
        if (gone)
            Notifs.hideToast(gone, true);
    }

    // Its time is up, and that of the earlier ones it stood for.
    function finish() {
        if (!notice || critical)
            return;
        for (const item of Helpers.group(toasts, notice)) {
            if (item.urgency !== NotificationUrgency.Critical)
                retire(item.key);
        }
    }

    Timer {
        id: again
        onTriggered: root.advance()
    }

    // ---- how long ---------------------------------------------------------
    property real span: 0
    property double from: 0

    function begin() {
        if (!notice)
            return;
        span = Notifs.timeoutFor(notice);
        life.stop();
        pace();
    }

    function pace() {
        if (life.running) {
            span = Math.max(Helpers.LEAST_SHOWN, span - (Date.now() - from));
            life.stop();
        }
        if (notice && !critical && !held && span > 0) {
            from = Date.now();
            life.interval = span;
            life.start();
        }
    }

    Timer {
        id: life
        onTriggered: root.finish()
    }

    // ---- what is drawn ----------------------------------------------------
    // From one message to the next the words fade; the room itself moves.
    onNoticeChanged: {
        if (!notice) {
            swap.stop();
        } else if (!entry || entry.key === notice.key || drawn < 1 || Theme.reducedMotion) {
            swap.stop();
            entry = notice;
            card.shownFor = 1;
        } else if (!swap.running) {
            swap.start();
        }
    }
    onDrawnChanged: if (drawn <= 0 && !notice) entry = null

    SequentialAnimation {
        id: swap
        NumberAnimation { target: card; property: "shownFor"; to: 0; duration: Theme.quick; easing.type: Easing.InQuad }
        ScriptAction { script: if (root.notice) root.entry = root.notice }
        NumberAnimation { target: card; property: "shownFor"; to: 1; duration: Theme.brief; easing.type: Easing.OutQuad }
        onStopped: card.shownFor = 1
    }

    readonly property real clearness: Format.clamp01((drawn / Math.max(1, wantedHeight || lastHeight) - 0.3) / 0.7)
    property real lastHeight: 1
    property string lastMoment: ""
    onWantedHeightChanged: if (wantedHeight > 0) lastHeight = wantedHeight
    onMomentChanged: if (moment !== "") lastMoment = moment

    height: drawn
    clip: true
    visible: drawn > 0.5

    OsdLevel {
        id: level
        width: implicitWidth
        height: Theme.px(46)
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.bottomEdge ? parent.height - height : 0
        block: Theme.px(12)
        transform: Translate { x: level.give }
        opacity: root.lastMoment === "level" ? root.clearness : 0
        visible: opacity > 0
        Behavior on opacity {
            enabled: root.active && !Theme.reducedMotion
            NumberAnimation { duration: Theme.quick }
        }
    }
    MouseArea {
        anchors.fill: parent
        enabled: root.moment === "level"
        visible: enabled
        onWheel: wheel => level.turn(wheel.angleDelta.y / 120)
    }
    HoverHandler { id: over; enabled: root.moment === "notice" }

    // Left alone for a while it folds into its mark beside the clock, where it
    // waits for as long as it takes.
    Timer {
        interval: 20000
        running: root.moment === "ask" && !asking.hovered
        onTriggered: Agents.fold(root.ask.id)
    }
    IslandAsk {
        id: question
        objectName: "islandAsk"
        host: root.host
        // Kept until the room has closed around it.
        property var kept: null
        readonly property var asked: root.ask
        onAskedChanged: if (asked && (!kept || kept.id !== asked.id)) kept = asked
        ask: kept
        waiting: Agents.pending.length
        width: root.cardWidth + 2 * root.margin
        height: implicitHeight
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.bottomEdge ? parent.height - height : root.above
        opacity: root.lastMoment === "ask" ? root.clearness : 0
        visible: opacity > 0
        enabled: root.moment === "ask"
        HoverHandler { id: asking }
    }
    // The pointer stayed on it: it has been read. Passing over it doesn't count.
    Timer {
        interval: Theme.slow
        running: over.hovered && root.notice !== null
        onTriggered: Notifs.handled(root.notice.key)
    }

    // Behind this one: the list under the bell has them all.
    Item {
        id: rest
        visible: root.more > 0
        width: card.width
        height: Theme.px(26)
        anchors.horizontalCenter: parent.horizontalCenter
        y: card.y + card.height
        opacity: card.opacity
        activeFocusOnTab: false
        Accessible.role: Accessible.Button
        Accessible.name: I18n.format("%1 more notifications", [root.more])
        Accessible.onPressAction: open()
        function open() {
            Popouts.openPanel("notifications", "center", undefined, root.screenName);
        }
        Text {
            anchors.centerIn: parent
            text: I18n.format("+%1 more", [root.more])
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightMedium
            font.features: Theme.tabularNumberFeatures
            color: pointed.over ? Theme.textHi : Theme.textDim
        }
        PointerCheck {
            id: pointed
            host: root.host
            target: rest
            hovered: true
        }
        MouseArea {
            anchors.fill: parent
            enabled: root.moment === "notice"
            cursorShape: Qt.PointingHandCursor
            onClicked: rest.open()
        }
    }

    Item {
        id: card
        property real shownFor: 1
        width: root.cardWidth
        height: face.item ? (face.item as NotifCard).contentHeight : 0
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.bottomEdge ? parent.height - height - (root.more > 0 ? rest.height : root.margin) : root.above
        opacity: root.lastMoment === "notice" ? root.clearness * shownFor
            * Math.max(0.25, 1 - Math.abs(slide) / Math.max(1, width * 0.7)) : 0
        visible: opacity > 0
        enabled: root.moment === "notice"
        property real slide: 0
        transform: Translate { x: card.slide }
        Behavior on slide {
            enabled: !swipe.active && !Theme.reducedMotion
            NumberAnimation { duration: Theme.popoutFadeInDuration; easing.type: Easing.OutCubic }
        }

        DragHandler {
            id: swipe
            target: null
            yAxis.enabled: false
            dragThreshold: Theme.scaled(10)
            onTranslationChanged: if (active) card.slide = translation.x
            onActiveChanged: {
                if (active)
                    return;
                if (Math.abs(card.slide) >= card.width * 0.32 && root.notice)
                    Notifs.dismiss(root.notice);
                card.slide = 0;
            }
        }

        Loader {
            id: face
            anchors.fill: parent
            active: root.entry !== null
            sourceComponent: NotifCard {
                objectName: "islandNotice"
                entry: root.notice && root.entry && root.notice.key === root.entry.key ? root.notice : root.entry
                nowMs: WallClock.date.getTime()
                style: ({
                    face: Theme.fontMenu,
                    header: Theme.typography.notification,
                    body: Theme.typography.notification,
                    bodyColor: Theme.icon,
                    bodyLines: Settings.notifBodyLines,
                    bodyLeading: 1.15,
                    stampFace: Theme.fontMono,
                    stampSize: Theme.fontMicro,
                    target: Theme.scaled(24),
                    closeAlways: false,
                    close: Theme.scaled(16, Theme.typeScale),
                    closeColor: Theme.textLow,
                    pill: Theme.fontTiny
                })
                padH: Theme.px(12)
                padV: Theme.px(10)
                showIcon: Settings.notifIcons
                iconExtent: Theme.scaled(34)
                iconSize: Theme.scaled(24, Theme.typeScale)
                framedIcon: true
                expandTextOnHover: true
                radius: Theme.px(15)
                color: root.critical ? Theme.redBgSoft : hovered && actionable ? Theme.hairlineSoft : "transparent"
                border.width: root.critical ? 1 : 0
                border.color: Theme.redBorder
                onActivated: {
                    if (Notifs.canActivate(entry))
                        Notifs.activate(entry);
                    else
                        Popouts.openPanel("notifications", "center", undefined, root.screenName);
                }
                onCloseRequested: Notifs.dismiss(entry)

                Rectangle {
                    visible: Settings.notifProgress && !root.critical
                    anchors.bottom: parent.bottom
                    x: parent.radius
                    width: parent.width - 2 * x
                    height: 2
                    radius: 1
                    color: Theme.activeFill
                    Rectangle {
                        id: remains
                        height: parent.height
                        radius: 1
                        color: Theme.accent
                        property real part: 1
                        width: parent.width * part
                        NumberAnimation on part {
                            running: life.running && Settings.notifProgress
                            from: root.notice ? Format.clamp01(root.span / Math.max(1, Notifs.timeoutFor(root.notice))) : 0
                            to: 0
                            duration: Math.max(1, root.span)
                        }
                    }
                }
            }
        }
    }
}
