pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Popovers"
import "../Popovers/Drawer"

// A new question: a few things to ask as tiles, and the newest conversations
// to go on with. The one that fits the moment goes first, across both
// columns: an update that failed, a kept release, a warning that keeps coming
// back, or the newest notification. None of them changes anything until the
// person says so.
AssistantScroller {
    id: root

    objectName: "assistantStart"

    // The one suggestion that fits the moment, with why it is there.
    readonly property var situational: {
        const moment = Assistant.situation;
        if (!moment)
            return null;
        switch (moment.kind) {
        case "update-failed":
            return { text: I18n.tr("Why did the update fail?"), update: true, glyph: "alert-triangle", tint: "#e5484d",
                detail: I18n.format("Software Update failed %1", [root.ago(moment.at)]) };
        case "kept":
            return { text: I18n.format("What's new in %1?", [moment.version]), glyph: "auto_awesome", tint: "#3b82f6",
                detail: I18n.format("Cybex OS %1 was kept %2", [moment.version, root.ago(moment.at)]) };
        case "repeated":
            return { text: I18n.format("Why does “%1” keep happening?", [moment.summary]), glyph: "notifications",
                tint: "#e5484d", detail: I18n.format("%1 times in the last hour", [moment.count]) };
        }
        return null;
    }

    function ago(at) {
        const minutes = Math.max(0, Math.floor((Assistant.now - at) / 60000));
        return minutes < 1 ? I18n.tr("just now") : minutes === 1 ? I18n.tr("a minute ago")
            : I18n.format("%1 minutes ago", [minutes]);
    }

    // The newest notification of the last hour that is not the assistant's
    // own, for "Explain the latest notification".
    readonly property var lastNotification: {
        const latest = (Notifs.entries || []).find(entry => !AssistantHelpers.ownNotification(entry.appName)
            && (entry.displaySummary || entry.summary || "") !== "");
        if (!latest)
            return null;
        return Assistant.now - (latest.lastArrived || latest.arrived || 0) < AssistantHelpers.SITUATION_MS
            ? latest : null;
    }

    readonly property var window: Assistant.attachments.find(item => item.kind === "window") ?? null

    readonly property var suggestions: {
        const list = [];
        if (root.situational)
            list.push(Object.assign({ wide: true, moment: true }, root.situational));
        else if (root.lastNotification)
            list.push({ wide: true, notification: true, glyph: "notifications", tint: "#d33953",
                text: I18n.tr("Explain the latest notification"),
                detail: [root.lastNotification.displayAppName || root.lastNotification.appName || "",
                    root.lastNotification.displaySummary || root.lastNotification.summary || ""]
                    .filter(part => part !== "").join(" · ") });
        list.push({ check: true, glyph: "activity", tint: "#30a46c", text: I18n.tr("Check this computer"),
                detail: I18n.tr("Drivers, updates, health") },
            { glyph: "apps", tint: "#8b5cf6", text: I18n.tr("Find an app"), detail: I18n.tr("For editing photos"),
                question: I18n.tr("Find an app for editing photos") },
            { glyph: "moon", tint: "#d98a1f", text: I18n.tr("Change a setting"),
                detail: I18n.tr("A warmer screen in the evening"),
                question: I18n.tr("Make my screen warmer in the evening") });
        // What is on the screen goes only when it may.
        if (Settings.assistantScreenContext)
            list.push({ screen: true, glyph: root.window && root.window.web ? "world" : "monitor", tint: "#3b82f6",
                text: root.window && root.window.web ? I18n.tr("Ask about this page") : I18n.tr("Ask about my screen"),
                detail: root.window && root.window.app ? I18n.format("%1, in %2", [root.window.title, root.window.app])
                    : I18n.tr("What you are looking at"),
                question: I18n.tr("Explain what is on my screen") });
        else
            list.push({ glyph: "photo", tint: "#3b82f6", text: I18n.tr("Show me where"),
                detail: I18n.tr("To change the wallpaper"),
                question: I18n.tr("Show me where to change the wallpaper") });
        return list;
    }

    // The latest notification goes with the question, as its own Ask Cybex
    // button sends it (Notifs.qml).
    function explainNotification() {
        const entry = root.lastNotification;
        if (!entry)
            return;
        const app = entry.displayAppName || entry.appName || "";
        const attached = Assistant.attach({ kind: "text", label: I18n.format("Notification · %1", [app]),
            text: [app, entry.displaySummary || entry.summary || "", entry.displayBody || entry.body || ""]
                .filter(line => line !== "").join("\n") });
        if (attached === "")
            return;
        Assistant.send(I18n.tr("Explain this notification: what happened, and do I need to do anything?"));
    }

    function choose(idea) {
        if (idea.moment)
            Assistant.useSituation();
        if (idea.check)
            Assistant.checkSystem();
        else if (idea.notification)
            root.explainNotification();
        else if (idea.update)
            Assistant.askAboutUpdate();
        else if (idea.screen)
            Assistant.askAboutScreen(idea.question);
        else
            Assistant.send(idea.question || idea.text);
    }

    // ---- the service has stopped --------------------------------------------------
    AssistantTile {
        visible: !Assistant.connected
        height: visible ? implicitHeight : 0
        spacing: Theme.scaled(9)

        Text {
            width: parent.width
            text: I18n.tr("Nothing can be asked until it runs again. Your conversations are safe.")
            wrapMode: Text.Wrap
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.control
        }

        AssistantChoices {
            PanelButton {
                objectName: "assistantStartService"
                height: Theme.scaled(31)
                primary: true
                label: I18n.tr("Start the assistant")
                onTriggered: Assistant.fix("service")
            }
        }
    }

    // ---- what to ask -----------------------------------------------------------------
    Flow {
        id: ideas
        readonly property real half: (width - spacing) / 2
        readonly property bool narrow: width < Theme.scaled(330)
        width: parent.width
        spacing: Theme.controlGap
        visible: Assistant.connected

        Repeater {
            model: root.visible ? root.suggestions : []

            delegate: Rectangle {
                id: idea
                required property var modelData
                required property int index
                objectName: "assistantIdea_" + index
                width: modelData.wide || ideas.narrow ? ideas.width : ideas.half
                height: Math.max(Theme.scaled(51), words.implicitHeight + Theme.scaled(18))
                radius: Theme.controlTileRadius
                color: mouse.containsMouse ? Theme.controlTileHover : Theme.controlTile
                border.width: activeFocus ? Theme.focusWidth(activeFocus) : Theme.cardEdgeWidth
                border.color: activeFocus ? Theme.focusRing : Theme.cardEdge
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: modelData.text
                Accessible.description: modelData.detail || ""
                Accessible.onPressAction: root.choose(modelData)

                Behavior on color {
                    ColorAnimation { duration: Theme.chipFadeDuration }
                }

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                        root.choose(idea.modelData);
                        event.accepted = true;
                    }
                }

                ControlMark {
                    id: mark
                    x: Theme.scaled(11)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.scaled(31)
                    glyph: idea.modelData.glyph
                    glyphSize: Theme.scaled(17, Theme.typeScale)
                    tint: idea.modelData.tint
                    on: true
                }

                Column {
                    id: words
                    anchors.left: mark.right
                    anchors.leftMargin: Theme.scaled(10)
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(10)
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                        width: parent.width
                        text: idea.modelData.text
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: Theme.textHi
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.control
                        font.weight: Theme.weightSemibold
                    }

                    Text {
                        width: parent.width
                        visible: text !== ""
                        text: idea.modelData.detail || ""
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                    }
                }

                MouseArea {
                    id: mouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.choose(idea.modelData)
                }
            }
        }
    }

    // ---- the newest conversations ----------------------------------------------------------
    Text {
        visible: recent.visible
        leftPadding: Theme.scaled(6)
        topPadding: Theme.scaled(11)
        bottomPadding: Theme.scaled(5)
        text: I18n.tr("Go on with")
        color: Theme.textDim
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.weight: Theme.weightSemibold
    }

    AssistantTile {
        id: recent
        visible: Assistant.connected && Assistant.conversations.length > 0
        height: visible ? implicitHeight : 0
        inset: Theme.scaled(4)

        Repeater {
            model: root.visible ? Assistant.conversations.slice(0, AssistantHelpers.RECENT_LIMIT) : []

            delegate: AssistantConversationRow {
                required property var modelData
                width: recent.width - recent.inset * 2
                row: modelData
                showPreview: false
                onOpened: Assistant.openConversation(modelData.id)
            }
        }
    }
}
