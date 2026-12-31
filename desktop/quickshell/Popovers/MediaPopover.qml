pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell.Services.Mpris
import "../Common"

// The media panel: which app is playing and a way to it, the cover and the
// track, a seek bar, playback controls and this player's own volume.
//
// It shows Media.player, the same player as the bar chip. Picking one of the
// other players pins it for both until another player starts playing.
//
// Floating panels wash the top with the cover. In the island the outer
// shape carries that colour all the way through the header and controls.
Surface {
    id: root

    padding: 0
    spacing: 0
    focus: visible

    readonly property var player: Media.player
    readonly property var others: Media.others
    readonly property bool playing: Media.playing
    readonly property bool hasArt: player !== null && player.trackArtUrl !== ""
    property string announcement: ""

    readonly property bool inIsland: Island.active
    readonly property bool stacked: inIsland && width < Theme.px(610)
    readonly property bool separateVolume: !inIsland || width < Theme.px(420)
    readonly property int heroSize: !inIsland ? 104 : stacked ? Math.round(width * 0.25) : Theme.px(184)
    readonly property bool multiple: others.length > 0
    property bool sourcesOpen: false
    onMultipleChanged: sourcesOpen = false

    function handleEscape(): bool {
        if (!sourcesOpen)
            return false;
        sourcesOpen = false;
        sourceButton.forceActiveFocus();
        return true;
    }

    readonly property color highlight: inIsland ? Island.playerInk : Theme.textHi
    readonly property color playFill: inIsland ? Qt.tint(Theme.textHi, Qt.alpha(highlight, 0.45)) : Theme.textHi
    readonly property int gutter: !inIsland ? Theme.panelPadding : stacked ? Theme.px(16) : Theme.px(10)
    implicitWidth: Math.min(availableWidth > 0 ? availableWidth : Infinity,
        inIsland ? Theme.px(730) : Theme.popWidth)
    readonly property int headerHeight: 44
    readonly property int washHeight: headerHeight + heroSize + 46
    // How much of the artwork survives the scrim at the top of the panel. A
    // paused panel keeps its colour, a step quieter: losing the field
    // entirely would restyle the whole panel on every pause.
    property real washStrength: playing ? 0.62 : 0.42
    Behavior on washStrength {
        NumberAnimation { duration: Theme.surfaceDuration }
    }
    readonly property real washFadeStart: root.height > 0
        ? Math.max(0, (root.washHeight - 90) / root.height) : 0
    readonly property real washFadeEnd: root.height > 0
        ? Math.min(1, root.washHeight / root.height) : 1

    // ---- keyboard ---------------------------------------------------------
    // Arrows act on playback wherever focus is; Tab walks the controls and
    // Space or Enter presses the focused one.
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Escape) {
            if (!handleEscape())
                Popouts.close();
        } else if (!root.player) {
            return;
        } else if (event.key === Qt.Key_Space) {
            root.player.togglePlaying();
        } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            const forward = event.key === Qt.Key_Right;
            if (event.modifiers & Qt.ShiftModifier) {
                if (forward && root.player.canGoNext)
                    root.player.next();
                else if (!forward && root.player.canGoPrevious)
                    root.player.previous();
            } else {
                Media.seekBy(forward ? 10 : -10);
            }
        } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
            Media.stepVolume(event.key === Qt.Key_Up ? 0.05 : -0.05);
        } else {
            return;
        }
        event.accepted = true;
    }

    function showPlayer() {
        if (Media.show(player))
            Popouts.close();
    }

    function announceMedia() {
        if (!player) {
            announcement = I18n.tr("Nothing playing");
            return;
        }
        const title = player.trackTitle || I18n.tr("Unknown track");
        const source = player.identity || I18n.tr("Media");
        announcement = playing ? I18n.format("%1: %2, playing", [source, title])
            : I18n.format("%1: %2, paused", [source, title]);
    }

    function focusInitial() {
        if (!visible)
            return;
        Qt.callLater(() => {
            if (playButton.visible && playButton.available)
                playButton.forceActiveFocus();
            else
                root.forceActiveFocus();
        });
    }

    onVisibleChanged: {
        if (!visible)
            sourcesOpen = false;
        focusInitial();
    }
    onPlayerChanged: {
        sourcesOpen = false;
        announceMedia();
        focusInitial();
    }
    onPlayingChanged: announceMedia()

    readonly property string trackKey: player
        ? player.trackTitle + "\n" + player.trackArtist + "\n" + player.dbusName : ""
    onTrackKeyChanged: {
        announceMedia();
        if (visible && !Theme.reducedMotion && trackKey !== "")
            heroSlide.restart();
    }

    // ---- pieces -------------------------------------------------------------
    // Three bars that rise and fall while the player plays; reduced motion
    // keeps them still. Paused, they are not there: three flat bars read as
    // an ellipsis.
    component LevelBars: Row {
        id: bars

        property bool active: false
        property color tone: Theme.accentText

        visible: active
        spacing: 2
        height: 10
        Accessible.ignored: true

        Repeater {
            model: 3

            Rectangle {
                id: bar

                required property int index

                y: bars.height - height
                width: 2
                height: 3
                radius: 1
                color: bars.active ? bars.tone : Theme.textFaint

                SequentialAnimation on height {
                    running: bars.active && bars.visible && !Theme.reducedMotion
                    loops: Animation.Infinite
                    onRunningChanged: {
                        if (!running)
                            bar.height = 3;
                    }

                    PauseAnimation { duration: bar.index * Theme.brief }
                    NumberAnimation { to: 10; duration: Theme.slow; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 3; duration: Theme.slow; easing.type: Easing.InOutSine }
                }
            }
        }
    }

    // Play is the only filled button. Active modifiers have a dot below them.
    component TransportButton: Rectangle {
        id: button

        property string glyph
        // The Island also uses the filled triangle for the two skip controls.
        property bool playGlyph: false
        property bool playGlyphPlaying: false
        readonly property bool skip: root.inIsland && (glyph === "skip_previous" || glyph === "skip_next")
        property int diameter: root.inIsland ? Theme.px(40) : 42
        property int glyphSize: root.inIsland ? Theme.type(24) : Theme.iconLarge
        property bool filled: false
        property bool active: false
        property bool toggle: false
        property bool available: true
        property bool shown: true
        property string accessibleName: ""
        property string accessibleDescription: ""
        signal triggered

        readonly property bool hovered: buttonMouse.containsMouse

        width: diameter
        height: diameter
        radius: diameter / 2
        visible: shown
        opacity: available ? 1 : 0.35
        scale: buttonMouse.pressed ? 0.9 : 1
        activeFocusOnTab: shown && available
        Accessible.role: toggle ? Accessible.CheckBox : Accessible.Button
        Accessible.name: button.accessibleName
        Accessible.description: button.accessibleDescription
        Accessible.checked: toggle && active
        Accessible.onPressAction: {
            if (button.available)
                button.triggered();
        }
        color: {
            if (button.filled)
                return button.hovered ? Qt.lighter(root.playFill, 1.08) : root.playFill;
            return button.hovered || button.activeFocus ? Theme.chipHover : "transparent";
        }
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing

        Keys.onPressed: event => {
            if (button.available && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Space)) {
                button.triggered();
                event.accepted = true;
            }
        }

        Behavior on color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }

        Behavior on scale {
            NumberAnimation {
                duration: Theme.pressDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.springCurve
            }
        }

        Rectangle {
            visible: button.filled && Theme.opticalEffects && !root.inIsland
            anchors.fill: parent
            anchors.margins: -4
            z: -1
            radius: width / 2
            color: Theme.accentGlow
            opacity: 0.24
        }

        Rectangle {
            visible: button.filled && Theme.opticalEffects && !root.inIsland
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.30) }
                GradientStop { position: 0.6; color: "transparent" }
            }
        }

        readonly property color inkColor: button.filled ? Qt.rgba(root.surfaceColor.r, root.surfaceColor.g, root.surfaceColor.b, 1)
            : button.active ? root.highlight
            : button.hovered ? Theme.textHi : Theme.icon

        Sym {
            anchors.centerIn: parent
            visible: !button.playGlyph && !button.skip
            name: button.glyph
            size: button.glyphSize
            color: button.inkColor
        }

        PlayGlyph {
            anchors.centerIn: parent
            visible: button.playGlyph || button.skip
            rotation: button.glyph === "skip_previous" ? 180 : 0
            anchors.horizontalCenterOffset: !button.skip ? 0 : rotation ? 2 : -2
            Rectangle {
                visible: button.skip
                anchors.left: parent.right
                anchors.verticalCenter: parent.verticalCenter
                height: parent.height * 0.8
                width: Theme.px(3)
                radius: width / 2
                color: button.inkColor
            }
            playing: button.playGlyphPlaying
            size: Math.round(button.glyphSize * 0.75)
            color: button.inkColor
        }

        Rectangle {
            visible: button.toggle && button.active
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 2
            width: 4
            height: 4
            radius: 2
            color: root.highlight
        }

        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: button.available && button.shown
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                button.forceActiveFocus();
                button.triggered();
            }
        }
    }

    // A square icon button for the header and the volume row.
    component IconButton: Rectangle {
        id: iconButton

        property string glyph
        property color tone: Theme.icon
        property int glyphSize: Theme.iconMedium
        property string accessibleName: ""
        signal triggered

        readonly property bool hovered: iconMouse.containsMouse

        width: 30
        height: 30
        radius: Theme.chipRadius
        color: hovered || activeFocus ? Theme.chipHover : "transparent"
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: accessibleName
        Accessible.onPressAction: iconButton.triggered()

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Space) {
                iconButton.triggered();
                event.accepted = true;
            }
        }

        Behavior on color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }

        Sym {
            anchors.centerIn: parent
            visible: iconButton.glyph !== ""
            name: iconButton.glyph
            size: iconButton.glyphSize
            color: iconButton.hovered ? Theme.textHi : iconButton.tone
        }

        MouseArea {
            id: iconMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: iconButton.triggered()
        }
    }

    // ---- the wash ------------------------------------------------------------
    // One layer, clipped and faded by the panel's own backdrop mask: the
    // cover, tiny and stretched (the stretch is the blur), knocked back by a
    // scrim that strengthens towards the copy.
    backdropMaskGradient: Gradient {
        GradientStop { position: 0; color: "#ffffff" }
        GradientStop { position: root.washFadeStart; color: "#ffffff" }
        GradientStop { position: root.washFadeEnd; color: "#00ffffff" }
        GradientStop { position: 1; color: "#00ffffff" }
    }

    backdrop: Item {
        id: washBackdrop

        readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
            && GraphicsInfo.api !== GraphicsInfo.Unknown && !Theme.softwareRenderer
        readonly property bool livingAura: Theme.opticalEffects && gpuReady && root.hasArt

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: root.washHeight
        visible: !root.inIsland && root.hasArt

        Image {
            id: coverWash
            anchors.fill: parent
            source: !root.inIsland && root.player ? root.player.trackArtUrl : ""
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(24, 24)
            asynchronous: true
            smooth: true
            layer.enabled: !washBackdrop.livingAura
            layer.effect: MultiEffect {
                brightness: Theme.dark ? -0.45 : 0.25
                saturation: 0.6
            }
        }

        // Optional slow-breathing GPU mesh gradient sampled from the 24x24 cover
        // texture. Animates only while visible and playing; 0 fps when paused.
        Loader {
            anchors.fill: parent
            z: 1
            active: !root.inIsland && washBackdrop.livingAura
            sourceComponent: Item {
                anchors.fill: parent

                ShaderEffectSource {
                    id: coverSource
                    visible: false
                    sourceItem: coverWash
                    hideSource: true
                    live: true
                    smooth: true
                }

                ShaderEffect {
                    id: auraShader
                    anchors.fill: parent
                    readonly property var u_cover: coverSource
                    property real u_time: 0.0
                    readonly property real u_dark: Theme.dark ? 1.0 : 0.0
                    property real u_energy: root.playing ? 1.0 : 0.35

                    Behavior on u_energy {
                        enabled: Theme.opticalEffects
                        NumberAnimation { duration: Theme.surfaceDuration }
                    }

                    fragmentShader: Qt.resolvedUrl("../Shaders/media_aura.frag.qsb")

                    UniformAnimator {
                        target: auraShader
                        uniform: "u_time"
                        from: 0.0
                        to: 6.2831853
                        duration: Theme.seconds(24)
                        loops: Animation.Infinite
                        running: root.visible && root.playing && Theme.opticalEffects
                    }
                }
            }
        }

        // The scrim is the panel's own surface, so where it closes up it
        // matches what is around it.
        Rectangle {
            id: scrim
            z: 2

            readonly property color base: root.surfaceColor

            anchors.fill: parent
            gradient: Gradient {
                GradientStop {
                    position: 0
                    color: Qt.rgba(scrim.base.r, scrim.base.g, scrim.base.b, 1 - root.washStrength)
                }
                GradientStop {
                    position: 0.45
                    color: Qt.rgba(scrim.base.r, scrim.base.g, scrim.base.b, 1 - root.washStrength * 0.62)
                }
                GradientStop {
                    position: 0.78
                    color: Qt.rgba(scrim.base.r, scrim.base.g, scrim.base.b, 0.94)
                }
                // Closes up into the surface itself, so the field has no edge.
                GradientStop {
                    position: 1
                    color: Qt.rgba(scrim.base.r, scrim.base.g, scrim.base.b, 1)
                }
            }
        }
    }

    // ---- header: the app, its state, and a way to it ------------------------
    Item {
        width: parent.width
        height: root.headerHeight
        visible: !root.inIsland && root.player !== null

        Row {
            id: appInfo
            x: root.gutter
            y: (parent.height - height) / 2
            spacing: 8

            MediaArt {
                anchors.verticalCenter: parent.verticalCenter
                width: 18
                height: 18
                radius: 4
                tile: false
                markOnly: true
                player: root.player
                markColor: Theme.textMid
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, Math.max(0,
                    root.width - root.gutter * 2 - stateLabel.width - 80))
                text: root.player ? root.player.identity : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }

            LevelBars {
                anchors.verticalCenter: parent.verticalCenter
                active: root.playing
            }

            Text {
                id: stateLabel
                anchors.verticalCenter: parent.verticalCenter
                text: root.playing ? I18n.tr("Playing") : I18n.tr("Paused")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                font.weight: Theme.weightMedium
                color: Theme.textDim
            }
        }

        IconButton {
            id: showButton
            anchors.right: parent.right
            anchors.rightMargin: root.gutter - 6
            y: appInfo.y + (appInfo.height - height) / 2
            visible: root.player !== null && Media.canShow(root.player)
            glyph: "open_in_new"
            accessibleName: I18n.format("Show %1", [root.player ? root.player.identity : ""])
            onTriggered: root.showPlayer()
        }
    }

    // On wide islands the cover spans all three rows. The narrow layout
    // puts the timeline and controls below it. A floating panel keeps its
    // own header above the cover and volume row below the transport.
    Item {
        id: deck
        readonly property bool wide: root.inIsland && !root.stacked
        readonly property real inset: root.inIsland ? Theme.px(14) : 0
        readonly property real topHeight: !root.inIsland ? root.heroSize : Math.max(root.heroSize,
            trackDetails.height + (wide ? seek.height + transport.height + Theme.px(12) : 0))
        readonly property real controlsX: wide ? trackDetails.x : root.gutter
        readonly property real room: Math.max(0, width - controlsX - root.gutter)
        width: parent.width
        height: transport.y + transport.height
            + (root.separateVolume && Media.volumeAvailable ? volumeBar.height : 0)
            + (root.inIsland ? Theme.px(26) : 10)
        visible: root.player !== null

        MediaArt {
            id: hero
            objectName: "mediaCover"
            x: root.gutter
            y: deck.inset + (deck.topHeight - height) / 2
            width: root.heroSize
            height: root.heroSize
            radius: root.inIsland ? Theme.px(16) : Theme.cardRadius + 3
            player: root.player
            markColor: Theme.textDim
        }

        Item {
            id: trackDetails
            anchors.left: hero.right
            anchors.leftMargin: !root.inIsland ? 14 : Theme.px(root.stacked ? 16 : 28)
            anchors.right: parent.right
            anchors.rightMargin: root.gutter
            y: deck.inset + (deck.wide ? 0 : (deck.topHeight - height) / 2)
            height: trackColumn.implicitHeight

            Column {
                id: trackColumn
                width: parent.width
                spacing: 3

                transform: Translate {
                    id: heroOffset
                }

                Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: root.player && root.player.trackTitle !== ""
                        ? root.player.trackTitle : I18n.tr("Unknown track")
                    font.family: Theme.fontMenu
                    font.pixelSize: !root.inIsland ? Theme.typography.title : Theme.type(root.stacked ? 21 : 29)
                    font.weight: Theme.weightBold
                    font.letterSpacing: root.inIsland ? -0.8 : -0.3
                    color: Theme.textHi
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    lineHeight: root.inIsland ? 1 : 1.15
                }

                Item {
                    width: parent.width
                    height: Math.max(artist.implicitHeight + 2, root.inIsland ? sourceButton.height : 0)
                    visible: root.inIsland || artist.text !== ""

                    Text {
                        id: artist
                        anchors.verticalCenter: parent.verticalCenter
                        width: !root.inIsland ? parent.width : Math.min(implicitWidth,
                            Math.max(0, parent.width - sourceButton.width - launch.width - Theme.px(22)))
                        textFormat: Text.PlainText
                        text: root.player ? root.player.trackArtist : ""
                        font.family: Theme.fontMenu
                        font.pixelSize: root.inIsland ? Theme.type(16) : Theme.typography.primary
                        font.weight: root.inIsland ? Theme.weightMedium : Theme.weightSemibold
                        color: Theme.textMid
                        elide: Text.ElideRight
                    }

                    Rectangle {
                        visible: root.inIsland && artist.width > 0
                        anchors.left: artist.right
                        anchors.leftMargin: Theme.px(9)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.px(3)
                        height: width
                        radius: width / 2
                        color: Theme.textDim
                    }

                    // With several sources the name opens the list and the
                    // arrow still brings the selected app to the front.
                    IconButton {
                        id: sourceButton
                        objectName: "mediaSource"
                        readonly property bool raiseable: Media.canShow(root.player)
                        readonly property bool interactive: root.multiple || raiseable
                        readonly property real extra: root.multiple ? Theme.px(20) : 0
                        visible: root.inIsland
                        enabled: interactive
                        activeFocusOnTab: interactive
                        anchors.left: artist.right
                        anchors.leftMargin: artist.width > 0 ? Theme.px(16) : -Theme.px(5)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(sourceLabel.implicitWidth + Theme.px(33) + extra,
                            Math.max(Theme.px(54), parent.width * 0.72 - launch.width))
                        height: Theme.px(30)
                        Accessible.role: interactive ? Accessible.Button : Accessible.StaticText
                        Accessible.expandable: root.multiple
                        Accessible.expanded: root.sourcesOpen
                        accessibleName: root.multiple ? I18n.tr("Other players")
                            : raiseable ? launch.accessibleName : sourceLabel.text
                        Accessible.description: sourceLabel.text
                        onTriggered: {
                            if (root.multiple) {
                                root.sourcesOpen = !root.sourcesOpen;
                                if (root.sourcesOpen)
                                    Qt.callLater(() => otherRows.itemAt(0)?.forceActiveFocus());
                            } else if (raiseable) {
                                root.showPlayer();
                            }
                        }

                        MediaArt {
                            id: mark
                            x: Theme.px(5)
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.px(17)
                            height: width
                            tile: false
                            markOnly: true
                            player: root.player
                            markColor: Theme.textMid
                        }

                        Text {
                            id: sourceLabel
                            anchors.left: mark.right
                            anchors.leftMargin: Theme.px(5)
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(0, sourceButton.width - Theme.px(33) - sourceButton.extra)
                            text: root.player ? root.player.identity || I18n.tr("Media") : ""
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.type(14)
                            font.weight: Theme.weightMedium
                            color: sourceButton.hovered ? Theme.textHi : Theme.textMid
                        }

                        Sym {
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.px(4)
                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.multiple
                            name: root.sourcesOpen ? "expand_less" : "expand_more"
                            size: Theme.type(16)
                            color: root.highlight
                        }
                    }

                    IconButton {
                        id: launch
                        visible: root.inIsland && sourceButton.raiseable
                        anchors.left: sourceButton.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: sourceButton.raiseable ? Theme.px(26) : 0
                        height: sourceButton.height
                        glyph: "open_in_new"
                        glyphSize: Theme.type(15)
                        tone: Theme.textMid
                        accessibleName: showButton.accessibleName
                        onTriggered: root.showPlayer()
                    }
                }

                Text {
                    width: parent.width
                    visible: !root.inIsland && text !== ""
                    text: root.player ? root.player.trackAlbum : ""
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightMedium
                    color: Theme.textDim
                    elide: Text.ElideRight
                }
            }

            // Started only without reduced motion (onTrackKeyChanged).
            ParallelAnimation {
                id: heroSlide

                NumberAnimation {
                    target: heroOffset
                    property: "y"
                    from: 12
                    to: 0
                    duration: Theme.expandDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.springCurve
                }
                NumberAnimation {
                    target: trackColumn
                    property: "opacity"
                    from: 0
                    to: 1
                    duration: Theme.chipFadeDuration
                }
            }
        }

        MediaTimeline {
            id: seek
            objectName: "mediaSeek"
            inIsland: root.inIsland
            highlight: root.highlight
            trackKey: root.trackKey
            x: deck.controlsX
            width: deck.room
            y: deck.wide ? trackDetails.y + trackDetails.height
                + (deck.topHeight - trackDetails.height - height - transport.height) / 2
                : deck.inset + deck.topHeight + (root.stacked ? Theme.px(10) : 0)
        }

        Item {
            id: transport
            x: deck.controlsX
            width: deck.room
            height: root.inIsland ? playButton.height : 68
            y: deck.wide ? deck.inset + deck.topHeight - height
                : seek.y + seek.height + (root.stacked ? Theme.px(8) : 0)

            Row {
                anchors.verticalCenter: parent.verticalCenter
                x: root.separateVolume ? (parent.width - width) / 2 : -Theme.px(9)
                spacing: !root.inIsland ? 12 : Theme.px(root.stacked ? 4 : 9)

                TransportButton {
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "shuffle"
                    diameter: root.inIsland ? Theme.px(40) : 34
                    glyphSize: root.inIsland ? Theme.type(20) : Theme.iconMedium
                    toggle: true
                    shown: root.player !== null && root.player.shuffleSupported
                    active: root.player !== null && root.player.shuffle
                    available: root.player !== null && root.player.canControl
                    accessibleName: I18n.tr("Shuffle")
                    accessibleDescription: active ? I18n.tr("On") : I18n.tr("Off")
                    onTriggered: root.player.shuffle = !root.player.shuffle
                }

                TransportButton {
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "skip_previous"
                    available: root.player !== null && root.player.canGoPrevious
                    accessibleName: I18n.tr("Previous track")
                    onTriggered: root.player.previous()
                }

                TransportButton {
                    id: playButton
                    objectName: "mediaPlay"
                    anchors.verticalCenter: parent.verticalCenter
                    playGlyph: true
                    playGlyphPlaying: root.playing
                    diameter: root.inIsland ? Math.max(44, Theme.px(54)) : 54
                    glyphSize: root.inIsland ? Theme.type(30) : Theme.iconHero
                    filled: true
                    available: root.player !== null && root.player.canTogglePlaying
                    accessibleName: root.playing ? I18n.tr("Pause") : I18n.tr("Play")
                    onTriggered: root.player.togglePlaying()
                }

                TransportButton {
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: "skip_next"
                    available: root.player !== null && root.player.canGoNext
                    accessibleName: I18n.tr("Next track")
                    onTriggered: root.player.next()
                }

                TransportButton {
                    anchors.verticalCenter: parent.verticalCenter
                    // Repeat has two on-states, so one track takes its own mark.
                    glyph: root.player && root.player.loopState === MprisLoopState.Track
                        ? "repeat_one" : "repeat"
                    diameter: root.inIsland ? Theme.px(40) : 34
                    glyphSize: root.inIsland ? Theme.type(20) : Theme.iconMedium
                    toggle: true
                    shown: root.player !== null && root.player.loopSupported
                    active: root.player !== null && root.player.loopState !== MprisLoopState.None
                    available: root.player !== null && root.player.canControl
                    accessibleName: I18n.tr("Repeat")
                    accessibleDescription: !root.player
                        || root.player.loopState === MprisLoopState.None ? I18n.tr("Off")
                        : root.player.loopState === MprisLoopState.Track ? I18n.tr("One track") : I18n.tr("Playlist")
                    onTriggered: {
                        const s = root.player.loopState;
                        root.player.loopState = s === MprisLoopState.None ? MprisLoopState.Playlist
                            : s === MprisLoopState.Playlist ? MprisLoopState.Track
                            : MprisLoopState.None;
                    }
                }
            }
        }

        Item {
            id: volumeBar
            visible: Media.volumeAvailable
            width: !root.inIsland ? parent.width : root.separateVolume ? parent.width * 0.66
                : Math.min(Theme.px(146), deck.room * 0.31)
            height: root.separateVolume ? 40 : transport.height
            x: root.separateVolume ? (parent.width - width) / 2 : parent.width - root.gutter - width
            y: transport.y + (root.separateVolume ? transport.height : 0)

            HoverHandler { id: volumeHover }

            IconButton {
                id: muteButton
                objectName: "mediaMute"
                x: root.inIsland ? 0 : Theme.panelPadding - 6
                anchors.verticalCenter: parent.verticalCenter
                glyph: Media.muted || Media.volume <= 0 ? "volume_off"
                    : Media.volume < 0.5 ? "volume_down" : "volume_up"
                tone: Media.muted ? Theme.redText : Theme.icon
                accessibleName: Media.muted ? I18n.tr("Unmute") : I18n.tr("Mute")
                onTriggered: Media.toggleMuted()
            }

            HSlider {
                id: volumeSlider
                objectName: "mediaVolume"
                anchors.left: muteButton.right
                anchors.leftMargin: 6
                anchors.right: root.inIsland ? parent.right : volumeText.left
                anchors.rightMargin: root.inIsland ? 0 : 10
                anchors.verticalCenter: parent.verticalCenter
                height: 30
                value: Media.muted ? 0 : Media.volume
                dimmed: !root.inIsland && Media.muted
                accessibleName: I18n.format("%1 volume", [root.player ? root.player.identity : ""])
                onMoved: v => Media.setVolume(v)
            }

            Text {
                id: volumeText
                visible: !root.inIsland || volumeHover.hovered || volumeSlider.activeFocus
                anchors.right: parent.right
                anchors.rightMargin: root.inIsland ? 0 : Theme.panelPadding
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: root.inIsland ? -Theme.px(23) : 0
                width: Math.max(36, implicitWidth)
                horizontalAlignment: Text.AlignRight
                text: Media.muted ? I18n.tr("Muted") : Math.round(Media.volume * 100) + "%"
                font.family: Theme.fontNumeric
                font.pixelSize: Theme.typography.metadata
                font.weight: Theme.weightMedium
                font.features: Theme.tabularNumberFeatures
                color: Media.muted ? Theme.redText : Theme.textDim
            }
        }
    }

    // ---- other players -----------------------------------------------------------
    // A row brings its player to the top; its button plays or pauses it where
    // it is.
    Column {
        width: parent.width
        visible: root.player !== null && root.multiple && (!root.inIsland || root.sourcesOpen)
        bottomPadding: 8

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.hairline
        }

        Text {
            id: othersHeading
            x: Theme.panelPadding
            topPadding: 12
            bottomPadding: 6
            text: I18n.tr("Other players")
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightSemibold
            font.letterSpacing: 1
            font.capitalization: Font.AllUppercase
            color: Theme.textFaint
        }

        Item {
            width: parent.width
            height: Math.min(otherList.contentHeight, otherList.rowHeight * 4,
                Math.max(otherList.rowHeight, root.availableHeight - deck.height
                    - (root.inIsland ? 0 : root.headerHeight) - othersHeading.height - 12))

            Flickable {
                id: otherList
                readonly property int rowHeight: Math.max(48, Theme.px(48))
                anchors.fill: parent
                contentWidth: width
                contentHeight: otherRows.count * rowHeight
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                interactive: contentHeight > height
                onVisibleChanged: contentY = 0

                function reveal(top) {
                    if (top < contentY)
                        contentY = top;
                    else if (top + rowHeight > contentY + height)
                        contentY = top + rowHeight - height;
                }

                Repeater {
                    id: otherRows
                    model: root.inIsland && !root.sourcesOpen ? [] : root.others

                    Rectangle {
                        id: otherRow
                        objectName: "mediaOther-" + (modelData ? modelData.dbusName : "")

                        required property int index
                        required property var modelData
                        readonly property bool otherPlaying: modelData !== null && modelData.isPlaying

                        x: 8
                        y: index * height
                        width: otherList.width - 16
                        height: otherList.rowHeight
                        onActiveFocusChanged: if (activeFocus) otherList.reveal(y)
                        radius: Theme.rowRadius
                        color: rowMouse.containsMouse || activeFocus ? Theme.chip : "transparent"
                        border.width: Theme.focusWidth(activeFocus)
                        border.color: Theme.focusRing
                        activeFocusOnTab: true
                        Accessible.role: Accessible.Button
                        Accessible.name: I18n.format("Show %1", [modelData ? modelData.identity : ""])
                        Accessible.description: modelData ? modelData.trackTitle : ""
                        Accessible.onPressAction: Media.pin(otherRow.modelData)

                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                Media.pin(otherRow.modelData);
                                event.accepted = true;
                            } else if (event.key === Qt.Key_Space) {
                                if (otherRow.modelData.canTogglePlaying)
                                    otherRow.modelData.togglePlaying();
                                event.accepted = true;
                            }
                        }

                        Behavior on color {
                            ColorAnimation { duration: Theme.chipFadeDuration }
                        }

                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Media.pin(otherRow.modelData)
                        }

                        MediaArt {
                            id: otherArt
                            x: 6
                            anchors.verticalCenter: parent.verticalCenter
                            width: 32
                            height: 32
                            radius: 6
                            player: otherRow.modelData
                            dimmed: !otherRow.otherPlaying
                        }

                        Column {
                            anchors.left: otherArt.right
                            anchors.leftMargin: 10
                            anchors.right: otherToggle.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Text {
                                width: parent.width
                                text: otherRow.modelData ? otherRow.modelData.trackTitle || I18n.tr("Unknown track") : ""
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.secondary
                                font.weight: Theme.weightSemibold
                                color: Theme.textHi
                            }

                            Row {
                                width: parent.width
                                spacing: 6

                                LevelBars {
                                    anchors.verticalCenter: parent.verticalCenter
                                    active: otherRow.otherPlaying
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - (otherRow.otherPlaying ? 16 : 0)
                                    textFormat: Text.PlainText
                                    text: (otherRow.modelData ? otherRow.modelData.identity : "") + " · "
                                        + (otherRow.otherPlaying ? I18n.tr("Playing") : I18n.tr("Paused"))
                                    elide: Text.ElideRight
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.metadata
                                    font.weight: Theme.weightMedium
                                    color: Theme.textDim
                                }
                            }
                        }

                        TransportButton {
                            id: otherToggle
                            onActiveFocusChanged: if (activeFocus) otherList.reveal(otherRow.y)
                            anchors.right: parent.right
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            playGlyph: true
                            playGlyphPlaying: otherRow.otherPlaying
                            diameter: 32
                            glyphSize: Theme.iconMedium
                            available: otherRow.modelData !== null && otherRow.modelData.canTogglePlaying
                            accessibleName: otherRow.otherPlaying
                                ? I18n.format("Pause %1", [otherRow.modelData ? otherRow.modelData.identity : ""])
                                : I18n.format("Play %1", [otherRow.modelData ? otherRow.modelData.identity : ""])
                            onTriggered: otherRow.modelData.togglePlaying()
                        }
                    }
                }
            }

            ScrollChrome {
                anchors.fill: parent
                target: otherList
                fadeSize: Theme.px(10)
                thumbColor: root.highlight
            }
        }
    }

    // ---- nothing playing ------------------------------------------------------
    // Only reachable when a player quits while the panel is open: the bar
    // chip hides itself when there is nothing to show.
    Item {
        width: parent.width
        height: 176
        visible: root.player === null

        Column {
            anchors.centerIn: parent
            width: parent.width - Theme.panelPadding * 4
            spacing: 0

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 56
                height: 56
                radius: 28
                color: Theme.chip

                Sym {
                    anchors.centerIn: parent
                    name: "music_note"
                    size: Theme.iconHero
                    color: Theme.textDim
                }
            }

            Text {
                width: parent.width
                topPadding: 14
                horizontalAlignment: Text.AlignHCenter
                text: I18n.tr("Nothing playing")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textMid
            }

            Text {
                width: parent.width
                topPadding: 5
                horizontalAlignment: Text.AlignHCenter
                text: I18n.tr("Start music or a video, and it shows up here.")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightRegular
                color: Theme.textDim
                wrapMode: Text.Wrap
            }
        }
    }

    Item {
        width: 1
        height: 1
        opacity: 0
        Accessible.role: Accessible.AlertMessage
        Accessible.name: root.announcement
    }

    Component.onCompleted: {
        announceMedia();
        focusInitial();
    }
}
