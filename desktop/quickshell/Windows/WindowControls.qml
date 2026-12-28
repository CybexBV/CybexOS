pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Popovers/Drawer"

// Minimize, maximize and close on a window's picture in the overview, for the
// window that is chosen. The keys that do the same are in their names.
Rectangle {
    id: root

    // The window is minimized: only closing it is left.
    property bool away: false
    property bool canMinimize: false
    signal minimize()
    signal maximize()
    signal close()

    width: row.width + row.x * 2
    height: row.height + row.y * 2
    radius: Theme.concentricRadius(Theme.panelRadius, Theme.scaled(3))
    color: Theme.panelSurface
    border.width: 1
    border.color: Theme.stroke

    component Control: DrawerIconButton {
        width: Theme.scaled(25)
        height: width
        radius: Theme.concentricRadius(root.radius, row.x)
        tint: Theme.textHi
        // The search field keeps the keys.
        activeFocusOnTab: false
    }

    Row {
        id: row
        x: Theme.scaled(3.5)
        y: x
        spacing: Theme.scaled(3.5)

        Control {
            objectName: "overviewMinimize"
            visible: !root.away
            enabled: root.canMinimize
            glyph: "remove"
            accessibleName: I18n.tr("Minimize (Ctrl+M)")
            onClicked: root.minimize()
        }
        Control {
            objectName: "overviewMaximize"
            visible: !root.away
            glyph: "check_box_outline_blank"
            accessibleName: I18n.tr("Maximize or restore (Ctrl+Enter)")
            onClicked: root.maximize()
        }
        Control {
            objectName: "overviewClose"
            glyph: "close"
            accessibleName: I18n.tr("Close (Ctrl+W)")
            onClicked: root.close()
        }
    }
}
