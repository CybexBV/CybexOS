pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Services.Notifications
import "../Popovers"
import "NotifHelpers.js" as Helpers
import "NotifSmart.js" as Smart

// The notification card (owner's design, 2026-12-28), drawn by the toast
// overlay and by the Control Center's full list: the app's icon by itself ·
// the title, two lines at most · what it says · the app's name, small ·
// a field to reply in and up to two buttons (NotifActions). At the top right
// is the time, or how far something is; under the pointer or on focus it gives
// its place to More, which unfolds the whole text and the further actions, and
// to ×. A card never changes size because the pointer is on it. A
// verification code is the content itself, in large figures, and a picture
// lies across the top of a toast (`pictures`).
//
// Only the mark of a critical message is coloured. A card can stand for
// others from the same app: the toast says so in its title (`others`) and has
// their rows and the stack's own buttons under it (`rest`), the list shows
// their number (`groupCount`).
//
// Surface chrome stays with the caller. This is a Rectangle, so `color`,
// `border` and `radius` are set at the call site the ordinary way.
Rectangle {
    id: card

    required property var entry
    property real nowMs: 0
    property int padH: Theme.scaled(12)
    property int padV: Theme.scaled(12)
    property int bodyLines: 3
    property bool showIcon: true
    // A row under another card of the same app: its title and text alone.
    property bool nested: false
    property bool pictures: false
    property int groupCount: 1
    property bool groupUrgent: false
    // How many more of this app wait under it, and whether those are out of
    // sight: this card's own buttons then wait with them, under More.
    property int others: 0
    property bool folded: false
    property Component rest: null
    // Notification history participates in keyboard traversal; toast windows
    // deliberately do not request keyboard focus, except to type a reply.
    property bool keyboardEnabled: false
    // More has been pressed: the whole text and every action.
    property bool moreOpen: false

    signal activated
    signal closeRequested

    readonly property bool urgent: groupUrgent
        || entry.urgency === NotificationUrgency.Critical
    readonly property bool hovered: cardHover.hovered
    readonly property bool holdsFocus: activeFocus || closeButton.activeFocus
        || moreButton.activeFocus || actions.hasFocusedAction || typing
    readonly property NotifReply replyField: reply.item as NotifReply
    readonly property bool typing: replyField !== null && replyField.typing
    readonly property bool lit: hovered || holdsFocus

    readonly property string title: {
        const text = entry.displaySummary === "Verification notification" ? I18n.tr("Verification notification")
            : entry.displaySummary || entry.displayAppName || "";
        return others > 0 ? I18n.format("%1, and %2 more", [text, others]) : text;
    }
    readonly property string body: entry.displayBody === "Content redacted" ? I18n.tr("Content redacted") : entry.displayBody || ""
    readonly property string code: !entry.restored && groupCount === 1 && (entry.codes || []).length > 0 ? String(entry.codes[0]) : ""
    readonly property real progress: entry.progress === true && entry.progressValue >= 0
        ? Math.min(100, entry.progressValue) : -1
    property bool pictureFailed: false
    readonly property bool pictured: pictures && !pictureFailed && (entry.picture || "") !== ""
    readonly property bool iconShown: showIcon && !nested && !pictured
    readonly property int iconExtent: Theme.scaled(34)
    readonly property int indent: iconShown ? iconExtent + Theme.scaled(11) : 0
    readonly property int lines: Helpers.bodyLineLimit(bodyLines, actions.hasButtons)
    readonly property bool textTruncated: heading.truncated || (bodyText.visible ? bodyText.truncated : body !== "")
    readonly property bool hasMore: moreOpen || textTruncated || actions.shownMore.length > 0
    readonly property bool actionable: groupCount > 1 || folded || Notifs.canActivate(entry)
    // Real, not int: a card's height is text metrics plus padding and lands
    // on fractions, and truncating it costs a pixel that then shifts every
    // card below this one.
    readonly property real contentHeight: content.implicitHeight + card.padV * 2

    height: contentHeight
    activeFocusOnTab: keyboardEnabled
    Accessible.role: actionable ? Accessible.Button : Accessible.StaticText
    Accessible.name: entry.displaySummary
        ? I18n.format("%1: %2", [entry.displayAppName || I18n.tr("Notification"), title])
        : title || I18n.tr("Notification")
    Accessible.description: body
        + (progress >= 0 ? " · " + Math.round(progress) + "%" : "")
        + ((entry.occurrences || 1) > 1
            ? " · " + I18n.format("Repeated %1 times", [entry.occurrences]) : "")
        + (groupCount > 1 ? " · " + I18n.format("%1 notifications", [groupCount]) : "")
    Accessible.onPressAction: card.press()

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space)
            card.press();
        else if (card.keyboardEnabled && event.key === Qt.Key_Delete)
            card.closeRequested();
        else if (card.keyboardEnabled && (event.key === Qt.Key_Right || event.key === Qt.Key_Down))
            card.moveFocus(card, true);
        else if (card.keyboardEnabled && (event.key === Qt.Key_Left || event.key === Qt.Key_Up))
            card.moveFocus(card, false);
        else
            return;
        event.accepted = true;
    }

    // What it is about; a message that opens nothing shows all it says.
    function press() {
        if (card.actionable)
            card.activated();
        else if (card.moreOpen || card.textTruncated)
            card.moreOpen = !card.moreOpen;
    }

    function moveFocus(item, forward) {
        const next = item.nextItemInFocusChain(forward);
        if (next)
            next.forceActiveFocus();
    }

    readonly property string entryKey: entry.key || ""
    onEntryKeyChanged: moreOpen = false
    readonly property string pictureSource: entry.picture || ""
    onPictureSourceChanged: pictureFailed = false

    HoverHandler {
        id: cardHover
    }

    MouseArea {
        anchors.fill: parent
        enabled: card.actionable || card.moreOpen || card.textTruncated
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (card.keyboardEnabled)
                card.forceActiveFocus();
            card.press();
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: card.radius
        color: "transparent"
        border.width: Theme.focusWidth(card.activeFocus)
        border.color: Theme.focusRing
    }

    Column {
        id: content
        x: card.padH
        y: card.padV
        width: parent.width - card.padH * 2

        Loader {
            active: card.pictured
            visible: active
            width: parent.width
            height: active ? Theme.scaled(126) : 0
            sourceComponent: Item {
                NotifPicture {
                    width: parent.width
                    height: Theme.scaled(116)
                    source: card.pictureSource
                    film: !!card.entry.file && !Smart.isPicture(card.entry.file)
                    onFailed: card.pictureFailed = true
                }
            }
        }

        Item {
            width: parent.width
            height: Math.max(words.height, card.iconShown ? card.iconExtent : 0)

            NotifIcon {
                visible: card.iconShown
                width: card.iconExtent
                height: card.iconExtent
                iconSize: card.iconExtent
                entry: card.entry
                urgent: card.urgent
                badged: true
                mark: card.code !== "" ? ({ glyph: "key", tint: "#3b82f6" }) : null
            }

            Column {
                id: words
                x: card.indent
                width: parent.width - card.indent

                Text {
                    id: heading
                    width: parent.width - (card.pictured ? 0 : trailing.width - card.padH + trailing.anchors.rightMargin + Theme.scaled(4))
                    text: card.title
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    maximumLineCount: card.moreOpen ? 2147483647 : Helpers.TITLE_LINES
                    elide: card.moreOpen ? Text.ElideNone : Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    font.weight: Theme.weightSemibold
                    lineHeight: 1.15
                    color: Theme.textHi
                }

                Text {
                    visible: card.code !== ""
                    topPadding: Theme.scaled(4)
                    width: parent.width
                    text: Helpers.spacedCode(card.code)
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.display
                    font.weight: Theme.weightSemibold
                    font.features: Theme.tabularNumberFeatures
                    font.letterSpacing: 1.6
                    color: Theme.textHi
                }

                Text {
                    id: bodyText
                    visible: text !== "" && (card.moreOpen || card.lines > 0 && card.code === "")
                    topPadding: Theme.scaled(1)
                    width: parent.width
                    text: card.body
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    maximumLineCount: card.moreOpen ? 2147483647 : Math.max(1, card.lines)
                    elide: card.moreOpen ? Text.ElideNone : Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.primary
                    lineHeight: 1.15
                    color: card.nested ? Theme.textHi : Theme.textMid
                }

                // The icon says whose it is where a bar says how far it is,
                // and a picture says it itself.
                Text {
                    visible: text !== ""
                    topPadding: Theme.scaled(2)
                    width: parent.width
                    text: [card.nested || card.pictured || card.progress >= 0 || card.title === card.entry.displayAppName ? "" : card.entry.displayAppName,
                        (card.entry.occurrences || 1) > 1 ? I18n.format("Repeated %1 times", [card.entry.occurrences]) : ""]
                        .filter(part => part).join(" · ")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    color: Theme.textDim
                }

                Item {
                    visible: card.progress >= 0
                    width: parent.width
                    height: Theme.scaled(8) + bar.height

                    ProgressLine {
                        id: bar
                        anchors.bottom: parent.bottom
                        width: parent.width
                        value: Math.max(0, card.progress) / 100
                        accessibleName: card.title
                    }
                }
            }
        }

        // Answering in place. A message folded under others is answered once
        // they are out.
        Item {
            visible: reply.active
            x: card.indent
            width: parent.width - card.indent
            height: reply.height + Theme.scaled(10)

            Loader {
                id: reply
                active: !card.folded && card.groupCount === 1 && card.entry.live === true
                    && !!card.entry.notif && card.entry.notif.hasInlineReply === true
                anchors.bottom: parent.bottom
                width: parent.width
                sourceComponent: NotifReply {
                    name: Helpers.replyName(card.entry.displaySummary)
                    hint: card.entry.notif ? String(card.entry.notif.inlineReplyPlaceholder || "") : ""
                    onSent: message => Notifs.reply(card.entry, message)
                    onEscaped: {
                        input.focus = false;
                        if (card.keyboardEnabled)
                            card.forceActiveFocus();
                    }
                }
            }
        }

        NotifActions {
            id: actions
            x: card.indent
            width: parent.width - card.indent
            topPadding: Theme.scaled(10)
            entry: card.entry
            moreOpen: card.moreOpen
            folded: card.folded || card.groupCount > 1
            nested: card.nested
            keyboardEnabled: card.keyboardEnabled
        }

        Loader {
            width: parent.width
            active: card.rest !== null && card.others > 0
            visible: active
            sourceComponent: card.rest
        }
    }

    // ---- the time, and what takes its place --------------------------------
    Item {
        id: trailing

        readonly property real target: Theme.scaled(25)
        readonly property real gap: Theme.scaled(2)
        readonly property real buttons: target * 2 + gap
        // Drawn small, each answers to a 32 px target; where the two sit side
        // by side they meet halfway.
        readonly property real reach: Math.min(0, (target - Theme.inlineActionHeight) / 2)

        anchors.right: parent.right
        anchors.rightMargin: card.nested ? 0 : Theme.scaled(7)
        width: (card.groupCount > 1 ? countPill.width + Theme.scaled(5) : 0) + buttons
        height: target
        y: Math.max(0, Math.round(card.padV + (firstLine.height * heading.lineHeight - target) / 2))

        FontMetrics {
            id: firstLine
            font: heading.font
        }

        // A folded card reads as one that opens: a bare number did not say so
        // (2026-11-24 review, round 2).
        Rectangle {
            id: countPill
            visible: card.groupCount > 1
            anchors.verticalCenter: parent.verticalCenter
            width: countText.implicitWidth + countChevron.width + Theme.scaled(12)
            height: Theme.chipInnerHeight
            radius: height / 2
            color: Theme.controlTileHover

            Text {
                id: countText
                x: Theme.scaled(7)
                anchors.verticalCenter: parent.verticalCenter
                text: card.groupCount
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                font.weight: Theme.weightMedium
                font.features: Theme.tabularNumberFeatures
                color: Theme.textMid
            }

            Sym {
                id: countChevron
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(4)
                anchors.verticalCenter: parent.verticalCenter
                name: "expand_more"
                size: Theme.iconSmall
                color: Theme.textDim
            }
        }

        Text {
            id: stamp
            anchors.right: parent.right
            anchors.rightMargin: Math.max(0, card.padH + Theme.scaled(1) - parent.anchors.rightMargin)
            anchors.verticalCenter: parent.verticalCenter
            visible: !card.nested && !card.pictured
            opacity: card.lit ? 0 : 1
            text: card.progress >= 0 ? Math.round(card.progress) + "%" : Notifs.timeAgo(card.entry.arrived, card.nowMs)
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.features: Theme.tabularNumberFeatures
            color: Theme.textDim

            Behavior on opacity {
                NumberAnimation { duration: Theme.chipFadeDuration; easing.type: Easing.OutCubic }
            }
        }

        CornerButton {
            id: moreButton
            anchors.right: closeButton.left
            anchors.rightMargin: trailing.gap
            visible: card.hasMore
            leftReach: trailing.reach
            glyph: card.moreOpen ? "expand_less" : "more_horiz"
            accessibleName: card.moreOpen ? I18n.tr("Show less") : I18n.tr("More actions")
            onClicked: card.moreOpen = !card.moreOpen
        }

        CornerButton {
            id: closeButton
            anchors.right: parent.right
            glyph: "close"
            rightReach: trailing.reach
            readonly property int all: card.folded ? card.others + 1 : card.groupCount
            accessibleName: all > 1 ? I18n.format("Dismiss %1 notifications from %2", [all, card.entry.displayAppName])
                : I18n.format("Dismiss notification from %1", [card.entry.displayAppName])
            onClicked: card.closeRequested()
        }
    }

    // There for the pointer and the keyboard alike.
    component CornerButton: Rectangle {
        id: corner

        property string glyph: ""
        property string accessibleName: ""
        property real leftReach: -trailing.gap / 2
        property real rightReach: -trailing.gap / 2
        signal clicked()

        width: trailing.target
        height: width
        radius: Theme.controlRowRadius
        // On a picture it needs a ground of its own.
        color: card.pictured ? Theme.surfaceMenu : Theme.controlTileHover
        opacity: card.lit ? 1 : 0
        activeFocusOnTab: card.keyboardEnabled && visible
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        Accessible.role: Accessible.Button
        Accessible.name: accessibleName
        Accessible.onPressAction: corner.clicked()

        Behavior on opacity {
            NumberAnimation { duration: Theme.chipFadeDuration; easing.type: Easing.OutCubic }
        }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space)
                corner.clicked();
            else if (event.key === Qt.Key_Delete)
                card.closeRequested();
            else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down)
                card.moveFocus(corner, true);
            else if (event.key === Qt.Key_Left || event.key === Qt.Key_Up)
                card.moveFocus(corner, false);
            else
                return;
            event.accepted = true;
        }

        Sym {
            anchors.centerIn: parent
            name: corner.glyph
            size: Theme.iconMedium
            color: cornerMouse.containsMouse ? Theme.textHi : Theme.textMid
        }

        MouseArea {
            id: cornerMouse
            anchors.fill: parent
            anchors.leftMargin: corner.leftReach
            anchors.rightMargin: corner.rightReach
            anchors.topMargin: trailing.reach
            anchors.bottomMargin: trailing.reach
            enabled: card.lit
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (card.keyboardEnabled)
                    corner.forceActiveFocus();
                corner.clicked();
            }
        }
    }

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }
}
