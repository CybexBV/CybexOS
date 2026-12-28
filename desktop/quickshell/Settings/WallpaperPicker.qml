pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import "../Common"
import "../Common/WallpaperNames.js" as WallpaperNames

// Public embedding API is documented in docs/wallpapers.md. No SettingsPage
// ancestor is needed; the parent supplies width and height and handles Escape.
Item {
    id: root
    property bool embedded: false
    property bool compact: embedded
    property string tab: "online" // online | library
    property bool showSources: true
    property bool automaticOnlineLoad: false
    property bool applyOnSelect: false
    property real previewWidth: Theme.scaled(compact ? 180 : 200)
    // How wide the space between the pictures and the preview is.
    readonly property int gutter: Theme.scaled(11)
    // Room for the search and its filters, a row of pictures and the button.
    readonly property real leastHeight: Theme.scaled(width < Theme.scaled(560, Theme.typeScale) ? 360 : 300)
    readonly property var selected: tab === "online" ? OnlineWallpapers.selected : localSelection
    property var localSelection: null
    signal applied(string fileName)
    signal escapeRequested()
    implicitWidth: 740
    implicitHeight: 430
    Keys.onEscapePressed: event => { root.escapeRequested(); event.accepted = true; }

    function localItems(paths) {
        return paths.map(path => ({ path: path, fileName: Wallpaper.basename(path),
            label: WallpaperNames.label(Wallpaper.basename(path)),
            width: 0, height: 0, size: 0, colors: [] }));
    }
    function chooseLocal(item) {
        localSelection = item;
        infoProc.requestedPath = item.path;
        if (infoProc.running) {
            infoProc.running = false;
        } else {
            infoProc.startPending();
        }
    }
    function useSelected() {
        if (!selected)
            return;
        if (tab === "online")
            OnlineWallpapers.apply(selected);
        else {
            Wallpaper.set(selected.path);
            applied(selected.fileName);
        }
    }
    function selectInitial() {
        if (tab === "online")
            return;
        const items = localItems(Wallpaper.files);
        const item = items.find(entry => entry.fileName === Settings.wall) || items[0];
        if (item)
            chooseLocal(item);
    }
    onTabChanged: { localSelection = null; Qt.callLater(selectInitial); }
    Component.onCompleted: selectInitial()

    SettingsTabs {
        id: tabs
        visible: root.showSources
        height: visible ? implicitHeight : 0
        width: parent.width
        tabs: [
            { id: "online", label: I18n.tr("Wallhaven") },
            { id: "library", label: I18n.tr("My pictures") }
        ]
        current: root.tab
        onPicked: id => root.tab = id
    }
    Item {
        id: listing
        anchors.top: tabs.bottom
        anchors.topMargin: tabs.visible ? Theme.controlGap : 0
        anchors.left: parent.left
        anchors.right: preview.left
        anchors.rightMargin: root.gutter
        anchors.bottom: parent.bottom
        WallpaperGrid {
            anchors.fill: parent
            visible: root.tab !== "online"
            items: root.localItems(Wallpaper.files)
            selectedKey: root.localSelection ? root.localSelection.path : ""
            onSelected: item => root.chooseLocal(item)
            StatusPlaceholder {
                anchors.centerIn: parent
                width: Math.max(0, parent.width - 24)
                shown: root.tab === "library" && Wallpaper.files.length === 0
                kind: Wallpaper.loading ? "loading" : "empty"
                glyph: "image"
                title: Wallpaper.loading ? I18n.tr("Loading wallpapers…") : I18n.tr("No images found")
                detail: Settings.wallDir
            }
        }
        Loader {
            anchors.fill: parent
            active: root.tab === "online"
            visible: active
            sourceComponent: WallpaperOnlineView {
                automatic: root.automaticOnlineLoad
                onSelected: item => { if (root.applyOnSelect) OnlineWallpapers.apply(item); }
            }
        }
    }
    WallpaperPreviewPanel {
        id: preview
        anchors.top: listing.top
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        width: Math.min(root.previewWidth, root.width * 0.36)
        item: root.selected
        details: root.tab === "online" ? OnlineWallpapers.details : null
        online: root.tab === "online"
        busy: online && item !== null && OnlineWallpapers.downloadingId === item.id
        progress: online ? OnlineWallpapers.downloadProgress : 0
        error: online ? OnlineWallpapers.downloadError || OnlineWallpapers.detailsError : ""
        onUseRequested: root.useSelected()
        onMoreLikeRequested: { if (root.selected) OnlineWallpapers.moreLike(root.selected.id); }
    }
    Connections {
        target: OnlineWallpapers
        function onApplied(fileName) { if (root.tab === "online") root.applied(fileName); }
        // An automatic welcome listing waits for the metering probe, without
        // opening any network requests while that answer is still unknown.
        function onMeteredKnownChanged() {
            if (root.tab === "online" && root.automaticOnlineLoad && OnlineWallpapers.autoLoadAllowed())
                OnlineWallpapers.ensureLoaded(true);
        }
    }
    Process {
        id: infoProc
        property string requestedPath: ""
        property string activePath: ""
        property string body: ""
        function startPending() {
            if (requestedPath === "" || running)
                return;
            activePath = requestedPath;
            requestedPath = "";
            body = "";
            const thumb = Wallpaper.thumbnailFor(activePath);
            command = thumb && thumb !== ""
                ? ["python3", Quickshell.shellDir + "/scripts/wallpaper-info.py", activePath, thumb]
                : ["python3", Quickshell.shellDir + "/scripts/wallpaper-info.py", activePath];
            running = true;
        }
        stdout: StdioCollector { onStreamFinished: infoProc.body = text }
        onRunningChanged: {
            if (running)
                return;
            if (root.localSelection && root.localSelection.path === activePath && requestedPath === "") {
                try {
                    root.localSelection = Object.assign({}, root.localSelection, JSON.parse(body));
                } catch (e) { /* The image itself remains usable if metadata cannot be read. */ }
            }
            Qt.callLater(startPending);
        }
    }
}
