pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/PageColours.js" as PageColours
import "../Panes"

// Review changes (2026-10 redesign): every draft waiting for Apply, from
// every page, in one sheet over the window. Nothing in it has happened yet,
// so its groups say what Apply will do (2026-11 council review: "Applies
// now" read as if a waiting change were already in effect): "Takes effect
// when you apply" settles session drafts at once; "Takes effect after a
// restart" prepares a deployment you review in Software Update and use
// after a restart. Each row can be dropped on its own; Discard all and
// Apply settle the rest. The sheet's footer holds the one Apply: while it
// is open the page's own Apply bar steps back (SettingsChanges.reviewOpen).
// It lies over the whole window, rail included. The sheet closes by
// itself once nothing is left to review.
Item {
    id: root

    property bool open: false
    readonly property var items: SettingsChanges.items
    readonly property var plan: SettingsChanges.plan
    readonly property var liveItems: items.filter(item => !item.system)
    readonly property var systemItems: items.filter(item => item.system)

    visible: open
    onOpenChanged: SettingsChanges.reviewOpen = open
    Component.onDestruction: SettingsChanges.reviewOpen = false
    Accessible.role: Accessible.Dialog
    Accessible.name: I18n.tr("Review changes")

    function show() {
        if (SettingsChanges.count === 0)
            return;
        open = true;
        Qt.callLater(() => applyAction.forceActiveFocus());
    }

    function hide() {
        open = false;
    }

    Connections {
        target: SettingsChanges
        function onCountChanged() {
            if (SettingsChanges.count === 0 && !SettingsChanges.applying)
                root.hide();
        }
        function onApplyingChanged() {
            if (!SettingsChanges.applying && SettingsChanges.count === 0)
                root.hide();
        }
    }

    SettingsSheet {
        anchors.fill: parent
        sheetWidth: Theme.scaled(580, Theme.typeScale)
        glyph: "tune"
        tint: PageColours.of("home")
        title: I18n.tr("Review changes")
        detail: (root.items.length === 1 ? I18n.tr("1 change waiting.") : I18n.format("%1 changes waiting.", [root.items.length]))
            + " " + I18n.tr("Everything else in Settings applies as you change it.")
        onDismissed: root.hide()

        SettingsGroup {
            width: parent.width
            visible: root.liveItems.length > 0
            title: I18n.tr("Takes effect when you apply")
            Repeater {
                model: root.liveItems
                delegate: ChangeRow {}
            }
        }

        SettingsGroup {
            width: parent.width
            visible: root.systemItems.length > 0
            title: I18n.tr("Takes effect after a restart")
            // The heading already says restart; the tag adds who asks.
            changeTag: "admin"
            Repeater {
                model: root.systemItems
                delegate: ChangeRow {}
            }
            SettingsHint {
                width: parent.width
                maximumLines: 5
                text: I18n.tr("Cybex OS builds the new system in the background and keeps this one as a recovery point. Review it in Software Update; after the restart it starts once on trial, and the previous system comes back if the desktop does not start.")
            }
            // The updater keeps one deployment at a time: say which one
            // is in the way, and where to settle it.
            SettingsHint {
                width: parent.width
                visible: root.plan.waiting.length > 0
                tone: "warning"
                text: Updates.ready
                    ? I18n.tr("Software Update holds a prepared change. Apply or discard it there first; these are prepared after it.")
                    : Updates.rebootRecommended
                    ? I18n.tr("Restart to finish the current system change first; these are prepared after it.")
                    : SettingsChanges.systemBusy
                    ? I18n.tr("Another system change is being prepared. These follow once it is finished.")
                    : I18n.tr("Recovery point cleanup is prepared on its own, after this change is applied.")
            }
            ActionRow {
                width: parent.width
                visible: root.plan.waiting.length > 0 && (Updates.ready || Updates.rebootRecommended)
                SettingsAction {
                    text: I18n.tr("Software Update…")
                    onTriggered: {
                        root.hide();
                        Updates.show();
                    }
                }
            }
        }

        SettingsHint {
            width: parent.width
            visible: SettingsChanges.error !== ""
            tone: "error"
            text: SettingsChanges.error
        }

        answers: [
            PaneButton {
                quiet: true
                danger: true
                label: I18n.tr("Discard all")
                enabled: !SettingsChanges.applying
                onTriggered: SettingsChanges.discardAll()
            },
            PaneButton {
                label: I18n.tr("Cancel")
                onTriggered: root.hide()
            },
            PaneButton {
                id: applyAction
                primary: true
                label: SettingsChanges.applying ? I18n.tr("Applying…")
                    : root.plan.live.length > 0 && root.plan.system !== "" ? I18n.tr("Apply and prepare")
                    : root.plan.system !== "" ? I18n.tr("Prepare system change")
                    : I18n.tr("Apply changes")
                enabled: !SettingsChanges.applying && root.plan.steps.length > 0
                onTriggered: SettingsChanges.apply()
            }
        ]
    }

    // One change: where it was made, what it becomes, what it was.
    component ChangeRow: ValueRow {
        id: changeRow
        required property var modelData
        width: parent ? parent.width : 0
        label: modelData.label
        value: modelData.after
        hint: modelData.pageLabel + (modelData.before !== "" ? ". " + I18n.format("Was %1", [modelData.before]) : "")
        SettingsAction {
            compact: true
            glyph: "close"
            text: I18n.tr("Discard this change")
            enabled: !SettingsChanges.applying
            onTriggered: SettingsChanges.discardItem(changeRow.modelData)
        }
    }

    Keys.onEscapePressed: event => {
        root.hide();
        event.accepted = true;
    }
}
