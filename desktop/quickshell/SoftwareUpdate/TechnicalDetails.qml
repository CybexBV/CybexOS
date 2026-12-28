pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers
import "../Popovers"

// What folds open under "213 parts in the background", for people who want
// it: programs without a window, the size change, where it comes from, the
// exact change list, logs and what comes along.
Column {
    id: root

    property var service: Updates
    // The review above already lists the programs.
    property bool listed: false
    property bool fullList: false
    readonly property var review: service.review
    readonly property string size: Helpers.sizeChange(review.sizeChange)
    readonly property bool bothSources: service.separateSources && service.sourcesLoaded
        && service.sources.upstream.state === "available" && service.sources.cybexos.state === "available"
    readonly property bool sourcesChanged: service.selectedScope !== ""
        && service.selectedScope !== (service.deployment.scope || "")
    readonly property real wide: width - leftPadding - rightPadding

    function scopeName(scope) {
        // Arch Linux updates its packages and Cybex OS as one.
        if (!service.separateSources && ["both", "upstream", "cybexos"].includes(scope))
            return I18n.tr("Arch Linux and Cybex OS");
        return scope === "both" ? I18n.tr("NixOS packages and Cybex OS")
            : scope === "upstream" ? I18n.tr("NixOS packages")
            : scope === "cybexos" ? I18n.tr("Cybex OS")
            : scope === "apps" ? I18n.tr("App updates")
            : scope === "firmware" ? I18n.tr("Device firmware") : I18n.tr("Your system configuration");
    }

    // "systemd 258.3, curl 8.17, and 208 more".
    function programs(): string {
        const shown = review.tools.slice(0, 12).map(tool => tool.kind === "removed" || !tool.after
            ? I18n.format("%1 (removed)", [tool.name]) : tool.name + " " + tool.after);
        const more = review.tools.length - shown.length + review.background;
        return more > 0 ? I18n.format("%1, and %2 more", [shown.join(", "), more]) : shown.join(", ");
    }

    width: parent ? parent.width : implicitWidth
    leftPadding: Theme.scaled(45)
    rightPadding: Theme.scaled(10)
    bottomPadding: Theme.scaled(10)
    spacing: Theme.scaled(7)

    component Line: Text {
        width: root.wide
        color: Theme.textMid
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        lineHeight: 1.1
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
    }

    Line {
        visible: !root.listed && root.review.tools.length > 0
        text: root.programs()
    }
    Line {
        visible: text !== ""
        readonly property var row: root.review.components.find(item => item.id === "cybexos") || null
        text: row && row.before && row.after ? I18n.format("Cybex OS goes from %1 to %2.", [row.before, row.after]) : ""
    }
    Line {
        objectName: "updateSourcesLabel"
        text: I18n.format("Comes from: %1", [root.scopeName(root.service.deployment.scope || "")])
    }
    Line {
        visible: root.size !== ""
        text: I18n.format("On your disk: %1", [root.size])
    }

    Repeater {
        model: root.bothSources ? ["upstream", "cybexos"] : []
        delegate: Item {
            id: source
            required property string modelData
            readonly property string name: root.scopeName(modelData)
            width: root.wide
            height: Math.max(choice.height, label.implicitHeight)
            Line {
                id: label
                objectName: source.modelData === "upstream" ? "updateUpstreamLabel" : "updateCybexOSLabel"
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - choice.width - Theme.controlSpacing
                text: I18n.format("Include %1", [source.name])
                color: Theme.textHi
            }
            Toggle {
                id: choice
                objectName: source.modelData === "upstream" ? "updateSelectUpstream" : "updateSelectCybexOS"
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                checked: root.service.selectedSources.includes(source.modelData)
                enabled: !root.service.runActive
                accessibleName: label.text
                onToggled: value => root.service.selectSource(source.modelData, value)
            }
        }
    }

    Flow {
        width: root.wide
        spacing: Theme.scaled(5)
        PanelButton {
            objectName: "updatePrepareSources"
            visible: root.sourcesChanged
            primary: true
            label: I18n.tr("Get ready with this choice")
            enabled: !root.service.runActive
            onTriggered: root.service.restage()
        }
        PanelButton {
            objectName: "updateFullList"
            label: root.fullList ? I18n.tr("Hide the full list") : I18n.tr("Full list")
            onTriggered: root.fullList = !root.fullList
        }
        PanelButton {
            visible: !!root.service.deployment.transaction
            label: I18n.tr("Build log")
            onTriggered: root.service.openLog()
        }
        PanelButton {
            label: I18n.tr("Update history")
            onTriggered: root.service.openRecoveryPoints()
        }
        PanelButton {
            objectName: "updateDiscard"
            visible: root.service.actions.discard
            danger: true
            label: I18n.tr("Discard this update")
            onTriggered: root.service.discard()
        }
    }

    Text {
        objectName: "updateChanges"
        width: root.wide
        visible: root.fullList
        text: root.service.deployment.changes || I18n.tr("No package changes")
        color: Theme.textMid
        font.family: Theme.fontMono
        font.pixelSize: Theme.typography.metadata
        wrapMode: Text.WrapAnywhere
        textFormat: Text.PlainText
    }
}
