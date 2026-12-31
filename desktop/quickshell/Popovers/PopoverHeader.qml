pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// The one header every popover opens with (docs/shell-states.md, "Popovers"):
// a glyph, an 18 px title, an optional quieter detail ("Updated 10:42") and,
// on the right, the panel's own actions — Add, Clear all, the month arrows.
// Reminders, Notes, Weather and the calendar draw it, so a panel's name always
// sits in the same place and at the same size.
Item {
    id: root

    property string glyph: ""
    property string title: ""
    property color glyphColor: Theme.textMid
    property string detail: ""
    property color detailColor: Theme.textFaint
    // The actions, laid out right to left from the panel's edge.
    default property alias actions: actionRow.data
    readonly property alias titleItem: titleText

    width: parent ? parent.width : 0
    implicitHeight: Math.max(Theme.inlineActionHeight, titleText.implicitHeight,
        actionRow.implicitHeight)

    Sym {
        id: glyphIcon
        visible: root.glyph !== ""
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        width: visible ? implicitWidth : 0
        name: root.glyph
        // Between the medium and large icon steps, to sit with the 18 px title.
        size: Math.round((Theme.iconMedium + Theme.iconLarge) / 2)
        color: root.glyphColor
    }

    Text {
        id: titleText
        anchors.left: glyphIcon.right
        anchors.leftMargin: root.glyph !== "" ? Theme.controlSpacing : 0
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, Math.max(0, root.width - x
            - (detailText.visible ? detailText.implicitWidth + Theme.controlSpacing : 0)
            - (actionRow.width > 0 ? actionRow.width + Theme.controlSpacing : 0)))
        text: root.title
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Island.active && root.width >= Theme.px(580) ? Theme.type(24) : Theme.typography.heading
        font.weight: Theme.weightBold
        color: Theme.textHi
        Accessible.role: Accessible.Heading
        Accessible.name: root.title
    }

    Text {
        id: detailText
        visible: root.detail !== ""
        anchors.right: actionRow.left
        anchors.rightMargin: actionRow.width > 0 ? Theme.controlSpacing : 0
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, Math.max(0, root.width - titleText.x
            - titleText.implicitWidth - Theme.controlSpacing - actionRow.width))
        text: root.detail
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.metadata
        font.features: Theme.tabularNumberFeatures
        color: root.detailColor
    }

    Row {
        id: actionRow
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.controlSpacing
    }
}
