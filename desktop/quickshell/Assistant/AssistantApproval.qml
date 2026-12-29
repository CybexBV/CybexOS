pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Common/SoftwareHelpers.js" as SoftwareHelpers
import "../Software" as SoftwareUi

// One thing the agent wants to do that the policy would not decide alone
// (desktop/assistant/cybexos_assistant/policy.py): a command, an edit outside
// the desktop's own preferences, or applying a staged system change. The
// agent waits until this card is answered. Applying a staged change shows
// the actual package changes; polkit then asks for the password.
//
// An app the assistant suggests ("install") is reviewed here by name, also
// under Always allow (desktop_tools.py): the person's question, the agent's
// reason, and Flathub's own facts about the app. Only "Install <name>"
// installs it; there is no "Always in this conversation" for an app.
Rectangle {
    id: root

    required property var approval
    readonly property string kind: approval.kind || "other"
    readonly property bool applying: kind === "apply"
    property bool flat: false
    readonly property bool installing: kind === "install"
    readonly property var app: installing && approval.app ? approval.app : ({})
    readonly property string appName: app.name || app.id || ""
    readonly property var closure: AssistantHelpers.closureChanges(approval.changes || "", 6)
    readonly property string body: kind === "command" ? (approval.command || "")
        : kind === "edit" ? (approval.diff || "")
        : applying || installing ? "" : (approval.command || approval.diff || "")
    // Sandbox holes worth seeing before Install, in Software's order and words.
    readonly property var permissions: installing ? SoftwareHelpers.permissions(app.permissions) : []
    readonly property var risky: permissions.filter(key => key === "files-all" || key === "host-commands")
    // An answer is sent once; the card leaves when the service has it.
    property bool answered: false
    property bool detailsOpen: false

    implicitHeight: (installing ? review.implicitHeight : column.implicitHeight) + Theme.scaled(20)

    function answer(decision) {
        if (answered)
            return;
        answered = true;
        Assistant.respond(approval.id, decision);
    }

    // Flathub's facts, as the app's line under its name: who makes it, its
    // licence and the download, only what Flathub said.
    function byline() {
        const parts = [];
        if (app.developer)
            parts.push(app.developer);
        if (app.free === true)
            parts.push(I18n.tr("Free"));
        else if (app.free === false)
            parts.push(I18n.tr("Proprietary"));
        const size = SoftwareHelpers.size(app.downloadBytes);
        if (size !== "")
            parts.push("≈ " + size);
        return parts.join(" · ");
    }

    // Software's own words for each sandbox hole (Software/FlathubPage.qml).
    function permissionText(key) {
        return key === "files-all" ? I18n.tr("Can read and change all your files")
            : key === "files-home" ? I18n.tr("Can read and change files in your home folder")
            : key === "files-some" ? I18n.tr("Can use some of your folders")
            : key === "devices" ? I18n.tr("Can use devices such as cameras and controllers")
            : key === "host-commands" ? I18n.tr("Can run commands outside its sandbox")
            : key === "x11" ? I18n.tr("Uses the older X11 display system, which isolates apps less")
            : key === "network" ? I18n.tr("Can use the network") : "";
    }

    // The service names its facts in English; these are the ones it sends.
    function factLabel(label) {
        switch (label) {
        case "App": return I18n.tr("App");
        case "From": return I18n.tr("From");
        case "For": return I18n.tr("For");
        case "Window": return I18n.tr("Window");
        default: return label;
        }
    }
    // AssistantWorking gives it the box's inner corner.
    radius: Theme.assistantBlockRadius
    color: flat ? "transparent" : Theme.cardFill
    border.width: flat ? 0 : 1
    border.color: applying || installing ? Theme.hairline : Theme.amberBorder

    Column {
        id: column
        visible: !root.installing
        x: Theme.scaled(10)
        y: Theme.scaled(10)
        width: parent.width - Theme.scaled(20)
        spacing: Theme.scaled(8)

        Row {
            width: parent.width
            spacing: Theme.scaled(8)

            Sym {
                id: kindGlyph
                anchors.verticalCenter: parent.verticalCenter
                name: root.approval.glyph || AssistantHelpers.APPROVAL_GLYPHS[root.kind] || "security"
                size: Theme.iconMedium
                color: root.applying ? Theme.accentText : Theme.amber
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - kindGlyph.width - parent.spacing
                text: root.approval.title || I18n.tr("Allow this?")
                elide: Text.ElideRight
                color: Theme.textHi
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightSemibold
            }
        }

        Text {
            width: parent.width
            visible: text !== ""
            text: root.kind === "edit" && root.approval.path
                ? AssistantHelpers.displayPath(root.approval.path, Assistant.home)
                : (root.approval.detail || "")
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            maximumLineCount: 4
            elide: Text.ElideRight
            color: Theme.textMid
            font.family: root.kind === "edit" ? Theme.fontMono : Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
        }

        // A desktop tool's facts: the app, where it comes from, who gets it.
        Grid {
            width: parent.width
            visible: (root.approval.facts || []).length > 0
            columns: 2
            columnSpacing: Theme.scaled(10)
            rowSpacing: Theme.scaled(3)

            Repeater {
                model: (root.approval.facts || []).length * 2

                delegate: Text {
                    required property int index
                    readonly property var fact: root.approval.facts[Math.floor(index / 2)]
                    readonly property bool isLabel: index % 2 === 0
                    width: isLabel ? Theme.scaled(64) : column.width - Theme.scaled(74)
                    text: isLabel ? root.factLabel(fact.label) : fact.value
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    color: isLabel ? Theme.textFaint : Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                }
            }
        }

        // The command or the change, as the agent wrote it.
        Rectangle {
            width: parent.width
            visible: root.body !== ""
            height: visible ? Math.min(bodyText.implicitHeight, Theme.scaled(150)) + Theme.scaled(14) : 0
            radius: Theme.assistantRowRadius
            color: Theme.well
            clip: true

            Flickable {
                anchors.fill: parent
                anchors.margins: Theme.scaled(7)
                contentWidth: width
                contentHeight: bodyText.implicitHeight
                boundsBehavior: Flickable.StopAtBounds

                Text {
                    id: bodyText
                    width: parent.width
                    text: root.body
                    textFormat: Text.PlainText
                    wrapMode: Text.WrapAnywhere
                    color: Theme.textHi
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.typography.metadata
                }
            }
        }

        // A staged change: what the reviewed build adds, removes and updates.
        Column {
            width: parent.width
            visible: root.applying
            spacing: Theme.scaled(3)

            Repeater {
                model: root.closure.rows

                delegate: Row {
                    id: changeRow
                    required property var modelData
                    width: column.width
                    spacing: Theme.scaled(6)

                    Text {
                        text: changeRow.modelData.kind === "added" ? "+"
                            : changeRow.modelData.kind === "removed" ? "−" : "~"
                        color: changeRow.modelData.kind === "added" ? Theme.ok
                            : changeRow.modelData.kind === "removed" ? Theme.redText : Theme.textLow
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.typography.metadata
                    }

                    Text {
                        width: changeRow.width - Theme.scaled(14)
                        text: changeRow.modelData.name + "  " + changeRow.modelData.change
                        elide: Text.ElideRight
                        color: Theme.textMid
                        font.family: Theme.fontMono
                        font.pixelSize: Theme.typography.metadata
                    }
                }
            }

            Text {
                visible: root.closure.more > 0 || root.closure.rows.length === 0
                text: root.closure.rows.length === 0 ? I18n.tr("No package changes; configuration only.")
                    : I18n.format("and %1 more", [root.closure.more])
                color: Theme.textLow
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
            }

            Text {
                width: parent.width
                text: root.approval.ready === false
                    ? I18n.tr("The updater does not hold this change as built and checked, so it cannot be applied. Deny it and ask again.")
                    : I18n.tr("Applying asks for the administrator password. A reboot may be needed afterwards; it never happens on its own.")
                wrapMode: Text.WordWrap
                color: Theme.textLow
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
            }
        }

        Flow {
            width: parent.width
            spacing: Theme.scaled(6)
            layoutDirection: Qt.RightToLeft

            AssistantButton {
                label: root.applying ? I18n.tr("Apply…") : I18n.tr("Allow")
                primary: true
                enabled: !root.answered && (!root.applying || root.approval.ready !== false)
                onTriggered: root.answer("allow")
            }

            AssistantButton {
                visible: !root.applying && root.approval.remember !== false
                enabled: !root.answered
                label: I18n.tr("Always in this conversation")
                onTriggered: root.answer("always")
            }

            AssistantButton {
                enabled: !root.answered
                label: root.applying ? I18n.tr("Not now") : I18n.tr("Deny")
                onTriggered: root.answer("deny")
            }
        }
    }

    // ---- an app the assistant suggests: Review ---------------------------------
    Column {
        id: review
        objectName: "assistantInstallReview"
        visible: root.installing
        x: Theme.scaled(12)
        y: Theme.scaled(10)
        width: parent.width - Theme.scaled(24)
        spacing: Theme.scaled(10)

        AssistantButton {
            id: parkReview
            parent: root
            objectName: "assistantReviewMinimise"
            visible: root.flat
            anchors.right: parent.right
            y: Theme.scaled(5)
            glyph: "minus"
            accessibleName: I18n.tr("Move to menu bar")
            color: "transparent"
            onTriggered: Assistant.hide()
        }

        // What the person asked, in their own words.
        Row {
            width: parent.width - (root.flat ? parkReview.width : 0)
            visible: (root.approval.question || "") !== ""
            spacing: Theme.scaled(7)

            Sym {
                id: askedGlyph
                y: Theme.scaled(1)
                name: "message-circle"
                size: Theme.iconSmall
                color: Theme.textFaint
            }

            Text {
                objectName: "assistantInstallQuestion"
                width: parent.width - askedGlyph.width - parent.spacing
                text: root.approval.question || ""
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: Theme.textMid
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
            }
        }

        // The app, as Flathub names and describes it.
        Item {
            width: parent.width
            implicitHeight: Math.max(appIcon.height, appLines.implicitHeight)

            SoftwareUi.AppIcon {
                id: appIcon
                anchors.verticalCenter: parent.verticalCenter
                url: root.app.icon || ""
                name: root.appName
                size: Theme.scaled(44)
            }

            Column {
                id: appLines
                anchors.left: appIcon.right
                anchors.leftMargin: Theme.scaled(12)
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.scaled(2)

                Text {
                    objectName: "assistantInstallName"
                    width: parent.width
                    text: root.appName
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.heading
                    font.weight: Theme.weightSemibold
                }

                Text {
                    objectName: "assistantInstallByline"
                    width: parent.width
                    visible: text !== ""
                    text: root.byline()
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.textLow
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                }
            }
        }

        // Why the assistant suggests it for this question.
        Text {
            objectName: "assistantInstallReason"
            width: parent.width
            visible: text !== ""
            text: root.approval.reason || root.app.summary || ""
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: Theme.textHi
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
        }

        // What it may reach outside its sandbox that matters most: in view
        // before Install, not folded away.
        Repeater {
            model: root.risky

            delegate: Row {
                id: riskRow
                required property string modelData
                width: review.width
                spacing: Theme.scaled(7)

                Sym {
                    id: riskGlyph
                    name: "alert-triangle"
                    size: Theme.iconSmall
                    color: Theme.amber
                }
                Text {
                    width: riskRow.width - riskGlyph.width - riskRow.spacing
                    text: root.permissionText(riskRow.modelData)
                    wrapMode: Text.WordWrap
                    color: Theme.amber
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                }
            }
        }

        Text {
            width: parent.width
            visible: root.app.eol === true
            text: I18n.tr("Flathub marks this app as no longer maintained. It may stop receiving fixes.")
            wrapMode: Text.WordWrap
            color: Theme.amber
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
        }

        // Where it comes from and who gets it; the rest of Flathub's facts
        // on request.
        Column {
            width: parent.width
            spacing: Theme.scaled(4)

            Rectangle {
                id: disclosure
                objectName: "assistantInstallSource"
                width: Math.min(parent.width, sourceRow.implicitWidth + Theme.scaled(12))
                height: Theme.scaled(26)
                x: -Theme.scaled(6)
                radius: Theme.assistantRowRadius
                color: disclosureArea.containsMouse ? Theme.chip : "transparent"
                activeFocusOnTab: true
                border.width: Theme.focusWidth(activeFocus)
                border.color: Theme.focusRing
                Accessible.role: Accessible.Button
                Accessible.name: sourceText.text + ", " + (root.detailsOpen ? I18n.tr("Hide details")
                    : I18n.tr("Show details"))
                Accessible.onPressAction: root.detailsOpen = !root.detailsOpen
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                        root.detailsOpen = !root.detailsOpen;
                        event.accepted = true;
                    }
                }

                Row {
                    id: sourceRow
                    x: Theme.scaled(6)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.scaled(5)

                    Text {
                        id: sourceText
                        anchors.verticalCenter: parent.verticalCenter
                        // The source and account the service names (desktop_tools.py).
                        text: [root.approval.source === "flathub" ? "Flathub" : (root.approval.source || ""),
                            root.approval.account === "user" ? I18n.tr("Your account only") : ""]
                            .filter(part => part !== "").join(" · ")
                        color: Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                    }
                    Sym {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "chevron-down"
                        size: Theme.iconSmall
                        color: Theme.textFaint
                        rotation: root.detailsOpen ? 180 : 0
                    }
                }

                MouseArea {
                    id: disclosureArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.detailsOpen = !root.detailsOpen
                }
            }

            Column {
                objectName: "assistantInstallDetails"
                width: parent.width
                visible: root.detailsOpen
                spacing: Theme.scaled(3)

                Text {
                    width: parent.width
                    text: [root.app.id || "", root.app.license || ""].filter(part => part !== "").join("  ·  ")
                    textFormat: Text.PlainText
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    color: Theme.textMid
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.typography.metadata
                }

                Row {
                    visible: root.app.verified === true
                    spacing: Theme.scaled(5)

                    Sym {
                        name: "rosette-discount-check"
                        size: Theme.iconSmall
                        color: Theme.accentText
                    }
                    Text {
                        text: I18n.tr("Verified developer")
                        color: Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                    }
                }

                Repeater {
                    model: root.permissions.filter(key => root.risky.indexOf(key) < 0)

                    delegate: Text {
                        required property string modelData
                        width: review.width
                        text: root.permissionText(modelData)
                        wrapMode: Text.WordWrap
                        color: Theme.textLow
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                    }
                }

                Text {
                    width: parent.width
                    text: I18n.tr("The download may include additional runtimes.")
                    wrapMode: Text.WordWrap
                    color: Theme.textLow
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                }
            }
        }

        // Not now, or Install by name. Nothing takes the focus first, so a
        // stray Enter never installs.
        Flow {
            width: parent.width
            spacing: Theme.scaled(6)
            layoutDirection: Qt.RightToLeft

            AssistantButton {
                objectName: "assistantInstallApprove"
                label: I18n.format("Install %1", [root.appName])
                primary: true
                enabled: !root.answered
                onTriggered: root.answer("allow")
            }

            AssistantButton {
                objectName: "assistantInstallDecline"
                label: I18n.tr("Not now")
                color: "transparent"
                enabled: !root.answered
                onTriggered: root.answer("deny")
            }
        }
    }
}
