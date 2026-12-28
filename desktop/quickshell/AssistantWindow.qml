pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "Common"
import "Assistant"

// Ask Cybex's panel at the bottom centre of the active output
// (Assistant/AssistantPanel.qml). Only its rectangle accepts input. The
// service and conversation state outlive the layer, including parked work.
//
// The layer is as wide as the panel and as high as it may get, not the whole
// output: the compositor blurs every pixel of a layer behind glass,
// transparent or not (LauncherWindow.qml). The room above a short panel is
// what it flies through on its way to and from the menubar's clock.
PanelWindow {
    id: root

    readonly property real outputWidth: root.screen ? root.screen.width : 0
    readonly property real outputHeight: root.screen ? root.screen.height : 0
    readonly property real barInset: Screens.hasBar(Assistant.screen)
        ? Theme.barHeight + Theme.barTopMargin : 0
    readonly property real bottomInset: Theme.scaled(18) + (Settings.position === "bottom" ? barInset : 0)
    readonly property real room: Math.max(0, root.outputHeight - root.bottomInset - Theme.scaled(16)
        - (Settings.position === "top" ? root.barInset : 0))
    // Around the panel: for its shadow without glass, and for buttons' names.
    readonly property int pad: Theme.scaled(24)
    readonly property bool covered: Welcome.open && !Welcome.aside

    // One view at a time: the list of conversations wins, then another
    // conversation read while a question runs, the work, the answer and the
    // new question.
    readonly property bool showHistory: Assistant.historyOpen
    readonly property bool readingOther: Assistant.busy && Assistant.composing
        && Assistant.continuing !== "" && Assistant.continuing !== Assistant.busyConversation
    readonly property bool showWorking: (Assistant.busy || Assistant.asking !== "") && Assistant.workingOpen
        && !showHistory && !readingOther
    readonly property bool showReply: Assistant.replyOpen && !Assistant.composing && !Assistant.busy
        && !showHistory && !showWorking
    readonly property bool showComposer: Assistant.composing && !showHistory && !showWorking
        && (!Assistant.busy || readingOther)
    readonly property string view: showHistory ? "history" : showWorking ? "work" : showReply ? "reply"
        : !showComposer ? "" : Assistant.connected && Assistant.setupRequired ? "setup"
        : Assistant.listening || Assistant.transcribing ? "talk"
        : Assistant.continuing !== "" ? "thread" : "start"
    readonly property bool boxOpen: Assistant.present && !covered && !Assistant.capturing
        && (showComposer || showWorking || showReply || showHistory)

    // The keyboard goes to the panel only when it was asked for. Exclusive
    // first, so the compositor hands it over without a click; then OnDemand
    // under a focus grab, so a click anywhere else takes it back (the
    // launcher's arrangement, LauncherWindow.qml).
    readonly property bool keyboardWanted: Assistant.focusRequested && !covered
        && (showComposer || showHistory || showWorking || showReply)
    readonly property bool keyboardActive: root.contentItem.Window.active
    property bool grabReady: false
    onKeyboardActiveChanged: {
        if (keyboardActive && keyboardWanted)
            grabReady = true;
    }
    onKeyboardWantedChanged: {
        if (keyboardWanted)
            Qt.callLater(root.focusPanel);
        if (!keyboardWanted)
            grabReady = false;
        else if (keyboardActive)
            grabReady = true;
    }
    onShowWorkingChanged: if (showWorking) Qt.callLater(root.focusPanel)
    onShowReplyChanged: if (showReply) Qt.callLater(root.focusPanel)

    // To the line, or to the panel itself while a decision waits: never to
    // the Install action.
    function focusPanel() {
        if (keyboardWanted && boxOpen)
            panel.takeFocus();
    }

    // ---- coming and going ------------------------------------------------------------
    // Closed or minimised, it flies up to the clock, where its work goes on,
    // and comes back from there. Out of sight for another reason (another
    // workspace, a screenshot being taken, the welcome guide), it is gone at
    // once and there again at once.
    property bool hushed: false
    onBoxOpenChanged: {
        // An answer takes the working view's place a moment after it goes.
        Qt.callLater(root.settle);
    }

    function settle() {
        if (root.boxOpen) {
            if (root.hushed)
                motion.place();
            else
                motion.open();
            root.hushed = false;
        } else if (Assistant.shown || Assistant.capturing || root.covered) {
            root.hushed = true;
            motion.rest();
        } else {
            motion.close();
        }
    }

    screen: Assistant.screen
    // Only `settle` lets it go: one view giving way to another leaves none for
    // an instant, and a layer taken away in the middle of its flight would
    // come back unseen.
    visible: (root.boxOpen || motion.present) && Assistant.screen !== null
    anchors {
        bottom: true
        left: true
    }
    // PanelWindow.margins is a Quickshell group qmllint cannot resolve.
    // qmllint disable unqualified
    margins {
        bottom: root.bottomInset - root.pad
        left: Math.round((root.outputWidth - root.implicitWidth) / 2)
    }
    // qmllint enable unqualified
    implicitWidth: panel.width + root.pad * 2
    implicitHeight: Math.min(root.room, Theme.scaled(720)) + root.pad * 2
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-assistant"
    WlrLayershell.keyboardFocus: !root.boxOpen ? WlrKeyboardFocus.None
        : root.keyboardWanted && !grab.active ? WlrKeyboardFocus.Exclusive
        : WlrKeyboardFocus.OnDemand

    readonly property Region passThrough: Region {}
    // Where it lands: a region that follows the item is measured once, in the
    // middle of the flight, and knows nothing of what moves around the item.
    readonly property Region onPanel: Region {
        x: panel.x
        y: panel.y
        width: panel.width
        height: panel.height
    }
    mask: root.boxOpen ? root.onPanel : root.passThrough

    HyprlandFocusGrab {
        id: grab
        active: root.keyboardWanted && root.grabReady && root.visible
        windows: [root]
        onCleared: {
            root.grabReady = false;
            if (root.visible && Assistant.focusRequested)
                Assistant.focusLost();
        }
    }

    // Where it ends up on the output, so toasts step aside once and not on
    // every frame it grows.
    Binding {
        target: Assistant
        property: "panelArea"
        value: root.boxOpen && root.visible ? Qt.rect(Math.round((root.outputWidth - panel.width) / 2),
            root.outputHeight - root.bottomInset - panel.fullHeight, panel.width, panel.fullHeight) : null
    }

    SurfaceMotion {
        id: motion
        mover: mover
        grower: grower
        // Half its size, its top at the top of the layer.
        travel: Theme.reducedMotion ? 0 : -Math.max(0, root.height - root.pad * 2 - panel.fullHeight / 2)
        smallest: Theme.reducedMotion ? 1 : 0.5
        openLength: Theme.overviewDuration
        closeLength: Theme.overviewDuration
        fadeInLength: Theme.overviewFadeDuration
        fadeOutLength: Theme.reducedMotion ? Theme.quick : Theme.steady
        enterCurve: Theme.easeOutCurve
        exitCurve: Theme.easeOutCurve
        Component.onCompleted: {
            rest();
            root.settle();
        }
    }

    Item {
        id: mover
        width: parent.width
        height: parent.height

        Item {
            id: grower
            anchors.fill: parent
            transformOrigin: Item.Bottom

            AssistantPanel {
                id: panel
                focus: true
                x: root.pad
                y: grower.height - root.pad - height
                width: Math.max(0, Math.min(Theme.scaled(508), root.outputWidth - Theme.scaled(16)))
                room: root.implicitHeight - root.pad * 2
                view: root.boxOpen ? root.view : ""
            }
        }
    }

    FocusModalityObserver {}
}
