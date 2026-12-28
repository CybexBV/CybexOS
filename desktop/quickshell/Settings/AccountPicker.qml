pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/PageColours.js" as PageColours
import "../Panes"

// Add an account (2026-11): the account kinds this computer's GNOME Online
// Accounts offers, in a sheet over Settings like Review changes. Google,
// Microsoft 365 and Nextcloud lead; the other kinds GOA installs follow
// under "Other accounts". Cybex OS orders and describes them itself (GOA's
// own provider groups are deprecated and would not give this split), and
// names only what the computer uses them for: calendars. Choosing one
// closes Settings and opens GOA's own sign-in dialog for that kind
// (SystemSettings.addAccount); the footer stays put while the list scrolls.
// The keyboard stays in the sheet: Tab and the arrows go round its rows and
// Cancel, and a row they reach scrolls into view.
Item {
    id: root

    // Closed while Settings stays open: the view puts focus back.
    signal dismissed()

    readonly property bool open: SystemSettings.accountPickerOpen
    readonly property var lead: ["google", "ms_graph", "owncloud"]
    readonly property var installed: SystemSettings.accountProviders
    readonly property var leading: lead.map(type => installed.find(p => p.type === type)).filter(p => p !== undefined)
    readonly property var order: ["imap_smtp", "webdav", "exchange", "kerberos"]
    readonly property var others: installed.filter(p => lead.indexOf(p.type) === -1)
        .sort((a, b) => rank(a) - rank(b))
    function rank(provider) {
        const at = order.indexOf(provider.type);
        return at === -1 ? order.length : at;
    }

    visible: open
    Accessible.role: Accessible.Dialog
    Accessible.name: I18n.tr("Add an account")

    function hide() {
        if (!open)
            return;
        SystemSettings.accountPickerOpen = false;
        dismissed();
    }
    onOpenChanged: {
        if (!open)
            return;
        sheet.list.contentY = 0;
        SystemSettings.loadAccountProviders();
        Qt.callLater(focusFirst);
    }
    Connections {
        target: SystemSettings
        function onAccountProvidersChanged() {
            if (root.open)
                Qt.callLater(root.focusFirst);
        }
    }

    // The rows in reading order, then Cancel.
    function stops() {
        const picks = [];
        for (const rows of [leadingRows, otherRows]) {
            for (let i = 0; i < rows.count; i++) {
                const item = rows.itemAt(i);
                if (item && item.visible)
                    picks.push(item);
            }
        }
        return picks.concat([cancelAction]);
    }
    function focusFirst() {
        if (open)
            stops()[0].forceActiveFocus();
    }
    function step(from, forward) {
        const all = stops();
        const at = all.indexOf(from);
        const next = at === -1 ? (forward ? 0 : all.length - 1)
            : (at + (forward ? 1 : -1) + all.length) % all.length;
        all[next].forceActiveFocus();
    }
    function reveal(item) {
        const list = sheet.list;
        const top = item.mapToItem(list.contentItem, 0, 0).y;
        const bottom = top + item.height;
        if (top < list.contentY)
            list.contentY = top;
        else if (bottom > list.contentY + list.height)
            list.contentY = bottom - list.height;
    }

    // Brand names stay as they are; generic kinds get plain names.
    function label(provider) {
        return ({
            imap_smtp: I18n.tr("Email (IMAP and SMTP)"),
            webdav: I18n.tr("Calendar and contacts (WebDAV)"),
            kerberos: I18n.tr("Enterprise login (Kerberos)")
        })[provider.type] || provider.name || provider.type;
    }
    function detail(provider) {
        return ({
            google: I18n.tr("Signs in with your browser"),
            ms_graph: I18n.tr("Personal, work or school account. Signs in with your browser"),
            owncloud: I18n.tr("Your own Nextcloud server. Signs in with your browser"),
            exchange: I18n.tr("An Exchange server run by your organization"),
            imap_smtp: I18n.tr("Any mail server"),
            webdav: I18n.tr("A CalDAV or CardDAV server"),
            kerberos: I18n.tr("A Kerberos ticket from your organization")
        })[provider.type] || "";
    }
    function choose(provider) {
        SystemSettings.addAccount(provider.type, label(provider));
    }

    SettingsSheet {
        id: sheet
        anchors.fill: parent
        glyph: "account_circle"
        tint: PageColours.of("accounts")
        title: I18n.tr("Add an account")
        detail: I18n.tr("You sign in with your browser; then Settings comes back")
        onDismissed: root.hide()

        SettingsHint {
            width: parent.width
            tone: SystemSettings.accountProvidersError !== "" ? "error" : "info"
            text: SystemSettings.accountProvidersError !== "" ? SystemSettings.accountProvidersError
                : !SystemSettings.accountProvidersLoaded ? I18n.tr("Loading account kinds…") : ""
        }
        SettingsGroup {
            width: parent.width
            visible: root.leading.length > 0
            Repeater {
                id: leadingRows
                model: root.leading
                delegate: PickRow {}
            }
        }
        SettingsGroup {
            width: parent.width
            visible: root.others.length > 0
            title: I18n.tr("Other accounts")
            Repeater {
                id: otherRows
                model: root.others
                delegate: PickRow {}
            }
        }

        answers: PaneButton {
            id: cancelAction
            label: I18n.tr("Cancel")
            onTriggered: root.hide()
            Keys.onTabPressed: event => { root.step(cancelAction, true); event.accepted = true; }
            Keys.onBacktabPressed: event => { root.step(cancelAction, false); event.accepted = true; }
            Keys.onUpPressed: event => { root.step(cancelAction, false); event.accepted = true; }
            Keys.onDownPressed: event => { root.step(cancelAction, true); event.accepted = true; }
        }
    }

    // One account kind: its mark, its name, what it is for.
    component PickRow: Rectangle {
        id: pick
        required property var modelData
        width: parent ? parent.width : 0
        height: Math.max(Theme.scaled(46), words.implicitHeight + Theme.scaled(14))
        radius: Theme.concentricRadius(Theme.controlTileRadius, Theme.scaled(3))
        color: pickMouse.containsMouse ? Theme.controlTileHover : "transparent"
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: root.label(modelData)
        Accessible.description: root.detail(modelData)
        Accessible.onPressAction: root.choose(modelData)
        Keys.onReturnPressed: root.choose(modelData)
        Keys.onEnterPressed: root.choose(modelData)
        Keys.onSpacePressed: root.choose(modelData)
        Keys.onTabPressed: event => { root.step(pick, true); event.accepted = true; }
        Keys.onBacktabPressed: event => { root.step(pick, false); event.accepted = true; }
        Keys.onUpPressed: event => { root.step(pick, false); event.accepted = true; }
        Keys.onDownPressed: event => { root.step(pick, true); event.accepted = true; }
        onActiveFocusChanged: {
            if (activeFocus)
                root.reveal(pick);
        }

        AccountLogo {
            id: logo
            x: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            providerType: pick.modelData.type
        }
        Column {
            id: words
            anchors.left: logo.right
            anchors.leftMargin: Theme.scaled(12)
            anchors.right: chevron.left
            anchors.rightMargin: Theme.controlSpacing
            anchors.verticalCenter: parent.verticalCenter
            Text {
                width: parent.width
                text: root.label(pick.modelData)
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }
            Text {
                width: parent.width
                visible: text !== ""
                text: root.detail(pick.modelData)
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.textMid
            }
        }
        Sym {
            id: chevron
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(10)
            anchors.verticalCenter: parent.verticalCenter
            name: "chevron_right"
            size: Theme.iconMedium
            color: Theme.textMid
        }
        MouseArea {
            id: pickMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.choose(pick.modelData)
        }
    }

    Keys.onEscapePressed: event => {
        root.hide();
        event.accepted = true;
    }
}
