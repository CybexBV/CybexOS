import QtQuick
import "../../Common"

// Static signal traces. No animation clock or polling while the panel is open.
Canvas {
    id: root
    readonly property color ink: Island.ink
    readonly property color end: Theme.ok
    onInkChanged: requestPaint()
    onEndChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    onPaint: {
        const ctx = getContext("2d");
        ctx.reset();
        ctx.scale(width / 824, height / 114);
        const stroke = ctx.createLinearGradient(0, 0, 824, 0);
        stroke.addColorStop(0, ink);
        stroke.addColorStop(0.52, Theme.dark ? "#a093ff" : "#6b55b9");
        stroke.addColorStop(1, end);
        ctx.fillStyle = stroke;
        ctx.globalAlpha = 0.095;
        ctx.fillRect(0, 0, 824, 114);
        ctx.globalCompositeOperation = "destination-in";
        const fade = ctx.createLinearGradient(0, 0, 0, 114);
        fade.addColorStop(0, "transparent");
        fade.addColorStop(0.55, "black");
        fade.addColorStop(1, "transparent");
        ctx.globalAlpha = 1;
        ctx.fillStyle = fade;
        ctx.fillRect(0, 0, 824, 114);
        ctx.globalCompositeOperation = "source-over";
        ctx.strokeStyle = stroke;
        ctx.lineWidth = 0.8;
        ctx.globalAlpha = 0.15;
        for (let i = 0; i < 32; ++i) {
            ctx.beginPath();
            ctx.moveTo(-20, 72 + i);
            ctx.bezierCurveTo(105, 121 - i, 166, 52 + i * 1.8, 315, 86 + i * 0.38);
            ctx.bezierCurveTo(464, 120 - i, 490, 112 - i * 1.6, 629, 76 + i * 0.9);
            ctx.bezierCurveTo(768, 40 + i * 2.5, 755, 116 - i, 845, 84 - i * 0.7);
            ctx.stroke();
        }
    }
}
