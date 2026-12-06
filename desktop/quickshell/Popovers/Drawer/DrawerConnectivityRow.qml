pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"

// Two-column bento connectivity header for Control Center Overview: Wi-Fi and
// Bluetooth cards with a quick radio toggle on the left and direct tab jump on
// the chevron. Keeps tactile press feedback while leaving the four quick-toggle
// DrawerTiles underneath untouched.
Row {
    id: root

    width: parent ? parent.width : 0
    spacing: Theme.scaled(6)

    readonly property real cardWidth: Math.max(0, (width - spacing) / 2)

    readonly property bool wifiOn: WifiState.enabled
    readonly property string wifiSubtitle: !WifiState.enabled ? I18n.tr("Off")
        : WifiState.connected && WifiState.name !== "" ? WifiState.name
        : EthernetState.connected ? I18n.tr("Wired")
        : I18n.tr("Not connected")

    readonly property bool btAvailable: BluetoothState.adapter !== null
    readonly property bool btOn: BluetoothState.enabled
    readonly property string btSubtitle: {
        if (!btAvailable)
            return I18n.tr("Unavailable");
        if (!btOn)
            return I18n.tr("Off");
        const connected = (BluetoothState.devices || []).filter(d => d && d.connected);
        if (connected.length === 1 && connected[0].name)
            return String(connected[0].name);
        if (connected.length > 1)
            return I18n.format("%1 connected", [connected.length]);
        return I18n.tr("On");
    }

    component BentoCard: Rectangle {
        id: card

        required property string glyph
        required property string title
        required property string subtitle
        required property bool on
        property bool canToggle: true
        required property string tabName
        signal toggled()

        width: root.cardWidth
        height: Math.max(Theme.scaled(52), labels.implicitHeight + Theme.scaled(16))
        radius: Theme.rowRadius + 2
        color: Theme.chip
        border.width: Theme.cardEdgeWidth
        border.color: Theme.cardEdge
        scale: (toggleMouse.pressed || openMouse.pressed) && !Theme.reducedMotion ? 0.98 : 1.0

        Behavior on scale {
            NumberAnimation {
                duration: Theme.pressDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.springCurve
            }
        }

        // Tactile circular radio switch button on the leading edge.
        Rectangle {
            id: badge
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.scaled(32)
            height: Theme.scaled(32)
            radius: width / 2
            color: card.on ? Theme.accent : Theme.chipHover

            Behavior on color {
                ColorAnimation { duration: Theme.chipFadeDuration }
            }

            Sym {
                anchors.centerIn: parent
                name: card.glyph
                size: Theme.iconMedium
                color: card.on ? Theme.accentFg : Theme.textMid
            }

            StateLayer {
                anchors.fill: parent
                radius: parent.radius
                hovered: toggleMouse.containsMouse && card.canToggle
                pressed: toggleMouse.pressed && card.canToggle
                tint: card.on ? Theme.accentFg : Theme.textHi
                pressPoint: Qt.point(toggleMouse.mouseX, toggleMouse.mouseY)
            }

            MouseArea {
                id: toggleMouse
                anchors.fill: parent
                enabled: card.canToggle
                hoverEnabled: true
                cursorShape: card.canToggle ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: card.toggled()
            }

            activeFocusOnTab: card.canToggle
            Accessible.role: Accessible.CheckBox
            Accessible.checked: card.on
            Accessible.name: card.title
            Accessible.description: card.subtitle
            Accessible.onToggleAction: if (card.canToggle) card.toggled()
            Keys.onPressed: event => {
                if (card.canToggle && (event.key === Qt.Key_Space || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                    card.toggled();
                    event.accepted = true;
                }
            }
        }

        Column {
            id: labels
            anchors.left: badge.right
            anchors.leftMargin: Theme.scaled(9)
            anchors.right: chevron.left
            anchors.rightMargin: Theme.scaled(4)
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1

            Text {
                width: parent.width
                text: card.title
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.control
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                elide: Text.ElideRight
            }

            Text {
                width: parent.width
                text: card.subtitle
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                color: card.on ? Theme.accentText : Theme.textMid
                elide: Text.ElideRight
            }
        }

        Sym {
            id: chevron
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            name: "chevron_right"
            size: Theme.iconSmall
            color: openMouse.containsMouse ? Theme.textHi : Theme.textMid
        }

        // Clicking the label/chevron half jumps straight into that tab.
        Item {
            anchors.left: badge.right
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom

            StateLayer {
                anchors.fill: parent
                radius: card.radius
                hovered: openMouse.containsMouse
                pressed: openMouse.pressed
                tint: Theme.textHi
                pressPoint: Qt.point(openMouse.mouseX, openMouse.mouseY)
            }

            MouseArea {
                id: openMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Popouts.openPanel(card.tabName, Popouts.island)
            }
        }
    }

    BentoCard {
        glyph: root.wifiOn ? "wifi" : "wifi_off"
        title: I18n.tr("Wi-Fi")
        subtitle: root.wifiSubtitle
        on: root.wifiOn
        tabName: "wifi"
        onToggled: WifiState.setEnabled(!WifiState.enabled)
    }

    BentoCard {
        glyph: root.btOn ? "bluetooth" : "bluetooth_disabled"
        title: I18n.tr("Bluetooth")
        subtitle: root.btSubtitle
        on: root.btOn
        canToggle: root.btAvailable
        tabName: "bluetooth"
        onToggled: BluetoothState.toggle()
    }
}
