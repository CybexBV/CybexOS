pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// Liquid-glass optical sheen for the menubar: overhead frosted volume,
// crisp 1 px specular horizon edge, subtle centre prism shimmer, and a
// pointer-tracking glint along the glass rim. Stays at 0 fps when the pointer
// is still or away, and unloads completely when optical effects are off or on
// a software renderer.
Item {
    id: root

    property real radius: 0
    property bool hovered: false
    property real pointerX: width * 0.5
    property bool bottomBar: false
    property real edgeInset: 0

    readonly property bool gpuReady: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Unknown && !Theme.softwareRenderer
    readonly property bool active: Theme.opticalEffects && visible && gpuReady
        && width > 2 && height > 2
    property real hoverLevel: hovered ? 1.0 : 0.0
    property real smoothPointerX: width * 0.5

    Behavior on hoverLevel {
        enabled: Theme.opticalEffects
        NumberAnimation {
            duration: Theme.steady
            easing.type: Easing.OutCubic
        }
    }

    onPointerXChanged: {
        if (hovered && pointerX >= 0)
            smoothPointerX = pointerX;
    }

    Loader {
        anchors.fill: parent
        active: root.active
        sourceComponent: ShaderEffect {
            readonly property color u_accent: Theme.barAccent
            readonly property vector2d u_size: Qt.vector2d(width, height)
            readonly property real u_pointerX: root.smoothPointerX
            readonly property real u_hover: root.hoverLevel
            readonly property real u_radius: root.radius
            readonly property real u_bottomBar: root.bottomBar ? 1.0 : 0.0
            readonly property real u_dark: Theme.barLightForeground ? 1.0 : 0.0
            readonly property real u_edgeInset: root.edgeInset

            fragmentShader: Qt.resolvedUrl("../Shaders/bar_sheen.frag.qsb")
        }
    }
}
