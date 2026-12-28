pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Notifications
import Quickshell.Wayland
import "Common"
import "Popovers"
import "Common/NotifHolds.js" as Holds
import "Common/NotifPolicy.js" as NotifPolicy
import "Welcome" as Guide

// One source-grouped, bounded popup surface per output. Decks stay on the
// display chosen on arrival. Several messages from one app are one card: the
// newest with two edges behind it, and the older ones as rows inside it once
// it is asked to show them. The pointer on it, or having it open, pauses all
// of them; critical ones wait for dismissal. Popups never take keyboard focus,
// except while a reply is being typed in one; keyboard interaction is
// available in the drawer's Notifications tab (Super+N). Notifications the
// group bounds kept off the stack are counted on a "+n more" that opens that
// tab, and while the drawer is open over this corner new arrivals go to it
// instead (NotifPolicy.drawerRoute).
//
// A toast is a separate floating surface over whatever window is under it,
// so it always draws an edge: the person's panel border when one is set,
// otherwise a 1 px hairline, plus a shadow while glass is off.
Scope {
    id: toasts

    // ---- the welcome guide (NotifPolicy.guideRoute) ----------------------
    // The full-screen guide keeps Offline, the language and its close button
    // in a top bar exactly where toasts appear. While it covers an output, an
    // ordinary toast there goes quietly to the notification centre: it stays
    // in history and counts as unread on the drawer's Notifications tab. A
    // critical one still shows, moved clear of the guide's top bar or footer.
    readonly property var guide: ({
        shown: Welcome.open && !Welcome.aside,
        screen: Welcome.screenName
    })

    function underGuide(entry) {
        return NotifPolicy.guideRoute(toasts.guide, entry.screenName,
            entry.urgency === NotificationUrgency.Critical) === "centre";
    }

    function retireUnderGuide() {
        for (const entry of Notifs.toasts.filter(item => toasts.underGuide(item))) {
            Notifs.hideToast(entry, false);
            Notifs.unreadKeys = NotifPolicy.markKey(Notifs.unreadKeys, entry.key);
        }
    }

    onGuideChanged: retireUnderGuide()

    // On small displays a bottom corner toast can overlap the open panel.
    readonly property var assistant: ({
        shown: Assistant.present && Assistant.panelArea !== null,
        screen: Assistant.screenName,
        area: Assistant.panelArea
    })

    // The windows below never draw these; retiring them waits a turn so the
    // service is not written from inside its own change signal.
    Connections {
        target: Notifs

        function onToastsChanged() {
            Qt.callLater(toasts.retireUnderGuide);
        }
    }

    Variants {
        model: Screens.layerSurfaceModel
        delegate: PanelWindow {
            id: root
            required property var modelData
            // Select by the Variants output, never the live PanelWindow screen.
            // Mapping the window emits screenChanged synchronously, even for the
            // same output; reading that property here closes a cycle via visible.
            readonly property var screenGroups: Notifs.toastGroups.map(group => ({
                key: group.key, app: group.app,
                items: group.items.filter(entry => root.modelData.screen && entry.screenName === root.modelData.screen.name
                    && !toasts.underGuide(entry))
            })).filter(group => group.items.length > 0)
            readonly property var groupKeys: screenGroups.map(group => group.key)
            readonly property string screenName: root.modelData.screen ? root.modelData.screen.name : ""
            readonly property int overflowCount: Notifs.toastOverflow[root.screenName] || 0

            readonly property bool onTop: Settings.notifPosition.indexOf("top") === 0
            readonly property bool onLeft: Settings.notifPosition.indexOf("left") !== -1
            readonly property bool barSameEdge: Screens.hasBar(root.screen)
                && (Settings.position === "top") === onTop
            // A critical toast over the guide keeps clear of its top bar (or,
            // for bottom corners, its footer); the guide covers the bar.
            readonly property bool guideCovers: NotifPolicy.guideCovers(toasts.guide, root.screenName)
            readonly property int guideInset: guideCovers
                ? NotifPolicy.guideInset(root.modelData.screen ? root.modelData.screen.height : 0,
                    Guide.Kiosk.zoom, root.onTop) : 0
            // How far in from its edge the surface starts: past the guide's
            // bar, or a bar on the same edge.
            readonly property int edgeInset: root.guideCovers ? root.guideInset
                : root.barSameEdge ? Theme.barTopMargin + Theme.barHeight : 0
            // The strip of a bar on the same edge. The surface reaches over
            // it, for a toast whose time is up to fly into the bell there;
            // nothing else is ever drawn in it, and it takes no click.
            readonly property int headroom: root.barSameEdge && !root.guideCovers ? root.edgeInset : 0
            readonly property int outputWidth: root.modelData.screen ? root.modelData.screen.width : 0
            readonly property int outputHeight: root.modelData.screen ? root.modelData.screen.height : 0
            // The list's band, as distances from the surface's edge, kept off
            // the assistant panel on this output. The surface adds the
            // list's padding and the shadow room around it.
            readonly property var band: NotifPolicy.assistantClearance(toasts.assistant, {
                screen: root.screenName,
                left: root.onLeft ? 0 : root.outputWidth - root.implicitWidth,
                right: root.onLeft ? root.implicitWidth : root.outputWidth,
                start: root.edgeInset + root.listPad,
                end: root.outputHeight - root.listPad - root.shadowRoom,
                height: root.outputHeight,
                atTop: root.onTop
            }, root.listPad + root.shadowRoom, Theme.scaled(NotifPolicy.ASSISTANT_MIN_ROOM))
            // Density scales the card's inner padding.
            readonly property int padV: Theme.scaled(Settings.notifDensity === "compact" ? 8
                : Settings.notifDensity === "roomy" ? 16 : 12)
            readonly property int padH: Theme.scaled(Settings.notifDensity === "compact" ? 10
                : Settings.notifDensity === "roomy" ? 17 : 12)

            // The glass every card, and the edge of what is behind it, is made
            // of: white in daylight, where the shell's grey reads as disabled.
            readonly property color glass: Theme.dark ? Theme.panelSurface : Theme.surfaceStrong
            readonly property int edgeWidth: Math.max(1, Theme.surfaceBorderWidth)
            readonly property color edge: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke

            // Keep the layer mapped through the final card's remove transition.
            visible: root.screenGroups.length > 0 || reservedListHeight > 0
            screen: modelData.screen
            anchors {
                top: root.onTop
                bottom: !root.onTop
                left: root.onLeft
                right: !root.onLeft
            }
            // PanelWindow.margins is a Quickshell group qmllint cannot resolve. The
            // card carries its own stable 10px edge gutter; these margins only clear
            // a bar on the same edge, the guide, or the assistant panel.
            // qmllint disable unqualified
            margins.top: root.onTop ? root.band.start - root.listPad - root.headroom : 0
            margins.bottom: !root.onTop ? root.band.start - root.listPad - root.headroom : 0
            // qmllint enable unqualified

            // end-4's two current notification styles land around 344–390 logical px.
            // This shell used 420, which made short messages read like empty banners.
            // Keep a little more room than the compact reference while still adapting
            // to unusually narrow outputs.
            readonly property int edgeMargin: Math.max(10, Theme.barSideMargin)
            // Room beside and below the stack for the cards' shadow, and the
            // list's own gap to the surface's edges.
            readonly property int windowPad: 16
            readonly property int shadowRoom: 8
            readonly property int listPad: 12
            readonly property int cardWidth: Math.max(1, Math.min(Theme.scaled(380, Theme.contentScale),
                root.screen ? root.screen.width - edgeMargin - windowPad : 380))
            implicitWidth: cardWidth + edgeMargin + windowPad
            // Keep the old height just long enough for ListView's exit transition.
            // Without this reserve the layer surface shrinks before the departing
            // delegate can paint its slide/fade.
            property real reservedListHeight: 0
            // Never below zero: before the screen attaches the band has no
            // height yet (outputHeight 0) while its inset already counts.
            // Rounded up: a surface has whole pixels, and a list that is a
            // fraction too long for it would cut its last card's edge.
            implicitHeight: headroom + Math.ceil(Math.max(0, Math.min(reservedListHeight + listPad * 2 + shadowRoom,
                root.screen ? root.screen.height - Theme.barHeight - 32 : 800,
                band.end - band.start + listPad * 2 + shadowRoom)))
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"

            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "qs-notifications"
            // OnDemand can take focus on hover (including a popup appearing
            // beneath the pointer) with Hyprland's focus-follows-mouse policy.
            // Mouse actions still work without giving this surface the keyboard:
            // only a click in a reply's field asks for it, and then as the
            // launcher does (LauncherWindow.qml): Exclusive takes it, and once
            // the window has it the grab lets a click elsewhere end it.
            WlrLayershell.keyboardFocus: root.typist === null ? WlrKeyboardFocus.None
                : grab.active ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive

            // The field a reply is being typed in.
            property NotifReply typist: null
            readonly property bool keyboardActive: root.contentItem.Window.active
            property bool grabReady: false
            onTypistChanged: grabReady = typist !== null && keyboardActive
            onKeyboardActiveChanged: if (keyboardActive && typist !== null) grabReady = true

            function type(field, typing) {
                if (typing)
                    typist = field;
                else if (typist === field)
                    typist = null;
            }

            HyprlandFocusGrab {
                id: grab
                active: root.typist !== null && root.grabReady
                windows: [root]
                onCleared: {
                    if (root.typist)
                        root.typist.escaped();
                }
            }

            mask: Region {
                item: toastList.contentItem
            }

            property real now: Date.now()

            Timer {
                interval: 30000
                repeat: true
                running: root.visible
                onTriggered: root.now = Date.now()
            }

            function syncListHeight() {
                const next = toastList.contentHeight;
                if (next >= reservedListHeight) {
                    shrinkTimer.stop();
                    reservedListHeight = next;
                } else {
                    shrinkTimer.restart();
                }
            }

            // Until the last way out has been drawn.
            Timer {
                id: shrinkTimer
                interval: Theme.calm + Theme.quick
                onTriggered: root.reservedListHeight = toastList.contentHeight
            }

            // ---- the way out ------------------------------------------------
            // A toast whose time is up stays in the bell's list, so it goes to
            // the bell: small and gone as it gets there. One that is dismissed
            // goes aside, the way it was pushed. Without a bell in reach, or
            // with Reduce motion, there is only the latter, or its fade.
            Timer {
                id: landing
                interval: Theme.calm - Theme.quick
                onTriggered: Notifs.landed(root.screenName)
            }

            function wayOut(deck: var): var {
                if (deck === null)
                    return { x: 0, y: 0, scale: 1, length: 0, fade: 0, flies: false };
                const aside = Theme.reducedMotion ? 0 : Theme.leaveTravel * deck.push;
                const bell = deck.kept && !Theme.reducedMotion ? Notifs.bellOn(root.screenName) : -1;
                const left = root.onLeft ? 0 : root.outputWidth - root.width;
                if (root.headroom === 0 || bell < left + root.listPad || bell > left + root.width - root.listPad)
                    return { x: deck.x + aside, y: deck.y, scale: 1, length: Theme.brief, fade: Theme.brief, flies: false };
                const middle = deck.mapToItem(null, deck.width / 2, deck.height / 2);
                const strip = Theme.barTopMargin + Theme.barHeight / 2;
                const bellY = root.onTop ? strip - (root.band.start - root.listPad - root.headroom)
                    : root.height + (root.band.start - root.listPad - root.headroom) - strip;
                return { x: deck.x + bell - left - middle.x, y: deck.y + bellY - middle.y, scale: 0.08,
                    length: Theme.calm, fade: Theme.quick, flies: true };
            }

            ListView {
                id: toastList
                anchors.top: root.onTop ? parent.top : undefined
                anchors.topMargin: root.listPad + root.headroom
                anchors.bottom: root.onTop ? undefined : parent.bottom
                anchors.bottomMargin: root.listPad + root.headroom
                anchors.left: root.onLeft ? parent.left : undefined
                anchors.leftMargin: root.edgeMargin
                anchors.right: root.onLeft ? undefined : parent.right
                anchors.rightMargin: root.edgeMargin
                width: root.cardWidth
                height: Math.min(root.reservedListHeight, root.height - root.headroom - root.listPad * 2 - root.shadowRoom)
                spacing: Theme.scaled(11)
                interactive: contentHeight > height
                // Only a stack taller than the screen scrolls and needs its
                // edges cut; otherwise the cards' shadows spill past the list.
                clip: interactive

                // A card that changes size while the others are still moving
                // aside for it leaves them where they were headed. Once they
                // are there, the smallest change of size lays them out again.
                property bool nudged: false
                Timer {
                    id: settle
                    interval: Theme.expandDuration + Theme.quick * 2
                    onTriggered: toastList.nudged = !toastList.nudged
                }

                onContentHeightChanged: root.syncListHeight()
                Component.onCompleted: root.syncListHeight()

                // A toast arrives like a bar popout: a short slide in from
                // the screen edge with a fade. Reduced motion keeps only the
                // fade, with no sideways travel at all.
                add: Transition {
                    ParallelAnimation {
                        NumberAnimation {
                            property: "opacity"
                            from: 0
                            to: 1
                            duration: Theme.popoutFadeInDuration
                            easing.type: Easing.OutCubic
                        }
                        NumberAnimation {
                            property: "x"
                            from: Theme.reducedMotion ? 0 : root.onLeft ? -18 : 18
                            to: 0
                            duration: Theme.popoutOpenDuration
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.easeOutCurve
                        }
                    }
                }

                addDisplaced: Transition {
                    NumberAnimation {
                        property: "y"
                        duration: Theme.expandDuration
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.springCurve
                    }
                }

                remove: Transition {
                    id: removal
                    readonly property var way: root.wayOut(removal.ViewTransition.item)

                    ParallelAnimation {
                        SequentialAnimation {
                            PauseAnimation { duration: removal.way.length - removal.way.fade }
                            NumberAnimation {
                                property: "opacity"
                                to: 0
                                duration: removal.way.fade
                                easing.type: Easing.InQuad
                            }
                        }
                        // Sideways first and then up: a small arc.
                        NumberAnimation {
                            property: "x"
                            to: removal.way.x
                            duration: removal.way.length
                            easing.type: removal.way.flies ? Easing.InOutQuad : Easing.InQuad
                        }
                        NumberAnimation {
                            property: "y"
                            to: removal.way.y
                            duration: removal.way.length
                            easing.type: Easing.InQuad
                        }
                        NumberAnimation {
                            property: "scale"
                            to: removal.way.scale
                            duration: removal.way.length
                            easing.type: Easing.InOutQuad
                        }
                        ScriptAction { script: if (removal.way.flies) landing.restart() }
                    }
                }

                // The others wait until most of it has gone: two texts passing
                // over each other can't be read.
                removeDisplaced: Transition {
                    SequentialAnimation {
                        PauseAnimation { duration: Theme.reducedMotion ? 0 : Theme.quick }
                        NumberAnimation {
                            property: "y"
                            duration: Theme.expandDuration
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.springCurve
                        }
                    }
                }

                // "+n more" sits at the stack's far end from the screen edge.
                header: root.onTop ? null : moreChip
                footer: root.onTop ? moreChip : null

                Component {
                    id: moreChip

                    Item {
                        width: toastList.width
                        height: root.overflowCount > 0 ? chip.height + toastList.spacing : 0
                        visible: root.overflowCount > 0

                        // Notifications the group bounds (Settings → Notifications →
                        // Grouped popups), a burst or a held deck kept off this
                        // stack. Like the cards it never takes keyboard focus.
                        Rectangle {
                            id: chip

                            anchors.right: root.onLeft ? undefined : parent.right
                            anchors.left: root.onLeft ? parent.left : undefined
                            y: root.onTop ? toastList.spacing : 0
                            width: chipLabel.implicitWidth + Theme.scaled(26)
                            height: Theme.inlineActionHeight
                            radius: height / 2
                            color: root.glass
                            border.width: root.edgeWidth
                            border.color: root.edge
                            Accessible.role: Accessible.Button
                            Accessible.name: I18n.format("%1 more notifications", [root.overflowCount])
                            Accessible.onPressAction: chip.open()

                            function open() {
                                Popouts.openPanel("notifications", undefined, undefined, root.screenName);
                            }

                            Text {
                                id: chipLabel
                                anchors.centerIn: parent
                                text: I18n.format("+%1 more", [root.overflowCount])
                                textFormat: Text.PlainText
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.secondary
                                font.weight: Theme.weightSemibold
                                font.features: Theme.tabularNumberFeatures
                                color: chipMouse.containsMouse ? Theme.textHi : Theme.textMid
                            }

                            MouseArea {
                                id: chipMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: chip.open()
                            }

                            OpticalRim {
                                anchors.fill: parent
                                radius: chip.radius
                                rimStrength: 0.8
                                grainStrength: 0.6
                            }
                        }
                    }
                }

                // ScriptModel diffs by entry identity, so removing one toast reuses
                // the surviving delegates instead of recreating them — a plain array
                // model would reset every card's time (and hover state) whenever
                // a sibling expired.
                model: ScriptModel {
                    values: root.groupKeys
                }

                delegate: Item {
                    id: deck
                    required property var modelData
                    readonly property var liveGroup: root.screenGroups.find(item => item.key === modelData) ?? null
                    // What it showed, for as long as it takes to go.
                    property var lastGroup: ({ key: modelData, app: "", items: [] })
                    onLiveGroupChanged: if (liveGroup) lastGroup = liveGroup
                    readonly property var group: liveGroup ?? lastGroup
                    readonly property bool leaving: liveGroup === null
                    enabled: !leaving
                    // Its time was up, so it stays in the bell's list.
                    property bool kept: false
                    // Which way it goes when it doesn't: 1 to the right.
                    property int push: root.onLeft ? -1 : 1
                    // Its older messages are out.
                    property bool opened: false
                    readonly property var items: NotifPolicy.leadFirst(group.items, NotificationUrgency.Critical)
                    readonly property var lead: items.length > 0 ? items[0] : null
                    readonly property var older: items.slice(1)
                    onOlderChanged: if (!leaving && older.length === 0) opened = false
                    property bool focusedWithin: false
                    // Focus can transfer between two controls while a model
                    // rebuild destroys another card. Coalesce owner claims so
                    // neither transfer lets the deck go nor teardown writes
                    // a reactive counter inside the screenGroups binding.
                    readonly property var focusHolds: Holds.create(callback => Qt.callLater(callback),
                        groups => { deck.focusedWithin = !!groups.focus; })
                    // Nothing leaves and nothing joins while somebody is at it.
                    readonly property bool held: opened || deckHover.hovered || focusedWithin || card.moreOpen
                    readonly property int edges: opened ? 0 : Math.min(2, older.length)
                    width: ListView.view.width
                    height: card.height + edges * Theme.scaled(6) + (toastList.nudged ? 0.01 : 0)
                    onHeldChanged: Notifs.holdGroup(modelData, held, deck)
                    Component.onCompleted: Notifs.holdGroup(modelData, held, deck)
                    Component.onDestruction: {
                        focusHolds.dispose();
                        Notifs.holdGroup(modelData, false, deck);
                    }
                    HoverHandler { id: deckHover }

                    // Each message has its own time, whether or not it is in
                    // view. NumberAnimation.pause preserves what is left of it;
                    // stopping and restarting a sequential animation can
                    // accidentally expire a card after hover.
                    Repeater {
                        model: ScriptModel { values: deck.group.items }
                        delegate: Item {
                            id: slot
                            required property var modelData
                            readonly property bool critical: modelData.urgency === NotificationUrgency.Critical
                            readonly property int total: Notifs.timeoutFor(modelData)
                            property int remaining: total

                            NumberAnimation {
                                target: slot
                                property: "remaining"
                                from: slot.total
                                to: 0
                                duration: slot.total
                                running: !slot.critical && !deck.leaving
                                paused: !slot.critical && deck.held && !deck.leaving
                                onFinished: {
                                    if (deck.leaving)
                                        return;
                                    deck.kept = true;
                                    Notifs.hideToast(slot.modelData, true);
                                }
                            }
                        }
                    }

                    // The edges of the cards behind it. Only what sticks out:
                    // the card itself is glass.
                    Repeater {
                        model: deck.edges
                        delegate: Item {
                            id: behind
                            required property int index
                            readonly property int inset: Theme.scaled(11) * (index + 1)
                            x: inset
                            // From the last whole pixel of the card, or what is
                            // behind both shows as a line between them.
                            y: Math.floor(card.height) - 1 + index * height
                            width: card.width - inset * 2
                            height: Theme.scaled(6)
                            opacity: index === 0 ? 1 : 0.65
                            clip: true

                            Rectangle {
                                y: parent.height - height
                                width: parent.width
                                height: Theme.scaled(27)
                                radius: Theme.controlTileRadius
                                color: root.glass
                                border.width: root.edgeWidth
                                border.color: root.edge
                            }
                        }
                    }

                    // Under the card, so a toast reads as floating over a
                    // dark window. Glass off only: with glass on the
                    // compositor blurs the whole layer, and a shadow in
                    // its margin reads as a haze band instead
                    // (desktop/hypr/looknfeel.lua).
                    RectangularShadow {
                        visible: !Theme.glassActive
                        anchors.fill: card
                        radius: card.radius
                        blur: Theme.scaled(14)
                        spread: 0
                        offset.y: Theme.scaled(3)
                        color: Theme.shadowColor
                    }

                    NotifCard {
                        id: card
                        property real swipeX: 0
                        // What it was, for as long as it takes to go.
                        entry: deck.lead || ({})
                        nowMs: root.now
                        padH: root.padH
                        padV: root.padV
                        bodyLines: Settings.notifBodyLines
                        showIcon: Settings.notifIcons
                        pictures: true
                        others: deck.older.length
                        folded: others > 0 && !deck.opened
                        rest: stackRest
                        onHoldsFocusChanged: deck.focusHolds.set(card, "focus", holdsFocus)
                        onTypingChanged: root.type(replyField, typing)
                        Component.onDestruction: deck.focusHolds.set(card, "focus", false)
                        x: swipeX
                        width: parent.width
                        height: contentHeight
                        onHeightChanged: settle.restart()
                        radius: Theme.controlCardRadius
                        opacity: Math.max(0.25, 1 - Math.abs(swipeX) / Math.max(1, width * 0.7))
                        color: root.glass
                        border.width: Math.max(1, Theme.surfaceBorderWidth)
                        border.color: root.edge
                        onActivated: {
                            if (folded)
                                deck.opened = true;
                            else
                                Notifs.activate(deck.lead);
                        }
                        onCloseRequested: {
                            if (folded)
                                Notifs.dismissPopupGroup(deck.modelData);
                            else
                                Notifs.dismiss(deck.lead);
                        }

                        Behavior on swipeX {
                            enabled: !swipeDrag.active && !Theme.reducedMotion
                            NumberAnimation {
                                duration: Theme.popoutFadeInDuration
                                easing.type: Easing.OutCubic
                            }
                        }

                        DragHandler {
                            id: swipeDrag
                            target: null
                            yAxis.enabled: false
                            dragThreshold: Theme.scaled(10)
                            onTranslationChanged: {
                                if (active)
                                    card.swipeX = translation.x;
                            }
                            onActiveChanged: {
                                if (!active) {
                                    if (Math.abs(card.swipeX) >= card.width * 0.32) {
                                        deck.kept = false;
                                        deck.push = card.swipeX < 0 ? -1 : 1;
                                        card.closeRequested();
                                    } else {
                                        card.swipeX = 0;
                                    }
                                }
                            }
                        }

                        // The older messages, and what can be done with all
                        // of them.
                        Component {
                            id: stackRest

                            Column {
                                topPadding: Theme.scaled(10)
                                spacing: Theme.scaled(10)

                                Rectangle {
                                    visible: deck.opened
                                    width: parent.width
                                    height: rows.height + Theme.scaled(8)
                                    radius: Theme.controlMarkRadius + Theme.scaled(3)
                                    color: Theme.controlTile
                                    border.width: Theme.cardEdgeWidth
                                    border.color: Theme.cardEdge

                                    Column {
                                        id: rows
                                        x: Theme.scaled(11)
                                        y: Theme.scaled(4)
                                        width: parent.width - x * 2

                                        Repeater {
                                            model: ScriptModel { values: deck.opened ? deck.older : [] }
                                            delegate: Item {
                                                id: row
                                                required property var modelData
                                                required property int index
                                                width: rows.width
                                                height: message.height

                                                Rectangle {
                                                    visible: row.index > 0
                                                    width: parent.width
                                                    height: 1
                                                    color: Theme.hairline
                                                }

                                                NotifCard {
                                                    id: message
                                                    width: parent.width
                                                    color: "transparent"
                                                    entry: row.modelData
                                                    nested: true
                                                    nowMs: root.now
                                                    bodyLines: Settings.notifBodyLines
                                                    padH: 0
                                                    padV: Theme.scaled(7)
                                                    onHoldsFocusChanged: deck.focusHolds.set(message, "focus", holdsFocus)
                                                    onTypingChanged: root.type(replyField, typing)
                                                    Component.onDestruction: deck.focusHolds.set(message, "focus", false)
                                                    onActivated: Notifs.activate(row.modelData)
                                                    onCloseRequested: Notifs.dismiss(row.modelData)
                                                }
                                            }
                                        }
                                    }
                                }

                                Row {
                                    x: card.indent
                                    spacing: Theme.scaled(5)

                                    PanelButton {
                                        height: Theme.scaled(27)
                                        radius: Theme.controlRowRadius
                                        activeFocusOnTab: false
                                        label: deck.opened ? I18n.tr("Show one") : I18n.format("Show all %1", [deck.items.length])
                                        accessibleName: label
                                        onTriggered: deck.opened = !deck.opened
                                    }

                                    PanelButton {
                                        height: Theme.scaled(27)
                                        radius: Theme.controlRowRadius
                                        activeFocusOnTab: false
                                        quiet: true
                                        label: I18n.tr("Clear")
                                        accessibleName: label
                                        onTriggered: Notifs.dismissPopupGroup(deck.modelData)
                                    }
                                }
                            }
                        }

                        OpticalRim {
                            anchors.fill: parent
                            z: 50
                            radius: card.radius
                            rimStrength: 0.8
                            grainStrength: 0.6
                        }
                    }
                }
            }
        }
    }
}
