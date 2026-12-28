pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../Common"
import "../Panes"

// What opens what: the app doing each everyday job, chosen by Cybex OS until
// you choose another. Four of them until you ask for the rest, which open in
// place. A tile opens the job's picker.
Column {
    id: root

    // Every job, or only the ones people change most.
    property bool expanded: false
    readonly property var first: ["browser", "terminal", "files", "mail"]
    readonly property var ordered: first.map(id => Software.rolesById[id]).filter(role => !!role)
        .concat(Software.roles.filter(role => !first.includes(role.id)))
    readonly property int total: Software.roles.length

    width: parent ? parent.width : implicitWidth
    objectName: "softwareDefaults"
    // Built hidden in the background, it asks nothing: opening Software
    // refreshes the defaults (Software.show()).
    Component.onCompleted: if (Software.open) DefaultApplications.refresh()

    PaneCaption {
        objectName: "softwareDefaultsMore"
        text: I18n.tr("What opens what")
        link: root.total <= root.first.length ? "" : root.expanded ? I18n.tr("Fewer")
            : root.total === 10 ? I18n.tr("All ten") : I18n.format("All %1", [root.total])
        onFollowed: root.expanded = !root.expanded
    }
    CardGrid {
        most: 4
        least: Theme.scaled(125)
        Repeater {
            model: root.expanded ? root.ordered : root.ordered.slice(0, root.first.length)
            delegate: DefaultCard {
                required property var modelData
                Layout.fillWidth: true
                Layout.fillHeight: true
                role: modelData
            }
        }
    }
    Item {
        visible: root.expanded
        width: parent.width
        implicitHeight: Math.max(about.implicitHeight, reset.visible ? reset.height : 0) + Theme.controlGap
        Quiet {
            id: about
            y: Theme.controlGap + (reset.visible ? Math.max(0, (reset.height - height) / 2) : 0)
            width: parent.width - (reset.visible ? reset.width + Theme.controlSpacing : 0)
            text: I18n.tr("Choose another and Software installs what it needs; your shortcuts follow. This is for your account only.")
        }
        SoftwareButton {
            id: reset
            objectName: "softwareDefaultsReset"
            visible: Software.changedRoles.length > 0
            anchors.right: parent.right
            y: Theme.controlGap
            text: I18n.tr("Back to Cybex picks")
            onTriggered: Software.resetDefaults()
        }
    }
}
