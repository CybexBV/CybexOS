pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/Location"
import "../Drawer"
import ".."

// Where the weather is for: a town typed here, chosen from what is found
// (the search of Settings' weather page). Enter takes a single match.
Column {
    id: root

    signal done()

    property int marked: -1

    function focusField() {
        field.input.forceActiveFocus();
    }

    width: parent ? parent.width : 0
    spacing: Theme.scaled(3)

    LocationSearch {
        id: lookup
        onResultsChanged: root.marked = -1
        onChosen: location => {
            // In one go: never a new latitude with the old longitude.
            Settings.setModuleOptions("weather", { place: location.name, lat: location.lat, lon: location.lon });
            root.done();
        }
    }

    WellField {
        id: field
        objectName: "todayPlace"
        width: parent.width
        raised: true
        glyph: "search"
        placeholder: I18n.tr("Town or city")
        accessibleName: I18n.tr("Search weather location by city")
        input.maximumLength: 160
        invalid: lookup.error !== ""
        onEdited: lookup.edit(text)
        onAccepted: root.marked >= 0 ? lookup.choose(root.marked) : lookup.submit()
        Keys.onPressed: event => {
            const count = Math.min(5, lookup.results.length);
            if (count > 0 && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)) {
                root.marked = event.key === Qt.Key_Down ? (root.marked + 1) % count : (Math.max(root.marked, 0) + count - 1) % count;
                event.accepted = true;
            }
        }
    }

    Text {
        visible: text !== ""
        width: parent.width
        leftPadding: Theme.scaled(9)
        topPadding: Theme.scaled(3)
        text: lookup.busy ? I18n.tr("Searching…") : lookup.error !== "" ? lookup.error
            : lookup.searched && lookup.results.length === 0 ? I18n.tr("No place found with that name.") : ""
        wrapMode: Text.Wrap
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: lookup.error !== "" ? Theme.redText : Theme.textMid
        Accessible.role: Accessible.StaticText
        Accessible.name: text
    }

    Repeater {
        model: lookup.results.slice(0, 5)

        delegate: TrayRow {
            required property var modelData
            required property int index
            glyph: "place"
            label: modelData.name
            detail: modelData.detail
            selected: root.marked === index
            ticked: false
            onPressed: lookup.choose(index)
        }
    }
}
