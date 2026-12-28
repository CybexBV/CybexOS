pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import Qt.labs.folderlistmodel
import Quickshell
import "../Common"
import "../Common/PageColours.js" as PageColours
import "../Panes"
import "../Popovers"

// An in-surface folder picker. Popup.Item keeps it inside the layer-shell
// window, avoiding a native dialog that cannot reliably take focus there.
//
// With `chooseFile` it picks one file instead (VPN import): files matching
// `nameFilters` are listed after the folders, Open needs a file selected,
// and double-clicking a file chooses it.
Controls.Dialog {
    id: root

    signal folderChosen(string path)
    signal fileChosen(string path)
    property string selectedPath: ""
    property bool selectedIsFile: false
    property bool chooseFile: false
    property var nameFilters: []

    parent: Controls.Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(Theme.scaled(520, Theme.typeScale), parent ? parent.width - Theme.scaled(28) : 520)
    height: Math.min(Theme.scaled(460), parent ? parent.height - Theme.scaled(28) : 460)
    padding: Theme.scaled(11)
    topPadding: 0
    bottomPadding: Theme.scaled(8)
    modal: true
    focus: true
    popupType: Controls.Popup.Item
    title: I18n.tr("Choose wallpaper folder")
    closePolicy: Controls.Popup.CloseOnEscape

    function localPath(url) {
        let text = url.toString();
        if (text.indexOf("file://") === 0)
            text = decodeURIComponent(text.slice(7));
        return text;
    }

    // A folder in the home folder starts with "~".
    function shownPath(path) {
        const home = Quickshell.env("HOME");
        return path.indexOf(home + "/") === 0 ? "~" + path.slice(home.length) : path;
    }

    function openAt(path) {
        selectedPath = "";
        selectedIsFile = false;
        const expanded = path === "~" ? Quickshell.env("HOME")
            : path.indexOf("~/") === 0 ? Quickshell.env("HOME") + path.slice(1) : path;
        folderModel.folder = "file://" + expanded;
        open();
    }

    function focusFolder(index) {
        const clamped = Math.max(0, Math.min(folderList.count - 1, index));
        // Focus before currentIndex, which carries the tab stop: see
        // WallpaperPage.focusThumbnail.
        folderList.positionViewAtIndex(clamped, ListView.Contain);
        const target = folderList.itemAtIndex(clamped);
        if (target)
            target.forceActiveFocus();
        folderList.currentIndex = clamped;
        if (!target) {
            Qt.callLater(() => {
                if (folderList.currentItem)
                    folderList.currentItem.forceActiveFocus();
            });
        }
    }

    function select(path, isFile) {
        selectedPath = path;
        selectedIsFile = isFile;
    }

    function openFolder(url) {
        folderModel.folder = url;
        select("", false);
    }

    onAccepted: {
        if (chooseFile) {
            if (selectedIsFile)
                fileChosen(selectedPath);
            return;
        }
        const chosen = selectedPath !== "" ? selectedPath : localPath(folderModel.folder);
        folderChosen(shownPath(chosen));
    }

    Controls.Overlay.modal: Rectangle { color: Theme.scrim }

    background: Rectangle {
        radius: Theme.controlPanelRadius
        color: Theme.popBg
        border.width: Settings.highContrast ? 2 : 1
        border.color: Settings.highContrast ? Theme.textMid : Theme.cardEdge
    }

    header: Item {
        implicitHeight: head.height + Theme.scaled(11)

        PanelHead {
            id: head
            x: Theme.scaled(11)
            y: x
            width: parent.width - x * 2
            glyph: root.chooseFile ? "description" : "folder"
            tint: PageColours.of(Settings.page)
            title: root.title
            detail: root.shownPath(root.localPath(folderModel.folder))
            closeName: I18n.tr("Close")
            onClosed: root.reject()
        }
    }

    footer: Item {
        implicitHeight: answers.height + Theme.scaled(11)

        Row {
            id: answers
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(11)
            spacing: Theme.controlGap

            PaneButton {
                label: I18n.tr("Cancel")
                onTriggered: root.reject()
            }
            // In file mode it waits for a file; a folder is entered, not chosen.
            PaneButton {
                primary: true
                label: I18n.tr("Open")
                enabled: !root.chooseFile || root.selectedIsFile
                onTriggered: root.accept()
            }
        }
    }

    contentItem: Column {
        spacing: Theme.iconTextSpacing

        Rectangle {
            id: upButton
            width: parent.width
            height: Theme.listRowHeight
            border.width: Theme.focusWidth(activeFocus)
            border.color: Theme.focusRing
            radius: Theme.controlRowRadius
            color: upMouse.containsMouse ? Theme.controlTile : "transparent"
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: I18n.tr("Parent folder")
            Accessible.onPressAction: root.openFolder(folderModel.parentFolder)

            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                        || event.key === Qt.Key_Space) {
                    root.openFolder(folderModel.parentFolder);
                    event.accepted = true;
                }
            }

            Sym {
                id: upIcon
                anchors.left: parent.left
                anchors.leftMargin: Theme.scaled(10)
                anchors.verticalCenter: parent.verticalCenter
                name: "arrow_upward"
                size: Theme.iconMedium
                color: Theme.textMid
            }
            Text {
                anchors.left: upIcon.right
                anchors.leftMargin: Theme.scaled(9)
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(10)
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideMiddle
                text: I18n.tr("Parent folder")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.navigation
                color: Theme.textHi
            }

            MouseArea {
                id: upMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openFolder(folderModel.parentFolder)
            }
        }

        Item {
            width: parent.width
            height: Math.max(0, parent.height - upButton.height - parent.spacing)

            ListView {
                id: folderList
                anchors.fill: parent
                clip: true
                spacing: 2
                currentIndex: 0
                model: FolderListModel {
                    id: folderModel
                    showDirs: true
                    showFiles: root.chooseFile
                    nameFilters: root.nameFilters
                    showDirsFirst: true
                    sortField: FolderListModel.Name
                }

                delegate: Rectangle {
                    id: folderRow
                    required property string fileName
                    required property url fileUrl
                    required property bool fileIsDir
                    required property int index
                    readonly property string path: root.localPath(fileUrl)
                    readonly property bool selected: root.selectedPath === path

                    // Enter and double-click open a folder and choose a file.
                    function open() {
                        if (fileIsDir) {
                            root.openFolder(fileUrl);
                        } else {
                            root.select(path, true);
                            root.accept();
                        }
                    }

                    width: folderList.width
                    height: Theme.listRowHeight
                    border.width: Theme.focusWidth(activeFocus)
                    border.color: Theme.focusRing
                    radius: Theme.controlRowRadius
                    // Selected is the raised tile, as in every list; focus
                    // is the ring (docs/shell-states.md).
                    color: selected ? Theme.controlTileHover
                        : rowMouse.containsMouse ? Theme.controlTile : "transparent"
                    activeFocusOnTab: index === folderList.currentIndex
                    Accessible.role: Accessible.ListItem
                    Accessible.name: fileName
                    Accessible.selected: selected
                    Accessible.onPressAction: {
                        root.select(path, !fileIsDir);
                        folderList.currentIndex = index;
                    }

                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Up) {
                            root.focusFolder(index - 1);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Down) {
                            root.focusFolder(index + 1);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Home) {
                            root.focusFolder(0);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_End) {
                            root.focusFolder(folderList.count - 1);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            folderRow.open();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Space) {
                            root.select(path, !fileIsDir);
                            event.accepted = true;
                        }
                    }

                    Sym {
                        id: folderIcon
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.scaled(10)
                        anchors.verticalCenter: parent.verticalCenter
                        name: folderRow.fileIsDir ? "folder" : "description"
                        size: Theme.iconMedium
                        color: Theme.textMid
                    }
                    Text {
                        anchors.left: folderIcon.right
                        anchors.leftMargin: Theme.scaled(9)
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.scaled(10)
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideMiddle
                        text: folderRow.fileName
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.navigation
                        color: Theme.textHi
                    }

                    MouseArea {
                        id: rowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            folderRow.forceActiveFocus();
                            root.selectedPath = folderRow.path;
                            folderList.currentIndex = folderRow.index;
                            root.selectedIsFile = !folderRow.fileIsDir;
                        }
                        onDoubleClicked: folderRow.open()
                    }
                }
            }

            ScrollChrome {
                anchors.fill: parent
                target: folderList
                edgeColor: Theme.popBg
            }
        }
    }
}
