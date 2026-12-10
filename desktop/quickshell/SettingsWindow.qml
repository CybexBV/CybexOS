import QtQuick
import "Common"

// AppWindow maps it on the output Settings was opened from, and maps it
// again when its window is gone.
AppWindow {
    id: window

    // Stable compositor target; the workspace header carries localized copy.
    title: "Cybex OS Settings" // i18n: untranslated (compositor identity)
    open: Settings.panelOpen
    openScreen: Screens.byName(Settings.panelScreenName) ?? Screens.focused
    color: Theme.panelSurface
    // 960 by 700 (2026-10 redesign): room for the rail's nineteen entries
    // without scrolling; smaller screens get a scrolling rail.
    implicitWidth: Math.min(Theme.scaled(960, Theme.contentScale),
        screen ? screen.width - Theme.panelPadding * 2 : 960)
    implicitHeight: Math.min(Theme.scaled(700),
        screen ? screen.height - Theme.barHeight - Theme.panelPadding * 2 : 700)
    minimumSize: Qt.size(480, 400)
    onClosed: Settings.closePanel()

    property bool viewLoaded: false
    readonly property var view: viewLoader.item
    onOpenChanged: if (open) viewLoaded = true
    Component.onCompleted: if (open) viewLoaded = true

    Connections {
        target: Settings

        function onPresentPanel() { window.present(); }
    }

    // Load the Settings UI by URL on first open so its pages are not compiled
    // during login startup.
    Loader {
        id: viewLoader
        anchors.fill: parent
        focus: true
        active: window.open || window.viewLoaded
        asynchronous: false
        source: active ? Qt.resolvedUrl("Settings/SettingsView.qml") : ""
        onLoaded: {
            const loaded = window.view;
            if (!loaded) return;
            loaded.objectName = "settingsView";
            loaded.availableWidth = Qt.binding(() => window.width);
            loaded.availableHeight = Qt.binding(() => window.height);
            loaded.moveRequested.connect(() => window.startSystemMove());
        }
        Keys.onEscapePressed: event => {
            if (!window.view || !window.view.handleEscape())
                Settings.closePanel();
            event.accepted = true;
        }
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality).
    FocusModalityObserver {}
}
