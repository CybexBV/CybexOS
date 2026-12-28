pragma ComponentBehavior: Bound
import QtQuick
import "../Popovers"
import "NotifHelpers.js" as Helpers
import "NotifOwn.js" as Own

// A card's actions (NotifHelpers.actionPlan): up to two buttons — the sender's
// own first, then what can be done with the file it is about, and the shell's
// Ask Cybex and link shortcuts — with the bin behind them as a glyph, and
// everything else (further sender actions, snoozes) in a second row that the
// card's More opens. Only a code's Copy and what one of Cybex OS's own
// messages is for take the accent (Notifs.primaryAction). Each row is a
// Revealer, which keeps its controls alive through their exit so the card
// closes around them instead of snapping shorter.
Column {
    id: root

    required property var entry
    property bool keyboardEnabled: false
    // The card's More is open.
    property bool moreOpen: false
    // A closed stack keeps its buttons for itself: these wait under More.
    property bool folded: false
    // A row under another card of the same app: snoozing is that card's.
    property bool nested: false

    property var plan: Helpers.actionPlan([], null)
    readonly property bool hasButtons: plan.buttons.length > 0
    // What a closed stack still shows: a code's Copy.
    readonly property var shownButtons: folded ? plan.buttons.filter(action => action.kind === "copy-code") : plan.buttons
    readonly property var shownMore: folded
        ? plan.buttons.filter(action => action.kind !== "copy-code").concat(plan.bin ? [plan.bin] : [], plan.more) : plan.more
    property var focusedButtons: []
    readonly property bool hasFocusedAction: focusedButtons.length > 0

    function sameActions(a, b) {
        if (a.length !== b.length)
            return false;
        for (let i = 0; i < a.length; i++) {
            const x = a[i], y = b[i];
            if (x !== y && !(x.kind && x.kind === y.kind && x.text === y.text && x.id === y.id
                    && x.value === y.value && x.minutes === y.minutes))
                return false;
        }
        return true;
    }

    // Rebuilding the rows recreates every button, dropping the focus one of
    // them holds, so an unchanged plan is left alone.
    function refreshItems() {
        const items = Notifs.secondaryActions(entry).filter(item => !nested || !["snooze", "unsnooze"].includes(item.kind));
        const next = Helpers.actionPlan(items, Notifs.primaryAction(entry, items));
        if (next.primary !== plan.primary || (next.bin === null) !== (plan.bin === null)
                || !sameActions(next.buttons, plan.buttons) || !sameActions(next.more, plan.more))
            plan = next;
    }

    function noteFocus(item, focused) {
        const next = focusedButtons.filter(other => other !== item);
        if (focused)
            next.push(item);
        if (next.length !== focusedButtons.length)
            focusedButtons = next;
    }

    function moveFocus(item, forward) {
        const next = item.nextItemInFocusChain(forward);
        if (next)
            next.forceActiveFocus();
    }

    Connections {
        target: Notifs
        function onSnoozesChanged() { root.refreshItems(); }
    }
    onEntryChanged: refreshItems()
    Component.onCompleted: refreshItems()

    spacing: Theme.scaled(5)
    // From the rows' own state, not their `visible`: a hidden parent reports
    // its children hidden too, which would latch this off for good.
    visible: buttonRow.reveal || moreRow.reveal
        || buttonRow.implicitHeight > 0.5 || moreRow.implicitHeight > 0.5

    component CardButton: PanelButton {
        id: button

        required property var modelData
        required property int index
        readonly property var own: root.entry.webOrigin ? null : Own.of(root.entry.appName)
        readonly property bool copied: modelData.kind === "copy-code" && Notifs.lastCopiedCode === modelData.value

        height: Theme.scaled(27)
        radius: Theme.controlRowRadius
        widest: root.width
        glyphSize: Theme.iconSmall
        quiet: modelData.tone === "quiet"
        label: copied ? I18n.tr("Copied") : Own.says(own, modelData.text) ? I18n.tr(modelData.text) : Helpers.singleLine(modelData.text)
        glyph: copied ? "check" : modelData.glyph || Own.buttonGlyph(own, modelData.text)
        activeFocusOnTab: root.keyboardEnabled && visible
        Accessible.role: Accessible.Button
        Accessible.name: accessibleName
        Accessible.description: modelData.kind === "link" || modelData.kind === "copy-code" ? modelData.value : ""

        onTriggered: Notifs.invoke(root.entry, modelData)
        onActiveFocusChanged: root.noteFocus(button, activeFocus)
        // A focused button can go with a rebuilt row; it must not leave the
        // card believing it still holds focus.
        Component.onDestruction: {
            if (root)
                root.noteFocus(button, false);
        }
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Right || event.key === Qt.Key_Down)
                root.moveFocus(button, true);
            else if (event.key === Qt.Key_Left || event.key === Qt.Key_Up)
                root.moveFocus(button, false);
            else
                return;
            event.accepted = true;
        }
    }

    Revealer {
        id: buttonRow
        width: root.width
        reveal: root.shownButtons.length > 0 || root.plan.bin !== null && !root.folded

        Flow {
            width: root.width
            spacing: Theme.scaled(5)

            Repeater {
                model: root.shownButtons
                delegate: CardButton { primary: index === 0 && root.plan.primary === 0 }
            }

            Repeater {
                model: root.plan.bin !== null && !root.folded ? [root.plan.bin] : []
                delegate: CardButton {
                    label: ""
                    accessibleName: modelData.text
                    quiet: true
                }
            }
        }
    }

    Revealer {
        id: moreRow
        width: root.width
        reveal: root.moreOpen && root.shownMore.length > 0

        Flow {
            width: root.width
            spacing: Theme.scaled(5)

            Repeater {
                model: root.shownMore
                delegate: CardButton {}
            }
        }
    }
}
