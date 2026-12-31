pragma ComponentBehavior: Bound
import QtQuick
import "../../Bar" as Bar
import "../../Bar/Modules" as Modules
import "../../Common"
import "../../Common/BatteryViewHelpers.js" as BatteryView
import "ControlHelpers.js" as ControlHelpers
import ".."

// The Control Center (owner's design, 2026-12-29, docs/shell-states.md): what
// is playing across the top, the two connections, how loud and how bright it
// is, how the windows are arranged, the tiles, how the computer is doing, and
// at the foot the battery, Lock, Settings and power. The island has no other
// place for a few tools, the apps in the tray and personal widgets, so they are
// here too. The rest of a connection, the sound, the battery or the
// session is one page away in the same panel, behind an arrow back.
//
// Only this button opens it. Every other status icon on the menubar opens its
// own small panel with the same page (StatusPopover).
//
// The head and the foot stay put; what is between them scrolls when the screen
// is too short for it.
Surface {
    id: root

    // "main", or the page that is open: "sound", "network", "bluetooth",
    // "power" or "session".
    property string page: "main"
    // The menubar it opened from.
    property Bar.Bar bar: null
    readonly property bool island: Settings.barStyle === "island"
    // What the full bar has on it, and the island has nowhere else.
    readonly property bool wide: island && width >= Theme.px(670)
    readonly property bool powerAbove: wide && Settings.drawerOverview.tiles === true
    readonly property bool trayLine: island && bar !== null && bar.trayInUse
    readonly property bool widgetLines: island && bar !== null
        && ["left", "center", "right"].some(section => bar.pluginsFor(section).populated)
    property bool closedSinceShown: false
    // An update asked for the session page: what it needs.
    property string sessionWanted: ""
    // The busiest apps under the readings; kept for the session.
    readonly property bool busiest: DrawerViewState.busiest

    readonly property int inset: Theme.px(20)
    readonly property bool music: !island && Settings.drawerOverview.media === true && Media.hasTrack

    padding: 0
    spacing: 0
    implicitWidth: island && availableWidth > 0 ? availableWidth
        : availableWidth > 0 ? Math.min(Theme.drawerWidth, availableWidth) : Theme.drawerWidth
    implicitHeight: page === "main" ? main.height : sub.height

    onPageChanged: Popouts.controlPage = page

    // Objects in the scrolling bodies that are read from outside them: held
    // here, or Qt 6.12's garbage collector may drop their properties
    // (tests/quickshell/scroll-held-objects.test.cjs).
    readonly property var held: [body, pageBody, notice, arrival]

    // ---- moving between the pages ---------------------------------------------
    function show(name) {
        if (name === page)
            return;
        const deeper = name !== "main";
        const before = page === "main" ? main : sub;
        if (deeper && page !== "main") {
            page = name;
            return;
        }
        const after = deeper ? sub : main;
        page = name;
        before.depart(deeper ? 1 : -1);
        after.enter(deeper ? 1 : -1);
        if (deeper && FocusModality.keyboard)
            Qt.callLater(() => head.focusBack());
    }

    function openSession(wanted) {
        sessionWanted = wanted;
        show("session");
    }

    // Escape answers a question first, then goes back, then closes
    // (PopoutPanel.handleEscape).
    function handleEscape(): bool {
        if (sessionItem !== null && page === "session" && sessionItem.dismiss())
            return true;
        if (page !== "main") {
            show("main");
            return true;
        }
        return false;
    }

    property SessionPage sessionItem: null

    // ---- following the panel's name -------------------------------------------
    Component.onCompleted: closedSinceShown = !Popouts.open

    function syncTarget(name: string): void {
        if (!Popouts.open) {
            root.closedSinceShown = true;
            return;
        }
        if (Popouts.currentName !== "control" || !root.closedSinceShown)
            return;
        // Every opening starts at the front.
        root.closedSinceShown = false;
        root.page = "main";
        root.sessionWanted = "";
        main.settle();
        sub.settle();
        bodyFlick.contentY = 0;
    }

    Connections {
        target: Popouts

        function onChanged() {
            root.syncTarget(Popouts.currentName);
        }
    }

    // Brightness, the readings and the connections share one claim while it
    // shows.
    Claim {
        active: root.visible
        onClaimed: {
            SysInfo.acquire();
            WifiState.ensure();
            BluetoothState.ensure();
            Battery.ensure();
            PowerProfileState.ensure();
            EthernetState.acquire();
        }
        onReleased: {
            SysInfo.release();
            EthernetState.release();
        }
    }

    // ---- the picture across the top -------------------------------------------
    readonly property real coverFull: Theme.px(176)
    readonly property real coverHeight: !music ? 0 : ControlHelpers.coverHeight(coverFull, Theme.px(96),
        availableHeight, body.implicitHeight + foot.height)

    backdrop: NowCover {
        visible: root.music && (root.page === "main" || main.leaving)
        opacity: root.page === "main" ? 1 : 0
        width: root.width
        height: root.coverHeight

        Behavior on opacity {
            NumberAnimation { duration: Theme.pageLeaveDuration }
        }
    }

    // One of the two sheets: it comes in from the side it is on and leaves to
    // it (PageEnter, PageLeave).
    component Sheet: Item {
        id: sheet

        required property bool current
        property bool leaving: false

        width: parent ? parent.width : 0
        visible: current || leaving

        function enter(way) {
            pageOut.settle();
            leaving = false;
            pageIn.play(way);
        }

        function depart(way) {
            pageIn.stop();
            leaving = true;
            pageOut.play(way);
        }

        function settle() {
            pageOut.settle();
            leaving = false;
        }

        PageEnter { id: pageIn; page: sheet }
        PageLeave { id: pageOut; page: sheet; onLeft: sheet.leaving = false }
    }

    Item {
        width: parent.width
        height: root.implicitHeight

        // ---- the front --------------------------------------------------------
        Sheet {
            id: main
            objectName: "controlMain"
            current: root.page === "main"
            height: root.coverHeight + viewport.height + foot.height

            NowPlaying {
                id: now
                objectName: "nowPlaying"
                visible: root.music
                width: parent.width
                height: root.coverHeight
                inset: root.inset
            }

            Item {
                id: viewport
                y: root.coverHeight
                width: parent.width
                height: root.availableHeight > 0
                    ? Math.max(1, Math.min(body.implicitHeight, root.availableHeight - root.coverHeight - foot.height))
                    : body.implicitHeight

                Flickable {
                    id: bodyFlick
                    anchors.fill: parent
                    contentWidth: width
                    contentHeight: body.implicitHeight
                    interactive: contentHeight > height + 1
                    boundsBehavior: Flickable.StopAtBounds
                    flickableDirection: Flickable.VerticalFlick
                    clip: interactive

                    Column {
                        id: body
                        width: bodyFlick.width

                        // What arrives while the panel covers the corner toasts
                        // use shows here instead (NotifPolicy.drawerRoute).
                        Item {
                            visible: arrival.showing
                            width: parent.width
                            height: arrival.height + Theme.px(16)

                            DrawerArrival {
                                id: arrival
                                x: root.inset
                                y: Theme.px(16)
                                width: parent.width - 2 * x
                                currentTab: "overview"
                            }
                        }

                        Item {
                            visible: notice.shown
                            width: parent.width
                            height: notice.height

                            ControlNotice {
                                id: notice
                                x: root.inset
                                width: parent.width - 2 * x
                                onSessionRequested: root.openSession(notice.shutdownRequired ? "shutdown" : "reboot")
                            }
                        }

                        // ---- connections ----------------------------------
                        Item {
                            visible: Settings.drawerOverview.tiles === true
                            width: parent.width
                            height: links.height + (root.wide ? Theme.px(29) : 0)

                            Loader {
                                anchors.fill: parent
                                active: root.wide && Island.styled
                                sourceComponent: SignalWaves {}
                            }

                            Row {
                                id: links
                                readonly property real tallest: Math.max(wifi.implicitHeight, bluetooth.implicitHeight)
                                width: parent.width

                                ConnectionHalf {
                                    id: wifi
                                    objectName: "linkNetwork"
                                    // Without a Wi-Fi adapter it is the cable's.
                                    readonly property bool wiredOnly: WifiState.device === null && EthernetState.connected
                                    width: Math.round(links.width / (root.wide ? 3 : 2))
                                    height: links.tallest
                                    inset: root.inset
                                    glyph: wiredOnly ? "lan" : WifiState.enabled ? "wifi" : "wifi_off"
                                    title: wiredOnly ? I18n.tr("Wired") : I18n.tr("Wi-Fi")
                                    detail: wiredOnly ? I18n.tr("Connected")
                                        : WifiState.device === null ? I18n.tr("No adapter")
                                        : !WifiState.enabled
                                        ? (EthernetState.connected ? I18n.tr("Off, using the cable") : I18n.tr("Off"))
                                        : WifiState.connected && WifiState.name !== "" ? WifiState.name
                                        : EthernetState.connected ? I18n.tr("Using the cable") : I18n.tr("Not connected")
                                    on: wiredOnly || (WifiState.device !== null && WifiState.enabled)
                                    switchable: !wiredOnly && WifiState.device !== null && WifiState.hardwareEnabled
                                    onToggled: WifiState.setEnabled(!WifiState.enabled)
                                    onOpened: root.show("network")
                                }

                                ConnectionHalf {
                                    id: bluetooth
                                    objectName: "linkBluetooth"
                                    readonly property var connected: (BluetoothState.devices || [])
                                        .filter(item => item && item.connected)
                                    width: root.wide ? wifi.width : links.width - wifi.width
                                    height: links.tallest
                                    inset: Theme.px(16)
                                    glyph: BluetoothState.enabled ? "bluetooth" : "bluetooth_disabled"
                                    title: I18n.tr("Bluetooth")
                                    detail: BluetoothState.adapter === null ? I18n.tr("No adapter")
                                        : !BluetoothState.enabled ? I18n.tr("Off")
                                        : connected.length === 1 && connected[0].name ? String(connected[0].name)
                                        : connected.length > 1 ? I18n.format("%1 connected", [connected.length])
                                        : I18n.tr("On")
                                    on: BluetoothState.adapter !== null && BluetoothState.enabled
                                    switchable: BluetoothState.adapter !== null
                                    onToggled: BluetoothState.toggle()
                                    onOpened: root.show("bluetooth")
                                }

                                ConnectionHalf {
                                    visible: root.wide
                                    objectName: "linkPower"
                                    width: links.width - wifi.width - bluetooth.width
                                    height: links.tallest
                                    ink: Battery.isLaptop && power.level <= Settings.modOpts.batt.warnAt
                                        && !Battery.pluggedIn ? Theme.amber : Theme.ok
                                    actionOnly: true
                                    glyph: Battery.isLaptop ? ControlHelpers.batteryGlyph(power.level, Battery.charging) : "bolt"
                                    title: Battery.isLaptop ? I18n.tr("Battery") : power.lead
                                    detail: Battery.isLaptop ? power.lead : power.rest
                                    suffix: !Battery.isLaptop ? "" : Battery.pluggedIn && !Battery.charging
                                        ? I18n.tr("Plugged in") : power.rest
                                    on: true
                                    onOpened: root.show("power")
                                }
                            }

                            Rectangle {
                                visible: root.wide
                                x: wifi.width + bluetooth.width
                                y: Theme.px(13)
                                width: 1
                                height: links.height - y * 2
                                color: Theme.hairlineSoft
                            }
                            Rectangle {
                                x: wifi.width
                                width: 1
                                y: root.wide ? Theme.px(13) : 0
                                height: links.height - y * 2
                                color: Theme.hairlineSoft
                            }
                            Rectangle {
                                visible: !root.wide
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: 1
                                color: Theme.hairlineSoft
                            }
                        }

                        Column {
                            x: root.inset
                            width: parent.width - 2 * x
                            topPadding: root.wide ? Theme.px(4) : Theme.px(12)

                            Item {
                                id: controls
                                objectName: "controlGroups"
                                width: parent.width
                                readonly property bool split: root.wide && tiles.visible && levels.implicitHeight > 0
                                readonly property real gap: Theme.px(20)
                                height: split ? Math.max(levels.implicitHeight, tiles.implicitHeight)
                                    : levels.implicitHeight + (tiles.visible ? tiles.implicitHeight + Theme.px(13) : 0)

                                Column {
                                    id: levels
                                    width: controls.split ? Math.round(parent.width * 0.48) - controls.gap : parent.width
                                    y: (controls.split ? (controls.height - implicitHeight) / 2 : 0)
                                    // ---- how loud and how bright --------------------
                                    LevelRow {
                                        objectName: "levelVolume"
                                        caption: I18n.tr("Volume")
                                        visible: Settings.drawerOverview.sliders === true && Audio.ready
                                        glyph: Audio.muted || Audio.volume === 0 ? "volume_off"
                                            : Audio.volume < 50 ? "volume_down" : "volume_up"
                                        glyphAction: Audio.muted ? I18n.tr("Unmute output") : I18n.tr("Mute output")
                                        value: Audio.level
                                        off: Audio.muted
                                        offText: I18n.tr("Off")
                                        accessibleName: I18n.tr("Output volume")
                                        moreName: I18n.tr("Outputs, apps and microphone")
                                        onMoved: value => {
                                            if (Audio.muted)
                                                Audio.setMuted(false);
                                            Audio.setVolume(value);
                                        }
                                        onGlyphPressed: Audio.toggleMuted()
                                        onMorePressed: root.show("sound")
                                    }

                                    // Nothing to play on: the reason, and its page.
                                    PanelRow {
                                        objectName: "levelNoSound"
                                        visible: Settings.drawerOverview.sliders === true && !Audio.ready
                                        glyph: "volume_off"
                                        label: I18n.tr("No output device")
                                        endGlyph: "chevron_right"
                                        onPressed: root.show("sound")
                                    }

                                    // Out of the way until a display answers: -1 is "not
                                    // read yet" as well as "nothing to adjust" (SysInfo).
                                    LevelRow {
                                        objectName: "levelBrightness"
                                        caption: I18n.tr("Brightness")
                                        ink: Theme.amber
                                        visible: Settings.drawerOverview.sliders === true && SysInfo.brightness >= 0
                                        glyph: "light_mode"
                                        value: Math.max(0, SysInfo.brightness) / 100
                                        least: 0.01
                                        accessibleName: I18n.tr("Screen brightness")
                                        moreName: I18n.tr("Display settings")
                                        onMoved: value => SysInfo.setBrightness(value * 100)
                                        onMorePressed: root.island ? root.show("display") : Settings.showPanel("displays", Popouts.hostScreenName)
                                    }

                                    Item {
                                        visible: layoutRow.visible
                                        width: 1
                                        height: Theme.px(6)
                                    }

                                    LayoutRow { id: layoutRow }

                                }

                                Rectangle {
                                    visible: controls.split
                                    x: levels.width + controls.gap
                                    width: 1
                                    height: parent.height
                                    color: Theme.hairlineSoft
                                }

                                TileGrid {
                                    id: tiles
                                    visible: Settings.drawerOverview.tiles === true && ids.length > 0
                                    x: controls.split ? levels.width + 2 * controls.gap : 0
                                    y: controls.split ? (parent.height - implicitHeight) / 2 : levels.implicitHeight + Theme.px(13)
                                    width: parent.width - x
                                }
                            }

                            Item {
                                visible: root.island
                                width: 1
                                height: Theme.px(8)
                            }

                            ToolGrid { visible: root.island }

                            // ---- how the computer is doing ------------------
                            PanelRule {
                                visible: root.wide && Settings.drawerOverview.processes === true
                                gap: Theme.px(5)
                            }
                            ControlReadings {
                                objectName: "controlReadings"
                                visible: Settings.drawerOverview.processes === true
                                open: root.busiest
                                onPressed: {
                                    if (root.wide)
                                        root.show("activity");
                                    else
                                        DrawerViewState.busiest = !DrawerViewState.busiest;
                                }
                            }

                            Item {
                                visible: processes.visible
                                width: 1
                                height: Theme.px(8)
                            }

                            DrawerProcesses {
                                id: processes
                                visible: Settings.drawerOverview.processes === true && root.busiest && !root.wide
                            }

                            // ---- the apps in the tray, personal widgets -----
                            PanelRule {
                                visible: root.trayLine || root.widgetLines
                                gap: Theme.px(8)
                            }

                            Flickable {
                                objectName: "controlTray"
                                visible: root.trayLine
                                x: -Theme.px(8)
                                width: parent.width - x
                                height: Theme.barHeight
                                contentHeight: height
                                contentWidth: Math.max(width, trayIcons.implicitWidth)
                                clip: contentWidth > width
                                interactive: contentWidth > width
                                boundsBehavior: Flickable.StopAtBounds

                                Modules.Tray {
                                    id: trayIcons
                                    host: root.bar
                                    folds: false
                                    isle: "center"
                                }
                            }

                            Repeater {
                                model: ["left", "center", "right"]

                                delegate: Item {
                                    id: lane
                                    required property string modelData
                                    readonly property Bar.UserWidgets widgets: root.bar ? root.bar.pluginsFor(modelData) : null
                                    width: parent ? parent.width : 0
                                    height: Theme.barHeight
                                    visible: root.island && widgets !== null && widgets.populated

                                    Binding {
                                        target: lane.widgets
                                        property: "toolsLane"
                                        value: lane
                                        when: lane.widgets !== null && root.bar.islandMode
                                    }
                                }
                            }

                            Item { width: 1; height: Theme.px(root.trayLine || root.widgetLines ? 6 : 14) }
                        }
                    }
                }

                // A fade at whichever edge still has content past it.
                ScrollChrome {
                    anchors.fill: parent
                    target: bodyFlick
                    edgeColor: root.surfaceColor
                }
            }

            // ---- the foot --------------------------------------------------------
            Item {
                id: foot
                y: main.height - height
                width: parent.width
                height: Theme.px(root.wide ? 56 : 66)

                Rectangle {
                    width: parent.width
                    height: 1
                    color: Theme.hairlineSoft
                }

                Rectangle {
                    id: power
                    objectName: "footPower"
                    visible: !root.powerAbove

                    readonly property int level: Math.round(Battery.percent)
                    readonly property var line: ControlHelpers.batteryLine({ charging: Battery.charging,
                        pluggedIn: Battery.pluggedIn, seconds: !Battery.device ? 0
                            : Battery.charging ? Battery.device.timeToFull : Battery.device.timeToEmpty })
                    readonly property string lead: Battery.isLaptop ? level + "%" : I18n.tr("Power mode")
                    readonly property string rest: !Battery.isLaptop
                        ? (!PowerProfileState.ready ? ""
                            : PowerProfileState.profile === PowerProfileState.powerSaverValue ? I18n.tr("Saver")
                            : PowerProfileState.profile === PowerProfileState.performanceValue ? I18n.tr("Performance")
                            : I18n.tr("Balanced"))
                        : line.kind === "left" ? I18n.format("%1 left", [BatteryView.formatDuration(line.seconds)])
                        : line.kind === "full" ? I18n.format("Full in %1", [BatteryView.formatDuration(line.seconds)])
                        : Battery.statusText

                    x: root.inset - Theme.px(8)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(powerRow.implicitWidth + Theme.px(16), session.x - x - Theme.px(8))
                    height: Theme.px(38)
                    radius: Theme.px(12)
                    color: powerMouse.containsMouse ? Theme.hairlineSoft : "transparent"
                    border.width: Theme.focusWidth(activeFocus)
                    border.color: Theme.focusRing
                    clip: true
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: [lead, rest].filter(Boolean).join(", ")
                    Accessible.onPressAction: root.show("power")

                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                            root.show("power");
                            event.accepted = true;
                        }
                    }

                    Row {
                        id: powerRow
                        x: Theme.px(8)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.px(9)

                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            name: Battery.isLaptop
                                ? ControlHelpers.batteryGlyph(power.level, Battery.charging) : "bolt"
                            size: Theme.type(18)
                            color: Theme.textHi
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: power.lead
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.primary
                            font.weight: Theme.weightMedium
                            font.features: Theme.tabularNumberFeatures
                            color: Battery.isLaptop && !Battery.pluggedIn && power.level <= Settings.modOpts.batt.warnAt
                                ? Theme.amber : Theme.textHi
                            Accessible.ignored: true
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: power.rest
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.primary
                            font.features: Theme.tabularNumberFeatures
                            color: Theme.textMid
                            Accessible.ignored: true
                        }
                    }

                    MouseArea {
                        id: powerMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            power.forceActiveFocus();
                            root.show("power");
                        }
                    }
                }

                Item {
                    visible: root.powerAbove && Settings.drawerOverview.media === true && Media.hasTrack
                    x: root.inset
                    width: session.x - x - Theme.px(12)
                    height: parent.height

                    PanelRow {
                        id: track
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(parent.width - pause.width, titleMeasure.advanceWidth + Theme.px(60))
                        TextMetrics {
                            id: titleMeasure
                            text: track.label
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.type(13)
                        }
                        glyph: Media.glyph
                        label: Media.player ? [Media.player.trackTitle, Media.player.trackArtist].filter(Boolean).join(" · ") : ""
                        compact: true
                        onPressed: Popouts.toggle("media", "left", undefined, Popouts.hostScreenName)
                    }
                    RoundButton {
                        id: pause
                        objectName: "controlPlay"
                        anchors.left: track.right
                        anchors.verticalCenter: parent.verticalCenter
                        enabled: !!Media.player && Media.player.canTogglePlaying
                        bare: true
                        glyph: Media.playing ? "pause" : "play_arrow"
                        accessibleName: Media.playing ? I18n.tr("Pause") : I18n.tr("Play")
                        onClicked: if (Media.player) Media.player.togglePlaying()
                    }
                }

                Row {
                    id: session
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.px(14)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.px(6)

                    RoundButton {
                        objectName: "footLock"
                        bare: true
                        glyph: "lock"
                        accessibleName: I18n.tr("Lock")
                        onClicked: Session.lock()
                    }
                    RoundButton {
                        objectName: "footSettings"
                        bare: true
                        glyph: "settings"
                        accessibleName: I18n.tr("Settings")
                        onClicked: Settings.showPanel(undefined, Popouts.hostScreenName)
                    }
                    RoundButton {
                        objectName: "footSession"
                        bare: true
                        glyph: "power_settings_new"
                        accessibleName: I18n.tr("Sleep, restart or shut down")
                        onClicked: root.openSession("")
                    }
                }
            }
        }

        // ---- one page deeper ----------------------------------------------------
        Sheet {
            id: sub
            objectName: "controlPage"
            current: root.page !== "main"
            height: head.height + pageView.height + Theme.px(18 + 12 + 20)

            PageHead {
                id: head
                x: root.inset
                y: Theme.px(18)
                width: parent.width - 2 * x
                back: true
                title: pageBody.titles[pageBody.shown] || ""
                onBackPressed: root.show("main")

                extrasInset: pageSwitch.visible ? (pageSwitch.trackWidth - pageSwitch.width) / 2 : 0

                PageSwitch { id: pageSwitch; page: pageBody.shown }
            }

            Item {
                id: pageView
                y: head.y + head.height + Theme.px(12)
                width: parent.width
                height: root.availableHeight > 0
                    ? Math.max(1, Math.min(pageBody.implicitHeight, root.availableHeight - y - Theme.px(20)))
                    : pageBody.implicitHeight

                Flickable {
                    id: pageFlick
                    anchors.fill: parent
                    contentWidth: width
                    contentHeight: pageBody.implicitHeight
                    interactive: contentHeight > height + 1
                    boundsBehavior: Flickable.StopAtBounds
                    flickableDirection: Flickable.VerticalFlick
                    clip: interactive

                    Loader {
                        id: pageBody
                        // Kept while the page leaves.
                        property string shown: "sound"
                        readonly property var titles: ({
                            sound: I18n.tr("Sound"), network: I18n.tr("Wi-Fi"), bluetooth: I18n.tr("Bluetooth"),
                            power: Battery.isLaptop ? I18n.tr("Battery") : I18n.tr("Power mode"),
                            display: I18n.tr("Display"), activity: I18n.tr("Activity"), session: I18n.tr("Power")
                        })
                        x: root.inset
                        width: pageFlick.width - 2 * x
                        active: sub.visible && root.visible
                        sourceComponent: shown === "activity" ? activityPage : shown === "display" ? displayPage : shown === "network" ? networkPage : shown === "bluetooth" ? bluetoothPage
                            : shown === "power" ? powerPage : shown === "session" ? sessionPage : soundPage

                        Binding on shown {
                            when: root.page !== "main"
                            value: root.page
                            restoreMode: Binding.RestoreNone
                        }
                        onShownChanged: pageFlick.contentY = 0
                    }
                }

                ScrollChrome {
                    anchors.fill: parent
                    target: pageFlick
                    edgeColor: root.surfaceColor
                }
            }
        }
    }

    // The keyboard's focus stays in view.
    function revealFocus(item) {
        const flick = [bodyFlick, pageFlick].find(view => {
            for (let cursor = item; cursor; cursor = cursor.parent) {
                if (cursor === view.contentItem)
                    return true;
            }
            return false;
        });
        if (!flick || !flick.interactive || !FocusModality.keyboard)
            return;
        const top = item.mapToItem(flick.contentItem, 0, 0).y, margin = Theme.px(24);
        let next = flick.contentY;
        if (top + item.height + margin > next + flick.height)
            next = top + item.height + margin - flick.height;
        if (top - margin < next)
            next = top - margin;
        flick.contentY = Math.max(0, Math.min(next, flick.contentHeight - flick.height));
    }

    Connections {
        target: root.Window.window
        enabled: target !== null
        function onActiveFocusItemChanged() {
            const item = root.Window.window ? root.Window.window.activeFocusItem : null;
            if (item)
                Qt.callLater(() => root.revealFocus(item));
        }
    }

    Component { id: displayPage; DrawerDisplay {} }
    Component {
        id: activityPage
        IslandPanes {
            leading: ControlReadings { vertical: true }
            trailing: DrawerProcesses { maxRows: 5 }
        }
    }

    Component { id: soundPage; DrawerSound {} }
    Component { id: networkPage; DrawerNetwork {} }
    Component { id: bluetoothPage; DrawerBluetooth {} }
    Component { id: powerPage; DrawerPower {} }
    Component {
        id: sessionPage
        SessionPage {
            id: sessionView
            wanted: root.sessionWanted !== "" ? root.sessionWanted
                : notice.restartPending ? (notice.shutdownRequired ? "shutdown" : "reboot") : ""
            release: notice.updateRelease
            Component.onCompleted: root.sessionItem = sessionView
            Component.onDestruction: root.sessionItem = null
        }
    }
}
