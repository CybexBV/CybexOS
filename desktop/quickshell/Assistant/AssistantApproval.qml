pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Common/SoftwareHelpers.js" as SoftwareHelpers
import "../Popovers"
import "../Software" as SoftwareUi

// One thing the agent wants to do that the policy would not decide alone
// (desktop/assistant/cybexos_assistant/policy.py): a command, an edit outside
// the desktop's own preferences, or applying a staged system change. The
// agent waits until this card is answered. Applying a staged change shows
// the actual package changes; polkit then asks for the password.
//
// An app the assistant suggests ("install") is reviewed on the same card by
// name, also under Always allow (desktop_tools.py): the agent's reason and
// Flathub's own facts about the app, with everything it may reach in view.
// Only Install installs it; there is no "Always here" for an app. Nothing
// takes the focus first, so a stray Enter never answers.
AssistantTile {
    id: root

    required property var approval
    readonly property string kind: approval.kind || "other"
    readonly property bool applying: kind === "apply"
    readonly property bool installing: kind === "install"
    readonly property var app: installing && approval.app ? approval.app : ({})
    readonly property string appName: app.name || app.id || ""
    readonly property var closure: AssistantHelpers.closureChanges(approval.changes || "", 6)
    readonly property string body: kind === "command" ? (approval.command || "")
        : kind === "edit" ? (approval.diff || "")
        : applying || installing ? "" : (approval.command || approval.diff || "")
    // What it may reach outside its sandbox, in Software's order and words.
    readonly property var permissions: installing ? SoftwareHelpers.permissions(app.permissions) : []
    readonly property var reach: {
        const list = permissions.map(key => ({ glyph: permissionGlyphs[key] || "lock", text: permissionText(key),
            risky: key === "files-all" || key === "host-commands" }));
        if (approval.account === "user")
            list.push({ glyph: "lock", text: I18n.tr("For your account only"), risky: false });
        if (installing && app.permissions && permissions.indexOf("network") === -1)
            list.push({ glyph: "wifi-off", text: I18n.tr("Doesn't use the network"), risky: false });
        return list;
    }
    // An answer is sent once; the card leaves when the service has it.
    property bool answered: false

    inset: Theme.scaled(13)

    function answer(decision) {
        if (answered)
            return;
        answered = true;
        Assistant.respond(approval.id, decision);
    }

    // Flathub's facts under the app's name, only what Flathub said: whether
    // its maker is known, its licence and the download.
    readonly property var facts: {
        const parts = [];
        if (app.free === true)
            parts.push(I18n.tr("Free"));
        else if (app.free === false)
            parts.push(I18n.tr("Proprietary"));
        const size = SoftwareHelpers.size(app.downloadBytes);
        const from = approval.source === "flathub" ? "Flathub" : approval.source || "";
        if (size !== "" && from !== "")
            parts.push(I18n.format("%1 from %2", ["≈ " + size, from]));
        else if (size !== "" || from !== "")
            parts.push(size !== "" ? "≈ " + size : from);
        return parts;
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

    readonly property var permissionGlyphs: ({ "files-all": "folder", "files-home": "folder", "files-some": "folder",
        devices: "photo_camera", "host-commands": "terminal", x11: "monitor", network: "world" })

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

    component Quiet: Text {
        width: parent ? parent.width : 0
        visible: text !== ""
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        color: Theme.textMid
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
    }

    component Gap: Item {
        width: 1
        height: Theme.scaled(9)
    }

    // ---- an app -----------------------------------------------------------------
    Item {
        objectName: "assistantInstallReview"
        width: parent.width
        visible: root.installing
        height: visible ? Math.max(appIcon.height, appLines.implicitHeight) : 0

        SoftwareUi.AppIcon {
            id: appIcon
            anchors.verticalCenter: parent.verticalCenter
            url: root.app.icon || ""
            name: root.appName
            size: Theme.scaled(47)
        }

        Column {
            id: appLines
            anchors.left: appIcon.right
            anchors.leftMargin: Theme.scaled(12)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(1)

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

            // Why the assistant suggests it for this question.
            Quiet {
                objectName: "assistantInstallReason"
                text: root.approval.reason || root.app.summary || ""
            }

            Row {
                objectName: "assistantInstallSource"
                width: parent.width
                spacing: Theme.scaled(5)

                Text {
                    id: maker
                    width: Math.min(implicitWidth, parent.width * 0.6)
                    visible: text !== ""
                    text: root.app.verified === true ? I18n.tr("Verified developer") : root.app.developer || ""
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: root.app.verified === true ? Theme.ok : Theme.textMid
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    font.weight: root.app.verified === true ? Theme.weightSemibold : Theme.weightMedium
                }

                Text {
                    width: Math.min(implicitWidth, parent.width - (maker.visible ? maker.width + parent.spacing : 0))
                    text: (maker.visible && root.facts.length > 0 ? "· " : "") + root.facts.join(" · ")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.textMid
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                }
            }
        }
    }

    Gap { visible: reachGrid.visible }

    // What it may reach, all of it, before Install.
    Grid {
        id: reachGrid
        width: parent.width
        visible: root.installing && root.reach.length > 0
        columns: width > Theme.scaled(360) ? 2 : 1
        columnSpacing: Theme.scaled(11)
        rowSpacing: Theme.scaled(4)

        Repeater {
            model: root.installing ? root.reach : []

            delegate: Row {
                id: reachRow
                required property var modelData
                width: (reachGrid.width - reachGrid.columnSpacing * (reachGrid.columns - 1)) / reachGrid.columns
                spacing: Theme.scaled(7)

                Sym {
                    id: reachGlyph
                    y: Theme.scaled(1)
                    name: reachRow.modelData.glyph
                    size: Theme.iconMedium
                    color: reachRow.modelData.risky ? Theme.amber : Theme.textMid
                }

                Quiet {
                    width: reachRow.width - reachGlyph.width - reachRow.spacing
                    text: reachRow.modelData.text
                    color: reachRow.modelData.risky ? Theme.amber : Theme.textMid
                }
            }
        }
    }

    Quiet {
        visible: root.installing && root.app.eol === true
        topPadding: Theme.scaled(7)
        text: I18n.tr("Flathub marks this app as no longer maintained. It may stop receiving fixes.")
        color: Theme.amber
    }

    // Its exact name, for who wants to look it up.
    Quiet {
        objectName: "assistantInstallDetails"
        visible: root.installing && text !== ""
        topPadding: Theme.scaled(7)
        text: [root.app.id || "", root.app.license || ""].filter(part => part !== "").join(" · ")
        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        color: Theme.textDim
        font.pixelSize: Theme.typography.metadata
    }

    // ---- anything else ------------------------------------------------------------
    Text {
        width: parent.width
        visible: !root.installing
        text: root.approval.title || I18n.tr("Allow this?")
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        maximumLineCount: 3
        elide: Text.ElideRight
        color: Theme.textHi
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.title
        font.weight: Theme.weightSemibold
    }

    Quiet {
        visible: !root.installing && text !== ""
        topPadding: Theme.scaled(2)
        text: root.kind === "edit" && root.approval.path
            ? AssistantHelpers.displayPath(root.approval.path, Assistant.home)
            : (root.approval.detail || "")
        wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        maximumLineCount: 4
        elide: Text.ElideRight
        font.family: root.kind === "edit" ? Theme.fontMono : Theme.fontMenu
    }

    // A desktop tool's facts: the app, where it comes from, who gets it.
    Grid {
        width: parent.width
        visible: !root.installing && (root.approval.facts || []).length > 0
        topPadding: Theme.scaled(7)
        columns: 2
        columnSpacing: Theme.scaled(10)
        rowSpacing: Theme.scaled(3)

        Repeater {
            model: root.installing ? 0 : (root.approval.facts || []).length * 2

            delegate: Quiet {
                required property int index
                readonly property var fact: root.approval.facts[Math.floor(index / 2)]
                readonly property bool isLabel: index % 2 === 0
                width: isLabel ? Theme.scaled(70) : root.width - root.inset * 2 - Theme.scaled(80)
                wrapMode: Text.NoWrap
                elide: Text.ElideRight
                text: isLabel ? root.factLabel(fact.label) : fact.value
                color: isLabel ? Theme.textDim : Theme.textHi
            }
        }
    }

    Gap { visible: codeWell.visible }

    // The command or the change, as the agent wrote it.
    Rectangle {
        id: codeWell
        width: parent.width
        visible: root.body !== ""
        height: visible ? Math.min(code.implicitHeight, Theme.scaled(150)) + Theme.scaled(17) : 0
        radius: Theme.controlRowRadius
        color: Theme.controlWell
        clip: true

        Flickable {
            anchors.fill: parent
            anchors.margins: Theme.scaled(8)
            contentWidth: width
            contentHeight: code.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height

            Text {
                id: code
                width: parent.width
                text: root.body
                textFormat: Text.PlainText
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                color: Theme.textHi
                font.family: Theme.fontMono
                font.pixelSize: Theme.typography.secondary
            }
        }
    }

    // A staged change: what the reviewed build adds, removes and updates.
    Column {
        width: parent.width
        visible: root.applying
        topPadding: Theme.scaled(7)
        spacing: Theme.scaled(3)

        AssistantClosure {
            closure: root.closure
        }

        Quiet {
            text: root.approval.ready === false
                ? I18n.tr("The updater does not hold this change as built and checked, so it cannot be applied. Deny it and ask again.")
                : I18n.tr("Applying asks for the administrator password. A reboot may be needed afterwards; it never happens on its own.")
        }
    }

    Gap {}

    // ---- the answer ------------------------------------------------------------------
    AssistantChoices {
        note: root.installing ? I18n.tr("Undo takes it off again.") : ""

        PanelButton {
            objectName: root.installing ? "assistantInstallApprove" : "assistantAllow"
            height: Theme.scaled(31)
            label: root.installing ? I18n.tr("Install") : root.applying ? I18n.tr("Apply…") : I18n.tr("Allow")
            accessibleName: root.installing ? I18n.format("Install %1", [root.appName]) : label
            primary: true
            enabled: !root.answered && (!root.applying || root.approval.ready !== false)
            onTriggered: root.answer("allow")
        }

        PanelButton {
            objectName: "assistantAllowAlways"
            visible: !root.applying && !root.installing && root.approval.remember !== false
            height: Theme.scaled(31)
            enabled: !root.answered
            label: I18n.tr("Always here")
            accessibleName: I18n.tr("Always in this conversation")
            onTriggered: root.answer("always")
        }

        PanelButton {
            objectName: root.installing ? "assistantInstallDecline" : "assistantDeny"
            height: Theme.scaled(31)
            enabled: !root.answered
            label: root.installing || root.applying ? I18n.tr("Not now") : I18n.tr("No")
            onTriggered: root.answer("deny")
        }
    }
}
