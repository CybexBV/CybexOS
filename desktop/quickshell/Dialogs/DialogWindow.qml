import QtQuick
import QtQuick.Effects
import QtQuick.Window
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "../Common"

// A dialog over the desktop: one glass card in the middle of the output, with
// everything around it as it was (docs/shell-states.md, "Popovers"). The
// Wi-Fi's code, the speed test, Tailscale, the shortcuts and the password
// change are each a page on one of these.
//
// The layer is as wide as the card, not the whole output: the compositor blurs
// every pixel of a layer behind glass, transparent or not (LauncherWindow.qml).
// It is as high as the output, so a card that grows never resizes it.
PanelWindow {
    id: root

    property bool open: false
    // What a screen reader calls it.
    property string name: ""
    // What the compositor knows its layer by: blur and no animation of its own
    // (desktop/hypr/looknfeel.lua).
    required property string layerName
    // Stays, with the keyboard, when something else is clicked: what is typed
    // here must never land in the window the pointer happens to pass.
    property bool firm: false
    property real cardWidth: Theme.scaled(344)
    // How high what is on it wants to be; it scrolls where that does not fit.
    property real contentHeight: 0
    // Where its top edge is follows from this: for one that shrinks while you
    // type on it, and has to stay under the eye.
    property real steadyHeight: contentHeight
    default property alias content: page.data

    readonly property int padding: Theme.scaled(11)
    // The most its content can be high.
    readonly property real room: Math.max(0, root.outputHeight - Theme.scaled(32) - padding * 2)
    // Anything of it still to be seen.
    readonly property bool present: motion.present
    readonly property bool shown: root.open && !root.away
    // The password box has the keyboard: the dialog makes way for it, and is
    // back as it was once that has been answered.
    readonly property bool away: NetworkOverlayState.authenticationActive

    // Asked to close: a click beside it, or Escape that nothing on it took.
    signal dismissed()
    // Escape goes to what is on it first; true when it took it.
    property var takeBack: () => false

    readonly property real outputWidth: root.screen ? root.screen.width : 0
    readonly property real outputHeight: root.screen ? root.screen.height : 0
    // Around the card: for its shadow without glass, and for buttons' names.
    readonly property int pad: Theme.scaled(24)

    visible: motion.present && !root.away
    anchors {
        top: true
        left: true
    }
    // PanelWindow.margins is a Quickshell group qmllint cannot resolve.
    // qmllint disable unqualified
    margins.left: Math.round((root.outputWidth - root.implicitWidth) / 2)
    // qmllint enable unqualified
    implicitWidth: card.width + root.pad * 2
    implicitHeight: root.outputHeight
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: root.layerName
    // Exclusive first, so the compositor hands the keyboard over without a
    // click; then OnDemand under a focus grab, so a click anywhere else
    // closes it (the launcher's arrangement, LauncherWindow.qml).
    WlrLayershell.keyboardFocus: !root.shown || claim.lettingGo ? WlrKeyboardFocus.None
        : grab.active ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive

    readonly property bool keyboardActive: root.contentItem.Window.active
    property bool grabReady: false
    onKeyboardActiveChanged: if (keyboardActive && root.shown) root.grabReady = true
    onShownChanged: root.grabReady = root.shown && root.keyboardActive

    KeyboardClaim {
        id: claim
        wanted: root.shown
        held: root.keyboardActive
    }

    HyprlandFocusGrab {
        id: grab
        active: root.shown && !root.firm && root.grabReady
        windows: [root]
        onCleared: if (root.shown) root.dismissed()
    }

    // Where the card lands: a region that follows the item is measured in the
    // middle of its flight. Beside it, clicks reach what is under them.
    readonly property Region passThrough: Region {}
    readonly property Region onCard: Region {
        x: card.x
        y: card.y
        width: card.width
        height: card.height
    }
    mask: root.shown ? root.onCard : root.passThrough

    onOpenChanged: root.open ? motion.open() : motion.close()

    SurfaceMotion {
        id: motion
        mover: mover
        grower: grower
        travel: Theme.popoutTravel
        smallest: Theme.popoutInitialScale
        Component.onCompleted: {
            rest();
            if (root.open)
                open();
        }
    }

    // What had the keyboard is in view, also where the card scrolls.
    readonly property Item focused: root.contentItem.Window.activeFocusItem
    onFocusedChanged: {
        if (!scroll.interactive || !root.focused)
            return;
        for (let item = root.focused; item; item = item.parent) {
            if (item === page) {
                const top = root.focused.mapToItem(page, 0, 0).y;
                scroll.contentY = Math.max(0, Math.min(scroll.contentHeight - scroll.height,
                    Math.max(top + root.focused.height + root.padding - scroll.height, Math.min(scroll.contentY, top - root.padding))));
                return;
            }
        }
    }

    FocusScope {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: if (!root.takeBack()) root.dismissed()

        Item {
            id: mover
            width: parent.width
            height: parent.height

            Item {
                id: grower
                anchors.fill: parent

                RectangularShadow {
                    visible: !Theme.glassActive
                    anchors.fill: card
                    radius: card.radius
                    blur: Theme.scaled(18)
                    spread: 0
                    offset.y: Theme.scaled(4)
                    color: Theme.shadowColor
                }

                Rectangle {
                    id: card
                    objectName: "dialogCard"
                    x: root.pad
                    y: Math.round((parent.height - Math.min(root.room, root.steadyHeight)) / 2) - root.padding
                    width: Math.max(1, Math.min(root.cardWidth, root.outputWidth - Theme.scaled(16)))
                    height: Math.min(root.room, root.contentHeight) + root.padding * 2
                    clip: resizing.running
                    radius: Theme.controlPanelRadius
                    color: Theme.panelSurface
                    border.width: Math.max(1, Theme.surfaceBorderWidth)
                    border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke
                    Accessible.role: Accessible.Dialog
                    Accessible.name: root.name

                    Behavior on height {
                        enabled: root.shown && motion.mover.opacity > 0.99
                        NumberAnimation {
                            id: resizing
                            duration: Theme.launcherResizeDuration
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.easeOutCurve
                        }
                    }

                    Flickable {
                        id: scroll
                        anchors.fill: parent
                        anchors.margins: root.padding
                        contentWidth: width
                        contentHeight: root.contentHeight
                        interactive: contentHeight > height + 1
                        clip: interactive
                        boundsBehavior: Flickable.StopAtBounds

                        FocusScope {
                            id: page
                            focus: true
                            width: scroll.width
                            height: Math.max(scroll.height, root.contentHeight)
                        }
                    }

                    ScrollChrome {
                        anchors.fill: scroll
                        target: scroll
                        visible: overflow && !resizing.running
                    }

                    OpticalRim {
                        anchors.fill: parent
                        z: 50
                        radius: card.radius
                    }
                }
            }
        }
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality).
    FocusModalityObserver {}
}
