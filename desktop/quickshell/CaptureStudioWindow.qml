pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Window
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "Capture"
import "Common"
import "Common/CaptureHelpers.js" as CaptureHelpers
import "Popovers"
import "Popovers/Drawer"

// Capture (docs/shell-states.md): the ways to take a picture of the screen,
// to film it and to read from it, the recording that runs, and the newest
// captures. Loaded through LazyLoader in shell.qml, so nothing of it exists
// while it is closed; what it knows is in Common/CaptureStudio.qml.
PanelWindow {
    id: root

    visible: CaptureStudio.open || motion.present
    screen: CaptureStudio.screen ?? Screens.focused
    anchors {
        top: true
        left: true
        right: true
        bottom: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-capture-studio"
    WlrLayershell.keyboardFocus: CaptureStudio.open && !claim.lettingGo
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    KeyboardClaim {
        id: claim
        wanted: CaptureStudio.open
        held: root.contentItem.Window.active
    }

    HyprlandFocusGrab {
        active: CaptureStudio.open
        windows: [root]
        onCleared: CaptureStudio.close()
    }

    readonly property string recorded: {
        const what = Recorder.mode === "screen" ? I18n.tr("the whole screen")
            : Recorder.mode === "window" ? I18n.tr("a window")
            : Recorder.mode === "region" ? I18n.tr("part of the screen") : I18n.tr("the screen");
        return Recorder.webcamRequested ? I18n.format("Recording %1 with you in it, without sound", [what])
            : I18n.format("Recording %1, without sound", [what]);
    }
    readonly property string going: CaptureStudio.said !== "" ? CaptureStudio.said
        : Recorder.active ? recorded
        : I18n.format("Kept in %1", [CaptureHelpers.folderWords(CaptureStudio.folder, Quickshell.env("HOME"))])

    Connections {
        target: CaptureStudio

        function onOpenChanged() {
            if (CaptureStudio.open)
                motion.open();
            else
                motion.close();
        }
    }

    SurfaceMotion {
        id: motion
        mover: mover
        grower: panel
        travel: Theme.popoutTravel
        smallest: Theme.popoutInitialScale
        onPresentChanged: if (!present) CaptureStudio.leaving = false
        Component.onCompleted: {
            rest();
            if (CaptureStudio.open)
                open();
            else
                CaptureStudio.leaving = false;
        }
    }

    FocusScope {
        id: stage
        anchors.fill: parent
        focus: true

        Component.onCompleted: tiles.takeFocus(0)
        Keys.onEscapePressed: CaptureStudio.close()

        MouseArea {
            anchors.fill: parent
            onClicked: CaptureStudio.close()
        }

        Item {
            id: mover
            width: parent.width
            height: parent.height

            RectangularShadow {
                visible: !Theme.glassActive
                anchors.fill: panel
                scale: panel.scale
                radius: panel.radius
                blur: Theme.scaled(24)
                spread: 0
                offset.y: Theme.scaled(6)
                color: Theme.shadowColor
            }

            Rectangle {
                id: panel

                readonly property real side: Theme.scaled(11)

                anchors.centerIn: parent
                width: Math.min(stage.width - Theme.scaled(24), Theme.scaled(562))
                height: content.implicitHeight + side * 2
                radius: Theme.controlPanelRadius
                color: Theme.panelSurface
                border.width: Math.max(1, Theme.surfaceBorderWidth)
                border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke
                Accessible.role: Accessible.Dialog
                Accessible.name: I18n.tr("Capture")

                MouseArea { anchors.fill: parent }

                Column {
                    id: content
                    x: panel.side
                    y: panel.side
                    width: panel.width - panel.side * 2

                    PanelHead {
                        id: head
                        objectName: "captureHead"
                        glyph: "photo_camera"
                        tint: tiles.pictures
                        title: I18n.tr("Capture")
                        detail: root.going
                        onClosed: CaptureStudio.close()

                        HeadButton {
                            id: folder
                            objectName: "captureFolder"
                            glyph: "folder"
                            accessibleName: I18n.tr("Open the folder")
                            onClicked: CaptureStudio.openFolder()
                        }
                    }

                    // The gap under it goes with it.
                    Item {
                        visible: Recorder.active
                        width: parent.width
                        height: recording.implicitHeight + Theme.controlGap

                        RecordingTile {
                            id: recording
                            objectName: "captureRecording"
                            width: parent.width
                        }
                    }

                    CaptureTiles {
                        id: tiles
                        width: parent.width
                        onLeftUp: if (Recorder.active) recording.stopButton.forceActiveFocus(); else folder.forceActiveFocus()
                        onLeftDown: shelf.takeFocus()
                    }

                    CaptureShelf {
                        id: shelf
                        width: parent.width
                        onLeftUp: tiles.takeFocus(3)
                    }
                }

                OpticalRim {
                    anchors.fill: parent
                    z: 50
                    radius: panel.radius
                }
            }
        }
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality).
    FocusModalityObserver {}
}
