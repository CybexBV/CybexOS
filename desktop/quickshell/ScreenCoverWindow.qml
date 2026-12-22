pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Wayland
import "Common"

// One output's part of the screen cover (Common/ScreenCover.qml says what it
// is for). It is above everything but the lock screen, and takes no input
// except while it is black, where it hides the pointer and there is nothing
// left to click.
PanelWindow {
    id: root

    required property var modelData

    visible: ScreenCover.needed
    screen: modelData.screen
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-cover"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    readonly property Region passThrough: Region {}
    mask: ScreenCover.black ? null : passThrough

    // Nothing goes behind the picture: were it ever to come out empty, the
    // screen would change without a fade, and not go black.
    ScreencopyView {
        id: still

        // Frames swapped with a picture in them. Hyprland can answer the
        // first request, made in the middle of a frame, with an empty one,
        // so it is asked again until a later one is known to be on screen.
        property int frames: 0
        readonly property int enough: 3
        readonly property bool taking: ScreenCover.stillPhase === "taking"

        anchors.fill: parent
        captureSource: ScreenCover.stillPhase !== "" ? root.screen : null
        live: taking
        paintCursor: false
        opacity: ScreenCover.stillLevel
        onCaptureSourceChanged: frames = 0
        onHasContentChanged: next()

        function next() {
            if (hasContent && taking && still.Window.window)
                still.Window.window.update();
        }

        Connections {
            target: still.Window.window
            enabled: still.hasContent && still.taking && still.frames < still.enough
            function onFrameSwapped() {
                still.frames++;
                if (still.frames === still.enough)
                    ScreenCover.stillShown();
                else
                    still.next();
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: opacity > 0
        color: "black"
        opacity: Math.max(ScreenCover.dimLevel * 0.58, ScreenCover.blackLevel)
    }

    MouseArea {
        anchors.fill: parent
        enabled: ScreenCover.black
        visible: enabled
        acceptedButtons: Qt.AllButtons
        cursorShape: Qt.BlankCursor
    }
}
