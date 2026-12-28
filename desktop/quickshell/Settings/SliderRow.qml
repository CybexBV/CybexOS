import QtQuick
import "../Common"

// [label][slider], the number in the slider at its end (Common/HSlider). It
// keeps a bounded length at the right-hand edge rather than stretching across
// the page: a 20-step range does not need half a metre of travel. A colour
// ramp has no number in it; that stands before it.
SettingsRow {
    id: root

    property alias value: slider.value
    property alias min: slider.min
    property alias max: slider.max
    property alias step: slider.step
    property alias dimmed: slider.dimmed
    property alias gradientTrack: slider.gradientTrack
    property alias hueTrack: slider.hueTrack
    property alias colorTrack: slider.colorTrack
    property alias trackStart: slider.trackStart
    property alias trackMiddle: slider.trackMiddle
    property alias trackEnd: slider.trackEnd
    property alias marks: slider.marks
    property string unit: "px"
    property int decimals: 0
    // Overrides the numeric readout when the value formats as something
    // richer than number + unit (times, line counts).
    property string valueLabel: ""
    signal moved(real value)

    // The longest the track grows on the control line.
    property int trackWidth: Theme.scaled(220, Theme.typeScale)
    readonly property string valueText: valueLabel !== "" ? valueLabel
        : slider.value.toFixed(decimals) + (unit === "" ? "" : " " + unit)

    narrowHeight: Theme.settingsStackOffset + Theme.settingsControlHeight
    labelColor: slider.dimmed ? Theme.textDim : Theme.textHi
    controlLeft: slider.ramp && !narrow ? ramped.x : slider.x

    HSlider {
        id: slider
        x: root.narrow ? root.markInset : root.contentRight - width
        y: root.narrow ? root.stackTop : (root.lineHeight - height) / 2
        width: Math.max(0, root.narrow ? root.contentRight - root.markInset
            : Math.min(root.trackWidth, root.contentRight - root.labelWidth))
        height: Theme.settingsControlHeight
        dimmed: root.unavailable
        readout: root.valueText
        // Every settings row overrides this; the default matters only so a
        // row that forgets stays stepped rather than silently continuous.
        step: 1
        value: root.stored !== undefined ? root.stored : 0
        accessibleName: root.label
        onMoved: value => {
            root.commit(value);
            root.moved(value);
        }
    }

    Text {
        id: ramped
        visible: slider.ramp && root.valueText !== ""
        x: root.narrow ? root.contentRight - width : slider.x - Theme.controlSpacing - width
        y: root.narrow ? root.rowPad : (root.lineHeight - height) / 2
        opacity: root.controlOpacity
        text: root.valueText
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.features: Theme.tabularNumberFeatures
        color: Theme.textMid
    }
}
