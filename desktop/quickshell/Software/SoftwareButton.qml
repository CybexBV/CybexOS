import QtQuick
import "../Common"
import "../Popovers"

// Software's buttons: the panels' own (PanelButton), and a size up where one
// answers a whole page (`big`). `added` is one that a second press takes
// back. `onCover` is one on an app's own colour: white, or a pane of glass.
PanelButton {
    id: root

    property string text: ""
    property bool big: false
    property bool added: false
    property bool onCover: false
    // The one thing to do there: solid white on a cover, the accent elsewhere.
    property bool leads: false

    label: text
    // "Add GIMP" beside GIMP tells nobody anything.
    tips: text === ""
    primary: leads && !onCover
    quiet: added && !big && !onCover
    ownInk: onCover ? (leads ? "#141926" : "#ffffff") : added && !big ? Theme.ok : "transparent"
    ownFace: onCover ? (leads ? "#ffffff" : Qt.rgba(1, 1, 1, 0.18)) : "transparent"
    height: Theme.scaled(big ? 31 : 26)
    sidePadding: Theme.scaled(big ? 29 : quiet ? 14 : 21)
    textSize: big ? Theme.typography.control : Theme.typography.secondary
}
