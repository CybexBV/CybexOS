pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Services.SystemTray
import "../Bar" as Bar
import "../Bar/Modules" as Modules
import "../Common"
import "Drawer"

// Keep the full set of tools a click away without adding permanent marks
// beside the clock. Workspace and tray interactions use the bar's own views.
Surface {
    id: root

    required property Bar.Bar bar
    padding: Theme.px(20)
    spacing: Theme.px(14)
    implicitWidth: Math.min(availableWidth || Theme.px(550), Theme.px(550))

    Item {
        width: parent.width
        height: Math.min(content.implicitHeight, Math.max(1, root.availableHeight - 2 * root.padding))

        Flickable {
            id: scroll
            anchors.fill: parent
            contentHeight: content.implicitHeight
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            clip: interactive

            Column {
                id: content
                width: scroll.width
                spacing: root.spacing

                Flickable {
                    id: strip
                    width: parent.width
                    height: Theme.barHeight
                    contentHeight: height
                    contentWidth: Math.max(width, spaces.implicitWidth)
                    clip: contentWidth > width
                    boundsBehavior: Flickable.StopAtBounds

                    Bar.Workspaces {
                        id: spaces
                        host: root.bar
                        x: Math.max(0, (strip.width - width) / 2)
                    }
                }

                Rectangle { width: parent.width; height: 1; color: Theme.hairline }

                ToolGrid {}

                Flickable {
                    width: parent.width
                    height: Theme.barHeight
                    visible: SystemTray.items.values.length > 0
                    contentHeight: height
                    contentWidth: Math.max(width, tray.implicitWidth)
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    Modules.Tray {
                        id: tray
                        host: root.bar
                        expanded: true
                        isle: "center"
                    }
                }

                Repeater {
                    model: ["left", "center", "right"]
                    delegate: Item {
                        id: lane
                        required property string modelData
                        width: parent ? parent.width : 0
                        height: Theme.barHeight
                        visible: widgets.entries.length > 0 || (modelData === "right" && (UserPlugins.error !== "" || Object.keys(OmarchyPlugins.errors).length > 0))
                        Bar.UserWidgets {
                            id: widgets
                            barHost: root.bar
                            screenName: root.bar.outputName
                            section: lane.modelData
                            availableWidth: lane.width
                        }
                    }
                }
            }
        }
        ScrollChrome {
            anchors.fill: parent
            target: scroll
            edgeColor: root.surfaceColor
        }
    }
}
