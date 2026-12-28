pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/NetworkHelpers.js" as NetworkHelpers

// One direction of the speed test: the number, and under it the line of what
// was measured, which grows as it is.
Rectangle {
    id: root

    property string glyph: ""
    property string label: ""
    property color tint: Theme.accent
    // Megabits a second; below zero, nothing yet.
    property real value: -1
    // What was measured so far, and how many there will be.
    property var samples: []
    property int expected: 1

    width: parent ? parent.width : implicitWidth
    implicitHeight: words.y + words.implicitHeight + line.height
    height: implicitHeight
    radius: Theme.controlTileRadius
    color: Theme.controlTile
    Accessible.role: Accessible.StaticText
    Accessible.name: label
    Accessible.description: value < 0 ? "" : I18n.format("%1 megabits per second", [NetworkHelpers.speedText(value)])

    Column {
        id: words
        x: Theme.scaled(13)
        y: Theme.scaled(11)
        width: parent.width - x * 2

        Row {
            spacing: Theme.iconTextSpacing

            Sym {
                anchors.verticalCenter: parent.verticalCenter
                name: root.glyph
                size: Theme.iconSmall
                color: Theme.textMid
            }
            Text {
                text: root.label
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
                color: Theme.textMid
            }
        }

        Row {
            spacing: Theme.scaled(5)

            Text {
                id: number
                objectName: "speedNumber"
                text: root.value < 0 ? "–" : NetworkHelpers.speedText(root.value)
                font.family: Theme.fontMenu
                font.pixelSize: Theme.fontReading
                font.weight: Theme.weightSemibold
                font.letterSpacing: -0.6
                font.features: Theme.tabularNumberFeatures
                color: Theme.textHi
            }
            Text {
                anchors.baseline: number.baseline
                text: I18n.tr("Mbit/s")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                color: Theme.textMid
            }
        }
    }

    // Drawn only when there is something new, so a finished test draws nothing.
    Canvas {
        id: line
        objectName: "speedLine"
        readonly property var points: NetworkHelpers.speedLine(root.samples, root.expected, width, height)
        width: parent.width
        height: Theme.scaled(40)
        anchors.bottom: parent.bottom
        onPointsChanged: requestPaint()
        onWidthChanged: requestPaint()

        Connections {
            target: root
            function onTintChanged() { line.requestPaint(); }
        }

        onPaint: {
            const context = getContext("2d");
            context.reset();
            if (points.length < 2)
                return;
            // The tile's own lower corners.
            const corner = Math.min(root.radius, height);
            context.beginPath();
            context.moveTo(0, 0);
            context.lineTo(width, 0);
            context.lineTo(width, height - corner);
            context.arcTo(width, height, width - corner, height, corner);
            context.lineTo(corner, height);
            context.arcTo(0, height, 0, height - corner, corner);
            context.closePath();
            context.clip();
            const trace = () => {
                context.beginPath();
                context.moveTo(points[0].x, points[0].y);
                for (let i = 1; i < points.length; i++)
                    context.lineTo(points[i].x, points[i].y);
            };
            trace();
            context.lineTo(points[points.length - 1].x, height);
            context.lineTo(points[0].x, height);
            context.closePath();
            context.fillStyle = Qt.rgba(root.tint.r, root.tint.g, root.tint.b, 0.22);
            context.fill();
            trace();
            context.lineWidth = 2;
            context.lineJoin = "round";
            context.lineCap = "round";
            context.strokeStyle = root.tint;
            context.stroke();
        }
    }
}
