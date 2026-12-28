import QtQuick
import "ControlHelpers.js" as ControlHelpers

// The colour a cover is remembered by (ControlHelpers.coverColour), for the
// volume beside it and the light it throws on the Control Center. It looks at
// a thumbnail of sixteen pixels a side, once for each cover.
Item {
    id: root

    property url source: ""
    property color fallback: "transparent"
    property bool known: false
    property color found: fallback
    readonly property color colour: known ? found : fallback

    width: canvas.width
    height: canvas.height
    opacity: 0

    onSourceChanged: {
        known = false;
        look();
    }

    function look() {
        if (String(source) === "")
            return;
        if (canvas.isImageLoaded(source))
            canvas.requestPaint();
        else
            canvas.loadImage(source);
    }

    Canvas {
        id: canvas
        width: 16
        height: 16
        renderStrategy: Canvas.Cooperative
        onImageLoaded: requestPaint()
        onPaint: {
            if (String(root.source) === "" || !isImageLoaded(root.source))
                return;
            const context = getContext("2d");
            context.clearRect(0, 0, width, height);
            context.drawImage(root.source, 0, 0, width, height);
            const seen = ControlHelpers.coverColour(context.getImageData(0, 0, width, height).data);
            root.found = Qt.hsla(seen.h, seen.s, seen.l, 1);
            root.known = true;
        }
    }
}
