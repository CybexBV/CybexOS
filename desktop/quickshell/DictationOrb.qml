pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Services.Pipewire
import Quickshell.Wayland
import "Common"
import "Common/KeybindEditor.js" as KeybindEditor
import "Common/VoiceLevel.js" as VoiceLevel

// A dictation on screen (docs/dictation.md): a small glass orb that listens.
// The light inside it follows the voice; it gathers into one soft glow that
// breathes while the words are understood, turns gold while they are polished
// and opens in green once they are typed. The words themselves stay off the
// screen unless Live text is on. It is on the overlay layer and never takes the
// keyboard, so the window you are dictating into keeps its focus. The line
// beside it names that window while you speak, and afterwards appears only when
// there is something to say: polishing, what went wrong, or the original words
// a click away. Drag the orb to keep it somewhere else.
PanelWindow {
    id: root

    readonly property string phase: Dictation.phase
    readonly property var result: Dictation.lastResult
    // A finished dictation says something only when it was tidied (the
    // original is a click away) or polishing did not answer.
    readonly property bool doneNote: phase === "done" && (result.tidied === true || result.polishFailed === true)
    readonly property bool listening: phase === "starting" || phase === "listening"
    readonly property bool tidying: phase === "tidying"
    readonly property bool working: phase === "finishing" || phase === "typing" || tidying
    readonly property bool problem: phase === "failed" || phase === "empty"
    // The words wait for a window: none was in use, or another than before.
    readonly property bool held: phase === "held"
    // Where the words go: what is in use now, and once stopped what was then.
    readonly property var goal: listening ? DictationTarget : working ? Dictation.target : null
    readonly property bool nowhere: listening && !DictationTarget.present
    // The orb leaves soon after the words are typed; its line may stay.
    readonly property bool orbShown: phase !== "" && !(phase === "done" && settled)
    property bool settled: false
    // The one action a finished dictation offers.
    readonly property string action: phase === "done" && result.tidied === true ? I18n.tr("Copy original")
        : held || phase === "failed" && result.id ? I18n.tr("Open history") : ""
    readonly property string agentName: Settings.modOpts.indicators.dictationPolishAgent === "codex"
        ? "Codex" : "Claude"

    onPhaseChanged: {
        settled = false;
        if (phase === "done")
            settle.restart();
        else
            settle.stop();
        if (phase === "starting")
            orb.begin();
    }

    // The key to type held words with, as it is set now; "" when it has none.
    readonly property string againKey: {
        if (!Keybindings.loaded)
            return "Alt+Shift+Space";
        const keys = Keybindings.keysFor("dictation.again");
        return keys.length > 0 ? KeybindEditor.display(keys[0]).join("+") : "";
    }
    Claim {
        active: root.held && !Keybindings.loaded
        onClaimed: Keybindings.refresh()
    }

    Timer {
        id: settle
        interval: 750
        onTriggered: root.settled = true
    }

    visible: phase !== "" || dragging || orb.appear > 0.004 || caption.opacity > 0.001
    screen: Screens.focused

    // ---- place ------------------------------------------------------------------------
    // The middle of the sphere on this screen: where Settings puts it, or
    // where it was dragged, kept as a part of the room there is.
    readonly property var options: Settings.modOpts.indicators
    readonly property int screenWidth: screen ? screen.width : 1280
    readonly property int screenHeight: screen ? screen.height : 800
    readonly property int sphereSize: Theme.scaled(68)
    readonly property int edgeRoom: Math.round(sphereSize / 2) + 8
    readonly property bool sharesBarScreen: Screens.hasBar(root.screen)
    readonly property int barClearance: sharesBarScreen ? Theme.barTopMargin + Theme.barHeight : 0
    // Clear of the welcome guide's resume pill, which sits at the bottom
    // while the guide is set aside (WelcomeWindow.qml).
    readonly property int welcomeClearance: Welcome.open && Welcome.aside ? Theme.scaled(56) : 0
    readonly property point home: {
        const across = screenWidth - 2 * edgeRoom;
        const down = screenHeight - 2 * edgeRoom;
        switch (options.dictationOrb) {
        case "custom":
            return Qt.point(Math.round(edgeRoom + across * options.dictationOrbX),
                Math.round(edgeRoom + down * options.dictationOrbY));
        case "center":
            return Qt.point(Math.round(screenWidth / 2), Math.round(screenHeight / 2));
        case "bottom":
            return Qt.point(Math.round(screenWidth / 2), screenHeight - edgeRoom - Theme.scaled(16)
                - (Settings.position === "bottom" ? barClearance : 0) - welcomeClearance);
        default:
            return Qt.point(Math.round(screenWidth / 2), edgeRoom + Theme.scaled(16)
                + (Settings.position === "top" ? barClearance : 0));
        }
    }
    property bool dragging: false
    property point dragged: Qt.point(0, 0)
    readonly property point center: dragging ? dragged : home

    function dragTo(x, y) {
        dragged = Qt.point(
            Math.round(Math.max(edgeRoom, Math.min(screenWidth - edgeRoom, x))),
            Math.round(Math.max(edgeRoom, Math.min(screenHeight - edgeRoom, y))));
        dragging = true;
    }

    function drop() {
        if (!dragging)
            return;
        Settings.setModuleOptions("indicators", {
            dictationOrb: "custom",
            dictationOrbX: (dragged.x - edgeRoom) / Math.max(1, screenWidth - 2 * edgeRoom),
            dictationOrbY: (dragged.y - edgeRoom) / Math.max(1, screenHeight - 2 * edgeRoom)
        });
        dragging = false;
    }

    // The window is centred on the sphere, with room for its glow and its line;
    // near an edge a part of it hangs off the screen.
    anchors {
        top: true
        left: true
    }
    // PanelWindow.margins is a Quickshell group qmllint cannot resolve.
    // qmllint disable unqualified
    margins {
        left: root.center.x - Math.round(root.implicitWidth / 2)
        top: root.center.y - Math.round(root.implicitHeight / 2)
    }
    // qmllint enable unqualified
    implicitWidth: 2 * Math.round(Math.max(orb.width, maxCaptionWidth + captionPad * 2) / 2)
    implicitHeight: 2 * Math.round(orb.height / 2 + Theme.scaled(48))
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-dictation"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Its line takes clicks only for its button, so that it is never in the way
    // of the window you want; the sphere's are the handle's.
    mask: Region {
        item: root.action !== "" ? caption : null
    }

    // What the pointer holds. It stays put during a drag, while the orb's own
    // window follows the pointer: positions measured from a window that moves
    // along would swing back and forth.
    PanelWindow {
        id: handle

        visible: root.visible && (root.orbShown || root.dragging)
        screen: root.screen
        anchors {
            top: true
            left: true
        }
        // qmllint disable unqualified
        margins {
            left: root.home.x - Math.round(root.sphereSize / 2)
            top: root.home.y - Math.round(root.sphereSize / 2)
        }
        // qmllint enable unqualified
        implicitWidth: root.sphereSize
        implicitHeight: root.sphereSize
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "qs-dictation"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        mask: Region {
            item: sphere
            shape: RegionShape.Ellipse
        }

        // A click stops a dictation that is listening; while tidy-up runs it
        // types the words as they were said instead. A drag moves the orb.
        MouseArea {
            id: sphere

            readonly property bool clickable: root.listening || (root.tidying && !Dictation.originalRequested)
            property point grabbed: Qt.point(0, 0)
            property bool moved: false

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: root.dragging ? Qt.ClosedHandCursor : clickable ? Qt.PointingHandCursor : Qt.OpenHandCursor
            Accessible.role: Accessible.StatusBar
            Accessible.name: [root.words, root.goal ? root.goal.name : "", root.nowhere ? root.captionText : "",
                root.statusText].filter(part => part !== "").join(". ")

            onPressed: event => {
                grabbed = Qt.point(event.x, event.y);
                moved = false;
            }
            onPositionChanged: event => {
                if (!pressed)
                    return;
                const x = event.x - grabbed.x;
                const y = event.y - grabbed.y;
                if (!moved && Math.hypot(x, y) < Application.styleHints.startDragDistance)
                    return;
                moved = true;
                root.dragTo(root.home.x + x, root.home.y + y);
            }
            onReleased: root.drop()
            onCanceled: root.drop()
            onClicked: {
                if (moved || !clickable)
                    return;
                if (root.listening)
                    Dictation.stop();
                else
                    Dictation.typeOriginal();
            }
        }
    }

    // ---- words ------------------------------------------------------------------------
    readonly property int captionPad: Theme.scaled(20)
    readonly property real maxCaptionWidth: Math.min(Theme.scaled(460), screenWidth - 64)

    // The end of what was said, cut at a word.
    function tail(text) {
        const limit = 110;
        if (text.length <= limit)
            return text;
        const cut = text.slice(text.length - limit);
        const space = cut.indexOf(" ");
        return "…" + (space > 0 && space < 30 ? cut.slice(space + 1) : cut);
    }

    readonly property string words: Settings.modOpts.indicators.dictationLiveText && (listening || phase === "finishing")
        ? tail(Dictation.shownText) : ""
    // What is happening, for a screen reader and, when it needs saying, beside the orb.
    readonly property string statusText: {
        switch (phase) {
        case "starting": return I18n.tr("Starting…");
        case "listening": return I18n.tr("Listening…");
        case "finishing": return I18n.tr("Finishing…");
        case "tidying":
            return Dictation.tidyMode !== "polish" ? I18n.tr("Tidying…")
                : sphere.containsMouse ? I18n.tr("Click to type it as said")
                : I18n.format("Polishing with %1…", [agentName]);
        case "typing": return I18n.tr("Typing…");
        case "done":
            return result.polishFailed === true
                ? I18n.format("Typed with basic tidy-up: %1 did not answer", [agentName])
                : I18n.format("Typed %1 words · tidied", [result.words || 0]);
        case "held":
            return againKey !== "" ? I18n.format("Not typed yet. Click the right window and press %1.", [againKey])
                : I18n.tr("Not typed yet. Your words are in history.");
        case "copied": return I18n.tr("Copied to the clipboard. Paste with Ctrl+V.");
        case "empty":
            return Dictation.failure === "words" ? I18n.tr("No words recognized")
                : Dictation.failure === "nothing" ? I18n.tr("There is no dictation to type again")
                : I18n.tr("No speech heard");
        case "failed":
            switch (Dictation.failure) {
            case "microphone": return I18n.tr("The microphone did not start");
            case "timeout": return I18n.tr("Dictation took too long to finish");
            case "typing": return result.id ? I18n.tr("Your words could not be typed. They are in history.")
                : I18n.tr("Your words could not be typed");
            default: return I18n.tr("Dictation failed");
            }
        default: return "";
        }
    }
    readonly property string captionText: nowhere ? I18n.tr("No window in use. Click where the words should go.")
        : words !== "" ? words
        : tidying && Dictation.tidyMode === "polish" || problem || held || phase === "copied" || doneNote ? statusText
        : goal ? goal.name : ""

    // ---- the orb ------------------------------------------------------------------------
    PwNodePeakMonitor {
        id: microphone
        node: Audio.source
        // It holds a capture stream open while enabled: only while the orb listens.
        enabled: root.listening && !!Audio.source && !Audio.sourceMuted
    }

    Item {
        id: orb

        readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
            && GraphicsInfo.api !== GraphicsInfo.Unknown
        readonly property bool animate: !Theme.reducedMotion
        readonly property bool glassActive: Theme.opticalEffects && gpuReady && root.visible
        // The sphere at rest, as a part of the item: the rest is room for its glow.
        readonly property real sphereRatio: 0.46

        // Its own clock and the voice, moved on by `clock` below.
        property real time: 0
        property real flow: 0
        property real level: 0
        property real swell: 0
        // Seconds of thinking so far: each time, the light starts drawn in.
        property real breathing: 0
        property var hearing: VoiceLevel.QUIET
        property var turn: VoiceLevel.UNSPOKEN

        property real appear: root.orbShown ? 1 : 0
        property real think: root.working ? 1 : 0
        property real warm: root.tidying && Dictation.tidyMode === "polish" || root.held || root.nowhere ? 1 : 0
        property real done: root.phase === "done" || root.phase === "copied" ? 1 : 0
        property real fail: root.problem ? 1 : 0

        width: Math.round(root.sphereSize / sphereRatio)
        height: width
        anchors.centerIn: parent
        // Without motion it fades instead of growing.
        opacity: animate ? 1 : appear

        function begin() {
            level = 0;
            swell = 0;
            hearing = VoiceLevel.QUIET;
            turn = VoiceLevel.UNSPOKEN;
        }

        function advance(seconds) {
            hearing = VoiceLevel.step(hearing, microphone.enabled ? microphone.peak : 0, seconds);
            const voice = hearing.voice;
            // Quick to rise, slower to fall: speech reads as movement, not flicker.
            level += (voice - level) * (1 - Math.exp(-seconds * (voice > level ? 28 : 9)));
            swell += (level - swell) * (1 - Math.exp(-seconds * 4));
            // The speaker ends a dictation. A silence does only where Settings
            // says so, or once it is plain that nobody is dictating.
            if (root.phase === "listening") {
                turn = VoiceLevel.listen(turn, voice, seconds);
                if (turn.silent >= VoiceLevel.patience(turn, root.options.dictationAutoStop))
                    Dictation.stop();
            }
            if (!animate)
                return;
            time += seconds;
            // Thinking is calmer than listening, not busier.
            flow += seconds * (0.5 + 2.4 * level - 0.12 * think);
            breathing = think > 0.001 ? breathing + seconds * think : 0;
        }

        FrameAnimation {
            id: clock
            // Without motion only the light follows the voice.
            running: root.visible && (orb.animate || root.listening)
            onTriggered: orb.advance(Math.min(frameTime, 0.05))
        }

        Behavior on appear {
            NumberAnimation {
                duration: !orb.animate ? Theme.panelFadeDuration : root.orbShown ? Theme.seconds(0.36) : Theme.seconds(0.24)
                easing.type: root.orbShown || !orb.animate ? Easing.OutCubic : Easing.InCubic
            }
        }
        Behavior on think {
            NumberAnimation {
                duration: root.working ? Theme.seconds(0.9) : Theme.seconds(0.6)
                easing.type: Easing.InOutSine
            }
        }
        Behavior on warm { NumberAnimation { duration: Theme.seconds(1.4); easing.type: Easing.InOutSine } }
        Behavior on done { NumberAnimation { duration: Theme.seconds(0.5); easing.type: Easing.OutCubic } }
        Behavior on fail { NumberAnimation { duration: Theme.seconds(0.3); easing.type: Easing.OutCubic } }

        Loader {
            anchors.fill: parent
            active: orb.glassActive
            sourceComponent: ShaderEffect {
                readonly property real u_time: orb.time
                readonly property real u_flow: orb.flow
                readonly property real u_level: orb.level
                readonly property real u_swell: orb.swell
                readonly property real u_surge: orb.animate ? orb.swell : 0
                readonly property real u_appear: orb.animate ? orb.appear : 1
                readonly property real u_think: orb.think
                // One breath takes 3.4 seconds.
                readonly property real u_breath: 0.5 - 0.5 * Math.cos(orb.breathing / 3.4 * 2 * Math.PI)
                readonly property real u_warm: orb.warm
                readonly property real u_done: orb.done
                readonly property real u_fail: orb.fail
                readonly property real u_radius: orb.sphereRatio
                readonly property real u_pixel: 2 / Math.max(1, width * Screen.devicePixelRatio)
                // A colourful accent tints the light; a grey one would drain it.
                readonly property vector4d u_accent: Qt.vector4d(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                    Theme.accent.hslSaturation > 0.3 ? 0.28 : 0)
                fragmentShader: Qt.resolvedUrl("Shaders/voice_orb.frag.qsb")
            }
        }

        // Without a GPU or optical effects: a plain disc that says the same.
        Loader {
            anchors.centerIn: parent
            active: !orb.glassActive && root.visible
            sourceComponent: Rectangle {
                width: root.sphereSize * (orb.animate ? orb.appear : 1)
                height: width
                radius: width / 2
                color: Theme.background
                border.width: Theme.scaled(3)
                border.color: root.problem ? Theme.redText : root.phase === "done" ? Theme.ok
                    : orb.warm > 0.5 ? Theme.amber : Theme.accentText

                // It fills with light while it hears a voice.
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: Theme.scaled(7)
                    radius: width / 2
                    color: Theme.accentText
                    opacity: root.listening ? 0.55 * orb.level : 0
                }

                Sym {
                    anchors.centerIn: parent
                    name: root.listening ? "mic" : root.tidying ? "sparkles" : root.working ? "more_horiz"
                        : root.phase === "done" ? "check" : root.phase === "copied" ? "content_paste"
                        : root.phase === "empty" ? "mic_off" : root.held ? "pause" : "error"
                    size: Theme.iconMedium
                    color: Theme.textHi
                }
            }
        }

    }

    // ---- its line -------------------------------------------------------------------------
    RectangularShadow {
        visible: !Theme.glassActive
        x: caption.x
        y: caption.y
        width: caption.width
        height: caption.height
        radius: caption.radius
        opacity: caption.opacity
        blur: Theme.scaled(16)
        spread: 0
        offset.y: Theme.scaled(4)
        color: Theme.shadowColor
    }

    Rectangle {
        id: caption
        readonly property bool shown: root.captionText !== ""
        // The last line stays while it fades out.
        property string line: ""
        property string button: ""
        property string icon: ""
        property string detail: ""
        // Words that have nowhere to go are not wrong, but need you.
        readonly property bool asks: root.held || root.nowhere

        function take() {
            if (shown) {
                line = root.captionText;
                button = root.action;
                icon = root.goal ? root.goal.icon : "";
                detail = root.goal && line === root.goal.name ? root.goal.detail : "";
            }
        }
        onShownChanged: take()
        Connections {
            target: root
            function onCaptionTextChanged() { caption.take(); }
            function onActionChanged() { caption.take(); }
            function onGoalChanged() { caption.take(); }
        }
        // Another window can have the same name.
        Connections {
            target: DictationTarget
            function onIconChanged() { caption.take(); }
            function onDetailChanged() { caption.take(); }
        }

        // On the side of the sphere with the most room, over the faint end of
        // its glow, and never off the screen.
        readonly property bool above: root.center.y > root.screenHeight * 0.6
        readonly property real windowLeft: root.center.x - root.width / 2
        x: Math.max(8 - windowLeft, Math.min(root.screenWidth - 8 - width - windowLeft, (root.width - width) / 2))
        y: above ? (root.height - root.sphereSize) / 2 - Theme.scaled(14) - height
            : (root.height + root.sphereSize) / 2 + Theme.scaled(14)
        width: shown || opacity > 0.001 ? captionRow.implicitWidth + Theme.scaled(28) : 0
        height: captionRow.implicitHeight + Theme.scaled(14)
        radius: Math.min(height / 2, Theme.popRadius * 2)
        // Not blurred behind (looknfeel.lua), so nearly solid.
        color: Qt.alpha(Theme.background, Settings.highContrast ? 1 : 0.94)
        border.width: Math.max(1, Theme.surfaceBorderWidth)
        border.color: root.problem ? Theme.redBorder : asks ? Theme.amberBorder
            : Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.popBorder
        opacity: shown ? 1 : 0

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.panelFadeDuration
                easing.type: Easing.OutCubic
            }
        }

        Row {
            id: captionRow
            anchors.centerIn: parent
            spacing: Theme.controlSpacing

            Image {
                id: captionIcon
                anchors.verticalCenter: parent.verticalCenter
                visible: caption.icon !== "" && status !== Image.Error
                width: Theme.scaled(18)
                height: width
                sourceSize: Qt.size(width * Screen.devicePixelRatio, height * Screen.devicePixelRatio)
                source: caption.icon
                asynchronous: true
            }

            Text {
                id: captionLine
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, root.maxCaptionWidth - Theme.scaled(28)
                    - (captionIcon.visible ? captionIcon.width + Theme.controlSpacing : 0)
                    - (actionButton.visible ? actionButton.width + Theme.controlSpacing : 0))
                text: caption.line
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignHCenter
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: root.problem ? Theme.redText : caption.asks ? Theme.amber : Theme.textHi
            }

            // Which of an app's windows it is.
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: caption.detail !== ""
                width: Math.min(implicitWidth, Theme.scaled(220))
                text: caption.detail
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                color: Theme.textLow
            }

            // Copy original, or Open history for words that were not typed.
            Rectangle {
                id: actionButton
                anchors.verticalCenter: parent.verticalCenter
                visible: caption.button !== ""
                width: actionLabel.implicitWidth + Theme.scaled(16)
                height: actionLabel.implicitHeight + Theme.scaled(6)
                radius: height / 2
                color: actionMouse.containsMouse ? Theme.hoverFillStrong : Theme.hoverFill
                Accessible.role: Accessible.Button
                Accessible.name: caption.button

                Text {
                    id: actionLabel
                    anchors.centerIn: parent
                    text: caption.button
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    color: Theme.accentText
                }

                MouseArea {
                    id: actionMouse
                    anchors.fill: parent
                    enabled: root.action !== ""
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.phase === "done")
                            Dictation.copyOriginal();
                        else
                            Dictation.openHistory();
                    }
                }
            }
        }

        OpticalRim {
            anchors.fill: parent
            z: 50
            radius: caption.radius
            trackPointer: false
            rimStrength: 0.9
        }
    }
}
