pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// Wrapping segmented control with roving keyboard selection.
//
// In settings the options sit on one shared track, so a set of choices reads
// as a single control rather than as loose words beside a label (2026-09
// redesign); the taken option is raised out of the track. Popovers that only
// want the loose pills pass `segmented: false`. The Island tints just
// the selected segment, like its header tabs.
Item {
    id: root

    property var model: []
    property var current
    property bool mono: false
    property bool segmented: true
    property int pillHeight: Theme.chipInnerHeight
    property int padH: 11
    property int spacing: segmented ? Theme.scaled(2) : Theme.panelRowSpacing
    signal picked(var value)
    readonly property bool anySelected: model.some(item => item.value === current)
    // The track's inset around the options, and the track's corner: the
    // options inside take the concentric corner (Theme.concentricRadius).
    readonly property int inset: segmented ? Theme.scaled(2) : 0
    readonly property int trackRadius: Island.styled ? pillHeight / 2 + inset : Theme.chipRadius + inset
    function glyphWidth(option) {
        return Island.styled && option.glyph ? Theme.iconSmall + Theme.scaled(5) : 0;
    }
    // The width the options want on one line, track included — what a row
    // uses to right-align the control without stretching it.
    readonly property real naturalWidth: {
        let total = 0;
        for (const item of model)
            total += Math.ceil(metrics.advanceWidth(item.label)) + 1 + padH * 2 + glyphWidth(item);
        return total + Math.max(0, model.length - 1) * spacing + inset * 2;
    }

    implicitWidth: naturalWidth
    implicitHeight: flow.implicitHeight + inset * 2

    FontMetrics {
        id: metrics
        font.family: root.mono ? Theme.fontMono : Theme.fontMenu
        font.pixelSize: Theme.typography.control
        font.weight: Theme.weightSemibold
    }

    Rectangle {
        anchors.fill: parent
        visible: root.segmented
        radius: root.trackRadius
        color: Theme.chip
        border.width: 1
        border.color: Theme.hairlineSoft
    }

    Flow {
        id: flow
        x: root.inset
        y: root.inset
        width: Math.max(0, root.width - root.inset * 2)
        spacing: root.spacing

        Repeater {
            id: pillRepeater
            model: root.model

            delegate: Rectangle {
                id: pill

                required property var modelData
                required property int index
                readonly property bool selected: modelData.value === root.current

                readonly property bool ringShown: Theme.focusWidth(activeFocus) > 0

                readonly property int glyphSpace: root.glyphWidth(modelData)
                width: Math.min(flow.width, pillText.implicitWidth + root.padH * 2 + glyphSpace)
                height: root.pillHeight
                radius: root.segmented ? Theme.concentricRadius(root.trackRadius, root.inset) : Theme.chipRadius
                color: !pill.selected ? "transparent"
                    : Island.styled && root.segmented ? Island.appTint
                    : root.segmented ? Theme.segmentSelected : Theme.chipHover
                // Keyboard focus is the shared ring, shown for the keyboard
                // only; the raised segment keeps its hairline otherwise.
                border.width: ringShown ? Theme.focusRingWidth : pill.selected && root.segmented && !Island.styled ? 1 : 0
                border.color: ringShown ? Theme.focusRing : Theme.hairline
                activeFocusOnTab: pill.selected || (!root.anySelected && index === 0)

                Rectangle {
                    visible: pill.selected && root.segmented && !Island.styled && Theme.glassActive
                    anchors.fill: parent
                    radius: parent.radius
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Theme.cardSheenTop }
                        GradientStop { position: 0.6; color: "transparent" }
                    }
                }
                Accessible.role: Accessible.RadioButton
                Accessible.name: pill.modelData.label
                Accessible.checked: pill.selected
                Accessible.onPressAction: {
                    pillState.pulseCenter();
                    root.picked(pill.modelData.value);
                }

                Keys.onPressed: event => {
                    if (event.modifiers & Qt.AltModifier)
                        return; // Alt+Left belongs to the window's Back action.
                    let next = -1;
                    if (event.key === Qt.Key_Left || event.key === Qt.Key_Up)
                        next = Math.max(0, index - 1);
                    else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down)
                        next = Math.min(root.model.length - 1, index + 1);
                    else if (event.key === Qt.Key_Home)
                        next = 0;
                    else if (event.key === Qt.Key_End)
                        next = root.model.length - 1;
                    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                            || event.key === Qt.Key_Space) {
                        pillState.pulseCenter();
                        root.picked(modelData.value); event.accepted = true; return;
                    }
                    if (next >= 0) {
                        // Focus moves before the value does. activeFocusOnTab
                        // follows the selection, and Qt refuses to clear it on
                        // the item that still holds focus — which left the old
                        // pill behind as a second, stale tab stop.
                        pillRepeater.itemAt(next).forceActiveFocus();
                        root.picked(root.model[next].value);
                        event.accepted = true;
                    }
                }

                StateLayer {
                    id: pillState
                    anchors.fill: parent
                    radius: parent.radius
                    hovered: pillMouse.containsMouse
                    pressed: pillMouse.pressed
                    tint: pill.selected ? Theme.accent : Theme.textHi
                    pressPoint: Qt.point(pillMouse.mouseX, pillMouse.mouseY)
                }

                Loader {
                    active: pill.glyphSpace > 0
                    anchors.verticalCenter: parent.verticalCenter
                    x: root.padH
                    sourceComponent: Sym {
                        name: pill.modelData.glyph
                        size: Theme.iconSmall
                        color: pillText.color
                    }
                }
                Text {
                    id: pillText
                    anchors.verticalCenter: parent.verticalCenter
                    x: root.padH + pill.glyphSpace
                    width: Math.max(0, parent.width - root.padH * 2 - pill.glyphSpace)
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: I18n.tr(pill.modelData.label)
                    font.family: root.mono ? Theme.fontMono : Theme.fontMenu
                    font.pixelSize: Theme.typography.control
                    font.weight: pill.selected && root.segmented ? Theme.weightSemibold : Theme.weightMedium
                    color: pill.selected ? (Island.styled && root.segmented ? Island.appInk : Theme.textHi) : Theme.textLow
                }

                MouseArea {
                    id: pillMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        pill.forceActiveFocus();
                        root.picked(pill.modelData.value);
                    }
                }
            }
        }
    }
}
