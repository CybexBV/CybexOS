pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell.Widgets
import "../Common"
import "../Common/IslandHelpers.js" as Helpers
import "../Common/SettingsHelpers.js" as SettingsHelpers
import "../Common/ShelfHelpers.js" as ShelfHelpers
import "../Common/WorkspaceMotion.js" as WorkspaceMotion

// The clock's centre is always the output centre. The two sides can have
// different lengths at rest. A single spring unfolds both and carries the
// very same controls to the header, even if the pointer reverses halfway.
Item {
    id: root

    required property Bar host
    required property real pageWidth
    required property real pageHeight
    required property bool ready
    readonly property alias flashing: places.flashing
    readonly property alias body: pageClip
    readonly property alias hitRegion: hit
    readonly property bool bottomEdge: Settings.position === "bottom"
    readonly property bool open: host.popoutActive
    readonly property bool pinned: open && !peeking
    property bool peeking: false
    property bool blockHoverSwitch: false
    property bool weatherPreview: false
    property var capture: []

    readonly property real pad: Theme.px(10)
    readonly property real step: Math.max(32, Theme.px(36))
    // The clock's own width, which an open page is laid out around.
    readonly property real clockRoom: Math.min(clock.fullWidth, width * 0.53)
    // Closed it can be without its time or date (Settings.islandItems).
    readonly property real restRoom: Math.min(clock.restWidth, clockRoom)
    // The meter and device lines include their own padding. They keep the
    // clock's gestures, and its original width only over an open page.
    readonly property real clockWidth: !open && clock.lineOn ? Math.min(clock.lineWidth, closedLimit) : open ? clockRoom : restRoom
    readonly property real restHeight: Theme.barHeight
    readonly property real lineHeight: Math.max(restHeight, Theme.px(48))
    readonly property real limit: Math.max(1, width - 2 * Theme.px(16))
    // The open header. Left of the clock: the workspaces, then music, the
    // calendar and room for an update. Right of it: weather, the shelf and bell,
    // what it switches with room for a recording's time, and Control Center.
    // `rule` is the room around a divider. The clock stays in the middle, so
    // both sides are as wide as the wider one.
    readonly property real rule: Theme.px(16)
    readonly property int placesShown: limit < Theme.px(480) ? 3 : 5
    readonly property real placesRoom: placesShown * WorkspaceMotion.CELL_WIDTH + 6 + rule
    // Reserve the weather mark even when the recording timer needs its slot.
    // On a narrow output the weather stays on the clock's row.
    readonly property real weatherMark: Theme.type(18) + Theme.px(10)
    readonly property real rightRoom: 7 * step + 2 * rule + weatherMark + Theme.px(4)
    readonly property real naturalWidth: clockRoom + 2 * (pad + Math.max(placesRoom + 3 * step, rightRoom))
    readonly property bool stacked: naturalWidth > limit
    // Too narrow for that, the controls at the edges go on a row of their own.
    readonly property real pitch: stacked ? Math.min(step, (limit - 2 * pad - placesRoom) / 9) : step
    readonly property real rowWidth: placesRoom + 9 * pitch
    // How far the header has come up; its items wait for the growing sides.
    readonly property real headReveal: Math.max(0, Math.min(1, (progress - 0.45) / 0.55))
    readonly property real headInset: blend(0, stacked ? lineHeight : 0)
    readonly property real headHeight: blend(restHeight, stacked ? step : lineHeight)
    readonly property real headRows: lineHeight + (stacked ? step + Theme.px(4) : 0)
    readonly property real headerHeight: headRows + (root.open && privacy.width > 0 ? restHeight : 0)
    readonly property alias privateRegion: privacy
    readonly property real closedLimit: Math.max(1, limit - 2 * (privacy.width + (privacy.width ? Theme.px(5) : 0)))
    readonly property real panelWidth: Math.min(limit, Math.max(naturalWidth, ready ? Math.max(pageWidth, Theme.px(824)) : 0))
    readonly property real panelHeight: headerHeight + (ready ? pageHeight : 0)
    readonly property real progress: unfold.value
    readonly property real centre: width / 2
    readonly property real side: restRoom / 2
    readonly property real recordWidth: 2 * step - Theme.px(8)
    readonly property bool awake: SysInfo.idleInhibitEffective
    readonly property bool focusOn: Notifs.dnd
    readonly property bool restartNeeded: Updates.page === "restart"
    readonly property bool updating: IslandItems.updatesAsk
    readonly property bool updatingApps: Software.flathubBusy && (Software.flathubTask || {}).action === "update"

    // Qt can read both local covers and web artwork. Sample only while a
    // player or track needs it, then let go of the image. No per-frame work.
    Canvas {
        width: 8
        height: 8
        opacity: 0
        readonly property string wanted: available && (root.changingTrack || root.host.popoutOpen("media"))
            && Island.coverUrl !== Island.sampledUrl ? Island.coverUrl : ""
        property string pending: ""
        onWantedChanged: {
            if (pending)
                unloadImage(pending);
            pending = wanted;
            if (pending)
                loadImage(pending);
        }
        onImageLoaded: requestPaint()
        onPaint: {
            if (!pending || !isImageLoaded(pending))
                return;
            const ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);
            ctx.drawImage(pending, 0, 0, width, height);
            const pixels = ctx.getImageData(0, 0, width, height).data;
            const rgb = Helpers.coverTone(pixels);
            if (rgb) {
                const tone = Qt.rgba(rgb[0] / 255, rgb[1] / 255, rgb[2] / 255, 1);
                Island.sample = Qt.hsla(Math.max(0, tone.hslHue), tone.hslSaturation, 0.48, 1);
            } else {
                Island.sample = "transparent";
            }
            Island.sampledUrl = pending;
        }
    }

    // ---- beside the clock -------------------------------------------------
    // What the person wants there always, with its words, and what comes up by
    // itself while there is something to tell: Settings.islandItems says which
    // and where, IslandItems how each one looks. Of what comes up, the two that
    // matter most say how it stands as well, and a third mark on one side
    // folds the least important ones into "+2" (IslandHelpers.rest).
    readonly property var activities: host.liveActivity.activities
    function told(prefix) {
        return activities.find(item => item.kind.startsWith(prefix)) ?? null;
    }
    function words(prefix) {
        const item = told(prefix);
        return item ? item.label : "";
    }

    readonly property int missed: IslandItems.missed
    readonly property string recordNote: Settings.modOpts.indicators.recordingShowElapsed ? Recorder.elapsedLabel : ""
    readonly property string awakeNote: SysInfo.idleInhibited && SysInfo.idleInhibitRemainingSecs > 0
        ? I18n.format("%1 min", [Math.max(1, Math.ceil(SysInfo.idleInhibitRemainingSecs / 60))]) : ""
    readonly property string reminderNote: Reminders.close ? I18n.format("%1 min", [Reminders.minutesLeft]) : ""
    // Their lengths, so that a second going by lays nothing out again.

    FontMetrics {
        id: metrics
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
        font.features: Theme.tabularNumberFeatures
    }
    readonly property real noteLimit: Theme.px(120)
    readonly property real eventLimit: Theme.px(180)
    readonly property string eventCaption: {
        if (!IslandAgenda.meeting)
            return "";
        const suffix = " · " + IslandAgenda.when;
        return metrics.elidedText(IslandAgenda.title, Qt.ElideRight,
            Math.max(0, eventLimit - metrics.advanceWidth(suffix) - 2)) + suffix;
    }
    readonly property var sides: Helpers.sides(Settings.islandItems)
    readonly property var marks: {
        const list = [];
        const add = (on, key, side, order, priority, text, more) => {
            if (on)
                list.push(Object.assign({ key: key, side: side, order: order, priority: priority,
                    text: text ? Math.min(key === "upcoming" ? eventLimit : noteLimit, Math.ceil(metrics.advanceWidth(Helpers.shape(text)))) : 0 }, more));
        };
        // One from the person's list. What asks for attention still goes
        // before one that is only there to be seen.
        const item = (id, key, priority, text, more) => {
            const keep = IslandItems.stays(id);
            add(IslandItems.shown(id), key, sides[id].side, sides[id].order, keep ? Math.max(79, priority) : priority, text,
                Object.assign({ keep: keep }, more));
        };
        void metrics.height;
        const assistant = told("assistant");
        const count = { small: true };
        item("media", "media", 15, "");
        item("reminders", "reminder", 70, reminderNote);
        add(!!IslandAgenda.meeting, "upcoming", -1, -2, 91, eventCaption);
        add(!!IslandJobs.lead, "jobs", -1, -1, IslandJobs.lead?.failed ? 98 : 82, IslandJobs.note);
        item("assistant", "assistant", !assistant ? 0 : assistant.kind === "assistant-wait" ? 95
            : assistant.kind === "assistant-ready" ? 63 : 50, words("assistant"));
        item("shelf", "shelf", IslandItems.newShot ? 57 : 45, IslandItems.notes.shelf, count);
        item("notifications", "bell", 55, IslandItems.notes.notifications, count);
        add(InboxSession.canUndo, "undo", -1, -3, 99, I18n.tr("Undo"), { keep: true });
        item("updates", "update", told("update") ? 65 : 30, "");
        item("weather", "weather", 0, IslandItems.notes.weather);
        item("vol", "volume", 60, IslandItems.notes.vol, count);
        item("wifi", "network", 75, "");
        item("bt", "bluetooth", 12, "");
        item("batt", "battery", IslandItems.batteryLow ? 85 : 0, IslandItems.notes.batt);
        // Four switches share one place in the list.
        const modes = IslandItems.may("modes") ? sides.modes : null;
        if (modes) {
            add(awake, "awake", modes.side, modes.order, 35, awakeNote);
            add(focusOn, "focus", modes.side, modes.order + 1, 40, "");
            add(SysInfo.nightLightEffective, "night", modes.side, modes.order + 2, 10, "");
            add(GameMode.active, "game", modes.side, modes.order + 3, 20, "");
        }
        // Who listens, looks or records always shows, at the far ends.
        add(told("dictation") !== null, "voice", -1, 1000, 90, words("dictation"));
        return list;
    }
    readonly property var plan: Helpers.rest(marks, { step: step, gap: Theme.px(5),
        room: Math.max(0, closedLimit / 2 - side - pad), texts: 2, most: 3 })
    // A whole row replaces both the time and its marks. The page header
    // and its hit targets never move out from under the pointer.
    readonly property bool changingTrack: IslandEvents.showingTrack && IslandEvents.trackScreen === host.outputName
        && Island.inView(host.outputName)
    readonly property bool dictating: host.outputName !== "" && Island.dictationScreen === host.outputName
    readonly property Item moment: open || tray.working ? null : Helpers.winner([
        clock.notice,
        dictating ? { kind: "dictation", item: voice } : null,
        places.flashing ? { kind: "workspace", item: places } : null,
        changingTrack ? { kind: "track", item: track } : null
    ].filter(Boolean))?.item ?? null
    readonly property real extra: moment === voice ? voice.extra : 0
    // One centred action owns the entire closed island, including the hit
    // region. A long label or a mark on just one side cannot move it.
    readonly property bool cardOnly: !open && tray.active
    readonly property bool lineOnly: !open && clock.lineOn && !cardOnly && !moment
    readonly property real actionWidth: cardOnly ? tray.wantedWidth : moment ? Math.min(closedLimit, moment.implicitWidth)
        : lineOnly ? clockWidth : 0
    readonly property real restLeft: actionWidth ? actionWidth / 2 : side + pad + plan.left
    readonly property real restRight: actionWidth ? actionWidth / 2 : side + pad + plan.right
    readonly property real marksOpacity: clock.opacity * (open ? 1 : 1 - clock.lineShown)
    // A window that drips out of the island takes its shape and colour from
    // here (Common/IslandDrop.qml), and the island gives a little as it lets go.
    readonly property bool drawable: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Unknown && !Theme.softwareRenderer
    readonly property real originX: host.screen ? (host.screen.width - width) / 2 : 0
    readonly property alias corner: outline.corner
    readonly property alias surfaceInk: outline.fill
    readonly property real sway: IslandDrop.output === host.outputName ? IslandDrop.sway : 0
    Component.onCompleted: IslandDrop.register(root)
    Component.onDestruction: IslandDrop.forget(root)

    readonly property bool settled: !unfold.moving && !depth.moving && !breadth.moving
        && !leftWing.moving && !rightWing.moving && !clockSpring.moving
        && !traySpring.moving && traySpring.to === tray.wantedHeight
        && !roll.moving && !places.moving && !caption.moving && !coverCard.moving && !clock.lineMoving

    Binding {
        target: root.host
        property: "islandBusy"
        value: privacy.width > 0 || tray.active || clock.lineOn || root.moment !== null
    }

    Connections {
        target: Island
        function onKeyboardRequested(output) {
            if (output !== root.host.outputName)
                return;
            if (tray.focusMessage())
                return;
            if (root.open && root.pinned && root.host.islandKeyboard) {
                Popouts.close();
                return;
            }
            // Request keyboard focus before opening. Otherwise Hyprland
            // can dismiss the new panel before its first frame.
            root.host.islandKeyboard = true;
            if (!root.open)
                root.visit(false);
            root.peeking = false;
            clock.forceActiveFocus(Qt.ShortcutFocusReason);
        }
    }

    function cycle(direction) {
        const names = ["media", "calendar", "weather", "shelf", "notifications", "control",
            "notes", "reminders", "activity"];
        const index = names.indexOf(Popouts.currentName);
        page(names[(index + direction + names.length) % names.length]);
        clock.forceActiveFocus(Qt.ShortcutFocusReason);
    }
    Shortcut {
        enabled: root.pinned
        sequence: "Ctrl+Tab"
        onActivated: root.cycle(1)
    }
    Shortcut {
        enabled: root.pinned
        sequence: "Ctrl+Shift+Tab"
        onActivated: root.cycle(-1)
    }
    Keys.onPressed: event => {
        if (root.open && clock.activeFocus && [Qt.Key_Left, Qt.Key_Right].includes(event.key)) {
            root.cycle(event.key === Qt.Key_Left ? -1 : 1);
            event.accepted = true;
        }
    }

    // The card handles Escape inside its own pages. Header actions and the
    // clock live above that focus scope and need the same way out.
    Keys.onEscapePressed: event => {
        if (root.open) {
            Popouts.close();
            event.accepted = true;
        }
    }

    onMomentChanged: {
        if (moment)
            row.shown = moment;
        clock.dismiss();
    }

    function blend(a, b) { return a + (b - a) * progress; }
    // An item waits for the growing side to reach it: it must never flash
    // outside the island on arrival.
    function coverage(x, width) {
        const room = Math.min(x - (centre - drawnLeft), centre + drawnRight - (x + width));
        return Math.min(1, Math.max(0, 1 + room / pad));
    }
    function page(name) {
        weatherPreview = false;
        peeking = false;
        Popouts.openPanel(name, "center", undefined, host.outputName);
    }
    function visit(hover, name) {
        peeking = hover;
        Popouts.openPanel(name || (Media.playing ? "media" : "calendar"), "center", undefined, host.outputName);
    }
    // Only the folded Island waits for the configured hover delay.
    function pointAt(button, name, over) {
        if (!over) {
            if (preview.button === button)
                preview.stop();
            return;
        }
        // An icon can slide back under the pointer as the page folds.
        // Only a new visit to the resting row may start another preview.
        if (!open && !unfold.moving && Settings.islandHoverMs && !actionWidth) {
            preview.button = button;
            preview.panel = name;
            preview.restart();
        }
    }
    Timer {
        id: preview
        property IslandButton button: null
        property string panel: ""
        interval: Settings.islandHoverMs
        onTriggered: if (Settings.islandHoverMs && button?.over && button.enabled && button.visible
                && !Popouts.open && !root.actionWidth && !root.capture.length)
            root.visit(true, panel)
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
        preview.stop();
        crossingGuard.stop();
        if (!open) {
            host.islandKeyboard = false;
            weatherPreview = false;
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
    // A drag out of the shelf leaves the island by itself: the page it came
    // from stays until the drag is over.
    readonly property bool vacated: !hover.hovered && !press.active && !drop.containsDrag && !Shelf.dragging
    onVacatedChanged: leaveIfNeeded()
    function leaveIfNeeded() {
        if (peeking && vacated)
            leave.restart();
        else
            leave.stop();
    }
    Timer {
        id: leave
        interval: 290
        onTriggered: if (root.open && root.peeking && root.vacated)
            Popouts.close()
    }
    // Follow actual movement across the open header. A button can come to
    // rest under a stationary pointer when the Island unfolds.
    function followHeader() {
        if (!open || unfold.moving || progress !== 1 || !Settings.islandHoverMs
                || blockHoverSwitch || press.active || Shelf.dragging || drop.containsDrag)
            return;
        const name = musicButton.over ? "media" : calendarButton.over ? "calendar"
            : weatherButton.over ? "weather" : "";
        if (name && !host.popoutOpen(name)) {
            weatherPreview = name === "weather";
            visit(peeking, name);
        }
    }
    Timer {
        id: crossingGuard
        interval: Theme.quick
        onTriggered: root.followHeader()
    }
    HoverHandler {
        id: hover
        blocking: false
        onHoveredChanged: root.host.islandHovered = hovered
        onPointChanged: {
            const last = root.host.tooltipPointerPosition;
            const dx = point.position.x - last.x;
            const dy = (point.position.y - last.y) * (root.bottomEdge ? -1 : 1);
            root.host.tooltipPointerPosition = point.position;
            if (!root.open || (!dx && !dy))
                return;
            crossingGuard.stop();
            if ((root.bottomEdge ? root.height - point.position.y : point.position.y) > root.headRows)
                return;
            // Moving into the page can briefly cross a button. Only
            // that path waits to see if the pointer stops on the button.
            if (dy > Math.abs(dx))
                crossingGuard.restart();
            else
                Qt.callLater(root.followHeader);
        }
    }
    PointHandler {
        id: press
        target: null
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
        onDropped: event => {
            if (Shelf.put(event.urls) || Shelf.fetch(event.getDataAsString("application/vnd.portal.filetransfer")))
                event.accept(Qt.CopyAction);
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
    Spring { id: leftWing; to: root.restLeft; live: root.host.animationsReady }
    Spring { id: rightWing; to: root.restRight; live: root.host.animationsReady }
    Spring { id: breadth; to: root.panelWidth; live: root.progress > 0 }
    Spring { id: depth; to: root.panelHeight; live: root.progress > 0 }
    Spring { id: clockSpring; to: root.clockWidth; live: root.host.animationsReady }
    Spring { id: roll; to: root.moment ? 1 : 0; near: 0.002; length: Theme.steady }
    Spring { id: coverCard; to: root.cardOnly ? 1 : 0; near: 0.002; live: root.host.animationsReady }
    Spring { id: traySpring; live: root.host.animationsReady }
    // With reduced motion the spring jumps immediately. Finish measuring the
    // card before that jump can hide it and unload the content being measured.
    Binding {
        target: traySpring
        property: "to"
        value: tray.wantedHeight
        delayed: true
    }
    Spring { id: caption; to: root.extra; live: root.host.animationsReady }
    readonly property real remaining: restHeight * (1 - coverCard.value)
    readonly property real lineBottom: blend(remaining, headerHeight) + caption.value
    readonly property real drawnHeight: blend(remaining, depth.value) + traySpring.value + caption.value + sway
    readonly property real drawnLeft: blend(leftWing.value, breadth.value / 2) - sway * 0.8
    readonly property real drawnRight: blend(rightWing.value, breadth.value / 2) - sway * 0.8

    // The compositor hears only about the destination, never every frame.
    Item {
        id: hit
        x: root.centre - (root.open ? root.panelWidth / 2 : root.restLeft)
        y: root.bottomEdge ? root.height - height : 0
        width: root.open ? root.panelWidth : root.restLeft + root.restRight
        height: root.host.hidden ? 8 : (root.open ? root.panelHeight : root.cardOnly ? 0 : root.restHeight + root.extra) + tray.wantedHeight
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
            wash: root.host.popoutOpen("media") && Island.coverColor.a > 0
                ? Qt.alpha(Island.coverColor, Media.playing ? 0.34 : 0.19) : "transparent"
            Behavior on wash { ColorAnimation { duration: Theme.surfaceDuration } }
            corner: Theme.px(16) + Theme.px(9) * Math.max(root.progress, Math.min(1, (traySpring.value + caption.value) / Theme.px(40)))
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
                onTapped: {
                    root.weatherPreview = false;
                    root.peeking = false;
                }
            }
        }

        IslandTray {
            id: tray
            objectName: "islandTray"
            host: root.host
            paused: Island.authenticating(root.host.outputName)
                || !root.open && !working && (clock.lineOn || root.moment !== null)
            limit: root.open ? root.limit : root.closedLimit
            drawn: traySpring.value
            bottomEdge: root.bottomEdge
            width: Math.min(root.drawnLeft, root.drawnRight) * 2
            anchors.horizontalCenter: parent.horizontalCenter
            y: root.bottomEdge ? root.height - root.lineBottom - height : root.lineBottom
            onFolded: (card, mark) => flyer.fly(card, mark)
        }

        IslandClock {
            id: clock
            activity: !IslandItems.may("updates") || root.open ? "" : Updates.islandStatus
                || (root.updatingApps ? I18n.tr("Updating your Flathub apps…") : "")
            objectName: "islandClock"
            host: root.host
            width: clockSpring.value
            height: root.blend(root.restHeight, root.lineHeight)
            // Use the same fractional centre as the neighbouring hit targets.
            // Rounding just the clock can put its hover area over the cloud.
            x: root.centre - width / 2
            y: root.bottomEdge ? parent.height - height : 0
            expanded: root.open
            pinned: root.pinned
            busy: tray.active || root.moment !== null
            enabled: !root.moment && !root.cardOnly
            opacity: (1 - roll.value) * (1 - coverCard.value)
            visible: opacity > 0
            transform: Translate { y: -roll.value * root.restHeight * 0.5 }
            onPeek: if (!root.capture.length) root.visit(true)
            onActivate: root.pinOrDismiss()
            onVisit: panel => root.page(panel)
            onSettings: {
                Popouts.close();
                Settings.togglePanel(undefined, root.host.outputName);
            }
        }

        Repeater {
            model: [-1, 1]
            delegate: Rectangle {
                required property int modelData
                visible: (modelData < 0 ? root.plan.left : root.plan.right) > 0
                opacity: (1 - root.progress) * root.marksOpacity
                x: root.centre + modelData * root.side
                y: clock.y + (clock.height - height) / 2
                width: 1
                height: Theme.px(13)
                color: Theme.barStroke
            }
        }

        // The contents have their final widths throughout the roll. Only
        // the clip follows the moving sides.
        Item {
            id: row
            property Item shown: null
            width: Math.min(root.drawnLeft, root.drawnRight) * 2
            height: root.restHeight + caption.value
            anchors.horizontalCenter: parent.horizontalCenter
            y: root.bottomEdge ? parent.height - height : 0
            clip: true
            opacity: roll.value
            visible: opacity > 0
            enabled: !!root.moment

            IslandDictation {
                id: voice
                host: root.host
                objectName: "islandVoice"
                visible: root.dictating
                lineHeight: root.restHeight
                bottomEdge: root.bottomEdge
                anchors.horizontalCenter: parent.horizontalCenter
                y: (bottomEdge ? parent.height - height : 0) + (1 - roll.value) * lineHeight * 0.5
                width: Math.min(implicitWidth, root.limit)
                height: implicitHeight
            }

            IslandTrack {
                id: track
                objectName: "islandTrack"
                visible: row.shown === track
                anchors.horizontalCenter: parent.horizontalCenter
                y: (1 - roll.value) * height * 0.5
                width: Math.min(implicitWidth, root.limit)
                height: root.restHeight
                onVisit: root.page("media")
            }

            IslandWorkspaces {
                id: places
                objectName: "islandJourney"
                current: clock.workspace
                host: root.host
                visible: row.shown === places
                anchors.horizontalCenter: parent.horizontalCenter
                y: (1 - roll.value) * height * 0.5
                width: Math.min(implicitWidth, root.limit)
                height: root.restHeight
                WheelHandler {
                    target: null
                    acceptedDevices: PointerDevice.AllDevices
                    onWheel: event => clock.turn(event)
                }
            }
        }

        component Action: IslandButton {
            id: action
            host: root.host
            // Its place in the open header, one-based: below zero left of the
            // clock and counted from it, above zero right of it and counted
            // from the clock on. Zero has no fixed slot in the open header.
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
            // Without a mark it comes out from beside the clock, on its own side.
            readonly property real resting: persist || slot === 0
                ? kept.side * (root.side + kept.offset + kept.width / 2)
                : Math.sign(slot) * (root.side + pitch / 2)
            // Its mark is on the other side of the clock. It goes out on its
            // way there and comes up again past the time, never across it.
            readonly property real crossing: persist && slot !== 0 && kept.side !== Math.sign(slot)
                ? Math.abs(1 - 2 * Math.max(0, Math.min(1, root.progress))) : 1
            property bool timerSlot: false
            readonly property real pitch: root.pitch
            // Keep the controls in two groups at the page edges. Leave
            // room beside the clock for updates and an active recording.
            readonly property real edge: root.panelWidth / 2 - root.pad
            property real pageCentre: resting
            property real pageWidth: kept.width
            readonly property real end: slot === 0 ? pageCentre
                : root.stacked ? root.placesRoom - root.rowWidth / 2 + (slot + (slot < 0 ? 3.5 : 2.5)) * pitch
                : slot < 0 ? root.placesRoom - edge + (slot + 3.5) * pitch
                : edge - (6.5 - slot) * pitch - (slot < 6 ? root.rule : 0) - (slot < 3 ? root.rule : 0)
                    - (Recorder.active && slot < 6 ? (timerSlot ? pitch / 2 : pitch) : 0)
            readonly property real reveal: root.headReveal
            property bool offered: slot !== 0
            Spring { id: rest; to: action.resting; live: action.persist && root.host.animationsReady }
            x: root.centre + root.blend(rest.value, end) - width / 2
            y: root.bottomEdge ? root.height - root.headInset - height : root.headInset
            width: root.blend(persist ? kept.width : pitch, timerSlot && Recorder.active && !root.stacked ? root.recordWidth
                : slot === 0 ? pageWidth : pitch)
            height: root.headHeight
            bottomEdge: root.bottomEdge
            noteShown: kept.text ? 1 - Math.min(1, root.progress * 1.6) : 0
            noteLimit: root.noteLimit
            opacity: root.marksOpacity * root.coverage(x, width) * crossing * (persist ? (offered ? 1 : 1 - reveal) : offered ? reveal : 0)
            visible: opacity > 0
            enabled: root.open ? offered && reveal > 0.65 : !root.actionWidth && persist && root.progress < 0.25
            filled: checkable && on && !recording && root.open
        }

        // Whichever page is open, the workspaces are at the far left.
        Workspaces {
            id: spaces
            objectName: "islandSpaces"
            host: root.host
            most: root.placesShown
            markInk: Island.barInk
            markGlow: Island.barInk
            markForeground: SettingsHelpers.foregroundFor(Island.barInk.toString())
            anchors.verticalCenter: undefined
            x: root.centre + root.blend(-root.side - width,
                root.stacked ? -root.rowWidth / 2 : root.pad - root.panelWidth / 2)
            y: (root.bottomEdge ? root.height - root.headInset - root.headHeight : root.headInset)
                + (root.headHeight - height) / 2
            opacity: root.headReveal * root.marksOpacity * root.coverage(x, width)
            visible: opacity > 0
            enabled: root.open && root.headReveal > 0.65
        }

        // Between the workspaces and the pages, the pages and the switches,
        // and the switches and Control Center.
        Repeater {
            model: [root.pad + root.placesRoom - root.rule / 2 - root.panelWidth / 2,
                root.panelWidth / 2 - root.pad - root.step * (Recorder.active ? 5 : 4) - root.rule * 1.5,
                root.panelWidth / 2 - root.pad - root.step - root.rule / 2]
            delegate: Rectangle {
                required property real modelData
                visible: !root.stacked
                opacity: pageClip.opacity
                width: 1
                height: root.step / 2
                color: Theme.hairline
                x: root.centre + modelData
                y: clock.y + (clock.height - height) / 2
            }
        }

        Action {
            id: musicButton
            objectName: "islandMusic"
            onPointed: over => root.pointAt(musicButton, "media", over)
            slot: -3
            key: "media"
            glyph: "music_note"
            selectionInk: Island.trackInk
            art: Media.hasTrack ? cover : null
            label: I18n.tr("Music")
            selected: root.host.popoutOpen("media")
            tooltipEnabled: !selected
            onTriggered: button => {
                if (button === Qt.MiddleButton && Media.player && Media.player.canTogglePlaying)
                    Media.player.togglePlaying();
                else
                    root.page("media");
            }
            onTurned: steps => {
                if (Media.hasTrack && Media.volumeAvailable) {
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
            id: calendarButton
            objectName: "islandCalendar"
            slot: -2
            glyph: "event"
            label: I18n.tr("Calendar")
            selected: root.host.popoutOpen("calendar")
            tooltipEnabled: !selected
            onTriggered: root.page("calendar")
        }
        Action {
            objectName: "islandUpdate"
            slot: -1
            key: "update"
            offered: root.updating
            glyph: root.restartNeeded ? "refresh" : "deployed_code_update"
            tone: Island.barInk
            label: root.restartNeeded ? Updates.islandStatus
                : root.updatingApps ? I18n.tr("Updating your Flathub apps…")
                : Updates.runActive ? I18n.tr("System update running · Click to view")
                : Updates.ready ? I18n.tr("Update ready to install · Open Software")
                : I18n.tr("System updates available · Open Software")
            onTriggered: {
                Popouts.close();
                Updates.show();
            }
        }
        Action {
            id: shelf
            objectName: "islandShelf"
            slot: 1
            key: "shelf"
            glyph: "inbox"
            readonly property bool pictured: IslandItems.newShot && !Privacy.masking
            art: pictured && !root.open ? shot : null
            note: IslandItems.notes.shelf
            dot: root.open && Shelf.count > 0
            label: pictured ? I18n.tr("New screenshot on the shelf") : I18n.tr("Shelf")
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
            objectName: "islandUndo"
            slot: 0
            key: "undo"
            glyph: "undo"
            note: I18n.tr("Undo")
            noteColor: Island.barInk
            label: I18n.tr("Undo dismiss")
            onTriggered: InboxSession.undo()
        }
        Action {
            id: bell
            objectName: "islandBell"
            slot: 2
            key: "bell"
            glyph: Notifs.missed.length > 0 ? "notifications_active" : "notifications"
            note: IslandItems.notes.notifications
            tone: IslandItems.tones.notifications
            noteColor: Island.barInk
            dot: root.open && Notifs.missed.length > 0
            on: root.missed > 0
            label: root.missed > 0 ? I18n.format("Notifications · %1 unread", [root.missed]) : I18n.tr("Notifications")
            selected: root.host.popoutOpen("notifications")
            onTriggered: root.page("notifications")
        }
        Action {
            objectName: "islandAwake"
            slot: 3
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
            slot: 4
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
            objectName: root.open || !Recorder.active ? "islandRecord" : "islandRecordHeader"
            slot: 5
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
            objectName: "islandReminder"
            slot: 0
            key: "reminder"
            glyph: "alarm"
            ring: Reminders.left
            note: root.reminderNote
            label: Reminders.tooltip
            onTriggered: root.page("reminders")
        }
        Action {
            id: jobs
            objectName: "islandJobs"
            slot: 0
            key: "jobs"
            readonly property var task: IslandJobs.lead
            readonly property bool backup: task?.key === "backup"
            glyph: task?.failed ? "warning" : task?.done ? "check" : backup ? "database" : "download"
            ring: !task || task.failed || task.done ? -1 : task.fraction < 0 ? 0.3 : task.fraction
            busyRing: !!task && task.fraction < 0 && !task.failed
            tone: task?.failed ? Theme.barRedText : Island.barInk
            note: IslandJobs.note
            noteColor: tone
            label: task ? task.title + " · " + task.detail : ""
            onPointed: over => root.pointAt(jobs, "activity", over)
            onTriggered: root.page("activity")
        }
        Action {
            id: upcoming
            objectName: "islandUpcoming"
            slot: 0
            key: "upcoming"
            glyph: IslandAgenda.url ? "videocam" : "event"
            tone: Island.barInk
            noteLimit: root.eventLimit
            note: root.eventCaption
            noteColor: Island.barInk
            label: IslandAgenda.note
            onPointed: over => root.pointAt(upcoming, "activity", over)
            onTriggered: root.page("activity")
        }
        Action {
            id: weatherButton
            onPointed: over => {
                if (Weather.locationSet)
                    root.pointAt(weatherButton, "weather", over);
            }
            objectName: "islandWeather"
            slot: 0
            key: "weather"
            // The same button opens the forecast from any page, including a
            // hover preview. Give up just the number if the shelf moves in.
            readonly property real room: edge - root.clockRoom / 2
                - (root.stacked ? 0 : (Recorder.active ? 7 : 6) * pitch + 2 * root.rule)
            readonly property real withNumber: root.weatherMark + Theme.px(5) + Math.ceil(metrics.advanceWidth(note))
            readonly property bool showNumber: Weather.ready && withNumber <= room
            offered: true
            selected: root.host.popoutOpen("weather")
            selectionInk: tone
            y: clock.y
            height: clock.height
            pageWidth: showNumber ? withNumber : root.weatherMark
            pageCentre: root.clockRoom / 2 + pageWidth / 2 + Math.min(Theme.px(4), (room - pageWidth) / 2)
            tooltipEnabled: !selected
            noteShown: root.blend(kept.text ? 1 : 0, showNumber ? 1 : 0)
            glyph: IslandItems.glyphs.weather
            tone: IslandItems.tones.weather
            note: IslandItems.notes.weather
            label: !Weather.locationSet ? I18n.tr("Weather · enter your city")
                : Weather.offline ? I18n.tr("Weather · offline")
                : [Weather.condition, Weather.place].filter(Boolean).join(" · ")
            // The first click after a hover commits the forecast, even when
            // the previous page was pinned.
            onTriggered: selected && !root.weatherPreview ? root.pinOrDismiss() : root.page("weather")

            // "When open" doesn't keep a forecast running beside the closed clock.
            Claim {
                active: root.open && Weather.locationSet && !Weather.widgetOn
                onClaimed: Weather.acquire()
                onReleased: Weather.release()
            }
        }
        Action {
            objectName: "islandVolume"
            slot: 0
            key: "volume"
            glyph: IslandItems.glyphs.vol
            note: IslandItems.notes.vol
            label: Audio.muted ? I18n.format("Volume %1% · muted · wheel to adjust", [Audio.volume])
                : I18n.format("Volume %1% · wheel to adjust", [Audio.volume])
            onTriggered: button => {
                if (button !== Qt.MiddleButton)
                    root.page("audio");
                else if (Settings.modOpts.vol.middleClick === "mute")
                    Audio.toggleMuted();
            }
            onTurned: steps => Audio.stepVolume(Math.sign(steps) * Settings.modOpts.vol.step / 100)
        }
        Action {
            objectName: "islandNetwork"
            slot: 0
            key: "network"
            glyph: IslandItems.glyphs.wifi
            tone: IslandItems.tones.wifi
            label: IslandItems.offline ? I18n.tr("No internet connection")
                : EthernetState.connected ? I18n.tr("Wired network")
                : WifiState.connected ? I18n.format("Wi-Fi %1", [WifiState.name]) : I18n.tr("Network")
            onTriggered: root.page("wifi")
        }
        Action {
            objectName: "islandBluetooth"
            slot: 0
            key: "bluetooth"
            glyph: IslandItems.glyphs.bt
            tone: IslandItems.tones.bt
            label: BluetoothState.connected ? I18n.tr("Bluetooth connected") : I18n.tr("Bluetooth")
            onTriggered: root.page("bluetooth")
        }
        Action {
            objectName: "islandBattery"
            slot: 0
            key: "battery"
            glyph: IslandItems.glyphs.batt
            tone: IslandItems.tones.batt
            noteColor: IslandItems.batteryLow ? IslandItems.batteryTone : Theme.barTextMid
            note: IslandItems.notes.batt
            label: IslandItems.batteryLow ? I18n.format("Battery at %1 · plug in the charger", [IslandItems.level + "%"])
                : I18n.format("Battery %1% · %2", [IslandItems.level, Battery.statusText])
            onTriggered: root.page("battery")
        }
        // Separate from the folding plan and the temporary card. On an open
        // page these controls occupy their own row inside the header.
        Rectangle {
            id: privacy
            readonly property int icons: Number(Privacy.sharing || Settings.islandPrivacy === "always")
                + Number(Privacy.watching) + Number(Privacy.listening || Privacy.muted)
            readonly property real timerWidth: root.open || !Recorder.active ? 0 : root.recordNote ? root.recordWidth : root.step
            width: icons || timerWidth ? icons * root.step + timerWidth + root.pad : 0
            height: root.restHeight
            visible: width > 0
            x: root.open ? root.centre - width / 2
                : Math.min(root.width - width, root.centre + root.drawnRight + Theme.px(5))
            readonly property real inset: root.open ? root.headRows : 0
            y: root.bottomEdge ? parent.height - inset - height : inset
            color: root.open ? "transparent" : Theme.barBg
            radius: Theme.px(14)
            z: 5
            Row {
                id: privacyRow
                anchors.centerIn: parent
                IslandButton {
                    objectName: "islandSharing"
                    host: root.host
                    visible: Privacy.sharing || Settings.islandPrivacy === "always"
                    width: root.step
                    height: root.restHeight
                    glyph: Privacy.sharing ? "monitor" : "security"
                    tone: Theme.barAmber
                    label: Privacy.sharing ? I18n.tr("Sharing your screen") : I18n.tr("Private details hidden")
                    onTriggered: root.page("activity")
                }
                IslandButton {
                    objectName: "islandCamera"
                    host: root.host
                    visible: Privacy.watching
                    width: root.step
                    height: root.restHeight
                    glyph: "videocam"
                    tone: Theme.barAmber
                    label: I18n.format("%1 is using the camera", [Privacy.watchers.join(", ")])
                    onTriggered: root.page("activity")
                }
                IslandButton {
                    objectName: "islandListening"
                    host: root.host
                    visible: Privacy.listening || Privacy.muted
                    width: root.step
                    height: root.restHeight
                    glyph: Privacy.muted ? "mic_off" : "mic"
                    tone: Privacy.muted ? Theme.barRedText : Theme.barAmber
                    label: (Privacy.muted ? I18n.tr("Unmute microphone") : I18n.tr("Mute microphone"))
                        + (Privacy.listeners.length ? " · " + Privacy.listeners.join(", ") : "")
                    allowRightClick: true
                    onTriggered: button => {
                        if (button === Qt.RightButton)
                            root.page("activity");
                        else
                            Privacy.toggleMute();
                    }
                }
                IslandButton {
                    objectName: root.open ? "islandRecordClosed" : "islandRecord"
                    host: root.host
                    visible: !root.open && Recorder.active
                    width: root.recordNote ? root.recordWidth : root.step
                    height: root.restHeight
                    glyph: "radio_button_checked"
                    recording: true
                    note: root.recordNote
                    noteShown: 1
                    noteColor: Theme.barRedText
                    label: I18n.tr("Stop recording")
                    onTriggered: Recorder.toggle()
                }
            }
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
        More { id: folded; side: "left" }
        More { side: "right" }

        // What folds away goes on to the mark that counts it: the picture of a
        // message to the bell, a screenshot to the shelf, or to "+2" where the
        // mark itself has no place.
        Item {
            id: flyer
            objectName: "islandFlyer"
            property var card: null
            property point from: Qt.point(0, 0)
            property Action goal: null
            readonly property real small: Theme.px(18)
            readonly property real part: flight.value

            function fly(card, mark) {
                const shot = card.entry === null;
                const target = shot ? shelf : bell;
                if (Privacy.masking || Theme.reducedMotion || root.host.hidden || root.open)
                    return;
                from = mark.mapToItem(stage, mark.width / 2, mark.height / 2);
                width = mark.width;
                height = mark.height;
                flyer.card = card;
                goal = target;
                flight.release(0, 0);
            }

            // The mark may come up only now, and move over for it.
            readonly property Action landing: !goal ? null : goal.persist ? goal : folded.persist ? folded : null
            readonly property point to: landing ? Qt.point(root.centre + landing.resting + landing.markOffset,
                landing.y + landing.height / 2) : from

            Spring { id: flight; value: 1; to: 1; near: 0.004; length: Theme.calm }

            visible: !Privacy.masking && card !== null && landing !== null && flight.moving
            opacity: Math.min(1, (1 - part) * 4)
            scale: 1 + (small / Math.max(1, Math.max(width, height)) - 1) * Math.min(1, part)
            x: from.x + (to.x - from.x) * part - width / 2
            y: from.y + (to.y - from.y) * part - height / 2

            Loader {
                anchors.fill: parent
                active: flyer.visible && flyer.card.entry !== null
                sourceComponent: NotifIcon {
                    entry: flyer.card.entry
                    iconSize: Theme.scaled(24, Theme.typeScale)
                    framed: true
                }
            }
            Loader {
                anchors.fill: parent
                active: flyer.visible && flyer.card.entry === null
                sourceComponent: ClippingRectangle {
                    radius: Theme.px(8)
                    color: Theme.barChipHover
                    Image {
                        anchors.fill: parent
                        source: ShelfHelpers.uri(flyer.card.path)
                        sourceSize: Qt.size(Theme.px(260), 0)
                        fillMode: Image.PreserveAspectCrop
                        cache: false
                        mipmap: true
                    }
                }
            }
        }
    }
}
