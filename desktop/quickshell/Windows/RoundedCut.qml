import QtQuick

// Cuts an item to round corners as it is drawn: the item's `layer.effect`.
// Needs the GPU; under the software renderer the layer stays off and what it
// would cut stays square.
ShaderEffect {
    property real radius: 0
    readonly property vector2d u_size: Qt.vector2d(width, height)
    readonly property real u_radius: radius

    fragmentShader: Qt.resolvedUrl("../Shaders/rounded_picture.frag.qsb")
}
