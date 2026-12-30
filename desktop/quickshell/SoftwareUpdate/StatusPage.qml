import QtQuick
import "../Common"
import "../Common/Format.js" as Format

// Keep the next step with the worker's status, above its details.
Column {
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

    property alias actions: decisions.data
    objectName: Updates.page === "current" ? "softwareUpToDate" : "updateStatus"
    spacing: Theme.scaled(12)
    UpdateHero {
        id: banner
        width: root.width
        title: root.title
        glyph: root.glyph
        tone: root.tone
        label: I18n.tr("System update")
        Text {
            width: parent.width
            visible: text !== ""
            text: root.body
            color: "#e1e3ec"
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
            color: "#40ffffff"
            clip: true
            Accessible.role: Accessible.ProgressBar
            Accessible.name: root.progressLabel
            Accessible.description: root.progress >= 0 ? Math.round(root.progress * 100) + "%" : I18n.tr("In progress")
            Rectangle {
                visible: root.progress >= 0
                width: track.width * Format.clamp01(root.progress)
                height: track.height
                radius: height / 2
                color: Island.styled ? "#9bccff" : "#f3f2ec"
            }
            Rectangle {
                id: sweep
                visible: root.progress < 0
                width: track.width * 0.32
                height: track.height
                radius: height / 2
                color: Island.styled ? "#9bccff" : "#f3f2ec"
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
        Flow {
            id: decisions
            width: parent.width
            spacing: Theme.scaled(8)
        }
    }
    Column {
        id: extra
        width: root.width
        spacing: Theme.scaled(12)
    }
}
