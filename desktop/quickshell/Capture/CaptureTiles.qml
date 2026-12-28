pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/KeybindEditor.js" as KeybindEditor

// Seven ways to capture: the pictures in a row of three, then films, text and
// a colour in a row of four. The arrows go from one to the next.
Item {
    id: root

    readonly property color pictures: "#286dd7"
    readonly property color films: "#d33953"
    readonly property color readings: "#7851bd"
    readonly property string filming: CaptureStudio.filmsInSoftware
        ? I18n.tr("This computer films with its processor. A small area stays smooth.") : ""
    readonly property var tools: [
        { glyph: "scan", tint: pictures, label: I18n.tr("Part or window"),
            argv: ["screenshot", "region"], binding: "capture.region", usual: "Print" },
        { glyph: "monitor", tint: pictures, label: I18n.tr("Whole screen"),
            argv: ["screenshot", "fullscreen"], binding: "capture.screenshot-the-whole-screen", usual: "SHIFT + Print" },
        { glyph: "arrow_downward", tint: pictures, label: I18n.tr("A long page"),
            argv: ["screenshot", "scroll"], binding: "capture.scrolling-screenshot", usual: "ALT + Print" },
        { glyph: "videocam", tint: films, label: I18n.tr("Film the screen"), caution: filming,
            argv: ["screen-record"], binding: "capture.start-or-stop-screen-recording", usual: "SUPER + SHIFT + grave" },
        { glyph: "photo_camera", tint: films, label: I18n.tr("With you in it"), caution: filming,
            argv: ["screen-record", "--webcam"], note: I18n.tr("From your camera") },
        { glyph: "qr_code_2", tint: readings, label: I18n.tr("Text or QR"),
            argv: ["screen-ocr"], binding: "capture.copy-text-or-qr-code-from-a-region", usual: "SUPER + SHIFT + O" },
        { glyph: "palette", tint: readings, label: I18n.tr("A colour"),
            argv: ["color-picker"], binding: "capture.pick-a-colour", usual: "SUPER + SHIFT + C" }
    ]
    // Where the second row's names no longer fit, it is two rows of two.
    readonly property int perRow: width < Theme.scaled(440) ? 2 : 4
    readonly property var lines: [[0, 1, 2], ...(perRow === 4 ? [[3, 4, 5, 6]] : [[3, 4], [5, 6]])]
    readonly property real gap: Theme.controlGap
    property real tall: 0
    signal leftUp()
    signal leftDown()

    height: lines.length * (tall + gap) - gap
    implicitHeight: height

    // The keys as they are set now; the usual ones until those have been read.
    function keysOf(tool) {
        if (!tool.binding)
            return [];
        if (!Keybindings.loaded)
            return KeybindEditor.display(tool.usual);
        const bound = Keybindings.keysFor(tool.binding);
        const keys = bound.find(one => KeybindEditor.same(one, tool.usual)) || bound[0];
        return keys ? KeybindEditor.display(keys) : [];
    }

    function tileAt(index: int): var {
        return tiles.itemAt(index);
    }

    function takeFocus(index) {
        const tile = tileAt(index);
        if (tile)
            tile.forceActiveFocus();
    }

    function measure() {
        let most = 0;
        for (let i = 0; i < tiles.count; i++) {
            const tile = tileAt(i);
            most = Math.max(most, tile ? tile.implicitHeight : 0);
        }
        tall = most;
    }

    // To the tile beside it, or above or under its middle.
    function step(from, key) {
        const line = lines.findIndex(one => one.includes(from));
        const beside = from + (key === Qt.Key_Left ? -1 : key === Qt.Key_Right ? 1 : 0);
        if (beside !== from) {
            takeFocus(Math.max(0, Math.min(tools.length - 1, beside)));
            return;
        }
        const next = lines[line + (key === Qt.Key_Up ? -1 : 1)];
        if (!next) {
            if (key === Qt.Key_Up)
                leftUp();
            else
                leftDown();
            return;
        }
        const middle = tileAt(from).x + tileAt(from).width / 2;
        takeFocus(next.reduce((best, one) => Math.abs(tileAt(one).x + tileAt(one).width / 2 - middle)
            < Math.abs(tileAt(best).x + tileAt(best).width / 2 - middle) - 1 ? one : best));
    }

    Claim {
        active: root.visible && !Keybindings.loaded
        onClaimed: Keybindings.refresh()
    }

    Repeater {
        id: tiles
        model: root.tools.length

        delegate: CaptureTile {
            id: tile

            required property int index
            readonly property var tool: root.tools[index]
            readonly property int line: root.lines.findIndex(one => one.includes(index))
            readonly property int among: root.lines[line].length
            readonly property real room: (root.width - root.gap * (among - 1)) / among

            objectName: "capture-" + tool.argv.join("-").replace("--", "")
            x: root.lines[line].indexOf(index) * (room + root.gap)
            y: line * (root.tall + root.gap)
            width: room
            height: root.tall
            glyph: tool.glyph
            tint: tool.tint
            label: tool.label
            note: tool.note || ""
            caution: tool.caution || ""
            keys: root.keysOf(tool)
            onImplicitHeightChanged: root.measure()
            Component.onCompleted: root.measure()
            onChosen: CaptureStudio.runCapture(tool.argv)
            Keys.onUpPressed: root.step(index, Qt.Key_Up)
            Keys.onDownPressed: root.step(index, Qt.Key_Down)
            Keys.onLeftPressed: root.step(index, Qt.Key_Left)
            Keys.onRightPressed: root.step(index, Qt.Key_Right)
        }
    }
}
