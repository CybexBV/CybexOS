import QtQuick
import "../../Common"

// The selected list row's edge (docs/shell-states.md): a 3 px accent mark on
// the row's leading side, as Settings' ChoiceRow draws it. The row itself
// takes Theme.selectedFill. The Control Center's lists use it for what is in
// use now: the joined network, the sound output, a connected device.
Rectangle {
    property bool shown: false

    visible: shown
    anchors.left: parent ? parent.left : undefined
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    width: Theme.selectedEdgeWidth
    height: Math.max(Theme.scaled(12), (parent ? parent.height : 0) - Theme.scaled(14))
    radius: width / 2
    color: Theme.selectedMark
}
