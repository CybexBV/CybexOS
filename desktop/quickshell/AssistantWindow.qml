pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "Common"
import "Assistant"

// One panel on the active output. Only its rectangle accepts input. The
// service and conversation state outlive the layer, including parked work.
PanelWindow {
    id: root

    readonly property real barInset: Screens.hasBar(Assistant.screen)
        ? Theme.barHeight + Theme.barTopMargin : 0
    readonly property real bottomInset: Theme.scaled(24) + (Settings.position === "bottom" ? barInset : 0)
    readonly property bool covered: Welcome.open && !Welcome.aside

    // One surface at a time: History wins, then another conversation read
    // while a question runs, the working box, the reply and the composer.
    readonly property bool showHistory: Assistant.historyOpen
    readonly property bool readingOther: Assistant.busy && Assistant.composing
        && Assistant.continuing !== "" && Assistant.continuing !== Assistant.busyConversation
    readonly property bool showWorking: Assistant.busy && Assistant.workingOpen
        && !showHistory && !readingOther
    readonly property bool showReply: Assistant.replyOpen && !Assistant.composing && !Assistant.busy
        && !showHistory
    readonly property bool showComposer: Assistant.composing && !showHistory
        && (!Assistant.busy || readingOther)
    // Each box that is not the composer is built when first shown, then kept.
    property bool historyUsed: false
    property bool workingUsed: false
    property bool replyUsed: false
    onShowHistoryChanged: if (showHistory) historyUsed = true
    onShowWorkingChanged: if (showWorking) {
        workingUsed = true;
        Qt.callLater(root.focusPanel);
    }
    onShowReplyChanged: if (showReply) {
        replyUsed = true;
        Qt.callLater(root.focusPanel);
    }
    readonly property bool boxOpen: Assistant.present && !covered && !Assistant.capturing
        && (showComposer || showWorking || showReply || showHistory)

    // The keyboard goes to the box only when it was asked for. Exclusive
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

    // Focus a safe target when a loader first appears or a parked
    // question is restored. Never default to the Install action.
    function focusPanel() {
        if (!keyboardWanted || !boxOpen)
            return;
        if (showReply && replyCard.item)
            (replyCard.item as AssistantReply).focusInput();
        else if (showWorking && working.item)
            (working.item as AssistantWorking).focusInput();
    }

    onBoxOpenChanged: {
        if (!boxOpen)
            root.contentItem.forceActiveFocus();
    }

    screen: Assistant.screen
    visible: root.boxOpen && Assistant.screen !== null
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-assistant"
    WlrLayershell.keyboardFocus: !root.boxOpen ? WlrKeyboardFocus.None
        : root.keyboardWanted && !grab.active ? WlrKeyboardFocus.Exclusive
        : WlrKeyboardFocus.OnDemand

    mask: Region { item: dock }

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

    Binding {
        target: Assistant
        property: "panelArea"
        value: root.visible ? Qt.rect(dock.x, dock.y, dock.width, dock.height) : null
    }

    Item {
        id: dock
        objectName: "assistantPanel"
        readonly property Item current: root.showHistory ? history
            : root.showWorking ? working
            : root.showReply ? replyCard : root.showComposer ? composer : null
        readonly property real room: Math.max(0, root.height - root.bottomInset - Theme.scaled(16)
            - (Settings.position === "top" ? root.barInset : 0))
        width: Math.max(0, Math.min(Theme.scaled(470), root.width - Theme.scaled(32)))
        height: current ? current.height : 0
        x: Math.round((root.width - width) / 2)
        y: Math.max(0, root.height - height - root.bottomInset)
        visible: root.boxOpen

        property real reveal: 1.0
        opacity: reveal
        scale: Theme.reducedMotion ? 1.0 : 0.965 + 0.035 * reveal
        transformOrigin: Item.Bottom
        transform: Translate {
            y: Theme.reducedMotion ? 0 : (1.0 - dock.reveal) * Theme.scaled(14)
        }

        NumberAnimation {
            id: revealAnim
            target: dock
            property: "reveal"
            from: 0.0
            to: 1.0
            duration: Theme.popoutOpenDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.popoutEnterCurve
        }

        Connections {
            target: root
            function onBoxOpenChanged() {
                if (root.boxOpen && !Theme.reducedMotion) {
                    dock.reveal = 0.0;
                    revealAnim.restart();
                } else {
                    revealAnim.stop();
                    dock.reveal = 1.0;
                }
            }
        }

        Keys.onEscapePressed: Assistant.hide()

        AssistantComposer {
            id: composer
            width: parent.width
            visible: root.showComposer
            room: dock.room
        }

        // History, the working box and the reply are built the first
        // time they are shown and kept from then on: opening the box the
        // first time builds the composer alone, and opening it again
        // builds nothing. Hidden, they run no animation or timer.
        Loader {
            id: history
            width: parent.width
            active: root.historyUsed || root.showHistory
            visible: root.showHistory
            sourceComponent: AssistantHistory {
                width: dock.width
                visible: root.showHistory
                room: dock.room
            }
        }

        Loader {
            id: working
            width: parent.width
            active: root.workingUsed || root.showWorking
            visible: root.showWorking
            sourceComponent: AssistantWorking {
                width: dock.width
                visible: root.showWorking
                room: dock.room
            }
        }

        Loader {
            id: replyCard
            width: parent.width
            active: root.replyUsed || root.showReply
            visible: root.showReply
            sourceComponent: AssistantReply {
                width: dock.width
                visible: root.showReply
                room: dock.room
            }
        }
    }

    FocusModalityObserver {}
}
