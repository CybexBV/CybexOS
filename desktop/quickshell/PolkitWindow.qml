pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Services.Polkit
import Quickshell.Wayland
import "Common"
import "Common/PolkitHelpers.js" as PolkitHelpers

PanelWindow {
    id: root

    property string hostScreenName: ""
    readonly property var loadedPrompt: promptLoader.item
    readonly property real shake: loadedPrompt ? loadedPrompt.shake : 0
    readonly property bool active: agent.flow !== null
        && !agent.flow.isCompleted && !agent.flow.isCancelled
    onActiveChanged: NetworkOverlayState.authenticationActive = active

    visible: active
    screen: Screens.byName(hostScreenName) ?? Screens.focused
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-polkit"
    WlrLayershell.keyboardFocus: active ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    function releaseOverlays() {
        if (!active)
            return;
        Launcher.close();
        Popouts.close();
        Session.closeKeys();
    }

    PolkitAgent {
        id: agent
        onFlowChanged: {
            if (!root.active)
                return;
            root.hostScreenName = Screens.focused ? Screens.focused.name : "";
            // Release other exclusive shell surfaces before taking the keyboard.
            root.releaseOverlays();
            // Installing is one request whatever was prepared. An update made
            // ready in a terminal may be newer than what the shell last read.
            if (agent.flow.actionId === PolkitHelpers.REQUEST + "apply")
                Updates.refreshStatus();
        }
    }

    // A global shortcut must not put another exclusive surface in front of
    // the prompt while the user is entering a response.
    Connections {
        target: Launcher
        function onOpenChanged() { if (Launcher.open) root.releaseOverlays(); }
    }
    Connections {
        target: Popouts
        function onOpenChanged() { if (Popouts.open) root.releaseOverlays(); }
    }
    Connections {
        target: Session
        function onKeysOpenChanged() { if (Session.keysOpen) root.releaseOverlays(); }
    }

    // Health checks can inspect registration without exposing identities,
    // actions, cookies or responses. There is deliberately no submit IPC.
    IpcHandler {
        target: "polkit"
        function status(): string {
            return JSON.stringify({registered: agent.isRegistered, active: root.active,
                responseRequired: root.active && agent.flow.isResponseRequired,
                responseFocused: root.active && !!root.loadedPrompt && root.loadedPrompt.responseFocused});
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.scrim
        // An accidental click outside the card must not cancel an app's request.
        MouseArea { anchors.fill: parent }
    }

    RectangularShadow {
        anchors.fill: card
        radius: card.radius
        blur: Theme.scaled(48)
        spread: 0
        offset.y: Theme.scaled(16)
        color: Theme.shadowColor
        transform: Translate { x: root.shake }
    }

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.max(1, Math.min(Theme.scaled(364, Theme.typeScale), root.width - 32))
        height: Math.min(root.height - 32, promptLoader.implicitHeight + Theme.scaled(44))
        radius: Theme.controlPanelRadius
        color: Theme.appSurface
        transform: Translate { x: root.shake }
        border.width: 1
        border.color: Theme.stroke

        Controls.ScrollView {
            anchors.fill: parent
            anchors.margins: Theme.scaled(22)
            contentWidth: availableWidth
            contentHeight: promptLoader.implicitHeight
            clip: true
            Controls.ScrollBar.horizontal.policy: Controls.ScrollBar.AlwaysOff

            Loader {
                id: promptLoader
                width: parent.width
                active: root.active
                asynchronous: false
                focus: true
                // PolkitPrompt requires its flow at creation: a plain source
                // would leave it unset and Qt would refuse to create the prompt.
                function load() {
                    if (active) setSource(Qt.resolvedUrl("PolkitPrompt.qml"), { flow: agent.flow });
                    else source = "";
                }
                onActiveChanged: load()
                Component.onCompleted: load()
                onLoaded: {
                    const loaded = root.loadedPrompt;
                    if (!loaded) return;
                    loaded.flow = Qt.binding(() => agent.flow);
                    loaded.changeKind = Qt.binding(() => Updates.deployment.changeKind || "");
                    loaded.user = Quickshell.env("USER") || "";
                    loaded.width = Qt.binding(() => promptLoader.width);
                }
            }
        }

        OpticalRim {
            anchors.fill: parent
            z: 50
            radius: Theme.controlPanelRadius
        }
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality).
    FocusModalityObserver {}
}
