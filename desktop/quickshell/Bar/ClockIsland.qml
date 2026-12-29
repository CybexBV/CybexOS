pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell.Widgets
import "../Common"
import "../Common/AgentHelpers.js" as AgentHelpers
import "../Common/Format.js" as Format
import "../Common/IslandHelpers.js" as Helpers
import "../Common/ShelfHelpers.js" as ShelfHelpers

// The clock's centre is always the output centre. The two sides can have
// different lengths at rest. A single spring unfolds both and carries the
// very same controls to the header, even if the pointer reverses halfway.
Item {
    id: root

    required property Bar host
    required property real pageWidth
    required property real pageHeight
    required property bool ready
    readonly property alias flashing: clock.flashing
    readonly property alias body: pageClip
    readonly property alias hitRegion: hit
    readonly property bool bottomEdge: Settings.position === "bottom"
    readonly property bool open: host.popoutActive
    readonly property bool pinned: open && !peeking
    property bool peeking: false
    property var capture: []

    readonly property real pad: Theme.px(10)
    readonly property real step: Math.max(32, Theme.px(36))
    readonly property real clockWidth: Math.min(clock.implicitWidth, width * 0.53)
    // Slimmer where windows have the strip beside it (IslandSpace): the less
    // it covers, the more of them can.
    readonly property bool slim: space.free
    readonly property real slimHeight: Math.max(Theme.typography.bar + 10, Theme.px(26))
    readonly property real restTarget: slim ? slimHeight : Theme.barHeight
    readonly property real restHeight: girth.value
    readonly property real lineHeight: Math.max(Theme.barHeight, Theme.px(48))
    readonly property real limit: Math.max(1, width - 2 * Theme.px(16))
    readonly property real naturalWidth: clockWidth + 2 * (6 * step + pad)
    readonly property bool stacked: naturalWidth > limit
    readonly property real headerHeight: lineHeight + (stacked ? step + Theme.px(4) : 0)
    readonly property real panelWidth: Math.min(limit, Math.max(naturalWidth, ready ? pageWidth : 0))
    readonly property real panelHeight: headerHeight + (ready ? pageHeight : 0)
    readonly property real progress: unfold.value
    readonly property real centre: width / 2
    readonly property real side: clockWidth / 2
    readonly property real recordWidth: 2 * step - Theme.px(8)
    readonly property bool awake: SysInfo.idleInhibitEffective
    readonly property bool focusOn: Notifs.dnd
    readonly property bool updating: Updates.showIndicator || Updates.runActive || Updates.ready

    // ---- beside the clock -------------------------------------------------
    // Everything that is on shows its mark. With live information on, the two
    // that matter most say how it stands as well, and a third mark on one side
    // folds the least important ones into "+2" (IslandHelpers.rest).
    readonly property bool info: Settings.islandInfo
    readonly property var activities: host.liveActivity.activities
    function told(prefix) {
        return activities.find(item => item.kind.startsWith(prefix)) ?? null;
    }
    function words(prefix) {
        const item = told(prefix);
        return info && item ? item.label : "";
    }

    // Music stays for a minute after it was paused, then the clock is alone.
    readonly property bool mediaOn: info && Media.hasTrack && (Media.playing || paused.running)
    readonly property string mediaNote: Media.playing && Media.length > 0
        ? Format.mmss(Math.max(0, Media.length - Media.position)) : ""
    Timer { id: paused; interval: 60000 }
    Connections {
        target: Media
        function onPlayingChanged() {
            if (Media.playing)
                paused.stop();
            else
                paused.restart();
        }
    }

    readonly property int missed: info && !focusOn ? Notifs.missed.length : 0
    readonly property bool lowBattery: info && Battery.isLaptop && !Battery.pluggedIn && Battery.percent > 0
        && Battery.percent <= Settings.modOpts.batt.warnAt
    readonly property string batteryNote: Math.round(Battery.percent) + "%"
    readonly property string recordNote: Settings.modOpts.indicators.recordingShowElapsed ? Recorder.elapsedLabel : ""
    readonly property string awakeNote: info && SysInfo.idleInhibited && SysInfo.idleInhibitRemainingSecs > 0
        ? I18n.format("%1 min", [Math.max(1, Math.ceil(SysInfo.idleInhibitRemainingSecs / 60))]) : ""
    // Claude Code and Codex: the one state that matters most, of those whose
    // window isn't the one in use.
    readonly property var agents: Agents.summary
    readonly property string agentNote: {
        const many = agents.sessions.length;
        const name = many ? AgentHelpers.SHORT[agents.sessions[0].agent] : "";
        switch (agents.state) {
        case "waiting": return many > 1 ? I18n.format("%1 questions", [many]) : I18n.format("%1 asks", [name]);
        case "failed": return many > 1 ? I18n.format("%1 stopped", [many]) : I18n.format("%1 stopped", [name]);
        case "finished": return many > 1 ? I18n.format("%1 done", [many]) : I18n.format("%1 is done", [name]);
        case "working": return many > 1 ? I18n.format("%1 at work", [many])
            : I18n.format("%1 min", [Math.max(1, AgentHelpers.minutes(agents.sessions[0].started, WallClock.date.getTime()))]);
        }
        return "";
    }
    // Their lengths, so that a second going by lays nothing out again.
    readonly property string mediaShape: Helpers.shape(mediaNote)
    readonly property string recordShape: Helpers.shape(recordNote)

    FontMetrics {
        id: metrics
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
        font.features: Theme.tabularNumberFeatures
    }
    readonly property real noteLimit: Theme.px(120)
    readonly property var marks: {
        const list = [];
        const add = (on, key, side, order, priority, text, small) => {
            if (on)
                list.push({ key: key, side: side, order: order, priority: priority, small: small === true,
                    text: text ? Math.min(noteLimit, Math.ceil(metrics.advanceWidth(Helpers.shape(text)))) : 0 });
        };
        void metrics.height;
        const assistant = told("assistant");
        const update = told("update");
        add(updating, "update", -1, 1, update ? 65 : 30, words("update"));
        add(missed > 0, "bell", -1, 2, 55, String(missed), true);
        add(told("dictation") !== null, "voice", -1, 4, 90, words("dictation"));
        add(assistant !== null, "assistant", -1, 5, !assistant ? 0 : assistant.kind === "assistant-wait" ? 95
            : assistant.kind === "assistant-ready" ? 63 : 50, words("assistant"));
        add(told("reminder") !== null, "reminder", -1, 6, 70, words("reminder"));
        add(info && (Shelf.fresh !== "" || Shelf.placed > 0), "shelf", -1, 3, Shelf.fresh !== "" ? 57 : 45,
            Shelf.fresh === "" ? String(Shelf.placed) : "", true);
        add(mediaOn, "media", -1, 7, 58, mediaShape);
        add(awake, "awake", 1, 1, 35, awakeNote);
        add(focusOn, "focus", 1, 2, 40, "");
        add(Recorder.active, "record", 1, 3, 100, recordShape);
        add(info && agents.state !== "", "agents", 1, 4,
            ({ waiting: 96, failed: 64, finished: 62, working: 52 })[agents.state] ?? 0, agentNote);
        add(lowBattery, "battery", 1, 5, 85, batteryNote);
        add(info && Privacy.watching, "camera", 1, 6, 81, "");
        add(info && Privacy.listening, "listening", 1, 7, 80, "");
        add(SysInfo.nightLightEffective, "night", 1, 8, 10, "");
        add(GameMode.active, "game", 1, 9, 20, "");
        return list;
    }
    readonly property var plan: Helpers.rest(marks, { step: step, gap: Theme.px(5),
        room: Math.max(0, limit / 2 - side - pad), texts: 2, most: 3 })
    readonly property real leftSide: side + pad + plan.left
    readonly property real rightSide: side + pad + plan.right
    // While something shows under the clock, the island is as wide as that,
    // and the same on both sides of it.
    readonly property real spread: tray.active ? Math.max(leftSide, rightSide, tray.wantedWidth / 2) : 0
    readonly property real restLeft: Math.max(leftSide, spread)
    readonly property real restRight: Math.max(rightSide, spread)
    readonly property bool settled: !unfold.moving && !depth.moving && !breadth.moving
        && !leftWing.moving && !rightWing.moving && !traySpring.moving

    IslandSpace {
        id: space
        host: root.host
        reachLeft: clock.slimWidth / 2 + root.pad + root.plan.left
        reachRight: clock.slimWidth / 2 + root.pad + root.plan.right
        depth: root.slimHeight
    }
    Binding {
        target: root.host
        property: "islandBusy"
        value: tray.active
    }

    // The card handles Escape inside its own pages. Header actions and the
    // clock live above that focus scope and need the same way out.
    Keys.onEscapePressed: event => {
        if (root.open) {
            Popouts.close();
            event.accepted = true;
        }
    }

    function blend(a, b) { return a + (b - a) * progress; }
    function page(name) {
        peeking = false;
        Popouts.openPanel(name, "center", undefined, host.outputName);
    }
    function visit(hover) {
        peeking = hover;
        Popouts.openPanel(Media.playing ? "nowplaying" : "calendar", "center", undefined, host.outputName);
    }
    function pinOrDismiss() {
        if (!open)
            visit(false);
        else if (peeking)
            peeking = false;
        else
            Popouts.close();
    }

    onOpenChanged: {
        leave.stop();
        if (!open) {
            peeking = false;
            clock.dismiss();
        }
    }

    // Wait for the close to finish before handing a selection or recording
    // to the capture service, including on a slow frame or under reduced motion.
    function finishCapture() {
        if (capture.length && !open && progress === 0) {
            const command = capture;
            capture = [];
            CaptureStudio.runCapture(command);
        }
    }
    onProgressChanged: if (progress === 0) finishCapture()
    Connections {
        target: Popouts
        function onCaptureRequested(command) {
            if (root.open) {
                root.capture = command;
                Popouts.close();
                Qt.callLater(root.finishCapture);
            }
        }
    }
    function leaveIfNeeded() {
        if (peeking && !hover.hovered && !press.active && !drop.containsDrag)
            leave.restart();
        else
            leave.stop();
    }
    Timer {
        id: leave
        interval: 290
        onTriggered: if (root.open && root.peeking && !hover.hovered && !press.active && !drop.containsDrag)
            Popouts.close()
    }
    HoverHandler {
        id: hover
        blocking: false
        onHoveredChanged: {
            root.host.islandHovered = hovered;
            root.leaveIfNeeded();
        }
        onPointChanged: root.host.tooltipPointerPosition = point.position
    }
    PointHandler {
        id: press
        target: null
        onActiveChanged: root.leaveIfNeeded()
    }

    // A file held over the island opens the shelf; let go, and it lies there.
    DropArea {
        id: drop
        anchors.fill: hit
        keys: ["text/uri-list"]
        enabled: !Shelf.dragging
        onContainsDragChanged: Shelf.offered = containsDrag
        onEntered: drag => {
            if (!drag.hasUrls || !ShelfHelpers.maybeFiles(drag.urls)) {
                drag.accepted = false;
                return;
            }
            if (Popouts.currentName !== "shelf" || !root.open) {
                root.peeking = !root.open || root.peeking;
                Popouts.openPanel("shelf", "center", undefined, root.host.outputName);
            }
        }
        onExited: root.leaveIfNeeded()
        onDropped: event => {
            if (Shelf.put(event.urls) || Shelf.fetch(event.getDataAsString("application/vnd.portal.filetransfer")))
                event.accept(Qt.CopyAction);
            root.leaveIfNeeded();
        }
    }

    // Opening, retargeting a page and adding an indicator are independent.
    // The target width/height of a page is held through the close, so a
    // closing motion never tries to collapse its contents a second time.
    Spring {
        id: unfold
        length: root.open ? 235 : 180
        near: 0.001
        to: root.open && root.ready ? 1 : 0
    }
    Spring { id: girth; to: root.restTarget; live: root.host.animationsReady }
    Spring { id: leftWing; to: root.restLeft; live: root.host.animationsReady }
    Spring { id: rightWing; to: root.restRight; live: root.host.animationsReady }
    Spring { id: breadth; to: root.panelWidth; live: root.progress > 0 }
    Spring { id: depth; to: root.panelHeight; live: root.progress > 0 }
    Spring { id: traySpring; to: tray.wantedHeight; live: root.host.animationsReady }
    readonly property real lineBottom: blend(restHeight, headerHeight)
    readonly property real drawnHeight: blend(restHeight, depth.value) + traySpring.value
    readonly property real drawnLeft: blend(leftWing.value, breadth.value / 2)
    readonly property real drawnRight: blend(rightWing.value, breadth.value / 2)

    // The compositor hears only about the destination, never every frame.
    Item {
        id: hit
        x: root.centre - (root.open ? root.panelWidth / 2 : root.restLeft)
        y: root.bottomEdge ? root.height - height : 0
        width: root.open ? root.panelWidth : root.restLeft + root.restRight
        height: root.host.hidden ? 8 : (root.open ? root.panelHeight : root.restTarget) + tray.wantedHeight
    }

    Item {
        id: stage
        anchors.fill: parent
        opacity: root.host.entrance
        transform: Translate { y: root.host.hideShift + root.host.entranceShift }

        RectangularShadow {
            visible: !Theme.glassActive && Theme.opticalEffects
            anchors.fill: outline
            radius: outline.corner
            blur: Theme.px(16)
            offset.y: root.bottomEdge ? -3 : 3
            color: Theme.shadowColor
        }
        IslandOutline {
            id: outline
            x: root.centre - root.drawnLeft
            width: root.drawnLeft + root.drawnRight
            y: root.bottomEdge ? root.height - height : 0
            height: root.drawnHeight
            bottomEdge: root.bottomEdge
            header: root.lineBottom
            corner: Theme.px(16) + Theme.px(9) * Math.max(root.progress, Math.min(1, traySpring.value / Theme.px(40)))
        }

        // A fixed-width panel behind a moving clip. No layout of the calendar
        // or player on animation frames, and no separate Wayland popup.
        Item {
            id: pageClip
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(root.drawnLeft, root.drawnRight) * 2
            readonly property real start: root.headerHeight + traySpring.value
            y: root.bottomEdge ? root.height - start - height : start
            height: Math.max(0, root.drawnHeight - start)
            clip: true
            opacity: Math.max(0, Math.min(1, (root.progress - 0.55) / 0.45))
            enabled: root.open && opacity > 0.75
            visible: opacity > 0
            TapHandler {
                // Commit when interacting with a page, especially an editor.
                onTapped: root.peeking = false
            }
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: root.bottomEdge ? root.height - pageClip.start : pageClip.start - 1
            width: Math.max(0, pageClip.width - root.pad * 4)
            height: 1
            color: Theme.hairline
            opacity: pageClip.opacity
        }

        IslandTray {
            id: tray
            objectName: "islandTray"
            host: root.host
            limit: root.limit
            drawn: traySpring.value
            bottomEdge: root.bottomEdge
            width: Math.min(root.drawnLeft, root.drawnRight) * 2
            anchors.horizontalCenter: parent.horizontalCenter
            y: root.bottomEdge ? root.height - root.lineBottom - height : root.lineBottom
        }

        IslandClock {
            id: clock
            objectName: "islandClock"
            host: root.host
            width: root.clockWidth
            height: root.blend(root.restHeight, root.lineHeight)
            anchors.horizontalCenter: parent.horizontalCenter
            y: root.bottomEdge ? parent.height - height : 0
            expanded: root.open
            pinned: root.pinned
            busy: tray.active
            compact: root.slim && !root.open
            onPeek: if (!root.capture.length) root.visit(true)
            onActivate: root.pinOrDismiss()
            onSettings: {
                Popouts.close();
                Settings.togglePanel(undefined, root.host.outputName);
            }
        }
        Sym {
            anchors.horizontalCenter: parent.horizontalCenter
            y: root.bottomEdge ? clock.y + 1 : clock.height - height - 1
            size: Theme.type(11)
            name: "pin"
            color: Theme.barTextDim
            opacity: root.pinned ? root.progress : 0
        }

        component Action: IslandButton {
            id: action
            host: root.host
            // Signed slots count from the clock out, one-based. Zero is
            // reserved for marks that only live beside the closed clock.
            required property int slot
            // What it is in the plan for the closed clock, if it is there.
            property string key: ""
            readonly property var place: root.plan.places[key] ?? null
            readonly property bool persist: place !== null
            property var kept: ({ side: Math.sign(slot) || 1, offset: 0, width: root.step, text: false })
            onPlaceChanged: keep()
            Component.onCompleted: keep()
            function keep() {
                if (place)
                    kept = place;
            }
            readonly property real resting: kept.side * (root.side + kept.offset + kept.width / 2)
            property bool timerSlot: false
            // Which of the narrow header's eleven columns it is in.
            readonly property int column: slot < 0 ? slot + 1 : slot > 3 ? slot - 1 : slot
            readonly property real pitch: root.stacked ? Math.min(root.step, (root.limit - root.pad) / 11) : root.step
            readonly property real end: slot === 0 ? resting : root.stacked ? column * pitch
                : Math.sign(slot) * (root.side + (Math.abs(slot) - 0.5) * pitch)
                    + (timerSlot ? pitch / 2 - Theme.px(4) : 0)
            readonly property real insetY: root.blend(0, root.stacked ? root.lineHeight : 0)
            readonly property real reveal: Math.max(0, Math.min(1, (root.progress - 0.45) / 0.55))
            // A newly active indicator waits for the growing wing to
            // reach it. It must never flash outside the clock on arrival.
            readonly property real room: Math.min(x - (root.centre - root.drawnLeft),
                root.centre + root.drawnRight - (x + width))
            readonly property real coverage: Math.min(1, Math.max(0, 1 + room / root.pad))
            property bool offered: slot !== 0
            Spring { id: rest; to: action.resting; live: action.persist && root.host.animationsReady }
            x: root.centre + root.blend(rest.value, end) - width / 2
            y: root.bottomEdge ? root.height - insetY - height : insetY
            width: root.blend(persist ? kept.width : pitch, timerSlot && !root.stacked ? root.recordWidth
                : slot === 0 ? kept.width : pitch)
            height: root.blend(root.restHeight, root.stacked ? root.step : root.lineHeight)
            bottomEdge: root.bottomEdge
            noteShown: kept.text ? 1 - Math.min(1, root.progress * 1.6) : 0
            noteLimit: root.noteLimit
            opacity: coverage * (persist ? (offered ? 1 : 1 - reveal) : offered ? reveal : 0)
            visible: opacity > 0
            enabled: root.open ? offered && reveal > 0.65 : persist && root.progress < 0.25
            filled: checkable && on && !recording && root.open
        }

        Action {
            objectName: "islandMusic"
            slot: -6
            key: "media"
            glyph: "music_note"
            art: root.mediaOn ? cover : null
            note: root.mediaNote
            label: root.mediaOn && !root.open ? [Media.player.trackTitle, Media.player.trackArtist].filter(text => text).join(" · ")
                : I18n.tr("Music")
            selected: root.open && ["nowplaying", "media"].includes(Popouts.currentName)
            onTriggered: button => {
                if (button === Qt.MiddleButton && Media.player && Media.player.canTogglePlaying)
                    Media.player.togglePlaying();
                else
                    root.page("nowplaying");
            }
            onTurned: steps => {
                if (root.mediaOn && Media.volumeAvailable) {
                    Media.stepVolume(steps * 0.05);
                    Osd.showPlayer();
                }
            }
            Component {
                id: cover
                MediaArt {
                    player: Media.player
                    radius: Theme.px(6)
                    dimmed: !Media.playing
                    markColor: Theme.barTextDim
                }
            }
        }
        Action {
            objectName: "islandCalendar"
            slot: -5
            glyph: "event"
            label: I18n.tr("Calendar")
            selected: root.host.popoutOpen("calendar")
            onTriggered: root.page("calendar")
        }
        Action {
            objectName: "islandWorkspaces"
            slot: -4
            glyph: "view_quilt"
            label: I18n.tr("Workspaces and tools")
            selected: root.host.popoutOpen("workspaces")
            onTriggered: root.page("workspaces")
        }
        Action {
            id: shelf
            objectName: "islandShelf"
            slot: -3
            key: "shelf"
            glyph: "inbox"
            art: Shelf.fresh !== "" && !root.open ? shot : null
            note: Shelf.fresh === "" ? String(Shelf.placed) : ""
            dot: root.open && Shelf.count > 0
            label: Shelf.fresh !== "" ? I18n.tr("New screenshot on the shelf") : I18n.tr("Shelf")
            selected: root.host.popoutOpen("shelf")
            onTriggered: root.page("shelf")
            Component {
                id: shot
                ClippingRectangle {
                    radius: Theme.px(5)
                    color: Theme.barChipHover
                    Image {
                        anchors.fill: parent
                        source: Shelf.fresh !== "" ? ShelfHelpers.uri(Shelf.fresh) : ""
                        sourceSize: Qt.size(Theme.px(96), 0)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        mipmap: true
                    }
                }
            }
        }
        Action {
            objectName: "islandBell"
            slot: -2
            key: "bell"
            glyph: Notifs.missed.length > 0 ? "notifications_active" : "notifications"
            note: String(root.missed)
            dot: root.open && Notifs.missed.length > 0
            on: root.missed > 0
            label: root.missed > 0 ? I18n.format("Notifications · %1 unread", [root.missed]) : I18n.tr("Notifications")
            selected: root.host.popoutOpen("notifications")
            onTriggered: root.page("notifications")
        }
        Action {
            objectName: "islandUpdate"
            slot: -1
            key: "update"
            offered: root.updating
            note: root.words("update")
            glyph: "deployed_code_update"
            label: Updates.runActive ? I18n.tr("Software Update running · Click to view")
                : Updates.ready ? I18n.tr("Update ready to install · Open Software Update")
                : I18n.tr("System updates available · Open Software Update")
            onTriggered: {
                Popouts.close();
                Updates.show();
            }
        }
        Action {
            objectName: "islandAwake"
            slot: 1
            key: "awake"
            checkable: true
            on: root.awake
            glyph: "coffee"
            note: root.awakeNote
            label: SysInfo.idleInhibitError || (root.awake
                ? I18n.format("Allow idle and sleep · %1 · middle click durations", [SysInfo.idleInhibitStatus])
                : I18n.tr("Stay awake"))
            onTriggered: button => {
                if (button === Qt.MiddleButton) {
                    Popouts.close();
                    Settings.showPanel("power", root.host.outputName);
                } else if (SysInfo.idleInhibited && !root.awake && !SysInfo.idleInhibitPending) {
                    SysInfo.syncIdleInhibit();
                } else {
                    SysInfo.toggleIdleInhibited();
                }
            }
        }
        Action {
            objectName: "islandFocus"
            slot: 2
            key: "focus"
            checkable: true
            on: root.focusOn
            glyph: "notifications_off"
            label: root.focusOn ? I18n.format("Turn off Focus · %1 · middle click settings", [Notifs.dndStatus])
                : I18n.tr("Turn on Focus · middle click settings")
            onTriggered: button => {
                if (button === Qt.MiddleButton) {
                    Popouts.close();
                    Settings.showPanel("notifications", root.host.outputName);
                } else {
                    Notifs.toggleDefaultDnd();
                }
            }
        }
        Action {
            objectName: "islandRecord"
            slot: 3
            key: "record"
            timerSlot: true
            recording: Recorder.active
            note: Recorder.active ? root.recordNote : ""
            // It counts on in the header, where there is room for it.
            noteShown: root.stacked ? (kept.text ? 1 - Math.min(1, root.progress * 1.6) : 0)
                : kept.text || !persist ? 1 : root.progress
            noteColor: Theme.barRedText
            glyph: "radio_button_checked"
            label: Recorder.active ? I18n.tr("Stop recording") : I18n.tr("Record screen")
            onTriggered: {
                if (Recorder.active)
                    Recorder.toggle();
                else
                    Popouts.capture([Recorder.script, Settings.modOpts.indicators.recordingMode]);
            }
        }
        Rectangle {
            // Beside a lit button it would only be a second edge.
            visible: !root.stacked && !root.host.popoutOpen("activity")
            opacity: pageClip.opacity
            width: 1
            height: root.step / 2
            color: Theme.hairline
            x: root.centre + root.side + 4 * root.step
            y: clock.y + (clock.height - height) / 2
        }
        Action {
            objectName: "islandActivity"
            slot: 5
            glyph: "bolt"
            dot: root.open && root.plan.folded.left.length + root.plan.folded.right.length > 0
            label: I18n.tr("Everything that is going on")
            selected: root.host.popoutOpen("activity")
            onTriggered: root.page("activity")
        }
        Action {
            objectName: "islandControl"
            slot: 6
            glyph: "tune"
            label: I18n.tr("Control Center")
            selected: root.host.popoutOpen("control")
            onTriggered: root.page("control")
        }

        Action {
            slot: 0
            key: "voice"
            glyph: "mic"
            on: true
            note: root.words("dictation")
            label: I18n.tr("Voice dictation active · Click to toggle")
            onTriggered: Dictation.toggle()
        }
        Action {
            slot: 0
            key: "assistant"
            glyph: "assistant"
            readonly property bool waits: root.host.liveActivity.assistantWaiting
            tone: waits ? Theme.barAmber : "transparent"
            noteColor: waits ? Theme.barAmber : Theme.barTextMid
            note: root.words("assistant")
            label: root.told("assistant")?.tooltip ?? I18n.tr("Ask Cybex")
            onTriggered: Assistant.toggleWork(root.host.outputName)
        }
        Action {
            slot: 0
            key: "reminder"
            glyph: "alarm"
            note: root.words("reminder")
            label: Reminders.tooltip
            onTriggered: root.page("reminders")
        }
        Action {
            id: agent
            objectName: "islandAgents"
            slot: 0
            key: "agents"
            glyph: ""
            art: brand
            property string mark: ""
            property string about: ""
            // Kept while it leaves, when there is nothing to say any more.
            readonly property var now: root.agents.sessions[0] ?? null
            onNowChanged: if (now) { mark = AgentHelpers.BRANDS[now.agent]; about = AgentHelpers.title(now) }
            readonly property bool waits: root.agents.state === "waiting"
            noteColor: waits ? Theme.barAmber : root.agents.state === "failed" ? Theme.barRedText : Theme.barTextMid
            note: root.agentNote
            label: root.agents.sessions.length > 1
                ? root.agents.sessions.map(item => AgentHelpers.title(item)).slice(0, 4).join(", ")
                : waits ? I18n.format("%1 · Click to answer", [about])
                : root.agents.state === "working" ? I18n.format("%1 · at work", [about]) : I18n.format("%1 · Click to open", [about])
            onTriggered: button => {
                const first = root.agents.sessions[0];
                if (Agents.pending.length)
                    Agents.unfold(root.host.outputName);
                else if (first && root.agents.sessions.length === 1 && root.agents.state !== "working" && Agents.canOpen(first.key))
                    Agents.open(first.key);
                else
                    root.page("activity");
            }
            Component {
                id: brand
                BrandIcon {
                    name: agent.mark
                    scale: 0.82
                    colorized: true
                    normalizeTintSource: true
                    tint: agent.over && !agent.waits ? Theme.barTextHi : agent.noteColor
                }
            }
        }
        Action {
            objectName: "islandBattery"
            slot: 0
            key: "battery"
            glyph: "battery_1_bar"
            readonly property color warning: Battery.percent <= Settings.modOpts.batt.critAt ? Theme.barRedText : Theme.barAmber
            tone: warning
            noteColor: warning
            note: root.batteryNote
            label: I18n.format("Battery at %1 · plug in the charger", [root.batteryNote])
            onTriggered: root.page("battery")
        }
        Action {
            objectName: "islandCamera"
            slot: 0
            key: "camera"
            glyph: "videocam"
            tone: Theme.barAmber
            label: I18n.format("%1 is using the camera", [Privacy.watchers.join(", ")])
            onTriggered: root.page("activity")
        }
        Action {
            objectName: "islandListening"
            slot: 0
            key: "listening"
            glyph: "mic"
            tone: Theme.barAmber
            label: I18n.format("%1 is using the microphone", [Privacy.listeners.join(", ")])
            onTriggered: root.page("activity")
        }
        Action {
            slot: 0
            key: "night"
            glyph: "sunset"
            label: I18n.tr("Turn off night light · middle click settings")
            onTriggered: button => {
                if (button === Qt.MiddleButton)
                    Settings.showSetting("displays", "nightLight", root.host.outputName);
                else
                    SysInfo.toggleNightLight();
            }
        }
        Action {
            slot: 0
            key: "game"
            glyph: "sports_esports"
            label: I18n.tr("Turn off game mode")
            onTriggered: GameMode.turnOff()
        }

        component More: Action {
            id: more
            required property string side
            slot: 0
            key: "more-" + side
            glyph: ""
            note: "+" + root.plan.folded[side].length
            label: I18n.tr("Everything that is going on")
            onTriggered: root.page("activity")
        }
        More { side: "left" }
        More { side: "right" }
    }
}
