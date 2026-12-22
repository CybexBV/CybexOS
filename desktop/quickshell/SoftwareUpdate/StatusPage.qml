import QtQuick
import QtQuick.Controls as Controls
import "../Common"
import "../Common/Format.js" as Format

// A centred status: an icon for how things stand, what is happening, and
// what to do next. The page's buttons, facts and choices follow as its own
// content; its primary button carries the tone.
Flickable {
    id: root

    // The status glyph (UpdatesHelpers.statusIcon) and the page's tone
    // (accent, ok, warn, error or neutral), which tints its tile.
    property string glyph: "circle-arrow-up"
    property string tone: "neutral"
    property string title: ""
    property string body: ""
    property bool busy: false
    // A measured transfer fraction only; -1 means indeterminate activity.
    property real progress: -1
    property string progressLabel: ""
    default property alias content: extra.data

    contentWidth: width
    contentHeight: Math.max(height, column.implicitHeight + Theme.scaled(64))
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    flickableDirection: Flickable.VerticalFlick
    Controls.ScrollBar.vertical: Controls.ScrollBar {}

    Column {
        id: column
        // The shared Software Update column: centred, at most 560 px. It
        // sits a little above the middle (42 %), where the eye expects a
        // short page to rest, rather than floating mid-window (2026-11-24
        // review).
        width: Math.min(root.width - Theme.scaled(56), Theme.scaled(560))
        x: Math.round((root.width - width) / 2)
        y: Math.max(Theme.scaled(32), Math.round((root.contentHeight - implicitHeight) * 0.42))
        spacing: Theme.scaled(10)

        // Decorative: the heading says it. Still, in every state: the
        // progress bar below is what moves while work runs.
        Rectangle {
            id: statusIcon
            objectName: "updateStatusIcon"
            readonly property string glyph: root.glyph
            readonly property string tone: root.tone
            anchors.horizontalCenter: parent.horizontalCenter
            width: Theme.scaled(64)
            height: width
            radius: width / 2
            color: statusIcon.tone === "ok" ? Theme.okBg
                : statusIcon.tone === "warn" ? Theme.amberBg
                : statusIcon.tone === "error" ? Theme.redBg
                : statusIcon.tone === "accent" ? Theme.accentBgSoft
                : Theme.chip
            Accessible.ignored: true

            Sym {
                anchors.centerIn: parent
                name: statusIcon.glyph
                size: Theme.scaled(30)
                color: statusIcon.tone === "ok" ? Theme.ok
                    : statusIcon.tone === "warn" ? Theme.amber
                    : statusIcon.tone === "error" ? Theme.redText
                    : statusIcon.tone === "accent" ? Theme.accentText
                    : Theme.textMid
            }
        }

        Item {
            width: 1
            height: Theme.scaled(4)
        }

        Text {
            objectName: "updateTitle"
            width: parent.width
            text: root.title
            color: Theme.textHi
            horizontalAlignment: Text.AlignHCenter
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.heading
            font.weight: Theme.weightSemibold
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            Accessible.role: Accessible.Heading
            Accessible.name: text
        }

        Text {
            width: parent.width
            visible: text !== ""
            text: root.body
            color: Theme.textMid
            horizontalAlignment: Text.AlignHCenter
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            lineHeight: 1.15
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
        }

        Rectangle {
            id: track
            objectName: "updateProgress"
            visible: root.busy
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(parent.width, Theme.scaled(380))
            height: Theme.scaled(6)
            radius: height / 2
            color: Theme.chip
            clip: true
            Accessible.role: Accessible.ProgressBar
            Accessible.name: root.progressLabel
            Accessible.description: root.progress >= 0 ? Math.round(root.progress * 100) + "%" : I18n.tr("In progress")
            Rectangle {
                visible: root.progress >= 0
                width: track.width * Format.clamp01(root.progress)
                height: track.height
                radius: height / 2
                color: Theme.accent
            }
            Rectangle {
                id: sweep
                visible: root.progress < 0
                width: track.width * 0.32
                height: track.height
                radius: height / 2
                color: Theme.accent
                x: Theme.reducedMotion ? (track.width - width) / 2 : 0
                // A loop's period, not a transition, so no motion token
                // applies; it matches Software's queue bar sweep and stops
                // under reduced motion rather than spinning at zero.
                NumberAnimation on x {
                    running: track.visible && sweep.visible && !Theme.reducedMotion
                    from: -sweep.width
                    to: track.width
                    duration: Theme.sweep
                    loops: Animation.Infinite
                    easing.type: Easing.InOutQuad
                }
            }
        }

        Column {
            id: extra
            width: parent.width
            topPadding: Theme.scaled(12)
            spacing: Theme.scaled(14)
        }
    }
}
