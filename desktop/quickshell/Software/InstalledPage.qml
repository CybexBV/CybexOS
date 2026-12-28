pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Panes"

// What is on this computer, on one tile: first what you added in Software
// and from Flathub (what can go has a bin), then what came with Cybex OS and
// what the machine's own configuration brings. Packages without an app
// follow, folded.
PageScroll {
    id: root

    readonly property var groups: Software.installedGroups
    readonly property var mine: groups.software.concat(Software.flathubRows)
        .sort((a, b) => String(a.name).localeCompare(String(b.name)))
    property bool showOther: false

    objectName: "softwareInstalledPage"

    Column {
        width: parent.width
        spacing: Theme.controlGap

        Notice {
            visible: Software.catalogue.configurationChanged === true
            title: I18n.tr("Your choices differ from what is here")
            text: I18n.tr("The next change you install brings them in.")
        }
        PaneGroup {
            Repeater {
                model: root.mine
                delegate: InstalledRow {
                    required property var modelData
                    objectName: modelData.flatpak ? "softwareInstalledFlathub" : "softwareInstalledMine"
                    row: modelData
                }
            }
            Repeater {
                model: root.groups.cybexos
                delegate: InstalledRow {
                    required property var modelData
                    objectName: "softwareInstalledVendor"
                    row: modelData
                }
            }
            Repeater {
                model: root.groups.personal
                delegate: InstalledRow {
                    required property var modelData
                    objectName: "softwareInstalledPersonal"
                    row: modelData
                }
            }
        }
        Quiet {
            visible: root.mine.length === 0
            text: I18n.tr("What you add in Software stands here too, and can be removed here.")
        }
        // Arch Linux: packages installed with pacman outside Software, and
        // the extras /etc/cybexos/machine.json chooses.
        Quiet {
            visible: root.groups.personal.length > 0
            text: OsBase.arch ? I18n.tr("Change what comes from your configuration in /etc/cybexos/machine.json or with pacman.")
                : I18n.tr("Change what comes from your configuration in /etc/nixos.")
        }
        Quiet {
            text: I18n.tr("Adding or removing an app is a checked change to the system. The one before it stays as a fallback.")
        }
    }

    PaneCaption {
        visible: root.groups.other.length > 0
        text: I18n.tr("Behind the scenes")
    }
    PaneGroup {
        id: packages
        visible: root.groups.other.length > 0

        PaneRow {
            objectName: "softwareOtherPackages"
            glyph: "puzzle"
            title: I18n.tr("Other packages")
            detail: I18n.format("%1 command-line tools, libraries and services", [root.groups.other.length])
            endGlyph: root.showOther ? "chevron-up" : "chevron-down"
            pressable: true
            onPressed: root.showOther = !root.showOther
        }
        // Often hundreds of packages: only the rows in sight are made. The list
        // is as tall as all of them, and an inner view kept in step with this
        // page's scrolling covers the part of it in sight, so unfolding or
        // scrolling makes a screenful of rows, not every row at once.
        Item {
            id: others
            readonly property var rows: root.showOther ? root.groups.other : []
            readonly property real rowHeight: Theme.scaled(44)
            // Where the list starts in the page's content, and the part in sight.
            // Always keep at least one viewport buffered at the scroll position so
            // expanding near the bottom of the page paints the first screenful
            // right away without blanking on the first scroll tick.
            readonly property real startsAt: y + packages.y + packages.inset
            readonly property real shownFrom: Math.max(0, Math.min(height, root.contentY - startsAt))
            readonly property real shownTo: Math.max(shownFrom, Math.min(height, root.contentY + root.height - startsAt))
            readonly property real windowHeight: rows.length > 0
                ? Math.min(height, Math.max(shownTo - shownFrom, Math.max(root.height, Theme.scaled(640)))) : 0
            readonly property real windowTop: Math.min(shownFrom, Math.max(0, height - windowHeight))

            width: parent.width
            visible: rows.length > 0
            height: rows.length > 0 ? rows.length * rowHeight : 0

            ListView {
                id: otherList
                y: others.windowTop
                width: parent.width
                height: others.windowHeight
                contentY: others.windowTop
                interactive: false
                reuseItems: true
                currentIndex: -1
                highlightFollowsCurrentItem: false
                keyNavigationEnabled: false
                model: others.rows
                delegate: InstalledRow {
                    required property var modelData
                    objectName: "softwareInstalledOther"
                    width: otherList.width
                    height: others.rowHeight
                    row: modelData
                }
            }
        }
    }
}
