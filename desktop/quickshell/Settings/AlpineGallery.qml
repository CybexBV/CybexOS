pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// The mode and wallpaper are paired only for the initial choice. Later
// changes to either one leave the other alone.
Column {
    id: gallery

    property bool wallpaperOnly: false
    readonly property int gap: Theme.scaled(14)
    readonly property int inset: Theme.focusRingWidth + 2
    readonly property bool stacked: width < Theme.scaled(360, Theme.typeScale)
    spacing: Theme.settingsRowSpacing

    PickerRow {
        width: parent.width
        label: I18n.tr("Apply")
        searchAnchor: "alpine-desktop"
        // This chooses what the next click does. It is not a saved preference.
        dirty: false
        resetKeys: []
        current: gallery.wallpaperOnly ? "wall" : "desktop"
        model: [
            { value: "desktop", label: I18n.tr("Full look") },
            { value: "wall", label: I18n.tr("Wallpaper only") }
        ]
        onPicked: value => gallery.wallpaperOnly = value === "wall"
        hintTone: Themes.error ? "error" : "info"
        hint: Themes.error || (gallery.wallpaperOnly
            ? I18n.tr("Choose a picture to use with your current theme.")
            : I18n.tr("Choose a scene to set the wallpaper, colours, glass bar, system icons and compact Control Center."))
    }

    Flow {
        x: gallery.inset
        width: parent.width - 2 * gallery.inset
        spacing: gallery.gap
        topPadding: gallery.inset
        bottomPadding: gallery.inset

        Repeater {
            model: ["lake", "aurora"]

            delegate: Item {
                id: scene
                required property string modelData
                readonly property bool night: modelData === "aurora"
                readonly property string title: gallery.wallpaperOnly
                    ? (night ? I18n.tr("Aurora") : I18n.tr("Alpine lake"))
                    : (night ? I18n.tr("Aurora · Dark") : I18n.tr("Lake · Light"))
                readonly property bool chosen: Settings.wall.startsWith("theme-alpine-" + modelData)
                    && (gallery.wallpaperOnly || (Themes.current.value === "alpine-" + modelData
                        && !Themes.current.modified && Settings.compactControls && Settings.glassEnabled
                        && Settings.iconStyle === "system" && Settings.barStyle === "attached"))
                readonly property color ink: night ? "#242c40" : "#f6f8fc"
                readonly property color accent: night ? "#70afff" : "#2864c7"

                width: gallery.stacked ? parent.width : Math.floor((parent.width - gallery.gap) / 2)
                height: picture.height + Theme.scaled(7) + caption.implicitHeight
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: title
                Accessible.description: scene.chosen ? I18n.tr("Selected") : ""
                Accessible.onPressAction: scene.applyScene()
                Keys.onReturnPressed: applyScene()
                Keys.onEnterPressed: applyScene()
                Keys.onSpacePressed: applyScene()

                function applyScene() {
                    if (!Themes.busy)
                        Themes.applyAlpine(modelData, gallery.wallpaperOnly);
                }

                Rectangle {
                    id: picture
                    width: parent.width
                    height: Math.round(Math.min(width * 0.53, Theme.scaled(174)))
                    radius: Theme.chipRadius
                    color: scene.ink
                    clip: true

                    Image {
                        anchors.fill: parent
                        source: "../assets/alpine/" + scene.modelData + ".jpg"
                        sourceSize.width: 800
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                    }

                    // A miniature desktop in the scene's own colours.
                    Item {
                        anchors.fill: parent
                        opacity: gallery.wallpaperOnly ? 0 : 1
                        Behavior on opacity { NumberAnimation { duration: Theme.chipFadeDuration } }

                        Rectangle {
                            width: parent.width
                            height: Math.round(parent.height * 0.08)
                            color: scene.ink
                            opacity: 0.9
                            Rectangle {
                                x: parent.height
                                anchors.verticalCenter: parent.verticalCenter
                                height: Math.max(2, parent.height * 0.36)
                                width: height * 3
                                radius: height / 2
                                color: scene.accent
                            }
                        }
                        Rectangle {
                            x: parent.width * 0.12
                            y: parent.height * 0.41
                            width: parent.width * 0.45
                            height: parent.height * 0.46
                            color: scene.ink
                            opacity: 0.84
                            radius: Theme.scaled(6)
                        }
                        Rectangle {
                            x: parent.width * 0.24
                            y: parent.height * 0.51
                            width: parent.width * 0.49
                            height: parent.height * 0.55
                            radius: Theme.scaled(6)
                            color: scene.ink
                            Column {
                                x: parent.width * 0.1
                                y: parent.height * 0.18
                                width: parent.width * 0.8
                                spacing: parent.height * 0.10
                                Rectangle { width: parent.width * 0.47; height: picture.height * 0.04; radius: height / 2; color: scene.accent }
                                Rectangle { width: parent.width; height: picture.height * 0.03; radius: height / 2; color: scene.night ? "#c5cde0" : "#404e66" }
                                Rectangle { width: parent.width * 0.75; height: picture.height * 0.03; radius: height / 2; color: scene.night ? "#a0adc6" : "#58657d" }
                            }
                        }
                    }
                    StateLayer {
                        anchors.fill: parent
                        radius: picture.radius
                        hovered: pointer.containsMouse
                        pressed: pointer.pressed
                        pressPoint: Qt.point(pointer.mouseX, pointer.mouseY)
                    }
                    // Mask the square image corners on the software renderer.
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: -Theme.scaled(5)
                        radius: picture.radius + Theme.scaled(6)
                        color: "transparent"
                        border.width: Theme.scaled(6)
                        border.color: Theme.background
                    }
                    Rectangle {
                        anchors.fill: parent
                        color: "transparent"
                        radius: picture.radius
                        border.width: scene.chosen ? 2 : 1
                        border.color: scene.chosen ? Theme.textHi : Theme.hairline
                    }
                    Rectangle {
                        visible: scene.chosen
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Theme.scaled(8)
                        width: Theme.scaled(24)
                        height: width
                        radius: width / 2
                        color: Theme.accent
                        border.color: Theme.background
                        border.width: 2
                        Sym {
                            anchors.centerIn: parent
                            name: "check"
                            size: Theme.scaled(14)
                            color: Theme.textOnAccent
                        }
                    }
                }
                Rectangle {
                    anchors.fill: picture
                    anchors.margins: -gallery.inset
                    color: "transparent"
                    radius: picture.radius + gallery.inset
                    border.width: Theme.focusWidth(scene.activeFocus)
                    border.color: Theme.focusRing
                }
                Text {
                    id: caption
                    anchors.bottom: parent.bottom
                    width: parent.width
                    text: scene.title
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                    font.weight: Theme.weightSemibold
                    color: scene.chosen ? Theme.accentText : Theme.textHi
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                }
                MouseArea {
                    id: pointer
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Themes.busy ? Qt.BusyCursor : Qt.PointingHandCursor
                    onClicked: scene.applyScene()
                }
            }
        }
    }
}
