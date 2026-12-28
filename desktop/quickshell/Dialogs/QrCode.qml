import QtQuick
import "../Common"

// A code to point a phone at, on white in either theme: a camera wants the
// contrast and the quiet edge round it.
Rectangle {
    id: root

    // Rows of "1" and "0", with the light edge two wide that qrencode puts
    // round them; empty while it is being made.
    property var matrix: []
    property real codeSize: Theme.scaled(196)
    readonly property bool ready: matrix.length > 0

    width: parent ? parent.width : codeSize
    implicitHeight: codeSize + Theme.scaled(4)
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: "#ffffff"

    // Painted once for each code rather than built as a Rectangle (and its
    // bindings) for each module: a Wi-Fi's code has well over a thousand.
    Canvas {
        anchors.centerIn: parent
        visible: root.ready
        readonly property int columns: root.ready ? root.matrix[0].length : 1
        // Whole pixels, or neighbours leave seams between them.
        readonly property real cell: Math.max(1, Math.round(root.codeSize / columns))
        width: cell * columns
        height: cell * Math.max(1, root.matrix.length)
        antialiasing: false
        onCellChanged: requestPaint()
        onColumnsChanged: requestPaint()
        onVisibleChanged: requestPaint()
        onPaint: {
            const context = getContext("2d");
            context.reset();
            context.fillStyle = "#111827";
            for (let row = 0; row < root.matrix.length; row++) {
                for (let column = 0; column < columns; column++) {
                    if (root.matrix[row].charAt(column) === "1")
                        context.fillRect(column * cell, row * cell, cell, cell);
                }
            }
        }
    }
}
