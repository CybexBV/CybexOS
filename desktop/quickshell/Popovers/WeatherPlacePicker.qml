pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import "../Common"
import "../Common/Location"

// The loader owns this search. Dismissing it cancels any outstanding lookup.
FocusScope {
    id: root

    signal dismissed()
    readonly property real inset: Theme.px(12)
    property int highlighted: -1
    Component.onCompleted: search.forceActiveFocus()

    LocationSearch {
        id: lookup
        onResultsChanged: root.highlighted = -1
        onChosen: location => {
            Settings.setModuleOptions("weather", {
                place: location.name, lat: location.lat, lon: location.lon
            });
            root.dismissed();
        }
    }

    Rectangle {
        anchors.fill: parent
        color: "#70000000"
        MouseArea {
            anchors.fill: parent
            onClicked: root.dismissed()
        }
    }

    Rectangle {
        id: card
        x: root.inset
        y: root.inset
        width: Math.min(Theme.type(390), root.width - 2 * x)
        height: layout.implicitHeight + 2 * root.inset
        radius: Theme.px(14)
        color: Theme.popoutBg
        border.color: Theme.stroke
        MouseArea { anchors.fill: parent }

        Column {
            id: layout
            x: root.inset
            y: root.inset
            width: parent.width - 2 * x
            spacing: Theme.px(8)

            Row {
                id: searchRow
                width: parent.width
                spacing: Theme.px(6)
                Controls.TextField {
                    id: search
                    objectName: "weatherSearch"
                    focus: true
                    width: parent.width - closeButton.width - parent.spacing
                    height: Theme.px(36)
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    color: Theme.textHi
                    placeholderTextColor: Theme.textFaint
                    leftPadding: root.inset
                    maximumLength: 160
                    selectByMouse: true
                    placeholderText: I18n.tr("City name, e.g. Amsterdam")
                    Accessible.name: I18n.tr("Search weather location by city")
                    Accessible.description: I18n.tr("Use Up and Down to choose a result, then Enter to apply it.")
                    background: Rectangle {
                        color: Theme.chip
                        radius: Theme.chipRadius
                        border.color: search.activeFocus ? Theme.focusRing : Theme.stroke
                    }
                    onTextEdited: lookup.edit(text)
                    onAccepted: root.highlighted >= 0 ? lookup.choose(root.highlighted) : lookup.submit()
                    Keys.onPressed: event => {
                        if (!matches.count || (event.key !== Qt.Key_Down && event.key !== Qt.Key_Up))
                            return;
                        const i = root.highlighted;
                        root.highlighted = event.key === Qt.Key_Down ? (i + 1) % matches.count
                            : (i <= 0 ? matches.count - 1 : i - 1);
                        matches.positionViewAtIndex(root.highlighted, ListView.Contain);
                        event.accepted = true;
                    }
                }
                IconButton {
                    id: closeButton
                    anchors.verticalCenter: parent.verticalCenter
                    symbol: "close"
                    accessibleName: I18n.tr("Close")
                    onTriggered: root.dismissed()
                }
            }

            Text {
                width: parent.width
                visible: text !== ""
                text: lookup.busy ? I18n.tr("Searching…")
                    : lookup.error ? I18n.tr("City search failed. Press Enter to retry.")
                    : lookup.searched && !matches.count ? I18n.tr("No cities found. Try a nearby city.") : ""
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
                wrapMode: Text.Wrap
            }

            ListView {
                id: matches
                width: parent.width
                visible: count > 0
                height: Math.max(0, Math.min(Theme.px(265), contentHeight,
                    root.height - 4 * root.inset - searchRow.height - pickerFooter.height - 2 * layout.spacing))
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: lookup.results
                currentIndex: -1
                Controls.ScrollBar.vertical: Controls.ScrollBar {}
                delegate: WeatherButton {
                    id: place
                    required property var modelData
                    required property int index
                    objectName: "weatherMatch" + index
                    width: matches.width
                    height: Theme.px(44)
                    selected: root.highlighted === index
                    label: modelData.name + (modelData.detail ? " · " + modelData.detail : "")
                    onClicked: lookup.choose(index)
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        x: root.inset
                        width: parent.width - 2 * x
                        Text {
                            width: parent.width
                            text: place.modelData.name
                            textFormat: Text.PlainText
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.primary
                            font.weight: Theme.weightSemibold
                            color: Theme.textHi
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: place.modelData.detail
                            textFormat: Text.PlainText
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            color: Theme.textMid
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            Row {
                id: pickerFooter
                width: parent.width
                spacing: Theme.px(6)
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - settingsButton.width - parent.spacing
                    text: I18n.tr("Open-Meteo / GeoNames")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    color: Theme.textFaint
                    elide: Text.ElideRight
                }
                ActionButton {
                    id: settingsButton
                    glyph: "settings"
                    label: I18n.tr("Weather location")
                    onTriggered: {
                        Settings.openWidgetSettings("weather");
                        Settings.showPanel("bar", Popouts.hostScreenName);
                        root.dismissed();
                    }
                }
            }
        }
    }
}
