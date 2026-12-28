import QtQuick
import "../Common"
import "../Popovers"
import "../Popovers/Drawer"

// The window's first line: back (only where there is somewhere to go back
// to), the search, the three tabs, and closing. Updates carries how many of
// your apps a prepared system update changes, or a dot while one waits. Where
// they don't fit beside each other, the search takes a line of its own.
Item {
    id: root

    readonly property alias field: search.input
    readonly property real side: Theme.scaled(10)
    readonly property real lineHeight: Theme.scaled(31)
    readonly property real searchStart: back.visible ? back.x + back.width + Theme.controlGap : side
    readonly property bool stacked: tabs.x - Theme.controlGap - searchStart < Theme.scaled(150)

    function focusSearch(text) {
        field.forceActiveFocus();
        if (text) {
            field.insert(field.cursorPosition, text);
            Software.search(field.text);
        }
    }

    implicitHeight: side + lineHeight + (stacked ? Theme.controlGap + lineHeight : 0) + Theme.scaled(9)

    HeadButton {
        id: back
        objectName: "softwareBack"
        x: root.side
        anchors.verticalCenter: tabs.verticalCenter
        visible: Software.canGoBack
        width: root.lineHeight
        glyph: "arrow-left"
        accessibleName: I18n.tr("Back")
        onClicked: Software.back()
    }

    WellField {
        id: search
        objectName: "softwareSearchBox"
        x: root.stacked ? root.side : root.searchStart
        y: root.stacked ? root.side + root.lineHeight + Theme.controlGap : root.side
        width: root.stacked ? root.width - root.side * 2 : tabs.x - Theme.controlGap - x
        implicitHeight: root.lineHeight
        radius: Theme.controlMarkRadius
        glyph: "search"
        placeholder: I18n.tr("Search apps")
        accessibleName: I18n.tr("Search apps and packages")
        input.objectName: "softwareSearch"
        input.maximumLength: 200
        text: Software.query
        onEdited: Software.search(text)

        DrawerIconButton {
            visible: search.text !== ""
            width: Theme.scaled(26)
            height: width
            glyphSize: Theme.iconSmall
            glyph: "x"
            accessibleName: I18n.tr("Clear search")
            onClicked: {
                Software.search("");
                search.input.forceActiveFocus();
            }
        }
    }

    SegmentedChoice {
        id: tabs
        objectName: "softwareTabs"
        anchors.right: close.left
        anchors.rightMargin: Theme.controlGap
        y: root.side
        natural: true
        repeats: true
        radius: Theme.controlMarkRadius
        trough: Theme.controlWell
        segmentHeight: root.lineHeight - inset * 2
        labelPadding: Theme.scaled(21)
        segmentName: "softwareTab-"
        accessibleName: "Software" // i18n: untranslated (the app's name)
        current: Software.tab
        model: [
            { value: "explore", label: I18n.tr("Explore") },
            { value: "installed", label: I18n.tr("Installed") },
            { value: "updates", label: I18n.tr("Updates"), count: Software.updates.length,
                dot: Software.updates.length === 0 && Updates.hasUpdates,
                spoken: Software.updates.length > 0
                    ? I18n.format("%1, %2 apps with updates", [I18n.tr("Updates"), Software.updates.length]) : I18n.tr("Updates") }
        ]
        onChosen: value => Software.selectTab(value)
    }

    // Closing never interrupts a change in flight; the worker owns it.
    HeadButton {
        id: close
        objectName: "softwareClose"
        anchors.right: parent.right
        anchors.rightMargin: root.side
        anchors.verticalCenter: tabs.verticalCenter
        width: root.lineHeight
        glyph: "close"
        accessibleName: I18n.tr("Close")
        onClicked: Software.close()
    }
}
