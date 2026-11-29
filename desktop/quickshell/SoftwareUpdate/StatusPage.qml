import QtQuick
import QtQuick.Controls as Controls
import "../Common"
import "../Common/Format.js" as Format
import "../Assistant" as AssistantUi

// A centred status: Whiz showing how things stand, what is happening, and
// what to do next. The page's buttons, facts and choices follow as its own
// content; its primary button carries the tone.
Flickable {
    id: root

    // Whiz's pose (UpdatesHelpers.statusPose), and whether his star stays lit for news.
    property string pose: "idle"
    property bool unread: false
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

        // Decorative, as the icon he replaces was: the heading says it.
        AssistantUi.Wiz {
            objectName: "updateWiz"
            anchors.horizontalCenter: parent.horizontalCenter
            width: Theme.scaled(128)
            height: width
            pose: root.pose
            unread: root.unread
            // The ring round his star fills with a measured fraction only.
            progress: root.progress
            Accessible.ignored: true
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
                    duration: 1400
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
