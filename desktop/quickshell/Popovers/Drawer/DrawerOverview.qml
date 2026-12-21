pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Services.Mpris
import "../../Common"
import "../../Common/UpdatesHelpers.js" as UpdatesHelpers
import "DrawerFormat.js" as DrawerFormat
import ".."

// The drawer's Overview tab, everyday controls first (2026-11 UI review):
// quick toggles, the two sliders, now playing, a pending update, the system
// summary, then the top processes. That order is also what stays above the
// fold on a 1280×720 laptop. The diagnostics — usage meters, system facts
// and top processes — wait behind the summary's "Show details" (2026-11 UI
// council), collapsed until someone opens them and then kept so for the
// session (DrawerViewState). The person's drawerOverview choices still hide
// any optional section; the system summary is always there. Session actions
// live in the drawer's pinned row (DrawerSessionFooter), not here.
// Everything here is a summary — each row's own tab or panel carries the
// detail.
Column {
    id: root

    property var updateService: Updates
    // DrawerPopover's body height while the host gives one, otherwise 0.
    property real bodyHeightBudget: 0
    // The compact Control Center (Settings.compactControls, the approved
    // 2026-12 design): Wi-Fi and Bluetooth cards, four round toggles, plain
    // sliders and the player lead; the system summary waits behind one
    // "System details" row. Off keeps the layout below exactly as it was.
    property bool compact: false
    // A question for the pinned session row: Overview's update restart.
    signal sessionConfirmRequested(string action, Item origin, string version)

    // The updater's own "restart to finish" page (UpdatesHelpers.page):
    // installed, and waiting only for the restart Software Update would
    // otherwise offer as "Restart Now".
    readonly property bool restartPending: updateService.page === "restart"
    readonly property bool shutdownRequired: restartPending
        && !!(updateService.deployment.firmware || {}).needsShutdown
    // The card would show only because something failed: no update, nothing
    // installing or waiting (UpdatesHelpers.overviewVisible without the
    // error). The Updates service passes Overview a bare request while
    // NixOS packages are pending, and so does this.
    readonly property bool updateErrorOnly: updateService.error !== ""
        && !UpdatesHelpers.overviewVisible(updateService.hasUpdates,
            updateService.nixosPending ? { request: updateService.deployment.request }
                : updateService.deployment, "")
    // A failure earns the Overview only once it is real (2026-11-24 review):
    // the updater has answered this session and a check ran and failed, and
    // none is running now. Before that — nothing checked yet, an updater
    // that is not installed or never answered, a check still under way —
    // the card used to read "Some update sources could not be checked · Not
    // checked". Software Update still shows every error in full.
    readonly property bool updateFailureReal: updateService.statusLoaded
        && !updateService.busy
    readonly property bool updateCardShown: updateService.overviewVisible
        && (!updateErrorOnly || updateFailureReal)
    // When sources were last read, in the clock's format; nothing before the
    // first successful check, where "Not checked" only repeated the title.
    readonly property string checkedLine: updateService.checkedAt
        ? I18n.format("Last checked %1", [Qt.formatTime(updateService.checkedAt,
            Settings.timeFormat)])
        : ""
    // The Cybex OS release this update brings, when it brings one.
    readonly property string updateRelease: {
        const deployment = updateService.deployment || {};
        if (deployment.scope !== "cybexos" && deployment.scope !== "both")
            return "";
        return deployment.availableVersion
            || ((updateService.sources || {}).cybexos || {}).available || "";
    }

    width: parent ? parent.width : 0
    spacing: compact ? Theme.scaled(14) : Theme.scaled(12)

    // The summary's live metrics and brightness share one watcher claim.
    // Keyed on visibility, not construction: the drawer's `control` instance
    // stays latched by the popout host.
    Claim {
        active: root.visible
        onClaimed: SysInfo.acquire()
        onReleased: SysInfo.release()
    }

    // ---- quick toggles ---------------------------------------------------
    // Two-column bento connectivity cards sit cleanly above the four quick-
    // toggle tiles under the same visibility flag.
    DrawerConnectivityRow {
        visible: Settings.drawerOverview.tiles === true
        compact: root.compact
    }

    // Named in full (2026-11-24 review): "Dark mode", "Night light" and "Stay
    // awake" say what they do where "Dark", "Night" and "Awake" did not. At a
    // larger text size or in a narrow drawer a name wraps onto two lines, and
    // every tile in the row grows with it.
    Grid {
        visible: Settings.drawerOverview.tiles === true
        width: parent.width
        columns: 4
        columnSpacing: root.compact ? Theme.scaled(4) : Theme.scaled(6)
        rowSpacing: Theme.scaled(6)

        readonly property real tileWidth: (width - columnSpacing * 3) / 4
        readonly property real tileHeight: Math.max(darkTile.naturalHeight,
            focusTile.naturalHeight, nightTile.naturalHeight, awakeTile.naturalHeight)

        DrawerTile {
            id: darkTile
            round: root.compact
            width: parent.tileWidth
            height: parent.tileHeight
            glyph: "dark_mode"
            label: I18n.tr("Dark mode")
            // The theme the shell draws in; the setting takes effect at once.
            on: Theme.dark
            onToggled: Settings.set("themeMode", Theme.dark ? "light" : "dark")
        }

        DrawerTile {
            id: focusTile
            round: root.compact
            width: parent.tileWidth
            height: parent.tileHeight
            glyph: "do_not_disturb_on"
            label: I18n.tr("Focus")
            description: I18n.tr("Focus: silences notifications")
            on: Notifs.dnd
            onToggled: Notifs.setDnd(!Notifs.dnd)
        }

        DrawerTile {
            id: nightTile
            round: root.compact
            width: parent.tileWidth
            height: parent.tileHeight
            glyph: "nightlight"
            label: I18n.tr("Night light")
            // The tile shows whether hyprsunset runs, not only the setting.
            on: SysInfo.nightLightEffective
            requested: SysInfo.nightLight
            pending: SysInfo.nightLightPending
            error: SysInfo.nightLightError
            onToggled: nightTile.target === SysInfo.nightLight
                ? SysInfo.syncNightLight() : SysInfo.toggleNightLight()
        }

        DrawerTile {
            id: awakeTile
            round: root.compact
            width: parent.tileWidth
            height: parent.tileHeight
            glyph: "coffee"
            label: I18n.tr("Stay awake")
            // Whether the inhibitor holds, not only the setting.
            on: SysInfo.idleInhibitEffective
            requested: SysInfo.idleInhibited
            pending: SysInfo.idleInhibitPending
            error: SysInfo.idleInhibitError
            onToggled: awakeTile.target === SysInfo.idleInhibited
                ? SysInfo.syncIdleInhibit() : SysInfo.toggleIdleInhibited()
        }
    }

    // ---- sliders --------------------------------------------------------
    // The compact layout rules the toggles off from the sliders.
    Rectangle {
        visible: root.compact && Settings.drawerOverview.tiles === true
            && Settings.drawerOverview.sliders === true
        width: parent.width
        height: 1
        color: Theme.hairlineSoft
    }

    Column {
        visible: Settings.drawerOverview.sliders === true
        width: parent.width
        spacing: Theme.scaled(4)

        // Brightness stays out of the way until a display answers: -1 is
        // "not read yet" as well as "nothing to adjust" (SysInfo), and a
        // desktop without either would show a dead row forever.
        DrawerSliderRow {
            glyph: "sunny"
            visible: SysInfo.brightness >= 0
            value: Math.max(0, SysInfo.brightness) / 100
            showValue: true
            plain: root.compact
            accessibleName: I18n.tr("Screen brightness")
            onMoved: v => SysInfo.setBrightness(v * 100)
        }

        DrawerSliderRow {
            glyph: Audio.muted || Audio.volume === 0 ? "volume_off"
                : Audio.volume < 50 ? "volume_down" : "volume_up"
            value: Audio.level
            ready: Audio.ready
            showValue: true
            iconClickable: true
            plain: root.compact
            // The compact layout has no tab strip; this opens Sound.
            detailsName: root.compact ? I18n.tr("Sound details") : ""
            detail: Audio.outputName
            reason: I18n.tr("No output device")
            recoveryText: I18n.tr("Sound settings")
            accessibleName: I18n.tr("Output volume")
            onMoved: v => Audio.setVolume(v)
            onIconClicked: Audio.toggleMuted()
            onRecovery: Settings.showPanel("sound", Popouts.hostScreenName)
            onDetails: Popouts.openPanel("audio", Popouts.island)
        }
    }

    // ---- now playing ---------------------------------------------------
    Rectangle {
        visible: Media.hasTrack && Settings.drawerOverview.media === true
        width: parent.width
        height: Math.max(Theme.scaled(64), mediaText.implicitHeight + Theme.scaled(20))
        radius: root.compact ? Theme.scaled(16) : Theme.rowRadius + 2
        color: Theme.chip
        // Light mode's card edge; dark mode draws none (docs/shell-states.md).
        border.width: Theme.cardEdgeWidth
        border.color: Theme.cardEdge
        clip: true

        // Subtle ambient accent tint + frosted glass top catch behind Now Playing.
        Rectangle {
            visible: Theme.glassActive
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.cardSheenTop }
                GradientStop { position: 0.55; color: "transparent" }
            }
        }

        Rectangle {
            visible: Theme.opticalEffects && Media.playing
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop {
                    position: 0.0
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                        Theme.dark ? 0.18 : 0.11)
                }
                GradientStop { position: 0.72; color: "transparent" }
            }
        }

        MediaArt {
            id: art
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(44)
            height: Theme.scaled(44)
            radius: 8
            player: Media.player
            dimmed: !Media.playing
        }

        Column {
            id: mediaText
            anchors.left: art.right
            anchors.leftMargin: Theme.scaled(12)
            anchors.right: transport.left
            anchors.rightMargin: Theme.controlSpacing
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            Text {
                width: parent.width
                text: Media.player ? Media.player.trackTitle : ""
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                elide: Text.ElideRight
            }

            Text {
                width: parent.width
                text: {
                    if (!Media.player)
                        return "";
                    const artist = Media.player.trackArtist;
                    const app = Media.player.identity;
                    return artist !== "" && app !== ""
                        ? artist + " · " + app : (artist || app);
                }
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
                elide: Text.ElideRight
            }
        }

        Row {
            id: transport
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            DrawerIconButton {
                anchors.verticalCenter: parent.verticalCenter
                glyph: "skip_previous"
                width: Theme.scaled(30)
                height: Theme.scaled(30)
                enabled: Media.player !== null && Media.player.canGoPrevious
                accessibleName: I18n.tr("Previous track")
                onClicked: Media.player.previous()
            }

            Rectangle {
                id: playButton

                readonly property bool playing: Media.player !== null
                    && Media.player.playbackState === MprisPlaybackState.Playing

                anchors.verticalCenter: parent.verticalCenter
                width: Theme.scaled(32)
                height: Theme.scaled(32)
                radius: width / 2
                color: Theme.accent
                scale: playMouse.pressed && !Theme.reducedMotion ? 0.92 : 1
                activeFocusOnTab: true
                border.width: Theme.focusWidth(activeFocus)
                border.color: Theme.accentFg
                Accessible.role: Accessible.Button
                Accessible.name: playing ? I18n.tr("Pause") : I18n.tr("Play")
                Accessible.onPressAction: playButton.toggle()

                Behavior on scale {
                    NumberAnimation {
                        duration: Theme.pressDuration
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.springCurve
                    }
                }

                function toggle() {
                    if (Media.player)
                        Media.player.togglePlaying();
                }

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                            || event.key === Qt.Key_Space) {
                        playButton.toggle();
                        event.accepted = true;
                    }
                }

                StateLayer {
                    anchors.fill: parent
                    radius: parent.radius
                    hovered: playMouse.containsMouse
                    pressed: playMouse.pressed
                    tint: Theme.accentFg
                    pressPoint: Qt.point(playMouse.mouseX, playMouse.mouseY)
                }

                Rectangle {
                    visible: Theme.opticalEffects
                    anchors.fill: parent
                    anchors.margins: -3
                    z: -1
                    radius: width / 2
                    color: Theme.accentGlow
                    opacity: 0.28
                }

                Rectangle {
                    visible: Theme.opticalEffects
                    anchors.fill: parent
                    radius: parent.radius
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.38) }
                        GradientStop { position: 0.55; color: Qt.rgba(1, 1, 1, 0.04) }
                        GradientStop { position: 1.0; color: Qt.rgba(0, 0.08, 0.24, 0.22) }
                    }
                }

                Sym {
                    anchors.centerIn: parent
                    name: playButton.playing ? "pause" : "play_arrow"
                    size: Theme.iconMedium
                    color: Theme.accentFg
                }

                MouseArea {
                    id: playMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        playButton.forceActiveFocus();
                        playButton.toggle();
                    }
                }
            }

            DrawerIconButton {
                anchors.verticalCenter: parent.verticalCenter
                glyph: "skip_next"
                width: Theme.scaled(30)
                height: Theme.scaled(30)
                enabled: Media.player !== null && Media.player.canGoNext
                accessibleName: I18n.tr("Next track")
                onClicked: Media.player.next()
            }
        }
    }

    // ---- pending update --------------------------------------------------
    // One compact card with one action, shown by the updater's own rule
    // (Updates.overviewVisible), except for a failure that is not yet real
    // (updateCardShown). A finished install asks to restart; the
    // pinned session row confirms it and then restarts through Session, as
    // Software Update's "Restart Now" does. Anything else opens Software
    // Update, which owns review, install and recovery.
    Rectangle {
        objectName: "overviewUpdates"
        visible: Settings.drawerOverview.updates === true && root.updateCardShown
        width: parent.width
        height: Math.max(Theme.scaled(56),
            Math.max(updateCopy.implicitHeight, Theme.inlineActionHeight) + Theme.scaled(20))
        radius: Theme.scaled(14)
        color: Theme.chip
        // Light mode's card edge; dark glass mode draws its frosted rim.
        border.width: Theme.cardEdgeWidth
        border.color: Theme.opticalEffects
            ? (root.updateService.error !== ""
                ? Theme.amberBorder
                : Theme.accentAlpha(Theme.dark ? 0.26 : 0.22))
            : Theme.cardEdge
        clip: true

        Rectangle {
            visible: Theme.glassActive
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.cardSheenTop }
                GradientStop { position: 0.55; color: "transparent" }
            }
        }

        Rectangle {
            visible: Theme.opticalEffects
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop {
                    position: 0.0
                    color: root.updateService.error !== ""
                        ? Theme.amberBgSoft
                        : Theme.accentAlpha(Theme.dark ? 0.14 : 0.09)
                }
                GradientStop { position: 0.65; color: "transparent" }
            }
        }

        Rectangle {
            visible: Theme.glassActive
            x: parent.radius
            y: 1
            width: Math.max(0, parent.width - parent.radius * 2)
            height: 1
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 0.5; color: Theme.cardSheenEdge }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }

        Accessible.role: Accessible.StaticText
        Accessible.name: [updateTitle.text, updateDetail.text].filter(Boolean).join(". ")

        Rectangle {
            id: updatesBadge
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(34)
            height: Theme.scaled(34)
            radius: width / 2
            color: root.updateService.error !== ""
                ? Theme.amberBgSoft
                : Theme.accentAlpha(Theme.dark ? 0.18 : 0.14)
            border.width: Theme.glassActive ? 1 : 0
            border.color: root.updateService.error !== ""
                ? Theme.amberBorder
                : Theme.accentAlpha(Theme.dark ? 0.34 : 0.26)

            Sym {
                anchors.centerIn: parent
                name: root.restartPending ? "restart_alt"
                    : root.updateService.hasUpdates || root.updateService.ready
                        ? "download" : "info"
                size: Theme.iconMedium
                color: root.updateService.error !== "" ? Theme.amber : Theme.accentText
            }
        }

        Column {
            id: updateCopy
            anchors.left: updatesBadge.right
            anchors.leftMargin: Theme.scaled(12)
            anchors.right: updateActions.left
            anchors.rightMargin: Theme.controlSpacing
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(2)

            Text {
                id: updateTitle
                width: parent.width
                text: root.restartPending && root.updateRelease !== ""
                    ? I18n.format("Cybex OS %1 is ready", [root.updateRelease])
                    : root.updateService.summary
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                Accessible.ignored: true
            }

            Text {
                id: updateDetail
                width: parent.width
                visible: text !== ""
                // A title that already names the release needs no scope
                // after it; one line keeps the summary above the fold.
                text: root.restartPending
                    ? (root.shutdownRequired ? I18n.tr("Shut down to finish") : I18n.tr("Restart to finish"))
                        + (root.updateRelease !== "" ? "" : " · " + root.updateService.scopeLabel)
                    : root.updateService.hasUpdates || root.updateService.ready
                        || root.updateService.runActive
                    ? root.updateService.scopeLabel
                    : root.checkedLine
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                color: Theme.textMid
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                Accessible.ignored: true
            }
        }

        Item {
            id: updateActions
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            width: root.restartPending ? restartAction.width : reviewAction.width
            height: Theme.inlineActionHeight

            // Primary: the one next step. Asks first, in the session row.
            ActionButton {
                id: restartAction
                objectName: "overviewUpdateRestart"
                visible: root.restartPending
                anchors.right: parent.right
                label: root.shutdownRequired ? I18n.tr("Shut down…") : I18n.tr("Restart…")
                primary: true
                // The ring must show on the accent itself.
                focusColor: Theme.textOnAccent
                enabled: !root.updateService.runActive && !root.updateService.requestPending
                onTriggered: root.sessionConfirmRequested(
                    root.shutdownRequired ? "update-shutdown" : "update-reboot",
                    restartAction, root.updateRelease)
            }

            ActionButton {
                id: reviewAction
                objectName: "overviewUpdateReview"
                visible: !root.restartPending
                anchors.right: parent.right
                label: root.updateService.hasUpdates || root.updateService.ready
                    ? I18n.tr("Review") : I18n.tr("Details")
                primary: root.updateService.hasUpdates || root.updateService.ready
                focusColor: primary ? Theme.textOnAccent : Theme.focusRing
                onTriggered: {
                    Popouts.close();
                    root.updateService.show();
                }
            }
        }
    }

    // ---- system summary --------------------------------------------------
    // Compact: one quiet row opens the summary, kept for the session
    // (DrawerViewState.compactSystem), so stats stay a click away.
    Rectangle {
        id: systemToggle
        objectName: "compactSystemToggle"
        readonly property int ringWidth: Theme.focusWidth(activeFocus)
        visible: root.compact
        width: parent.width
        height: Math.max(Theme.inlineActionHeight + Theme.scaled(10),
            systemRow.implicitHeight + Theme.scaled(14))
        radius: Theme.scaled(12)
        color: Theme.chip
        border.width: ringWidth > 0 ? ringWidth : Theme.cardEdgeWidth
        border.color: ringWidth > 0 ? Theme.focusRing : Theme.cardEdge
        activeFocusOnTab: visible
        Accessible.role: Accessible.Button
        Accessible.name: systemLabel.text
        Accessible.description: I18n.tr("Usage meters, system facts and top processes")
        Accessible.onPressAction: root.toggleCompactSystem()

        Rectangle {
            visible: Theme.glassActive
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.cardSheenTop }
                GradientStop { position: 0.55; color: "transparent" }
            }
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Space) {
                root.toggleCompactSystem();
                event.accepted = true;
            }
        }

        StateLayer {
            anchors.fill: parent
            radius: parent.radius
            hovered: systemMouse.containsMouse
            pressed: systemMouse.pressed
            pressPoint: Qt.point(systemMouse.mouseX, systemMouse.mouseY)
        }

        Row {
            id: systemRow
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(8)

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.scaled(24)
                height: Theme.scaled(24)
                radius: width / 2
                color: Theme.chipHover
                border.width: Theme.glassActive ? 1 : 0
                border.color: Theme.orbRimInactive

                Sym {
                    anchors.centerIn: parent
                    name: "monitoring"
                    size: Theme.iconSmall + 1
                    color: Theme.accentText
                }
            }

            Text {
                id: systemLabel
                anchors.verticalCenter: parent.verticalCenter
                text: DrawerViewState.compactSystem
                    ? I18n.tr("Hide system details") : I18n.tr("System details")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.control
                font.weight: Theme.weightMedium
                color: Theme.textHi
                Accessible.ignored: true
            }
        }

        Sym {
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            name: DrawerViewState.compactSystem ? "expand_less" : "expand_more"
            size: Theme.iconSmall
            color: Theme.textMid
        }

        MouseArea {
            id: systemMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                systemToggle.forceActiveFocus();
                root.toggleCompactSystem();
            }
        }
    }

    function toggleCompactSystem() {
        DrawerViewState.compactSystem = !DrawerViewState.compactSystem;
    }

    DrawerSystemHero {
        visible: !root.compact || DrawerViewState.compactSystem
        width: parent.width
    }

    // ---- top processes -------------------------------------------------
    // Part of the summary's details. Hidden, it reads nothing: its sampler
    // is claimed by visibility.
    DrawerProcesses {
        visible: Settings.drawerOverview.processes === true
            && DrawerViewState.overviewDetails
            && (!root.compact || DrawerViewState.compactSystem)
        width: parent.width
        maxRows: DrawerFormat.processRows(root.bodyHeightBudget, Theme.scaled(640))
    }
}
