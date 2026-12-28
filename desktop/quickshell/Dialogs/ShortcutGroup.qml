pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/KeybindHelpers.js" as KeybindHelpers
import "../Popovers/Drawer"

// One group of shortcuts on the sheet: its mark and name, then what each does
// with its keys at the end of the line.
Rectangle {
    id: root

    // { title, rows: [{ label, combos: [[cap, …], …] }] }
    property var group: ({ title: "", rows: [] })
    // "Group: Label" → "changed" or "user" (ShortcutEditor.sheetMarks).
    property var marks: ({})
    readonly property var face: KeybindHelpers.groupFace(group.title)

    implicitHeight: body.implicitHeight + Theme.scaled(15)
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Theme.controlTile
    Accessible.role: Accessible.Grouping
    Accessible.name: title.text

    Column {
        id: body
        x: Theme.scaled(11)
        y: Theme.scaled(8)
        width: parent.width - x * 2

        Row {
            spacing: Theme.scaled(7)
            bottomPadding: Theme.scaled(4)

            ControlMark {
                width: Theme.scaled(22)
                glyph: root.face.glyph
                glyphSize: Theme.iconSmall
                tint: root.face.colour
                on: true
            }
            Text {
                id: title
                height: Theme.scaled(22)
                verticalAlignment: Text.AlignVCenter
                text: I18n.tr(root.face.name)
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                Accessible.role: Accessible.Heading
                Accessible.name: text
            }
        }

        Repeater {
            model: root.group.rows

            delegate: Item {
                id: row

                required property var modelData
                readonly property string mark: root.marks[root.group.title + ": " + modelData.label] || ""
                // Keys that do not fit beside the words go under them,
                // wrapping between alternatives.
                readonly property bool stacked: words.implicitWidth + keys.across + Theme.controlSpacing > width

                objectName: "shortcut-" + modelData.label
                // Named, not `parent`: closing the sheet clears the outer
                // model, and each row is unparented before its bindings go.
                width: body.width
                height: Math.max(Theme.scaled(27), stacked ? words.implicitHeight + keys.height + Theme.scaled(8) : words.implicitHeight)
                Accessible.role: Accessible.ListItem
                Accessible.name: words.text
                Accessible.description: [modelData.combos.map(combo => combo.join("+")).join(" " + I18n.tr("or") + " "),
                    mark === "user" ? I18n.tr("Set in user.lua") : mark === "changed" ? I18n.tr("Changed in Settings") : ""]
                    .filter(part => part !== "").join(", ")

                Text {
                    id: words
                    y: row.stacked ? Theme.scaled(2) : Math.round((row.height - height) / 2)
                    width: row.stacked ? row.width : Math.max(0, row.width - keys.width - Theme.controlSpacing)
                    rightPadding: dot.visible ? dot.width + Theme.iconTextSpacing : 0
                    text: I18n.actionLabel(row.modelData.label)
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    color: Theme.textMid
                    Accessible.ignored: true
                }

                // Changed in Settings, or in a ring: written by hand.
                Rectangle {
                    id: dot
                    visible: row.mark !== ""
                    x: Math.min(words.contentWidth, words.width - words.rightPadding) + Theme.iconTextSpacing
                    y: words.y + (words.implicitHeight - height) / 2
                    width: Theme.scaled(6)
                    height: width
                    radius: width / 2
                    color: row.mark === "changed" ? Theme.accent : "transparent"
                    border.width: row.mark === "user" ? 1 : 0
                    border.color: Theme.textFaint
                }

                Flow {
                    id: keys

                    readonly property real across: {
                        let total = 0, count = 0;
                        for (const child of children) {
                            if (child.implicitWidth > 0) {
                                total += child.implicitWidth;
                                count++;
                            }
                        }
                        return total + Math.max(0, count - 1) * spacing;
                    }

                    x: row.width - width
                    y: row.stacked ? words.y + words.implicitHeight + Theme.scaled(4) : Math.round((row.height - height) / 2)
                    width: Math.min(row.width, across)
                    spacing: Theme.iconTextSpacing

                    Repeater {
                        model: row.modelData.combos

                        delegate: Row {
                            id: combo

                            required property var modelData
                            required property int index

                            spacing: Theme.scaled(3)

                            Text {
                                visible: combo.index > 0
                                anchors.verticalCenter: parent.verticalCenter
                                rightPadding: Theme.scaled(3)
                                text: I18n.tr("or")
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.secondary
                                color: Theme.textFaint
                                Accessible.ignored: true
                            }
                            Repeater {
                                model: combo.modelData

                                delegate: KeyCap {
                                    required property string modelData
                                    label: modelData
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
