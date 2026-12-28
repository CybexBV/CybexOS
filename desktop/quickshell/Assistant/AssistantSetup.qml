pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Popovers"

// Before the first question: which account answers. Two large choices, each
// signing in once in the browser; the panel follows by itself. The question
// that brought the person here waits in its draft.
Column {
    id: root

    property real viewport: implicitHeight

    objectName: "assistantSetup"
    spacing: Theme.scaled(9)

    component Say: Text {
        x: Theme.scaled(5)
        width: root.width - Theme.scaled(10)
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Theme.textMid
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.control
    }

    Say {
        text: Assistant.signingIn !== ""
            ? I18n.tr("Finish signing in in your browser. This box will update when you’re connected.")
            : Assistant.draft.trim() !== ""
                ? I18n.tr("Choose Claude Code or Codex and sign in once, in your browser. Your question waits here.")
                : I18n.tr("Choose Claude Code or Codex and sign in once, in your browser.")
    }

    Row {
        width: root.width
        spacing: Theme.controlGap

        Repeater {
            model: AssistantHelpers.AGENT_IDS

            delegate: Rectangle {
                id: account
                required property string modelData
                readonly property var agent: Assistant.agents[modelData] || ({})
                readonly property string name: AssistantHelpers.AGENT_LABELS[modelData]
                readonly property bool usable: agent.available === true && !Assistant.authChecking
                    && Assistant.signingIn === ""
                objectName: "assistantSignIn_" + modelData
                width: (root.width - Theme.controlGap) / 2
                height: Math.max(words.implicitHeight, Theme.scaled(80)) + Theme.scaled(27)
                radius: Theme.controlTileRadius
                color: mouse.containsMouse && usable ? Theme.controlTileHover : Theme.controlTile
                border.width: activeFocus ? Theme.focusWidth(activeFocus) : Theme.cardEdgeWidth
                border.color: activeFocus ? Theme.focusRing : Theme.cardEdge
                opacity: usable || Assistant.signingIn === modelData ? 1 : 0.6
                activeFocusOnTab: usable
                Accessible.role: Accessible.Button
                Accessible.name: title.text
                Accessible.description: note.text
                Accessible.onPressAction: if (account.usable) account.choose()

                function choose() {
                    if (account.agent.auth === "ready")
                        Settings.set("assistantAgent", account.modelData);
                    else
                        Assistant.signIn(account.modelData);
                }

                Keys.onPressed: event => {
                    if (account.usable && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                            || event.key === Qt.Key_Space)) {
                        account.choose();
                        event.accepted = true;
                    }
                }

                Column {
                    id: words
                    x: Theme.scaled(13)
                    y: Theme.scaled(13)
                    width: parent.width - Theme.scaled(26)
                    spacing: Theme.scaled(3)

                    BrandIcon {
                        width: Theme.scaled(27)
                        height: width
                        name: AssistantHelpers.AGENT_ICONS[account.modelData] || ""
                    }

                    Item {
                        width: 1
                        height: Theme.scaled(3)
                    }

                    Text {
                        id: title
                        width: parent.width
                        text: account.agent.auth === "ready" ? I18n.format("Use %1", [account.name])
                            : I18n.format("Sign in to %1", [account.name])
                        wrapMode: Text.Wrap
                        color: Theme.textHi
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.subtitle
                        font.weight: Theme.weightSemibold
                    }

                    Text {
                        id: note
                        width: parent.width
                        text: account.agent.available !== true ? I18n.tr("Not installed. Add it in Software.")
                            : Assistant.signingIn === account.modelData ? I18n.tr("Waiting for your browser…")
                            : account.agent.auth === "unknown" ? I18n.tr("Sign-in status could not be checked. Try again.")
                            : account.modelData === "codex" ? I18n.tr("With a ChatGPT account") : I18n.tr("With a Claude account")
                        wrapMode: Text.Wrap
                        color: Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                    }
                }

                MouseArea {
                    id: mouse
                    anchors.fill: parent
                    enabled: account.usable
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: account.choose()
                }
            }
        }
    }

    AssistantChoices {
        note: Assistant.notice

        PanelButton {
            visible: Assistant.signingIn !== ""
            label: I18n.tr("Cancel sign-in")
            onTriggered: Assistant.cancelSignIn()
        }
        PanelButton {
            visible: !AssistantHelpers.anyAgent(Assistant.agents)
            primary: true
            label: I18n.tr("Open Software")
            onTriggered: Software.show()
        }
        PanelButton {
            objectName: "assistantCheckSignIn"
            quiet: true
            label: Assistant.authChecking ? I18n.tr("Checking sign-in…") : I18n.tr("Check sign-in")
            enabled: !Assistant.authChecking
            onTriggered: Assistant.refreshAuth()
        }
    }
}
