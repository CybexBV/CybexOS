import QtQuick
import "../Common"

// The light on the choice taken, as over the installer's groups of apps
// (screens/software.slint, Beam): it stands on the rule under the choice,
// widest and brightest there, and fades upwards. Painted once for its size.
Item {
    id: root
    property bool lit: false
    opacity: lit ? 1 : 0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: Theme.panelFadeDuration } }
    Accessible.ignored: true
    Canvas {
        id: light
        anchors.fill: parent
        anchors.leftMargin: -Kiosk.px(26)
        anchors.rightMargin: -Kiosk.px(26)
        anchors.bottomMargin: -Kiosk.px(26)
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            const context = getContext("2d");
            const floor = height - Kiosk.px(26);
            const fade = (gradient, stops) => {
                for (const [at, alpha] of stops) gradient.addColorStop(at, Qt.rgba(0.953, 0.949, 0.925, alpha));
                return gradient;
            };
            context.reset();
            // The shaft: soft at both sides, then faded towards the top.
            context.fillStyle = fade(context.createLinearGradient(0, 0, width, 0),
                [[0.08, 0], [0.16, 0.05], [0.24, 0.17], [0.32, 0.31], [0.42, 0.38], [0.58, 0.38], [0.68, 0.31], [0.76, 0.17], [0.84, 0.05], [0.92, 0]]);
            context.fillRect(0, 0, width, floor);
            context.globalCompositeOperation = "destination-in";
            context.fillStyle = fade(context.createLinearGradient(0, 0, 0, floor),
                [[0, 0], [0.25, 0.1], [0.5, 0.28], [0.75, 0.6], [1, 1]]);
            context.fillRect(0, 0, width, floor);
            // The glow where it meets the rule, also a little below it.
            context.globalCompositeOperation = "source-over";
            for (const [reach, strength] of [[Kiosk.px(26), 0.2], [Kiosk.px(70), 0.16]]) {
                context.save();
                context.translate(width / 2, floor);
                context.scale(1, reach / (width / 2));
                context.fillStyle = fade(context.createRadialGradient(0, 0, 0, 0, 0, width / 2),
                    [[0, strength], [0.3, strength * 0.8], [0.6, strength * 0.36], [0.85, strength * 0.07], [1, 0]]);
                context.fillRect(-width / 2, -width / 2, width, reach > Kiosk.px(26) ? width / 2 : width);
                context.restore();
            }
        }
    }
    Rectangle {
        anchors.bottom: parent.bottom
        anchors.bottomMargin: -Kiosk.px(1)
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width - Kiosk.px(8)
        height: Kiosk.px(4)
        radius: height / 2
        color: "#ffffff"
    }
}
