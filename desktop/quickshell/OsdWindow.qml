import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "Common"
import "Indicators"
import "Popovers/Drawer"

// The on-screen indicator (owner's design, 2026-12-28): what a key just did,
// at the middle of the screen's edge, on the overlay layer and without taking
// the keyboard. A level is the Control Center's fader lying down, which the
// pointer can drag and its wheel can step; everything else is said in words.
PanelWindow {
    id: root

    // Stay mapped through the fade-out; unmap once it is gone.
    visible: Osd.active || pill.opacity > 0.001
    screen: Screens.focused
    // Placement follows Cybex OS Settings. The compositor keeps it clear of
    // what takes room at that edge: the menubar, or the dock.
    readonly property bool atTop: Settings.osd === "top"
    readonly property real gap: Theme.scaled(20)
    // Room for the drop shadow and for the way it leaves.
    readonly property int pad: Theme.scaled(28)
    anchors {
        top: atTop
        bottom: !atTop
    }
    // One size for everything it shows, so that it can change its width
    // without the compositor laying the layer out again.
    readonly property real most: Math.min(Theme.scaled(420), (screen ? screen.width : 1280) - pad * 2)
    implicitWidth: most + pad * 2
    implicitHeight: pill.height + pad + gap
    exclusionMode: ExclusionMode.Normal
    exclusiveZone: 0
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-osd"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Only a level is there to be touched; everything else falls through.
    mask: Region {
        x: pill.x
        y: pill.y
        width: Osd.level && Osd.active ? pill.width : 0
        height: Osd.level && Osd.active ? pill.height : 0
    }

    readonly property bool muted: Osd.kind === "volume" ? Audio.muted
        : Osd.kind === "player" && Media.muted
    readonly property real value: Osd.kind === "volume" ? Audio.level
        : Osd.kind === "player" ? Media.volume
        : Osd.kind === "keyboard" ? Math.max(0, KeyboardLight.level)
        : Math.max(0, SysInfo.brightness) / 100
    readonly property bool unread: Osd.kind === "brightness" ? SysInfo.brightness < 0
        : Osd.kind === "keyboard" && KeyboardLight.level < 0
    readonly property bool warm: SysInfo.nightLightEffective

    readonly property string levelName: Osd.kind === "volume" ? (muted ? I18n.tr("Muted") : I18n.tr(Audio.outputName))
        : Osd.kind === "player" ? Media.nameFor(Media.player)
        : Osd.kind === "keyboard" ? I18n.tr("Keyboard light")
        : warm ? I18n.tr("Night light") : I18n.tr("Brightness")
    readonly property string levelGlyph: Osd.kind === "volume"
        ? (muted ? "volume_off" : value === 0 ? "volume_mute" : value < 0.5 ? "volume_down" : "volume_up")
        : Osd.kind === "keyboard" ? "keyboard" : warm ? "bedtime" : "light_mode"
    // Volume takes the colour of the cover that is playing, brightness that of
    // the lamp behind the screen, as warm as Night light makes it.
    readonly property color levelTint: Osd.kind === "brightness" ? (warm ? "#ffb765" : "#ffe9b8")
        : Osd.kind === "keyboard" ? "#cfdcff"
        : Osd.kind === "player" || Media.playing ? Media.coverColour(cover.known ? cover.colour : Theme.accent)
        : Theme.accent

    function put(level) {
        if (Osd.kind === "volume") {
            Audio.setMuted(false);
            Audio.setVolume(level);
        } else if (Osd.kind === "player") {
            Media.setVolume(level);
        } else if (Osd.kind === "keyboard") {
            KeyboardLight.set(level);
        } else {
            SysInfo.setBrightness(level * 100);
        }
        Osd.present(Osd.kind);
    }

    function step(steps) {
        if (Osd.kind === "player") {
            Media.stepVolume(steps * 0.05);
            Osd.showPlayer();
        } else if (Osd.kind === "volume") {
            Osd.pushVolume(steps > 0 ? 1 : -1);
            Audio.stepVolume(steps * 0.05);
        } else if (Osd.kind === "keyboard") {
            KeyboardLight.step(steps);
        } else if (SysInfo.brightness < 0) {
            // Nothing has read the display yet (brightness is -1
            // until something asks), and a step from there would
            // land near zero. Ask now; the next notch acts on it.
            SysInfo.refreshBrightness();
            Osd.show("brightness");
        } else {
            SysInfo.setBrightness(SysInfo.brightness + steps * 5);
            Osd.show("brightness");
        }
    }

    // The menubar's own cover has usually told this already (Media).
    CoverColour {
        id: cover
        source: Osd.active && Media.player && Media.playing && !Media.coverKnown ? Media.player.trackArtUrl || "" : ""
    }

    // At the end of its range the indicator gives 3 px in the direction
    // pushed and settles, once per key press.
    property real give: 0

    SequentialAnimation {
        id: limitNudge
        property int direction: 1

        NumberAnimation { target: root; property: "give"; to: 3 * limitNudge.direction; duration: Theme.steady / 3; easing.type: Easing.OutCubic }
        NumberAnimation { target: root; property: "give"; to: -limitNudge.direction; duration: Theme.steady / 3; easing.type: Easing.InOutSine }
        NumberAnimation { target: root; property: "give"; to: 0; duration: Theme.steady / 3; easing.type: Easing.OutSine }
    }

    Connections {
        target: Osd

        function onAtLimit(direction) {
            if (Theme.reducedMotion || limitNudge.running)
                return;
            limitNudge.direction = direction;
            limitNudge.start();
        }
    }

    // What it shows changes in place; only a fresh one starts where it is.
    property bool settled: false
    Connections {
        target: Osd

        function onActiveChanged() {
            if (!Osd.active)
                root.settled = false;
        }

        function onKindChanged() {
            fader.eased = false;
            Qt.callLater(() => fader.eased = true);
        }
    }

    // Reduced motion keeps it where it rests, so a fade-out never starts with
    // a jump.
    property real slide: Osd.active || Theme.reducedMotion ? 0 : Theme.scaled(atTop ? -12 : 12)
    Behavior on slide {
        NumberAnimation {
            duration: Osd.active ? Theme.launcherOpenDuration : Theme.launcherCloseDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Osd.active ? Theme.launcherEnterCurve : Theme.launcherExitCurve
        }
    }

    RectangularShadow {
        visible: !Theme.glassActive
        transform: Translate { x: root.give; y: root.slide }
        x: pill.x
        y: pill.y
        width: pill.width
        height: pill.height
        radius: pill.radius
        opacity: pill.opacity
        blur: Theme.scaled(16)
        spread: 0
        offset.y: Theme.scaled(4)
        color: Theme.shadowColor
    }

    Rectangle {
        id: pill

        readonly property int inset: Theme.scaled(6)
        readonly property Item content: Osd.level ? fader : Osd.kind === "layout" ? choice : word
        readonly property real wanted: content.implicitWidth + inset * 2

        x: Math.round((root.width - width) / 2)
        y: root.atTop ? root.gap : root.pad
        // Transforms, so the input region stays where it is.
        transform: Translate { x: root.give; y: root.slide }
        width: Math.min(root.most, wanted)
        height: content.implicitHeight + inset * 2
        opacity: Osd.active ? 1 : 0
        radius: Theme.controlMarkRadius + inset
        color: Theme.panelSurface
        border.width: Math.max(1, Theme.surfaceBorderWidth)
        border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.popBorder

        // It answers a key press, so it keeps the launcher's brisk timing
        // rather than a panel's (2026-11-24 review): a quick fade and a short
        // decelerating slide from the edge it sits against, with no overshoot
        // to wait for.
        Behavior on opacity {
            NumberAnimation {
                duration: Osd.active ? Theme.launcherFadeInDuration : Theme.popoutFadeOutDuration
                easing.type: Easing.OutCubic
                onRunningChanged: if (!running) root.settled = Osd.active
            }
        }

        Behavior on width {
            enabled: root.settled
            NumberAnimation {
                duration: Theme.surfaceDuration
                easing.type: Easing.OutCubic
            }
        }

        Item {
            anchors.fill: parent
            anchors.margins: pill.inset
            clip: pill.width < pill.wanted

            IndicatorFader {
                id: fader
                objectName: "osdFader"
                visible: Osd.level
                width: implicitWidth
                height: parent.height
                value: root.value
                least: Osd.kind === "brightness" ? 0.01 : 0
                name: root.levelName
                glyph: root.levelGlyph
                blend: Osd.kind === "volume"
                player: Osd.kind === "player" ? Media.player : null
                number: root.muted ? "" : root.unread ? "–" : String(Math.round(root.value * 100))
                tint: root.levelTint
                off: root.muted
                onMoved: value => root.put(value)
                onWheeled: steps => root.step(steps)
                onHeldChanged: Osd.held = held
            }

            IndicatorWord {
                id: word
                objectName: "osdWord"
                visible: !Osd.level && Osd.kind !== "layout"
                width: implicitWidth
                height: parent.height
                most: root.most - pill.inset * 2
                player: Osd.kind === "track" ? Osd.track : null
                on: Osd.kind === "caps" ? Osd.capsOn : !Audio.sourceMuted
                tint: Osd.kind === "caps" ? "#30a46c" : "#e5484d"
                letter: Osd.kind !== "caps" ? "" : Osd.capsOn ? "A" : "a"
                glyph: Audio.sourceMuted ? "mic_off" : "mic"
                title: Osd.kind === "track" ? (Osd.track ? Osd.track.trackTitle : "")
                    : Osd.kind === "caps" ? (Osd.capsOn ? I18n.tr("Caps Lock on") : I18n.tr("Caps Lock off"))
                    : Audio.sourceMuted ? I18n.tr("Microphone off") : I18n.tr("Microphone on")
                detail: Osd.kind === "track" ? (Osd.track ? Osd.track.trackArtist : "")
                    : Osd.kind === "caps" ? ""
                    : Audio.sourceMuted ? I18n.tr("Nobody can hear you")
                    : Osd.listener !== "" ? I18n.format("%1 can hear you", [Osd.listener]) : I18n.tr("No app is listening")
            }

            IndicatorChoice {
                id: choice
                objectName: "osdChoice"
                visible: Osd.kind === "layout"
                width: implicitWidth
                height: parent.height
                most: root.most - pill.inset * 2
                eased: root.settled
                model: Osd.layoutChoices.map(entry => ({ label: I18n.tr(entry.label), on: entry.on }))
            }
        }

        OpticalRim {
            anchors.fill: parent
            z: 50
            radius: pill.radius
            trackPointer: false
            rimStrength: 0.9
        }
    }
}
