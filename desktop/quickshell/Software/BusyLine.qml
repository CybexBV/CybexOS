import QtQuick
import "../Common"

// Something is being fetched: what, beside a turning mark.
Row {
    id: root

    property string text: ""

    width: parent ? parent.width : implicitWidth
    leftPadding: Theme.scaled(5)
    topPadding: Theme.scaled(4)
    bottomPadding: Theme.scaled(4)
    spacing: Theme.controlSpacing

    Spinner {
        id: mark
        anchors.verticalCenter: words.verticalCenter
        color: Theme.textDim
    }
    Quiet {
        id: words
        width: root.width - mark.width - root.spacing - root.leftPadding
        leftPadding: 0
        text: root.text
    }
}
