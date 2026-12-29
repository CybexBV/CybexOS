import QtQuick
import "../Common"

// The menu of a tray icon: the app's own entries, drawn as the other popovers.
// Quickshell opens an app's own menu only with Qt's widgets, which the shell
// doesn't load.
// What opens another menu opens it in place, under its row.
Surface {
    id: root

    padding: Theme.scaled(8)
    spacing: Theme.scaled(4)
    implicitWidth: Math.min(Theme.scaled(236), availableWidth > 0 ? availableWidth : Theme.scaled(236))
    focus: visible
    readonly property var held: [list]

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
            list.enter(event.key === Qt.Key_Down);
            event.accepted = true;
        }
    }

    Text {
        x: Theme.scaled(9)
        width: parent.width - x * 2
        topPadding: Theme.scaled(5)
        text: TrayMenu.nameOf(TrayMenu.item)
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        font.weight: Theme.weightSemibold
        color: Theme.textHi
        Accessible.role: Accessible.Heading
        Accessible.name: text
    }

    // As tall as the screen has room for; a longer one scrolls.
    Item {
        width: parent.width
        height: Math.min(list.implicitHeight, root.availableHeight > 0 ? root.availableHeight - Theme.scaled(48) : list.implicitHeight)

        Flickable {
            id: flick
            anchors.fill: parent
            contentHeight: list.implicitHeight
            clip: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height

            TrayMenuList {
                id: list
                objectName: "trayMenu"
                width: parent.width
                // DBusMenuHandle derives from QsMenuHandle in Quickshell's C++ layer without qmltypes inheritance.
                // qmllint disable incompatible-type
                menu: root.visible && TrayMenu.item ? TrayMenu.item.menu : null
                // qmllint enable incompatible-type
                onChosen: Popouts.close()
                onReached: (y, height) => {
                    if (y < flick.contentY)
                        flick.contentY = y;
                    else if (y + height > flick.contentY + flick.height)
                        flick.contentY = y + height - flick.height;
                }
            }
        }

        ScrollChrome {
            anchors.fill: parent
            target: flick
            edgeColor: root.surfaceColor
        }
    }
}
