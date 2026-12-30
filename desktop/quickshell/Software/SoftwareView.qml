pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../SoftwareUpdate" as UpdateUi

// The Software app's content. Tabs stay alive underneath pages, so going back
// returns to where Explore or Installed was scrolled. Escape goes back, then
// closes; typing anywhere searches; Alt+Left and Ctrl+F work as elsewhere.
FocusScope {
    id: root

    objectName: "softwareView"
    readonly property string view: Software.view
    readonly property var page: Software.page

    function focusInitial() { header.field.forceActiveFocus(); }

    Keys.onPressed: event => {
        if (Updates.sheet !== "") {
            if (event.key === Qt.Key_Escape) Updates.closeSheet();
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Escape) {
            if (Software.picker !== "")
                Software.closePicker();
            else if (Software.viewer)
                Software.closeViewer();
            else if (Updates.whatsNew) Updates.closeWhatsNew();
            else if (!Software.back())
                Software.close();
            event.accepted = true;
        } else if (event.key === Qt.Key_Left && (event.modifiers & Qt.AltModifier)) {
            if (Updates.whatsNew) Updates.closeWhatsNew();
            else Software.back();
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
        enabled: Updates.sheet === ""
        width: parent.width
        z: 2
    }

    // Sees every press after the control under it has taken it, so a click
    // anywhere else folds the search back over the tabs (HeaderBar).
    PointHandler {
        enabled: header.searchCovering
        onActiveChanged: {
            if (active)
                header.pressedAt(point.scenePosition);
        }
    }

    Item {
        id: content
        enabled: Updates.sheet === ""
        anchors.top: header.bottom
        anchors.bottom: bar.visible ? bar.top : parent.bottom
        width: parent.width

        // The tab roots, kept for their scroll positions. Installed and
        // Updates are made the first time they are shown, so opening
        // Software builds only Explore.
        ExplorePage {
            anchors.fill: parent
            visible: root.view === "explore"
        }
        Loader {
            id: installedTab
            property bool kept: false
            anchors.fill: parent
            visible: root.view === "installed"
            active: visible || kept
            onLoaded: kept = true
            sourceComponent: InstalledPage {}
        }
        Loader {
            id: updatesTab
            property bool kept: false
            anchors.fill: parent
            visible: root.view === "updates"
            active: visible || kept
            onLoaded: kept = true
            sourceComponent: UpdatesPage {}
        }
        Loader {
            id: pageLoader
            anchors.fill: parent
            active: root.view === "search" || root.page !== null
            visible: active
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
            SearchPage {}
        }
        Component {
            id: appPage
            AppPage {
                app: Software.appsById[(pageLoader.entry || {}).id] || ({})
            }
        }
        Component {
            id: flathubPage
            FlathubPage {
                appId: (pageLoader.entry || {}).id || ""
            }
        }
        Component {
            id: categoryPage
            CategoryPage {
                entry: pageLoader.entry || ({ kind: "category", id: "", sub: "" })
            }
        }

        // First load, and a catalogue that could not be read. The catalogue
        // that ships with the system fills Explore and search meanwhile
        // (Software.previewed); what is installed waits for the real one.
        Rectangle {
            anchors.fill: parent
            visible: root.view !== "updates" && !Software.loaded && (!Software.previewed || Software.loadError !== "" || root.view === "installed")
            color: Theme.panelSurface
            Column {
                anchors.centerIn: parent
                width: Math.min(parent.width - Theme.scaled(48), Theme.scaled(460))
                spacing: Theme.scaled(10)
                Spinner {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: Software.loadError === ""
                    size: Theme.iconHero
                    color: Theme.textDim
                }
                Sym {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: Software.loadError !== ""
                    name: "alert-triangle"
                    size: Theme.iconHero
                    color: Theme.amber
                }
                Text {
                    width: parent.width
                    text: Software.loadError !== "" ? I18n.tr("Software couldn't load its catalogue")
                        : I18n.tr("Loading apps…")
                    color: Theme.textHi
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.title
                    font.weight: Theme.weightSemibold
                    horizontalAlignment: Text.AlignHCenter
                    textFormat: Text.PlainText
                }
                Text {
                    width: parent.width
                    visible: Software.loadError !== ""
                    text: Software.loadError
                    color: Theme.textMid
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }
                SoftwareButton {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: Software.loadError !== ""
                    big: true
                    text: I18n.tr("Try Again")
                    onTriggered: Software.refresh()
                }
            }
        }
    }

    // A switched job, with Undo, just above the install list.
    DefaultsToast {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: bar.visible ? bar.top : parent.bottom
        anchors.bottomMargin: Theme.scaled(16)
        z: 3
    }

    QueueBar {
        id: bar
        enabled: Updates.sheet === ""
        anchors.bottom: parent.bottom
        width: parent.width
        z: 2
    }

    Loader {
        anchors.fill: parent
        z: 7
        active: Updates.appOpen && Updates.sheet !== ""
        focus: active
        sourceComponent: UpdateUi.UpdateSheet {}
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
