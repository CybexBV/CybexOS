pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import ".."
import "../../Common"
import "../../Common/SettingsHelpers.js" as SettingsHelpers

// Clock-side quick actions. Inactive and active actions live in distinct
// blocks: disclosure grows outward, while active actions stay pinned against
// the clock. Both blocks retain the user's configured relative ordering.
BarModule {
    id: root

    moduleId: "indicators"
    restingWidth: activeRow.width
    hoverDisclosureWidth: Settings.modOpts.indicators.mode === "hover"
        && inactiveRevealer.visible
        ? Math.max(0, root.width - activeRow.width) : 0
    readonly property string panelName: "reminders"
    readonly property string ocrScript:
        "screen-ocr"
    spacing: 2
    property bool disclosureLatched: false
    property var actionButtons: []

    // Game mode is not one of the configurable actions: it has no inactive
    // form to offer, so it shows only while it is on, after the user's own
    // active actions, and a click turns it off.
    readonly property var gameModeAction:
        ({ id: "game-mode", label: I18n.tr("Game mode"), glyph: "sports_esports" })
    readonly property var actionCatalog: {
        const catalog = {};
        for (const action of SettingsHelpers.INDICATOR_ACTION_CHOICES)
            catalog[action.id] = action;
        catalog[gameModeAction.id] = gameModeAction;
        return catalog;
    }
    // No Settings.revision here: it is bumped by every save (a wallpaper
    // shuffle included), and modOpts is reassigned — never mutated in place —
    // so reading Settings.modOpts.indicators already tracks every edit.
    readonly property var actions: SettingsHelpers.availableIndicatorIds(
            Settings.modOpts.indicators.order, Dictation.available)
        .map(id => actionCatalog[id]).filter(action => action !== undefined)
    readonly property string actionStateKey: [
        Dictation.state, Recorder.active, Reminders.count,
        SysInfo.nightLight, Notifs.dnd, SysInfo.idleInhibited, GameMode.active
    ].join(":")
    readonly property bool reminderOpen: host !== null
        && host.popoutOpen("reminders")
    readonly property bool revealInactive: Settings.modOpts.indicators.mode === "always"
        || (Settings.modOpts.indicators.mode === "hover"
            && (disclosureLatched || reminderOpen))
    readonly property bool disclosureAnimating: inactiveRevealer.widthAnimating
    // The two Repeaters are fed id lists parsed back out of a string: the
    // string only notifies when membership or order really changes, so a
    // re-evaluation that lands on the same ids leaves the buttons (their
    // registered anchors, tooltips and spinners) alone. Each button
    // looks its catalog entry up by id.
    readonly property string inactiveActionsKey: {
        void actionStateKey;
        return JSON.stringify(actions
            .filter(action => actionEnabled(action.id) && !isActive(action.id))
            .map(action => action.id));
    }
    readonly property string activeActionsKey: {
        void actionStateKey;
        return JSON.stringify(actions.filter(action => isActive(action.id)
            && (actionEnabled(action.id) || mandatoryWhileActive(action.id)))
            .map(action => action.id)
            .concat(GameMode.active ? [gameModeAction.id] : []));
    }
    readonly property var inactiveActions: JSON.parse(inactiveActionsKey)
    readonly property var activeActions: JSON.parse(activeActionsKey)

    function actionEnabled(id) {
        return Settings.modOpts.indicators.enabled.indexOf(id) !== -1;
    }

    function mandatoryWhileActive(id) {
        return id === "dictation" || id === "recording";
    }

    function isActive(id) {
        switch (id) {
        case "dictation": return Dictation.busy;
        case "recording": return Recorder.active;
        case "ocr": return false;
        case "reminder": return Reminders.count > 0;
        case "night-light": return SysInfo.nightLight;
        case "dnd": return Notifs.dnd;
        case "stay-awake": return SysInfo.idleInhibited;
        case "game-mode": return GameMode.active;
        default: return false;
        }
    }

    function shortDuration(seconds) {
        const minutes = Math.max(1, Math.ceil(seconds / 60));
        if (minutes < 60)
            return I18n.format("%1m", [minutes]);
        return minutes % 60 === 0 ? I18n.format("%1h", [Math.floor(minutes / 60)])
            : I18n.format("%1h %2m", [Math.floor(minutes / 60), minutes % 60]);
    }

    function labelFor(id) {
        if (id === "recording" && Recorder.active
                && Settings.modOpts.indicators.recordingShowElapsed)
            return Recorder.elapsedLabel;
        if (id === "reminder" && Reminders.count > 0
                && Settings.modOpts.indicators.reminderDisplay === "count")
            return String(Reminders.count);
        if (id === "stay-awake" && SysInfo.idleInhibited
                && SysInfo.idleInhibitUntilMs > 0
                && Settings.modOpts.indicators.idleShowRemaining)
            return shortDuration(SysInfo.idleInhibitRemainingSecs);
        return "";
    }

    function registerAction(button) {
        if (actionButtons.indexOf(button) === -1)
            actionButtons = actionButtons.concat([button]);
        if (host !== null && button.actionId === "reminder")
            host.registerPanel("reminders", button);
    }

    function unregisterAction(button) {
        actionButtons = actionButtons.filter(candidate => candidate !== button);
        if (host !== null && button.actionId === "reminder")
            host.unregisterPanel("reminders", button);
    }

    function tooltipFor(id) {
        switch (id) {
        case "dictation":
            return Dictation.recording ? I18n.tr("Stop dictation · F9")
                : Dictation.transcribing ? I18n.tr("Cancel transcription")
                : I18n.tr("Dictate · F9 · middle click history");
        case "recording": {
            if (Recorder.active)
                return Recorder.outputFile !== ""
                    ? I18n.format("Stop recording · %1", [Recorder.outputFile.split("/").pop()])
                    : I18n.tr("Stop recording");
            const mode = Settings.modOpts.indicators.recordingMode;
            return mode === "window" ? I18n.tr("Record a window")
                : mode === "screen" ? I18n.tr("Record a screen") : I18n.tr("Record a region");
        }
        case "ocr":
            return I18n.tr("Copy text or QR code from a region · Super Shift O");
        case "reminder":
            return Settings.modOpts.indicators.reminderClick === "quick-add"
                ? I18n.format("%1 · click adds %2 min",
                    [Reminders.tooltip, Settings.modOpts.indicators.reminderMinutes])
                : I18n.format("%1 · middle click adds %2 min",
                    [Reminders.tooltip, Settings.modOpts.indicators.reminderMinutes]);
        case "night-light":
            return SysInfo.nightLight ? I18n.tr("Turn off night light · middle click settings")
                : I18n.tr("Turn on night light · middle click settings");
        case "dnd":
            return Notifs.dnd
                ? I18n.format("Turn off Focus · %1 · middle click settings", [Notifs.dndStatus])
                : I18n.tr("Turn on Focus · middle click settings");
        case "stay-awake": {
            if (SysInfo.idleInhibited)
                return I18n.format("Allow idle and sleep · %1 · middle click durations",
                    [SysInfo.idleInhibitStatus]);
            // The same names the widget's settings give these choices.
            const mode = Settings.modOpts.indicators.idleDefaultMode;
            return I18n.format("Stay awake · %1 · middle click durations", [
                mode === "30m" ? I18n.tr("30 min") : mode === "1h" ? I18n.tr("1 hour")
                : mode === "unplugged" ? I18n.tr("Until unplugged") : I18n.tr("Until off")]);
        }
        case "game-mode":
            return I18n.tr("Turn off game mode");
        default: return "";
        }
    }

    function trigger(id, button, mouseButton) {
        switch (id) {
        case "dictation":
            if (mouseButton === Qt.MiddleButton)
                Dictation.toggleHistory();
            else
                Dictation.toggle();
            break;
        case "recording":
            Recorder.toggle(Settings.modOpts.indicators.recordingMode);
            break;
        case "ocr":
            Quickshell.execDetached([root.ocrScript]);
            break;
        case "reminder": {
            const primaryAdds = Settings.modOpts.indicators.reminderClick === "quick-add";
            const add = mouseButton === Qt.MiddleButton ? !primaryAdds : primaryAdds;
            if (add)
                Reminders.add(Settings.modOpts.indicators.reminderMinutes, "");
            else
                host.togglePopout("reminders", isle, button);
            break;
        }
        case "night-light":
            if (mouseButton === Qt.MiddleButton)
                Settings.showSetting("displays", "nightLight", host.outputName);
            else
                SysInfo.toggleNightLight();
            break;
        case "dnd":
            if (mouseButton === Qt.MiddleButton)
                Settings.showPanel("notifications", host.outputName);
            else
                Notifs.toggleDefaultDnd();
            break;
        case "stay-awake":
            if (mouseButton === Qt.MiddleButton)
                Settings.showPanel("power", host.outputName);
            else
                SysInfo.toggleIdleInhibited();
            break;
        case "game-mode":
            GameMode.turnOff();
            break;
        }
    }

    onGroupHoveredChanged: {
        if (groupHovered && Settings.modOpts.indicators.mode === "hover") {
            collapseDelay.stop();
            disclosureLatched = true;
        }
    }

    onHostChanged: {
        if (host === null)
            return;
        host.indicatorDisclosureAnimating = disclosureAnimating;
        for (const button of actionButtons) {
            if (button.actionId === "reminder")
                host.registerPanel("reminders", button);
        }
    }

    // The cluster's width glide comes back only once the layout has taken
    // the revealer's last step: the animation reports it stopped in the same
    // frame as that step, before the rows have laid it out, so handing the
    // glide back at once animated the final few pixels and dragged the active
    // indicators sideways and back.
    onDisclosureAnimatingChanged: {
        if (host === null)
            return;
        if (disclosureAnimating) {
            disclosureSettle.stop();
            host.indicatorDisclosureAnimating = true;
        } else {
            disclosureSettle.restart();
        }
    }

    Timer {
        id: disclosureSettle
        interval: 64
        onTriggered: {
            if (root.host !== null && !root.disclosureAnimating)
                root.host.indicatorDisclosureAnimating = false;
        }
    }

    Connections {
        target: root.host
        enabled: root.host !== null

        function onTooltipPointerInsideChanged() {
            if (root.host.tooltipPointerInside || root.host.popoutActive) {
                collapseDelay.stop();
            } else if (Settings.modOpts.indicators.mode === "hover") {
                collapseDelay.restart();
            }
        }
    }
    Connections {
        target: Popouts
        function onChanged() {
            // A detached view can take hover away from the bar even with a
            // stationary pointer. Preserve disclosure for the whole menu
            // session so its targets cannot move underneath that pointer.
            // Only Reminders needs to reveal an otherwise collapsed strip.
            if (root.host !== null && root.host.popoutActive) {
                collapseDelay.stop();
                if (root.reminderOpen)
                    root.disclosureLatched = true;
            } else if (root.host !== null && !root.host.tooltipPointerInside
                    && Settings.modOpts.indicators.mode === "hover") {
                collapseDelay.restart();
            }
        }
    }

    Timer {
        id: collapseDelay
        interval: 180
        onTriggered: {
            if (root.host !== null && !root.host.tooltipPointerInside
                    && !root.host.popoutActive
                    && Settings.modOpts.indicators.mode === "hover")
                root.disclosureLatched = false;
        }
    }

    component IndicatorAction: Rectangle {
        id: button
        required property string modelData
        readonly property string actionId: modelData
        readonly property var action: root.actionCatalog[actionId] ?? ({})
        readonly property bool activeState: root.isActive(actionId)
        readonly property bool recording: actionId === "recording" && Recorder.active
        readonly property bool transcribing: actionId === "dictation" && Dictation.transcribing
        readonly property string actionLabel: root.labelFor(actionId)
        readonly property color ink: recording ? Theme.barRedFg
            : activeState ? Theme.barAccent
            : hovered ? Theme.barTextHi : Theme.barTextDim
        readonly property bool hovered: actionHover.over

        height: Theme.chipInnerHeight
        width: contents.implicitWidth + (actionLabel === "" ? 12 : 16)
        radius: Theme.chipRadius
        color: recording ? Theme.barRed : "transparent"
        scale: actionMouse.pressed && !Theme.reducedMotion ? 0.92 : 1
        Accessible.role: Accessible.Button
        Accessible.name: root.tooltipFor(actionId)
        Accessible.onPressAction: root.trigger(actionId, button, Qt.LeftButton)

        Behavior on width {
            NumberAnimation {
                duration: Theme.expandDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.springCurve
            }
        }
        Behavior on color { ColorAnimation { duration: Theme.chipFadeDuration } }
        Behavior on scale {
            NumberAnimation {
                duration: Theme.pressDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.springCurve
            }
        }

        BarHover {
            id: actionHover
            anchors.fill: parent
            host: root.host
            target: button
            hitArea: actionMouse
            radius: button.radius
            pressed: actionMouse.pressed
            tint: button.recording ? Theme.barRedFg : Theme.barTextHi
            pressPoint: Qt.point(actionMouse.mouseX, actionMouse.mouseY + actionMouse.y)
        }

        Row {
            id: contents
            anchors.centerIn: parent
            spacing: button.actionLabel === "" ? 0 : 5

            Sym {
                id: actionGlyph
                anchors.verticalCenter: parent.verticalCenter
                name: button.transcribing ? "progress_activity" : (button.action.glyph ?? "")
                size: Theme.iconSmall + 2
                symWeight: 550
                color: button.ink
                // A recording blinks on the elapsed timer's own 1 Hz tick,
                // stepped rather than eased. A continuous pulse repainted
                // every bar at display rate for the whole recording, and
                // handed the screen recorder a new frame to encode each time.
                opacity: button.recording && !Theme.reducedMotion
                    && Recorder.elapsed % 2 === 1 ? 0.45 : 1

                RotationAnimation on rotation {
                    running: button.transcribing && !Theme.reducedMotion
                    from: 0
                    to: 360
                    duration: 850
                    loops: Animation.Infinite
                }
            }

            Text {
                visible: button.actionLabel !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: button.actionLabel
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.bar
                font.weight: Theme.weightSemibold
                font.features: Theme.tabularNumberFeatures
                color: button.ink
            }
        }

        // The bar's full height, like every bar target. The inactive
        // revealer clips, so its actions keep their chip height.
        MouseArea {
            id: actionMouse
            anchors.centerIn: parent
            width: parent.width
            height: Math.max(parent.height, Theme.barHeight)
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
            cursorShape: Qt.PointingHandCursor
            onEntered: {
                if (button.actionId === "reminder")
                    root.host.hoverPopout("reminders", root.isle, button);
            }
            onPositionChanged: {
                if (button.actionId === "reminder")
                    root.host.hoverPopout("reminders", root.isle, button);
            }
            onClicked: mouse => root.trigger(button.actionId, button, mouse.button)
        }

        BarTooltip {
            check: actionHover.check
            text: root.tooltipFor(button.actionId)
            align: -1
            y: button.height + 8
            x: 0
        }

        Component.onCompleted: root.registerAction(button)
        Component.onDestruction: root.unregisterAction(button)
    }

    Revealer {
        id: inactiveRevealer
        orientation: Qt.Horizontal
        reveal: root.revealInactive
        opacity: reveal ? 0.58 : 0

        Row {
            spacing: 2
            Repeater {
                model: root.inactiveActions
                delegate: IndicatorAction {}
            }
        }
    }

    Row {
        id: activeRow
        spacing: 2
        Repeater {
            model: root.activeActions
            delegate: IndicatorAction {}
        }
    }

    Component.onDestruction: {
        if (host !== null)
            host.indicatorDisclosureAnimating = false;
    }
}
