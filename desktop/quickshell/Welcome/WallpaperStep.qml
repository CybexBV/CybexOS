pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "../Common"
import "../Common/WallpaperNames.js" as WallpaperNames

// Wallpaper: a wall of pictures on the left that runs down to the line of
// steps, and at the right the person's own desktop with the one in use. It
// opens on Wallhaven. Choosing a tile applies it at once; the miniature shows
// it with the colours the Style step takes from it. Wallhaven lists
// automatically only on a known unmetered connection; otherwise it asks first.
Item {
    id: root
    objectName: "welcomeWallpaperStep"
    property string tab: "online"
    readonly property bool online: tab === "online"
    readonly property var items: online ? OnlineWallpapers.results
        : localItems(Wallpaper.files)
    function localItems(paths) {
        return paths.map(path => ({path: path, fileName: Wallpaper.basename(path),
            label: WallpaperNames.label(Wallpaper.basename(path)), width: 0, height: 0}));
    }
    function chosen(item) {
        const wall = Settings.wall;
        if (root.online)
            return wall === item.fileName || OnlineWallpapers.downloadingId === item.id;
        return wall === item.fileName;
    }
    function use(item) {
        if (root.online) {
            OnlineWallpapers.select(item.id);
            OnlineWallpapers.apply(item);
        } else {
            Wallpaper.set(item.path);
        }
    }
    function runSearch() {
        OnlineWallpapers.query = search.text.trim();
        OnlineWallpapers.search();
    }
    // The metering probe runs only while Wallhaven is on screen.
    Claim {
        active: root.visible && root.online
        onClaimed: { OnlineWallpapers.watchMetering(); OnlineWallpapers.ensureLoaded(true); }
        onReleased: OnlineWallpapers.unwatchMetering()
    }
    Connections {
        target: OnlineWallpapers
        function onMeteredKnownChanged() {
            if (root.visible && root.online && OnlineWallpapers.autoLoadAllowed())
                OnlineWallpapers.ensureLoaded(true);
        }
    }

    KioskIntro {
        title: I18n.tr("Find your view.")
        lead: I18n.tr("Pick one and it is on your desktop at once. Its colours tint the rest of Cybex OS.")
    }

    Item {
        id: choices
        x: Kiosk.px(56)
        y: Kiosk.px(238)
        width: Kiosk.px(712)
        height: Kiosk.px(716) - y
        Row {
            id: tools
            width: parent.width
            spacing: Kiosk.px(32)
            KioskSegmented {
                id: tabs
                label: I18n.tr("Wallpaper source")
                model: [{value: "online", label: I18n.tr("Wallhaven"), icon: "public"},
                    {value: "library", label: I18n.tr("My pictures"), icon: "folder"}]
                current: root.tab
                onPicked: value => root.tab = value
            }
            KioskField {
                id: search
                objectName: "wallhavenSearch"
                visible: root.online
                width: parent.width - tabs.width - parent.spacing
                height: tabs.height
                plain: true
                icon: "search"
                placeholder: I18n.tr("Search Wallhaven")
                label: I18n.tr("Search Wallhaven wallpapers")
                maximumLength: 100
                text: OnlineWallpapers.query
                enabled: !OnlineWallpapers.paused
                onAccepted: root.runSearch()
                Keys.onDownPressed: event => { if (grid.count > 0) grid.focusItem(0); event.accepted = true; }
            }
            KioskText {
                visible: !root.online
                width: parent.width - tabs.width - parent.spacing
                height: tabs.height
                verticalAlignment: Text.AlignVCenter
                text: Settings.wallDir
                mono: true
                size: 14
                tone: "faint"
                elide: Text.ElideMiddle
            }
        }
        GridView {
            id: grid
            objectName: "wallpaperGrid"
            readonly property bool online: root.online
            readonly property real gap: Kiosk.px(12)
            anchors.top: tools.bottom
            anchors.topMargin: Kiosk.px(10)
            anchors.bottom: parent.bottom
            // Room at the edges for a tile's focus ring, which the view clips.
            x: -leftMargin
            leftMargin: Kiosk.px(6)
            topMargin: Kiosk.px(6)
            width: parent.width + gap + leftMargin
            cellWidth: Math.floor((width - leftMargin) / 3)
            cellHeight: Kiosk.px(130) + gap
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: ScriptModel { values: root.items }
            currentIndex: 0
            function focusItem(index) {
                const next = Math.max(0, Math.min(count - 1, index));
                positionViewAtIndex(next, GridView.Contain);
                currentIndex = next;
                const item = itemAtIndex(next);
                if (item) item.forceActiveFocus();
                else Qt.callLater(() => { if (grid.currentItem) grid.currentItem.forceActiveFocus(); });
            }
            footer: Item {
                width: grid.width - grid.gap - grid.leftMargin
                height: more.visible ? more.height + Kiosk.px(20) : 0
                KioskButton {
                    id: more
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: root.online && OnlineWallpapers.hasMore
                    small: true
                    text: OnlineWallpapers.size === "fit" ? I18n.tr("Show more · sized for your displays") : I18n.tr("Show more")
                    enabled: !OnlineWallpapers.busy && !OnlineWallpapers.paused
                    onClicked: OnlineWallpapers.more()
                }
            }
            delegate: Item {
                id: cell
                required property var modelData
                required property int index
                readonly property bool chosen: root.chosen(modelData)
                readonly property bool downloading: root.online && OnlineWallpapers.downloadingId === modelData.id
                readonly property string caption: modelData.width > 0 ? modelData.width + "×" + modelData.height : modelData.label
                width: grid.cellWidth
                height: grid.cellHeight
                activeFocusOnTab: index === grid.currentIndex
                Accessible.role: Accessible.Button
                Accessible.name: I18n.format("Select wallpaper %1", [modelData.label || modelData.fileName])
                Accessible.selected: chosen
                Accessible.onPressAction: activate()
                function activate() {
                    grid.currentIndex = index;
                    root.use(modelData);
                }
                Component.onCompleted: { if (!root.online) Wallpaper.requestThumbnail(modelData.path); }
                // Space is the guide's peek; Enter chooses.
                Keys.onPressed: event => {
                    let next = -1;
                    if (event.key === Qt.Key_Left) next = index - 1;
                    else if (event.key === Qt.Key_Right) next = index + 1;
                    else if (event.key === Qt.Key_Up) next = index - 3;
                    else if (event.key === Qt.Key_Down) next = index + 3;
                    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        if (!event.isAutoRepeat) activate();
                        event.accepted = true;
                        return;
                    }
                    if (next >= 0 && next < grid.count) {
                        grid.focusItem(next);
                        event.accepted = true;
                    } else if (event.key === Qt.Key_Up && root.online) {
                        search.forceActiveFocus();
                        event.accepted = true;
                    }
                }
                Rectangle {
                    id: tile
                    width: parent.width - grid.gap
                    height: parent.height - grid.gap
                    color: Kiosk.card
                    Image {
                        anchors.fill: parent
                        source: cell.modelData.thumb || (root.online ? "" : Wallpaper.thumbnailFor(cell.modelData.path))
                        asynchronous: true
                        fillMode: Image.PreserveAspectCrop
                        sourceSize.width: 480
                    }
                    Rectangle {
                        visible: cell.chosen || cellMouse.containsMouse
                        anchors.fill: parent
                        color: "transparent"
                        border.width: Math.max(1, Kiosk.px(cell.chosen ? 3 : 2))
                        border.color: cell.chosen ? Kiosk.ink : Kiosk.unchosenHover
                    }
                    Rectangle {
                        anchors.left: parent.left
                        anchors.bottom: parent.bottom
                        visible: cell.caption !== "" && width <= parent.width
                        width: captionText.implicitWidth + Kiosk.px(18)
                        height: captionText.implicitHeight + Kiosk.px(8)
                        color: "#c7000000"
                        KioskText {
                            id: captionText
                            anchors.centerIn: parent
                            text: cell.caption
                            mono: true
                            size: 12
                            font.weight: Font.Medium
                            tone: cell.chosen || cellMouse.containsMouse ? "ink" : "fog"
                        }
                    }
                    KioskRadio {
                        visible: cell.chosen && !cell.downloading
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Kiosk.px(12)
                        checked: true
                    }
                    Rectangle {
                        visible: cell.downloading
                        anchors.left: parent.left
                        anchors.bottom: parent.bottom
                        height: Kiosk.px(4)
                        width: parent.width * OnlineWallpapers.downloadProgress / 100
                        color: Kiosk.accent
                    }
                }
                KioskFocusRing { anchors.fill: tile; visible: cell.activeFocus; }
                MouseArea {
                    id: cellMouse
                    anchors.fill: tile
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { cell.forceActiveFocus(); cell.activate(); }
                }
            }
            // Loading, asking before Wallhaven, failures and empty folders.
            Column {
                y: Kiosk.px(40)
                width: Kiosk.px(560)
                spacing: Kiosk.px(12)
                visible: grid.count === 0
                KioskText {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    size: 30
                    font.letterSpacing: -Kiosk.px(1)
                    font.weight: Font.Bold
                    text: !root.online ? (Wallpaper.loading ? I18n.tr("Loading wallpapers…") : I18n.tr("No images found"))
                        : OnlineWallpapers.busy ? I18n.tr("Searching Wallhaven…")
                        : OnlineWallpapers.error !== "" ? I18n.tr("Search failed")
                        : !OnlineWallpapers.searched ? I18n.tr("Load wallpapers from Wallhaven?") : I18n.tr("No wallpapers found")
                }
                KioskText {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    size: 18
                    tone: "fog"
                    visible: text !== ""
                    text: !root.online ? (Wallpaper.loading ? "" : Settings.wallDir)
                        : OnlineWallpapers.busy ? ""
                        : OnlineWallpapers.error !== "" ? OnlineWallpapers.error
                        : I18n.tr("Choose a topic or search. Downloads happen only when you use a wallpaper.")
                }
                // Secondary: Continue is the step's one primary button.
                KioskButton {
                    visible: root.online && !OnlineWallpapers.busy && (!OnlineWallpapers.searched || OnlineWallpapers.error !== "")
                    small: true
                    text: OnlineWallpapers.error !== "" ? I18n.tr("Try again") : I18n.tr("Load wallpapers")
                    enabled: !OnlineWallpapers.paused
                    onClicked: root.runSearch()
                }
            }
        }
    }

    // The person's own desktop, with what was chosen.
    Column {
        id: applied
        x: Kiosk.px(812)
        y: Kiosk.px(250)
        width: Kiosk.px(412)
        DesktopPreview {
            width: parent.width
            height: Math.round(width * 9 / 16)
        }
        Item { width: 1; height: Kiosk.px(12) }
        KioskText {
            width: parent.width
            text: Welcome.wallpaperName
            size: 24
            font.weight: Font.Bold
            font.letterSpacing: -Kiosk.px(0.6)
            elide: Text.ElideRight
        }
        KioskText {
            readonly property string problem: Welcome.error || OnlineWallpapers.rateMessage || OnlineWallpapers.downloadError
            width: parent.width
            wrapMode: Text.WordWrap
            text: problem !== "" ? problem
                : OnlineWallpapers.downloadingId !== "" ? I18n.format("Downloading %1%", [OnlineWallpapers.downloadProgress])
                : Welcome.wallpaperSource === "wallhaven" ? I18n.tr("On your desktop, from Wallhaven")
                : Welcome.wallpaperSource === "none" ? I18n.tr("Choose a wallpaper") : I18n.tr("On your desktop, from your pictures")
            size: 17
            tone: problem !== "" ? "amber" : "fog"
        }
        Item { width: 1; height: Kiosk.px(8) }
        WallpaperSwatches { size: 26 }
    }
    KioskFooter {
        id: footer
        onNext: Welcome.move(1)
    }
    // What holding Space does belongs to the picture above it.
    Column {
        x: applied.x
        anchors.verticalCenter: footer.verticalCenter
        spacing: Kiosk.px(5)
        KioskKeycap { small: true; text: I18n.tr("Spacebar") }
        KioskText { width: Kiosk.px(204); wrapMode: Text.WordWrap; text: I18n.tr("Hold to look at your desktop"); size: 15; tone: "fog" }
    }
}
