pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers

// Connect offers the chosen password manager first, Google sign-in when
// Chrome is the default browser, then the assistant. The guide returns when
// the agent signs in or the manager or Chrome window closes.
// Ticks come from live state only: the agent's sign-in, whether 1Password
// has an account, counted in its own database, and whether Chrome's profile
// is signed in to Google, from its Local State.
//
// Continue is the step's one primary button; the accounts' own buttons are
// secondary, and "Recommended" marks the assistant (2026-11-24 review: four
// filled buttons competed). Every sign-in needs the internet, so while the
// computer is known to be offline they are off and say why. Unknown is not
// offline: without NetworkManager's answer nothing is blocked.
Item {
    id: root
    readonly property bool online: EthernetState.connected || WifiState.connected || NetworkStatus.online
    readonly property bool offline: NetworkStatus.known && !root.online
    // The sign-ins this computer offers, in order.
    readonly property var shown: [Welcome.passwordAvailable ? "password" : "", Welcome.googleAvailable ? "google" : "",
        Assistant.available ? "assistant" : ""].filter(id => id !== "")
    readonly property var installed: AssistantHelpers.AGENT_IDS.filter(id => (Assistant.agents[id] || {}).available === true)
    // The agents the copy names: the installed ones, or both when neither
    // is (the step then points to Software).
    readonly property var agentNames: (root.installed.length > 0 ? root.installed : AssistantHelpers.AGENT_IDS)
        .map(id => AssistantHelpers.AGENT_LABELS[id] || id)
    readonly property string agentPhrase: root.agentNames.length > 1
        ? I18n.format("%1 or %2", [root.agentNames[0], root.agentNames[1]]) : root.agentNames[0] || ""
    readonly property bool signingIn: Assistant.signingIn !== ""
    // The sign-in would open in the browser the chosen one replaces.
    readonly property bool browserWaits: Assistant.connected && root.installed.length > 0 && Welcome.signInWaits
        && !Assistant.agentReady && !root.signingIn
    readonly property bool authUnknown: Assistant.agentInstalled && (Assistant.agents[Assistant.agent] || {}).auth === "unknown"
    Claim { active: root.visible; onClaimed: EthernetState.acquire(); onReleased: EthernetState.release() }
    Component.onCompleted: { Assistant.refreshAuth(); Welcome.refreshPassword(); Welcome.refreshGoogle(); }
    // A sign-in finished in 1Password or Chrome while the guide is showing
    // shows up too: Chrome saves its Local State some seconds later.
    Timer {
        readonly property bool password: Welcome.manager === "onepassword" && Welcome.passwordOpened && !Welcome.passwordSignedIn
        readonly property bool google: Welcome.googleOpened && !Welcome.googleSignedIn
        interval: Math.max(50, Number(Quickshell.env("CYBEXOS_WELCOME_POLL_MS")) || 4000)
        repeat: true
        running: root.visible && !Welcome.aside && (password || google)
        onTriggered: {
            if (password) Welcome.refreshPassword();
            if (google) Welcome.refreshGoogle();
        }
    }

    // One account: what it is, its name and what connecting it does, under a
    // rule that lights up once it is connected, as the step line does.
    component ConnectCard: Item {
        id: card
        property string kicker: ""
        property string title: ""
        property string body: ""
        property string status: ""
        // done, amber (needs something) or fog (waiting).
        property string statusTone: "fog"
        property string statusGlyph: ""
        property bool recommended: false
        default property alias actions: actionRow.data
        readonly property real textHeight: texts.implicitHeight
        Rectangle {
            width: parent.width
            height: Kiosk.rule
            color: card.statusTone === "done" ? Kiosk.ink : Kiosk.line
        }
        Column {
            id: texts
            y: Kiosk.px(20)
            width: card.width
            Item {
                width: parent.width
                height: kickerText.implicitHeight
                KioskText {
                    id: kickerText
                    anchors.left: parent.left
                    anchors.right: badge.left
                    anchors.rightMargin: Kiosk.px(10)
                    text: card.kicker
                    size: 17
                    tone: "fog"
                    elide: Text.ElideRight
                }
                KioskText {
                    id: badge
                    anchors.right: parent.right
                    visible: card.recommended
                    width: visible ? implicitWidth : 0
                    text: I18n.tr("Recommended")
                    size: 17
                    font.weight: Font.Medium
                }
            }
            Item { width: 1; height: Kiosk.px(4) }
            KioskText {
                width: parent.width
                text: card.title
                size: 40
                font.weight: Font.Bold
                font.letterSpacing: -Kiosk.px(1.9)
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Math.round(Kiosk.px(24))
                elide: Text.ElideRight
                Accessible.role: Accessible.Heading
            }
            Item { width: 1; height: Kiosk.px(10) }
            KioskText { width: parent.width; text: card.body; size: 18; tone: "fog"; wrapMode: Text.WordWrap }
            Item { width: 1; height: Kiosk.px(16); visible: card.status !== "" }
            Row {
                visible: card.status !== ""
                width: parent.width
                spacing: Kiosk.px(10)
                KioskIcon {
                    id: statusIcon
                    name: card.statusGlyph
                    designSize: 22
                    color: card.statusTone === "done" ? Kiosk.ink : card.statusTone === "amber" ? Kiosk.amber : Kiosk.fog
                }
                KioskText {
                    width: parent.width - statusIcon.width - parent.spacing
                    text: card.status
                    size: 17
                    font.weight: Font.Medium
                    tone: card.statusTone === "amber" ? "amber" : "ink"
                    wrapMode: Text.WordWrap
                }
            }
        }
        Flow {
            id: actionRow
            y: cards.actionTop
            width: card.width
            spacing: Kiosk.px(10)
        }
    }

    KioskIntro {
        title: I18n.tr("Connect your accounts.")
        lead: root.offline ? "" : Welcome.appsPending ? I18n.tr("Your apps are being set up. You can finish signing in later.")
            : Welcome.passwordAvailable ? I18n.format("Open %1 first to use your saved passwords. You can skip any of these steps.", [Welcome.passwordName])
            : Welcome.googleAvailable && Assistant.available ? I18n.tr("Both are optional. Sign in to Google first if your AI account uses it.")
            : Assistant.available ? I18n.tr("Optional, and recommended: your assistant can then check this computer and help with what it finds.")
            : I18n.tr("Optional: sign in to Chrome with your Google account.")
    }
    // Every sign-in needs the internet; say so before a button fails, where
    // the step otherwise says what it is for.
    Row {
        x: Kiosk.px(56)
        y: Kiosk.px(200)
        visible: root.offline
        spacing: Kiosk.px(12)
        KioskIcon { anchors.verticalCenter: parent.verticalCenter; name: "wifi_off"; designSize: 22; color: Kiosk.amber }
        KioskText {
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("You are offline. Connect to a network to sign in.")
            size: 20
            tone: "amber"
        }
        KioskLink {
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.tr("Connect")
            size: 20
            Accessible.name: I18n.tr("Connect to a network")
            onClicked: {
                Welcome.stepAside(false);
                Settings.showPanel("network");
            }
        }
    }

    Row {
        id: cards
        // The accounts share the longest text's height, so their buttons line up.
        readonly property real actionTop: Kiosk.px(20 + 18) + Math.max(Kiosk.px(150), passwordCard.visible ? passwordCard.textHeight : 0,
            googleCard.visible ? googleCard.textHeight : 0, assistantCard.visible ? assistantCard.textHeight : 0)
        readonly property real cardWidth: root.shown.length > 1
            ? (width - spacing * (root.shown.length - 1)) / root.shown.length : Kiosk.px(560)
        x: Kiosk.px(56)
        y: Kiosk.px(250)
        width: Kiosk.px(1168)
        height: Kiosk.px(570) - y
        spacing: Kiosk.px(44)

        ConnectCard {
            id: passwordCard
            readonly property bool chromeAddsExtension: Welcome.manager === "onepassword" && Welcome.googleAvailable
            visible: Welcome.passwordAvailable
            width: cards.cardWidth
            height: parent.height
            kicker: I18n.tr("Password manager")
            title: Welcome.passwordName
            body: Welcome.manager === "keepassxc"
                ? I18n.tr("Open or create a database. In KeePassXC settings, turn on Browser Integration and approve the connection.")
                : chromeAddsExtension ? I18n.tr("Sign in to 1Password to unlock your vault. Chrome adds the extension automatically when online.")
                : I18n.format("Sign in to %1 to unlock your vault. Add its browser extension to fill in passwords on websites.", [Welcome.passwordName])
            status: Welcome.passwordSignedIn ? I18n.tr("Signed in to 1Password.")
                : root.offline && Welcome.manager !== "keepassxc" ? I18n.tr("Signing in needs the internet.")
                : Welcome.passwordOpened ? I18n.format("Finish in %1, then close its window to come back.", [Welcome.passwordName]) : ""
            statusTone: Welcome.passwordSignedIn ? "done" : "fog"
            statusGlyph: Welcome.passwordSignedIn ? "check" : root.offline ? "wifi_off" : "open_in_new"
            KioskButton {
                small: true
                objectName: "connectPassword"
                text: I18n.format("Open %1", [Welcome.passwordName])
                enabled: Welcome.passwordSignedIn || !root.offline || Welcome.manager === "keepassxc"
                onClicked: Welcome.openPassword()
            }
            KioskLink {
                objectName: "connectExtension"
                height: Kiosk.px(40)
                verticalAlignment: Text.AlignVCenter
                text: passwordCard.chromeAddsExtension ? I18n.tr("View extension…") : I18n.tr("Add to browser…")
                size: 16
                // Still to come with a browser on its way, so it shows, off.
                visible: DefaultApplications.extensionUrl !== "" || DefaultApplications.pendingExtensionUrl !== ""
                enabled: DefaultApplications.extensionUrl !== "" && !root.offline && !DefaultApplications.busy
                onClicked: {
                    Welcome.stepAside(false);
                    DefaultApplications.openExtension();
                }
            }
        }

        ConnectCard {
            id: googleCard
            visible: Welcome.googleAvailable
            width: cards.cardWidth
            height: parent.height
            kicker: I18n.tr("Browser")
            title: I18n.tr("Google account")
            body: I18n.tr("Sign in to Chrome with your Google account. Your bookmarks, passwords and history come along and stay in sync.")
            status: Welcome.googleSignedIn ? (Welcome.googleAccount.account !== ""
                    ? I18n.format("Signed in to Chrome as %1.", [Welcome.googleAccount.account]) : I18n.tr("Signed in to Chrome."))
                : root.offline ? I18n.tr("Signing in needs the internet.")
                : Welcome.googleOpened ? I18n.tr("Chrome is open. Sign in there, then close its window to come back.") : ""
            statusTone: Welcome.googleSignedIn ? "done" : "fog"
            statusGlyph: Welcome.googleSignedIn ? "check" : root.offline ? "wifi_off" : "open_in_new"
            KioskButton {
                small: true
                objectName: "connectGoogle"
                text: Welcome.googleSignedIn ? I18n.tr("Open Chrome")
                    : Welcome.googleOpened ? I18n.tr("Open Chrome again") : I18n.tr("Sign in to Chrome")
                enabled: Welcome.googleSignedIn || !root.offline
                onClicked: Welcome.openGoogle()
            }
        }

        ConnectCard {
            id: assistantCard
            visible: Assistant.available
            width: cards.cardWidth
            height: parent.height
            recommended: true
            kicker: I18n.tr("AI assistant")
            title: I18n.tr("Ask Cybex")
            // Names only the agents this computer offers.
            body: I18n.format("Sign in with %1. Your assistant can then check this computer for missing drivers and other problems, and fix what it finds once you agree.",
                [root.agentPhrase])
            readonly property bool waitsForNetwork: root.offline && Assistant.connected && root.installed.length > 0
                && !Assistant.agentReady && !root.signingIn
            status: !Assistant.connected ? I18n.tr("The assistant service is not running.")
                : root.installed.length === 0 ? I18n.tr("Claude Code and Codex are not installed. Add one in Software.")
                : Assistant.agentReady ? I18n.format("Connected with %1.", [Assistant.agentLabel])
                : root.signingIn ? I18n.tr("Finish signing in in your browser. The guide comes back by itself.")
                : assistantCard.waitsForNetwork ? I18n.tr("Signing in needs the internet.")
                : root.browserWaits ? I18n.format(Welcome.browserWait === "restart" ? I18n.tr("%1 is ready after a restart. The guide then goes on here, and you sign in with it.")
                        : Welcome.browserWait === "confirm" ? I18n.tr("%1 is ready to install. Confirm it first, so you sign in with it.")
                        : I18n.tr("%1 is still being installed. You can sign in with it in a moment."), [Welcome.pendingBrowser])
                : root.authUnknown ? I18n.tr("Sign-in status could not be checked.")
                : ""
            statusTone: Assistant.connected && Assistant.agentReady ? "done"
                : root.signingIn || assistantCard.waitsForNetwork || (root.browserWaits && Welcome.browserWait === "installing") ? "fog" : "amber"
            statusGlyph: Assistant.connected && Assistant.agentReady ? "check" : root.signingIn ? "progress_activity"
                : assistantCard.waitsForNetwork ? "wifi_off"
                : root.browserWaits && Welcome.browserWait === "installing" ? "progress_activity" : "warning"

            KioskButton {
                small: true
                visible: !Assistant.connected
                text: I18n.tr("Start the assistant")
                onClicked: Assistant.fix("service")
            }
            KioskButton {
                small: true
                visible: Assistant.connected && root.installed.length === 0
                text: I18n.tr("Open Software")
                onClicked: {
                    Welcome.stepAside(false);
                    Software.show();
                }
            }
            // The browser chosen on Apps comes first; whoever is in a hurry
            // can sign in with the one that is here.
            KioskButton {
                small: true
                objectName: "connectBrowserSetup"
                visible: root.browserWaits
                text: Welcome.browserWait === "restart" ? I18n.tr("Restart now")
                    : Welcome.browserWait === "confirm" ? I18n.tr("Confirm installation…") : I18n.tr("Show installation…")
                onClicked: {
                    if (Welcome.browserWait === "restart") Session.reboot();
                    else Welcome.showSoftware();
                }
            }
            KioskLink {
                objectName: "connectSignInAnyway"
                height: Kiosk.px(40)
                verticalAlignment: Text.AlignVCenter
                size: 16
                visible: root.browserWaits && Welcome.currentBrowser !== ""
                enabled: !root.offline
                text: I18n.format("Sign in with %1 instead", [Welcome.currentBrowser])
                onClicked: Welcome.signInAnyway = true
            }
            // One button per installed agent. The one in use when signed in
            // is not repeated; another signed-in agent can be chosen instead.
            Repeater {
                model: Assistant.connected ? root.installed : []
                delegate: KioskButton {
                    id: agentButton
                    small: true
                    required property string modelData
                    required property int index
                    readonly property bool ready: (Assistant.agents[modelData] || {}).auth === "ready"
                    readonly property string label: AssistantHelpers.AGENT_LABELS[modelData] || modelData
                    objectName: "connectAgent-" + modelData
                    visible: !(Assistant.agentReady && Assistant.agent === modelData) && (ready || !root.browserWaits)
                    // Choosing an agent already signed in needs no network.
                    enabled: !Assistant.authChecking && !root.signingIn && !Assistant.busy && (ready || !root.offline)
                    text: ready ? I18n.format("Use %1", [label]) : I18n.format("Sign in to %1", [label])
                    onClicked: {
                        if (agentButton.ready)
                            Settings.set("assistantAgent", agentButton.modelData);
                        else
                            Welcome.signIn(agentButton.modelData);
                    }
                }
            }
            // A sign-in waiting in the background is checked every few
            // seconds, so Check gives way to Cancel: a page closed in the
            // browser would otherwise hold the buttons for five minutes.
            KioskButton {
                small: true
                visible: Assistant.connected && root.authUnknown && !root.signingIn
                text: Assistant.authChecking ? I18n.tr("Checking sign-in…") : I18n.tr("Check sign-in")
                enabled: !Assistant.authChecking
                onClicked: Assistant.refreshAuth()
            }
            KioskButton {
                small: true
                objectName: "connectCancelSignIn"
                visible: Assistant.connected && root.signingIn
                text: I18n.tr("Cancel sign-in")
                onClicked: Assistant.cancelSignIn()
            }
        }
    }

    KioskFooter {
        onNext: Welcome.move(1)
        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            spacing: Kiosk.px(4)
            KioskText {
                width: parent.width
                text: Assistant.available ? I18n.format("Your sign-in stays with %1; Cybex OS never stores it. A check sends what it finds to your AI provider only when you ask.",
                        [root.agentPhrase])
                    : Welcome.passwordAvailable ? I18n.tr("Your passwords stay in your password manager.")
                    : I18n.tr("Your Google account stays with Chrome; Cybex OS never sees it.")
                size: 16
                tone: "fog"
                wrapMode: Text.WordWrap
            }
            KioskText {
                width: parent.width
                visible: text !== ""
                text: Welcome.error
                size: 16
                tone: "amber"
                elide: Text.ElideRight
            }
            KioskLink {
                visible: Welcome.appsPending && Welcome.error === "" && !root.browserWaits
                text: I18n.tr("Review installation in Software…")
                size: 16
                onClicked: Welcome.showSoftware()
            }
        }
    }
}
