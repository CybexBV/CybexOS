import "../Panes"

// One look further in: what it is, and what it is set to now.
PaneTile {
    id: link
    required property string label
    property string value: ""
    property string destination: ""
    signal activated()

    objectName: "appearanceLink-" + destination
    title: label
    detail: value
    onPressed: link.activated()
}
