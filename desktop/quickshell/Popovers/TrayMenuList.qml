pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"

// The entries of one menu an app sends (com.canonical.dbusmenu). A submenu is
// another of these, under the row that opens it.
Column {
    id: root

    property QsMenuHandle menu: null
    // An entry was used, so the whole menu is done.
    signal chosen()
    // Focus went to a row there, in this list's own coordinates.
    signal reached(real y, real height)

    readonly property var entries: opener.children ? opener.children.values : []
    // Room for a tick or an icon before the words, for all of them or none.
    readonly property bool marked: entries.some(entry => entry && (entry.buttonType !== QsMenuButtonType.None || entry.icon !== ""))

    spacing: 1

    function rowAt(index: int): var {
        return rows.itemAt(index);
    }

    // The first row, or the last.
    function enter(first) {
        for (let i = 0; i < rows.count; i++) {
            const row = rowAt(first ? i : rows.count - 1 - i);
            if (row && row.takesFocus) {
                row.focusRow();
                return;
            }
        }
    }

    QsMenuOpener {
        id: opener
        menu: root.menu
    }

    Repeater {
        id: rows
        model: opener.children

        Column {
            id: entry

            required property QsMenuEntry modelData
            readonly property bool rule: modelData.isSeparator
            readonly property bool takesFocus: !rule && modelData.enabled
            property bool unfolded: false

            width: root.width

            function focusRow() {
                row.forceActiveFocus();
            }

            function use() {
                if (modelData.hasChildren) {
                    unfolded = !unfolded;
                    return;
                }
                modelData.triggered();
                root.chosen();
            }

            Item {
                visible: entry.rule
                width: parent.width
                height: Theme.scaled(9)

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    x: Theme.scaled(9)
                    width: parent.width - x * 2
                    height: 1
                    color: Theme.hairline
                }
            }

            Rectangle {
                id: row
                objectName: "menu-" + entry.modelData.text
                visible: !entry.rule
                width: parent.width
                height: Math.max(Theme.scaled(31), label.implicitHeight + Theme.scaled(10))
                radius: Theme.controlRowRadius
                color: mouse.containsMouse || entry.unfolded ? Theme.controlTile : "transparent"
                border.width: Theme.focusWidth(activeFocus)
                border.color: Theme.focusRing
                activeFocusOnTab: entry.takesFocus
                enabled: entry.takesFocus
                onActiveFocusChanged: if (activeFocus) root.reached(entry.y, height)
                Accessible.role: entry.modelData.buttonType === QsMenuButtonType.CheckBox ? Accessible.CheckBox
                    : entry.modelData.buttonType === QsMenuButtonType.RadioButton ? Accessible.RadioButton : Accessible.MenuItem
                Accessible.name: label.text
                Accessible.checked: entry.modelData.checkState !== Qt.Unchecked
                Accessible.onPressAction: entry.use()

                Behavior on color {
                    ColorAnimation { duration: Theme.chipFadeDuration }
                }

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                        entry.use();
                    } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                        const next = row.nextItemInFocusChain(event.key === Qt.Key_Down);
                        if (next)
                            next.forceActiveFocus();
                    } else if (event.key === Qt.Key_Right && entry.modelData.hasChildren) {
                        entry.unfolded = true;
                    } else if (event.key === Qt.Key_Left && entry.unfolded) {
                        entry.unfolded = false;
                    } else {
                        return;
                    }
                    event.accepted = true;
                }

                Sym {
                    visible: entry.modelData.checkState !== Qt.Unchecked
                    x: Theme.scaled(9)
                    anchors.verticalCenter: parent.verticalCenter
                    name: "check"
                    size: Theme.iconMedium
                    color: Theme.accentText
                }

                Image {
                    visible: entry.modelData.icon !== "" && entry.modelData.checkState === Qt.Unchecked
                    x: Theme.scaled(9)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.iconMedium
                    height: width
                    sourceSize: Qt.size(width * 2, height * 2)
                    fillMode: Image.PreserveAspectFit
                    source: entry.modelData.icon
                    opacity: row.enabled ? 1 : 0.5
                }

                Text {
                    id: label
                    anchors.left: parent.left
                    anchors.leftMargin: root.marked ? Theme.scaled(18) + Theme.iconMedium : Theme.scaled(9)
                    anchors.right: more.visible ? more.left : parent.right
                    anchors.rightMargin: Theme.scaled(9)
                    anchors.verticalCenter: parent.verticalCenter
                    text: entry.modelData.text
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightMedium
                    color: row.enabled ? Theme.textHi : Theme.textDisabled
                    Accessible.ignored: true
                }

                Sym {
                    id: more
                    visible: entry.modelData.hasChildren
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(7)
                    anchors.verticalCenter: parent.verticalCenter
                    name: entry.unfolded ? "expand_less" : "expand_more"
                    size: Theme.iconMedium
                    color: Theme.textMid
                }

                MouseArea {
                    id: mouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: entry.use()
                }
            }

            Rectangle {
                visible: entry.unfolded && nested.item !== null
                width: parent.width
                height: visible ? nested.implicitHeight + Theme.scaled(6) : 0
                radius: Theme.controlMarkRadius
                color: Theme.controlWell

                // By its address: a file can't hold itself.
                Loader {
                    id: nested
                    x: Theme.scaled(3)
                    y: Theme.scaled(3)
                    width: parent.width - x * 2
                    active: entry.unfolded
                    Component.onCompleted: if (entry.modelData.hasChildren) setSource("TrayMenuList.qml", { menu: entry.modelData })

                    Connections {
                        target: nested.item
                        ignoreUnknownSignals: true

                        function onChosen() {
                            root.chosen();
                        }

                        function onReached(y: real, height: real) {
                            root.reached(entry.y + row.height + y, height);
                        }
                    }
                }
            }
        }
    }
}
