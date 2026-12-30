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
    color: ground.visible ? "transparent" : Theme.panelSurface
    // It is seen through while it falls, whatever it opens with.
    surfaceFormat.opaque: false
    fromIsland: true
    // Short windows scroll the sidebar. Narrow windows put navigation above the page.
    implicitWidth: Math.min(Theme.scaled(960, Theme.contentScale),
        screen ? screen.width - Theme.panelPadding * 2 : 960)
    implicitHeight: Math.min(Theme.scaled(700),
        screen ? screen.height - Theme.barHeight - Theme.panelPadding * 2 : 700)
    minimumSize: Qt.size(480, 400)
    onClosed: Settings.closePanel()

    property bool viewLoaded: false
    property bool prewarm: false
    readonly property var view: viewLoader.item
    onOpenChanged: if (open) viewLoaded = true
    onVisibleChanged: Settings.panelVisible = visible
    Component.onCompleted: {
        if (open)
            viewLoaded = true;
        else if (FirstFrame.passed)
            prewarmTimer.start();
    }

    Connections {
        target: FirstFrame

        function onPassedChanged() {
            if (FirstFrame.passed && !window.viewLoaded && !window.prewarm)
                prewarmTimer.start();
        }
    }

    Timer {
        id: prewarmTimer
        interval: 350
        onTriggered: {
            if (!window.viewLoaded)
                window.prewarm = true;
        }
    }

    Connections {
        target: Settings

        function onPresentPanel() { window.present(); }
    }

    Connections {
        target: window.contentItem.Window.window
        enabled: window.dropping

        function onAfterAnimating() { IslandDrop.painting(); }
        function onFrameSwapped() { IslandDrop.painted(); }
    }

    // While it falls out of the island the window is cut off to what the shape
    // has room for, on a ground of its own: glass needs a blur behind it, which
    // comes back only once the window is in its place.
    Item {
        id: sheet
        readonly property rect cut: IslandDrop.cut
        x: window.dropping ? cut.x : 0
        y: window.dropping ? cut.y : 0
        width: window.dropping ? cut.width : window.width
        height: window.dropping ? cut.height : window.height
        clip: window.dropping

        Rectangle {
            id: ground
            property real solid: window.dropping ? 1 : 0
            anchors.fill: parent
            visible: solid > 0
            color: Qt.tint(Theme.panelSurface, Qt.alpha(Theme.background, solid))
            Behavior on solid {
                enabled: Theme.glassActive && !Theme.reducedMotion
                // Quick to go, for the shape closes over it in no time.
                NumberAnimation { duration: window.dropping ? Theme.quick : Theme.calm; easing.type: Easing.OutCubic }
            }
        }

        Item {
            x: -sheet.x
            y: -sheet.y
            width: window.width
            height: window.height

            // Load the Settings UI by URL after the first frame paints so login
            // startup stays lean while the first Super+, opens without compile lag.
            // SettingsView keeps its pages' loaders inactive while Settings.panelOpen is
            // false, so prewarming the shell chrome allocates no pages or Claims.
            Loader {
                id: viewLoader
                anchors.fill: parent
                focus: true
                active: window.open || window.viewLoaded || window.prewarm
                asynchronous: !window.open
                source: active ? Qt.resolvedUrl("Settings/SettingsView.qml") : ""
                onLoaded: {
                    const loaded = window.view;
                    if (!loaded) return;
                    loaded.objectName = "settingsView";
                    loaded.availableWidth = Qt.binding(() => window.width > 0 ? window.width : window.implicitWidth);
                    loaded.availableHeight = Qt.binding(() => window.height > 0 ? window.height : window.implicitHeight);
                    loaded.moveRequested.connect(() => window.startSystemMove());
                }
                Keys.onEscapePressed: event => {
                    if (!window.view || !window.view.handleEscape())
                        Settings.closePanel();
                    event.accepted = true;
                }
            }

            OpticalRim {
                anchors.fill: parent
                z: 50
                radius: Theme.surfaceRadius
                trackPointer: false
                rimStrength: 0.75
                grainStrength: 0.5
            }
        }
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality).
    FocusModalityObserver {}
}
