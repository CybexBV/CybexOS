pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import "../Common"
import "../Common/Location"

// The first city is chosen in the page itself. For later changes the same
// search opens over the forecast, with a way back to the current city.
FocusScope {
    id: root

    signal dismissed()
    property bool setup: false
    readonly property bool hasQuery: search.text.length > 0
    property real availableHeight: 0
    readonly property real inset: setup ? Theme.px(22) : Theme.px(12)
    readonly property bool compact: width < Theme.type(540)
    property int highlighted: -1
    implicitHeight: setup ? card.height : 0
    Component.onCompleted: search.forceActiveFocus()
    readonly property bool inUse: visible && enabled
    onInUseChanged: {
        if (inUse) {
            search.forceActiveFocus();
        } else {
            lookup.edit("");
            search.clear();
        }
    }

    LocationSearch {
        id: lookup
        onResultsChanged: root.highlighted = -1
        onChosen: location => {
            Settings.setModuleOptions("weather", {
                place: location.name, lat: location.lat, lon: location.lon
            });
            if (!root.setup)
                root.dismissed();
        }
    }

    Rectangle {
        visible: !root.setup
        anchors.fill: parent
        color: "#70000000"
        MouseArea {
            anchors.fill: parent
            onClicked: root.dismissed()
        }
    }

    Rectangle {
        id: card
        x: root.setup ? 0 : root.inset
        y: x
        width: root.setup ? root.width : Math.min(Theme.type(390), root.width - 2 * x)
        height: layout.implicitHeight + layout.y + Theme.px(12)
        radius: Theme.px(14)
        color: root.setup ? "transparent" : Theme.popoutBg
        border.color: root.setup ? "transparent" : Theme.stroke
        MouseArea { anchors.fill: parent }

        Rectangle {
            visible: root.setup
            width: parent.width
            height: layout.y + searchRow.y + searchRow.height + Theme.px(17)
            color: "#0d1420"
            Image {
                anchors.fill: parent
                source: visible && !Settings.highContrast ? Qt.resolvedUrl("../assets/weather/twilight.webp") : ""
                fillMode: Image.PreserveAspectCrop
                horizontalAlignment: Image.AlignRight
                asynchronous: true
            }
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: "#fa0d1420" }
                    GradientStop { position: root.compact ? 0.6 : 0.37; color: "#cf0d1420" }
                    GradientStop { position: root.compact ? 1 : 0.68; color: "#000d1420" }
                }
            }
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0; color: Theme.dark ? Theme.popoutBg : "#0d1420" }
                    GradientStop { position: 0.32; color: "transparent" }
                    GradientStop { position: 0.7; color: "transparent" }
                    GradientStop { position: 1; color: Theme.dark ? Theme.popoutBg : "#0d1420" }
                }
            }
        }

        Column {
            id: layout
            x: root.inset
            y: root.setup ? Theme.px(18) : root.inset
            width: parent.width - 2 * x
            spacing: root.setup ? Theme.px(14) : Theme.px(8)

            Column {
                visible: root.setup
                width: parent.width
                spacing: Theme.px(7)
                Row {
                    spacing: Theme.px(7)
                    Sym {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "cloud"
                        size: Theme.iconMedium
                        color: "#a6dbff"
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.tr("Weather")
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        font.weight: Theme.weightSemibold
                        color: "#c9e6ff"
                    }
                }
                Text {
                    width: parent.width
                    text: I18n.tr("Enter your city")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.type(28)
                    font.weight: Theme.weightBold
                    color: "#f7faff"
                    wrapMode: Text.Wrap
                    Accessible.role: Accessible.Heading
                }
            }

            Row {
                id: searchRow
                width: root.setup ? Math.min(parent.width, Theme.type(390)) : parent.width
                spacing: Theme.px(6)
                Controls.TextField {
                    id: search
                    objectName: "weatherSearch"
                    focus: true
                    width: parent.width - (closeButton.visible ? closeButton.width + parent.spacing : 0)
                    height: Theme.px(root.setup ? 44 : 36)
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    color: root.setup ? "#f7faff" : Theme.textHi
                    placeholderTextColor: root.setup ? "#bacadb" : Theme.textFaint
                    leftPadding: Theme.px(root.setup ? 42 : 12)
                    rightPadding: clearButton.visible ? clearButton.width + Theme.px(6) : Theme.px(12)
                    maximumLength: 160
                    selectByMouse: true
                    placeholderText: I18n.tr("City name, e.g. Amsterdam")
                    Accessible.name: I18n.tr("Search weather location by city")
                    Accessible.description: I18n.tr("Use Up and Down to choose a result, then Enter to apply it.")
                    background: Rectangle {
                        color: root.setup ? "#ee182432" : Theme.chip
                        radius: root.setup ? Theme.px(12) : Theme.chipRadius
                        border.color: root.setup ? (search.activeFocus ? "#91cfff" : "#50718e")
                            : search.activeFocus ? Theme.focusRing : Theme.stroke
                        Sym {
                            visible: root.setup
                            x: Theme.px(13)
                            anchors.verticalCenter: parent.verticalCenter
                            name: "search"
                            size: Theme.iconMedium
                            color: "#a6dbff"
                        }
                    }
                    IconButton {
                        id: clearButton
                        visible: root.setup && search.text !== ""
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.px(5)
                        anchors.verticalCenter: parent.verticalCenter
                        symbol: "close"
                        tint: "#c9e6ff"
                        accessibleName: I18n.tr("Clear search")
                        onTriggered: {
                            lookup.edit("");
                            search.clear();
                            search.forceActiveFocus();
                        }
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
                    visible: !root.setup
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
                readonly property real limit: root.setup ? root.availableHeight || Theme.px(500) : root.height
                height: Math.max(0, Math.min(Theme.px(265), contentHeight, limit - layout.y - searchRow.y
                    - searchRow.height - pickerFooter.height - 2 * layout.spacing - 2 * card.y - Theme.px(12)))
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
                    height: Theme.px(root.setup ? 52 : 44)
                    selected: root.highlighted === index
                    label: modelData.name + (modelData.detail ? " · " + modelData.detail : "")
                    onClicked: lookup.choose(index)
                    Sym {
                        visible: root.setup
                        x: Theme.px(10)
                        anchors.verticalCenter: parent.verticalCenter
                        name: "place"
                        color: Theme.wxRain
                        size: Theme.iconMedium
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        x: root.setup ? Theme.px(42) : root.inset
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
                    Sym {
                        visible: root.setup && (place.selected || place.hovered || place.activeFocus)
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.px(10)
                        anchors.verticalCenter: parent.verticalCenter
                        name: "arrow_forward"
                        color: Theme.wxRain
                        size: Theme.iconMedium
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
                    label: root.setup ? I18n.tr("Weather settings") : I18n.tr("Weather location")
                    flat: root.setup
                    onTriggered: {
                        Settings.openWidgetSettings("weather");
                        Settings.showPanel("bar", Popouts.hostScreenName);
                        if (!root.setup)
                            root.dismissed();
                    }
                }
            }
        }
    }
}
