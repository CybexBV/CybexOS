pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// The header's Changes chip (2026-10 redesign): present only while something
// waits. With drafts it counts them and opens their review; after a system
// change was prepared it follows it — preparing, ready to review, restart
// to finish — and opens Software Update, which owns that review. In the
// narrow window it keeps only the dot, the count and its action.
//
// Its action is secondary (2026-11-24 review): the chip shows on every page,
// beside a page's own Apply or Prepare change, which is that screen's one
// primary. The accent dot is what draws the eye. `hidden` lets a page that
// lists the same changes with their action (Home) keep one way in.
Item {
    id: root

    property bool compact: false
    property bool hidden: false
    signal reviewRequested()

    readonly property int count: SettingsChanges.count
    readonly property string deployment: SettingsChanges.deploymentState
    // Something waits, whether or not this chip is the one saying so.
    readonly property bool pending: count > 0 || deployment !== ""
    readonly property bool shown: pending && !hidden
    readonly property string text: count > 0
        ? (count === 1 ? I18n.tr("1 change waiting") : I18n.format("%1 changes waiting", [count]))
        : deployment === "restart" ? I18n.tr("Restart to finish")
        : deployment === "review" ? I18n.tr("System change ready")
        : I18n.tr("Preparing system change")
    readonly property string actionText: count > 0 ? I18n.tr("Review")
        : deployment === "restart" ? I18n.tr("Restart…")
        : deployment === "review" ? I18n.tr("Review…") : ""

    visible: shown
    implicitWidth: shown ? chip.width : 0
    implicitHeight: Theme.settingsControlHeight
    activeFocusOnTab: shown
    Accessible.role: Accessible.Button
    Accessible.name: root.text + (root.actionText !== "" ? ". " + root.actionText : "")
    Accessible.onPressAction: root.activate()
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.activate();
            event.accepted = true;
        }
    }

    function activate() {
        if (count > 0)
            reviewRequested();
        else if (deployment === "review" || deployment === "restart")
            Updates.show();
    }

    Rectangle {
        id: chip
        width: chipRow.implicitWidth + Theme.scaled(root.actionText !== "" ? 13 : 20)
        height: parent.height
        radius: Theme.concentricRadius(Theme.controlRowRadius, 1)
        color: chipMouse.containsMouse ? Theme.controlTileHover : Theme.controlTile
        readonly property int ringWidth: Theme.focusWidth(root.activeFocus)
        border.width: ringWidth > 0 ? ringWidth : Theme.dark ? 0 : Theme.cardEdgeWidth
        border.color: ringWidth > 0 ? Theme.focusRing : Theme.cardEdge

        Row {
            id: chipRow
            x: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(8)

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.scaled(6)
                height: width
                radius: width / 2
                color: root.deployment === "preparing" && root.count === 0 ? Theme.amber : Theme.accent
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.compact ? (root.count > 0 ? String(root.count) : "") : root.text
                visible: text !== ""
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }
            // While preparing, the chip says so and takes no action. The
            // action is a raised step on it, never the accent fill a page's
            // own primary wears.
            Rectangle {
                visible: root.actionText !== ""
                anchors.verticalCenter: parent.verticalCenter
                width: actionLabel.implicitWidth + Theme.scaled(18)
                height: chip.height - Theme.scaled(6)
                radius: Theme.concentricRadius(chip.radius, Theme.scaled(3))
                color: Theme.segmentSelected
                border.width: Theme.dark ? 0 : Theme.cardEdgeWidth
                border.color: Theme.cardEdge
                Text {
                    id: actionLabel
                    anchors.centerIn: parent
                    text: root.actionText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: Theme.weightSemibold
                    color: Theme.textHi
                }
            }
        }

        MouseArea {
            id: chipMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: root.actionText !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: root.activate()
        }
    }
}
