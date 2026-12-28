import QtQuick
import "../Common"
import "../Common/Format.js" as Format

// The bar that floats at the foot of a page whose changes wait for confirmation
// (Displays, Network): shell settings apply as they change, these do not, and
// the bar is where a page says so. It has two states.
//
// pending — edits exist that are not applied: "N changes not applied yet",
//           the changed rows named underneath, Discard and Apply.
// trial   — applied, and counting down to an automatic revert: the question,
//           the time left as copy and as a draining line, Revert and Keep.
//
// Place it in a SettingsPage's `overlay` and give the page `bottomInset:
// applyBar.reservedHeight` so the last row scrolls clear of it.
Rectangle {
    id: root

    property bool trial: false
    property bool pending: false
    property string title: ""
    property string detail: ""
    // Share of the trial still left, 1 → 0.
    property real remaining: 1
    property bool busy: false
    // False while something blocks applying; `detail` should then say what,
    // and it is drawn in the warning ink.
    property bool applyEnabled: true
    property string applyText: I18n.tr("Apply")
    property string discardText: I18n.tr("Discard")
    property string keepText: I18n.tr("Keep changes")
    property string revertText: I18n.tr("Revert now")
    signal apply()
    signal discard()
    signal keep()
    signal revert()

    readonly property bool shown: trial || pending
    readonly property real reservedHeight: shown ? height + anchors.bottomMargin + Theme.settingsContentSpacing : 0

    // On the page's own column (SettingsPage.contentRoot).
    width: parent ? Math.min(Theme.scaled(760, Theme.typeScale), Math.max(0, parent.width - Theme.panelPadding)) : 0
    x: parent ? Math.max(0, Math.floor((parent.width - Theme.panelPadding - width) / 2)) : 0
    anchors.bottom: parent ? parent.bottom : undefined
    anchors.bottomMargin: Theme.scaled(10)
    radius: Theme.controlTileRadius
    height: Math.max(Theme.scaled(52), copy.implicitHeight + Theme.scaled(18))
    // While the review sheet is open its footer is the one Apply; a pending
    // bar steps back rather than repeat it under the scrim. A trial keeps its
    // countdown in view. The page keeps its inset, so nothing reflows.
    visible: shown && (trial || !SettingsChanges.reviewOpen)
    color: Theme.menuBg
    border.width: 1
    border.color: Theme.cardEdge
    Accessible.role: root.trial ? Accessible.AlertMessage : Accessible.StaticText
    Accessible.name: root.title + ". " + root.detail

    // The trial's clock, a line that runs out along the bar's foot. Each
    // tick eases over the shared expand time; under reduced motion the line
    // steps, and the seconds in the copy carry the same count.
    Rectangle {
        visible: root.trial
        x: root.radius
        y: parent.height - height
        width: (parent.width - x * 2) * Format.clamp01(root.remaining)
        height: Theme.scaled(3)
        radius: height / 2
        color: Theme.accent
        Behavior on width { NumberAnimation { duration: Theme.expandDuration } }
    }

    Column {
        id: copy
        anchors.left: parent.left
        anchors.leftMargin: Theme.scaled(14)
        anchors.right: actions.left
        anchors.rightMargin: Theme.controlSpacing
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.scaled(1)

        Text {
            width: parent.width
            text: root.title
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
            font.weight: Theme.weightSemibold
            color: Theme.textHi
            elide: Text.ElideRight
        }
        Text {
            width: parent.width
            visible: text !== ""
            text: root.detail
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: !root.trial && !root.applyEnabled ? Theme.amber : Theme.textMid
            elide: Text.ElideRight
        }
    }

    Row {
        id: actions
        anchors.right: parent.right
        anchors.rightMargin: Theme.scaled(10)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.controlSpacing
        enabled: !root.busy

        SettingsAction {
            text: root.trial ? root.revertText : root.discardText
            glyph: root.trial ? "undo" : ""
            onTriggered: root.trial ? root.revert() : root.discard()
        }
        SettingsAction {
            primary: true
            enabled: root.trial || root.applyEnabled
            text: root.busy ? I18n.tr("Applying…") : root.trial ? root.keepText : root.applyText
            onTriggered: root.trial ? root.keep() : root.apply()
        }
    }
}
