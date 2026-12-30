pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers

// Everything a prepared change brings, old → new: the system, the apps, the
// programs and every other package. Nothing is only counted, except packages
// built again at the same version, which have no newer version to show.
Column {
    id: root

    property var review: Updates.review
    property var apps: review.apps
    property bool allPackages: false
    readonly property int packagesShown: 12
    readonly property int columns: width >= Theme.scaled(640, Theme.typeScale) ? 2 : 1
    readonly property bool empty: !review.components.length && !apps.length && !review.tools.length
        && !review.packages.length && !review.background && !review.rebuilt

    component Cells: Grid {
        required property int count
        width: root.width
        // One change alone takes the whole line.
        columns: Math.max(1, Math.min(root.columns, count))
        columnSpacing: Theme.scaled(20)
        readonly property real cell: (width - columnSpacing * (columns - 1)) / columns
    }

    // A package without an icon or a description of its own.
    component PackageRow: Item {
        id: line
        required property var modelData
        height: Math.max(name.implicitHeight, version.height) + Theme.scaled(9)
        Text {
            id: name
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(12)
            anchors.right: version.left
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            text: line.modelData.name
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }
        VersionPair {
            id: version
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(12)
            anchors.verticalCenter: parent.verticalCenter
            compact: true
            before: line.modelData.before
            after: line.modelData.after
            kind: line.modelData.kind || "updated"
        }
    }

    component Heading: SectionTitle {
        leftPadding: Theme.scaled(12)
        bottomPadding: Theme.scaled(4)
    }

    component Note: Text {
        width: root.width
        leftPadding: Theme.scaled(12)
        rightPadding: Theme.scaled(12)
        topPadding: Theme.scaled(10)
        color: Theme.textDim
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
    }

    Heading {
        visible: root.review.components.length > 0
        text: I18n.tr("System")
    }
    Cells {
        id: componentsCells
        count: root.review.components.length
        Repeater {
            model: root.review.components
            delegate: ComponentRow {
                width: componentsCells.cell
                detail: Helpers.nothingChanges(root.review) ? I18n.tr("Only its version number and manual change") : I18n.tr(info.detail)
            }
        }
    }

    Heading {
        visible: root.apps.length > 0
        text: I18n.format("Apps · %1", [root.apps.length])
    }
    Cells {
        id: appsCells
        count: root.apps.length
        Repeater {
            model: root.apps
            delegate: ChangeRow {
                required property var modelData
                objectName: "updateApp"
                width: appsCells.cell
                app: modelData
                title: modelData.title || modelData.name || ""
                before: modelData.before
                after: modelData.after
                kind: modelData.kind || "updated"
            }
        }
    }

    Heading {
        visible: root.review.tools.length > 0
        text: I18n.format("Programs · %1", [root.review.tools.length])
    }
    Cells {
        id: toolsCells
        count: root.review.tools.length
        Repeater {
            model: root.review.tools
            delegate: PackageRow {
                objectName: "updatePackageChange"
                width: toolsCells.cell
            }
        }
    }

    Heading {
        visible: root.review.packages.length > 0
        text: I18n.format("Other packages · %1", [root.review.packages.length])
    }
    Cells {
        id: packagesCells
        count: root.review.packages.length
        Repeater {
            model: root.allPackages ? root.review.packages : root.review.packages.slice(0, root.packagesShown)
            delegate: PackageRow {
                objectName: "updateOtherPackage"
                width: packagesCells.cell
            }
        }
    }
    Item {
        visible: root.review.packages.length > root.packagesShown
        width: root.width
        height: more.height + Theme.scaled(8)
        UpdateButton {
            id: more
            objectName: "updateAllPackages"
            anchors.bottom: parent.bottom
            quiet: true
            text: root.allPackages ? I18n.tr("Show fewer") : I18n.format("Show all %1", [root.review.packages.length])
            onTriggered: root.allPackages = !root.allPackages
        }
    }

    // A change prepared by an older updater only counts its other packages.
    Note {
        visible: root.review.background > 0 && !root.review.packages.length
        text: I18n.format("%1 background components are also updated", [root.review.background])
    }
    Note {
        objectName: "updateRebuilt"
        visible: root.review.rebuilt > 0
        text: root.review.rebuilt === 1 ? I18n.tr("1 package is rebuilt at the same version, for a fix in it or in something it uses.")
            : I18n.format("%1 packages are rebuilt at the same version, for a fix in them or in something they use.", [root.review.rebuilt])
    }
    Note {
        visible: root.empty
        text: I18n.tr("No package changes")
    }
}
