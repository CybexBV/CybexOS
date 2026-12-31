pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/Format.js" as Format
import "../Common/IslandHelpers.js" as Helpers

// One card fills the island at a time: a message, reminder or screenshot.
// ClockIsland draws the surface. This decides what is in it and for how long.
//
// A card waits for the pointer, and a critical one and a reminder for an
// answer. The wheel goes through the others that wait. When its time is up, or
// it is swiped to the edge of the screen, it folds into the clock, where the
// bell counts it until read. Swiping aside offers a brief Undo.
Item {
    id: root

    required property Bar host
    // The widest it may be.
    required property real limit
    // How far the room is open, from the island's spring.
    required property real drawn
    required property bool paused
    property bool bottomEdge: false

    // A card's picture goes on to its mark beside the clock: which card, from
    // where and how large.
    signal folded(var card, Item mark)

    readonly property string screenName: host.outputName
    readonly property bool active: notice !== null && !paused
    readonly property real wantedWidth: active ? cardWidth + 2 * margin : 0
    readonly property real wantedHeight: active ? card.height + above + (crowd ? rest.height : margin) : 0
    readonly property real margin: Theme.px(8)
    readonly property real above: host.popoutActive ? Theme.px(1) : margin
    readonly property real cardWidth: Math.max(1, Math.min(limit - 2 * margin, Theme.px(390)))

    // ---- which card -------------------------------------------------------
    readonly property var toasts: Island.showsNotices(screenName)
        ? Notifs.toasts.filter(entry => entry.screenName === screenName) : []
    // A page that is open stays where it is; the screenshot waits for it.
    readonly property string shot: !Privacy.masking && Shelf.cardScreen === screenName && Island.showsShots(screenName)
        && !host.popoutActive ? Shelf.card : ""
    readonly property var cards: (shot !== "" ? [{ key: "shot:" + shot, sourceKey: "shot", kind: "screenshot",
        path: shot, entry: null }] : []).concat(toasts.map(entry => ({ key: entry.key, sourceKey: entry.sourceKey,
            kind: entry.reminder ? "reminder" : Notifs.stays(entry) ? "critical" : "message", path: "", entry: entry })))
    property var turn: ({ key: "", since: 0, seen: [] })
    readonly property var notice: cards.find(item => item.key === turn.key) ?? null
    readonly property bool critical: notice !== null && notice.kind === "critical"
    readonly property bool stays: notice !== null && Helpers.stays(notice.kind)
    // Drawn until the room has closed around it.
    property var shown: null
    // The message on it, as it is now: a sender can change it in place.
    property var message: null
    // Nothing is taken away from under the pointer, or while it is worked on.
    readonly property bool working: swipe.active || lift.active || replying || choosing
        || notice !== null && notice.kind === "screenshot" && (Shelf.answer === "reading" || Shelf.dragging)
    readonly property bool held: paused || over.hovered || working
    Binding {
        target: Island
        property: "busyCardScreen"
        value: root.screenName
        when: root.working
    }
    // The others that wait here, and those the group bounds kept off.
    readonly property int more: notice ? cards.length - 1 + (Notifs.toastOverflow[screenName] || 0) : 0
    readonly property int repeats: notice && notice.entry ? notice.entry.occurrences || 1 : 0
    // The wheel went through them: which one of them this is.
    property bool leafed: false
    // What it went past has been seen, and goes along when this one goes.
    property var passed: []
    readonly property bool crowd: more > 0

    // Changing bar style clears the cards and unloads the island in the same
    // turn. A timer owned by the tray drops the pending update with it.
    Timer {
        id: advanceSoon
        interval: 0
        onTriggered: root.advance()
    }

    onCardsChanged: advanceSoon.start()
    // During a level change or workspace switch, keep the current card and
    // its place in the queue. Hidden time never counts towards its minimum.
    property double pausedAt: 0
    onPausedChanged: {
        if (paused) {
            pausedAt = Date.now();
            again.stop();
        } else if (notice && pausedAt) {
            turn = { key: turn.key, since: turn.since + Date.now() - pausedAt, seen: turn.seen };
        }
    }
    onHeldChanged: {
        pace();
        if (!held)
            advanceSoon.start();
    }
    onRepeatsChanged: if (repeats > 1) begin()

    function advance() {
        if (paused || (held && notice))
            return;
        const next = Helpers.nextNotice(cards, turn, Date.now());
        again.stop();
        if (next.wait > 0) {
            again.interval = next.wait;
            again.start();
        }
        const other = next.key !== turn.key;
        turn = { key: next.key, since: next.since, seen: next.seen };
        for (const key of next.retire)
            retire(key);
        if (other) {
            leafed = false;
            way = 1;
            begin();
        }
    }

    // Its time is up: it stays under its mark, and its picture goes there.
    function retire(key) {
        const gone = cards.find(item => item.key === key);
        if (!gone)
            return;
        leave(gone);
        if (gone.entry)
            Notifs.hideToast(gone.entry, true);
        else
            Shelf.putAway();
    }

    function leave(gone) {
        const face = gone.entry ? messageFace.item as NotifCard : null, picture = gone.entry ? null : shotFace.item as IslandShot;
        if (shown && shown.key === gone.key && drawn > 1 && (face && face.showIcon || picture))
            folded(gone, face ? face.mark : picture.mark);
    }

    // Its time is up, and that of the earlier ones it stood for.
    function finish() {
        if (!notice || stays)
            return;
        const done = Helpers.group(cards, notice).filter(item => !Helpers.stays(item.kind)).map(item => item.key);
        for (const key of done.concat(passed.filter(item => done.indexOf(item) < 0)))
            retire(key);
        passed = [];
    }

    function putAway() {
        if (!notice || stays)
            return;
        leave(notice);
        if (notice.entry)
            Notifs.putAway(notice.entry);
        else
            Shelf.putAway();
    }

    Timer {
        id: again
        onTriggered: root.advance()
    }

    // ---- through what waits -----------------------------------------------
    // 1 forward and -1 back: the side a card comes from.
    property int way: 1

    function leaf(by) {
        const next = Helpers.beside(cards, turn.key, by);
        if (!notice || replying || next === turn.key)
            return;
        if (!stays && passed.indexOf(notice.key) < 0)
            passed = passed.concat([notice.key]);
        way = by;
        leafed = true;
        turn = { key: next, since: Date.now(), seen: [next].concat(turn.seen.filter(key => key !== next)) };
        begin();
    }

    WheelHandler {
        id: wheel
        property real sum: 0
        property double at: 0
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        enabled: root.cards.length > 1
        onWheel: event => {
            const now = Date.now();
            sum = now - at > 400 ? event.angleDelta.y : sum + event.angleDelta.y;
            // One card for one turn of the wheel, however far a touchpad goes.
            if (Math.abs(sum) < 100 || now - at < Theme.calm && sum !== event.angleDelta.y)
                return;
            at = now;
            root.leaf(sum < 0 ? 1 : -1);
            sum = 0;
        }
    }

    // A card takes focus only after the explicit shortcut. Hold it in
    // place and bind keys to this message, never to its replacement.
    property string picked: ""
    readonly property bool choosing: picked !== "" && host.islandKeyboard && picked === notice?.key
    function releaseKeys() {
        if (picked !== "") {
            picked = "";
            host.islandKeyboard = false;
        }
    }
    function focusMessage() {
        if (choosing) {
            releaseKeys();
            return true;
        }
        if (replying)
            return true;
        if (!active || !notice?.entry || notice.entry.reminder || notice.key !== shown?.key)
            return false;
        picked = notice.key;
        host.islandKeyboard = true;
        root.forceActiveFocus(Qt.ShortcutFocusReason);
        return true;
    }
    Keys.onPressed: event => {
        if (!choosing || event.modifiers !== Qt.NoModifier)
            return;
        const entry = notice.entry;
        if (event.key === Qt.Key_Escape) {
            releaseKeys();
        } else if (event.key === Qt.Key_Delete || event.key === Qt.Key_D) {
            releaseKeys();
            InboxSession.dismiss([entry]);
        } else if (event.key === Qt.Key_R && !Privacy.masking && entry.live && entry.notif?.hasInlineReply) {
            startReply();
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            releaseKeys();
            Popouts.openPanel("notifications", "center", undefined, screenName);
        } else {
            return;
        }
        event.accepted = true;
    }

    // ---- an answer --------------------------------------------------------
    property string answering: ""
    readonly property bool replying: answering !== "" && notice !== null && notice.key === answering && host.islandTyping

    Connections {
        target: Privacy
        function onMaskingChanged() { if (Privacy.masking) root.endReply(); }
    }
    function startReply() {
        answering = notice.key;
        host.islandTyping = true;
        releaseKeys();
    }
    function endReply() {
        if (answering === "")
            return;
        answering = "";
        host.islandTyping = false;
    }

    // ---- how long ---------------------------------------------------------
    property real span: 0
    property double from: 0
    readonly property real whole: !notice ? 0 : notice.entry ? Notifs.timeoutFor(notice.entry)
        : Helpers.lasts(notice.kind)

    function begin() {
        if (!notice)
            return;
        span = whole;
        life.stop();
        pace();
    }

    function pace() {
        if (life.running) {
            span = Math.max(Helpers.LEAST_SHOWN, span - (Date.now() - from));
            life.stop();
        }
        if (notice && !stays && !held && span > 0) {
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
    // From one card to the next the words fade and move on a little; the room
    // itself follows their height.
    onNoticeChanged: {
        if (picked && picked !== notice?.key)
            releaseKeys();
        if (!notice || notice.key !== answering)
            endReply();
        keepMessage();
        if (!notice) {
            swap.stop();
            passed = [];
            leafed = false;
            if (drawn <= 0)
                shown = null;
        } else if (!shown || shown.key === notice.key || drawn < 1 || Theme.reducedMotion) {
            swap.stop();
            shown = notice;
            card.shownFor = 1;
        } else if (!swap.running) {
            swap.start();
        }
    }
    onDrawnChanged: if (drawn <= 0 && !notice) shown = null
    onShownChanged: keepMessage()
    function keepMessage() {
        if (shown && shown.entry)
            message = notice && notice.key === shown.key ? notice.entry : shown.entry;
    }

    SequentialAnimation {
        id: swap
        ParallelAnimation {
            NumberAnimation { target: card; property: "shownFor"; to: 0; duration: Theme.quick; easing.type: Easing.InQuad }
            NumberAnimation { target: card; property: "drift"; to: -root.way * Theme.px(8); duration: Theme.quick; easing.type: Easing.InQuad }
        }
        ScriptAction {
            script: {
                if (root.notice)
                    root.shown = root.notice;
                card.drift = root.way * Theme.px(8);
            }
        }
        ParallelAnimation {
            NumberAnimation { target: card; property: "shownFor"; to: 1; duration: Theme.brief; easing.type: Easing.OutQuad }
            NumberAnimation { target: card; property: "drift"; to: 0; duration: Theme.brief; easing.type: Easing.OutCubic }
        }
        onStopped: {
            card.shownFor = 1;
            card.drift = 0;
        }
    }

    readonly property real clearness: Format.clamp01((drawn / Math.max(1, wantedHeight || lastHeight) - 0.3) / 0.7)
    property real lastHeight: 1
    onWantedHeightChanged: if (wantedHeight > 0) lastHeight = wantedHeight

    height: drawn
    clip: true
    visible: drawn > 0.5
    enabled: active

    HoverHandler { id: over; enabled: root.active }

    // The pointer stayed on it: it has been read. Passing over it doesn't count.
    Timer {
        interval: Theme.slow
        running: over.hovered && root.notice !== null && root.notice.entry !== null
        onTriggered: Notifs.handled(root.notice.key)
    }

    // Behind this one: the wheel goes through them, the list under the bell
    // has them all.
    Item {
        id: rest
        objectName: "islandMore"
        visible: root.crowd
        width: card.width
        height: Theme.px(26)
        anchors.horizontalCenter: parent.horizontalCenter
        y: card.y + card.height
        opacity: root.clearness
        activeFocusOnTab: false
        Accessible.role: Accessible.Button
        Accessible.name: I18n.format("%1 more notifications", [root.more])
        Accessible.onPressAction: open()
        function open() {
            Popouts.openPanel("notifications", "center", undefined, root.screenName);
        }
        Text {
            objectName: "islandCount"
            anchors.centerIn: parent
            text: root.leafed && root.cards.length > 1
                ? I18n.format("%1 of %2", [Helpers.pile(root.cards).indexOf(root.turn.key) + 1, root.cards.length])
                : I18n.format("+%1 more", [root.more])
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
            enabled: root.active
            cursorShape: Qt.PointingHandCursor
            onClicked: rest.open()
        }
    }

    Item {
        id: card
        property real shownFor: 1
        property real drift: 0
        readonly property bool message: root.shown !== null && root.shown.entry !== null
        width: root.cardWidth
        readonly property real keyHeight: root.choosing ? Theme.px(26) : 0
        height: message ? (messageFace.item ? (messageFace.item as NotifCard).contentHeight + keyHeight : 0)
            : shotFace.item ? (shotFace.item as IslandShot).contentHeight : 0
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.bottomEdge ? parent.height - height - (root.crowd ? rest.height : root.margin) : root.above
        opacity: root.clearness * shownFor * Math.max(0.25, 1 - Math.abs(slide) / Math.max(1, width * 0.7))
            * Math.max(0.25, 1 - Math.abs(raised) / Math.max(1, height))
        visible: opacity > 0
        enabled: root.active
        // Aside and towards the edge of the screen, under a finger or the pointer.
        property real slide: 0
        property real raised: 0
        transform: Translate { x: card.slide; y: card.raised + card.drift }
        Behavior on slide {
            enabled: !swipe.active && !Theme.reducedMotion
            NumberAnimation { duration: Theme.popoutFadeInDuration; easing.type: Easing.OutCubic }
        }
        Behavior on raised {
            enabled: !lift.active && !Theme.reducedMotion
            NumberAnimation { duration: Theme.popoutFadeInDuration; easing.type: Easing.OutCubic }
        }

        // One that waits for an answer gives a little and comes back.
        function give(distance) {
            return Math.max(-Theme.px(14), Math.min(Theme.px(14), distance * 0.2));
        }

        DragHandler {
            id: swipe
            target: null
            yAxis.enabled: false
            enabled: !root.replying && !Shelf.dragging
            dragThreshold: Theme.scaled(10)
            onTranslationChanged: if (active)
                card.slide = root.notice && root.notice.kind === "reminder" ? card.give(translation.x) : translation.x
            onActiveChanged: {
                if (active)
                    return;
                if (Math.abs(card.slide) >= card.width * 0.32 && root.notice) {
                    if (root.notice.entry)
                        InboxSession.dismiss([root.notice.entry]);
                    else
                        Shelf.putAway();
                }
                card.slide = 0;
            }
        }
        DragHandler {
            id: lift
            readonly property int edge: root.bottomEdge ? 1 : -1
            target: null
            xAxis.enabled: false
            enabled: !root.replying && !Shelf.dragging
            dragThreshold: Theme.scaled(10)
            onTranslationChanged: if (active)
                card.raised = root.stays || translation.y * edge < 0 ? card.give(translation.y) : translation.y
            onActiveChanged: {
                if (active)
                    return;
                if (card.raised * edge >= Theme.px(28))
                    root.putAway();
                card.raised = 0;
            }
        }

        Loader {
            id: shotFace
            anchors.fill: parent
            active: !Privacy.masking && root.shown !== null && !card.message
            sourceComponent: IslandShot {
                objectName: "islandShotCard"
                host: root.host
                path: root.shown ? root.shown.path : ""
            }
        }

        Loader {
            id: messageFace
            anchors.fill: parent
            anchors.bottomMargin: card.keyHeight
            active: card.message && root.message !== null
            sourceComponent: NotifCard {
                objectName: "islandNotice"
                inIsland: true
                entry: Privacy.preview(root.message)
                nowMs: WallClock.date.getTime()
                style: ({
                    face: Theme.fontMenu,
                    header: Theme.typography.notification,
                    body: Theme.typography.primary,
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
                padV: Theme.px(15)
                showIcon: Settings.notifIcons && !Privacy.masking
                iconExtent: Theme.scaled(34)
                iconSize: Theme.scaled(24, Theme.typeScale)
                framedIcon: true
                expandTextOnHover: true
                replyOffered: true
                replying: root.replying
                onReplyAsked: root.startReply()
                onReplyLeft: root.endReply()
                radius: Theme.px(15)
                color: root.critical ? Theme.redBgSoft : hovered && actionable ? Theme.hairlineSoft : "transparent"
                border.width: root.critical ? 1 : 0
                border.color: Theme.redBorder
                onActivated: {
                    if (Notifs.canActivate(entry))
                        Notifs.activate(entry);
                    else if (!entry.reminder)
                        Popouts.openPanel("notifications", "center", undefined, root.screenName);
                }
                onCloseRequested: InboxSession.dismiss([root.message])
            }
        }

        Text {
            objectName: "islandCardKeys"
            visible: root.choosing
            anchors.bottom: parent.bottom
            width: parent.width
            height: card.keyHeight
            horizontalAlignment: Text.AlignHCenter
            color: Island.ink
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            text: !Privacy.masking && root.notice?.entry?.live && root.notice.entry.notif?.hasInlineReply
                ? I18n.tr("R  Reply    D  Dismiss    Esc  Back") : I18n.tr("D  Dismiss    Esc  Back")
        }

        // How long it still stays.
        Rectangle {
            visible: Settings.notifProgress && !root.stays && root.active
            anchors.bottom: parent.bottom
            x: Theme.px(15)
            width: parent.width - 2 * x
            height: 2
            radius: 1
            color: Theme.activeFill
            Rectangle {
                height: parent.height
                radius: 1
                color: Theme.textDim
                property real part: 1
                width: parent.width * part
                NumberAnimation on part {
                    running: life.running && Settings.notifProgress
                    from: Format.clamp01(root.span / Math.max(1, root.whole))
                    to: 0
                    duration: Math.max(1, root.span)
                }
            }
        }
    }
}
