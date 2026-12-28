pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/SoftwareHelpers.js" as Helpers
import "../Popovers"

// One app in a job's picker: what it is, what keeps working with Cybex OS
// and what doesn't, and how it would arrive. Click selects; double-click uses.
Rectangle {
    id: root

    // A roleOption row ({option, source, desktop}), or an installed app that
    // is not among the job's options ({other: {value, label}}).
    property var row: ({})
    property bool selected: false
    property bool current: false
    property bool pick: false
    // "stable" or "nightly" for the selected app when it has both, else "".
    property string channel: ""
    signal chosen()
    signal confirmed()
    signal channelPicked(string value)

    readonly property var option: row.option || null
    readonly property string name: option ? option.name : row.other ? row.other.label : ""
    readonly property var notes: option ? Helpers.perks(option, Software.catalogue.allowUnfree === true) : []

    // How it would arrive, or that it is here.
    function arrival() {
        if (option && option.id === "none")
            return "";
        switch (row.source) {
        case "installed":
            return I18n.tr("Here already");
        case "web":
            return I18n.tr("In your browser");
        case "nixos": {
            const size = Helpers.size(option.downloadBytes);
            return size !== "" ? I18n.format("Open source, about %1", [size]) : I18n.tr("Open source");
        }
        case "vendor":
            return I18n.tr("From its maker");
        case "flathub":
            return I18n.tr("From Flathub");
        }
        return row.other ? I18n.tr("Here already") : "";
    }

    objectName: "softwareDefaultOption"
    width: parent ? parent.width : implicitWidth
    implicitHeight: Math.max(icon.height, copy.implicitHeight) + Theme.scaled(17)
    height: implicitHeight
    radius: Theme.concentricRadius(Theme.controlTileRadius, Theme.scaled(3))
    // The chosen one has a tint and a tick; what is in use is said in words.
    color: selected ? Theme.selectedFill : mouse.containsMouse ? Theme.controlTile : "transparent"
    border.width: Theme.focusWidth(activeFocus)
    border.color: Theme.focusRing
    activeFocusOnTab: true
    Accessible.role: Accessible.RadioButton
    Accessible.checkable: true
    Accessible.checked: selected
    Accessible.name: name
    Accessible.description: option ? option.summary || "" : ""
    Accessible.onPressAction: root.chosen()
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Space) {
            root.chosen();
            event.accepted = true;
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.chosen();
            root.confirmed();
            event.accepted = true;
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.chosen()
        onDoubleClicked: {
            root.chosen();
            root.confirmed();
        }
    }

    RoleIcon {
        id: icon
        x: Theme.scaled(9.5)
        y: Theme.scaled(8.5)
        option: root.option
        desktop: root.row.desktop || (root.row.other ? root.row.other.value : "")
        size: Theme.scaled(32)
    }
    Column {
        id: copy
        anchors.left: icon.right
        anchors.leftMargin: Theme.scaled(10)
        anchors.right: side.left
        anchors.rightMargin: Theme.controlSpacing
        y: Theme.scaled(8.5) + Math.max(0, (icon.height - implicitHeight) / 2)
        spacing: Theme.scaled(1)

        Text {
            objectName: "softwareDefaultOptionName"
            width: parent.width
            text: root.name
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.ignored: true
        }
        Text {
            width: parent.width
            visible: text !== ""
            text: root.option ? root.option.summary || "" : ""
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            Accessible.ignored: true
        }
        Flow {
            width: parent.width
            visible: root.notes.length > 0
            topPadding: Theme.scaled(2)
            spacing: Theme.scaled(10)
            Repeater {
                model: root.notes
                delegate: Row {
                    id: perk
                    required property var modelData
                    spacing: Theme.scaled(3)
                    Sym {
                        anchors.verticalCenter: parent.verticalCenter
                        name: perk.modelData.yes ? "check" : "minus"
                        size: Theme.iconTiny
                        color: perk.modelData.yes ? Theme.ok : Theme.textDim
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Software.perkLabel(perk.modelData.key, perk.modelData.yes)
                        textFormat: Text.PlainText
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        color: perk.modelData.yes ? Theme.textMid : Theme.textDim
                    }
                }
            }
        }
        Item {
            visible: root.channel !== ""
            width: parent.width
            height: channels.height + Theme.scaled(6)
            SegmentedChoice {
                id: channels
                objectName: "softwareDefaultChannels"
                anchors.bottom: parent.bottom
                natural: true
                trough: Theme.controlWell
                segmentHeight: Theme.scaled(26)
                labelPadding: Theme.scaled(21)
                enabled: !Software.queueFrozen
                accessibleName: I18n.tr("Release channel")
                current: root.channel
                model: [{ value: "stable", label: I18n.tr("Stable") }, { value: "nightly", label: I18n.tr("Nightly") }]
                onChosen: value => root.channelPicked(value)
            }
        }
    }
    Column {
        id: side
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(10)
        y: copy.y
        spacing: Theme.scaled(1)
        Sym {
            anchors.right: parent.right
            visible: root.selected
            name: "check"
            size: Theme.iconMedium
            color: Theme.accentText
        }
        Text {
            anchors.right: parent.right
            visible: text !== ""
            text: root.current ? I18n.tr("In use") : root.arrival()
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: root.current ? Theme.weightSemibold : Theme.weightRegular
            color: root.current ? Theme.textHi : Theme.textMid
        }
        Text {
            anchors.right: parent.right
            visible: root.pick
            text: I18n.tr("Cybex pick")
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            color: Theme.textDim
        }
    }
}
