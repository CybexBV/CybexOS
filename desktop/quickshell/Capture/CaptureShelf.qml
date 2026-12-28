pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// The five newest captures. Their places are there before they have been
// found, so nothing below the tiles jumps when they are.
Column {
    id: root

    readonly property var captures: CaptureStudio.recent
    property int at: 0
    signal leftUp()

    visible: !CaptureStudio.searched || captures.length > 0
    onCapturesChanged: at = Math.max(0, Math.min(at, captures.length - 1))

    function thumbAt(index: int): var {
        return thumbs.itemAt(index);
    }

    function takeFocus() {
        const thumb = thumbAt(at);
        if (thumb && thumb.item !== null)
            thumb.forceActiveFocus();
    }

    function step(key) {
        if (key === Qt.Key_Up) {
            leftUp();
            return;
        }
        at = Math.max(0, Math.min(captures.length - 1, at + (key === Qt.Key_Left ? -1 : 1)));
        takeFocus();
    }

    // The keyboard stays with the captures, on the one that moved up.
    function discard(item) {
        const held = thumbAt(at) && thumbAt(at).holdsFocus;
        CaptureStudio.discard(item);
        if (!held)
            return;
        if (captures.length > 0)
            Qt.callLater(root.takeFocus);
        else
            leftUp();
    }

    Text {
        x: Theme.scaled(5.4)
        topPadding: Theme.scaled(11)
        bottomPadding: Theme.scaled(5.4)
        text: I18n.tr("Lately")
        lineHeightMode: Text.FixedHeight
        lineHeight: Theme.scaled(17.2)
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
        color: Theme.textDim
        Accessible.role: Accessible.Heading
        Accessible.name: text
    }

    Row {
        spacing: Theme.controlGap

        Repeater {
            id: thumbs
            model: 5

            delegate: CaptureThumb {
                id: thumb

                required property int index
                objectName: "captured-" + index
                item: root.captures[index] || null
                current: root.at === index
                visible: item !== null || !CaptureStudio.searched
                width: (root.width - Theme.controlGap * 4) / 5
                onHoldsFocusChanged: if (holdsFocus) root.at = index
                onOpened: CaptureStudio.revisit(item)
                onCopied: CaptureStudio.copy(item)
                onDiscarded: root.discard(item)
                onStepped: key => root.step(key)
            }
        }
    }
}
