pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Popovers"
import "../Common/MotionHelpers.js" as MotionHelpers

// Full windows keep the labelled sidebar. At smaller sizes search and the
// page list move up top, leaving the full width for the controls.
PopoutPanel {
    id: root

    // Defaults for an unhosted instance; the host assigns both.
    availableWidth: 960
    availableHeight: 700
    readonly property bool compactNav: availableWidth < Theme.scaled(740, Theme.typeScale)
    readonly property bool unified: Island.styled && !compactNav
    readonly property int headerHeight: Theme.scaled(compactNav ? 40 : 50)
    readonly property int stripHeight: compactNav ? Theme.scaled(44) : unified ? Theme.scaled(60) : 0
    readonly property int paneLeft: compactNav ? 0 : navWidth + 1
    readonly property var shortcuts: [
        { id: "appearance", label: I18n.tr("Style") },
        { id: "wallpaper", label: I18n.tr("Wallpaper") },
        { id: "bar", label: I18n.tr("Menu bar") },
        { id: "workspaces", label: I18n.tr("Dock & workspaces") }
    ]
    function hasShortcuts(id) {
        return compactNav && shortcuts.some(entry => entry.id === id);
    }
    readonly property int gutter: Theme.panelPadding
    readonly property int navWidth: Theme.scaled(209, Theme.typeScale)
    readonly property int preferredWidth: Theme.scaled(960, Theme.contentScale)
    readonly property int preferredHeight: Theme.scaled(700)
    property bool moduleDragActive: false
    property bool moduleSubPageActive: false
    property string moduleSubPageTitle: ""
    signal moveRequested()
    signal cancelModuleDrag()
    signal closeModuleSubPage()
    readonly property var currentPage: Settings.pageInfo(Settings.page)
    readonly property var currentTabs: currentPage.tabs || []
    readonly property var currentTab: currentTabs.find(entry => entry.id === Settings.tab) || currentTabs[0] || null
    readonly property bool dragActive: Settings.page === "bar" && moduleDragActive
    readonly property AppearancePage appearance: Settings.page === "appearance" ? front.item as AppearancePage : null
    readonly property bool inDetail: appearance !== null && appearance.detail !== ""
    readonly property bool canGoBack: inDetail || Settings.canGoBack || (Settings.page === "bar" && moduleSubPageActive)
    readonly property bool systemServicePage: currentPage.system === true
    readonly property string persistenceStatus: Settings.loadError
        ? (Settings.loadErrorText !== "" ? I18n.format("%1 Retry is available.", [Settings.loadErrorText])
            : I18n.tr("Could not read the settings file. Retry is available."))
        : Settings.saveError ? I18n.tr("Could not save settings. Retry is available.")
        : Settings.savePending ? I18n.tr("Saving changes…")
        : I18n.tr("Saved")

    // The save state speaks only when there is something to say: while a
    // change saves and briefly after, after a reset (with Undo), and on an
    // error. A standing "saved" line told nobody anything. While the Changes
    // chip shows, it is the one status: an unqualified "Saved" beside
    // "1 change waiting" read as if the waiting change were saved too
    // (2026-11 council review). Errors and Undo still speak.
    property bool justSaved: false
    readonly property bool statusShown: Settings.undoAvailable
        || Settings.persistenceError || Settings.newerSchema
        || ((Settings.savePending || justSaved) && !changesChip.pending)
    Connections {
        target: Settings
        function onSavePendingChanged() {
            if (Settings.savePending) {
                savedLinger.stop();
                root.justSaved = false;
            } else if (!Settings.persistenceError) {
                root.justSaved = true;
                savedLinger.restart();
            }
        }
    }
    Timer {
        id: savedLinger
        interval: 2200
        onTriggered: root.justSaved = false
    }

    // Recently changed settings are recorded while this window is open;
    // the recorder has to exist before the first change, not when Home
    // first shows them.
    readonly property int recentCount: SettingsRecent.entries.length

    // The compact strip's one-time "Press / to search pages" tip. The window
    // keeps no state of its own on disk, so "seen" lasts the session: this
    // view outlives every close (SettingsWindow builds it once).
    property bool searchHintSeen: false
    readonly property bool searchHintShown: compactNav && !searchHintSeen
    // Prewarm the landing HomePage asynchronously after FirstFrame while the
    // Settings window is hidden (HomePage gates all Claims/timers/probes on
    // Settings.panelOpen, so idle cost is zero while first Super+, is instant).
    property bool homeWarm: false
    Component.onCompleted: {
        made = true;
        show();
        Qt.callLater(() => {
            if (FirstFrame.passed)
                root.homeWarm = true;
        });
    }
    Connections {
        target: FirstFrame
        function onPassedChanged() {
            if (FirstFrame.passed && !Settings.panelOpen)
                Qt.callLater(() => {
                    if (!Settings.panelOpen)
                        root.homeWarm = true;
                });
        }
    }
    Connections {
        target: Settings
        function onPanelOpenChanged() {
            if (Settings.panelOpen)
                root.homeWarm = false;
        }
    }

    // ---- the page on show, and the next -----------------------------------
    // There are two places for a page. The next one is put together out of
    // sight, already while the pointer rests on its name, and the one on show
    // stays until it is ready. So no click waits, and nothing is ever blank.
    property PageSlot front: slotA
    readonly property PageSlot spare: front === slotA ? slotB : slotA
    // The spare is to come forward as soon as it is ready.
    property bool turning: false
    property bool made: false

    function placeOf(id, tabId) {
        const tabs = Settings.tabsOf(id);
        const tab = tabs.find(entry => entry.id === (tabId || Settings.pageTabs[id])) || tabs[0];
        return id + "/" + (tab ? tab.id : "");
    }

    function show() {
        if (!made)
            return;
        if (!Settings.panelOpen || front.status !== Loader.Ready) {
            // Nothing on show to hold on to.
            turning = false;
            spare.clear();
            front.place = place;
            return;
        }
        turning = front.place !== place;
        if (!turning)
            return;
        spareLife.stop();
        spare.take(place);
        if (spare.status === Loader.Ready)
            turn();
    }

    function turn() {
        const before = front;
        const focused = before.focus;
        turning = false;
        front = spare;
        if (focused)
            front.focus = true;
        before.leave(pageWay);
        front.enter(pageWay);
        // Tabs that weren't there come with their page, not over the last one.
        tabsEnter.stop();
        pageTabs.opacity = 1;
        if (pageWay !== 0 && !Theme.reducedMotion && Settings.tabsOf(front.page).length > 0
                && Settings.tabsOf(before.page).length === 0)
            tabsEnter.start();
        pageWay = 0;
    }

    function prepare(place) {
        if (!Settings.panelOpen || turning || place === "" || place === front.place)
            return;
        if (spare.leaving) {
            restTimer.restart();
            return;
        }
        spare.take(place);
        spareLife.restart();
    }

    // The page whose name the pointer rests on, "" for none.
    property string pointedPlace: ""
    function point(place, inside) {
        if (inside)
            pointedPlace = place;
        else if (pointedPlace === place)
            pointedPlace = "";
    }
    onPointedPlaceChanged: {
        if (pointedPlace !== "")
            restTimer.restart();
        else
            restTimer.stop();
    }

    Timer {
        id: restTimer
        interval: Theme.quick
        onTriggered: root.prepare(root.pointedPlace)
    }
    // A page nobody came for after all.
    Timer {
        id: spareLife
        interval: 8000
        onTriggered: if (!root.turning) root.spare.clear()
    }

    function openPalette(text) {
        changesSheet.hide();
        accountPicker.hide();
        // Whoever opened the palette has found it; the tip has done its job.
        searchHintSeen = true;
        palette.show(text || "");
    }

    // Which way the next page comes in: down the rail (or along a page's
    // tabs) from the right, up it and Back from the left. The first page the
    // window opens on is simply there.
    readonly property string place: Settings.page + "/" + (currentTab ? currentTab.id : "")
    property string lastPlace: ""
    property int pageWay: 0
    onPlaceChanged: {
        const order = [];
        for (const page of Settings.pages) {
            for (const tab of page.tabs || [{ id: "" }])
                order.push(page.id + "/" + tab.id);
        }
        pageWay = !Settings.panelOpen || lastPlace === "" ? 0
            : Settings.restoringPage ? -1 : MotionHelpers.direction(order, lastPlace, place);
        lastPlace = place;
        show();
    }

    function openChanges() {
        palette.hide();
        accountPicker.hide();
        changesSheet.show();
    }

    function goBack() {
        if (inDetail) {
            appearance.backToOverview();
            return true;
        }
        if (Settings.page === "bar" && moduleSubPageActive) {
            closeModuleSubPage();
            return true;
        }
        // Back hides on the first page of the trail; a keyboard press that
        // got there would leave focus on nothing, so it moves to the rail.
        const fromBack = backAction.activeFocus;
        const moved = Settings.goBack();
        if (fromBack && !root.canGoBack) {
            const item = root.navDelegate(Settings.page);
            if (item)
                item.forceActiveFocus();
        }
        return moved;
    }

    Connections {
        target: SettingsChanges
        function onReviewRequested() { root.openChanges(); }
    }

    // The account picker, however it was opened, is the one sheet shown.
    Connections {
        target: SystemSettings
        function onAccountPickerOpenChanged() {
            if (SystemSettings.accountPickerOpen) {
                palette.hide();
                changesSheet.hide();
            }
        }
    }

    // Search results and Settings.showSetting() both jump by setting the key.
    Connections {
        target: Settings
        function onHighlightKeyChanged() {
            if (Settings.highlightKey !== "")
                highlightClearTimer.restart();
        }
        function onPanelOpenChanged() {
            if (Settings.panelOpen) {
                pageRelease.stop();
            } else {
                pageRelease.restart();
                root.show();
                palette.hide();
                changesSheet.hide();
                accountPicker.hide();
                // The focus is back on the rail for the next time. Nobody went
                // there, and the window is still in sight as it leaves.
                FocusModality.pointer();
                // Shown once is enough: a reopened narrow window starts clean.
                if (root.searchHintShown)
                    root.searchHintSeen = true;
            }
        }
        // A page change that did not come from the rail (Back, a Home tile,
        // a search jump) would leave the keyboard ring on the row that was
        // current, beside a selection somewhere else. While the rings show,
        // focus follows the selection, which is also the rail's one tab stop.
        function onPageChanged() {
            Qt.callLater(navFlick.revealSelection);
            const window = root.Window.window;
            const focused = (window ? window.activeFocusItem : null) as NavItem;
            if (!Theme.focusVisible || !focused || focused.navPageId === Settings.page)
                return;
            const item = root.navDelegate(Settings.page);
            if (item)
                item.forceActiveFocus();
        }
    }

    Timer {
        id: pageRelease
        interval: 15000
    }

    Timer {
        id: highlightClearTimer
        interval: 2600
        onTriggered: Settings.highlightKey = ""
    }

    implicitWidth: Theme.fitWidth(preferredWidth, availableWidth > 0 ? availableWidth : preferredWidth)
    implicitHeight: Math.max(1, Math.min(preferredHeight, availableHeight > 0 ? availableHeight : preferredHeight))
    focus: true

    // "/", Ctrl+K and Ctrl+F from anywhere in the workspace open the palette;
    // Alt+Left goes back. A focused TextInput consumes its own keys, so typing
    // "/" into a field never reaches this handler.
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Slash
                || ((event.key === Qt.Key_K || event.key === Qt.Key_F)
                    && event.modifiers & Qt.ControlModifier)) {
            openPalette("");
            event.accepted = true;
        } else if (event.key === Qt.Key_Left && event.modifiers & Qt.AltModifier) {
            goBack();
            event.accepted = true;
        }
    }
    // A dialog sits on the shell's deepest surface rather than on a lighter
    // card stacked over it, so the sections inside can be separated by
    // hairlines the way the bar separates its widgets.
    surfaceColor: Theme.panelSurface

    readonly property var navItems: Settings.pages

    function navDelegate(id) {
        if (compactNav)
            return browseAction;
        if (homeItem.modelData.id === id)
            return homeItem;
        for (let g = 0; g < navGroups.count; g++) {
            const group = navGroups.itemAt(g) as NavGroup;
            const item = group ? group.itemFor(id) : null;
            if (item)
                return item;
        }
        return null;
    }

    function selectVisible(position) {
        if (navItems.length === 0)
            return;
        const clamped = Math.max(0, Math.min(navItems.length - 1, position));
        // Focus first: a nav row is a tab stop only while current, and Qt
        // will not drop activeFocusOnTab from the row that still has focus.
        const item = navDelegate(navItems[clamped].id);
        if (item) {
            item.forceActiveFocus();
            navFlick.revealItem(item);
        }
        Settings.selectPage(navItems[clamped].id);
    }

    function selectOffset(delta) {
        const current = navItems.findIndex(item => item.id === Settings.page);
        selectVisible(current === -1 ? 0 : current + delta);
    }

    function cancelDrag() {
        cancelModuleDrag();
    }

    // Called by the window host. The palette or the review sheet consumes
    // the first Escape, a module drag the next, an open inline widget panel
    // the one after that, then a page's own open form or trial; otherwise
    // the host closes the panel.
    function handleEscape(): bool {
        if (palette.open) {
            palette.hide();
            return true;
        }
        if (changesSheet.open) {
            changesSheet.hide();
            return true;
        }
        if (accountPicker.open) {
            accountPicker.hide();
            return true;
        }
        if (inDetail)
            return goBack();
        if (dragActive) {
            cancelDrag();
            return true;
        }
        if (Settings.page === "bar" && moduleSubPageActive) {
            closeModuleSubPage();
            return true;
        }
        // A pending display trial answers first: Escape reverts it.
        const displays = front.item as DisplaysPage;
        if (displays && displays.handleEscape())
            return true;
        // An open Add form or reset question on Keyboard shortcuts closes first.
        const shortcuts = front.item as ShortcutsPage;
        if (shortcuts && shortcuts.handleEscape())
            return true;
        return false;
    }

    component NavItem: Rectangle {
        id: navItem
        required property var modelData
        required property int index
        readonly property bool current: Settings.page === modelData.id
        // A page holding a draft that waits for Apply, or the region change
        // being prepared: the same dot the Changes chip wears.
        readonly property bool pending: SettingsChanges.pages.indexOf(modelData.id) !== -1
            || (modelData.id === "region" && RegionDrafts.preparing)
            || (modelData.id === "backup" && SettingsChanges.deploymentKind === "maintenance"
                && SettingsChanges.deploymentState !== "")

        // What a page change compares to keep keyboard focus on the current
        // row (onPageChanged above).
        readonly property string navPageId: modelData.id

        width: navColumn.width
        height: Math.max(Theme.panelRowHeight, Theme.scaled(root.unified ? 34 : 31, Theme.typeScale))
        radius: root.unified ? Theme.scaled(12) : Theme.chipRadius
        // Selection tints the whole row. Keyboard focus has its own ring.
        color: current ? Island.appTint : "transparent"
        border.width: Theme.focusWidth(activeFocus)
        border.color: Theme.focusRing
        activeFocusOnTab: navItem.current
        Accessible.role: Accessible.PageTab
        // The name, and the dot's meaning in the status line's words.
        readonly property string spokenName: navItem.pending
            ? I18n.format("%1: changes waiting", [navItem.modelData.label]) : navItem.modelData.label
        Accessible.name: navItem.spokenName
        Accessible.selected: navItem.current
        Accessible.onPressAction: {
            navState.pulseCenter();
            Settings.selectPage(navItem.modelData.id);
        }
        // A long translation and the meaning of the pending dot stay available.
        SettingsTooltip {
            visible: (navLabel.truncated || navItem.pending) && (navMouse.containsMouse
                || Theme.focusWidth(navItem.activeFocus) > 0)
            text: navItem.spokenName
            x: parent.width + Theme.scaled(6)
            y: (parent.height - height) / 2
        }

        Keys.onPressed: event => {
            // Alt+Left is Back, which the window handles.
            if (event.modifiers & Qt.AltModifier) {
                event.accepted = false;
            } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Left) {
                root.selectOffset(-1); event.accepted = true;
            } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Right) {
                root.selectOffset(1); event.accepted = true;
            } else if (event.key === Qt.Key_Home) {
                root.selectVisible(0); event.accepted = true;
            } else if (event.key === Qt.Key_End) {
                root.selectVisible(root.navItems.length - 1); event.accepted = true;
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                    || event.key === Qt.Key_Space) {
                navState.pulseCenter();
                Settings.selectPage(modelData.id);
                event.accepted = true;
            }
        }

        // Hover and press only: keyboard focus is the ring, never a fill.
        StateLayer {
            id: navState
            anchors.fill: parent
            radius: parent.radius
            hovered: navMouse.containsMouse
            pressed: navMouse.pressed
            tint: navItem.current ? Theme.accent : Theme.textHi
            pressPoint: Qt.point(navMouse.mouseX, navMouse.mouseY)
        }

        Rectangle {
            visible: !root.unified && navItem.current && Theme.glassActive
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.cardSheenTop }
                GradientStop { position: 0.6; color: "transparent" }
            }
        }

        Rectangle {
            visible: !root.unified && navItem.current
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.selectedEdgeWidth
            height: Math.max(Theme.scaled(12), parent.height - Theme.scaled(14))
            radius: width / 2
            color: Theme.selectedMark
        }

        PageIcon {
            id: navIcon
            anchors.left: parent.left
            anchors.leftMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            pageId: navItem.modelData.id
            outlineOnly: root.unified
            outlineInk: navItem.current ? Island.appInk : Theme.textMid
            glyph: navItem.modelData.glyph
        }

        Text {
            id: navLabel
            anchors.left: navIcon.right
            anchors.leftMargin: 9
            anchors.right: pendingDot.visible ? pendingDot.left : parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            text: navItem.modelData.label
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.navigation
            font.weight: navItem.current ? Theme.weightSemibold : Theme.weightMedium
            color: navItem.current ? Island.appInk : root.unified ? Theme.textMid : Theme.textHi
            elide: Text.ElideRight
        }

        Rectangle {
            id: pendingDot
            visible: navItem.pending
            x: parent.width - width - 10
            y: (parent.height - height) / 2
            width: 7
            height: 7
            radius: 3.5
            color: Theme.accent
        }

        MouseArea {
            id: navMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onContainsMouseChanged: root.point(root.placeOf(navItem.modelData.id), containsMouse)
            onClicked: {
                navItem.forceActiveFocus();
                Settings.selectPage(navItem.modelData.id);
            }
        }
    }

    component NavGroup: Column {
        id: navGroup
        required property string modelData
        required property int index
        width: navColumn.width
        spacing: 1

        function itemFor(id) {
            for (let i = 0; i < pageRepeater.count; i++) {
                const item = pageRepeater.itemAt(i) as NavItem;
                if (item && item.modelData.id === id)
                    return item;
            }
            return null;
        }

        GroupLabel {
            text: I18n.tr(navGroup.modelData)
        }

        Repeater {
            id: pageRepeater
            model: root.navItems.filter(item => item.group === navGroup.modelData)
            delegate: NavItem {}
        }
    }

    component GroupLabel: Item {
        property alias text: labelText.text
        width: navColumn.width
        height: visible ? Theme.sectionHeaderHeight + Theme.scaled(4) : 0

        Text {
            id: labelText
            anchors.left: parent.left
            anchors.leftMargin: 8
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 3
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.section
            font.weight: Theme.weightSemibold
            font.letterSpacing: 0.1
            color: Theme.textFaint
        }
    }

    component CloseAction: SettingsAction {
        compact: true
        text: I18n.tr("Close")
        glyph: "close"
        onTriggered: Settings.closePanel()
    }

    // ---- rail ------------------------------------------------------------
    Item {
        id: rail
        width: root.compactNav || root.unified ? parent.width : root.navWidth
        height: root.compactNav ? root.stripHeight : parent.height

        Rectangle {
            anchors.fill: parent
            visible: !Island.styled
            color: Theme.glassActive ? Theme.surfaceStrong : Theme.popBg
        }
        MouseArea {
            width: parent.width
            height: root.unified ? root.stripHeight : root.headerHeight
            cursorShape: Qt.SizeAllCursor
            onPressed: root.moveRequested()
        }
        Row {
            id: brand
            x: root.gutter
            height: root.compactNav || root.unified ? root.stripHeight : root.headerHeight
            spacing: Theme.iconTextSpacing
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.scaled(24, Theme.typeScale)
                height: width
                color: root.unified && Theme.dark ? "transparent" : Theme.darkBackground
                radius: Theme.scaled(7)
                BrandIcon {
                    anchors.centerIn: parent
                    width: parent.width * 0.83
                    height: width
                    name: "cybexos"
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: !root.compactNav || rail.width > Theme.scaled(365, Theme.typeScale)
                text: I18n.tr("Settings")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.title
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }
        }

        CloseAction {
            visible: root.unified
            anchors.right: parent.right
            anchors.rightMargin: root.gutter
            anchors.verticalCenter: brand.verticalCenter
        }

        Rectangle {
            id: searchBox
            readonly property int ringWidth: Theme.focusWidth(activeFocus)
            objectName: "settingsSearch"
            x: root.unified ? (parent.width - width) / 2
                : root.compactNav ? parent.width - width - root.gutter : root.gutter * 0.75
            y: root.compactNav || root.unified ? (root.stripHeight - height) / 2 : root.headerHeight
            width: root.unified ? Math.min(parent.width * 0.36, Theme.scaled(310, Theme.typeScale))
                : root.compactNav ? Math.max(0, Math.min(Theme.scaled(270, Theme.typeScale),
                parent.width - brand.x - brand.width - root.gutter * 2)) : root.navWidth - root.gutter * 1.5
            height: Math.max(Theme.settingsControlHeight, Theme.scaled(29, Theme.typeScale))
            radius: Island.styled ? Theme.scaled(12) : Theme.chipRadius
            color: searchMouse.containsMouse ? Theme.chipHover : Island.styled ? Theme.chip : Theme.menuBg
            border.width: ringWidth > 0 ? ringWidth : Theme.cardEdgeWidth
            border.color: ringWidth > 0 ? Theme.focusRing : Theme.cardEdge
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: I18n.tr("Search settings")
            Accessible.onPressAction: root.openPalette("")
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    root.openPalette("");
                    event.accepted = true;
                } else if (event.text.length === 1 && event.text.trim() !== ""
                        && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier))) {
                    // Typing on the focused field starts the search with it.
                    root.openPalette(event.text);
                    event.accepted = true;
                }
            }

            Sym {
                id: searchGlyph
                anchors.left: parent.left
                anchors.leftMargin: 9
                width: implicitWidth
                horizontalAlignment: Text.AlignHCenter
                anchors.verticalCenter: parent.verticalCenter
                name: "search"
                size: Theme.iconSmall
                color: Theme.textFaint
            }
            Text {
                anchors.left: searchGlyph.right
                anchors.right: keyHint.left
                anchors.rightMargin: Theme.iconTextSpacing
                elide: Text.ElideRight
                anchors.leftMargin: 7
                anchors.verticalCenter: parent.verticalCenter
                text: root.searchHintShown ? I18n.tr("Press / to search pages") : I18n.tr("Search settings")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.control
                color: Theme.textFaint
            }
            Rectangle {
                id: keyHint
                visible: !root.searchHintShown
                anchors.right: parent.right
                anchors.rightMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                width: hintText.implicitWidth + 10
                height: 16
                radius: 4
                color: "transparent"
                border.width: 1
                border.color: Theme.hairline

                Text {
                    id: hintText
                    anchors.centerIn: parent
                    text: "/"
                    font.family: Theme.fontMono
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightSemibold
                    color: Theme.textFaint
                }
            }
            MouseArea {
                id: searchMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.IBeamCursor
                onClicked: root.openPalette("")
            }
            // Preserve the key hint when the label is truncated.
            SettingsTooltip {
                visible: root.compactNav && (searchMouse.containsMouse
                    || Theme.focusWidth(searchBox.activeFocus) > 0)
                text: I18n.tr("Search settings (/)")
                x: parent.width + Theme.scaled(6)
                y: (parent.height - height) / 2
            }
        }

        Flickable {
            id: navFlick
            interactive: contentHeight > height
            visible: !root.compactNav
            y: root.unified ? root.stripHeight + Theme.scaled(10) : searchBox.y + searchBox.height + Theme.scaled(8)
            width: root.navWidth
            height: Math.max(0, parent.height - y)
            contentHeight: navColumn.height + root.gutter
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            function revealSelection() {
                if (!visible)
                    return;
                const current = root.navDelegate(Settings.page);
                if (current)
                    revealItem(current);
            }
            onVisibleChanged: Qt.callLater(revealSelection)
            onHeightChanged: Qt.callLater(revealSelection)
            function revealItem(item) {
                const top = item.mapToItem(navColumn, 0, 0).y + navColumn.y;
                if (top < contentY)
                    contentY = Math.max(0, top - root.gutter / 2);
                else if (top + item.height > contentY + height)
                    contentY = Math.min(contentHeight - height, top + item.height - height + root.gutter / 2);
            }

            Column {
                id: navColumn
                x: root.gutter / 2
                y: Theme.scaled(2)
                width: root.navWidth - root.gutter
                spacing: 1

                // Groups follow what the person is doing — personalizing the
                // desktop, a device, the system — not where a value happens
                // to be stored. Home stands above them.
                NavItem {
                    id: homeItem
                    modelData: Settings.pages[0]
                    index: 0
                }

                Repeater {
                    id: navGroups
                    model: Settings.pageGroups

                    delegate: NavGroup {}
                }
            }
        }
        ScrollChrome {
            anchors.fill: navFlick
            target: navFlick
            visible: navFlick.visible && overflow
            edgeColor: root.unified ? Island.appSurface : Theme.glassActive ? Theme.surfaceStrong : Theme.popBg
            thumbColor: Theme.textLow
            fadeSize: Theme.scaled(14)
        }
    }

    Rectangle {
        visible: !root.compactNav
        x: root.navWidth
        y: root.stripHeight
        width: 1
        height: parent.height - y
        color: Theme.hairlineSoft
    }

    // The Island uses one continuous sheet behind the rail and page.
    Rectangle {
        visible: !Island.styled
        x: root.paneLeft
        y: root.stripHeight
        width: parent.width - x
        height: parent.height - y
        color: Theme.appSurface
    }

    // ---- page ------------------------------------------------------------
    Item {
        id: body
        x: root.paneLeft
        y: root.stripHeight + root.headerHeight + 1
        width: parent.width - x
        height: parent.height - y

        // A tabbed page's views, on the content column's own edges. They come
        // and go with the page on show, not with the one that is still being
        // made.
        SettingsTabs {
            id: pageTabs
            readonly property bool ahead: root.front.page !== Settings.page
            readonly property int columnWidth: Math.min(Theme.scaled(640, Theme.typeScale),
                Math.max(0, pageArea.width - 8))
            visible: tabs.length > 0
            x: pageArea.x + Math.max(0, Math.floor((pageArea.width - 8 - columnWidth) / 2))
            y: root.hasShortcuts(root.front.page) ? 0 : root.gutter - Theme.scaled(6)
            width: columnWidth
            height: visible ? implicitHeight : 0
            readonly property bool linked: root.hasShortcuts(root.front.page)
            tabs: linked ? root.shortcuts : Settings.tabsOf(root.front.page)
            current: linked ? root.front.page : ahead ? root.front.tab : root.currentTab ? root.currentTab.id : ""
            onPicked: id => {
                if (linked) {
                    Settings.selectPage(id);
                } else {
                    Settings.setTab(Settings.page, id);
                }
            }
            onPointed: (id, inside) => root.point(linked ? root.placeOf(id) : root.placeOf(Settings.page, id), inside)
        }

        SequentialAnimation {
            id: tabsEnter
            PropertyAction { target: pageTabs; property: "opacity"; value: 0 }
            PauseAnimation { duration: Theme.pageLeaveDuration }
            OpacityAnimator {
                target: pageTabs
                from: 0
                to: 1
                duration: Theme.popoutContentFadeDuration
                easing.type: Easing.OutCubic
            }
        }

        component PageSlot: Loader {
            id: slot

            // "page/tab", or "" when it stands empty.
            property string place: ""
            readonly property string page: place.split("/")[0]
            readonly property string tab: place.split("/")[1] || ""
            property bool leaving: false
            // Still sliding in: what it holds isn't where it will be.
            readonly property bool arriving: enterMotion.running

            function take(next) {
                goodbye.stop();
                leaveMotion.settle();
                place = next;
            }

            function clear() {
                take("");
            }

            function enter(way) {
                goodbye.stop();
                leaveMotion.settle();
                enterMotion.play(way);
            }

            function leave(way) {
                enterMotion.stop();
                leaving = way !== 0;
                leaveMotion.play(way);
                goodbye.restart();
            }

            objectName: root.front === slot && place === root.place ? "settingsPageLoader" : ""
            // Incubate pages asynchronously so switching to heavy pages such as
            // Shortcuts or Wallpaper never blocks the GUI thread; hidden Home
            // prewarm already loads HomePage before the first open.
            asynchronous: true
            // The window outlives every close, and a page such as the
            // wallpaper grid holds thumbnails and models while it exists. Keep
            // it briefly so a quick reopen is instant, then release it;
            // Settings.page reopens the same page.
            active: place !== "" && (Settings.panelOpen || pageRelease.running || (page === "home" && root.homeWarm))
            // Under its own tabs, also while the next page has none.
            y: root.hasShortcuts(page) || Settings.tabsOf(page).length > 0
                ? pageTabs.y + pageTabs.implicitHeight + Theme.scaled(12) - pageArea.y : 0
            width: parent.width
            height: parent.height - y
            // Out of sight a page keeps still: what it watches or measures it
            // does only while it is visible.
            visible: root.front === slot || leaving
            // One that can't be made shows nothing, as an empty page does; the
            // page before it would only seem to be it.
            onStatusChanged: if (status === Loader.Error && root.front !== slot && root.turning) root.turn()
            onLoaded: {
                if (root.front !== slot) {
                    if (root.turning)
                        root.turn();
                } else {
                    enter(root.pageWay);
                    root.pageWay = 0;
                }
            }

            PageEnter { id: enterMotion; page: slot }
            PageLeave { id: leaveMotion; page: slot; onLeft: slot.leaving = false }
            // Taking a page apart costs a moment too: not while the next one
            // is still sliding in.
            Timer {
                id: goodbye
                interval: Theme.slow
                onTriggered: if (root.front !== slot && !root.turning) slot.clear()
            }

            sourceComponent: {
                switch (page) {
                case "home": return homePage;
                case "wallpaper": return wallpaperPage;
                case "bar": return barPage;
                case "control": return controlPage;
                case "workspaces": return workspacesPage;
                case "notifications": return notificationsPage;
                case "plugins": return pluginsPage;
                case "displays": return displaysPage;
                case "sound": return soundPage;
                case "network": return networkPage;
                case "touchpad": return touchpadPage;
                case "keyboard": return tab === "shortcuts" ? shortcutsPage : keyboardPage;
                case "power": return powerPage;
                case "security": return securityPage;
                case "accounts": return accountsPage;
                case "assistant": return tab === "dictation" ? dictationPage : assistantPage;
                case "applications": return applicationsPage;
                case "region": return regionPage;
                case "backup": return tab === "storage" ? storagePage : tab === "recovery" ? recoveryPage : backupPage;
                default: return appearancePage;
                }
            }
        }

        Item {
            id: pageArea
            x: root.gutter
            y: root.gutter
            width: parent.width - root.gutter * 2
            height: parent.height - y - root.gutter

            PageSlot { id: slotA; focus: true }
            PageSlot { id: slotB }

            // A page on its way out takes no click. It isn't disabled: its
            // buttons would turn grey for the moment it is still there.
            MouseArea {
                anchors.fill: parent
                z: 1
                visible: root.turning || slotA.leaving || slotB.leaving
                hoverEnabled: true
                acceptedButtons: Qt.AllButtons
                onWheel: wheel => wheel.accepted = true
            }
        }

        Component { id: homePage; HomePage {} }
        Component { id: appearancePage; AppearancePage { compactLayout: root.compactNav } }
        Component { id: wallpaperPage; WallpaperPage {} }
        // The Bar page is the widget editor with the bar's own layout,
        // background and behavior beneath it; the drag and the widget
        // dialog it hosts take part in the Escape chain above.
        Component {
            id: barPage
            ModulesPage {
                id: modulesContent
                onDragActiveChanged: root.moduleDragActive = modulesContent.dragActive
                onSubPageActiveChanged: root.moduleSubPageActive = modulesContent.subPageActive
                onSubPageTitleChanged: root.moduleSubPageTitle = modulesContent.subPageTitle
                Component.onCompleted: {
                    root.moduleDragActive = modulesContent.dragActive;
                    root.moduleSubPageActive = modulesContent.subPageActive;
                    root.moduleSubPageTitle = modulesContent.subPageTitle;
                }
                Component.onDestruction: {
                    root.moduleDragActive = false;
                    root.moduleSubPageActive = false;
                    root.moduleSubPageTitle = "";
                }
                Connections {
                    target: root
                    function onCancelModuleDrag() { modulesContent.cancelDrag(); }
                    function onCloseModuleSubPage() { modulesContent.closeSubPage(); }
                }
            }
        }
        Component { id: controlPage; DrawerPage {} }
        Component { id: workspacesPage; WorkspacesPage {} }
        Component { id: notificationsPage; NotificationsPage {} }
        Component { id: assistantPage; AssistantPage {} }
        Component { id: dictationPage; DictationPage {} }
        Component { id: pluginsPage; PluginsPage {} }
        Component { id: networkPage; NetworkPage {} }
        Component { id: soundPage; SoundPage {} }
        Component { id: displaysPage; DisplaysPage {} }
        Component { id: accountsPage; AccountsPage {} }
        Component { id: securityPage; SecurityPage {} }
        Component { id: touchpadPage; TouchpadPage {} }
        Component { id: keyboardPage; KeyboardPage {} }
        Component { id: shortcutsPage; ShortcutsPage {} }
        Component { id: powerPage; PowerPage {} }
        Component { id: applicationsPage; ApplicationsPage {} }
        Component { id: storagePage; StoragePage { section: "storage" } }
        Component { id: recoveryPage; StoragePage { section: "recovery" } }
        Component { id: regionPage; RegionPage {} }
        Component { id: backupPage; BackupPage {} }
    }

    // ---- header ----------------------------------------------------------
    // Declared after the page so the tab order runs search, rail, page, then
    // the header's actions and Close last. Resetting a page lives at the
    // page's foot (SettingsPage.pageReset), not up here beside Close, where
    // Tab then Enter used to reset the whole page.
    Item {
        id: header
        y: root.stripHeight
        x: root.paneLeft
        width: parent.width - x
        height: root.headerHeight

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.SizeAllCursor
            onPressed: root.moveRequested()
        }

        // Shown only while the trail has somewhere to go: a dimmed arrow on
        // the first page opened read as a way back to nowhere (2026-11-24
        // review). Its slot stays, so the title never shifts sideways.
        SettingsAction {
            id: backAction
            objectName: "settingsBack"
            x: root.gutter / 2
            anchors.verticalCenter: parent.verticalCenter
            visible: root.canGoBack
            compact: true
            glyph: "arrow_back"
            text: I18n.tr("Back")
            Accessible.name: I18n.tr("Back to the previous page")
            onTriggered: root.goBack()
        }

        Text {
            id: headerTitle
            anchors.left: backAction.right
            anchors.leftMargin: Theme.scaled(6)
            anchors.right: headerActions.left
            anchors.rightMargin: Theme.controlSpacing
            anchors.verticalCenter: parent.verticalCenter
            readonly property string subTitle: root.inDetail ? root.appearance.detailTitle
                : Settings.page === "bar" ? root.moduleSubPageTitle : ""
            text: subTitle === "" ? root.currentPage.label
                : root.compactNav ? subTitle : root.currentPage.label + "  ›  " + subTitle
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: root.unified ? Theme.typography.display : Theme.typography.heading
            font.weight: root.unified ? Theme.weightBold : Theme.weightSemibold
            color: Theme.textHi
        }

        Row {
            id: headerActions
            anchors.right: parent.right
            anchors.rightMargin: root.gutter / 2
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(8)

            Row {
                visible: root.statusShown
                anchors.verticalCenter: parent.verticalCenter
                spacing: 7
                Accessible.role: Settings.persistenceError
                    ? Accessible.AlertMessage : Accessible.StaticText
                Accessible.name: root.persistenceStatus

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 6; height: 6; radius: 3
                    color: Settings.undoAvailable ? Theme.accent
                        : Settings.persistenceError ? Theme.red
                        : Settings.savePending ? Theme.amber : Theme.connected
                }

                Text {
                    visible: !root.compactNav
                    anchors.verticalCenter: parent.verticalCenter
                    text: Settings.undoAvailable
                        ? (Settings.appliedValues ? I18n.format("%1 applied", [Settings.resetName(Settings.resetLabel)])
                            : I18n.format("%1 reset", [Settings.resetName(Settings.resetLabel)]))
                        : Settings.newerSchema ? I18n.tr("Newer settings file · not saving")
                        : Settings.loadError ? I18n.tr("Could not read settings")
                        : Settings.saveError ? I18n.tr("Could not save settings")
                        : Settings.savePending ? I18n.tr("Saving…")
                        : I18n.tr("Saved")
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Settings.persistenceError ? Theme.redText : Theme.textFaint
                    elide: Text.ElideRight
                }
            }

            SettingsAction {
                visible: Settings.undoAvailable
                anchors.verticalCenter: parent.verticalCenter
                compact: root.compactNav
                text: I18n.tr("Undo")
                glyph: "undo"
                Accessible.name: Settings.appliedValues
                    ? I18n.format("Undo %1 change", [Settings.resetName(Settings.resetLabel)])
                    : I18n.format("Undo %1 reset", [Settings.resetName(Settings.resetLabel)])
                onTriggered: Settings.undoReset()
            }

            SettingsAction {
                visible: Settings.persistenceError && !Settings.undoAvailable
                anchors.verticalCenter: parent.verticalCenter
                compact: root.compactNav
                text: I18n.tr("Retry")
                glyph: "refresh"
                Accessible.name: Settings.loadError
                    ? I18n.tr("Retry loading settings") : I18n.tr("Retry saving settings")
                onTriggered: Settings.retrySave()
            }

            SettingsAction {
                id: browseAction
                objectName: "settingsBrowse"
                anchors.verticalCenter: parent.verticalCenter
                visible: root.compactNav
                compact: root.width < Theme.scaled(490, Theme.typeScale)
                text: I18n.tr("All settings")
                glyph: "layout-grid"
                onTriggered: root.openPalette("")
            }

            // Home lists the same waiting changes under Needs attention, with
            // their action: one way to review them at a time (2026-11-24
            // review), so the chip steps back there.
            ChangesChip {
                id: changesChip
                anchors.verticalCenter: parent.verticalCenter
                compact: root.compactNav
                hidden: Settings.page === "home"
                onReviewRequested: root.openChanges()
            }

            CloseAction {
                visible: !root.unified
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    Rectangle {
        x: root.unified ? 0 : root.paneLeft
        y: root.unified ? root.stripHeight : root.stripHeight + root.headerHeight
        width: parent.width - x
        height: 1
        color: Theme.hairlineSoft
    }

    // ---- overlays --------------------------------------------------------
    // The ring on the row Ask Cybex was asked about (Show in Settings),
    // under the palette and the review sheet.
    SettingsGuide {
        objectName: "settingsGuide"
        view: root
    }

    // Above the guide, which comes back on top of the view when it leaves a
    // widget's dialog.
    ChangesSheet {
        id: changesSheet
        objectName: "changesSheet"
        anchors.fill: parent
        z: 1
    }

    AccountPicker {
        id: accountPicker
        objectName: "accountPicker"
        anchors.fill: parent
        onDismissed: {
            if (!Settings.panelOpen)
                return;
            const item = root.navDelegate(Settings.page);
            if (item)
                item.forceActiveFocus();
        }
    }

    SettingsPalette {
        id: palette
        objectName: "settingsPalette"
        anchors.fill: parent
        z: 1
        onFinished: {
            const item = root.navDelegate(Settings.page);
            if (item)
                item.forceActiveFocus();
        }
    }

    Item {
        width: 1
        height: 1
        opacity: 0
        Accessible.role: Accessible.AlertMessage
        Accessible.name: Settings.announcement
    }
}
