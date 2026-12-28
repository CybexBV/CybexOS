pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import Quickshell.Services.Pipewire
import "../../Common"
import "../../Common/AudioHelpers.js" as AudioHelpers
import "../../Common/ControlTiles.js" as ControlTiles
import "../../Common/Format.js" as Format
import "../../Common/PanelRegistryData.js" as PanelRegistry
import "ControlHelpers.js" as ControlHelpers
import ".."

// The Control Center (owner's design, 2026-12-28, docs/shell-states.md): one
// surface with everything on it, and nothing a page away. How the computer is
// doing, what plays and how loud and bright it is, the two connections, the
// switches and the newest notifications. The detail of each opens in a tray
// under its own row, one at a time, while the rest stays where it is.
//
// Each status glyph on the menubar and each established panel name (audio,
// wifi, battery, notifications, …) opens this same component with its tray
// out, so IPC names, the bar's held states and hover-crossing keep working
// unchanged. The popout host attaches it flush under the bar and pins it to a
// screen edge (PanelRegistryData `attached` + `edge`), and keys its slots by
// source, so all of those names reuse this one instance.
//
// The header and the footer stay put; what is between them scrolls when the
// screen is too short for it.
Surface {
    id: root

    // The tab of the panel name being presented (PanelRegistryData): one of
    // the trays that are panels too, "notifications", or "overview" for none.
    property string tab: "overview"
    // A tray that is not a panel of its own: the session, a switch's choices,
    // the computer's readings, the tiles to add.
    property string ownTray: ""
    property bool editing: false
    property bool closedSinceShown: false
    // Another panel is showing where the Control Center was.
    property bool away: false
    // An update asked for the session tray: what it needs, and its release.
    property string sessionWanted: ""

    // Objects in the scrolling body that are read from outside it: held here,
    // or Qt 6.12's garbage collector may drop their properties
    // (tests/quickshell/scroll-held-objects.test.cjs).
    readonly property var held: [notice, now, volume, headTray, stageTray, linksTray, switchesTray, footTray]

    readonly property bool allNotes: tab === "notifications"
    readonly property string tray: ownTray !== "" ? ownTray
        : tab === "overview" || tab === "notifications" ? "" : tab
    // Notifications are a section a person can turn off. The bell shows them
    // even then.
    readonly property bool notesShown: Settings.drawerOverview.notifications === true || allNotes
    // They are on screen, so an arrival needs no other place to be seen
    // (Notifs.drawerTab).
    readonly property bool notesInView: root.visible && notesShown && tray === ""

    onNotesInViewChanged: Popouts.notesInView = notesInView
    Component.onDestruction: if (notesInView) Popouts.notesInView = false

    padding: Theme.scaled(11)
    spacing: 0
    cornerRadius: Theme.controlPanelRadius
    implicitWidth: Theme.drawerWidth
    // Where the open tray ends rather than where it is: the host's card goes
    // there on the same spring.
    implicitHeight: padding * 2 + head.height + arrivalRoom + bodyHeight + foot.height

    readonly property real arrivalRoom: arrival.visible ? arrival.height + Theme.controlGap : 0
    readonly property real bodyLimit: availableHeight > 0
        ? Math.max(1, availableHeight - padding * 2 - head.height - arrivalRoom - foot.height)
        : Infinity
    readonly property real bodyFull: body.implicitHeight + body.settling
    readonly property real bodyHeight: Math.min(bodyFull, bodyLimit)

    // One row of the Control Center, with the gap above it.
    component Section: Item {
        id: section
        default property alias content: holder.data
        property real gap: Theme.controlGap
        width: parent ? parent.width : 0
        height: visible ? holder.childrenRect.height + gap : 0
        Item {
            id: holder
            y: section.gap
            width: parent.width
            height: childrenRect.height
        }
    }

    // ---- which tray is out -------------------------------------------------
    // The four trays that are panels change the panel's name, which keeps the
    // bar's held states and IPC true; the rest belong to this surface.
    function toggleTray(name) {
        const panel = ControlHelpers.panelFor(name);
        const opening = tray !== name;
        if (name !== "session")
            sessionWanted = "";
        if (name !== "add")
            editing = false;
        if (panel !== "") {
            Popouts.openPanel(opening ? panel : "control", Popouts.island);
            return;
        }
        const next = opening ? name : "";
        if (tab !== "overview" && Popouts.open)
            Popouts.openPanel("control", Popouts.island);
        ownTray = next;
        if (next !== "")
            Qt.callLater(revealTray);
    }

    function closeTray() {
        editing = false;
        sessionWanted = "";
        if (ownTray !== "")
            ownTray = "";
        else if (tab !== "overview")
            Popouts.openPanel("control", Popouts.island);
    }

    function setEditing(on) {
        if (tray !== "" && tray !== "add")
            closeTray();
        editing = on;
        ownTray = on ? "add" : "";
        if (on)
            Qt.callLater(revealTray);
    }

    // Escape answers a question or leaves the editing first, then closes the
    // tray, then the Control Center (PopoutPanel.handleEscape).
    function handleEscape(): bool {
        if (tray === "session" && headTray.answer())
            return true;
        if (editing || tray !== "") {
            closeTray();
            return true;
        }
        return false;
    }

    // ---- following the panel's name -----------------------------------------
    Component.onCompleted: {
        tab = PanelRegistry.drawerTab(Popouts.currentName) || "overview";
        // Built ahead of its first opening, which moves nothing.
        closedSinceShown = !Popouts.open;
    }

    function syncTarget(name: string): void {
        if (!Popouts.open) {
            root.closedSinceShown = true;
            return;
        }
        if (name !== "" && name !== Popouts.currentName)
            return;
        const next = PanelRegistry.drawerTab(Popouts.currentName);
        const fresh = root.closedSinceShown || root.away;
        root.away = next === "";
        // Another surface takes over: this is the outgoing half of a
        // cross-fade and keeps showing what it showed.
        if (next === "")
            return;
        root.closedSinceShown = false;
        // Opening, it is simply as it should be; open, its trays move.
        body.animated = !fresh;
        if (fresh) {
            root.ownTray = "";
            root.editing = false;
            root.sessionWanted = "";
            bodyFlick.contentY = 0;
        } else if (next !== root.tab && next !== "overview") {
            root.ownTray = "";
            root.editing = false;
        }
        const moved = next !== root.tab;
        root.tab = next;
        if (fresh || moved)
            Qt.callLater(next === "notifications" ? revealNotes : revealTray);
        body.animated = true;
    }

    Connections {
        target: Popouts

        function onChanged() {
            root.syncTarget(Popouts.currentName);
        }
    }

    // ---- keeping what matters in view -----------------------------------------
    function scrollTo(top, bottom) {
        const room = Math.max(0, bodyFull - bodyHeight);
        const margin = Theme.controlGap;
        let next = bodyFlick.contentY;
        if (bottom + margin > next + bodyHeight)
            next = bottom + margin - bodyHeight;
        if (top - margin < next)
            next = top - margin;
        bodyFlick.contentY = Math.max(0, Math.min(next, room));
    }

    onTrayChanged: if (tray !== "") following.restart(); else following.stop()

    // The tray with the row it belongs to.
    function revealTray() {
        const open = [headTray, stageTray, linksTray, switchesTray, footTray].find(item => item.open);
        if (!open || bodyFull <= bodyHeight)
            return;
        const owner = open === stageTray ? stage : open === linksTray ? links : open === switchesTray ? switches : null;
        const top = open.mapToItem(body, 0, 0).y;
        scrollTo(owner ? owner.mapToItem(body, 0, 0).y : top, top + open.full);
    }

    // A tray that fills in after it opened (the processes, the networks) is
    // still followed for a moment.
    Timer {
        id: following
        interval: 1500
    }
    onBodyFullChanged: if (following.running) Qt.callLater(revealTray)

    function revealNotes() {
        if (allNotes && bodyFull > bodyHeight)
            bodyFlick.contentY = Math.max(0, Math.min(notes.y, bodyFull - bodyHeight));
    }

    function bodyContains(item) {
        for (let cursor = item; cursor; cursor = cursor.parent) {
            if (cursor === bodyFlick.contentItem)
                return true;
        }
        return false;
    }

    // The keyboard's focus stays clear of the body's edge fades.
    function revealFocus(item) {
        if (!item || !bodyFlick.interactive || !FocusModality.keyboard || !bodyContains(item))
            return;
        Qt.callLater(() => {
            if (!item || !item.visible || !root.bodyContains(item))
                return;
            const top = item.mapToItem(body, 0, 0).y;
            root.scrollTo(top - bodyChrome.fadeSize, top + item.height + bodyChrome.fadeSize);
        });
    }

    Connections {
        target: root.Window.window
        enabled: target !== null
        function onActiveFocusItemChanged() {
            const item = root.Window.window ? root.Window.window.activeFocusItem : null;
            if (item)
                root.revealFocus(item);
        }
    }

    // Brightness, the readings and the profile share one claim while it shows.
    Claim {
        active: root.visible
        onClaimed: {
            SysInfo.acquire();
            WifiState.ensure();
            BluetoothState.ensure();
            EthernetState.acquire();
        }
        onReleased: {
            SysInfo.release();
            EthernetState.release();
        }
    }

    // ---- the light the music throws ---------------------------------------------
    readonly property bool singing: now.visible && now.music && Media.playing
    readonly property color coverColour: now.colour

    backdrop: Shape {
        id: glow
        x: -Theme.scaled(80)
        y: Theme.scaled(4)
        width: Theme.scaled(400)
        height: Theme.scaled(330)
        visible: opacity > 0 && Theme.opticalEffects
        opacity: root.singing ? (Theme.dark ? 0.24 : 0.2) : 0
        preferredRendererType: Shape.CurveRenderer

        Behavior on opacity {
            enabled: !Theme.reducedMotion
            NumberAnimation { duration: Theme.slow }
        }

        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: glow.width / 2
                centerY: glow.height / 2
                focalX: centerX
                focalY: centerY
                centerRadius: glow.width / 2
                GradientStop { position: 0; color: root.coverColour }
                GradientStop { position: 1; color: Qt.rgba(root.coverColour.r, root.coverColour.g, root.coverColour.b, 0) }
            }
            PathRectangle { width: glow.width; height: glow.height }
        }
    }

    // ---- header ---------------------------------------------------------------------
    Item {
        width: parent.width
        height: head.height

        ControlHead {
            id: head
            openTray: root.tray
            onTrayRequested: name => root.toggleTray(name)
        }
    }

    // A notification that arrives while a tray covers the list shows here
    // instead of as a toast over the Control Center.
    Item {
        width: parent.width
        height: root.arrivalRoom
        visible: arrival.visible

        DrawerArrival {
            id: arrival
            y: Theme.controlGap
            width: parent.width
            currentTab: root.notesInView ? "notifications" : root.tab
            onOpenNotifications: root.ownTray = ""
        }
    }

    // ---- everything between -----------------------------------------------------------
    Item {
        id: viewport
        width: parent.width
        height: root.bodyHeight

        Flickable {
            id: bodyFlick
            anchors.fill: parent
            contentWidth: width
            contentHeight: body.implicitHeight
            interactive: contentHeight > height + 1
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            flickDeceleration: 3000
            clip: true

            Column {
                id: body

                property bool animated: true
                // What the trays still have to open or close.
                readonly property real settling: headTray.settling + stageTray.settling
                    + linksTray.settling + switchesTray.settling + footTray.settling

                // Clear of the scroll thumb while there is one.
                width: bodyFlick.width - (root.bodyFull > root.bodyLimit + 1 ? Theme.scaled(6) : 0)

                ControlTray {
                    id: headTray
                    animated: body.animated
                    current: root.tray
                    trays: [
                        { name: "power", content: powerTray },
                        { name: "session", content: sessionTray }
                    ]
                    // Whether the session tray had a question to take back.
                    function answer() {
                        return root.sessionItem !== null && root.sessionItem.dismiss();
                    }
                }

                Section {
                    visible: notice.shown
                    ControlNotice {
                        id: notice
                        onSessionRequested: {
                            root.sessionWanted = notice.shutdownRequired ? "shutdown" : "reboot";
                            if (root.tray !== "session")
                                root.toggleTray("session");
                            root.sessionWanted = notice.shutdownRequired ? "shutdown" : "reboot";
                        }
                    }
                }

                // What plays, and how bright and how loud it is.
                Section {
                    id: stage
                    visible: now.shown || brightness.shown || volume.shown

                    Row {
                        id: stageRow

                        readonly property int faders: (brightness.shown ? 1 : 0) + (volume.shown ? 1 : 0)
                        readonly property real faderWidth: now.shown
                            ? Math.min(Theme.scaled(94), width * 0.24)
                            : (width - spacing * Math.max(0, faders - 1)) / Math.max(1, faders)

                        width: parent.width
                        height: Theme.scaled(now.shown ? 185 : 130)
                        spacing: Theme.controlGap

                        NowTile {
                            id: now
                            readonly property bool shown: Settings.drawerOverview.media === true
                            visible: shown
                            width: stageRow.width - stageRow.faders * (stageRow.faderWidth + stageRow.spacing)
                            height: stageRow.height
                        }

                        // Out of the way until a display answers: -1 is "not
                        // read yet" as well as "nothing to adjust" (SysInfo).
                        ControlFader {
                            id: brightness
                            objectName: "faderBrightness"
                            readonly property bool shown: Settings.drawerOverview.sliders === true
                                && SysInfo.brightness >= 0
                            readonly property bool warm: SysInfo.nightLightEffective
                            visible: shown
                            width: stageRow.faderWidth
                            height: stageRow.height
                            value: Math.max(0, SysInfo.brightness) / 100
                            least: 0.01
                            // As warm as Night light makes the screen itself.
                            fill: warm ? "#ffbb6b" : "#fff0cb"
                            fillFoot: warm ? "#e99a45" : "#efd6a0"
                            glyph: "light_mode"
                            accessibleName: I18n.tr("Screen brightness")
                            onMoved: value => SysInfo.setBrightness(value * 100)
                        }

                        ControlFader {
                            id: volume
                            objectName: "faderVolume"
                            readonly property bool shown: Settings.drawerOverview.sliders === true
                            visible: shown
                            width: stageRow.faderWidth
                            height: stageRow.height
                            value: Audio.level
                            ready: Audio.ready
                            off: Audio.muted
                            offText: I18n.tr("Muted")
                            fill: now.shown ? now.colour : Theme.accent
                            peak: soundLevel.shown
                            glyph: Audio.muted || Audio.volume === 0 ? "volume_off"
                                : root.outputGlyph === "speaker" ? (Audio.volume < 50 ? "volume_down" : "volume_up")
                                : root.outputGlyph
                            glyphAction: Audio.muted ? I18n.tr("Unmute output") : I18n.tr("Mute output")
                            trayName: I18n.tr("Outputs, apps and microphone")
                            trayOpen: root.tray === "sound"
                            accessibleName: I18n.tr("Output volume")
                            onMoved: value => {
                                if (Audio.muted)
                                    Audio.setMuted(false);
                                Audio.setVolume(value);
                            }
                            onGlyphPressed: Audio.toggleMuted()
                            onTrayRequested: root.toggleTray("sound")
                        }
                    }
                }

                ControlTray {
                    id: stageTray
                    animated: body.animated
                    current: root.tray
                    trays: [{ name: "sound", content: soundTray }]
                }

                Section {
                    id: links
                    visible: Settings.drawerOverview.tiles === true

                    Row {
                        id: linksRow
                        readonly property real half: (width - spacing) / 2
                        width: parent.width
                        spacing: Theme.controlGap

                        ConnectionTile {
                            id: wifi
                            objectName: "linkNetwork"
                            // Without a Wi-Fi adapter it is the cable's tile.
                            readonly property bool wiredOnly: WifiState.device === null && EthernetState.connected
                            width: linksRow.half
                            height: Math.max(implicitHeight, bluetooth.implicitHeight, Theme.scaled(55))
                            tint: ControlTiles.CONNECTIONS.wifi
                            glyph: wiredOnly ? "lan" : WifiState.enabled ? "wifi" : "wifi_off"
                            title: wiredOnly ? I18n.tr("Wired") : I18n.tr("Wi-Fi")
                            subtitle: wiredOnly ? I18n.tr("Connected")
                                : !WifiState.enabled ? (EthernetState.connected ? I18n.tr("Off, using the cable") : I18n.tr("Off"))
                                : WifiState.connected && WifiState.name !== "" ? WifiState.name
                                : EthernetState.connected ? I18n.tr("Using the cable") : I18n.tr("Not connected")
                            on: wiredOnly || WifiState.enabled
                            switchable: !wiredOnly && WifiState.hardwareEnabled
                            open: root.tray === "network"
                            onToggled: WifiState.setEnabled(!WifiState.enabled)
                            onOpened: root.toggleTray("network")
                        }

                        ConnectionTile {
                            id: bluetooth
                            objectName: "linkBluetooth"
                            readonly property var connected: (BluetoothState.devices || []).filter(item => item && item.connected)
                            width: linksRow.half
                            height: wifi.height
                            tint: ControlTiles.CONNECTIONS.bluetooth
                            glyph: BluetoothState.enabled ? "bluetooth" : "bluetooth_disabled"
                            title: I18n.tr("Bluetooth")
                            subtitle: BluetoothState.adapter === null ? I18n.tr("Unavailable")
                                : !BluetoothState.enabled ? I18n.tr("Off")
                                : connected.length === 1 && connected[0].name
                                ? [String(connected[0].name), connected[0].batteryAvailable
                                    ? Math.round(connected[0].battery * 100) + "%" : ""].filter(Boolean).join(" · ")
                                : connected.length > 1 ? I18n.format("%1 connected", [connected.length])
                                : I18n.tr("On")
                            on: BluetoothState.enabled
                            switchable: BluetoothState.adapter !== null
                            open: root.tray === "bluetooth"
                            onToggled: BluetoothState.toggle()
                            onOpened: root.toggleTray("bluetooth")
                        }
                    }
                }

                ControlTray {
                    id: linksTray
                    animated: body.animated
                    current: root.tray
                    trays: [
                        { name: "network", content: networkTray },
                        { name: "bluetooth", content: bluetoothTray }
                    ]
                }

                Section {
                    id: switches
                    visible: Settings.drawerOverview.tiles === true && tiles.implicitHeight > 0

                    ControlSwitches {
                        id: tiles
                        editing: root.editing
                        openTray: root.tray
                        onTrayRequested: name => root.toggleTray(name)
                    }
                }

                ControlTray {
                    id: switchesTray
                    animated: body.animated
                    current: root.tray
                    trays: [
                        { name: "focus", content: focusTray },
                        { name: "night", content: nightTray },
                        { name: "awake", content: awakeTray },
                        { name: "add", content: addTray }
                    ]
                }

                Section {
                    id: notes
                    visible: root.notesShown
                    gap: Theme.scaled(4)

                    ControlNotes {
                        full: root.allNotes
                        folded: root.tray !== ""
                        onFullRequested: full => Popouts.openPanel(full ? "notifications" : "control", Popouts.island)
                    }
                }

                ControlTray {
                    id: footTray
                    animated: body.animated
                    current: root.tray
                    trays: [{ name: "system", content: computerTray }]
                }
            }
        }

        // A fade at whichever edge still has content past it.
        ScrollChrome {
            id: bodyChrome
            anchors.fill: parent
            target: bodyFlick
            edgeColor: root.surfaceColor
        }
    }

    // ---- footer ------------------------------------------------------------------------
    Item {
        id: foot
        width: parent.width
        height: Math.max(Theme.scaled(31), readings.implicitHeight + Theme.scaled(10)) + Theme.scaled(6)

        Rectangle {
            id: system
            objectName: "controlSystem"
            visible: Settings.drawerOverview.system === true
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            width: Math.min(readings.implicitWidth + Theme.scaled(16), parent.width - edit.width - Theme.controlGap)
            height: parent.height - Theme.scaled(6)
            radius: Theme.controlRowRadius
            color: systemMouse.containsMouse || root.tray === "system" ? Theme.chip : "transparent"
            border.width: Theme.focusWidth(activeFocus)
            border.color: Theme.focusRing
            activeFocusOnTab: visible
            clip: true
            Accessible.role: Accessible.ButtonMenu
            Accessible.name: I18n.tr("This computer")
            Accessible.description: readings.shown.map(row => row.label + " " + row.value).join(", ")
            Accessible.onPressAction: root.toggleTray("system")

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    root.toggleTray("system");
                    event.accepted = true;
                }
            }

            Row {
                id: readings

                // Keyed by position and read live, so a new sample updates a
                // reading in place.
                readonly property var shown: [
                    // Its colour is the temperature's, which the tray gives.
                    { label: I18n.tr("CPU"), known: SysInfo.cpuUsageKnown, percent: SysInfo.cpuUsage,
                        severity: SysInfo.cpuTempKnown ? ControlHelpers.severity(SysInfo.cpuTemp, 90, 97) : 0 },
                    { label: I18n.tr("Memory"), known: SysInfo.memKnown, percent: SysInfo.memUsage,
                        severity: ControlHelpers.severity(SysInfo.memUsage, 85, 95) },
                    { label: I18n.tr("Disk"), known: SysInfo.rootFsKnown, percent: SysInfo.rootFsUsage,
                        severity: ControlHelpers.severity(SysInfo.rootFsUsage, 80, 90) }
                ].map(row => Object.assign(row, { value: row.known ? Math.round(row.percent) + "%" : "–" }))
                // The little bars go first when it gets tight.
                readonly property bool bars: foot.width >= Theme.scaled(360)

                x: Theme.scaled(6)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.scaled(13)

                Repeater {
                    model: 3

                    delegate: Row {
                        id: reading
                        required property int index
                        readonly property var row: readings.shown[index]
                        spacing: Theme.scaled(6)

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: reading.row.label + " " + reading.row.value
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightMedium
                            font.features: Theme.tabularNumberFeatures
                            color: reading.row.severity === 2 ? Theme.redText
                                : reading.row.severity === 1 ? Theme.amber : Theme.textMid
                            Accessible.ignored: true
                        }

                        Rectangle {
                            visible: readings.bars
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.scaled(23)
                            height: Theme.scaled(3.4)
                            radius: height / 2
                            color: Theme.chipHover

                            Rectangle {
                                width: reading.row.known ? Math.max(1, parent.width * Math.min(100, reading.row.percent) / 100) : 0
                                height: parent.height
                                radius: parent.radius
                                color: reading.row.severity === 2 ? Theme.red
                                    : reading.row.severity === 1 ? Theme.amber : Theme.textMid
                            }
                        }
                    }
                }
            }

            MouseArea {
                id: systemMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    system.forceActiveFocus();
                    root.toggleTray("system");
                }
            }
        }

        Rectangle {
            id: edit
            objectName: "controlEdit"
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            width: editRow.implicitWidth + Theme.scaled(root.editing ? 22 : 16)
            height: parent.height - Theme.scaled(6)
            radius: Theme.controlRowRadius
            color: root.editing ? Theme.accent : editMouse.containsMouse ? Theme.chip : "transparent"
            border.width: Theme.focusWidth(activeFocus)
            border.color: root.editing ? Theme.textOnAccent : Theme.focusRing
            activeFocusOnTab: true
            visible: Settings.drawerOverview.tiles === true
            Accessible.role: Accessible.Button
            Accessible.name: root.editing ? I18n.tr("Done") : I18n.tr("Edit the tiles")
            Accessible.onPressAction: root.setEditing(!root.editing)

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    root.setEditing(!root.editing);
                    event.accepted = true;
                }
            }

            Row {
                id: editRow
                anchors.centerIn: parent
                spacing: Theme.scaled(6)

                Sym {
                    visible: !root.editing
                    anchors.verticalCenter: parent.verticalCenter
                    name: "pencil"
                    size: Theme.scaled(14, Theme.typeScale)
                    color: Theme.textMid
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.editing ? I18n.tr("Done") : I18n.tr("Edit")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: root.editing ? Theme.weightSemibold : Theme.weightMedium
                    color: root.editing ? Theme.textOnAccent : Theme.textMid
                    Accessible.ignored: true
                }
            }

            MouseArea {
                id: editMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    edit.forceActiveFocus();
                    root.setEditing(!root.editing);
                }
            }
        }
    }

    // ---- the sound that is really playing --------------------------------------------------
    readonly property string outputGlyph: AudioHelpers.sinkGlyph(Audio.outputSink)

    // The monitor holds a capture stream open on the output while it is
    // enabled, so only while something plays and somebody looks. Its peak
    // moves at the PipeWire buffer rate; twenty times a second is plenty.
    PwNodePeakMonitor {
        id: outputPeak
        node: Audio.outputSink
        enabled: root.visible && volume.shown && Media.playing && Audio.ready && !Audio.muted
            && !Theme.reducedMotion
    }

    Timer {
        id: soundLevel
        property real shown: 0
        interval: 50
        repeat: true
        running: outputPeak.enabled
        onTriggered: {
            const heard = Format.clamp01(outputPeak.peak);
            shown += (heard - shown) * (heard > shown ? 0.6 : 0.22);
        }
        onRunningChanged: if (!running) shown = 0
    }

    // ---- the trays --------------------------------------------------------------------------
    property SessionTray sessionItem: null

    Component { id: powerTray; DrawerPower {} }
    Component { id: soundTray; DrawerSound {} }
    Component { id: networkTray; DrawerNetwork {} }
    Component { id: bluetoothTray; DrawerBluetooth {} }
    Component { id: computerTray; ComputerTray {} }
    Component { id: addTray; AddTilesTray {} }
    Component { id: focusTray; SwitchTray { kind: "focus" } }
    Component { id: nightTray; SwitchTray { kind: "night" } }
    Component { id: awakeTray; SwitchTray { kind: "awake" } }
    Component {
        id: sessionTray
        SessionTray {
            id: session
            wanted: root.sessionWanted
            release: notice.updateRelease
            Component.onCompleted: root.sessionItem = session
            Component.onDestruction: root.sessionItem = null
        }
    }
}
