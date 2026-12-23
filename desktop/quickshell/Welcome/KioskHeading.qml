pragma ComponentBehavior: Bound
import QtQuick

// installer/kiosk/ui/widgets.slint, Heading: the one very large line of a
// step, or two. The lines sit 0.86 of the size apart, `y` is the top of the
// first line's capitals, and the letters start on the margin rather than a
// little inside it. What is too long for its width (Dutch, a long name) is
// set smaller, never cut off.
Item {
    id: root
    // One text; a line break in it starts the second line.
    property string text: ""
    property real size: 84
    readonly property var lines: text.split("\n")
    readonly property real fitted: size * Math.min(1, width / Math.max(1, measure.implicitWidth))
    implicitHeight: Kiosk.px(lines.length * fitted * 0.86)
    Accessible.role: Accessible.Heading
    Accessible.name: lines.join(" ")

    component Line: KioskText {
        font.weight: Font.Bold
        font.letterSpacing: -Kiosk.px(size * 0.05)
        Accessible.ignored: true
    }
    Line { id: measure; visible: false; text: root.text; size: root.size }
    Repeater {
        model: root.lines
        delegate: Line {
            id: line
            required property string modelData
            required property int index
            x: -Kiosk.px(line.size * 0.05)
            y: (index * 0.86 - 0.208) * Kiosk.px(line.size)
            text: modelData
            size: root.fitted
        }
    }
}
