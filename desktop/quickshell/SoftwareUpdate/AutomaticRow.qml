import QtQuick
import "../Common"
import "../Panes"

// Something Software Update may do by itself: the machine's choice, which
// asks an administrator, or for `tools` this account's own.
PaneRow {
    id: root

    property var service: Updates
    required property string policy
    property string switchName: ""

    Toggle {
        objectName: root.switchName
        checked: root.service.automatic[root.policy] === true
        enabled: !root.service.choosingAutomatic && root.service.statusLoaded
            && (root.policy !== "apps" || root.service.automatic.prepare === true)
        accessibleName: root.title
        onToggled: value => root.service.setAutomatic(root.policy, value)
    }
}
