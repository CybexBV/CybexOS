pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import "TablerGlyphs.js" as Tabler
import "NerdGlyphs.js" as NerdFontGlyphs
import "MotionHelpers.js" as MotionHelpers

// One Tabler icon in a stable square slot. Keep the semantic name API so
// built-ins and user plugins migrate together. Unknown names draw help-circle;
// empty names draw nothing. The registry is checked against the bundled outline TTF.
Item {
    id: root

    property string name: ""
    property real size: 16
    property color color: Theme.icon
    property bool animateColor: true
    property int horizontalAlignment: Text.AlignHCenter
    // Legacy plugin properties are accepted but intentionally have no visual
    // effect. All interface icons use outlines with one consistent stroke.
    property real fill: 0
    property bool animateFill: false
    property real symWeight: 500
    property real grade: 0

    readonly property var glyph: Tabler.resolve(name)
    // Icon style "terminal": the same mark as a JetBrainsMono Nerd Font
    // glyph (NerdGlyphs.js), drawn at the optical size of the Tabler mark
    // it replaces: both inks are measured and the Nerd Font glyph's pixel
    // size chosen to match the Tabler ink's area. Unmapped names keep
    // Tabler, so the two sets sit level side by side.
    readonly property string nerdGlyph: Settings.iconStyle === "terminal" && name !== ""
        ? NerdFontGlyphs.resolve(Tabler.canonical(name)) : ""
    readonly property bool nerdDrawn: nerdGlyph !== ""
    readonly property bool isSpinner: glyph.outline === Tabler.GLYPHS["loader-2"].outline
    implicitWidth: size
    implicitHeight: size

    // A mark that shows a state (the signal, the bell, the volume) blends
    // into its next form instead of jumping there. Off unless asked for: a
    // list that reuses its rows gives them new names all the time.
    property bool blend: false
    property string drawnName: ""
    property Item outgoing: null
    property real markOpacity: 1
    property real markScale: 1

    onNameChanged: {
        const before = drawnName;
        drawnName = name;
        endBlend();
        if (blend && visible && before !== "" && name !== "" && before !== name && !Theme.reducedMotion
                && !isSpinner && Tabler.canonical(before) !== "loader-2")
            outgoing = blendComponent.createObject(root, {
                before: before, ink: color,
                steady: MotionHelpers.sameMeter(Tabler.canonical(before), Tabler.canonical(name))
            });
    }
    Component.onCompleted: drawnName = name

    function endBlend() {
        if (outgoing)
            outgoing.destroy();
        outgoing = null;
        markOpacity = 1;
        markScale = 1;
    }

    // The mark it was, on its way out over the new one. It exists only for
    // the blend.
    Component {
        id: blendComponent

        Item {
            id: ghost
            required property string before
            required property color ink
            // The two share most of their lines, which then hold still.
            required property bool steady

            anchors.fill: parent

            // By URL: a type cannot name itself.
            Loader {
                anchors.fill: parent
                Component.onCompleted: setSource(Qt.resolvedUrl("Sym.qml"), {
                    name: ghost.before, size: root.size, color: ghost.ink,
                    animateColor: false, horizontalAlignment: root.horizontalAlignment
                })
            }

            ParallelAnimation {
                running: true
                onFinished: root.endBlend()

                NumberAnimation {
                    target: root
                    property: "markOpacity"
                    from: 0
                    to: 1
                    duration: Theme.blendDuration
                    easing.type: Easing.OutCubic
                }
                NumberAnimation {
                    target: root
                    property: "markScale"
                    from: ghost.steady ? 1 : 0.82
                    to: 1
                    duration: Theme.blendDuration
                    easing.type: Easing.OutCubic
                }
                SequentialAnimation {
                    PauseAnimation { duration: ghost.steady ? Theme.quick / 2 : 0 }
                    ParallelAnimation {
                        NumberAnimation {
                            target: ghost
                            property: "opacity"
                            to: 0
                            duration: Theme.leaveDuration
                            easing.type: Easing.InOutQuad
                        }
                        NumberAnimation {
                            target: ghost
                            property: "scale"
                            to: ghost.steady ? 1 : 0.82
                            duration: Theme.leaveDuration
                            easing.type: Easing.InOutQuad
                        }
                    }
                }
            }
        }
    }

    // Measured a hundred times larger: tight bounds come back in whole
    // pixels, which at icon sizes rounds away up to a tenth of the mark.
    readonly property real inkMetricsSize: size * 100
    TextMetrics {
        id: tablerRef
        font.family: TablerIcons.outline.name
        font.pixelSize: root.inkMetricsSize
        font.weight: Font.Normal
        text: root.nerdDrawn ? root.glyph.outline : ""
    }
    TextMetrics {
        id: nerdRef
        font.family: Theme.fontNerdIcons
        font.pixelSize: root.inkMetricsSize
        font.weight: Font.Normal
        text: root.nerdGlyph
    }
    readonly property real drawSize: {
        if (!nerdDrawn)
            return size;
        const tw = tablerRef.tightBoundingRect.width;
        const th = tablerRef.tightBoundingRect.height;
        const nw = nerdRef.tightBoundingRect.width;
        const nh = nerdRef.tightBoundingRect.height;
        if (tw <= 0 || th <= 0 || nw <= 0 || nh <= 0)
            return size;
        // Match the inks' area, not the longer side: a wide stand-in for a
        // square mark would otherwise come out visibly small.
        return Math.min(size * Math.sqrt((tw * th) / (nw * nh)), size * 1.6);
    }

    Behavior on color {
        enabled: root.animateColor
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    // Tabler's font starts every glyph at the left edge of a full-width box, so
    // a narrow icon (×, dots, minus) would sit left of the slot's centre by up to
    // a fifth of its size. Centre the drawn ink instead; vertically the glyphs
    // are already centred. An explicit alignment is honoured as it was.
    readonly property bool centreInk: root.horizontalAlignment === Text.AlignHCenter
    TextMetrics {
        id: ink
        font.family: root.nerdDrawn ? Theme.fontNerdIcons : TablerIcons.outline.name
        font.pixelSize: root.drawSize
        font.weight: Font.Normal
        text: root.nerdDrawn ? root.nerdGlyph : root.glyph.outline
    }

    Text {
        id: mark
        opacity: root.markOpacity
        transform: Scale {
            origin.x: root.width / 2 - mark.x
            origin.y: root.height / 2
            xScale: root.markScale
            yScale: root.markScale
        }
        x: root.centreInk ? (root.width - ink.tightBoundingRect.width) / 2 - ink.tightBoundingRect.x : 0
        width: root.centreInk ? Math.max(implicitWidth, root.width) : root.width
        height: root.height
        visible: (root.nerdDrawn || TablerIcons.ready) && !root.isSpinner
        text: root.nerdDrawn ? root.nerdGlyph : root.glyph.outline
        font.family: root.nerdDrawn ? Theme.fontNerdIcons : TablerIcons.outline.name
        font.pixelSize: root.drawSize
        font.weight: Font.Normal
        color: root.color
        horizontalAlignment: root.centreInk ? Text.AlignLeft : root.horizontalAlignment
        verticalAlignment: Text.AlignVCenter
        renderType: Text.QtRendering
        Accessible.ignored: true
    }

    // Tabler loader-2's 24px path is M12 3a9 9 0 1 0 9 9. Draw that
    // arc around the slot's exact center: font baseline rounding can offset
    // the glyph and make it orbit when the enclosing Sym rotates.
    Loader {
        anchors.fill: parent
        active: root.isSpinner
        sourceComponent: Shape {
            preferredRendererType: Shape.CurveRenderer
            Accessible.ignored: true

            ShapePath {
                strokeColor: root.color
                strokeWidth: root.size / 12
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap

                PathAngleArc {
                    centerX: root.width / 2
                    centerY: root.height / 2
                    radiusX: root.size * 3 / 8
                    radiusY: radiusX
                    startAngle: -90
                    sweepAngle: -270
                }
            }
        }
    }
}
