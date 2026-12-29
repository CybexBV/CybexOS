pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// The live activity drawn as one more segment of a pill: a hairline, then a
// coloured mark and the label in the pill's own text colours. Cluster puts it
// at the end of the clock pill, where it takes the forecast's place while it
// runs; LiveActivityPill puts it on a chip of its own when there is no clock.
//
// Its width is decided by the caller and does not follow the label. Assistant
// steps and update phases change many times a turn, and a segment that
// resized for each of them would shift the whole centred middle of the bar.
Row {
    id: root

    required property Bar host
    required property LiveActivity activity
    // Width of the chip part, not counting the hairline before it.
    property real slotWidth: Theme.scaled(116)
    property bool rule: true

    readonly property var current: activity.current

    visible: activity.active
    spacing: 0
    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    opacity: activity.active ? 1 : 0

    Behavior on opacity {
        enabled: root.host.animationsReady && !Theme.reducedMotion
        NumberAnimation { duration: Theme.chipFadeDuration }
    }

    Divider {
        kind: "rule"
        visible: root.rule
    }

    BarChip {
        id: chip
        fillsHeld: false

        readonly property real fixedParts: leftPadding + rightPadding + glyph.width + spacing
            + (pulseDot.visible ? pulseDot.width + spacing : 0)
            + (extraBadge.visible ? extraBadge.width + spacing : 0)

        host: root.host
        shape: "inner"
        isle: "center"
        width: root.slotWidth
        spacing: 5
        tooltip: root.current ? root.current.tooltip : ""
        onClicked: root.activity.trigger(chip)

        Accessible.role: Accessible.Button
        Accessible.name: root.current ? root.current.label : I18n.tr("Live activity")
        Accessible.description: root.current ? root.current.tooltip : ""
        Accessible.onPressAction: root.activity.trigger(chip)

        Item {
            id: glyph
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.iconSmall + 1
            height: width

            AssistantOrb {
                anchors.fill: parent
                visible: root.current?.orb !== undefined
                mode: root.current?.orb ?? AssistantOrb.Ready
            }

            Sym {
                visible: name !== ""
                name: root.current?.glyph ?? ""
                size: parent.width
                color: root.activity.toneColor
                opacity: root.current && root.current.blink && !Theme.reducedMotion
                    && Recorder.elapsed % 2 === 1 ? 0.45 : 1
            }
        }

        AnimatedText {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, Math.min(implicitWidth, chip.width - chip.fixedParts))
            text: root.current ? root.current.label : ""
            animateChange: !Theme.reducedMotion
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.bar
            font.weight: Theme.weightSemibold
            font.features: Theme.tabularNumberFeatures
            color: chip.hovered || chip.held ? Theme.barTextHi : Theme.barTextMid
            elide: Text.ElideRight

            Behavior on color {
                ColorAnimation { duration: Theme.chipFadeDuration }
            }
        }

        // Harmonic three-filament cyan wave pulse while background work runs;
        // finished states (Update ready, Needs answer) hold still, and hidden
        // or reduced-motion states stop at 0 fps.
        Row {
            id: pulseDot
            visible: root.current !== null && root.current.pulse === true
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2
            height: 11

            Repeater {
                model: 3

                delegate: Rectangle {
                    id: strand
                    required property int index
                    anchors.verticalCenter: parent.verticalCenter
                    width: 2
                    height: strand.index === 1 ? 8 : 5
                    radius: 1
                    color: root.activity.toneColor
                    opacity: 0.9

                    SequentialAnimation on height {
                        running: pulseDot.visible && root.visible && !Theme.reducedMotion
                        loops: Animation.Infinite
                        onRunningChanged: {
                            if (!running)
                                strand.height = strand.index === 1 ? 8 : 5;
                        }
                        PauseAnimation { duration: strand.index * Theme.brief }
                        NumberAnimation {
                            to: strand.index === 1 ? 11 : 9
                            duration: Theme.calm
                            easing.type: Easing.InOutSine
                        }
                        NumberAnimation {
                            to: 3
                            duration: Theme.calm
                            easing.type: Easing.InOutSine
                        }
                    }
                }
            }
        }

        Rectangle {
            id: extraBadge
            visible: root.activity.extraCount > 0
            anchors.verticalCenter: parent.verticalCenter
            height: Theme.scaled(16)
            width: Math.max(height, extraLabel.implicitWidth + Theme.scaled(6))
            radius: height / 2
            color: Theme.barChipHover

            Text {
                id: extraLabel
                anchors.centerIn: parent
                text: "+" + root.activity.extraCount
                font.family: Theme.fontNumeric
                font.pixelSize: Theme.typography.metadata
                font.weight: Theme.weightBold
                font.features: Theme.tabularNumberFeatures
                color: Theme.barTextMid
                Accessible.ignored: true
            }
        }
    }
}
