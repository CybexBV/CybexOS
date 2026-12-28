pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/WallpaperNames.js" as WallpaperNames

// Finding a picture, over what is on the desktop now and how it changes. The
// two fill the window; in one too short for them the page scrolls.
SettingsPage {
    id: page
    maxContentWidth: Theme.scaled(900, Theme.typeScale)

    readonly property string dirLabel: Settings.wallDir
    // Said on the window's first line.
    summary: (Settings.wall !== "" ? WallpaperNames.label(Settings.wall, false) : I18n.tr("Cybex OS default"))
        + (Settings.shuffle === "Off" ? "" : Settings.shuffle === "15m" ? I18n.tr(", a new one every 15 minutes")
            : Settings.shuffle === "1h" ? I18n.tr(", a new one every hour") : I18n.tr(", a new one every day"))
    readonly property string currentPage: {
        const match = /^wallhaven-([a-z0-9]{1,16})\.(jpg|png)$/.exec(Settings.wall);
        return match ? "https://wallhaven.cc/w/" + match[1] : "";
    }

    Item {
        id: column
        width: page.columnWidth
        height: Math.max(page.height - Theme.panelPadding, now.height + Theme.controlGap + picker.leastHeight)

        WallpaperPicker {
            id: picker
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: now.top
            anchors.bottomMargin: Theme.controlGap
            tab: OnlineWallpapers.view
            compact: width < 780
            onTabChanged: OnlineWallpapers.view = tab
            onEscapeRequested: Settings.closePanel()
        }
        Connections {
            target: OnlineWallpapers
            function onViewChanged() { picker.tab = OnlineWallpapers.view; }
        }
        SettingsGroup {
            id: now
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            SettingsRow {
                id: currentRow
                width: parent.width
                label: I18n.tr("Current")
                // Where search and Show in Settings land for the wallpaper itself.
                searchAnchor: "wall"
                // The readable name, then the file itself.
                hint: Settings.wall !== "" ? WallpaperNames.label(Settings.wall, false) + " · " + Settings.wall : I18n.tr("Cybex OS default")
                dirty: false
                resetKeys: []
                controlLeft: currentActions.x
                narrowHeight: Theme.settingsControlHeight
                narrowLabelY: Math.max(0, Math.round((Theme.settingsControlHeight - labelTextHeight) / 2))
                narrowLabelInset: currentActions.width + endInset + Theme.controlSpacing
                Row {
                    id: currentActions
                    x: currentRow.contentRight - width
                    y: (currentRow.lineHeight - height) / 2
                    spacing: Theme.iconTextSpacing
                    SettingsAction {
                        visible: page.currentPage !== ""
                        compact: true
                        glyph: "open_in_new"
                        text: I18n.tr("Current on Wallhaven")
                        Accessible.name: I18n.tr("Open the current wallpaper's Wallhaven page")
                        onTriggered: Settings.openExternalUrl(page.currentPage)
                    }
                    SettingsAction {
                        text: I18n.tr("Shuffle now")
                        glyph: "shuffle"
                        enabled: Wallpaper.files.length > 1
                        Accessible.name: I18n.tr("Shuffle wallpaper now")
                        onTriggered: Wallpaper.shuffle()
                    }
                }
            }

            SettingsDisclosure {
                id: options
                width: parent.width
                text: I18n.tr("Rotation and folder")
                keys: ["shuffle", "wallDir"]

                PickerRow {
                    width: parent.width
                    label: I18n.tr("Rotate")
                    settingKey: "shuffle"
                    model: [
                        { value: "Off", label: I18n.tr("Off") },
                        { value: "15m", label: I18n.tr("15 min") },
                        { value: "1h", label: I18n.tr("1 hour") },
                        { value: "1d", label: I18n.tr("Daily") }
                    ]
                }

                // A folder that cannot be used says why on the hint line. Like
                // the current wallpaper, it has no default to reset to.
                SettingsRow {
                    id: folderRow
                    width: parent.width
                    settingKey: "wallDir"
                    dirty: false
                    resetKeys: []
                    label: I18n.tr("Folder")
                    Accessible.name: I18n.format("Wallpaper folder %1", [page.dirLabel])
                    hint: Wallpaper.directoryError !== "" ? Wallpaper.directoryError
                        : page.dirLabel + ", " + (Wallpaper.loading ? I18n.tr("Loading…")
                        : Wallpaper.files.length === 1 ? I18n.tr("1 image")
                        : I18n.format("%1 images", [Wallpaper.files.length]))
                    hintTone: Wallpaper.directoryError !== "" ? "error" : "info"
                    narrowLabelInset: folderRow.endInset
                    controlLeft: folderActions.x

                    Row {
                        id: folderActions
                        x: folderRow.narrow ? folderRow.markInset : folderRow.contentRight - width
                        y: folderRow.narrow
                            ? folderRow.stackTop + (Theme.settingsControlHeight - height) / 2
                            : (folderRow.lineHeight - height) / 2
                        spacing: Theme.iconTextSpacing

                        SettingsAction {
                            text: I18n.tr("Choose…")
                            glyph: "folder"
                            Accessible.name: I18n.tr("Choose wallpaper folder")
                            onTriggered: folderDialog.openAt(Settings.wallDir)
                        }
                        SettingsAction {
                            text: I18n.tr("Open")
                            glyph: "folder_open"
                            Accessible.name: I18n.tr("Open wallpaper folder")
                            onTriggered: { Settings.closePanel(); AppEnvironment.openDefault(Wallpaper.dir); }
                        }
                    }
                }
            }
        }
    }

    FolderDialog {
        id: folderDialog
        onFolderChosen: path => Wallpaper.requestDirectory(path)
    }
}
