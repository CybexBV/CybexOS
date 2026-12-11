pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import "Common"
import "Assistant"
import "Popovers/Drawer"
import "Common/AssistantHelpers.js" as AssistantHelpers
import "Common/WandArcHelpers.js" as WandArcHelpers
import "Common/WorkspaceHelpers.js" as WorkspaceHelpers

// The Cybex OS Assistant on screen (docs/assistant.md): the character, and the
// box under it — the composer, the working box or the reply.
//
// One overlay surface covering the output the character is on, taking input
// only on the character and the box. A layer surface belongs to one output,
// so a drag that ends on another display moves the character there and the
// surface follows. The layer is neither blurred nor animated by Hyprland
// (looknfeel.lua), which is what makes a full-output surface affordable.
//
// Resting the pointer on him shows his status (Settings: assistantHover);
// a click or Super+I opens the box and gives it the keyboard. A click or
// Super+I on a closed box starts a new conversation (Assistant.openFresh).
//
// He keeps out of the way: dragged near a corner or side he lands there,
// pushed past a side edge he tucks away with only his hat showing, and a
// pointer that passes right across him without slowing, on out of his
// surroundings, makes him fade and lets clicks through to the window
// underneath (assistantFade): until the pointer comes to rest on him, or a
// few seconds after it has gone elsewhere. A pointer that comes to rest on
// him never fades him. A right click offers a short menu beside him.
//
// While he works, his box stays closed until he is clicked (Assistant's
// workingOpen), unless he waits for an answer. He keeps to one workspace
// (Assistant.here): on another one, or under a full-screen window, he fades
// out and the surface unmaps, while the window and its state stay loaded.
PanelWindow {
    id: root

    readonly property real size: Assistant.characterSize
    // The bar's band at the top, kept clear by the default place and the box.
    readonly property real topReserve: Settings.position === "top"
        ? Theme.barHeight + Theme.barTopMargin : 0
    readonly property var resting: Assistant.restingPlace(root.width, root.height)
    // One Whiz at a time: while the welcome guide covers the screen, its own
    // Whiz stands in for this one, which is hidden and takes no input.
    readonly property bool covered: Welcome.coversAssistant
    readonly property string tuck: Settings.assistantTuck

    property bool dragging: false
    // A button went down on the character and has not come up yet.
    property bool pressing: false
    property real dragX: 0
    property real dragY: 0
    // Both at once, once per pointer move: Whiz reads its velocity from this.
    property point dragPoint: Qt.point(0, 0)
    property point pressWindow: Qt.point(0, 0)
    property point pressBubble: Qt.point(0, 0)
    // Shown, he appears at his place in a puff of smoke (Whiz.poofIn). A
    // surface maps before the compositor sizes it, so until the size has
    // arrived he waits just past the top-right corner and nothing animates:
    // otherwise a zero width would put him at the left edge first.
    property bool entered: false
    property bool settled: false
    readonly property real bubbleX: dragging ? dragX : !entered ? root.width
        : tuck !== "" ? AssistantHelpers.tuckedX(tuck, root.size, root.width) : resting.x
    readonly property real bubbleY: dragging ? dragY : entered ? resting.y : -root.size
    readonly property var dockPlace: AssistantHelpers.dockPlacement(
        { x: root.bubbleX, y: root.bubbleY }, root.size,
        { width: root.width, height: root.height }, Theme.scaled(360), root.topReserve)

    // One surface at a time: History wins, then another conversation read
    // while a question runs, the working box, the reply and the composer.
    readonly property bool showHistory: Assistant.historyOpen
    readonly property bool readingOther: Assistant.busy && Assistant.composing
        && Assistant.continuing !== "" && Assistant.continuing !== Assistant.busyConversation
    readonly property bool showWorking: Assistant.busy && (Assistant.workingOpen || Assistant.waiting)
        && !showHistory && !readingOther
    readonly property bool showReply: Assistant.replyOpen && !Assistant.composing && !Assistant.busy
        && !showHistory
    readonly property bool showComposer: Assistant.composing && !showHistory
        && (!Assistant.busy || readingOther)
    // Each box that is not the composer is built when first shown, then kept.
    property bool historyUsed: false
    property bool workingUsed: false
    property bool replyUsed: false
    onShowHistoryChanged: if (showHistory) historyUsed = true
    onShowWorkingChanged: if (showWorking) workingUsed = true
    onShowReplyChanged: if (showReply) replyUsed = true
    // Assistant.shown: hidden, the box goes at once while he poofs away.
    readonly property bool boxOpen: Assistant.shown && (showComposer || showWorking || showReply || showHistory)
        && !Assistant.capturing && !covered && tuck === ""
    // The box steps out of the way while the character is dragged.
    readonly property bool dockShown: boxOpen && !dragging

    // The box's tail points at him from the edge nearest him, and his light
    // falls on it in his mood's colour: amber while he waits on the person,
    // red after a failure, the accent otherwise (AssistantSurface).
    readonly property string tailSide: dockPlace.above ? "bottom" : "top"
    readonly property color mood: Assistant.failed ? Theme.red : Assistant.waiting ? Theme.amber : Theme.accent

    // The keyboard goes to the box only when it was asked for. Exclusive
    // first, so the compositor hands it over without a click; then OnDemand
    // under a focus grab, so a click anywhere else takes it back (the
    // launcher's arrangement, LauncherWindow.qml).
    readonly property bool keyboardWanted: Assistant.focusRequested && !covered
        && (showComposer || showHistory || showWorking)
    readonly property bool keyboardActive: root.contentItem.Window.active
    property bool grabReady: false
    onKeyboardActiveChanged: {
        if (keyboardActive && keyboardWanted)
            grabReady = true;
    }
    onKeyboardWantedChanged: {
        if (!keyboardWanted)
            grabReady = false;
        else if (keyboardActive)
            grabReady = true;
    }

    // A closing box takes its cursor with it. The window outlives the box
    // (and now a hidden character, while his vanishing poof plays), and a
    // text field left focused in it keeps flashing its cursor unseen, which
    // draws the whole window twice a second for nothing. The box's surfaces
    // take focus back themselves as they open.
    onBoxOpenChanged: {
        stopRefocus();
        if (!boxOpen)
            root.contentItem.forceActiveFocus();
    }

    screen: Assistant.screen
    // Not root.screen: the window writes that back as it maps, which would
    // loop through this binding. Assistant.leaving keeps the surface up
    // while his vanishing poof plays, awayFade while he fades from a
    // workspace that is not his.
    visible: (Assistant.shown || Assistant.leaving) && Assistant.screen !== null
        && (Assistant.here || awayFading)
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-assistant"
    // Follows the open box, not its drawing: a drag that hides the box
    // must not change the surface's keyboard mode under the held button.
    WlrLayershell.keyboardFocus: root.menuOpen ? WlrKeyboardFocus.OnDemand
        : !root.boxOpen ? WlrKeyboardFocus.None
        : root.keyboardWanted && !grab.active ? WlrKeyboardFocus.Exclusive
        : WlrKeyboardFocus.OnDemand

    mask: Region {
        item: characterMask

        Region {
            item: dockMask
        }

        Region {
            item: pressMask
        }

        Region {
            item: statusMask
        }

        Region {
            item: menuMask
        }

        Region {
            item: pickerMask
        }

        // Nothing at all while covered: an empty region intersected last.
        Region {
            intersection: root.covered ? Intersection.Intersect : Intersection.Combine
        }
    }

    // Also while his menu is open: a click anywhere else closes it.
    HyprlandFocusGrab {
        id: grab
        active: ((root.keyboardWanted && root.grabReady) || root.menuOpen) && root.visible
        windows: [root]
        onCleared: {
            menu.close();
            workspacePicker.close();
            root.grabReady = false;
            Assistant.focusRequested = false;
            Assistant.focusLost();
        }
    }

    // The welcome guide's Whiz hopped here and hands over: this one lands.
    // Later, once showing him has made him live.
    Connections {
        target: Welcome
        function onAssistantArrived() {
            Qt.callLater(() => {
                character.arrive();
                root.triggerMagic("ripple");
            });
        }
    }

    // ---- entrance ------------------------------------------------------------
    Component.onCompleted: Qt.callLater(root.enter)
    onVisibleChanged: {
        if (!visible) {
            // Animation off first, so he jumps back to the corner unseen.
            settle.stop();
            settled = false;
            entered = false;
            faded = false;
            cursorProbe.pending = false;
            stopRefocus();
            Assistant.fileOver = false;
            stopMagic();
        }
        Qt.callLater(root.enter);
    }
    onWidthChanged: Qt.callLater(root.enter)
    onHeightChanged: Qt.callLater(root.enter)

    function enter() {
        // Settings.loaded: his saved place must be read back first, or he
        // would appear at the default spot and glide to his own.
        if (entered || !visible || width <= 0 || height <= 0 || !Settings.loaded)
            return;
        // Into his place unanimated, then the poof there. Under the welcome
        // guide its own Whiz makes the hop, so this one only takes the place.
        // Back on his workspace he fades in instead.
        entered = true;
        if (backFromAway) {
            backFromAway = false;
            fadeTo(1);
        } else {
            presenceFade.stop();
            presence = 1;
            if (!covered)
                character.poofIn();
        }
        settle.restart();
        if (pendingMagic !== "" && !covered) {
            Qt.callLater(() => {
                const pending = root.pendingMagic;
                root.pendingMagic = "";
                if (pending !== "")
                    root.triggerMagic(pending);
            });
        }
    }

    // ---- his workspace (Assistant.here) ---------------------------------------
    // Away from it (a switch to another workspace, a window going full screen
    // on it) he fades out, and then the surface unmaps: nothing of him draws
    // or takes input. Back there, he fades in where he was. Brought over by
    // show() he poofs in, as when he is shown.
    property real presence: 1
    // The fade out is playing: the surface stays up for it.
    property bool awayFading: false
    // Mapped again for his workspace: enter() fades him in, no poof.
    property bool backFromAway: false

    function fadeTo(value) {
        presenceFade.stop();
        if (Theme.reducedMotion) {
            presence = value;
            awayFading = false;
            return;
        }
        presenceFade.to = value;
        presenceFade.start();
    }

    NumberAnimation {
        id: presenceFade
        target: root
        property: "presence"
        duration: 160
        easing.type: Easing.OutCubic
        onFinished: {
            if (root.presence === 0)
                root.awayFading = false;
        }
    }

    Connections {
        target: Assistant
        function onHereChanged() {
            menu.close();
            workspacePicker.close();
            if (!Assistant.here) {
                root.statusShown = false;
                if (root.visible && root.entered && !Theme.reducedMotion) {
                    root.awayFading = true;
                    root.fadeTo(0);
                }
            } else if (root.awayFading) {
                // Back before the fade had played out.
                root.awayFading = false;
                root.fadeTo(1);
            } else if (Assistant.shown && !Assistant.arriving) {
                root.backFromAway = true;
            }
        }
    }

    Connections {
        target: Settings
        function onLoadedChanged() {
            Qt.callLater(root.enter);
        }
    }

    // There is no flight and no slide: the compositor can size the surface
    // again moments after it maps, and saved places read back late, so until
    // the entrance has settled a moved resting place is a jump behind the
    // smoke, never a glide across the screen.
    Timer {
        id: settle
        interval: 600
        onTriggered: root.settled = true
    }

    // Hidden while he is out, he vanishes in a puff of smoke; shown again
    // before it has played out, he poofs back in. A window made by the
    // toggle is not yet entered: enter() plays its poof.
    Connections {
        target: Assistant
        function onShownChanged() {
            if (!root.entered || root.covered)
                return;
            if (Assistant.shown)
                character.poofIn();
            else if (root.visible)
                character.poofOut();
        }
    }

    // ---- wand magic arcs and anticipation bloom -----------------------------
    property string castKind: "reply"
    property string pendingMagic: ""
    property point lastDropPoint: Qt.point(-1, -1)
    property var lastDockRect: null
    property real dockBloomScale: 1
    property real dockBloomShift: 0
    property real dockBloomOpacity: 1
    readonly property bool magicLive: !Theme.reducedMotion && !Activity.idle
        && root.visible && !root.covered && !Assistant.capturing && root.tuck === ""
    readonly property bool streamWanted: root.showWorking && root.dockShown
        && Assistant.busy && !Assistant.waiting && root.magicLive
    readonly property var arcDockRect: {
        if (dock.width > 0 && dock.height > 0)
            return { x: dock.x, y: dock.y, width: dock.width, height: dock.height };
        const h = root.lastDockRect ? root.lastDockRect.height : Theme.scaled(160);
        return {
            x: root.dockPlace.x,
            y: root.dockPlace.above ? root.dockPlace.anchorY - h : root.dockPlace.anchorY,
            width: root.dockPlace.width,
            height: h
        };
    }
    readonly property var liveArcSpec: (root.streamWanted || (magicArc.casting && magicArc.castTracksLive))
        ? WandArcHelpers.assistantArc({
            kind: magicArc.casting ? root.castKind : "stream",
            charRect: { x: character.x, y: character.y, width: character.width, height: character.height },
            dockRect: root.arcDockRect,
            above: root.dockPlace.above,
            facing: Assistant.facing,
            pose: Assistant.pose,
            radius: Theme.panelRadius,
            tailWidth: Theme.scaled(18),
            rig: WizArt.wiz
        }) : null

    function resetDockBloom() {
        dockBloom.stop();
        dockBloomScale = 1;
        dockBloomShift = 0;
        dockBloomOpacity = 1;
    }

    function stopMagic() {
        sendNudge.stop();
        streamPulse.stop();
        magicArc.stopCast();
        resetDockBloom();
        if (!Assistant.shown || Theme.reducedMotion)
            pendingMagic = "";
    }

    function playDockBloom() {
        if (!magicLive) {
            resetDockBloom();
            return;
        }
        dockBloom.stop();
        dockBloomOpacity = 0.02;
        dockBloomScale = 0.972;
        dockBloomShift = root.dockPlace.above ? -Theme.scaled(6) : Theme.scaled(6);
        dockBloom.start();
    }

    function triggerMagic(kind) {
        if (kind === "summon" || kind === "ripple" || kind === "drop" || kind === "receive") {
            if (!root.entered) {
                if (!Theme.reducedMotion && !Activity.idle && !root.covered && !Assistant.capturing && root.tuck === "")
                    pendingMagic = kind;
                return;
            }
            if (!magicLive || root.dragging || root.tuck !== "")
                return;
            if (kind === "summon") {
                Qt.callLater(() => {
                    if (!root.magicLive || !root.entered || root.dragging || root.tuck !== "")
                        return;
                    character.arrive();
                    root.castKind = "summon";
                    magicArc.cast(WandArcHelpers.rippleSpec({
                        point: {
                            x: character.x + character.width * 0.5,
                            y: character.y + character.height * 0.78
                        }
                    }), { mode: 2, color: Theme.accent, duration: 580, trackLive: false });
                });
                return;
            }
            if (kind === "ripple") {
                castKind = kind;
                magicArc.cast(WandArcHelpers.rippleSpec({
                    point: {
                        x: character.x + character.width * 0.5,
                        y: character.y + character.height * 0.78
                    }
                }), { mode: 2, color: Theme.accent, duration: 580, trackLive: false });
                return;
            }
            const charRect = { x: character.x, y: character.y, width: character.width, height: character.height };
            const towardCenter = character.x + character.width * 0.5 > root.width * 0.5 ? -1 : 1;
            let fromPt;
            if (kind === "drop" && lastDropPoint.x >= 0) {
                fromPt = {
                    x: AssistantHelpers.clamp(lastDropPoint.x + towardCenter * Theme.scaled(72), 20, Math.max(20, root.width - 20)),
                    y: AssistantHelpers.clamp(lastDropPoint.y - Theme.scaled(42), 20, Math.max(20, root.height - 20))
                };
                lastDropPoint = Qt.point(-1, -1);
            } else {
                fromPt = {
                    x: AssistantHelpers.clamp(character.x + character.width * 0.5 + towardCenter * Theme.scaled(kind === "drop" ? 86 : 118),
                        20, Math.max(20, root.width - 20)),
                    y: AssistantHelpers.clamp(character.y - Theme.scaled(kind === "drop" ? 32 : 44),
                        20, Math.max(20, root.height - 20))
                };
            }
            const inSpec = WandArcHelpers.inwardArc({
                charRect: charRect,
                fromPoint: fromPt,
                facing: Assistant.facing,
                rig: WizArt.wiz
            });
            castKind = kind;
            if (magicArc.cast(inSpec, { color: Theme.accent, duration: 640, trackLive: false }))
                sendNudge.restart();
            return;
        }
        if (!magicLive || !root.entered || root.dragging || root.tuck !== "")
            return;
        if (kind === "send") {
            const rect = (dock.width > 0 && dock.height > 0)
                ? { x: dock.x, y: dock.y, width: dock.width, height: dock.height }
                : root.lastDockRect;
            if (!rect)
                return;
            const spec = WandArcHelpers.assistantArc({
                kind: "send",
                charRect: { x: character.x, y: character.y, width: character.width, height: character.height },
                dockRect: rect,
                above: root.dockPlace.above,
                facing: Assistant.facing,
                pose: Assistant.pose,
                radius: Theme.panelRadius,
                tailWidth: Theme.scaled(18),
                rig: WizArt.wiz
            });
            castKind = "send";
            magicArc.cast(spec, { color: Theme.accent, radius: Theme.panelRadius, duration: 680, trackLive: false });
            sendNudge.restart();
            return;
        }
        if (kind === "reply" || kind === "approval") {
            const isApproval = kind === "approval";
            castKind = kind;
            character.flickWandCast(root.dockPlace.above ? -1 : 1);
            playDockBloom();
            const fallbackSpec = WandArcHelpers.assistantArc({
                kind: kind,
                charRect: { x: character.x, y: character.y, width: character.width, height: character.height },
                dockRect: root.arcDockRect,
                above: root.dockPlace.above,
                facing: Assistant.facing,
                pose: Assistant.pose,
                radius: Theme.panelRadius,
                tailWidth: Theme.scaled(18),
                rig: WizArt.wiz
            });
            magicArc.cast(fallbackSpec, {
                color: isApproval ? Theme.amber : Theme.accent,
                radius: Theme.panelRadius,
                duration: isApproval ? 1100 : 1150,
                trackLive: true
            });
        }
    }

    onMagicLiveChanged: {
        if (!magicLive)
            stopMagic();
    }
    onDraggingChanged: {
        if (dragging)
            stopMagic();
    }
    onDockShownChanged: {
        if (dockShown && dock.width > 0 && dock.height > 0)
            lastDockRect = { x: dock.x, y: dock.y, width: dock.width, height: dock.height };
        else if (!dockShown)
            resetDockBloom();
    }

    SequentialAnimation {
        id: dockBloom
        PauseAnimation { duration: 130 }
        ParallelAnimation {
            NumberAnimation { target: root; property: "dockBloomOpacity"; to: 1; duration: 210; easing.type: Easing.OutCubic }
            NumberAnimation { target: root; property: "dockBloomScale"; to: 1; duration: 230; easing.type: Easing.OutCubic }
            NumberAnimation { target: root; property: "dockBloomShift"; to: 0; duration: 230; easing.type: Easing.OutCubic }
        }
    }

    Timer {
        id: sendNudge
        interval: 340
        onTriggered: {
            if (!root.magicLive)
                return;
            character.nudgeStar();
            if (root.castKind === "drop" || root.castKind === "receive")
                character.arrive();
        }
    }

    Timer {
        id: streamPulse
        interval: 700
    }

    Connections {
        target: Assistant
        function onMagicEvent(kind) {
            root.triggerMagic(kind);
        }
        function onStreamSerialChanged() {
            if (root.streamWanted)
                streamPulse.restart();
        }
    }

    // ---- hover ---------------------------------------------------------------
    // Where he takes the pointer, in output coordinates: the input mask, the
    // hover and the press test all use this (AssistantHelpers.hitArea).
    readonly property var hitArea: AssistantHelpers.hitArea({ x: character.x, y: character.y }, root.size, root.tuck,
        root.width, Theme.scaled(AssistantHelpers.HIT_PAD), Theme.scaled(AssistantHelpers.TUCK_MIN_TARGET))
    readonly property bool pointerInside: characterHover.hovered || dockHover.hovered || statusHover.hovered
    // The status line while the pointer rests on him (assistantHover
    // "status"); Assistant.statusShown reports whether it is on screen.
    property bool statusShown: false
    // He has faded and lets clicks through to the window underneath.
    property bool faded: false
    // Back under a resting pointer, he takes clicks only once Hyprland has
    // told this surface the pointer is on it (the hover the nudge below
    // brings). Until then he keeps his faded look, so he never looks back
    // while a press would still reach the window underneath: until the
    // hover arrives, the nudge is given up, or RETURN_SETTLE_MS at most.
    property bool returning: false
    readonly property bool looksFaded: faded || returning
    onLooksFadedChanged: Assistant.faded = looksFaded
    // The pointer's way across him since it came onto him, for the decision
    // whether it passed through (AssistantHelpers.passedThrough).
    property var passSamples: []
    // A press goes down this far from where it was, before it is a drag.
    readonly property real dragDistance: AssistantHelpers.dragThreshold(Application.styleHints.startDragDistance)
    // Nothing fades him while any of these holds, and one that starts
    // brings him back at once.
    readonly property bool fadeBlocked: !Settings.assistantFade || boxOpen || dragging || pressing || tuck !== ""
        || Assistant.waiting || root.menuOpen || !Assistant.shown
    onFadeBlockedChanged: {
        if (fadeBlocked)
            cursorProbe.pending = false;
        if (fadeBlocked && faded)
            unfade("");
    }

    // Resting means staying put this long; a pass does nothing.
    Timer {
        id: rest
        interval: 520
        onTriggered: {
            if (!characterHover.hovered || root.dragging || root.boxOpen)
                return;
            if (Settings.assistantHover === "open" && !Assistant.busy && !Assistant.replyOpen
                    && !Assistant.composing && !Assistant.historyOpen && root.tuck === "")
                Assistant.openComposer(false);
            else if (Settings.assistantHover !== "nothing" || root.tuck !== "")
                root.statusShown = true;
        }
    }

    // The status line stays while the pointer crosses the gap to it, and
    // while it rests on the line itself.
    Timer {
        id: statusGrace
        interval: 350
        onTriggered: {
            if (!characterHover.hovered && !statusHover.hovered)
                root.statusShown = false;
        }
    }

    Timer {
        id: leaveGrace
        interval: 700
        onTriggered: {
            if (!root.pointerInside)
                Assistant.hoverEnded();
        }
    }

    onPointerInsideChanged: {
        if (pointerInside)
            leaveGrace.stop();
        else
            leaveGrace.restart();
    }

    // Each motion over him, in output coordinates, with its speed from the
    // event's own timing (px/s from Qt, kept as px/ms).
    function pointerMoved(x, y, velocity) {
        const samples = passSamples;
        const last = samples.length > 0 ? samples[samples.length - 1] : null;
        samples.push({ x: x, y: y, t: Date.now(),
            v: velocity ? Math.sqrt(velocity.x * velocity.x + velocity.y * velocity.y) / 1000 : 0 });
        if (samples.length > 64)
            samples.shift();
        // Moving on him starts the rest again until his status shows; once
        // it shows it stays while the pointer is on him or on it.
        if (!statusShown && last && Math.abs(x - last.x) + Math.abs(y - last.y) > 2)
            rest.restart();
    }

    // Decided as the pointer leaves: only a pass right across him fades
    // him, and only once the pointer has gone on out of his surroundings
    // (AssistantHelpers.passConfirm), so an approach that overshoots him
    // and comes straight back still clicks him.
    function pointerLeft() {
        const samples = passSamples;
        passSamples = [];
        if (!fadeBlocked && !faded && AssistantHelpers.passedThrough(samples, Date.now(), root.size))
            cursorProbe.confirm(samples[samples.length - 1]);
    }

    function fade(lastPoint) {
        faded = true;
        stopRefocus();
        rest.stop();
        statusGrace.stop();
        statusShown = false;
        cursorProbe.start(lastPoint);
    }

    function unfade(reason) {
        if (!faded)
            return;
        faded = false;
        // Back under a pointer resting on him: he greets it as a hover would.
        if (reason === "rest") {
            rest.restart();
            returning = !characterHover.hovered;
            startRefocus(cursorProbe.lastGlobal);
        }
    }

    // Back under a still pointer, the compositor does not tell this surface
    // the pointer is on it until the pointer moves, so the next click would
    // still reach the window underneath. A pixel's move and back, where the
    // pointer already is, makes Hyprland look again: once his input region
    // is back (a frame or two), and once more should no hover follow. Each
    // try reads the pointer first and moves it only while it is still where
    // it rested and nothing else has happened since (refocusStep), and
    // Hyprland checks that once more as it moves it (refocusLua): a person
    // who has moved on is never pulled back.
    property var refocusAt: null
    property int refocusTries: 0
    readonly property bool refocusBlocked: faded || characterHover.hovered || boxOpen || pressing || dragging
        || root.menuOpen || !visible || !Assistant.shown

    function startRefocus(at) {
        refocusAt = at;
        refocusTries = 0;
        refocus.interval = AssistantHelpers.REFOCUS_FIRST_MS;
        if (at !== null && !refocusBlocked)
            refocus.restart();
        else
            stopRefocus();
    }

    function stopRefocus() {
        refocus.stop();
        refocusAt = null;
        returning = false;
    }

    Timer {
        id: returnSettle
        interval: AssistantHelpers.RETURN_SETTLE_MS
        running: root.returning
        // Settled: a nudge's late reading moves nothing either.
        onTriggered: root.stopRefocus()
    }

    onRefocusBlockedChanged: {
        if (refocusBlocked)
            stopRefocus();
    }

    function refocusRead(x, y) {
        const at = refocusAt;
        if (at === null || refocusBlocked || !root.screen || refocusCommand.running)
            return;
        const ox = root.screen.x;
        const oy = root.screen.y;
        const step = AssistantHelpers.refocusStep({ x: x - ox, y: y - oy }, { x: at.x - ox, y: at.y - oy },
            root.hitArea);
        if (step === null) {
            stopRefocus();
            return;
        }
        refocusCommand.command = ["hyprctl", "eval",
            AssistantHelpers.refocusLua({ x: step.x + ox, y: step.y + oy }, { x: x, y: y })];
        refocusCommand.running = true;
        refocusTries += 1;
        if (refocusTries < AssistantHelpers.REFOCUS_TRIES) {
            refocus.interval = AssistantHelpers.REFOCUS_RETRY_MS;
            refocus.restart();
        }
    }

    Timer {
        id: refocus
        onTriggered: {
            if (root.refocusAt !== null && !root.refocusBlocked && !refocusReader.running)
                refocusReader.running = true;
        }
    }

    Process {
        id: refocusReader
        command: ["hyprctl", "cursorpos"]
        stdout: SplitParser {
            onRead: line => {
                const match = /^\s*(-?\d+(?:\.\d+)?),\s*(-?\d+(?:\.\d+)?)/.exec(line);
                if (match)
                    root.refocusRead(parseFloat(match[1]), parseFloat(match[2]));
            }
        }
    }

    Process {
        id: refocusCommand
        stderr: SplitParser {
            onRead: line => console.warn("assistant: hyprctl eval:", line)
        }
        stdout: SplitParser {
            onRead: line => {
                if (line.trim() !== "" && line.trim() !== "ok")
                    console.warn("assistant: hyprctl eval:", line);
            }
        }
    }

    // ---- where the pointer is while he is faded --------------------------------------
    // Faded, he takes no input, so the pointer is read from Hyprland: he
    // returns once it rests on him for a moment, once it has stayed away from
    // his surroundings for a few seconds, or when it cannot be read at all
    // (AssistantHelpers.fadeStep). hyprctl reports layout coordinates, the
    // same logical space as the output's x and y, also with fractional
    // scaling, so a pointer on another output is simply far from him.
    // Before he fades, the same reader waits for a pass to go on out of
    // his surroundings (pending, AssistantHelpers.passConfirm).
    QtObject {
        id: cursorProbe
        property var state: AssistantHelpers.fadeStart(0, null)
        // A pass has left him; he fades once the pointer is well past him.
        property bool pending: false
        property double pendingSince: 0
        property var pendingPoint: null
        // A reading arrived during this run of hyprctl, counted by run.
        property bool read: false
        property int run: 0
        // The last reading, in layout coordinates as hyprctl gave it.
        property var lastGlobal: null
        // Until the next reading (AssistantHelpers.fadePollMs).
        property int interval: AssistantHelpers.FADE_POLL_NEAR_MS

        function confirm(lastPoint) {
            pending = true;
            pendingSince = Date.now();
            pendingPoint = lastPoint || null;
            interval = AssistantHelpers.FADE_POLL_NEAR_MS;
            poll();
        }

        function start(lastPoint) {
            pending = false;
            state = AssistantHelpers.fadeStart(Date.now(), lastPoint || null);
            interval = AssistantHelpers.fadePollMs(state, state.fadedAt);
            lastGlobal = null;
            readWatch.restart();
            poll();
        }

        function poll() {
            if ((root.faded || pending) && !cursorReader.running) {
                read = false;
                run += 1;
                cursorReader.running = true;
            }
        }

        function seen(x, y) {
            if (!root.screen || !(root.faded || pending))
                return;
            read = true;
            lastGlobal = { x: x, y: y };
            const now = Date.now();
            const at = { x: x - root.screen.x, y: y - root.screen.y };
            if (pending) {
                const verdict = AssistantHelpers.passConfirm(at, root.hitArea, pendingSince, now);
                if (verdict === "fade" && !root.fadeBlocked)
                    root.fade(pendingPoint);
                else if (verdict !== "wait")
                    pending = false;
                return;
            }
            readWatch.restart();
            const step = AssistantHelpers.fadeStep(state, at, root.hitArea, now);
            state = step.state;
            interval = AssistantHelpers.fadePollMs(state, now);
            if (step.unfade)
                root.unfade(step.reason);
        }

        // hyprctl failed, is missing or printed nothing: he comes back, and
        // a pass waiting to fade him does not. An end reported after the
        // next run has started is that earlier run's (fadeReadMissed).
        function ended(endedRun) {
            if (!AssistantHelpers.fadeReadMissed(endedRun, run, read))
                return;
            pending = false;
            if (root.faded)
                root.unfade("unread");
        }
    }

    Process {
        id: cursorReader
        command: ["hyprctl", "cursorpos"]
        stdout: SplitParser {
            onRead: line => {
                const match = /^\s*(-?\d+(?:\.\d+)?),\s*(-?\d+(?:\.\d+)?)/.exec(line);
                if (match)
                    cursorProbe.seen(parseFloat(match[1]), parseFloat(match[2]));
            }
        }
        // The output can still be on its way as the process ends.
        onRunningChanged: {
            if (!running)
                Qt.callLater(cursorProbe.ended, cursorProbe.run);
        }
    }

    // Each read starts hyprctl: often while the pointer has just come near
    // him, so he returns promptly, less often while it is away or has
    // stayed near him a while (AssistantHelpers.fadePollMs).
    Timer {
        interval: cursorProbe.interval
        repeat: true
        running: (root.faded || cursorProbe.pending) && root.visible
        onTriggered: cursorProbe.poll()
    }

    // A pass waiting on a reader that hangs fades nothing.
    Timer {
        interval: AssistantHelpers.PASS_CONFIRM_MS + AssistantHelpers.FADE_POLL_NEAR_MS
        running: cursorProbe.pending
        onTriggered: cursorProbe.pending = false
    }

    // A reader that hangs brings him back too.
    Timer {
        id: readWatch
        interval: AssistantHelpers.FADE_READ_TIMEOUT_MS
        running: root.faded
        onTriggered: root.unfade("unread")
    }

    // ---- snapping and tucking --------------------------------------------------------
    readonly property var zones: AssistantHelpers.snapZones({ width: root.width, height: root.height },
        root.size, root.topReserve)
    readonly property var snapZone: dragging ? AssistantHelpers.snapTarget({ x: dragX, y: dragY }, zones) : null
    readonly property string tuckWanted: dragging
        ? AssistantHelpers.tuckSide(lastPointer.x, pressWindow.x - pressBubble.x, root.size, root.width) : ""

    Item {
        id: stage
        anchors.fill: parent
        // Hidden for the screenshot it is about to take; faded while he
        // leaves for, or comes back from, another workspace.
        opacity: Assistant.capturing ? 0 : root.presence
        visible: !root.covered && root.presence > 0

        // Where a drop would land, shown only while dragging.
        Repeater {
            model: root.dragging && root.tuckWanted === "" ? root.zones : []

            delegate: Rectangle {
                required property var modelData
                readonly property bool target: root.snapZone !== null && root.snapZone.id === modelData.id
                x: modelData.x - Theme.scaled(8)
                y: modelData.y - Theme.scaled(8)
                width: root.size + Theme.scaled(16)
                height: root.size + Theme.scaled(16)
                radius: Theme.scaled(14)
                color: target ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16) : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.06)
                border.width: 1.5
                border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, target ? 0.9 : 0.45)
            }
        }

        // The edge he would tuck behind.
        Rectangle {
            visible: root.dragging && root.tuckWanted !== ""
            x: root.tuckWanted === "left" ? 0 : root.width - width
            y: 0
            width: Theme.scaled(6)
            height: root.height
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.5)
        }

        // A file dragged over him: drop it to attach.
        Rectangle {
            id: dropRing
            visible: characterDrop.containsDrag
            x: character.x - Theme.scaled(8)
            y: character.y - Theme.scaled(8)
            width: root.size + Theme.scaled(16)
            height: width
            radius: width / 2
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.12)
            border.width: 2
            border.color: Theme.accent
        }

        // ---- the character ------------------------------------------------------
        Wiz {
            id: character
            x: root.bubbleX
            y: root.bubbleY
            width: root.size
            height: root.size
            pose: Assistant.pose
            level: composer.level
            recording: Assistant.listening
            hovered: characterHover.hovered
            unread: Assistant.unread
            boxAbove: root.dockPlace.above
            helper: Assistant.helper
            facing: Assistant.facing
            opacity: root.looksFaded ? AssistantHelpers.FADED_OPACITY : 1
            rotation: root.tuck === "left" ? AssistantHelpers.TUCK_TILT
                : root.tuck === "right" ? -AssistantHelpers.TUCK_TILT : 0
            scale: dragArea.pressed && !root.dragging ? 0.94 : root.dragging ? 1.06 : 1
            dragPoint: root.dragPoint
            grab: Qt.point(root.pressWindow.x - root.pressBubble.x, root.pressWindow.y - root.pressBubble.y)
            Accessible.role: Accessible.Button
            Accessible.name: I18n.tr("Cybex OS Assistant")
            Accessible.description: Assistant.busy ? I18n.tr("Working. Click to show or hide what he is doing.")
                : I18n.tr("Click to ask a question. Drag to move.")
            // Pressed by assistive technology: what a click does.
            Accessible.onPressAction: Assistant.characterClicked()

            Behavior on x {
                enabled: root.settled && !root.dragging && !Theme.reducedMotion
                NumberAnimation { duration: Theme.expandDuration; easing.type: Easing.OutCubic }
            }
            Behavior on y {
                enabled: root.settled && !root.dragging && !Theme.reducedMotion
                NumberAnimation { duration: Theme.expandDuration; easing.type: Easing.OutCubic }
            }
            Behavior on scale {
                enabled: !Theme.reducedMotion
                NumberAnimation {
                    duration: Theme.pressDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.springCurve
                }
            }
            Behavior on opacity {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: Theme.chipFadeDuration }
            }
            Behavior on rotation {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: Theme.expandDuration; easing.type: Easing.OutCubic }
            }

            // Held over him, he is curious, hands out to catch it.
            DropArea {
                id: characterDrop
                anchors.fill: parent
                keys: ["text/uri-list"]
                onContainsDragChanged: {
                    Assistant.fileOver = containsDrag;
                    Assistant.stir();
                }
                onDropped: drop => {
                    if (drop.hasUrls) {
                        root.lastDropPoint = Qt.point(character.x + drop.x, character.y + drop.y);
                        Assistant.attachUrls(drop.urls);
                        drop.accept();
                    }
                }
            }
        }

        // "Drop to attach", beside the ring.
        AssistantSurface {
            visible: characterDrop.containsDrag
            x: AssistantHelpers.clamp(character.x + root.size / 2 - width / 2, AssistantHelpers.EDGE,
                root.width - width - AssistantHelpers.EDGE)
            y: character.y + root.size + Theme.scaled(12)
            width: dropLabel.implicitWidth + Theme.scaled(20)
            padding: Theme.scaled(8)

            Text {
                id: dropLabel
                text: I18n.tr("Drop to attach")
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
            }
        }

        // Where he takes the pointer (root.hitArea): the input mask is this
        // too, so the hover, the press test and the mask agree, tilted and
        // tucked alike, and his hat and star are inside it.
        Item {
            id: hitBox
            x: root.hitArea.x
            y: root.hitArea.y
            width: root.hitArea.width
            height: root.hitArea.height

            HoverHandler {
                id: characterHover
                onHoveredChanged: {
                    if (hovered) {
                        root.passSamples = [];
                        Assistant.stir();
                        cursorProbe.pending = false;
                        statusGrace.stop();
                        rest.restart();
                    } else {
                        rest.stop();
                        statusGrace.restart();
                        root.pointerLeft();
                    }
                }
                onPointChanged: {
                    if (!hovered)
                        return;
                    const x = hitBox.x + point.position.x;
                    const y = hitBox.y + point.position.y;
                    character.lookX = AssistantHelpers.clamp(
                        (x - character.x - character.width / 2) / (character.width / 2), -1, 1);
                    character.lookY = AssistantHelpers.clamp(
                        (y - character.y - character.height / 2) / (character.height / 2), -1, 1);
                    root.pointerMoved(x, y, point.velocity);
                }
            }
        }

        // Keep pointer coordinates on the stationary output, independent of
        // the character's movement, press scale and playful drag rotation.
        // Moving the MouseArea with the character feeds those transforms back
        // into its local mouse coordinates and can reduce a drag to a wobble.
        MouseArea {
            id: dragArea
            anchors.fill: parent
            preventStealing: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: root.dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor
            property double pressedAt: 0

            onPressed: mouse => {
                root.stopRefocus();
                if (!AssistantHelpers.within(Qt.point(mouse.x, mouse.y), root.hitArea, 0) || root.faded) {
                    // A press that never came up (released on another
                    // output) leaves no full-output region behind.
                    root.pressing = false;
                    mouse.accepted = false;
                    return;
                }
                if (mouse.button === Qt.RightButton)
                    return;
                root.pressing = true;
                statusGrace.stop();
                root.statusShown = false;
                pressedAt = Date.now();
                root.pressWindow = Qt.point(mouse.x, mouse.y);
                root.pressBubble = Qt.point(character.x, character.y);
                root.lastPointer = root.pressWindow;
            }
            onPositionChanged: mouse => {
                if (!pressed || !root.pressing)
                    return;
                // In window coordinates; the press keeps the pointer, so
                // positions beyond this output still arrive here.
                const dx = mouse.x - root.pressWindow.x;
                const dy = mouse.y - root.pressWindow.y;
                if (!root.dragging && !AssistantHelpers.dragged(dx, dy, root.dragDistance))
                    return;
                if (!root.dragging) {
                    root.dragX = root.pressBubble.x;
                    root.dragY = root.pressBubble.y;
                    root.dragging = true;
                    Assistant.dragging = true;
                    rest.stop();
                }
                root.dragX = AssistantHelpers.clamp(root.pressBubble.x + dx, -root.size * 0.6,
                    root.width - root.size * 0.4);
                root.dragY = AssistantHelpers.clamp(root.pressBubble.y + dy, 0, root.height - root.size);
                root.dragPoint = Qt.point(root.dragX, root.dragY);
                root.lastPointer = Qt.point(mouse.x, mouse.y);
            }
            onReleased: mouse => {
                if (mouse.button === Qt.RightButton) {
                    root.openMenu();
                    return;
                }
                root.pressing = false;
                // A quick press that came up about where it went down is a
                // click, also when a shaky hand started a drag on the way.
                const click = AssistantHelpers.pressIsClick(mouse.x - root.pressWindow.x,
                    mouse.y - root.pressWindow.y, Date.now() - pressedAt, root.dragDistance);
                if (root.dragging && click) {
                    root.dragging = false;
                    Assistant.dragging = false;
                }
                if (root.dragging)
                    root.finishDrag();
                else
                    Assistant.characterClicked();
            }
            onCanceled: {
                root.pressing = false;
                if (root.dragging)
                    root.finishDrag();
            }
        }

        // ---- the status line ---------------------------------------------------
        AssistantStatus {
            id: statusCard
            objectName: "assistantStatus"
            readonly property bool shown: root.statusShown && !root.boxOpen && !root.dragging && !root.faded
            onShownChanged: Assistant.statusShown = shown
            width: Math.min(Theme.scaled(240), root.width - AssistantHelpers.EDGE * 2)
            x: AssistantHelpers.clamp(character.x + root.size / 2 - width / 2, AssistantHelpers.EDGE,
                root.width - width - AssistantHelpers.EDGE)
            y: root.dockPlace.above ? character.y - height - Theme.scaled(8) : character.y + root.size + Theme.scaled(8)
            opacity: shown ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: Theme.popoutFadeInDuration }
            }
        }

        // Over the card, not in it: what an AssistantSurface holds goes into
        // its Column, and an anchored child there stops the Column laying
        // out its lines (the card shrank to its padding).
        Item {
            x: statusCard.x
            y: statusCard.y
            width: statusCard.width
            height: statusCard.height
            visible: statusCard.visible

            HoverHandler {
                id: statusHover
                onHoveredChanged: {
                    if (hovered)
                        statusGrace.stop();
                    else
                        statusGrace.restart();
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    root.statusShown = false;
                    Assistant.characterClicked();
                }
            }
        }

        // ---- the box ----------------------------------------------------------
        Item {
            id: dock

            readonly property Item current: root.showHistory ? history
                : root.showWorking ? working
                : root.showReply ? replyCard : root.showComposer ? composer : null
            readonly property real room: root.dockPlace.room
            // Where he stands, in the box's own coordinates.
            readonly property real tailX: character.x + root.size / 2 - x

            x: root.dockPlace.x
            width: root.dockPlace.width
            height: current ? current.height : 0
            y: root.dockPlace.above ? root.dockPlace.anchorY - height : root.dockPlace.anchorY
            opacity: root.dockShown ? root.dockBloomOpacity : 0
            visible: opacity > 0.01
            transform: [
                Scale {
                    origin.x: dock.tailX
                    origin.y: root.dockPlace.above ? dock.height : 0
                    xScale: root.dockBloomScale
                    yScale: root.dockBloomScale
                },
                Translate { y: root.dockBloomShift }
            ]

            onHeightChanged: {
                if (root.dockShown && width > 0 && height > 0)
                    root.lastDockRect = { x: x, y: y, width: width, height: height };
            }
            onYChanged: {
                if (root.dockShown && width > 0 && height > 0)
                    root.lastDockRect = { x: x, y: y, width: width, height: height };
            }

            Behavior on opacity {
                enabled: !dockBloom.running
                NumberAnimation { duration: Theme.popoutFadeInDuration }
            }

            HoverHandler {
                id: dockHover
                onHoveredChanged: Assistant.stir()
            }

            AssistantComposer {
                id: composer
                width: parent.width
                tailX: dock.tailX
                tailSide: root.tailSide
                glow: root.mood
                visible: root.showComposer
                room: dock.room
            }

            // History, the working box and the reply are built the first
            // time they are shown and kept from then on: opening the box the
            // first time builds the composer alone, and opening it again
            // builds nothing. Hidden, they run no animation or timer.
            Loader {
                id: history
                width: parent.width
                active: root.historyUsed || root.showHistory
                visible: root.showHistory
                sourceComponent: AssistantHistory {
                    width: dock.width
                    tailX: dock.tailX
                    tailSide: root.tailSide
                    glow: root.mood
                    visible: root.showHistory
                    room: dock.room
                }
            }

            Loader {
                id: working
                width: parent.width
                active: root.workingUsed || root.showWorking
                visible: root.showWorking
                sourceComponent: AssistantWorking {
                    width: dock.width
                    tailX: dock.tailX
                    tailSide: root.tailSide
                    glow: root.mood
                    visible: root.showWorking
                    room: dock.room
                }
            }

            Loader {
                id: replyCard
                width: parent.width
                active: root.replyUsed || root.showReply
                visible: root.showReply
                sourceComponent: AssistantReply {
                    width: dock.width
                    tailX: dock.tailX
                    tailSide: root.tailSide
                    glow: root.mood
                    visible: root.showReply
                    room: dock.room
                }
            }
        }

        // Luminous wand arcs between Whiz and his box (non-interactive, 0 fps at rest).
        AssistantMagicArc {
            id: magicArc
            z: 20
            streamSpec: root.liveArcSpec
            streaming: root.streamWanted
            streamColor: Theme.accent
            streamRadius: Theme.panelRadius
            streamIntensity: streamPulse.running ? 1.45 : 1.0
        }

        // What the input mask admits of the box: nothing while it is hidden.
        Item {
            id: dockMask
            x: dock.x
            y: dock.y
            width: root.dockShown ? dock.width : 0
            height: root.dockShown ? dock.height : 0
        }

        // The character's own region (root.hitArea); none while he is faded
        // or poofing away, so clicks reach the window underneath.
        Item {
            id: characterMask
            x: root.hitArea.x
            y: root.hitArea.y
            width: root.faded || !Assistant.shown ? 0 : root.hitArea.width
            height: root.faded || !Assistant.shown ? 0 : root.hitArea.height
        }

        // The status line and the gap between him and it, so the pointer
        // stays on this surface on its way across.
        Item {
            id: statusMask
            readonly property real gap: Theme.scaled(8)
            x: statusCard.x
            y: root.dockPlace.above ? statusCard.y : statusCard.y - gap
            width: statusCard.shown ? statusCard.width : 0
            height: statusCard.shown ? statusCard.height + gap : 0
        }

        Item {
            id: menuMask
            x: menu.x
            y: menu.y
            width: menu.opened ? menu.width : 0
            height: menu.opened ? menu.height : 0
        }

        Item {
            id: pickerMask
            x: workspacePicker.x
            y: workspacePicker.y
            width: workspacePicker.opened ? workspacePicker.width : 0
            height: workspacePicker.opened ? workspacePicker.height : 0
        }

        // While the button is held the whole output takes the pointer, so
        // every motion of a drag arrives here even before the character's
        // own region has caught up with the pointer.
        Item {
            id: pressMask
            width: root.pressing ? stage.width : 0
            height: root.pressing ? stage.height : 0
        }

        // ---- his menu (a right click on him) -------------------------------------
        Item {
            id: menuAnchor
        }

        DrawerMenu {
            id: menu
            opener: menuAnchor
            accessibleName: I18n.tr("Whiz")
            // Beside him, never over his face (AssistantHelpers.menuPlacement).
            readonly property var place: AssistantHelpers.menuPlacement(root.hitArea, { width: width, height: height },
                { width: root.width, height: root.height }, root.tuck, Math.round(root.size * AssistantHelpers.TUCK_VISIBLE),
                Theme.scaled(8), root.topReserve)
            x: place.x
            y: place.y
            entries: [
                { id: "new", glyph: "edit", label: I18n.tr("New question") },
                { id: "history", glyph: "history", label: I18n.tr("History") },
                root.tuck !== ""
                    ? { id: "untuck", glyph: root.outArrow, label: I18n.tr("Bring out") }
                    : { id: "tuck", glyph: root.asideArrow, label: I18n.tr("Tuck away") }
            ].concat(Settings.assistantAllWorkspaces || root.workspaceChoices.length < 2 ? []
                : [{ id: "move", glyph: "arrows-move", label: I18n.tr("Move to workspace") }], [
                Settings.assistantAllWorkspaces
                    ? { id: "oneWorkspace", glyph: "stack-2", label: I18n.tr("Show on this workspace only") }
                    : { id: "allWorkspaces", glyph: "stack-2", label: I18n.tr("Show on all workspaces") },
                { id: "settings", glyph: "settings", label: I18n.tr("Assistant settings") },
                { id: "hide", glyph: "visibility_off", label: I18n.tr("Hide Whiz") }
            ])
            onChosen: id => root.menuChosen(id)
            // A choice closes the menu before it is handled: the surface keeps
            // the keyboard across that, for the workspaces it may open.
            onAboutToHide: {
                root.menuClosing = true;
                Qt.callLater(() => { root.menuClosing = false; });
            }
            // Found by tests/assistant-overlay.py.
            Component.onCompleted: contentItem.objectName = "assistantMenu"
        }

        // Move to workspace: beside him, where his menu was.
        AssistantWorkspaces {
            id: workspacePicker
            parent: menuAnchor
            readonly property var place: AssistantHelpers.menuPlacement(root.hitArea, { width: width, height: height },
                { width: root.width, height: root.height }, root.tuck, Math.round(root.size * AssistantHelpers.TUCK_VISIBLE),
                Theme.scaled(8), root.topReserve)
            x: place.x
            y: place.y
            choices: root.workspaceChoices
            onChosen: id => Assistant.moveToWorkspace(id)
            Component.onCompleted: contentItem.objectName = "assistantWorkspaces"
        }

        // ---- the first tuck: where he went -------------------------------------
        // Shown once ever (Settings.assistantTuckHintSeen), the first time he
        // is tucked away, beside what still shows of him.
        AssistantSurface {
            id: tuckHint
            objectName: "assistantTuckHint"
            readonly property bool shown: tuckHintTimer.running && root.tuck !== "" && !root.dragging && !root.covered
            readonly property real strip: Math.round(root.size * AssistantHelpers.TUCK_VISIBLE)
            width: Math.min(Theme.scaled(230), root.width - strip - AssistantHelpers.EDGE * 3)
            x: root.tuck === "left" ? strip + AssistantHelpers.EDGE : root.width - strip - AssistantHelpers.EDGE - width
            y: AssistantHelpers.clamp(character.y + root.size / 2 - height / 2, AssistantHelpers.EDGE,
                root.height - height - AssistantHelpers.EDGE)
            padding: Theme.scaled(9)
            spacing: Theme.scaled(1)
            opacity: shown ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: Theme.popoutFadeInDuration }
            }

            Text {
                width: parent.width
                text: I18n.tr("Whiz is tucked away here")
                wrapMode: Text.Wrap
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
            }

            Text {
                width: parent.width
                text: I18n.tr("Click his hat to bring him back")
                wrapMode: Text.Wrap
                color: Theme.textLow
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
            }
        }
    }

    Timer {
        id: tuckHintTimer
        interval: 6000
    }
    onTuckChanged: {
        if (tuck !== "" && settled && !Settings.assistantTuckHintSeen) {
            Settings.set("assistantTuckHintSeen", true);
            tuckHintTimer.restart();
        } else if (tuck === "") {
            tuckHintTimer.stop();
        }
    }

    // The side he would tuck behind from the menu: the nearer one.
    readonly property string nearSide: character.x + root.size / 2 < root.width / 2 ? "left" : "right"
    // His menu, or the workspaces its Move to workspace offers.
    property bool menuClosing: false
    readonly property bool menuOpen: menu.opened || workspacePicker.opened || menuClosing
    // His menu's arrows: out from behind his edge, or towards the nearer one.
    readonly property string outArrow: tuck === "left" ? "chevron_right" : "chevron_left"
    readonly property string asideArrow: nearSide === "left" ? "chevron_left" : "chevron_right"
    // Where Move to workspace can take him: his display's workspaces, as the
    // bar's strip shows them.
    readonly property var workspaceChoices: AssistantHelpers.workspaceChoices(
        WorkspaceHelpers.barEntries(DesktopWorkspaces.snapshot, Assistant.screenName, Hyprland.workspaces.values,
            Settings.modOpts.ws.minSlots, Settings.modOpts.ws.hideEmpty, Assistant.screenWorkspace),
        AssistantHelpers.knownWorkspace(Settings.assistantWorkspace) ? Settings.assistantWorkspace : Assistant.screenWorkspace)
    function openMenu() {
        rest.stop();
        statusGrace.stop();
        statusShown = false;
        menu.open();
    }

    function menuChosen(id) {
        Assistant.stir();
        switch (id) {
        case "new":
            Assistant.newQuestion();
            break;
        case "history":
            Assistant.untuck();
            Assistant.openHistory();
            break;
        case "untuck":
            Assistant.untuck();
            break;
        case "tuck":
            Assistant.moveTo(root.screen.name, root.nearSide === "left" ? 0 : root.width - root.size, root.bubbleY);
            Assistant.tuckTo(root.nearSide);
            break;
        case "move":
            workspacePicker.open();
            break;
        case "allWorkspaces":
            Assistant.setAllWorkspaces(true);
            break;
        case "oneWorkspace":
            Assistant.setAllWorkspaces(false);
            break;
        case "settings":
            Settings.showPanel("assistant", Assistant.screenName);
            break;
        case "hide":
            Assistant.hide();
            break;
        }
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality):
    // a click in the box leaves no ring, the first Tab shows one.
    FocusModalityObserver {}

    property point lastPointer: Qt.point(0, 0)

    // A drop on this output stays here, or lands in a corner or side zone
    // near it, or tucks him behind the side edge it went past. One past the
    // output's edge onto another display lands there, under the pointer.
    function finishDrag() {
        const outputs = Quickshell.screens.map(s => ({ x: s.x, y: s.y, width: s.width, height: s.height }));
        const globalX = root.screen.x + root.lastPointer.x;
        const globalY = root.screen.y + root.lastPointer.y;
        const index = AssistantHelpers.outputAt(outputs, globalX, globalY);
        const target = index >= 0 ? Quickshell.screens[index] : root.screen;
        const grabX = root.pressWindow.x - root.pressBubble.x;
        const grabY = root.pressWindow.y - root.pressBubble.y;
        if (target !== root.screen) {
            if (Settings.assistantTuck !== "")
                Settings.set("assistantTuck", "");
            Assistant.moveTo(target.name,
                AssistantHelpers.clamp(globalX - target.x - grabX, 0, target.width - root.size),
                AssistantHelpers.clamp(globalY - target.y - grabY, 0, target.height - root.size));
        } else if (root.tuckWanted !== "") {
            Assistant.moveTo(root.screen.name, root.tuckWanted === "left" ? 0 : root.width - root.size,
                root.dragY);
            Assistant.tuckTo(root.tuckWanted);
        } else {
            if (Settings.assistantTuck !== "")
                Settings.set("assistantTuck", "");
            const zone = root.snapZone;
            Assistant.moveTo(root.screen.name, zone ? zone.x : AssistantHelpers.clamp(root.dragX, 0,
                root.width - root.size), zone ? zone.y : root.dragY);
        }
        // Carried across a workspace switch, he stays where he was let go.
        Assistant.claimWorkspace(target.name);
        root.dragging = false;
        Assistant.dragging = false;
    }
}
