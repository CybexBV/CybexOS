pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import "../Common"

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
    readonly property real step: Math.max(32, Theme.px(38))
    readonly property real clockWidth: Math.min(clock.implicitWidth, width * 0.53)
    readonly property real restHeight: Theme.barHeight
    readonly property real lineHeight: Math.max(restHeight, Theme.px(48))
    readonly property real limit: Math.max(1, width - 2 * Theme.px(16))
    readonly property real naturalWidth: clockWidth + 2 * (5 * step + pad)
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
    readonly property bool voice: host.liveActivity.dictationOn
    readonly property bool assistant: host.liveActivity.assistantWorking || host.liveActivity.assistantWaiting
        || (Assistant.available && !Assistant.present && (Assistant.unread || Assistant.attentionConversation !== ""))
    readonly property bool night: SysInfo.nightLightEffective
    readonly property bool game: GameMode.active
    readonly property bool reminder: host.liveActivity.reminderSoon

    // Only the active items use space when closed. The update has its own
    // permanent slot in the open header, so its arrival never moves the bell.
    readonly property int leftCount: Number(updating) + Number(voice) + Number(assistant) + Number(reminder)
    readonly property int rightCount: Number(awake) + Number(focusOn) + Number(night) + Number(game)
    readonly property real restStep: Math.min(step, Math.max(0,
        (limit / 2 - side - pad - (Recorder.active ? recordWidth : 0)) / Math.max(1, rightCount)),
        Math.max(0, (limit / 2 - side - pad) / Math.max(1, leftCount)))
    readonly property real restLeft: side + pad + leftCount * restStep
    readonly property real restRight: side + pad + rightCount * restStep + (Recorder.active ? recordWidth : 0)
    readonly property bool settled: !unfold.moving && !depth.moving && !breadth.moving
        && !leftWing.moving && !rightWing.moving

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
        if (peeking && !hover.hovered && !press.active)
            leave.restart();
        else
            leave.stop();
    }
    Timer {
        id: leave
        interval: 290
        onTriggered: if (root.open && root.peeking && !hover.hovered && !press.active)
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

    // Opening, retargeting a page and adding an indicator are independent.
    // The target width/height of a page is held through the close, so a
    // closing motion never tries to collapse its contents a second time.
    Spring {
        id: unfold
        length: root.open ? 235 : 180
        near: 0.001
        to: root.open && root.ready ? 1 : 0
    }
    Spring { id: leftWing; to: root.restLeft; live: root.host.animationsReady }
    Spring { id: rightWing; to: root.restRight; live: root.host.animationsReady }
    Spring { id: breadth; to: root.panelWidth; live: root.progress > 0 }
    Spring { id: depth; to: root.panelHeight; live: root.progress > 0 }
    readonly property real drawnHeight: blend(restHeight, depth.value)
    readonly property real drawnLeft: blend(leftWing.value, breadth.value / 2)
    readonly property real drawnRight: blend(rightWing.value, breadth.value / 2)

    // The compositor hears only about the destination, never every frame.
    Item {
        id: hit
        x: root.centre - (root.open ? root.panelWidth / 2 : root.restLeft)
        y: root.bottomEdge ? root.height - height : 0
        width: root.open ? root.panelWidth : root.restLeft + root.restRight
        height: root.host.hidden ? 8 : root.open ? root.panelHeight : root.restHeight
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
            header: root.headerHeight
            corner: root.blend(Theme.px(16), Theme.px(25))
        }

        // A fixed-width panel behind a moving clip. No layout of the calendar
        // or player on animation frames, and no separate Wayland popup.
        Item {
            id: pageClip
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(root.drawnLeft, root.drawnRight) * 2
            y: root.bottomEdge ? root.height - root.headerHeight - height : root.headerHeight
            height: Math.max(0, root.drawnHeight - root.headerHeight)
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
            y: root.bottomEdge ? root.height - root.headerHeight : root.headerHeight - 1
            width: Math.max(0, pageClip.width - root.pad * 4)
            height: 1
            color: Theme.hairline
            opacity: pageClip.opacity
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
            // reserved for active indicators that only live at rest.
            required property int slot
            property real resting: Math.sign(slot) * (root.side + root.restStep / 2)
            property bool persist: false
            property bool timerSlot: false
            readonly property real pitch: root.stacked ? Math.min(root.step, (root.limit - root.pad) / 9) : root.step
            readonly property real end: slot === 0 ? resting : root.stacked
                ? (slot < 0 ? slot + 1 : Math.min(4, slot)) * pitch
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
            width: timerSlot && (!root.stacked || !root.open) ? root.recordWidth : root.open ? pitch : root.restStep
            height: root.blend(root.restHeight, root.stacked ? root.step : root.lineHeight)
            bottomEdge: root.bottomEdge
            opacity: coverage * (persist ? (offered ? 1 : 1 - reveal) : offered ? reveal : 0)
            visible: opacity > 0
            enabled: root.open ? offered && reveal > 0.65 : persist && root.progress < 0.25
            filled: checkable && on && !recording && root.open
        }

        Action {
            objectName: "islandMusic"
            slot: -5
            glyph: "music_note"
            label: I18n.tr("Music")
            selected: root.open && ["nowplaying", "media"].includes(Popouts.currentName)
            onTriggered: root.page("nowplaying")
        }
        Action {
            objectName: "islandCalendar"
            slot: -4
            glyph: "event"
            label: I18n.tr("Calendar")
            selected: root.host.popoutOpen("calendar")
            onTriggered: root.page("calendar")
        }
        Action {
            objectName: "islandWorkspaces"
            slot: -3
            glyph: "view_quilt"
            label: I18n.tr("Workspaces and tools")
            selected: root.host.popoutOpen("workspaces")
            onTriggered: root.page("workspaces")
        }
        Action {
            objectName: "islandBell"
            slot: -2
            glyph: Notifs.count > 0 ? "notifications_active" : "notifications"
            label: I18n.tr("Notifications")
            selected: root.host.popoutOpen("notifications")
            onTriggered: root.page("notifications")
        }
        Action {
            objectName: "islandUpdate"
            slot: -1
            persist: root.updating
            offered: persist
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
            persist: root.awake
            checkable: true
            on: persist
            glyph: "coffee"
            label: SysInfo.idleInhibitError || (persist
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
            persist: root.focusOn
            resting: root.side + (Number(root.awake) + 0.5) * root.restStep
            checkable: true
            on: persist
            glyph: "notifications_off"
            label: persist ? I18n.format("Turn off Focus · %1 · middle click settings", [Notifs.dndStatus])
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
            persist: Recorder.active
            resting: root.side + (Number(root.awake) + Number(root.focusOn)) * root.restStep + root.recordWidth / 2
            timerSlot: true
            recording: persist
            elapsed: persist && Settings.modOpts.indicators.recordingShowElapsed && !(root.stacked && root.open)
                ? Recorder.elapsedLabel : ""
            glyph: "radio_button_checked"
            label: persist ? I18n.tr("Stop recording") : I18n.tr("Record screen")
            onTriggered: {
                if (Recorder.active)
                    Recorder.toggle();
                else
                    Popouts.capture([Recorder.script, Settings.modOpts.indicators.recordingMode]);
            }
        }
        Rectangle {
            visible: !root.stacked
            opacity: pageClip.opacity
            width: 1
            height: root.step / 2
            color: Theme.hairline
            x: root.centre + root.side + 4 * root.step
            y: clock.y + (clock.height - height) / 2
        }
        Action {
            objectName: "islandControl"
            slot: 5
            glyph: "tune"
            label: I18n.tr("Control Center")
            selected: root.host.popoutOpen("control")
            onTriggered: root.page("control")
        }

        Action {
            slot: 0
            persist: root.voice
            resting: -root.side - (Number(root.updating) + 0.5) * root.restStep
            glyph: "mic"
            label: I18n.tr("Voice dictation active · Click to toggle")
            onTriggered: Dictation.toggle()
        }
        Action {
            slot: 0
            persist: root.assistant
            resting: -root.side - (Number(root.updating) + Number(root.voice) + 0.5) * root.restStep
            glyph: "assistant"
            label: I18n.tr("Ask Cybex")
            onTriggered: Assistant.toggleWork(root.host.outputName)
        }
        Action {
            slot: 0
            persist: root.reminder
            resting: -root.side - (root.leftCount - 0.5) * root.restStep
            glyph: "alarm"
            label: Reminders.tooltip
            onTriggered: root.page("reminders")
        }
        Action {
            slot: 0
            persist: root.night
            resting: root.restRight - root.pad - (Number(root.game) + 0.5) * root.restStep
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
            persist: root.game
            resting: root.restRight - root.pad - root.restStep / 2
            glyph: "sports_esports"
            label: I18n.tr("Turn off game mode")
            onTriggered: GameMode.turnOff()
        }
    }
}
