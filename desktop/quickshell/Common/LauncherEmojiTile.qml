import QtQuick

// One emoji in the launcher's grid. It grows a little when it is the one.
Item {
    id: root

    property var entry: null
    property bool selected: false

    Text {
        anchors.centerIn: parent
        text: root.entry ? root.entry.value || "" : ""
        textFormat: Text.PlainText
        font.pixelSize: Theme.emojiMedium
        // Noto's pictures are bitmaps; drawn as such they stay sharp.
        renderType: Text.NativeRendering
        scale: root.selected ? 1.14 : 1

        Behavior on scale {
            enabled: !Theme.reducedMotion
            NumberAnimation { duration: Theme.quick; easing.type: Easing.OutCubic }
        }
    }
}
