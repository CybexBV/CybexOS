import QtQuick
import QtQuick.Effects
import "../Common"
import "../Popovers"
import "../Common/PanelRegistryData.js" as PanelRegistry
import "../Common/Format.js" as Format

// The surface every bar panel is drawn on: one detached card of glass,
// floating a fixed gap below the bar, centred on whatever opened it.
//
// It springs up out of its trigger — scaled down and offset toward the bar,
// with the transform origin pinned to the trigger's own edge — while the
// content eases in a beat earlier, so the copy is legible before the shape has
// finished settling. Switching panels keeps the same card and morphs its
// geometry, which is what makes hovering along the bar read as one surface
// following the pointer rather than a series of windows.
//
// Two content slots stay alive so a switch can cross-fade rather than blink.
// The slots are keyed by the view's source, not the opening name: names that
// share one view (the drawer tabs, the Day sheet's two triggers) keep the
// front slot and swap in place, so those switches never fade at all.
Item {
    id: host

    required property rect leftIslandRect
    required property rect centerIslandRect
    required property rect rightIslandRect
    required property bool live
    property bool primaryHost: true
    property real outputAvailableHeight: 560

    // Derived from Common/PanelRegistryData.js, which stores paths from the
    // shell root; this host lives one directory down. The strings this
    // produces are the ones that were hand-written here before.
    readonly property var sources: PanelRegistry.sourceMap("../")

    // Panels whose instance may outlive a close, so reopening them skips
    // incubation entirely. Entry criteria: every piece of state the view
    // holds is derived from a singleton, and nothing in it keeps working
    // while it is hidden. At most one slot is kept warm at a time (latchSlot).
    readonly property var warmNames: ["control", "calendar", "notes"]

    function isWarmSlot(slot) {
        return warmNames.some(warm => sameSource(warm, nameFor(slot)))
            && loaderFor(slot).item !== null;
    }

    property bool presented: false
    property bool closing: false
    property bool geometryAnimations: false
    property bool contentAnimations: true
    property string requestedName: ""
    property string slotAName: ""
    property string slotBName: ""
    property int slotASerial: 0
    property int slotBSerial: 0
    property int requestSerial: 0
    property int frontSlot: -1
    // Direction of the most recent intra-session panel switch (-1 left, +1 right, 0 first open/vertical).
    property int morphDirection: 0

    readonly property PopoutPanel activePanel: frontSlot >= 0
        ? loaderFor(frontSlot).item as PopoutPanel : null

    // A little air below the card so a full-height panel does not sit flush
    // against the bottom of the screen, and the margin it will not cross at
    // the sides.
    readonly property int shadowBudget: 20
    readonly property int edgeMargin: Theme.popGap

    // Island rects carry a position-independent distance from the bar's
    // anchored screen edge (see Bar.qml), so all geometry is computed in the
    // top-bar frame and mapped at the end.
    readonly property bool bottomBar: Settings.position === "bottom"
    readonly property real barBottom: Theme.barTopMargin + Theme.barHeight

    readonly property rect activeIslandRect: Popouts.island === "left" ? leftIslandRect
        : Popouts.island === "center" ? centerIslandRect : rightIslandRect
    readonly property rect effectiveAnchor: Popouts.anchorRect.width > 0
        ? Popouts.anchorRect : activeIslandRect

    // Edge drawers keep their screen-edge alignment, on the side of the bar
    // section that opened them; all panels share the same small gap from the
    // menubar and screen edges.
    readonly property string edgeSide: PanelRegistry.edgeSide(Popouts.currentName, Popouts.island)
    // Centre-anchored panels sit at the output's true centre, period: not on
    // the centre island, whose rect breathes when the clock discloses its
    // quick actions, and not on whichever trigger opened them.
    readonly property bool centerAnchoredPanel: PanelRegistry.centerAnchored(Popouts.currentName)

    // Where the card is going, and where it is now. The rendered values are
    // what animate; the targets are recomputed whenever the panel or the
    // output changes.
    property real targetX: 0
    property real targetW: Theme.popWidth
    property real targetH: 0
    property real targetCardH: 0
    property real renderedX: 0
    property real renderedW: Theme.popWidth
    property real renderedH: 0
    property real renderedCardH: 0
    property real openProgress: 0
    property real surfaceOpacity: 0

    // The point the card grows out of, in its own coordinates: the horizontal
    // centre of the trigger, clamped inside the card.
    property real originX: renderedW / 2

    readonly property real bodyTop: barBottom + Theme.popGap
    // The height the layer surface is asked for. Following the animating
    // renderedH would resize the Wayland surface — and recompute the
    // compositor blur — on every frame of a panel-switch morph. Shrinking it
    // after the springs settle is just as visible: layer-shell sends another
    // configure after the card has apparently finished opening. Keep one
    // monotonically growing envelope for the whole mapped lifetime and reset
    // it only after the close animation has unmapped the surface.
    property real surfaceH: 0
    readonly property real requiredHeight: presented
        ? bodyTop + Math.max(1, surfaceH) + shadowBudget : 0
    readonly property alias cardMaskItem: cardHitRegion
    readonly property Item overflowMaskItem: activePanel
        ? activePanel.detachedOverflowItem : null

    function clamp(value, low, high) {
        return Math.max(low, Math.min(high, value));
    }

    function loaderFor(slot) {
        return slot === 0 ? loaderA : loaderB;
    }

    // Different names can present the same view: the two Day-sheet triggers,
    // every drawer tab. For slot reuse the view is what matters — switching
    // between two such names must not incubate a second identical instance
    // and cross-fade to it, which reads as the panel blinking off and on.
    function sameSource(a, b) {
        // Both names must resolve; an unknown or empty name shares no view
        // with anything, itself included.
        return !!sources[a] && sources[a] === sources[b];
    }

    function nameFor(slot) {
        return slot === 0 ? slotAName : slotBName;
    }

    function setNameFor(slot, name) {
        if (slot === 0)
            slotAName = name;
        else
            slotBName = name;
    }

    // At most one slot survives a close: the most recently fronted panel that
    // is safe to keep warm. Everything else is released, so the retained tree
    // stays bounded to a single view no matter how many panels get opened.
    // Matched by source, not name: a drawer slot last presented as "wifi"
    // holds the same warm view "control" names.
    function latchSlot() {
        for (const slot of [frontSlot, 1 - frontSlot]) {
            if (slot < 0 || slot > 1)
                continue;
            if (warmNames.some(warm => sameSource(warm, nameFor(slot)))
                    && loaderFor(slot).item)
                return slot;
        }
        return -1;
    }

    // An outgoing slot is hidden once its fade-out finishes, not merely
    // transparent: panels key their claims (Common/Claim.qml) and pollers on
    // `visible`, so a transparent one kept Bluetooth discovery, the network
    // poll and the rest running behind the incoming panel until the popout
    // closed. The front slot, and a slot incubating or re-seated for the
    // pending request, stay visible so their layout is real before they are
    // measured. Card visibility still hides everything once closed, which is
    // what releases a latched warm panel.
    function slotVisible(slot, opacity) {
        return frontSlot === slot || opacity > 0
            || (requestedName !== "" && nameFor(slot) === requestedName);
    }

    function serialFor(slot) {
        return slot === 0 ? slotASerial : slotBSerial;
    }

    function setSerialFor(slot, serial) {
        if (slot === 0)
            slotASerial = serial;
        else
            slotBSerial = serial;
    }

    function geometryFor(item) {
        // The full host width as a centre-anchored panel's anchor makes every
        // downstream centring below resolve to the screen's midline.
        const anchor = centerAnchoredPanel
            ? Qt.rect(0, 0, host.width, 0) : effectiveAnchor;
        const panel = item as PopoutPanel;
        const contentW = item && item.implicitWidth > 0 ? item.implicitWidth : Theme.popWidth;
        const contentH = item && item.implicitHeight > 0 ? item.implicitHeight : 1;
        const overflowH = panel ? Math.max(0,
            Math.min(contentH - 1, panel.detachedOverflowHeight)) : 0;
        const maxW = Math.max(1, host.width - 2 * edgeMargin);
        const bodyW = Math.round(Math.min(contentW, maxW));

        // Centred on the trigger, then held inside the screen. A panel wider
        // than the room beside its trigger slides along the edge rather than
        // hanging off it, which is what the design's fixed right offsets do
        // for the panels that are wider than the chips that open them. The
        // edge drawer skips all of that: it keeps a small inset from the screen edge no
        // matter which glyph opened its tab.
        const centred = anchor.x + anchor.width / 2 - bodyW / 2;
        const bodyX = edgeSide === "left" ? edgeMargin
            : edgeSide === "right"
            ? Math.max(edgeMargin, Math.round(host.width - edgeMargin - bodyW))
            : Math.round(clamp(centred, edgeMargin,
                Math.max(edgeMargin, host.width - edgeMargin - bodyW)));

        return {
            bodyX: bodyX,
            bodyW: bodyW,
            bodyH: contentH,
            cardH: contentH - overflowH,
            // Kept in the card's own coordinates and clamped away from the
            // corners: a scale origin sitting outside the shape reads as the
            // card sliding rather than growing.
            originX: clamp(anchor.x + anchor.width / 2 - bodyX,
                Theme.popRadius, Math.max(Theme.popRadius, bodyW - Theme.popRadius))
        };
    }

    // Every panel takes the output envelope, because every panel inherits
    // PopoutPanel. The shadow budget is removed before they calculate their
    // implicit size.
    function envelope() {
        return {
            availableWidth: Math.max(1, host.width - 2 * (edgeMargin + 8)),
            availableHeight: Math.max(1, host.outputAvailableHeight
                - host.bodyTop - host.shadowBudget)
        };
    }

    function updateAvailableSize(item) {
        const panel = item as PopoutPanel;
        if (!panel)
            return;
        const env = envelope();
        panel.availableWidth = env.availableWidth;
        panel.availableHeight = env.availableHeight;
    }

    function rememberTargets(geometry) {
        targetX = geometry.bodyX;
        targetW = geometry.bodyW;
        targetH = geometry.bodyH;
        targetCardH = geometry.cardH;
        originX = geometry.originX;
        surfaceH = Math.max(surfaceH, geometry.bodyH);
    }

    function snapClosed(geometry) {
        geometryAnimations = false;
        openProgress = 0;
        surfaceOpacity = 0;
        renderedX = geometry.bodyX;
        renderedW = geometry.bodyW;
        renderedH = geometry.bodyH;
        renderedCardH = geometry.cardH;
        surfaceH = geometry.bodyH;
    }

    function animateToTargets() {
        geometryAnimations = true;
        closing = false;
        renderedX = targetX;
        renderedW = targetW;
        renderedH = targetH;
        renderedCardH = targetCardH;
        openProgress = 1;
        surfaceOpacity = 1;
    }

    function prepareName(name) {
        if (name === "" || sources[name] === undefined)
            return;

        requestedName = name;
        requestSerial++;
        // Prefer a slot that already holds this view (prewarmed or latched),
        // falling back to the inactive slot so an active panel can cross-fade.
        let slot = frontSlot < 0 ? 0 : 1 - frontSlot;
        if (!(sameSource(nameFor(slot), name) && loaderFor(slot).item !== null)) {
            const other = 1 - slot;
            if (other !== frontSlot && sameSource(nameFor(other), name) && loaderFor(other).item !== null)
                slot = other;
            else if (frontSlot < 0 && sameSource(nameFor(1), name) && loaderFor(1).item !== null)
                slot = 1;
        }
        const loader = loaderFor(slot);
        const held = nameFor(slot);
        setSerialFor(slot, requestSerial);

        contentAnimations = false;
        loader.opacity = 0;
        contentAnimations = true;
        if (sameSource(held, name) && loader.item !== null) {
            // A previously inactive slot already contains this view —
            // possibly under a sibling name — and therefore will not emit
            // loaded again. It takes over the new name; the view itself
            // follows Popouts.currentName for what to show. Present at once
            // without polling settleLoadTimer: the card already handles any
            // late size polish through retargetFront().
            setNameFor(slot, name);
            presentSlot(slot, requestSerial);
        } else if (sameSource(held, name) && loader.status === Loader.Loading) {
            // A second Popouts.changed while this view is still incubating —
            // the serial bump above re-armed it; another setSource would
            // restart the incubation from scratch.
            setNameFor(slot, name);
        } else {
            // The envelope travels as initial properties, not as post-load
            // writes: a panel's first layout then happens against its real
            // envelope. Writing it after onLoaded made every size that
            // depends on it correct itself one polish later — a visible
            // twitch just after the content appeared.
            const env = envelope();
            loader.setSource(sources[name], {
                drawBackground: false,
                availableWidth: env.availableWidth,
                availableHeight: env.availableHeight
            });
            setNameFor(slot, name);
        }
    }

    function slotLoaded(slot) {
        if (!Popouts.open || !live || serialFor(slot) !== requestSerial)
            return;
        const item = loaderFor(slot).item;
        if (!item)
            return;
        // Present only once the panel's implicit size has stopped moving. Seed
        // lastW/lastH from the initial measurement so a panel whose size is
        // already settled on load presents after one short polish pass rather
        // than waiting two full intervals starting from -1.
        settleLoadTimer.stop();
        settleLoadTimer.slot = slot;
        settleLoadTimer.serial = serialFor(slot);
        settleLoadTimer.lastW = item.implicitWidth > 1 ? item.implicitWidth : -1;
        settleLoadTimer.lastH = item.implicitHeight > 1 ? item.implicitHeight : -1;
        settleLoadTimer.checks = 0;
        settleLoadTimer.start();
    }

    Timer {
        id: settleLoadTimer
        property int slot: -1
        property int serial: -1
        property real lastW: -1
        property real lastH: -1
        property int checks: 0
        interval: 24
        repeat: true
        onTriggered: {
            if (serial !== host.serialFor(slot) || serial !== host.requestSerial
                    || !Popouts.open) {
                stop();
                return;
            }
            const item = host.loaderFor(slot).item;
            if (!item) {
                stop();
                return;
            }
            checks++;
            const stable = item.implicitWidth === lastW && item.implicitHeight === lastH;
            lastW = item.implicitWidth;
            lastH = item.implicitHeight;
            // The cap keeps a panel whose content genuinely keeps growing
            // from stalling the reveal; anything after it is an ordinary
            // animated retarget.
            if (stable || checks >= 8) {
                stop();
                host.presentSlot(slot, serial);
            }
        }
    }

    function presentSlot(slot, serial) {
        if (serial !== serialFor(slot)
                || serial !== requestSerial
                || !live || !Popouts.open
                || Popouts.currentName !== nameFor(slot))
            return;

        const loader = loaderFor(slot);
        if (!loader.item)
            return;
        const panel = loader.item as PopoutPanel;
        if (panel) {
            panel.drawBackground = false;
            // Sync multi-view panels (e.g. DrawerPopover tabs) before measuring
            // geometry or setting `presented = true`, so a prewarmed/latched
            // drawer never exposes its previous tab and fires its Claims.
            panel.syncTarget(nameFor(slot));
        }

        updateAvailableSize(loader.item);

        const geometry = geometryFor(loader.item);
        const firstOpen = frontSlot < 0 || openProgress < 0.01;
        const oldSlot = frontSlot;
        const dx = geometry.bodyX - targetX;
        morphDirection = (!firstOpen && oldSlot >= 0 && oldSlot !== slot && Math.abs(dx) > 4)
            ? (dx > 0 ? 1 : -1) : 0;
        const slideSpan = !Theme.reducedMotion && morphDirection !== 0 ? Theme.scaled(18) : 0;

        // Front the incoming slot before the card turns visible. After a
        // close, frontSlot still names the latched drawer, so raising
        // `presented` first made that slot visible for one synchronous turn:
        // every Claim in its current tab fired and released again before a
        // frame was drawn — a network snapshot, a Bluetooth helper, a mic
        // capture stream — on every open of an unrelated panel. An outgoing
        // slot that is still fading stays visible through its own opacity.
        frontSlot = slot;
        if (oldSlot >= 0 && oldSlot !== slot) {
            loaderFor(oldSlot).opacity = 0;
            loaderFor(oldSlot).slideOffset = -morphDirection * slideSpan;
        }
        if (slideSpan > 0) {
            loader.slideAnimated = false;
            loader.slideOffset = morphDirection * slideSpan;
            loader.slideAnimated = true;
        } else {
            loader.slideOffset = 0;
        }

        presented = true;
        closeTimer.stop();
        rememberTargets(geometry);
        if (firstOpen) {
            snapClosed(geometry);
            // On first open, surfaceOpacity already fades the whole card in;
            // keep the incoming content at opacity 1 so it does not double-fade
            // behind an empty glass card. Start animating immediately so the
            // very first mapped frame draws the opening card instead of waiting
            // an extra tick at opacity 0. Panel-to-panel morphs still cross-fade.
            contentAnimations = false;
            loader.opacity = 1;
            contentAnimations = true;
            animateToTargets();
            loader.slideOffset = 0;
        }

        Qt.callLater(() => {
            if (!live || !Popouts.open
                    || Popouts.currentName !== nameFor(slot)
                    || frontSlot !== slot)
                return;
            // A nested positioner can finish its last polish after the first
            // geometry read but before the front-slot Connections attach.
            // Re-read once with the slot established so that final size is
            // never missed and clipped by the earlier card envelope.
            retargetFront();
            animateToTargets();
            loader.slideOffset = 0;
            if (!firstOpen) {
                revealTimer.slot = slot;
                revealTimer.restart();
            }
        });
    }

    function retargetFront() {
        // During a cross-fade, the outgoing slot remains front until the new
        // component has completed. Ignore its late implicit-size signals or it
        // can overwrite the incoming panel's geometry.
        if (frontSlot < 0 || !Popouts.open
                || nameFor(frontSlot) !== Popouts.currentName)
            return;
        const loader = loaderFor(frontSlot);
        if (!loader.item)
            return;
        updateAvailableSize(loader.item);
        rememberTargets(geometryFor(loader.item));
        // A correction landing while the card is still fading in is seated
        // instantly: nested positioner heights can only finish settling once
        // the surface renders real frames, so the last step arrives a beat
        // after presentation no matter how long the measurement waited.
        // Springing it read as a twitch; snapping it while the card is at
        // most a third opaque — and the content not yet revealed — is
        // invisible. A switch morph runs at full progress and never takes
        // this branch, so it keeps its one continuous spring.
        if (!closing && openProgress < 0.6) {
            geometryAnimations = false;
            renderedX = targetX;
            renderedW = targetW;
            renderedH = targetH;
            renderedCardH = targetCardH;
            geometryAnimations = true;
        }
        animateToTargets();
    }

    function beginClose() {
        if (!presented || closing)
            return;
        closing = true;
        revealTimer.stop();
        contentAnimations = true;
        loaderA.opacity = 0;
        loaderB.opacity = 0;
        geometryAnimations = true;
        surfaceOpacity = 0;
        openProgress = 0;
        closeTimer.restart();
    }

    function sync() {
        const want = live && Popouts.open && Popouts.currentName !== "";
        if (!want) {
            beginClose();
            return;
        }

        closing = false;
        closeTimer.stop();
        if (frontSlot >= 0 && loaderFor(frontSlot).item
                && sameSource(nameFor(frontSlot), Popouts.currentName)) {
            const loader = loaderFor(frontSlot);
            // A sibling name presenting the view already in front — clock to
            // weather on the Day sheet, one drawer tab to another — takes
            // over the slot in place. The switch is then at most a geometry
            // morph: no second instance, no cross-fade, no blink. The serial
            // bump orphans any pending present from a superseded request.
            if (nameFor(frontSlot) !== Popouts.currentName) {
                setNameFor(frontSlot, Popouts.currentName);
                requestedName = Popouts.currentName;
                requestSerial++;
                setSerialFor(frontSlot, requestSerial);
            }
            const frontPanel = loader.item as PopoutPanel;
            if (frontPanel)
                frontPanel.syncTarget(Popouts.currentName);
            presented = true;
            // A reused slot starts from wherever the card last closed, which
            // for a latched panel may be a different module's position. Seat
            // it on its own trigger first — as a cold open does — or it sweeps
            // across the bar while it grows.
            if (openProgress < 0.01) {
                updateAvailableSize(loader.item);
                snapClosed(geometryFor(loader.item));
                contentAnimations = false;
                loader.opacity = 1;
                contentAnimations = true;
            }
            retargetFront();
            if (loader.opacity < 0.99) {
                revealTimer.slot = frontSlot;
                revealTimer.restart();
            }
            return;
        }
        prepareName(Popouts.currentName);
    }

    Connections {
        target: Popouts

        function onChanged() {
            host.sync();
        }
    }

    // A freshly loaded panel settles its implicit size over several frames —
    // async images arriving, list rows binding — and every change used to
    // restart the geometry springs, which read as hitching right at the start
    // of a morph. Collapse each burst to one retarget per frame.
    property bool retargetQueued: false

    function scheduleRetarget() {
        if (retargetQueued)
            return;
        retargetQueued = true;
        Qt.callLater(() => {
            retargetQueued = false;
            retargetFront();
        });
    }

    Connections {
        target: host.frontSlot === 0 ? loaderA.item : null
        ignoreUnknownSignals: true

        function onImplicitWidthChanged() { host.scheduleRetarget(); }
        function onImplicitHeightChanged() { host.scheduleRetarget(); }
    }

    Connections {
        target: host.frontSlot === 1 ? loaderB.item : null
        ignoreUnknownSignals: true

        function onImplicitWidthChanged() { host.scheduleRetarget(); }
        function onImplicitHeightChanged() { host.scheduleRetarget(); }
    }

    function prewarmDefault() {
        // Prewarm the shared edge drawer asynchronously after FirstFrame on the
        // focused/primary host only while BarPopoutWindow is hidden (zero Claims).
        if (!primaryHost || Popouts.open || presented || slotAName !== "")
            return;
        if (host.width <= 1)
            return;
        const env = envelope();
        slotAName = "control";
        loaderA.setSource(sources["control"], {
            drawBackground: false,
            availableWidth: env.availableWidth,
            availableHeight: env.availableHeight
        });
    }

    Connections {
        target: FirstFrame
        function onPassedChanged() {
            if (FirstFrame.passed)
                Qt.callLater(host.prewarmDefault);
        }
    }

    onLiveChanged: sync()
    onWidthChanged: retargetFront()
    onOutputAvailableHeightChanged: retargetFront()
    Component.onCompleted: {
        sync();
        if (FirstFrame.passed)
            Qt.callLater(host.prewarmDefault);
    }

    Timer {
        id: revealTimer
        property int slot: -1
        interval: Theme.popoutContentRevealDelay
        onTriggered: {
            if (host.live && Popouts.open && host.frontSlot === slot)
                host.loaderFor(slot).opacity = 1;
        }
    }

    // Outlasts the fade as well as the motion: under reduced motion the
    // movement is instant but the card still fades out.
    Timer {
        id: closeTimer
        interval: Math.max(Theme.popoutCloseDuration, Theme.popoutFadeOutDuration) + 60
        onTriggered: {
            // A host handoff closes the old output while the shell-wide
            // popout remains open on the new one. That inactive host must
            // still release its presented surface; otherwise it remaps as a
            // blank qs-bar-popout if it becomes the host again later.
            if (host.live && Popouts.open)
                return;
            host.presented = false;
            host.surfaceH = 0;
            host.closing = false;
            host.geometryAnimations = false;
            host.surfaceOpacity = 0;
            host.contentAnimations = false;
            // Keep both warm slots alive across close so Control/Notifications
            // and Calendar never evict each other; release non-warm panels.
            const keep = host.latchSlot();
            if (keep !== 0 && !host.isWarmSlot(0))
                host.slotAName = "";
            if (keep !== 1 && !host.isWarmSlot(1))
                host.slotBName = "";
            host.frontSlot = keep;
            host.requestedName = keep >= 0 ? host.nameFor(keep) : "";
            host.contentAnimations = true;
        }
    }

    Behavior on openProgress {
        enabled: host.geometryAnimations
        NumberAnimation {
            duration: host.closing ? Theme.popoutCloseDuration : Theme.popoutOpenDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: host.closing ? Theme.popoutExitCurve : Theme.popoutEnterCurve
        }
    }

    Behavior on surfaceOpacity {
        enabled: host.geometryAnimations
        NumberAnimation {
            duration: host.closing ? Theme.popoutFadeOutDuration : Theme.popoutFadeInDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: host.closing ? Theme.easeInCurve : Theme.easeOutCurve
        }
    }

    Behavior on renderedX {
        enabled: host.geometryAnimations && host.openProgress > 0.01
        NumberAnimation {
            duration: Theme.popoutMorphDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.popoutMorphCurve
        }
    }

    Behavior on renderedW {
        enabled: host.geometryAnimations && host.openProgress > 0.01
        NumberAnimation {
            duration: Theme.popoutMorphDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.popoutMorphCurve
        }
    }

    Behavior on renderedH {
        enabled: host.geometryAnimations && host.openProgress > 0.01
        NumberAnimation {
            duration: Theme.popoutMorphDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.popoutMorphCurve
        }
    }

    Behavior on renderedCardH {
        enabled: host.geometryAnimations && host.openProgress > 0.01
        NumberAnimation {
            duration: Theme.popoutMorphDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.popoutMorphCurve
        }
    }

    Behavior on originX {
        enabled: host.geometryAnimations && host.openProgress > 0.01 && !Theme.reducedMotion
        NumberAnimation {
            duration: Theme.popoutMorphDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.popoutMorphCurve
        }
    }

    // ---- the card -------------------------------------------------------
    Item {
        id: card

        readonly property real settle: Format.clamp01(host.openProgress)

        x: host.renderedX
        y: host.bottomBar
            ? host.height - host.bodyTop - Math.max(1, host.renderedH)
            : host.bodyTop
        width: Math.max(1, host.renderedW)
        height: Math.max(1, host.renderedH)
        visible: host.presented && host.renderedH > 0.5
        opacity: Format.clamp01(host.surfaceOpacity)

        // Grows out of the trigger: scaled toward it and nudged back against
        // the bar, with the origin pinned to the trigger's centre on the edge
        // the bar is on.
        transform: [
            Scale {
                origin.x: host.originX
                origin.y: host.bottomBar ? card.height : 0
                xScale: Theme.popoutInitialScale
                    + (1 - Theme.popoutInitialScale) * card.settle
                yScale: Theme.popoutInitialScale
                    + (1 - Theme.popoutInitialScale) * card.settle
            },
            Translate {
                y: (host.bottomBar ? Theme.popoutTravel : -Theme.popoutTravel)
                    * (1 - card.settle)
            }
        ]

        RectangularShadow {
            visible: !Theme.glassActive
            anchors.fill: surface
            radius: surface.radius
            blur: Theme.scaled(16)
            spread: 0
            offset.y: Theme.scaled(3)
            color: Theme.shadowColor
        }

        Rectangle {
            id: surface

            // Every panel uses the same corners, including edge drawers.
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: Math.max(1, host.renderedCardH)
            radius: Theme.popRadius
            color: host.activePanel ? host.activePanel.surfaceColor : Theme.popoutSurface
            border.width: Theme.surfaceBorderWidth
            border.color: host.activePanel
                ? host.activePanel.surfaceBorderColor : Theme.surfaceBorderColor

            Behavior on color {
                ColorAnimation { duration: Theme.surfaceDuration }
            }

            Behavior on border.color {
                ColorAnimation { duration: Theme.surfaceDuration }
            }
        }

        // The content still clips to the native extent while panels morph, but
        // it is no longer clipped to the shorter background card. A declared
        // overflow can therefore paint into the transparent tail below it.
        Item {
            anchors.fill: parent
            clip: true

            FocusScope {
                anchors.fill: parent
                focus: host.presented && Popouts.open

                Keys.onEscapePressed: event => {
                    // PopoutPanel.handleEscape() answers false by default, so
                    // a panel with nothing to go back to dismisses the popout.
                    const panel = host.frontSlot >= 0
                        ? host.loaderFor(host.frontSlot).item as PopoutPanel : null;
                    if (!panel || !panel.handleEscape())
                        Popouts.close();
                    event.accepted = true;
                }

                Loader {
                    id: loaderA
                    property real slideOffset: 0
                    property bool slideAnimated: true
                    // The source arrives through prepareName's setSource call,
                    // never through a binding: setSource is what carries the
                    // envelope as initial properties, and a source binding
                    // would silently clear them.
                    active: host.slotAName !== ""
                    asynchronous: true
                    // Panels lay out once at their own implicit size and are
                    // revealed by the animating card; sizing them to the card
                    // would relayout the whole tree every morph frame.
                    x: 0
                    y: 0
                    width: Math.max(1, implicitWidth)
                    height: Math.max(1, implicitHeight)
                    opacity: 0
                    visible: host.slotVisible(0, opacity)
                    enabled: host.frontSlot === 0 && Popouts.open
                    focus: enabled
                    z: host.frontSlot === 0 ? 2 : 1
                    onLoaded: host.slotLoaded(0)

                    transform: Translate {
                        x: loaderA.slideOffset
                    }

                    Behavior on slideOffset {
                        enabled: host.contentAnimations && loaderA.slideAnimated && !Theme.reducedMotion
                        NumberAnimation {
                            duration: Theme.popoutMorphDuration
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.popoutEnterCurve
                        }
                    }

                    Behavior on opacity {
                        enabled: host.contentAnimations
                        NumberAnimation {
                            duration: Theme.popoutContentFadeDuration
                            easing.type: Easing.OutCubic
                        }
                    }
                }

                Loader {
                    id: loaderB
                    property real slideOffset: 0
                    property bool slideAnimated: true
                    active: host.slotBName !== ""
                    asynchronous: true
                    x: 0
                    y: 0
                    width: Math.max(1, implicitWidth)
                    height: Math.max(1, implicitHeight)
                    opacity: 0
                    visible: host.slotVisible(1, opacity)
                    enabled: host.frontSlot === 1 && Popouts.open
                    focus: enabled
                    z: host.frontSlot === 1 ? 2 : 1
                    onLoaded: host.slotLoaded(1)

                    transform: Translate {
                        x: loaderB.slideOffset
                    }

                    Behavior on slideOffset {
                        enabled: host.contentAnimations && loaderB.slideAnimated && !Theme.reducedMotion
                        NumberAnimation {
                            duration: Theme.popoutMorphDuration
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.popoutEnterCurve
                        }
                    }

                    Behavior on opacity {
                        enabled: host.contentAnimations
                        NumberAnimation {
                            duration: Theme.popoutContentFadeDuration
                            easing.type: Easing.OutCubic
                        }
                    }
                }
            }
        }

        // Trigger-aligned specular beam along the bar-facing edge: sweeps smoothly
        // along the glass rim as the card morphs from one bar trigger to another.
        Rectangle {
            id: anchorBeam
            visible: Theme.opticalEffects && host.presented && host.openProgress > 0.25
            z: 51
            width: Math.min(Math.max(Theme.scaled(56), surface.width * 0.36), Theme.scaled(132))
            height: 2
            x: Math.max(surface.radius, Math.min(surface.width - surface.radius - width,
                host.originX - width * 0.5))
            y: host.bottomBar ? surface.height - height : 0
            opacity: Format.clamp01((host.openProgress - 0.25) / 0.75) * (Theme.dark ? 0.85 : 0.7)
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop {
                    position: 0.35
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, Theme.dark ? 0.42 : 0.38)
                }
                GradientStop {
                    position: 0.5
                    color: Theme.dark
                        ? Qt.rgba(0.92, 0.97, 1.0, 0.72)
                        : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.62)
                }
                GradientStop {
                    position: 0.65
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, Theme.dark ? 0.42 : 0.38)
                }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }

        OpticalRim {
            anchors.fill: surface
            z: 50
            radius: surface.radius
        }
    }

    // The layer-shell input region. Rectangular and untransformed — a mask
    // has to come from real geometry, not from the animating card — and bound
    // to the morph's *target* rather than its per-frame rendered values, so
    // the compositor is told about it once per switch instead of every frame.
    // It stays tight so the desktop around the panel keeps its clicks.
    Item {
        id: cardHitRegion
        x: host.targetX
        y: host.bottomBar
            ? host.height - host.bodyTop - Math.max(0, host.targetH)
            : host.bodyTop
        width: Math.max(1, host.targetW)
        height: Math.max(0, host.targetCardH)
        visible: host.presented && host.openProgress > 0.5 && height > 0.5
    }
}
