import QtQuick
import QtQuick.Layouts
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers

// Tiles beside each other, equally wide and as tall as the tallest in their
// row: two across unless `most` says otherwise, fewer where one would get
// narrower than `least`. What goes in fills its place (Layout.fillWidth and
// fillHeight).
GridLayout {
    property int most: 2
    property real least: Theme.scaled(255)

    width: parent ? parent.width : implicitWidth
    columns: Math.min(most, Helpers.columns(width, least, columnSpacing))
    columnSpacing: Theme.controlGap
    rowSpacing: Theme.controlGap
    uniformCellWidths: true
}
