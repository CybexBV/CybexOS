pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/Format.js" as Format
import ".."

// A tactile bento slider capsule: recessed chip housing with a soft accent
// progress wash, optional clickable glyph (e.g. tap speaker to mute), the
// shared HSlider, and a tabular numeric readout.
Item {
    id: root

    property string glyph: "sunny"
    property real value: 0
    property bool ready: true
    property bool showValue: false
    property bool iconClickable: false
    property string accessibleName: "Slider"
    property string detail: ""
    property string reason: ""
    property string recoveryText: ""
    // The compact Control Center's row (Settings.compactControls): glyph,
    // slider and reading on the drawer itself, without the capsule.
    property bool plain: false
    // A trailing chevron button that opens this control's details; "" for
    // none. It is the button's accessible name.
    property string detailsName: ""
    signal moved(real value)
    signal details()
    signal recovery()
    signal iconClicked()

    readonly property bool explained: !ready && reason !== ""
    readonly property string note: explained ? reason : ready ? detail : ""
    readonly property real level01: root.ready ? Format.clamp01(root.value) : 0

    width: parent ? parent.width : 0
    height: implicitHeight
    implicitHeight: capsule.height
        + (note !== "" ? noteLine.implicitHeight + Theme.scaled(3) : 0)

    Rectangle {
        id: capsule
        width: parent.width
        height: root.plain
            ? Math.max(Theme.inlineActionHeight + Theme.scaled(6), Theme.scaled(40))
            : Math.max(Theme.inlineActionHeight + Theme.scaled(4), Theme.scaled(38))
        radius: Theme.rowRadius + 2
        color: root.plain ? "transparent" : Theme.chip
        border.width: root.plain ? 0 : Theme.cardEdgeWidth
        border.color: Theme.cardEdge
        clip: !root.plain
        opacity: root.ready ? 1 : 0.45

        readonly property real fillEdgeX: sliderControl.x + sliderControl.width * root.level01

        // Frosted glass top sheen on boxed slider capsules.
        Rectangle {
            visible: !root.plain && Theme.glassActive
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.cardSheenTop }
                GradientStop { position: 0.55; color: "transparent" }
            }
        }

        // Soft dynamic accent progress wash ending cleanly at the slider knob.
        Rectangle {
            visible: !root.plain && root.ready && root.level01 > 0.005
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: Math.max(parent.radius, Math.min(parent.width, capsule.fillEdgeX))
            radius: parent.radius
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                Theme.dark ? (Theme.opticalEffects ? 0.16 : 0.10)
                    : (Theme.opticalEffects ? 0.14 : 0.08))

            Behavior on width {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: Theme.quick; easing.type: Easing.OutCubic }
            }
        }

        // Subtle luminous leading hairline aligned with the active slider knob
        // (omitted when HSlider renders its own full Liquid Glass pill track).
        Rectangle {
            visible: !root.plain && !sliderControl.pillStyle && Theme.opticalEffects && root.ready && root.level01 > 0.02 && root.level01 < 0.99
            x: Math.max(capsule.radius, Math.min(capsule.width - 2, capsule.fillEdgeX - 1))
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.topMargin: Theme.scaled(6)
            anchors.bottomMargin: Theme.scaled(6)
            width: 2
            radius: 1
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, Theme.dark ? 0.42 : 0.32)
        }

        Rectangle {
            id: iconLane
            anchors.left: parent.left
            anchors.leftMargin: root.plain ? 0 : Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            width: root.plain ? Theme.scaled(32) : Theme.iconLarge + Theme.scaled(8)
            height: width
            radius: width / 2
            color: root.plain
                ? (root.ready && root.level01 > 0
                    ? Theme.accentAlpha(Theme.dark ? 0.14 : 0.11)
                    : Theme.chip)
                : "transparent"
            border.width: root.plain && Theme.glassActive ? 1 : 0
            border.color: root.ready && root.level01 > 0
                ? Theme.accentAlpha(Theme.dark ? 0.30 : 0.24)
                : Theme.orbRimInactive

            Sym {
                id: mark
                anchors.centerIn: parent
                name: root.glyph
                blend: true
                size: root.plain ? Theme.iconMedium + 1 : Theme.iconLarge
                color: root.ready && root.level01 > 0 ? Theme.accentText : Theme.textMid
            }

            StateLayer {
                anchors.fill: parent
                radius: width / 2
                hovered: root.iconClickable && iconMouse.containsMouse
                pressed: root.iconClickable && iconMouse.pressed
                tint: Theme.textHi
            }

            MouseArea {
                id: iconMouse
                anchors.fill: parent
                enabled: root.iconClickable && root.ready
                hoverEnabled: root.iconClickable
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: root.iconClicked()
            }
        }

        HSlider {
            id: sliderControl
            anchors.left: iconLane.right
            anchors.leftMargin: root.plain ? Theme.scaled(10) : Theme.scaled(8)
            anchors.right: readout.visible ? readout.left
                : detailsButton.visible ? detailsButton.left : parent.right
            anchors.rightMargin: readout.visible ? Theme.scaled(10) : Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            height: parent.height
            value: root.ready ? root.value : 0
            enabled: root.ready
            dimmed: !root.ready
            accessibleName: root.accessibleName
            onMoved: v => root.moved(v)
        }

        RollingText {
            id: readout
            visible: root.showValue
            anchors.right: detailsButton.visible ? detailsButton.left : parent.right
            anchors.rightMargin: detailsButton.visible ? Theme.scaled(6)
                : root.plain ? Theme.scaled(4) : Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(Theme.scaled(36), implicitWidth)
            horizontalAlignment: Text.AlignRight
            // No device, no level: a dash rather than a confident 0 %.
            text: root.ready ? Math.round(root.value * 100) + "%" : "–"
            font.family: Theme.fontNumeric
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightSemibold
            font.features: Theme.tabularNumberFeatures
            color: root.ready ? Theme.textHi : Theme.textMid
        }

        DrawerIconButton {
            id: detailsButton
            visible: root.detailsName !== ""
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: root.plain ? Theme.scaled(28) : Theme.inlineActionHeight
            height: width
            radius: root.plain ? width / 2 : Theme.rowRadius
            color: root.plain ? Theme.chip : "transparent"
            glyph: "chevron_right"
            glyphSize: Theme.iconSmall
            accessibleName: root.detailsName
            onClicked: root.details()
        }
    }

    // Under the capsule, on the slider's own start edge. Outside the faded
    // control, so a reason reads at full contrast and its link stays live.
    Flow {
        id: noteLine
        visible: root.note !== ""
        anchors.top: capsule.bottom
        anchors.topMargin: Theme.scaled(3)
        x: root.plain ? sliderControl.x + Theme.scaled(2) : Theme.scaled(10)
        width: Math.max(0, parent.width - x)
        spacing: Theme.iconTextSpacing

        Text {
            width: Math.min(implicitWidth, noteLine.width)
            text: root.note
            wrapMode: Text.Wrap
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: root.explained ? Theme.weightMedium : Theme.weightRegular
            color: root.explained ? Theme.textHi : Theme.textMid
        }

        Text {
            visible: root.explained && root.recoveryText !== ""
            text: "·"
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            color: Theme.textMid
            Accessible.ignored: true
        }

        LinkText {
            visible: root.explained && root.recoveryText !== ""
            text: root.recoveryText
            font.pixelSize: Theme.typography.metadata
            onClicked: root.recovery()
        }
    }
}
