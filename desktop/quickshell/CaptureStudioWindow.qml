pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import "Common"

// Unified Optical Capture Studio HUD: one glass command bar uniting
// screenshots (region/window/screen/scroll via omasnap), screen recording
// (with optional webcam bubble & active timer/stop controls), OCR/QR scan,
// colour picker, and a live recent-captures shelf. Loaded lazily via
// LazyLoader in shell.qml so zero processes or images exist while closed.
PanelWindow {
    id: root

    property real presence: CaptureStudio.open ? 1 : 0
    Behavior on presence {
        NumberAnimation {
            duration: CaptureStudio.open ? Theme.popoutFadeInDuration : Theme.popoutFadeOutDuration
            easing.type: Easing.OutCubic
        }
    }

    visible: CaptureStudio.open || presence > 0.001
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
    WlrLayershell.keyboardFocus: CaptureStudio.open
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    HyprlandFocusGrab {
        active: CaptureStudio.open
        windows: [root]
        onCleared: CaptureStudio.close()
    }

    property var recentItems: []
    property string encoderName: ""
    property string screenshotsDir: ""

    // The shelf scan and the encoder probe run as two processes: the scan
    // takes milliseconds, while screen-record's first encoder probe (vainfo,
    // ffmpeg) takes hundreds, so the thumbnails never wait for it. The probe's
    // answer is cached for the boot by recent-captures.py.
    function refreshRecent() {
        if (!scanProc.running) {
            scanProc.buf = "";
            scanProc.command = ["python3", "-B", Quickshell.shellPath("scripts/recent-captures.py"), "--no-encoder"];
            scanProc.running = true;
        }
        if (!encoderProc.running) {
            encoderProc.buf = "";
            encoderProc.command = ["python3", "-B", Quickshell.shellPath("scripts/recent-captures.py"), "--encoder-only"];
            encoderProc.running = true;
        }
    }

    onVisibleChanged: if (visible) refreshRecent()
    Component.onCompleted: if (visible) refreshRecent()

    Process {
        id: scanProc
        property string buf: ""
        stdout: SplitParser { onRead: line => { scanProc.buf += line; } }
        onRunningChanged: {
            if (running)
                return;
            try {
                const data = JSON.parse(buf);
                root.recentItems = (Array.isArray(data.items) || data.items instanceof Array) ? data.items : [];
                root.screenshotsDir = String(data.screenshotsDir || "");
            } catch (e) {}
        }
    }

    Process {
        id: encoderProc
        property string buf: ""
        stdout: SplitParser { onRead: line => { encoderProc.buf += line; } }
        onRunningChanged: {
            if (running)
                return;
            try {
                const data = JSON.parse(buf);
                root.encoderName = String(data.encoder || "");
            } catch (e) {}
        }
    }

    readonly property var tools: [
        {
            glyph: "photo_camera",
            label: I18n.tr("Region or window"),
            shortcut: "Print",
            argv: ["screenshot", "region"]
        },
        {
            glyph: "monitor",
            label: I18n.tr("Whole screen"),
            shortcut: "Shift+Print",
            argv: ["screenshot", "fullscreen"]
        },
        {
            glyph: "expand_more",
            label: I18n.tr("Scrolling"),
            shortcut: "Alt+Print",
            argv: ["screenshot", "scroll"]
        },
        {
            glyph: "videocam",
            label: I18n.tr("Record screen"),
            shortcut: "Super+Shift+`",
            argv: ["screen-record"]
        },
        {
            glyph: "radio_button_checked",
            label: I18n.tr("Record + webcam"),
            shortcut: "",
            argv: ["screen-record", "--webcam"]
        },
        {
            glyph: "document_scanner",
            label: I18n.tr("Text or QR"),
            shortcut: "Super+Shift+O",
            argv: ["screen-ocr"]
        },
        {
            glyph: "palette",
            label: I18n.tr("Pick colour"),
            shortcut: "Super+Shift+C",
            argv: ["color-picker"]
        }
    ]

    Item {
        id: stage
        anchors.fill: parent
        opacity: root.presence
        focus: true

        Component.onCompleted: forceActiveFocus()

        Keys.onEscapePressed: CaptureStudio.close()

        MouseArea {
            anchors.fill: parent
            onClicked: CaptureStudio.close()
        }

        RectangularShadow {
            visible: !Theme.glassActive
            anchors.fill: panel
            radius: panel.radius
            blur: Theme.scaled(24)
            spread: 0
            offset.y: Theme.scaled(6)
            color: Theme.shadowColor
        }

        Rectangle {
            id: panel
            anchors.centerIn: parent
            width: Math.min(stage.width - Theme.scaled(48), Theme.scaled(580))
            height: contentCol.implicitHeight + Theme.scaled(28)
            radius: Theme.panelRadius + 2
            color: Theme.panelSurface
            border.width: Math.max(1, Theme.surfaceBorderWidth)
            border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke
            scale: 0.96 + 0.04 * root.presence

            MouseArea { anchors.fill: parent }

            Column {
                id: contentCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Theme.scaled(14)
                spacing: Theme.scaled(12)

                // Header row
                Item {
                    width: parent.width
                    height: Theme.scaled(26)

                    Row {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.scaled(8)

                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "photo_camera"
                            size: Theme.iconMedium
                            color: Theme.accentText
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.tr("Capture Studio")
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.section
                            font.weight: Theme.weightSemibold
                            color: Theme.textHi
                        }

                        Rectangle {
                            visible: root.encoderName !== ""
                            anchors.verticalCenter: parent.verticalCenter
                            height: Theme.scaled(20)
                            width: encLabel.implicitWidth + Theme.scaled(10)
                            radius: height / 2
                            color: Theme.chip

                            Text {
                                id: encLabel
                                anchors.centerIn: parent
                                text: root.encoderName
                                font.family: Theme.fontNumeric
                                font.pixelSize: Theme.typography.metadata
                                color: Theme.textMid
                            }
                        }
                    }

                    Rectangle {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.scaled(26)
                        height: Theme.scaled(26)
                        radius: Theme.chipRadius
                        color: closeBtnMouse.containsMouse ? Theme.chipHover : "transparent"

                        Sym {
                            anchors.centerIn: parent
                            name: "close"
                            size: Theme.iconSmall
                            color: closeBtnMouse.containsMouse ? Theme.textHi : Theme.textMid
                        }

                        MouseArea {
                            id: closeBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: CaptureStudio.close()
                        }
                    }
                }

                // Live recording banner when recording is running
                Rectangle {
                    visible: Recorder.active
                    width: parent.width
                    height: Theme.scaled(42)
                    radius: Theme.rowRadius
                    color: Theme.redBgSoft
                    border.width: 1
                    border.color: Theme.redBorder

                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.scaled(12)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.scaled(8)

                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "radio_button_checked"
                            size: Theme.iconMedium
                            color: Theme.redText
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.format("Recording · %1", [Recorder.elapsedLabel])
                            font.family: Theme.fontNumeric
                            font.pixelSize: Theme.typography.control
                            font.weight: Theme.weightSemibold
                            font.features: Theme.tabularNumberFeatures
                            color: Theme.textHi
                        }
                    }

                    Rectangle {
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.scaled(8)
                        anchors.verticalCenter: parent.verticalCenter
                        height: Theme.scaled(28)
                        width: stopRecText.implicitWidth + Theme.scaled(16)
                        radius: Theme.chipRadius
                        color: Theme.red

                        Text {
                            id: stopRecText
                            anchors.centerIn: parent
                            text: I18n.tr("Stop recording")
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                            color: Theme.accentFg
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: CaptureStudio.runCapture(["screen-record"])
                        }
                    }
                }

                // Unified capture mode grid
                Flow {
                    id: toolGrid
                    width: parent.width
                    spacing: Theme.scaled(8)
                    readonly property real tileW: Math.floor((width - spacing * 3) / 4)

                    Repeater {
                        model: root.tools

                        delegate: Rectangle {
                            id: toolTile
                            required property var modelData
                            width: toolGrid.tileW
                            height: Theme.scaled(68)
                            radius: Theme.rowRadius + 2
                            color: toolMouse.containsMouse ? Theme.chipHover : Theme.chip
                            border.width: toolMouse.containsMouse ? 1 : Theme.cardEdgeWidth
                            border.color: toolMouse.containsMouse ? Theme.accent : Theme.cardEdge
                            scale: toolMouse.pressed && !Theme.reducedMotion ? 0.97 : 1.0

                            Behavior on scale {
                                NumberAnimation { duration: Theme.pressDuration; easing.type: Easing.OutCubic }
                            }

                            Column {
                                anchors.centerIn: parent
                                width: parent.width - Theme.scaled(12)
                                spacing: Theme.scaled(4)

                                Sym {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    name: toolTile.modelData.glyph
                                    size: Theme.iconLarge
                                    color: toolMouse.containsMouse ? Theme.accentText : Theme.textHi
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    text: toolTile.modelData.label
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.metadata
                                    font.weight: Theme.weightMedium
                                    color: Theme.textHi
                                    elide: Text.ElideRight
                                }

                                Text {
                                    visible: toolTile.modelData.shortcut !== ""
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: toolTile.modelData.shortcut
                                    font.family: Theme.fontNumeric
                                    font.pixelSize: Theme.typography.metadata
                                    color: Theme.textDim
                                }
                            }

                            MouseArea {
                                id: toolMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: CaptureStudio.runCapture(toolTile.modelData.argv)
                            }
                        }
                    }
                }

                // Recent captures strip
                Column {
                    visible: root.recentItems.length > 0
                    width: parent.width
                    spacing: Theme.scaled(6)

                    Item {
                        width: parent.width
                        height: Theme.scaled(18)

                        Text {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.tr("Recent captures")
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                            color: Theme.textMid
                        }

                        Text {
                            visible: root.screenshotsDir !== ""
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.tr("Open folder")
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightMedium
                            color: Theme.accentText

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: CaptureStudio.runCapture(["xdg-open", root.screenshotsDir])
                            }
                        }
                    }

                    Row {
                        id: shotRow
                        width: parent.width
                        spacing: Theme.scaled(8)
                        readonly property real shotW: Math.floor((width - spacing * 4) / 5)

                        Repeater {
                            model: root.recentItems

                            delegate: Rectangle {
                                id: shotCard
                                required property var modelData
                                width: shotRow.shotW
                                height: Theme.scaled(68)
                                radius: Theme.rowRadius
                                color: Theme.chip
                                border.width: shotMouse.containsMouse ? 1 : Theme.cardEdgeWidth
                                border.color: shotMouse.containsMouse ? Theme.accent : Theme.cardEdge
                                clip: true

                                Image {
                                    visible: shotCard.modelData.kind === "image"
                                    anchors.fill: parent
                                    source: shotCard.modelData.kind === "image" ? shotCard.modelData.url : ""
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    sourceSize.width: 240
                                    sourceSize.height: 160
                                }

                                Sym {
                                    visible: shotCard.modelData.kind === "video"
                                    anchors.centerIn: parent
                                    name: "videocam"
                                    size: Theme.iconLarge
                                    color: Theme.textMid
                                }

                                Rectangle {
                                    visible: shotMouse.containsMouse
                                    anchors.fill: parent
                                    color: Qt.rgba(0.08, 0.08, 0.08, 0.62)

                                    Text {
                                        anchors.centerIn: parent
                                        text: shotCard.modelData.kind === "image"
                                            ? I18n.tr("Annotate") : I18n.tr("Play")
                                        font.family: Theme.fontMenu
                                        font.pixelSize: Theme.typography.metadata
                                        font.weight: Theme.weightSemibold
                                        color: "#f2f0ea"
                                    }
                                }

                                MouseArea {
                                    id: shotMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: CaptureStudio.runCapture(
                                        shotCard.modelData.kind === "image"
                                            ? ["omasnap", shotCard.modelData.path]
                                            : ["xdg-open", shotCard.modelData.path])
                                }
                            }
                        }
                    }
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
