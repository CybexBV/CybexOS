import QtQuick
import Quickshell
import Quickshell.Wayland
import "Common"

// The liquid between the clock's island and a window that comes out of it
// (Common/IslandDrop.qml). It lies over the island and the window, and takes no
// input: both stay what they are. Between two drops one clear pixel is left of
// it: when a layer goes, Hyprland gives the keyboard to whatever is under the
// pointer, and that would take it from the window that just came out.
PanelWindow {
    id: root

    readonly property var island: IslandDrop.island
    readonly property var shape: IslandDrop.picture
    readonly property var place: IslandDrop.place
    readonly property rect area: IslandDrop.area

    screen: Screens.byName(IslandDrop.output) ?? Screens.focused
    visible: IslandDrop.used
    anchors {
        top: !IslandDrop.bottom
        bottom: IslandDrop.bottom
        left: true
    }
    // PanelWindow.margins is a Quickshell group qmllint cannot resolve.
    // qmllint disable unqualified
    margins {
        left: root.area.x
    }
    // qmllint enable unqualified
    implicitWidth: IslandDrop.drawing ? area.width : 1
    implicitHeight: IslandDrop.drawing ? area.height : 1
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    mask: Region {}
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "qs-island-drop"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Connections {
        target: root.contentItem.Window.window
        // Not before it has its size.
        enabled: IslandDrop.drawing && root.width === root.implicitWidth && root.height === root.implicitHeight
        function onAfterAnimating() { IslandDrop.shaping(); }
        function onFrameSwapped() { IslandDrop.shaped(); }
    }

    ShaderEffect {
        id: liquid
        anchors.fill: parent
        visible: IslandDrop.drawing && root.shape !== null && root.island !== null
        opacity: IslandDrop.fade

        function ink(value: color): vector3d { return Qt.vector3d(value.r, value.g, value.b); }
        function shift(value: real): real { return value - root.area.x; }
        readonly property real middle: root.island ? root.island.originX + root.island.centre : 0
        readonly property var now: root.shape ?? ({ x: 0, near: 0, far: 0, half: 0, radius: 0, reveal: 0, from: 0, to: 0,
            link: 0, neckX: 0, neckEnd: 0, neckThin: 0, melt: 0, glow: 0, tone: 0 })
        readonly property var goal: root.place ?? ({ x: 0, half: 0, near: 0, far: 0 })
        readonly property rect drawn: IslandDrop.drawn
        // Its side that faces the island, counted as the shape is.
        readonly property real drawnNear: IslandDrop.bottom ? goal.far - drawn.y - drawn.height : goal.near + drawn.y

        readonly property real u_flip: IslandDrop.bottom ? 1 : 0
        readonly property real u_link: now.link
        readonly property real u_melt: now.melt
        readonly property vector2d u_size: Qt.vector2d(width, height)
        readonly property real u_glow: Settings.highContrast ? 0 : now.glow
        readonly property real u_tone: now.tone
        readonly property vector4d u_island: root.island ? Qt.vector4d(shift(middle - root.island.drawnLeft),
            shift(middle + root.island.drawnRight), root.island.drawnHeight, root.island.corner) : Qt.vector4d(0, 0, 0, 0)
        readonly property vector4d u_body: Qt.vector4d(shift(now.x - now.half), now.near, shift(now.x + now.half), now.far)
        readonly property vector4d u_drawn: Qt.vector4d(shift(goal.x - goal.half + drawn.x), drawnNear,
            shift(goal.x - goal.half + drawn.x + drawn.width), drawnNear + drawn.height)
        readonly property vector4d u_neck: Qt.vector4d(shift(middle), shift(now.neckX), now.neckEnd, now.neckThin)
        readonly property vector4d u_veil: Qt.vector4d(now.reveal, now.from, now.to, now.radius)
        readonly property color islandInk: root.island ? root.island.surfaceInk : Theme.popoutBg
        readonly property vector3d u_islandInk: ink(islandInk)
        readonly property real u_islandAlpha: islandInk.a
        readonly property vector3d u_windowInk: ink(Theme.background)
        readonly property real u_shadow: Theme.dark ? 0.6 : 0.28
        readonly property vector3d u_rimInk: ink(Theme.surfaceBorderColor)
        readonly property real u_rim: Theme.surfaceBorderColor.a
        readonly property vector3d u_glowInk: ink(Island.ink)
        readonly property real u_rimWidth: Theme.surfaceBorderWidth
        fragmentShader: Qt.resolvedUrl("Shaders/island_drop.frag.qsb")
    }
}
