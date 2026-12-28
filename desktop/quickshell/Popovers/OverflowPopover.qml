pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/PageColours.js" as PageColours
import "Drawer"

// The widgets a short menubar has no room for, each with what it would say
// there. The widgets themselves keep running in the bar; this only reads what
// they read.
Surface {
    id: root

    readonly property int count: BarOverflow.items.length

    focus: true
    padding: Theme.scaled(11)
    spacing: 0
    cornerRadius: Theme.controlPanelRadius
    implicitWidth: availableWidth > 0 ? Math.min(Theme.scaled(344), availableWidth) : Theme.scaled(344)

    function openItem(item) {
        if (item.panel !== "")
            Popouts.openPanel(item.panel, "right", Popouts.anchorRect, Popouts.hostScreenName);
        else
            Settings.showPanel("bar", Popouts.hostScreenName);
    }

    function join(parts) {
        return parts.filter(part => part !== "" && part !== undefined).join(", ");
    }

    // [glyph, colour, what it says now]; a plugin says only its name.
    function face(id) {
        switch (id) {
        case "weather":
            return [Weather.ready ? Weather.symbol(Weather.code, Weather.isDay) : "cloud", "#4b8fd8",
                Weather.ready ? join([Weather.temp + "°", Weather.condition.toLowerCase()])
                    : Weather.locationSet ? Weather.offline ? I18n.tr("Offline") : I18n.tr("Loading…") : I18n.tr("Choose a place")];
        case "notes": {
            const pinned = Notes.records.filter(note => note.pinned === true).length;
            return ["note", "#d98a1f", pinned > 0 ? I18n.format("%1 pinned", [pinned])
                : Notes.count === 0 ? I18n.tr("None yet") : Notes.count === 1 ? I18n.tr("1 note") : I18n.format("%1 notes", [Notes.count])];
        }
        case "vol":
            return [Audio.muted ? "volume_off" : "volume_up", PageColours.of("sound"),
                join([Audio.outputName, Audio.muted ? I18n.tr("muted") : String(Audio.volume)])];
        case "media":
            return ["music_note", "#d33953", !Media.hasTrack ? "" : Media.playing ? Media.player.trackTitle : I18n.tr("Paused")];
        case "wifi":
            return [WifiState.connected ? "wifi" : EthernetState.connected ? "lan" : "wifi_off", PageColours.of("network"),
                WifiState.connected ? WifiState.name : EthernetState.connected ? I18n.tr("On a cable") : I18n.tr("Not connected")];
        case "bt": {
            const near = BluetoothState.devices.filter(device => device.connected);
            return ["bluetooth", "#306cbd", near.length === 1 ? near[0].name : I18n.format("%1 connected", [near.length])];
        }
        case "batt":
            return [Battery.charging ? "battery_charging_full" : "battery_full", PageColours.of("power"),
                join([Math.round(Battery.percent) + "%", Battery.statusText.toLowerCase()])];
        case "notifications":
            return [Notifs.dnd ? "notifications_off" : "notifications", PageColours.of("notifications"),
                Notifs.dnd ? I18n.tr("Focus is on") : Notifs.count === 1 ? I18n.tr("1 notification") : I18n.format("%1 notifications", [Notifs.count])];
        case "updates":
            return ["update", PageColours.of("power"), Updates.ready ? I18n.tr("Ready to install") : I18n.tr("Something new")];
        case "assistant":
            return ["sparkles", PageColours.of("assistant"), Assistant.busy ? I18n.tr("Working on it") : I18n.tr("Ask or change something")];
        case "clock":
            return ["schedule", "#625dc1", I18n.formatDate(new Date(), "dddd d MMMM")];
        case "ws":
            return ["device-desktop", PageColours.of("bar"), ""];
        case "tray":
            return ["apps", PageColours.of("applications"), ""];
        case "indicators":
        case "control":
            return ["tune", PageColours.of("bar"), ""];
        }
        return ["extension", PageColours.of("plugins"), ""];
    }

    PanelHead {
        glyph: "layout-grid"
        tint: PageColours.of("bar")
        title: I18n.tr("More widgets")
        detail: root.count === 1 ? I18n.tr("1 that doesn't fit on the menubar")
            : I18n.format("%1 that don't fit on the menubar", [root.count])
        closeName: ""

        HeadButton {
            objectName: "moreSettings"
            glyph: "settings"
            accessibleName: I18n.tr("Arrange the menubar")
            onClicked: Settings.showPanel("bar", Popouts.hostScreenName)
        }
    }

    Grid {
        id: grid
        width: parent.width
        columns: width >= Theme.scaled(290) ? 2 : 1
        spacing: Theme.controlGap

        Repeater {
            model: BarOverflow.items

            delegate: Rectangle {
                id: tile

                required property var modelData
                readonly property var face: root.face(modelData.id)
                // The device and its level are both here, not only the volume.
                readonly property string label: modelData.id === "vol" ? I18n.tr("Sound") : modelData.label

                function activate() {
                    root.openItem(modelData);
                }

                objectName: "more-" + modelData.id
                width: (grid.width - grid.spacing * (grid.columns - 1)) / grid.columns
                height: Math.max(Theme.scaled(51), words.implicitHeight + Theme.scaled(16))
                radius: Theme.controlTileRadius
                color: mouse.containsMouse ? Theme.controlTileHover : Theme.controlTile
                activeFocusOnTab: true
                border.width: Theme.focusWidth(activeFocus)
                border.color: Theme.focusRing
                Accessible.role: Accessible.Button
                Accessible.name: label
                Accessible.description: tile.face[2] !== "" ? tile.face[2]
                    : modelData.panel === "" ? I18n.tr("Open widget settings") : I18n.tr("Open widget details")
                Accessible.onPressAction: tile.activate()

                Behavior on color {
                    ColorAnimation { duration: Theme.chipFadeDuration }
                }

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                        tile.activate();
                        event.accepted = true;
                    }
                }

                ControlMark {
                    id: mark
                    x: Theme.scaled(10)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.scaled(31)
                    glyph: tile.face[0]
                    glyphSize: Theme.scaled(17, Theme.typeScale)
                    tint: tile.face[1]
                    on: true
                }

                Column {
                    id: words
                    anchors.left: mark.right
                    anchors.leftMargin: Theme.scaled(9)
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(8)
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                        width: parent.width
                        text: tile.label
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        font.weight: Theme.weightSemibold
                        color: Theme.textHi
                        Accessible.ignored: true
                    }
                    Text {
                        objectName: "more-" + tile.modelData.id + "-says"
                        width: parent.width
                        visible: text !== ""
                        text: tile.face[2]
                        textFormat: Text.PlainText
                        // The level stays to be seen after a long name.
                        elide: tile.modelData.id === "vol" ? Text.ElideMiddle : Text.ElideRight
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        font.features: Theme.tabularNumberFeatures
                        color: Theme.textMid
                        Accessible.ignored: true
                    }
                }

                MouseArea {
                    id: mouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: tile.activate()
                }
            }
        }
    }
}
