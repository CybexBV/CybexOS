pragma ComponentBehavior: Bound
import QtQuick

// Pointer-reactive chamfered specular glass rim + quiet optical micro-grain.
// Stays at 0 fps when the pointer is still or away, and unloads completely
// when optical effects are off or the software backend is in use.
Item {
    id: root

    property real radius: Theme.panelRadius
    property real rimStrength: 0.45
    property real grainStrength: 0.4
    property bool trackPointer: true
    property bool hoveredOverride: false
    property point pointerOverride: Qt.point(width * 0.5, 0)

    readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Unknown && !Theme.softwareRenderer
    readonly property bool active: Theme.opticalEffects && visible && gpuReady
        && width > 2 && height > 2
    readonly property bool pointerHovered: trackPointer ? rimHover.hovered : hoveredOverride
    property real hoverLevel: pointerHovered ? 1.0 : 0.0
    property point lastPointer: Qt.point(width * 0.5, 0)

    Behavior on hoverLevel {
        enabled: Theme.opticalEffects
        NumberAnimation {
            duration: Theme.steady
            easing.type: Easing.OutCubic
        }
    }

    onPointerOverrideChanged: {
        if (!trackPointer && hoveredOverride)
            lastPointer = pointerOverride;
    }

    // On the card the rim lies over, not on the rim: Qt gives hover to the
    // topmost sibling alone, whatever `blocking` says, so a handler up here
    // left everything on the card without any (tests/qml/tst_optical_rim.qml).
    HoverHandler {
        id: rimHover
        parent: root.parent
        enabled: root.active && root.trackPointer
        blocking: false
        onPointChanged: {
            if (hovered && root.parent)
                root.lastPointer = root.mapFromItem(root.parent, point.position.x, point.position.y);
        }
    }

    Loader {
        anchors.fill: parent
        active: root.active
        sourceComponent: ShaderEffect {
            readonly property color u_accent: Theme.accent
            readonly property vector2d u_size: Qt.vector2d(width, height)
            readonly property vector2d u_pointer: Qt.vector2d(root.lastPointer.x, root.lastPointer.y)
            readonly property real u_radius: root.radius
            readonly property real u_hover: root.hoverLevel
            readonly property real u_dark: Theme.dark ? 1.0 : 0.0
            readonly property real u_rimStrength: root.rimStrength
            readonly property real u_grainStrength: root.grainStrength

            fragmentShader: Qt.resolvedUrl("../Shaders/specular_rim.frag.qsb")
        }
    }
}
