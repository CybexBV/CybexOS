import QtQuick
import "../Common"
import "../Popovers/Drawer"

// One line on a tile of a window (Settings, Software, Software Update): its
// mark or an app's icon, a name, a quiet line under it, and what belongs to
// it at its end (its children). `pressable` when the whole line does
// something.
Rectangle {
    id: root

    property string glyph: ""
    property color tint: "#525c72"
    // An app's own icon, instead of a mark.
    property string icon: ""
    // Or something else that draws itself, as wide as a mark.
    property Component lead: null
    property string title: ""
    property string detail: ""
    property color detailColor: Theme.textMid
    // As many lines as the quiet line may take.
    property int detailLines: 3
    // Says there is more behind it, or under it.
    property string endGlyph: ""
    property bool pressable: false
    property string accessibleName: title
    // Search landed here: a short wash over the whole line.
    property bool highlighted: false
    default property alias extras: end.data
    signal pressed()

    readonly property bool marked: glyph !== "" || icon !== "" || lead !== null
    readonly property real textX: marked ? Theme.scaled(9.5) * 2 + Theme.scaled(26) : Theme.scaled(10)

    width: parent ? parent.width : implicitWidth
    implicitHeight: Math.max(Theme.scaled(40), words.implicitHeight + Theme.scaled(12))
    height: implicitHeight
    radius: Theme.concentricRadius(Theme.controlTileRadius, Theme.scaled(3))
    color: highlighted ? Theme.accentAlpha(0.16) : pressable && mouse.containsMouse ? Theme.controlTileHover : "transparent"
    border.width: Theme.focusWidth(activeFocus)
    border.color: Theme.focusRing
    activeFocusOnTab: pressable && enabled && visible
    Accessible.role: pressable ? Accessible.Button : Accessible.StaticText
    Accessible.name: accessibleName
    Accessible.description: detail
    Accessible.onPressAction: if (root.pressable && root.enabled) root.pressed()

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    Keys.onPressed: event => {
        if (!root.pressable || !root.activeFocus)
            return;
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.pressed();
            event.accepted = true;
        }
    }

    // Under everything at its end, so a press on a button there is that
    // button's.
    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.pressable
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            root.forceActiveFocus();
            root.pressed();
        }
    }

    ControlMark {
        visible: root.glyph !== "" && root.icon === ""
        x: Theme.scaled(9.5)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(26)
        glyph: root.glyph
        glyphSize: Theme.scaled(15, Theme.typeScale)
        tint: root.tint
        on: true
    }

    Image {
        visible: root.icon !== ""
        x: Theme.scaled(9.5)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(26)
        height: width
        source: root.icon
        sourceSize: Qt.size(96, 96)
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        smooth: true
    }

    Loader {
        active: root.lead !== null
        x: Theme.scaled(9.5)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.scaled(26)
        height: width
        sourceComponent: root.lead
    }

    Column {
        id: words
        x: root.textX
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(0, end.x - x - (end.width > 0 ? Theme.controlSpacing : 0))
        opacity: root.enabled ? 1 : 0.45

        Text {
            width: parent.width
            text: root.title
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            Accessible.ignored: true
        }

        Text {
            width: parent.width
            visible: text !== ""
            text: root.detail
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: root.detailLines
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: root.detailColor
            Accessible.ignored: true
        }
    }

    Row {
        id: end
        anchors.right: chevron.left
        anchors.rightMargin: chevron.visible && childrenRect.width > 0 ? Theme.scaled(6) : 0
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(5)
    }

    Sym {
        id: chevron
        visible: root.endGlyph !== ""
        anchors.right: parent.right
        anchors.rightMargin: visible ? Theme.scaled(10) : Theme.scaled(7)
        anchors.verticalCenter: parent.verticalCenter
        width: visible ? implicitWidth : 0
        name: root.endGlyph
        size: Theme.iconMedium
        color: Theme.textMid
    }
}
