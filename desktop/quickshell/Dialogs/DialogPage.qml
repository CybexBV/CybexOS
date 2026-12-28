import QtQuick
import "../Common"
import "../Popovers"

// What a dialog holds: the first line, and under it one thing after another.
Column {
    id: root

    property alias glyph: head.glyph
    property alias tint: head.tint
    property alias title: head.title
    property alias detail: head.detail
    property alias tools: head.buttons
    // "" while it can't be closed.
    property alias closeName: head.closeName
    default property alias content: body.data
    property alias gap: body.spacing
    signal closed()

    // Escape: true when this took back a step of its own.
    function takeBack(): bool {
        return false;
    }

    PanelHead {
        id: head
        onClosed: root.closed()
    }

    Column {
        id: body
        width: parent.width
        spacing: Theme.scaled(6)
    }
}
