pragma ComponentBehavior: Bound
import QtQuick
import "LauncherNavigation.js" as Navigation

// What else can be done with a result: Ctrl+K, a right click or the footer's
// button opens it over the list's lower corner. Typing in it finds an entry.
Item {
    id: root

    property bool open: false
    property string title: ""
    property string glyph: "bolt"
    property var entries: []
    property int selected: 0
    readonly property var shown: {
        const typed = filter.text.trim().toLowerCase();
        return typed === "" ? entries
            : entries.filter(entry => !entry.separator && label(entry).toLowerCase().indexOf(typed) !== -1);
    }
    readonly property var choices: shown.filter(entry => !entry.separator)

    // How tall the place it opens in must be.
    readonly property real needed: content.implicitHeight + Theme.scaled(16)

    signal chosen(var entry)
    signal closed()

    visible: open

    function label(entry): string {
        // An app's own words ("New private window") come translated already.
        return entry.plain ? entry.label : I18n.tr(entry.label);
    }

    function show(): void {
        filter.text = "";
        // The first is what Enter does without the menu; its neighbour is
        // what someone comes here for.
        selected = Math.min(1, choices.length - 1);
        open = true;
        filter.forceActiveFocus();
    }

    function hide(): void {
        if (!open)
            return;
        open = false;
        closed();
    }

    function choose(entry): void {
        if (!entry)
            return;
        hide();
        chosen(entry);
    }

    function handleKey(event): bool {
        if (event.key === Qt.Key_Escape
                || event.key === Qt.Key_K && event.modifiers & Qt.ControlModifier)
            hide();
        else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab)
            selected = Navigation.wrapSelection(selected, choices.length, 1);
        else if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab)
            selected = Navigation.wrapSelection(selected, choices.length, -1);
        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
            choose(choices[selected]);
        else
            return false;
        return true;
    }

    // A press beside it closes it, and does nothing else.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        hoverEnabled: true
        onClicked: root.hide()
        onWheel: wheel => wheel.accepted = true
    }

    Rectangle {
        id: box

        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(8)
        width: Theme.scaled(276)
        height: Math.min(parent.height - Theme.scaled(8), content.implicitHeight)
        radius: Theme.scaled(10)
        color: Theme.menuBg
        border.width: 1
        border.color: Theme.stroke
        clip: true
        Accessible.role: Accessible.PopupMenu
        Accessible.name: root.title

        MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton }

        Column {
            id: content
            width: parent.width
            topPadding: Theme.scaled(5)
            bottomPadding: Theme.scaled(5)

            Row {
                x: Theme.scaled(11)
                width: parent.width - Theme.scaled(22)
                height: Theme.scaled(26)
                spacing: Theme.scaled(7)

                Sym {
                    id: titleGlyph
                    anchors.verticalCenter: parent.verticalCenter
                    name: root.glyph
                    size: Theme.iconSmall
                    color: Theme.textDim
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - titleGlyph.width - parent.spacing
                    text: root.title
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightSemibold
                    color: Theme.textMid
                    elide: Text.ElideRight
                }
            }

            Rectangle {
                x: Theme.scaled(8)
                width: parent.width - Theme.scaled(16)
                height: Theme.scaled(26)
                radius: Theme.scaled(6)
                color: Theme.chip
                border.width: 1
                border.color: Theme.stroke

                TextInput {
                    id: filter
                    anchors.fill: parent
                    anchors.leftMargin: Theme.scaled(9)
                    anchors.rightMargin: Theme.scaled(9)
                    verticalAlignment: TextInput.AlignVCenter
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textHi
                    selectionColor: Theme.accentSoft
                    selectedTextColor: Theme.textHi
                    clip: true
                    Accessible.name: I18n.tr("Find an action")
                    onTextEdited: root.selected = 0
                    Keys.onPressed: event => event.accepted = root.handleKey(event)

                    Text {
                        visible: filter.text === ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.tr("Find an action")
                        font: filter.font
                        color: Theme.textDim
                    }
                }
            }

            Item { width: 1; height: Theme.scaled(5) }

            Repeater {
                model: root.open ? root.shown : []

                delegate: Item {
                    id: slot

                    required property var modelData
                    readonly property bool line: modelData.separator === true
                    required property int index
                    readonly property int place: root.shown.slice(0, index).filter(entry => !entry.separator).length
                    readonly property bool chosen: !line && place === root.selected
                    readonly property color ink: modelData.danger ? Theme.redText : Theme.textHi

                    x: Theme.scaled(5)
                    width: content.width - Theme.scaled(10)
                    height: line ? Theme.scaled(9) : Theme.scaled(31)
                    Accessible.role: line ? Accessible.Separator : Accessible.MenuItem
                    Accessible.name: line ? "" : root.label(modelData)
                    Accessible.onPressAction: root.choose(root.choices[place])

                    Rectangle {
                        visible: slot.line
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 1
                        color: Theme.hairlineSoft
                    }

                    Rectangle {
                        visible: !slot.line
                        anchors.fill: parent
                        radius: Theme.rowRadius
                        color: !slot.chosen ? "transparent" : slot.modelData.danger ? Theme.redBg : Theme.selectedFill

                        Rectangle {
                            visible: slot.chosen
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.selectedEdgeWidth
                            height: parent.height * 0.55
                            radius: width / 2
                            color: slot.modelData.danger ? Theme.redText : Theme.selectedMark
                        }

                        Sym {
                            id: mark
                            x: Theme.scaled(9)
                            anchors.verticalCenter: parent.verticalCenter
                            name: slot.modelData.glyph || "bolt"
                            size: Theme.iconSmall
                            animateColor: false
                            color: slot.modelData.danger ? Theme.redText : slot.chosen ? Theme.textHi : Theme.textMid
                        }

                        Text {
                            anchors.left: mark.right
                            anchors.leftMargin: Theme.scaled(9)
                            anchors.right: caps.left
                            anchors.rightMargin: Theme.scaled(8)
                            anchors.verticalCenter: parent.verticalCenter
                            text: slot.line ? "" : root.label(slot.modelData)
                            textFormat: Text.PlainText
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            font.weight: Theme.weightMedium
                            color: slot.ink
                            elide: Text.ElideRight
                        }

                        Row {
                            id: caps
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.scaled(7)
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: Theme.scaled(3)

                            Repeater {
                                model: slot.modelData.keys || []
                                delegate: LauncherKeycap {
                                    required property string modelData
                                    label: modelData
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onPositionChanged: root.selected = slot.place
                            onClicked: root.choose(root.choices[slot.place])
                        }
                    }
                }
            }
        }
    }
}
