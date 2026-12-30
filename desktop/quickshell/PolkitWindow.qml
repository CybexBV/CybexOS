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

    // Keep the exclusive surface and the agent here, including over a
    // fullscreen app or an auto-hidden bar. Only the outline moves.
    readonly property bool island: Island.active
    readonly property bool bottom: Settings.position === "bottom"
    readonly property bool granted: agent.flow !== null && agent.flow.isCompleted
        && agent.flow.isSuccessful && !agent.flow.isCancelled
    onGrantedChanged: if (granted && island) approval.restart()
    onIslandChanged: approval.stop()
    Timer { id: approval; interval: Theme.sweep }

    visible: active || approval.running
    Binding {
        target: Island
        property: "authenticationScreen"
        value: root.visible && root.island && root.screen ? root.screen.name : ""
    }
    screen: Screens.byName(hostScreenName) ?? Screens.focused
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-polkit"
    WlrLayershell.keyboardFocus: active ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    // The brief confirmation is display only. Return clicks as well as
    // keystrokes to the application as soon as the conversation ends.
    mask: Region { item: veil }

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
            approval.stop();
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
        id: veil
        width: root.active ? parent.width : 0
        height: parent.height
        color: root.island && !Settings.highContrast ? Qt.alpha(Theme.scrim, 0.24) : Theme.scrim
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
        transform: Translate { x: root.island ? 0 : root.shake }
    }

    Item {
        id: card
        readonly property real radius: root.island ? Theme.px(24) : Theme.popRadius
        readonly property real padding: root.island ? Theme.px(20) : Theme.scaled(22)
        readonly property real inset: root.island ? Theme.px(14) : padding
        readonly property real fullWidth: Math.max(1, Math.min(root.width - 32,
            root.island ? Theme.type(434) : Theme.scaled(364, Theme.typeScale)))
        readonly property real fullHeight: Math.max(1, Math.min(root.height - 32,
            promptLoader.implicitHeight + 2 * inset))
        anchors.horizontalCenter: parent.horizontalCenter
        y: !root.island ? (parent.height - height) / 2 : root.bottom ? parent.height - height : 0
        width: !root.island || root.active ? fullWidth : approval.running
            ? Math.min(fullWidth, approved.implicitWidth + 2 * padding) : Theme.type(175)
        height: !root.island || root.active ? fullHeight : approval.running ? Theme.px(54) : Theme.barHeight
        transform: Translate { x: root.island ? 0 : root.shake }

        Behavior on width {
            enabled: root.island && !Theme.reducedMotion
            NumberAnimation { duration: Theme.calm; easing.type: Easing.OutQuint }
        }
        Behavior on height {
            enabled: root.island && !Theme.reducedMotion
            NumberAnimation { duration: Theme.calm; easing.type: Easing.OutQuint }
        }

        Rectangle {
            visible: !root.island
            anchors.fill: parent
            radius: card.radius
            color: Theme.appSurface
            border.width: 1
            border.color: Theme.stroke
        }

        IslandOutline {
            visible: root.island
            anchors.fill: parent
            bottomEdge: root.bottom
            corner: card.radius
            header: 0
            surface: Theme.popoutBg
        }

        Row {
            id: approved
            anchors.centerIn: parent
            visible: approval.running && !root.active
            spacing: Theme.px(12)
            Accessible.role: Accessible.StaticText
            Accessible.name: approvalText.text
            Sym {
                anchors.verticalCenter: parent.verticalCenter
                name: "lock_open"
                color: Theme.ok
                size: Theme.type(23)
            }
            Text {
                id: approvalText
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.tr("Approved")
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.subtitle
                font.weight: Theme.weightSemibold
            }
            Sym {
                anchors.verticalCenter: parent.verticalCenter
                name: "check_circle"
                color: Theme.ok
                size: Theme.type(23)
                scale: approved.visible ? 1 : 0
                Behavior on scale {
                    enabled: !Theme.reducedMotion
                    NumberAnimation { duration: Theme.calm; easing.type: Easing.OutBack }
                }
            }
        }

        Controls.ScrollView {
            visible: root.active
            anchors.centerIn: parent
            width: Math.max(1, Math.min(card.fullWidth, card.width) - 2 * card.padding)
            height: Math.max(1, card.height - 2 * card.inset)
            contentWidth: availableWidth
            contentHeight: promptLoader.implicitHeight
            clip: true
            Controls.ScrollBar.horizontal.policy: Controls.ScrollBar.AlwaysOff

            Loader {
                id: promptLoader
                // Lay out at the final width throughout the reveal.
                width: Math.max(1, card.fullWidth - 2 * card.padding)
                x: (parent.width - width) / 2
                active: root.active
                asynchronous: false
                focus: true
                // PolkitPrompt requires its flow at creation: a plain source
                // would leave it unset and Qt would refuse to create the prompt.
                function load() {
                    if (active) setSource(Qt.resolvedUrl("PolkitPrompt.qml"), {
                        flow: agent.flow, island: Qt.binding(() => root.island)
                    });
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
            visible: !root.island
            anchors.fill: parent
            z: 50
            radius: Theme.popRadius
        }
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality).
    FocusModalityObserver {}
}
