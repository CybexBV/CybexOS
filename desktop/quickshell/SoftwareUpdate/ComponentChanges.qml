pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// Important changes: the components people recognise, on a card of their own.
Rectangle {
    id: root

    property var components: []

    visible: components.length > 0
    height: list.implicitHeight
    radius: Theme.chipRadius + 3
    color: Theme.cardFill
    border.width: 1
    border.color: Theme.hairlineSoft

    Column {
        id: list
        width: parent.width
        Repeater {
            model: root.components
            delegate: ComponentRow {
                required property int index
                width: list.width
                divider: index > 0
            }
        }
    }
}
