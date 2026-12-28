pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers

// Apps worth a look, one at a time, each on its own colour (Helpers.cover):
// what it is, Add, and its page. It turns by itself only while Software is
// open, the pointer and focus are elsewhere and motion is on.
FocusScope {
    id: root

    property var apps: []
    property int current: 0
    readonly property int count: apps.length
    readonly property real inset: Theme.scaled(19)

    // As tall as a slide with two lines about its app, so turning one never
    // moves the page.
    implicitHeight: Math.ceil(inset * 2 + small.height + big.height + line.height * 2 + Theme.scaled(16 + 26))
    activeFocusOnTab: true
    Accessible.role: Accessible.Grouping
    Accessible.name: I18n.tr("Worth a look")

    function step(delta) {
        if (count > 0)
            current = (current + delta + count) % count;
    }
    onCountChanged: current = Math.min(current, Math.max(0, count - 1))

    Keys.onLeftPressed: step(-1)
    Keys.onRightPressed: step(1)

    FontMetrics {
        id: small
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
    }
    FontMetrics {
        id: big
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.display
    }
    FontMetrics {
        id: line
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
    }

    HoverHandler { id: hover }
    Timer {
        interval: 8000
        repeat: true
        running: Software.open && root.visible && root.count > 1 && !hover.hovered
            && !root.activeFocus && !Theme.reducedMotion
        onTriggered: root.step(1)
    }

    Repeater {
        model: root.apps
        delegate: Rectangle {
            id: slide
            required property var modelData
            required property int index
            readonly property bool active: index === root.current
            readonly property string base: Helpers.cover(modelData, Software.category(modelData))

            anchors.fill: parent
            radius: Theme.controlCardRadius
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: slide.base }
                GradientStop { position: 1; color: Helpers.mix(slide.base, "#0a0f1c", 0.42) }
            }
            opacity: active ? 1 : 0
            visible: opacity > 0
            enabled: active
            Behavior on opacity {
                NumberAnimation { duration: Theme.surfaceDuration; easing.type: Easing.OutCubic }
            }

            AppIcon {
                id: art
                app: slide.modelData
                size: Theme.scaled(101)
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(29)
                anchors.verticalCenter: parent.verticalCenter
                layer.enabled: slide.visible && GraphicsInfo.api !== GraphicsInfo.Software
                layer.effect: MultiEffect {
                    autoPaddingEnabled: true
                    shadowEnabled: true
                    shadowColor: Qt.rgba(0, 0, 0, 0.4)
                    shadowBlur: 0.8
                    shadowVerticalOffset: Theme.scaled(8)
                }
            }

            Column {
                x: root.inset
                y: Theme.scaled(17)
                width: Math.min(Theme.scaled(330), art.x - x - Theme.scaled(14))
                spacing: Theme.scaled(2)
                Text {
                    text: I18n.tr("Worth a look")
                    textFormat: Text.PlainText
                    color: Qt.rgba(1, 1, 1, 0.84)
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                }
                Text {
                    width: parent.width
                    text: slide.modelData.name || ""
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: "#ffffff"
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.display
                    font.weight: Theme.weightSemibold
                    font.letterSpacing: -0.5
                }
                Text {
                    width: parent.width
                    text: slide.modelData.summary || ""
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    color: Qt.rgba(1, 1, 1, 0.92)
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                }
            }
            Row {
                x: root.inset
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Theme.scaled(17)
                spacing: Theme.controlGap
                AppAction {
                    objectName: slide.active ? "softwareHeroAdd" : ""
                    app: slide.modelData
                    onCover: true
                    leads: true
                }
                SoftwareButton {
                    objectName: slide.active ? "softwareHeroDetails" : ""
                    onCover: true
                    text: I18n.tr("Have a look")
                    accessibleName: I18n.format("Have a look at %1", [slide.modelData.name || ""])
                    onTriggered: Software.openApp(slide.modelData.id)
                }
            }
        }
    }

    Row {
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(14)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(12)
        spacing: Theme.scaled(4)
        visible: root.count > 1
        Repeater {
            model: root.count
            delegate: Rectangle {
                id: dot
                required property int index
                readonly property bool on: index === root.current
                width: Theme.scaled(on ? 17 : 6)
                height: Theme.scaled(6)
                radius: height / 2
                color: Qt.rgba(1, 1, 1, on ? 1 : 0.4)
                Behavior on width {
                    NumberAnimation { duration: Theme.chipFadeDuration }
                }
                Accessible.role: Accessible.RadioButton
                Accessible.checked: on
                Accessible.name: (root.apps[index] || {}).name || ""
                Accessible.onPressAction: root.current = dot.index
                MouseArea {
                    anchors.fill: parent
                    anchors.leftMargin: -Theme.scaled(2)
                    anchors.rightMargin: -Theme.scaled(2)
                    anchors.topMargin: -Theme.scaled(13)
                    anchors.bottomMargin: -Theme.scaled(12)
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.current = dot.index
                }
            }
        }
    }

    // The keyboard ring, for keyboard modality only.
    Rectangle {
        anchors.fill: parent
        visible: border.width > 0
        color: "transparent"
        radius: Theme.controlCardRadius
        border.width: Theme.focusWidth(root.activeFocus)
        border.color: "#ffffff"
    }
}
