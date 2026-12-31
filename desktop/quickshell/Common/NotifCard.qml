pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Services.Notifications
import "NotifHelpers.js" as Helpers

// The notification card anatomy (2026-11), drawn by both the toast overlay
// and the drawer's Notifications tab: source icon (monogram fallback) · a
// meta line with the app and its time · the title on its own line, two lines
// at most · the body, which gives up a line once the card carries buttons ·
// up to two action buttons, the rest under More (NotifActions). Toasts show
// × in place of the time while hovered; the drawer keeps its 24 px expand
// and dismiss buttons beside it, each answering to a 32 px target. A nested
// centre row (showApp false) folds its title into the meta line, under a
// header that already names the app. A card standing for a folded group
// (groupCount above 1) shows the count and says so to assistive technology.
//
// Surface chrome stays with the caller. This is a Rectangle, so `color`,
// `border` and `radius` are set at the call site the ordinary way, and extra
// children — the toast's countdown bar, the centre's nested separator —
// parent into it like any other child.
//
// Callers share Theme.typography.notification for message copy. The style
// object carries presentation differences (targets, timestamps, line limits).
Rectangle {
    id: card

    required property var entry
    required property var style
    property real nowMs: 0
    property int padH: 12
    property int padV: 12
    // The centre hides the icon exactly when it hides the app name (a nested
    // row under a source header already says which app it came from); the
    // toast hides it on the Notifications settings page's own switch.
    property bool showIcon: true
    property bool showApp: true
    property int groupCount: 1
    property bool groupUrgent: false
    property int iconExtent: 28
    property int iconSize: 28
    property bool framedIcon: false
    // The icon well's fill: a step above whatever the card itself is.
    property color iconWell: Theme.chip
    // Toasts can trade their compact resting height for the complete text
    // while the pointer is holding their expiry timer. History rows instead
    // opt into an explicit disclosure so merely moving through them never
    // reflows the panel.
    property bool expandTextOnHover: false
    property bool allowTextExpansion: false
    property bool textExpandedByUser: false
    // Notification history participates in keyboard traversal; toast windows
    // deliberately do not request keyboard focus.
    property bool keyboardEnabled: false
    // The island takes an answer without its list: a button asks for the
    // field, which is there while the caller says so and has the keyboard.
    property bool replyOffered: false
    property bool inIsland: false
    readonly property bool leadWithSummary: inIsland && showApp && !!entry.displaySummary
    property bool replying: false
    // A reminder goes by its own buttons, not by a × one hits in passing.
    readonly property bool closable: !entry.reminder
    readonly property bool takesReply: groupCount === 1 && entry.live === true && !!entry.notif
        && entry.notif.hasInlineReply === true
    // Where its icon is, for one that goes on to the bell.
    readonly property alias mark: sourceIcon

    signal activated
    signal closeRequested
    signal replyAsked
    signal replyLeft

    readonly property bool urgent: groupUrgent
        || entry.urgency === NotificationUrgency.Critical
    readonly property bool hovered: cardHover.hovered
    readonly property bool holdsFocus: activeFocus || closeButton.activeFocus
        || textDisclosure.activeFocus || notificationActions.hasFocusedAction
    readonly property bool textExpanded: textExpandedByUser
        || (expandTextOnHover && hovered)
    readonly property bool textTruncated: header.truncated
        || (summary.visible && summary.truncated)
        || (bodyText.visible && bodyText.truncated)
    readonly property bool showTextDisclosure: allowTextExpansion
        && (textExpandedByUser || textTruncated)
    readonly property bool actionable: groupCount > 1 || Notifs.canActivate(entry)
    readonly property int bodyLines: Helpers.bodyLineLimit(card.style.bodyLines,
        notificationActions.hasButtons)
    // Real, not int: a card's height is text metrics plus padding and lands
    // on fractions, and truncating it costs a pixel that then shifts every
    // card below this one.
    readonly property real contentHeight: cardContent.implicitHeight + card.padV * 2

    height: contentHeight
    activeFocusOnTab: keyboardEnabled
    Accessible.role: actionable ? Accessible.Button : Accessible.StaticText
    Accessible.name: entry.displaySummary
        ? I18n.format("%1: %2", [entry.displayAppName || I18n.tr("Notification"), entry.displaySummary])
        : entry.displayAppName || I18n.tr("Notification")
    Accessible.description: (entry.displayBody || "")
        + ((entry.occurrences || 1) > 1
            ? " · " + I18n.format("Repeated %1 times", [entry.occurrences]) : "")
        + (groupCount > 1 ? " · " + I18n.format("%1 notifications", [groupCount]) : "")
    Accessible.onPressAction: {
        if (card.actionable)
            card.activated();
    }

    Keys.onPressed: event => {
        if (card.actionable && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                || event.key === Qt.Key_Space)) {
            card.activated();
            event.accepted = true;
        } else if (card.keyboardEnabled && event.key === Qt.Key_Delete) {
            card.closeRequested();
            event.accepted = true;
        } else if (card.keyboardEnabled
                && (event.key === Qt.Key_Right || event.key === Qt.Key_Down)) {
            card.moveFocus(card, true);
            event.accepted = true;
        } else if (card.keyboardEnabled
                && (event.key === Qt.Key_Left || event.key === Qt.Key_Up)) {
            card.moveFocus(card, false);
            event.accepted = true;
        }
    }

    function toggleTextExpansion() {
        textExpandedByUser = !textExpandedByUser;
    }

    function moveFocus(item, forward) {
        const next = item.nextItemInFocusChain(forward);
        if (next)
            next.forceActiveFocus();
    }

    onEntryChanged: textExpandedByUser = false

    HoverHandler {
        id: cardHover
    }

    MouseArea {
        anchors.fill: parent
        enabled: card.actionable
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (card.keyboardEnabled)
                card.forceActiveFocus();
            card.activated();
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: card.radius
        color: "transparent"
        border.width: Theme.focusWidth(card.activeFocus)
        border.color: Theme.focusRing
    }

    TextMetrics {
        id: stampReserve
        // The widest relative time this card shows, so the meta line keeps
        // its width as "now" becomes "12m".
        font.family: card.style.stampFace
        font.pixelSize: card.style.stampSize
        font.weight: Theme.weightMedium
        text: "88m"
    }

    Row {
        id: cardContent
        x: card.padH
        y: card.padV
        width: parent.width - card.padH * 2
        spacing: card.showIcon ? Theme.scaled(10) : 0

        NotifIcon {
            id: sourceIcon
            roundMonogram: card.inIsland
            visible: card.showIcon
            width: card.iconExtent
            height: card.iconExtent
            iconSize: card.iconSize
            framed: card.framedIcon
            wellColor: card.iconWell
            entry: card.entry
            urgent: card.urgent
        }

        Column {
            width: cardContent.width
                - (card.showIcon ? card.iconExtent + cardContent.spacing : 0)
            spacing: Theme.scaled(2)

            // Line 1: the source and its time. Its trailing controls keep
            // one target height so the title below never moves on hover.
            Item {
                width: parent.width
                height: Math.max(header.implicitHeight, trailing.height)

                Text {
                    id: header
                    textFormat: Text.PlainText
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    readonly property real room: Math.max(0, parent.width - trailing.width - Theme.controlSpacing)
                    width: card.leadWithSummary
                        ? Math.min(implicitWidth, Math.max(0, room - appLabel.width - Theme.px(9))) : room
                    text: card.leadWithSummary ? summary.text : card.showApp ? card.entry.displayAppName
                        : (card.entry.displaySummary || card.entry.displayAppName)
                    font.family: card.style.face
                    font.pixelSize: card.showApp && !card.inIsland
                        ? Theme.typography.metadata : card.style.header
                    font.weight: card.showApp && !card.inIsland
                        ? Theme.weightMedium : Theme.weightSemibold
                    color: card.showApp && !card.inIsland ? Theme.textLow : Theme.textHi
                    wrapMode: card.textExpanded || card.leadWithSummary ? Text.Wrap : Text.NoWrap
                    maximumLineCount: card.leadWithSummary && !card.textExpanded ? Helpers.TITLE_LINES : 2147483647
                    elide: card.textExpanded ? Text.ElideNone : Text.ElideRight
                }

                Text {
                    id: appLabel
                    visible: card.leadWithSummary
                    anchors.left: header.right
                    anchors.leftMargin: Theme.px(9)
                    anchors.baseline: header.baseline
                    width: Math.min(implicitWidth, header.room * 0.38)
                    text: card.leadWithSummary ? card.entry.displayAppName : ""
                    textFormat: Text.PlainText
                    font.family: card.style.face
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textMid
                    elide: Text.ElideRight
                }

                // [count] [time | ×] [expand] for toasts and nested rows,
                // [count] [expand] [time] [×] for the drawer, whose × is
                // always there. An expand slot is reserved whenever the
                // card allows one: letting `textTruncated` add its width
                // creates a binding loop at runtime.
                Item {
                    id: trailing

                    readonly property real target: card.style.target
                    readonly property real gap: Theme.scaled(2)
                    readonly property bool closeBeside: card.style.closeAlways
                    readonly property real countWidth: card.groupCount > 1
                        ? countPill.width + gap : 0
                    readonly property real stampWidth: Math.ceil(Math.max(
                        stampReserve.advanceWidth, stamp.implicitWidth))
                    readonly property real stampSlot: closeBeside
                        ? stampWidth : Math.max(stampWidth, target)
                    readonly property real expandWidth: card.allowTextExpansion
                        ? target + gap : 0
                    readonly property real expandX: closeBeside
                        ? countWidth : countWidth + stampSlot + gap
                    readonly property real stampRight: closeBeside
                        ? countWidth + expandWidth + stampSlot
                        : countWidth + stampSlot
                    // × and the disclosure keep their drawn size, but each
                    // answers to at least a 32 px target (negative margins:
                    // the hit area reaches past the drawing). Where the two
                    // sit side by side, 2 px apart, they meet halfway.
                    readonly property real hitInset: Math.min(0,
                        (target - Theme.inlineActionHeight) / 2)
                    readonly property bool adjacent: !closeBeside && card.allowTextExpansion

                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: countWidth + expandWidth + stampSlot
                        + (closeBeside ? gap + target : 0)
                    height: target

                    // Collapsed-group count. The toast never groups, so this
                    // never renders there. Outlined, with a chevron, so a
                    // folded card reads as one that opens (2026-11-24 review,
                    // round 2: a bare number did not say so).
                    Rectangle {
                        id: countPill
                        visible: card.groupCount > 1
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: countText.implicitWidth + countChevron.width + 14
                        height: Theme.chipInnerHeight
                        radius: Theme.chipRadius
                        color: "transparent"
                        border.width: 1
                        border.color: Theme.stroke

                        Sym {
                            id: countChevron
                            anchors.right: parent.right
                            anchors.rightMargin: 5
                            anchors.verticalCenter: parent.verticalCenter
                            name: "expand_more"
                            size: card.style.pill
                            color: Theme.textDim
                        }

                        Text {
                            id: countText
                            anchors.left: parent.left
                            anchors.leftMargin: 7
                            anchors.verticalCenter: parent.verticalCenter
                            text: card.groupCount
                            font.family: card.style.face
                            font.pixelSize: card.style.pill
                            font.weight: Theme.weightMedium
                            font.features: Theme.tabularNumberFeatures
                            color: Theme.textMid
                        }
                    }

                    // A toast's time and × share one spot, so the card never
                    // reflows when the pointer enters.
                    Text {
                        id: stamp
                        x: trailing.stampRight - width
                        anchors.verticalCenter: parent.verticalCenter
                        opacity: trailing.closeBeside || !card.closable
                            || !(card.hovered || closeButton.activeFocus) ? 1 : 0
                        text: Notifs.timeAgo(card.entry.arrived, card.nowMs)
                        font.family: card.style.stampFace
                        font.pixelSize: card.style.stampSize
                        font.weight: Theme.weightMedium
                        font.features: Theme.tabularNumberFeatures
                        color: Theme.textLow

                        Behavior on opacity {
                            NumberAnimation {
                                duration: Theme.chipFadeDuration / 2
                                easing.type: Easing.OutCubic
                            }
                        }
                    }

                    Rectangle {
                        id: textDisclosure

                        visible: card.showTextDisclosure
                        x: trailing.expandX
                        anchors.verticalCenter: parent.verticalCenter
                        width: trailing.target
                        height: width
                        radius: Theme.chipRadius
                        color: disclosureMouse.containsMouse || activeFocus
                            ? Theme.hoverFillStrong : "transparent"
                        activeFocusOnTab: visible && card.keyboardEnabled
                        border.width: Theme.focusWidth(activeFocus)
                        border.color: Theme.focusRing

                        Accessible.role: Accessible.Button
                        Accessible.name: card.textExpandedByUser
                            ? I18n.tr("Collapse notification text")
                            : I18n.tr("Show full notification")
                        Accessible.onPressAction: card.toggleTextExpansion()

                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                                    || event.key === Qt.Key_Space) {
                                card.toggleTextExpansion();
                                event.accepted = true;
                            } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down) {
                                card.moveFocus(textDisclosure, true);
                                event.accepted = true;
                            } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Up) {
                                card.moveFocus(textDisclosure, false);
                                event.accepted = true;
                            }
                        }

                        Sym {
                            anchors.centerIn: parent
                            name: card.textExpandedByUser
                                ? "expand_less" : "expand_more"
                            size: card.style.close
                            color: disclosureMouse.containsMouse
                                || textDisclosure.activeFocus
                                ? Theme.textHi : Theme.textDim
                        }

                        MouseArea {
                            id: disclosureMouse
                            anchors.fill: parent
                            anchors.leftMargin: trailing.adjacent ? -trailing.gap / 2 : trailing.hitInset
                            anchors.rightMargin: trailing.hitInset
                            anchors.topMargin: trailing.hitInset
                            anchors.bottomMargin: trailing.hitInset
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                textDisclosure.forceActiveFocus();
                                card.toggleTextExpansion();
                            }
                        }
                    }

                    Rectangle {
                        id: closeButton

                        readonly property bool shown: card.closable
                            && (trailing.closeBeside || card.hovered || activeFocus)

                        x: trailing.closeBeside ? trailing.width - width
                            : trailing.stampRight - width
                        anchors.verticalCenter: parent.verticalCenter
                        width: trailing.target
                        height: width
                        radius: Theme.chipRadius
                        opacity: shown ? 1 : 0
                        color: closeMouse.containsMouse || activeFocus
                            ? Theme.hoverFillStrong : "transparent"
                        visible: card.closable
                        activeFocusOnTab: card.keyboardEnabled
                        border.width: Theme.focusWidth(activeFocus)
                        border.color: Theme.focusRing
                        Accessible.role: Accessible.Button
                        Accessible.name: card.groupCount > 1
                            ? (card.entry.displayAppName
                                ? I18n.format("Dismiss %1 notifications from %2",
                                    [card.groupCount, card.entry.displayAppName])
                                : I18n.format("Dismiss %1 notifications", [card.groupCount]))
                            : card.entry.displayAppName
                            ? I18n.format("Dismiss notification from %1", [card.entry.displayAppName])
                            : I18n.tr("Dismiss notification from this app")
                        Accessible.onPressAction: card.closeRequested()

                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                                    || event.key === Qt.Key_Space
                                    || event.key === Qt.Key_Delete) {
                                card.closeRequested();
                                event.accepted = true;
                            } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down) {
                                card.moveFocus(closeButton, true);
                                event.accepted = true;
                            } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Up) {
                                card.moveFocus(closeButton, false);
                                event.accepted = true;
                            }
                        }

                        Sym {
                            anchors.centerIn: parent
                            name: "close"
                            size: card.style.close
                            color: closeMouse.containsMouse
                                ? Theme.textHi : card.style.closeColor
                        }

                        MouseArea {
                            id: closeMouse
                            anchors.fill: parent
                            anchors.leftMargin: trailing.hitInset
                            anchors.rightMargin: trailing.adjacent ? -trailing.gap / 2 : trailing.hitInset
                            anchors.topMargin: trailing.hitInset
                            anchors.bottomMargin: trailing.hitInset
                            enabled: closeButton.shown
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (card.keyboardEnabled)
                                    closeButton.forceActiveFocus();
                                card.closeRequested();
                            }
                        }

                        Behavior on opacity {
                            NumberAnimation {
                                duration: Theme.chipFadeDuration / 2
                                easing.type: Easing.OutCubic
                            }
                        }
                    }

                }
            }

            // Line 2: the title on its own line.
            Text {
                id: summary
                textFormat: Text.PlainText
                visible: card.showApp && !card.leadWithSummary && card.entry.displaySummary !== ""
                width: parent.width
                text: card.entry.displaySummary === "Verification notification"
                    ? I18n.tr("Verification notification") : card.entry.displaySummary || ""
                font.family: card.style.face
                font.pixelSize: card.style.header
                font.weight: Theme.weightSemibold
                color: Theme.textHi
                wrapMode: Text.Wrap
                maximumLineCount: card.textExpanded
                    ? 2147483647 : Helpers.TITLE_LINES
                elide: card.textExpanded ? Text.ElideNone : Text.ElideRight
            }

            Text {
                id: bodyText
                textFormat: Text.PlainText
                visible: text !== "" && card.bodyLines > 0
                width: parent.width
                text: card.entry.displayBody === "Content redacted"
                    ? I18n.tr("Content redacted") : card.entry.displayBody || ""
                font.family: card.style.face
                font.pixelSize: card.style.body
                color: card.urgent ? Theme.textHi : card.style.bodyColor
                wrapMode: Text.Wrap
                maximumLineCount: card.textExpanded
                    ? 2147483647 : Math.max(1, card.bodyLines)
                elide: card.textExpanded ? Text.ElideNone : Text.ElideRight
                lineHeight: card.style.bodyLeading
            }

            Text {
                visible: (card.entry.occurrences || 1) > 1
                text: I18n.format("Repeated %1 times", [card.entry.occurrences || 1])
                font.family: card.style.face
                font.pixelSize: card.style.pill
                color: Theme.textDim
            }

            // Determinate progress bar for senders reporting hints.value / x-kde-progress.
            Loader {
                readonly property real pct: card.entry.progress === true
                    && typeof card.entry.progressValue === "number"
                    && card.entry.progressValue >= 0
                    ? Math.max(0, Math.min(100, card.entry.progressValue)) : -1
                active: pct >= 0
                visible: active
                width: parent.width
                height: active ? Theme.scaled(16) : 0

                sourceComponent: Item {
                    id: progressBlock
                    readonly property real pct: card.entry.progress === true
                        && typeof card.entry.progressValue === "number"
                        && card.entry.progressValue >= 0
                        ? Math.max(0, Math.min(100, card.entry.progressValue)) : -1
                    width: parent ? parent.width : 0
                    height: Theme.scaled(16)

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: progressLabel.left
                        anchors.rightMargin: Theme.scaled(8)
                        anchors.verticalCenter: parent.verticalCenter
                        height: Theme.scaled(4)
                        radius: height / 2
                        color: Theme.hairline
                        clip: true

                        Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: progressBlock.pct >= 0
                                ? parent.width * (progressBlock.pct / 100) : 0
                            radius: parent.radius
                            color: Theme.accent

                            Behavior on width {
                                enabled: !Theme.reducedMotion
                                NumberAnimation { duration: Theme.brief; easing.type: Easing.OutCubic }
                            }
                        }
                    }

                    Text {
                        id: progressLabel
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: progressBlock.pct >= 0 ? Math.round(progressBlock.pct) + "%" : ""
                        font.family: Theme.fontNumeric
                        font.pixelSize: Theme.typography.metadata
                        font.weight: Theme.weightMedium
                        font.features: Theme.tabularNumberFeatures
                        color: Theme.textMid
                    }
                }
            }

            // Prominent one-tap OTP / verification code copy pill: always visible
            // on unread OTP cards without needing to hover or hunt under More.
            Loader {
                readonly property string code: !card.entry.restored
                    && card.groupCount === 1
                    && (card.entry.codes || []).length > 0
                    ? String(card.entry.codes[0]) : ""
                readonly property Item pillItem: item as Item
                active: code !== ""
                visible: active
                width: active && pillItem ? pillItem.width : 0
                height: active && pillItem ? pillItem.height : 0

                sourceComponent: Rectangle {
                    id: otpPill
                    readonly property string code: !card.entry.restored
                        && card.groupCount === 1
                        && (card.entry.codes || []).length > 0
                        ? String(card.entry.codes[0]) : ""
                    readonly property bool copied: code !== "" && Notifs.lastCopiedCode === code

                    width: Math.min(cardContent.width, otpRow.implicitWidth + Theme.scaled(18))
                    height: Math.max(Theme.scaled(28), otpRow.implicitHeight + Theme.scaled(8))
                    radius: Theme.chipRadius + 2
                    color: copied
                        ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, Theme.dark ? 0.28 : 0.20)
                        : otpMouse.containsMouse
                            ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, Theme.dark ? 0.24 : 0.16)
                            : Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, Theme.dark ? 0.14 : 0.10)
                    border.width: 1
                    border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b,
                        copied ? 0.65 : 0.35)
                    activeFocusOnTab: visible && card.keyboardEnabled
                    Accessible.role: Accessible.Button
                    Accessible.name: copied
                        ? I18n.tr("Verification code copied")
                        : I18n.format("Copy code %1", [code])
                    Accessible.onPressAction: if (otpPill.code !== "")
                        Notifs.invoke(card.entry, { kind: "copy-code", value: otpPill.code })

                    Keys.onPressed: event => {
                        if (otpPill.code !== "" && (event.key === Qt.Key_Return
                                || event.key === Qt.Key_Enter || event.key === Qt.Key_Space)) {
                            Notifs.invoke(card.entry, { kind: "copy-code", value: otpPill.code });
                            event.accepted = true;
                        }
                    }

                    Row {
                        id: otpRow
                        anchors.centerIn: parent
                        spacing: Theme.scaled(6)

                        Sym {
                            anchors.verticalCenter: parent.verticalCenter
                            name: otpPill.copied ? "check" : "content_copy"
                            size: Theme.iconSmall
                            color: Theme.accentText
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: otpPill.code
                            font.family: Theme.fontNumeric
                            font.pixelSize: Theme.typography.control
                            font.weight: Theme.weightBold
                            font.features: Theme.tabularNumberFeatures
                            font.letterSpacing: 0.6
                            color: Theme.textHi
                            Accessible.ignored: true
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: otpPill.copied ? I18n.tr("Copied") : I18n.tr("Copy")
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                            color: Theme.accentText
                            Accessible.ignored: true
                        }
                    }

                    MouseArea {
                        id: otpMouse
                        anchors.fill: parent
                        enabled: otpPill.visible
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Notifs.invoke(card.entry, { kind: "copy-code", value: otpPill.code })
                    }
                }
            }

            // Inline quick-reply field for interactive drawers and, once
            // asked for, the island (never steals focus on floating
            // NotificationToasts where keyboardEnabled is false).
            Loader {
                readonly property bool available: (card.keyboardEnabled || card.replying) && card.takesReply
                active: available
                visible: active
                focus: active && card.replying
                width: parent.width
                height: active ? (card.inIsland ? Theme.px(42) : Theme.scaled(32)) : 0

                sourceComponent: Rectangle {
                    id: replyBox
                    width: parent ? parent.width : 0
                    radius: Theme.chipRadius + 2
                    color: Theme.chip
                    border.width: replyInput.activeFocus ? Theme.focusWidth(true) : 1
                    border.color: replyInput.activeFocus ? Theme.focusRing : Theme.stroke

                    TextInput {
                        id: replyInput
                        objectName: "replyField"
                        readonly property string recipient: InboxSession.draftId(card.entry)
                        onRecipientChanged: text = InboxSession.draft(card.entry)
                        onTextEdited: InboxSession.remember(card.entry, text)
                        Component.onCompleted: {
                            text = InboxSession.draft(card.entry);
                            if (card.replying)
                                Qt.callLater(focusReply);
                        }
                        // Let the Loader finish adopting the field before
                        // handing the shortcut's keyboard focus to it.
                        function focusReply() {
                            if (card.replying && visible)
                                forceActiveFocus(Qt.ShortcutFocusReason);
                        }
                        Keys.onEscapePressed: event => {
                            event.accepted = card.replying;
                            if (card.replying) {
                                InboxSession.remember(card.entry, "");
                                card.replyLeft();
                            }
                        }
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.scaled(10)
                        anchors.right: sendReplyBtn.left
                        anchors.rightMargin: Theme.scaled(6)
                        anchors.verticalCenter: parent.verticalCenter
                        enabled: replyBox.visible
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textHi
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.accentFg
                        clip: true
                        Keys.onReturnPressed: {
                            if (text.trim() !== "") {
                                Notifs.reply(card.entry, text);
                                text = "";
                            }
                        }

                        Text {
                            visible: replyInput.text === ""
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width
                            text: card.entry.notif && card.entry.notif.inlineReplyPlaceholder
                                ? String(card.entry.notif.inlineReplyPlaceholder)
                                : I18n.tr("Reply…")
                            font: replyInput.font
                            color: Theme.textDim
                            elide: Text.ElideRight
                            Accessible.ignored: true
                        }
                    }

                    Rectangle {
                        id: sendReplyBtn
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.scaled(4)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(Theme.scaled(44), sendReplyText.implicitWidth
                            + (card.inIsland ? Theme.px(26) : Theme.scaled(12)))
                        height: card.inIsland ? Theme.px(32) : Theme.scaled(24)
                        radius: Theme.chipRadius
                        color: replyInput.text.trim() !== "" ? (card.inIsland ? Island.ink : Theme.accent) : Theme.chipHover
                        activeFocusOnTab: replyBox.visible
                        Accessible.role: Accessible.Button
                        Accessible.name: I18n.tr("Send reply")
                        Accessible.onPressAction: {
                            if (replyInput.text.trim() !== "") {
                                Notifs.reply(card.entry, replyInput.text);
                                replyInput.text = "";
                            }
                        }

                        Text {
                            id: sendReplyText
                            anchors.centerIn: parent
                            text: I18n.tr("Send")
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.metadata
                            font.weight: Theme.weightSemibold
                            color: replyInput.text.trim() !== "" ? (card.inIsland ? Island.inkForeground : Theme.accentFg) : Theme.textMid
                            Accessible.ignored: true
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: replyBox.visible && replyInput.text.trim() !== ""
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                Notifs.reply(card.entry, replyInput.text);
                                replyInput.text = "";
                            }
                        }
                    }
                }
            }

            NotifActions {
                id: notificationActions
                width: parent.width
                topPadding: Theme.scaled(6)
                entry: card.entry
                available: card.groupCount === 1
                replies: card.replyOffered && card.takesReply && !card.replying
                onReplyAsked: card.replyAsked()
                reveal: card.groupCount === 1 && (card.hovered || card.activeFocus
                    || closeButton.activeFocus || textDisclosure.activeFocus
                    || notificationActions.hasFocusedAction)
                keyboardEnabled: card.keyboardEnabled
                face: card.style.face
                pixelSize: card.style.pill
            }
        }
    }

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }
}
