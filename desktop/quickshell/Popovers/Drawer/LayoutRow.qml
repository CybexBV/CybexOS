import QtQuick
import "../../Common"

// How the workspace on this screen arranges its windows, with all the ways
// there are side by side. Not there for a named workspace or the scratchpad.
Column {
    id: root

    readonly property int workspaceId: DesktopWorkspaces.activeWorkspaceId(Popouts.hostScreenName)
    readonly property var workspace: DesktopWorkspaces.workspace(workspaceId)
    readonly property bool offered: workspace !== null && DesktopWorkspaces.canSetLayout(workspace)
    readonly property string current: workspace ? workspace.layout : ""
    readonly property bool custom: current === "unmanaged"

    width: parent ? parent.width : 0
    visible: offered
    spacing: Theme.px(7)

    Text {
        width: parent.width
        text: (Island.active ? I18n.format("Workspace %1", [root.workspace ? root.workspace.label : ""])
            : I18n.format("Windows on workspace %1", [root.workspace ? root.workspace.label : ""]))
            + (root.custom ? " · " + DesktopWorkspaces.layoutLabel(root.current, root.workspace.nativeLayout) : "")
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        color: Theme.textMid
        Accessible.ignored: true
    }

    PanelSegments {
        objectName: "windowLayout"
        accessibleName: I18n.tr("Window layout")
        current: root.current
        model: ["dwindle", "scrolling", "floating"]
            .filter(layout => layout !== "scrolling" || DesktopWorkspaces.scrollingAvailable)
            .map(layout => ({ value: layout, label: DesktopWorkspaces.layoutLabel(layout, ""),
                glyph: DesktopWorkspaces.layoutGlyph(layout) }))
        onChosen: value => DesktopWorkspaces.setLayout(root.workspaceId, value)
    }
}
