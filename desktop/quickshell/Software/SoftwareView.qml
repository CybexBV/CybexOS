pragma ComponentBehavior: Bound
import QtQuick
import "../Common"

// The Software app's content. Tabs stay alive underneath pages, so going back
// returns to where Explore or Installed was scrolled. Escape goes back, then
// closes; typing anywhere searches; Alt+Left and Ctrl+F work as elsewhere.
FocusScope {
    id: root

    objectName: "softwareView"
    readonly property string view: Software.view
    readonly property var page: Software.page
    readonly property bool pending: !Software.loaded
        && (!Software.previewed || Software.loadError !== "" || view === "installed")
    // What the floating bar covers of a page, so its last lines can come out.
    readonly property real tail: bar.shown ? bar.height + Theme.scaled(8) : 0

    function focusInitial() { header.field.forceActiveFocus(); }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Escape) {
            if (Software.picker !== "")
                Software.closePicker();
            else if (Software.viewer)
                Software.closeViewer();
            else if (!Software.back())
                Software.close();
            event.accepted = true;
        } else if (event.key === Qt.Key_Left && (event.modifiers & Qt.AltModifier)) {
            Software.back();
            event.accepted = true;
        } else if (Software.picker === "" && ((event.key === Qt.Key_F && (event.modifiers & Qt.ControlModifier)) || event.key === Qt.Key_Slash)) {
            header.focusSearch("");
            event.accepted = true;
        } else if (Software.picker === "" && event.text.length === 1 && event.text.charCodeAt(0) > 32 && event.text.charCodeAt(0) !== 127
                && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
            header.focusSearch(event.text);
            event.accepted = true;
        }
    }

    HeaderBar {
        id: header
        width: parent.width
        z: 2
    }

    Item {
        id: content
        anchors.top: header.bottom
        anchors.bottom: parent.bottom
        width: parent.width

        // The tab roots, kept for their scroll positions. Installed and
        // Updates are made the first time they are shown, so opening
        // Software builds only Explore.
        ExplorePage {
            anchors.fill: parent
            visible: root.view === "explore" && !root.pending
            tail: root.tail
        }
        Loader {
            id: installedTab
            property bool kept: false
            anchors.fill: parent
            visible: root.view === "installed" && !root.pending
            active: visible || kept
            onLoaded: kept = true
            sourceComponent: InstalledPage { tail: root.tail }
        }
        Loader {
            id: updatesTab
            property bool kept: false
            anchors.fill: parent
            visible: root.view === "updates" && !root.pending
            active: visible || kept
            onLoaded: kept = true
            sourceComponent: UpdatesPage { tail: root.tail }
        }
        Loader {
            id: pageLoader
            anchors.fill: parent
            active: root.view === "search" || root.page !== null
            visible: active && !root.pending
            // One instance per page entry; a new entry starts at the top. A
            // category's subcategory is not a new entry: its page filters
            // the apps it already shows (CategoryPage).
            readonly property var entry: root.page
            readonly property string key: root.page ? root.page.kind + ":" + root.page.id : root.view
            onKeyChanged: {
                if (!active)
                    return;
                sourceComponent = undefined;
                sourceComponent = pageLoader.component();
            }
            onActiveChanged: {
                if (active)
                    sourceComponent = pageLoader.component();
            }
            function component() {
                return root.page === null ? searchPage : root.page.kind === "app" ? appPage
                    : root.page.kind === "flathub" ? flathubPage : categoryPage;
            }
            onLoaded: fade.restart()
            // Opacity only, so it keeps a short fade under reduced motion.
            NumberAnimation {
                id: fade
                target: pageLoader.item
                property: "opacity"
                from: 0
                to: 1
                duration: Theme.panelFadeDuration
                easing.type: Easing.OutCubic
            }
        }
        Component {
            id: searchPage
            SearchPage { tail: root.tail }
        }
        Component {
            id: appPage
            AppPage {
                tail: root.tail
                app: Software.appsById[(pageLoader.entry || {}).id] || ({})
            }
        }
        Component {
            id: flathubPage
            FlathubPage {
                tail: root.tail
                appId: (pageLoader.entry || {}).id || ""
            }
        }
        Component {
            id: categoryPage
            CategoryPage {
                tail: root.tail
                entry: pageLoader.entry || ({ kind: "category", id: "", sub: "" })
            }
        }

        // First load, and a catalogue that could not be read. The catalogue
        // that ships with the system fills Explore and search meanwhile
        // (Software.previewed); what is installed waits for the real one.
        Column {
            visible: root.pending
            x: Theme.scaled(10)
            width: parent.width - x * 2
            BusyLine {
                visible: Software.loadError === ""
                text: I18n.tr("Loading apps…")
            }
            Notice {
                visible: Software.loadError !== ""
                glyph: "alert-triangle"
                tint: "#b86b12"
                title: I18n.tr("Software couldn't load its catalogue")
                text: Software.loadError
                action: I18n.tr("Try again")
                actionPrimary: true
                onTriggered: Software.refresh()
            }
        }
    }

    // A switched job, with Undo, just above what you added.
    DefaultsToast {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(10) + root.tail
        room: parent.width - Theme.scaled(20)
        z: 3
    }

    QueueBar {
        id: bar
        x: Theme.scaled(10)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.scaled(10)
        width: parent.width - x * 2
        z: 2
    }

    ScreenshotViewer {
        anchors.fill: parent
        z: 5
    }

    DefaultPicker {
        anchors.fill: parent
        z: 6
    }
}
