pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Services.Notifications
import Quickshell.Wayland
import "Common"
import "Common/Format.js" as Format
import "Common/NotifHolds.js" as Holds
import "Common/NotifPolicy.js" as NotifPolicy
import "Welcome" as Guide

// One source-grouped, bounded popup surface per output. Decks stay on the
// display chosen on arrival. Hover or explicit expansion pauses all members;
// critical cards wait for dismissal. Popups never take keyboard focus;
// keyboard interaction is available in the drawer's Notifications tab
// (Super+N). Notifications the group bounds kept off the stack are counted
// on a "+n more" chip that opens that tab, and while the drawer is open over
// this corner new arrivals go to it instead (NotifPolicy.drawerRoute).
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
        return NotifPolicy.guideRoute(toasts.guide, entry.screenName, Notifs.stays(entry)) === "centre";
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
                // The clock's island shows them itself where it is in view.
                items: Island.showsNotices(root.screenName) ? []
                    : group.items.filter(entry => root.modelData.screen && entry.screenName === root.modelData.screen.name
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
            // Density scales the card's inner padding and content gap.
            readonly property int padV: Theme.scaled(Settings.notifDensity === "compact" ? 8
                : Settings.notifDensity === "roomy" ? 15 : 11)
            readonly property int padH: Theme.scaled(Settings.notifDensity === "compact" ? 10
                : Settings.notifDensity === "roomy" ? 16 : 12)

            // Toast and history messages use the shared notification role. The
            // body follows the Body preview setting (NotifHelpers.bodyLineLimit
            // gives a line back to the card's buttons); × takes the time's
            // place while the pointer is on the card.
            readonly property var cardStyle: ({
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
            implicitHeight: headroom + Math.max(0, Math.min(reservedListHeight + listPad * 2 + shadowRoom,
                root.screen ? root.screen.height - Theme.barHeight - 32 : 800,
                band.end - band.start + listPad * 2 + shadowRoom))
            exclusionMode: ExclusionMode.Ignore
            color: "transparent"

            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "qs-notifications"
            // OnDemand can take focus on hover (including a popup appearing
            // beneath the pointer) with Hyprland's focus-follows-mouse policy.
            // Mouse actions still work without giving this surface the keyboard.
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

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
                spacing: 8
                interactive: contentHeight > height
                // Only a stack taller than the screen scrolls and needs its
                // edges cut; otherwise the cards' shadows spill past the list.
                clip: interactive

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
                            width: chipLabel.implicitWidth + Theme.controlSpacing * 3
                            height: Theme.chipHeight
                            radius: Theme.chipRadius
                            color: chipMouse.containsMouse ? Theme.surfaceMenu : Theme.panelSurface
                            // The same edge as the cards it counts.
                            border.width: Math.max(1, Theme.surfaceBorderWidth)
                            border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke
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
                                font.pixelSize: Theme.typography.metadata
                                font.weight: Theme.weightMedium
                                font.features: Theme.tabularNumberFeatures
                                color: chipMouse.containsMouse ? Theme.textHi : Theme.textMid
                            }

                            MouseArea {
                                id: chipMouse
                                anchors.fill: parent
                                // A 32 px target around the 28 px chip.
                                anchors.topMargin: Math.min(0, (chip.height - Theme.inlineActionHeight) / 2)
                                anchors.bottomMargin: Math.min(0, (chip.height - Theme.inlineActionHeight) / 2)
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: chip.open()
                            }
                        }
                    }
                }

                // ScriptModel diffs by entry identity, so removing one toast reuses
                // the surviving delegates instead of recreating them — a plain array
                // model would reset every card's countdown (and hover state) whenever
                // a sibling expired.
                model: ScriptModel {
                    values: root.groupKeys
                }

                delegate: Column {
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
                    property bool expandedByUser: false
                    property bool focusedWithin: false
                    // Focus can transfer between two controls while a model
                    // rebuild destroys another card. Coalesce owner claims so
                    // neither transfer collapses the deck nor teardown writes
                    // a reactive counter inside the screenGroups binding.
                    readonly property var focusHolds: Holds.create(callback => Qt.callLater(callback),
                        groups => { deck.focusedWithin = !!groups.focus; })
                    readonly property bool expanded: expandedByUser || deckHover.hovered || focusedWithin
                    width: ListView.view.width
                    spacing: 4
                    onExpandedChanged: Notifs.holdGroup(modelData, expanded, deck)
                    Component.onCompleted: Notifs.holdGroup(modelData, expanded, deck)
                    Component.onDestruction: {
                        focusHolds.dispose();
                        Notifs.holdGroup(modelData, false, deck);
                    }
                    HoverHandler { id: deckHover }
                    Keys.onEscapePressed: { expandedByUser = false; }

                    Flow {
                        width: parent.width
                        spacing: 4
                        NotifButton {
                            id: expandGroup
                            floating: true
                            visible: deck.group.items.length > 1
                            text: (deck.expandedByUser ? I18n.tr("Collapse group") : I18n.tr("Expand group"))
                                + " · " + deck.group.items.length
                            Accessible.description: deck.group.app
                            onActiveFocusChanged: deck.focusHolds.set(expandGroup, "focus", activeFocus)
                            Component.onDestruction: deck.focusHolds.set(expandGroup, "focus", false)
                            onTriggered: deck.expandedByUser = !deck.expandedByUser
                        }
                        NotifButton {
                            id: dismissGroup
                            floating: true
                            visible: deck.group.items.length > 1
                            text: I18n.tr("Dismiss group")
                            Accessible.description: deck.group.app
                            onActiveFocusChanged: deck.focusHolds.set(dismissGroup, "focus", activeFocus)
                            Component.onDestruction: deck.focusHolds.set(dismissGroup, "focus", false)
                            onTriggered: Notifs.dismissPopupGroup(deck.modelData)
                        }
                    }

                    Repeater {
                        model: ScriptModel { values: deck.group.items }
                        delegate: Item {
                            id: slot
                            required property var modelData
                            required property int index
                            readonly property bool stacked: index === 0
                                && deck.group.items.length > 1 && !deck.expanded
                            readonly property int stackDepth: stacked
                                ? Math.min(2, deck.group.items.length - 1) : 0
                            visible: index === 0 || deck.expanded
                            width: deck.width
                            implicitHeight: visible ? card.height + stackDepth * Theme.scaled(6) : 0
                            readonly property bool critical: modelData.urgency === NotificationUrgency.Critical
                            readonly property int total: Notifs.timeoutFor(modelData)
                            // A critical one and a reminder wait for an answer.
                            readonly property bool stays: Notifs.stays(modelData)
                            readonly property bool showProgress: Settings.notifProgress && !stays
                            property int remaining: Notifs.timeoutFor(modelData)

                            // NumberAnimation.pause preserves the remaining duration; stopping
                            // and restarting a sequential animation can accidentally expire a
                            // card after hover. Each live slot owns exactly one countdown.
                            NumberAnimation {
                                id: life
                                target: slot
                                property: "remaining"
                                from: slot.total
                                to: 0
                                duration: slot.total
                                running: !slot.stays && !deck.leaving
                                paused: !slot.stays && deck.expanded && !deck.leaving
                                onFinished: {
                                    if (deck.leaving)
                                        return;
                                    deck.kept = true;
                                    Notifs.hideToast(slot.modelData, true);
                                }
                            }

                            // Tactile depth peek cards underneath a collapsed group's lead toast.
                            Rectangle {
                                visible: slot.stackDepth >= 2
                                x: Theme.scaled(16)
                                y: Theme.scaled(12)
                                width: Math.max(0, card.width - Theme.scaled(32))
                                height: card.height
                                radius: card.radius
                                color: Theme.panelSurface
                                opacity: 0.45
                                border.width: Math.max(1, Theme.surfaceBorderWidth)
                                border.color: Theme.surfaceBorderWidth > 0
                                    ? Theme.surfaceBorderColor : Theme.stroke
                            }

                            Rectangle {
                                visible: slot.stackDepth >= 1
                                x: Theme.scaled(8)
                                y: Theme.scaled(6)
                                width: Math.max(0, card.width - Theme.scaled(16))
                                height: card.height
                                radius: card.radius
                                color: Theme.panelSurface
                                opacity: 0.72
                                border.width: Math.max(1, Theme.surfaceBorderWidth)
                                border.color: Theme.surfaceBorderWidth > 0
                                    ? Theme.surfaceBorderColor : Theme.stroke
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
                                entry: Privacy.preview(slot.modelData)
                                style: root.cardStyle
                                nowMs: root.now
                                padH: root.padH
                                padV: root.padV
                                showIcon: Settings.notifIcons && !Privacy.masking
                                iconExtent: Theme.scaled(34)
                                iconSize: Theme.scaled(24, Theme.typeScale)
                                framedIcon: true
                                expandTextOnHover: true
                                keyboardEnabled: false
                                onHoldsFocusChanged: deck.focusHolds.set(card, "focus", holdsFocus)
                                Component.onDestruction: deck.focusHolds.set(card, "focus", false)
                                x: swipeX
                                width: parent.width
                                height: contentHeight
                                radius: Theme.panelRadius
                                clip: true
                                opacity: Math.max(0.25, 1 - Math.abs(swipeX) / Math.max(1, width * 0.7))
                                readonly property color baseSurface: hovered ? Theme.surfaceMenu : Theme.panelSurface
                                color: slot.critical ? Qt.tint(baseSurface, Theme.redBgSoft) : baseSurface
                                border.width: Math.max(1, Theme.surfaceBorderWidth)
                                border.color: slot.critical ? Theme.redBorder
                                    : Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke
                                onActivated: if (!Privacy.masking) Notifs.activate(slot.modelData)
                                onCloseRequested: Island.active ? InboxSession.dismiss([slot.modelData]) : Notifs.dismiss(slot.modelData)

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
                                                Island.active ? InboxSession.dismiss([slot.modelData]) : Notifs.dismiss(slot.modelData);
                                            } else {
                                                card.swipeX = 0;
                                            }
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: slot.showProgress
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.leftMargin: card.padH
                                    anchors.rightMargin: card.padH
                                    anchors.bottomMargin: card.padV / 2
                                    height: 2
                                    radius: 1
                                    color: Theme.activeFill
                                    Rectangle {
                                        height: parent.height
                                        width: slot.total > 0 ? parent.width * Format.clamp01(slot.remaining / slot.total) : 0
                                        radius: 1
                                        color: Theme.accent
                                    }
                                }

                                // Subtle overhead glass skylight wash inside floating toast cards.
                                Rectangle {
                                    visible: Theme.glassActive
                                    anchors.fill: parent
                                    radius: parent.radius
                                    gradient: Gradient {
                                        GradientStop { position: 0.0; color: Theme.cardSheenTop }
                                        GradientStop { position: 0.48; color: "transparent" }
                                    }
                                }

                                // One-shot chamfered frosted arrival sheen sweep when a new
                                // toast arrives while Theme.opticalEffects is enabled (0 fps after).
                                Rectangle {
                                    id: arrivalSheen
                                    z: 40
                                    y: -card.height * 0.35
                                    width: Math.max(Theme.scaled(84), card.width * 0.36)
                                    height: card.height * 1.7
                                    rotation: 16
                                    visible: arrivalSheenAnim.running
                                    gradient: Gradient {
                                        orientation: Gradient.Horizontal
                                        GradientStop { position: 0.0; color: "transparent" }
                                        GradientStop {
                                            position: 0.5
                                            color: Theme.dark ? Qt.rgba(0.68, 0.90, 1.0, 0.16) : Qt.rgba(1, 1, 1, 0.48)
                                        }
                                        GradientStop { position: 1.0; color: "transparent" }
                                    }

                                    NumberAnimation {
                                        id: arrivalSheenAnim
                                        target: arrivalSheen
                                        property: "x"
                                        from: -arrivalSheen.width
                                        to: card.width + arrivalSheen.width * 0.3
                                        duration: Theme.slow
                                        easing.type: Easing.OutCubic
                                        running: false
                                    }

                                    Component.onCompleted: {
                                        if (Theme.opticalEffects)
                                            arrivalSheenAnim.start();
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
    }
}
