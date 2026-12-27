pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// Right-hand live preview pane for the split-pane launcher. Activates only
// when the launcher is open and the selected row benefits from a rich preview
// (window capture, clipboard image/text/color, or file).
// Zero background processes or ScreencopyView captures run while closed.
Item {
    id: root

    property var row: null
    property bool active: false
    // Behind the menu.
    property bool dimmed: false
    // One of the row's menu entries, from a button here.
    signal act(string id)

    opacity: dimmed ? 0.4 : 1
    Behavior on opacity { NumberAnimation { duration: Theme.quick } }

    readonly property string kind: row ? String(row.kind || "") : ""
    readonly property bool isWindow: kind === "window" && !!(row && row.win)
    readonly property bool isClipboardImage: kind === "clipboard" && !!(row && row.thumbnail)
    readonly property bool isClipboardText: kind === "clipboard" && !(row && row.thumbnail)
    readonly property bool isFile: kind === "file" && !!(row && row.path)

    readonly property string rowKey: {
        if (!row)
            return "";
        if (isWindow)
            return "w:" + (row.win.address || row.title || "");
        if (kind === "clipboard")
            // History rows carry their cliphist line as `raw` (LauncherProviders.js).
            return "c:" + (row.pinId || row.raw || row.title || "");
        if (isFile)
            return "f:" + row.path;
        return kind + ":" + (row.title || "");
    }

    property string clipText: ""
    property int clipChars: 0
    property int clipLines: 0
    property string ocrState: "" // "" | "busy" | "copied" | "empty" | "error"
    readonly property bool ocrCopied: ocrState === "copied"
    property var fileMeta: null
    // Prefer the compiled native file-preview helper on PATH; fall back
    // cleanly to scripts/file-preview.py when unavailable.
    property bool nativeFilePreviewAvailable: true

    // Parse #RGB, #RRGGBB, or rgb(r,g,b) directly from clipboard text for a live swatch card.
    readonly property var parsedColor: colourOf(clipText !== "" ? clipText : row && isClipboardText ? row.title : "")

    function colourOf(text) {
        const src = String(text || "").trim();
        if (!src || src.length > 40)
            return null;
        let m = /^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$/.exec(src);
        if (m) {
            let hex = m[1];
            if (hex.length === 3)
                hex = hex[0] + hex[0] + hex[1] + hex[1] + hex[2] + hex[2];
            const r = parseInt(hex.slice(0, 2), 16);
            const g = parseInt(hex.slice(2, 4), 16);
            const b = parseInt(hex.slice(4, 6), 16);
            return { hex: "#" + hex.toUpperCase(), r: r, g: g, b: b, qcolor: Qt.rgba(r / 255, g / 255, b / 255, 1) };
        }
        m = /^rgb\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})\s*\)$/i.exec(src);
        if (m) {
            const r = Math.min(255, Number(m[1]));
            const g = Math.min(255, Number(m[2]));
            const b = Math.min(255, Number(m[3]));
            const toHex = n => n.toString(16).padStart(2, "0").toUpperCase();
            return { hex: "#" + toHex(r) + toHex(g) + toHex(b), r: r, g: g, b: b, qcolor: Qt.rgba(r / 255, g / 255, b / 255, 1) };
        }
        return null;
    }

    // "hsl(209, 100%, 65%)"
    function hslOf(colour): string {
        const hue = Math.max(0, colour.qcolor.hslHue);
        return "hsl(" + Math.round(hue * 360) + ", " + Math.round(colour.qcolor.hslSaturation * 100) + "%, "
            + Math.round(colour.qcolor.hslLightness * 100) + "%)";
    }

    function contrastRatio(r1, g1, b1, r2, g2, b2) {
        const lum = (r, g, b) => {
            const c = [r, g, b].map(v => {
                const s = v / 255;
                return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
            });
            return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
        };
        const a = lum(r1, g1, b1);
        const b = lum(r2, g2, b2);
        return ((Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05)).toFixed(1);
    }

    function resetState() {
        fetchDelay.stop();
        clipText = "";
        clipChars = 0;
        clipLines = 0;
        ocrState = "";
        fileMeta = null;
    }

    onActiveChanged: {
        if (!active)
            resetState();
        else
            fetchDelay.restart();
    }

    onRowKeyChanged: {
        resetState();
        if (active && (isClipboardText || isFile))
            fetchDelay.restart();
    }

    function startFilePreview(path, key) {
        filePreviewProc.buf = "";
        filePreviewProc.forKey = key;
        filePreviewProc.forPath = path;
        filePreviewProc.exitSeen = false;
        filePreviewProc.exitCode = -1;
        filePreviewProc.cancelled = false;
        filePreviewProc.usedNative = root.nativeFilePreviewAvailable;
        filePreviewProc.command = root.nativeFilePreviewAvailable
            ? ["cybexos-file-preview", path]
            : ["python3", "-B", Quickshell.shellPath("scripts/file-preview.py"), path];
        filePreviewProc.running = true;
    }

    Timer {
        id: fetchDelay
        interval: 90
        onTriggered: {
            if (!root.active || !root.row)
                return;
            // A fetch still running is for a row the selection has left: stop
            // it and try again, rather than leave this row without a preview.
            if ((root.isClipboardText && clipDecodeProc.running) || (root.isFile && filePreviewProc.running)) {
                clipDecodeProc.running = false;
                filePreviewProc.cancelled = true;
                filePreviewProc.running = false;
                fetchDelay.restart();
                return;
            }
            if (root.isClipboardText && !clipDecodeProc.running) {
                clipDecodeProc.buf = "";
                clipDecodeProc.forKey = root.rowKey;
                if (root.row.pinId)
                    clipDecodeProc.command = ["python3", "-B", Quickshell.shellPath("scripts/clipboard-tool.py"),
                        "decode-pin", String(root.row.pinId)];
                else if (root.row.raw)
                    clipDecodeProc.command = ["python3", "-B", Quickshell.shellPath("scripts/clipboard-tool.py"),
                        "decode-line", String(root.row.raw)];
                else
                    return;
                clipDecodeProc.running = true;
            } else if (root.isFile && !filePreviewProc.running) {
                root.startFilePreview(String(root.row.path), root.rowKey);
            }
        }
    }

    Process {
        id: clipDecodeProc
        property string buf: ""
        property string forKey: ""
        stdout: SplitParser { onRead: line => { clipDecodeProc.buf += line; } }
        onRunningChanged: {
            if (running || forKey !== root.rowKey || !root.active)
                return;
            try {
                const data = JSON.parse(buf);
                root.clipText = String(data.text || "");
                root.clipChars = Number(data.chars || 0);
                root.clipLines = Number(data.lines || 0);
            } catch (e) {}
        }
    }

    Process {
        id: filePreviewProc
        property string buf: ""
        property string forKey: ""
        property string forPath: ""
        property bool exitSeen: false
        property int exitCode: -1
        property bool cancelled: false
        property bool usedNative: false
        stdout: SplitParser { onRead: line => { filePreviewProc.buf += line; } }
        onExited: code => {
            filePreviewProc.exitSeen = true;
            filePreviewProc.exitCode = code;
        }
        onRunningChanged: {
            if (running || cancelled || forKey !== root.rowKey || !root.active)
                return;
            if (usedNative && (!exitSeen || (buf === "" && exitCode !== 0))) {
                root.nativeFilePreviewAvailable = false;
                const retryPath = forPath;
                const retryKey = forKey;
                Qt.callLater(() => {
                    if (root.active && root.isFile && root.rowKey === retryKey && !filePreviewProc.running)
                        root.startFilePreview(retryPath, retryKey);
                });
                return;
            }
            try {
                root.fileMeta = JSON.parse(buf);
            } catch (e) {
                root.fileMeta = null;
            }
        }
    }

    Process {
        id: ocrProc
        property string buf: ""
        property string forKey: ""
        stdout: SplitParser { onRead: line => { ocrProc.buf += line; } }
        onRunningChanged: {
            if (running)
                return;
            if (forKey !== root.rowKey)
                return;
            try {
                const data = JSON.parse(buf);
                root.ocrState = data.ok ? "copied" : "empty";
            } catch (e) {
                root.ocrState = "error";
            }
        }
    }

    function runImageOcr() {
        if (!root.isClipboardImage || !root.row.thumbnail || ocrProc.running)
            return;
        root.ocrState = "busy";
        ocrProc.buf = "";
        ocrProc.forKey = root.rowKey;
        ocrProc.command = ["python3", "-B", Quickshell.shellPath("scripts/clipboard-tool.py"),
            "ocr", String(root.row.thumbnail)];
        ocrProc.running = true;
    }

    // Subtle vertical separator between list column and preview pane.
    Rectangle {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 1
        color: Theme.hairline
    }

    Item {
        anchors.fill: parent
        anchors.leftMargin: Theme.scaled(12)
        clip: true

        // ---- Live Window Capture Preview -----------------------------------
        Column {
            visible: root.isWindow
            anchors.fill: parent
            spacing: Theme.scaled(10)

            Item {
                id: winFrame
                width: parent.width
                height: Math.max(Theme.scaled(120), parent.height - winMeta.implicitHeight - Theme.scaled(14))
                clip: true

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.rowRadius
                    color: Theme.chip
                    border.width: Theme.cardEdgeWidth
                    border.color: Theme.cardEdge
                }

                // ScreencopyView sits outside any ClippingRectangle and stops
                // capturing immediately when the launcher closes.
                ScreencopyView {
                    id: winCapture
                    anchors.fill: parent
                    anchors.margins: Theme.scaled(4)
                    captureSource: root.active && root.isWindow && root.row && root.row.win
                        ? root.row.win.wayland : null
                    live: root.active && root.isWindow && root.visible
                    paintCursor: false
                }

                Sym {
                    visible: !winCapture.hasContent
                    anchors.centerIn: parent
                    name: "window"
                    size: Theme.scaled(32)
                    color: Theme.textDim
                }
            }

            Column {
                id: winMeta
                width: parent.width
                spacing: Theme.scaled(3)

                Text {
                    width: parent.width
                    text: root.row ? String(root.row.title || "") : ""
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightSemibold
                    color: Theme.textHi
                    elide: Text.ElideRight
                }

                Text {
                    width: parent.width
                    text: root.row ? String(root.row.subtitle || "") : ""
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    color: Theme.textMid
                    elide: Text.ElideRight
                }
            }
        }

        // ---- Clipboard Image Preview + One-Click OCR -----------------------
        Column {
            visible: root.isClipboardImage
            anchors.fill: parent
            spacing: Theme.scaled(10)

            Rectangle {
                width: parent.width
                height: Math.max(Theme.scaled(120), parent.height - ocrBar.height - Theme.scaled(12))
                radius: Theme.rowRadius
                color: Theme.chip
                border.width: Theme.cardEdgeWidth
                border.color: Theme.cardEdge
                clip: true

                Image {
                    anchors.fill: parent
                    anchors.margins: Theme.scaled(6)
                    source: root.isClipboardImage && root.row && root.row.thumbnail
                        ? root.row.thumbnail : ""
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    smooth: true
                }
            }

            Row {
                id: ocrBar
                spacing: Theme.scaled(7)

                PaneButton {
                    glyph: root.ocrCopied ? "check" : "document_scanner"
                    enabled: root.ocrState !== "busy"
                    label: root.ocrState === "busy" ? I18n.tr("Reading text…")
                        : root.ocrState === "copied" ? I18n.tr("Text copied")
                        : root.ocrState === "empty" ? I18n.tr("No text found")
                        : root.ocrState === "error" ? I18n.tr("The text could not be read")
                        : I18n.tr("Copy text from image")
                    onPressed: root.runImageOcr()
                }
            }
        }

        // ---- Clipboard Text & Live Color Swatch Preview --------------------
        Column {
            visible: root.isClipboardText
            anchors.fill: parent
            spacing: Theme.scaled(8)

            // Live color swatch card when the clipboard text is a hex/RGB color.
            Rectangle {
                visible: root.parsedColor !== null
                width: parent.width
                height: Theme.scaled(92)
                radius: Theme.rowRadius
                color: root.parsedColor ? root.parsedColor.qcolor : "transparent"
                border.width: 1
                border.color: Theme.stroke
            }

            Column {
                visible: root.parsedColor !== null
                width: parent.width

                Repeater {
                    model: root.parsedColor ? [
                        ["HEX", root.parsedColor.hex],
                        ["RGB", "rgb(" + root.parsedColor.r + ", " + root.parsedColor.g + ", " + root.parsedColor.b + ")"],
                        ["HSL", root.hslOf(root.parsedColor)],
                        [I18n.tr("Contrast"), I18n.format("%1 on black, %2 on white", [
                            root.contrastRatio(root.parsedColor.r, root.parsedColor.g, root.parsedColor.b, 0, 0, 0),
                            root.contrastRatio(root.parsedColor.r, root.parsedColor.g, root.parsedColor.b, 255, 255, 255)])]
                    ] : []

                    delegate: Item {
                        id: fact

                        required property var modelData
                        required property int index
                        width: parent.width
                        height: Theme.scaled(27)

                        Rectangle {
                            visible: fact.index > 0
                            width: parent.width
                            height: 1
                            color: Theme.hairlineSoft
                        }

                        Text {
                            x: Theme.scaled(4)
                            anchors.verticalCenter: parent.verticalCenter
                            text: fact.modelData[0]
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            color: Theme.textDim
                        }

                        Text {
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.scaled(4)
                            anchors.verticalCenter: parent.verticalCenter
                            text: fact.modelData[1]
                            font.family: Theme.fontNumeric
                            font.pixelSize: Theme.typography.metadata
                            font.features: Theme.tabularNumberFeatures
                            color: Theme.textHi
                        }
                    }
                }
            }

            Rectangle {
                visible: root.parsedColor === null
                width: parent.width
                height: Math.max(Theme.scaled(80), parent.height - clipFoot.height - Theme.scaled(8))
                radius: Theme.rowRadius
                color: Theme.chip
                border.width: Theme.cardEdgeWidth
                border.color: Theme.cardEdge
                clip: true

                Text {
                    anchors.fill: parent
                    anchors.margins: Theme.scaled(10)
                    text: root.clipText !== "" ? root.clipText
                        : (root.row ? String(root.row.title || "") : "")
                    textFormat: Text.PlainText
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textHi
                    wrapMode: Text.WrapAnywhere
                    elide: Text.ElideRight
                }
            }

            Column {
                id: clipFoot
                width: parent.width
                spacing: Theme.scaled(7)

                Text {
                    visible: root.parsedColor === null
                    width: parent.width
                    text: root.clipChars > 0
                        ? root.clipLines === 1 ? I18n.format("%1 characters", [root.clipChars])
                            : I18n.format("%1 characters, %2 lines", [root.clipChars, root.clipLines]) : " "
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.metadata
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textDim
                    elide: Text.ElideRight
                }

                Row {
                    spacing: Theme.scaled(7)

                    PaneButton {
                        visible: !!root.row && root.row.clip === "link"
                        glyph: "open_in_new"
                        label: I18n.tr("Open link")
                        onPressed: root.act("open-link")
                    }

                    PaneButton {
                        glyph: "pin"
                        label: root.row && root.row.pinned ? I18n.tr("Unpin") : I18n.tr("Pin to top")
                        onPressed: root.act("pin")
                    }
                }
            }
        }

        // ---- File Preview (Image / Text Snippet / Directory) ---------------
        Column {
            visible: root.isFile
            anchors.fill: parent
            spacing: Theme.scaled(8)

            Rectangle {
                width: parent.width
                height: Math.max(Theme.scaled(110), parent.height - fileFoot.implicitHeight - Theme.scaled(12))
                radius: Theme.rowRadius
                color: Theme.chip
                border.width: Theme.cardEdgeWidth
                border.color: Theme.cardEdge
                clip: true

                Image {
                    visible: root.fileMeta !== null && root.fileMeta.kind === "image"
                    anchors.fill: parent
                    anchors.margins: Theme.scaled(6)
                    source: root.fileMeta && root.fileMeta.url ? root.fileMeta.url : ""
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    smooth: true
                }

                Text {
                    visible: root.fileMeta !== null && root.fileMeta.kind === "text"
                    anchors.fill: parent
                    anchors.margins: Theme.scaled(10)
                    text: root.fileMeta && root.fileMeta.preview ? String(root.fileMeta.preview) : ""
                    textFormat: Text.PlainText
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.typography.metadata
                    color: Theme.textHi
                    wrapMode: Text.WrapAnywhere
                    elide: Text.ElideRight
                }

                Text {
                    visible: root.fileMeta !== null && root.fileMeta.kind === "dir"
                    anchors.fill: parent
                    anchors.margins: Theme.scaled(10)
                    text: root.fileMeta && root.fileMeta.entries
                        ? root.fileMeta.entries.join("\n") : ""
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textMid
                    wrapMode: Text.Wrap
                    elide: Text.ElideRight
                }

                Sym {
                    visible: root.fileMeta === null || root.fileMeta.kind === "binary" || root.fileMeta.kind === "missing"
                    anchors.centerIn: parent
                    name: root.row && root.row.glyph ? root.row.glyph : "description"
                    size: Theme.scaled(32)
                    color: Theme.textDim
                }
            }

            Column {
                id: fileFoot
                width: parent.width
                spacing: 2

                Text {
                    width: parent.width
                    text: root.row ? String(root.row.title || "") : ""
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightSemibold
                    color: Theme.textHi
                    elide: Text.ElideRight
                }

                Text {
                    width: parent.width
                    text: root.fileMeta && root.fileMeta.size
                        ? root.fileMeta.mime + " · " + root.fileMeta.size
                        : (root.row ? String(root.row.subtitle || "") : "")
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.metadata
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.textMid
                    elide: Text.ElideRight
                }

                Item { width: 1; height: Theme.scaled(5) }

                Row {
                    spacing: Theme.scaled(7)

                    PaneButton {
                        glyph: "folder_open"
                        label: I18n.tr("Show in Files")
                        onPressed: root.act("show-in-files")
                    }

                    PaneButton {
                        glyph: "content_copy"
                        label: I18n.tr("Copy path")
                        onPressed: root.act("copy-path")
                    }
                }
            }
        }
    }

    component PaneButton: Rectangle {
        id: button

        property string glyph: ""
        property string label: ""
        signal pressed()

        width: buttonRow.implicitWidth + Theme.scaled(18)
        height: Theme.scaled(27)
        radius: Theme.chipRadius
        color: buttonMouse.containsMouse ? Theme.chipHover : Theme.chip
        border.width: 1
        border.color: Theme.stroke
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: button.pressed()

        Row {
            id: buttonRow
            anchors.centerIn: parent
            spacing: Theme.scaled(6)

            Sym {
                anchors.verticalCenter: parent.verticalCenter
                name: button.glyph
                size: Theme.iconSmall
                color: Theme.textMid
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: button.label
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightMedium
                color: Theme.textHi
            }
        }

        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: button.pressed()
        }
    }
}
