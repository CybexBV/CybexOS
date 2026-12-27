pragma ComponentBehavior: Bound
import QtQuick
import "Common"
import "Common/EmojiHelpers.js" as EmojiHelpers
import "Common/LauncherNavigation.js" as Navigation
import "Common/LauncherProviders.js" as ProviderHelpers
import "Common/Monogram.js" as Monogram
import "Popovers"

// The command palette: a large query field over the Apps · Files · Actions ·
// Clipboard · Emoji tabs, and one card width for everything under them. It
// opens on the apps themselves, ready to pick from; whatever is typed there is
// looked for everywhere. The best match is selected as you type, so Enter
// takes it at once, and Ctrl+K shows what else can be done with it.
// LauncherProviders owns routing, asynchronous work and activation; this
// permanently warm view renders the normalized rows and scrolls longer
// result sets in place.
Surface {
    id: root

    // One width, whatever is shown: the field never moves under the eye.
    implicitWidth: Theme.fitWidth(Theme.scaled(651, Theme.contentScale),
        availableWidth > 0 ? availableWidth : Theme.scaled(651, Theme.contentScale))
    // Hairlines and gaps are drawn by the sections themselves.
    spacing: 0
    padding: Theme.scaled(10)

    readonly property int searchHeight: Theme.scaled(41)
    readonly property int tabHeight: Theme.scaled(38)
    readonly property int footHeight: Theme.scaled(26)
    readonly property int rowHeight: Theme.scaled(43)
    readonly property int headingHeight: Theme.scaled(26)
    readonly property int resultIconSize: Theme.scaled(28)
    readonly property int listPad: Theme.scaled(6)
    // The tallest the results get before they scroll; less on a low screen.
    readonly property int bodyHeight: Math.min(Theme.scaled(396),
        availableHeight > 0 ? Math.max(rowHeight * 2, availableHeight - padding * 2 - tabHeight - searchHeight - footHeight)
            : Theme.scaled(396))
    // The window's fixed envelope (LauncherWindow.qml).
    readonly property int fullHeight: padding * 2 + tabHeight + searchHeight + bodyHeight + footHeight
    property int selected: 0
    readonly property string query: search.text
    readonly property bool inputActiveFocus: search.activeFocus || menu.open
    readonly property var provider: LauncherProviders.activeProvider
    readonly property string mode: LauncherProviders.mode
    readonly property string term: LauncherProviders.term
    readonly property var rows: LauncherProviders.rows
    readonly property var tabs: LauncherProviders.tabProviders
    readonly property var pendingAction: LauncherProviders.pendingAction
    readonly property bool argumentMode: LauncherProviders.argumentMode
    readonly property var selectedRow: rows[selected] || null
    // The apps to pick from, and the emoji, are grids; the rest is a list,
    // with what is selected shown beside it where that says more than a line.
    // The rows themselves say which it is, so the two can't disagree while a
    // tab changes.
    readonly property string rowKind: rows.length > 0 ? rows[0].kind : ""
    readonly property bool appGrid: rowKind === "app" && rows === LauncherProviders.homeRows
    readonly property bool emojiGrid: rowKind === "emoji"
    readonly property bool grid: appGrid || emojiGrid
    readonly property bool split: rowKind === "file" || rowKind === "clipboard" || rowKind === "window"
    // Nothing matched: Ask Cybex comes first, with the other places to look.
    readonly property bool asking: rows.length > 0 && rows[0].kind === "ask"
    readonly property string searchPlaceholder: argumentMode
        ? (pendingAction.argument ? I18n.tr(pendingAction.argument.placeholder) : I18n.tr("Search web apps"))
        : ({
            files: I18n.tr("Search files by name"),
            emoji: I18n.tr("Search emoji by name or meaning"),
            clipboard: I18n.tr("Search what you copied"),
            actions: I18n.tr("Search actions")
        })[provider.id] || I18n.tr("Search apps, settings and actions, or ask…")
    // What Enter does to the selected row, for the footer's key hint.
    readonly property string enterHint: {
        const row = root.selectedRow;
        if (root.argumentMode)
            return I18n.tr("Confirm");
        if (!row)
            return I18n.tr("Open");
        if (row.kind === "ask")
            return I18n.tr("Ask");
        if (row.kind === "file-search")
            return I18n.tr("Search");
        if (row.kind === "app")
            return LauncherProviders.windowOf(row) !== "" ? I18n.tr("Switch") : I18n.tr("Open");
        if (row.kind === "action")
            return ProviderHelpers.actionOpens(row.action) ? I18n.tr("Open") : I18n.tr("Run");
        return ({
            Open: I18n.tr("Open"), Run: I18n.tr("Run"), Copy: I18n.tr("Copy"),
            Search: I18n.tr("Search"), Switch: I18n.tr("Switch"), Paste: I18n.tr("Paste")
        })[ProviderHelpers.enterLabel(row.providerId)] || I18n.tr("Open");
    }
    // A group's heading stands over its first row. A sum's answer and the
    // question for Ask Cybex are the whole answer, so they stand larger than
    // a line in a list.
    function headingAt(index): string {
        const row = rows[index];
        const before = index > 0 ? rows[index - 1] : null;
        return row && row.section && (!before || before.section !== row.section)
            ? LauncherProviders.sectionTitle(row) : "";
    }

    function lineHeightOf(row): int {
        return row.kind === "sum" ? Theme.scaled(74)
            : row.kind === "ask" && !row.small ? Theme.scaled(66) : rowHeight;
    }

    // Counted rather than read from the list, which only guesses the height
    // of rows it hasn't made: the card would shrink and grow on its way.
    readonly property int listHeight: grid || split ? 0
        : rows.reduce((sum, row, index) => sum + lineHeightOf(row) + (headingAt(index) !== "" ? headingHeight : 0), 0)

    // How much there is, at the right of the tabs.
    readonly property string summary: {
        const count = root.rows.filter(row => ["file-search", "ask", "web", "sum", "sum-copy"].indexOf(row.kind) === -1).length;
        if (root.argumentMode || root.mode !== "" && root.provider.id !== "files" && root.provider.id !== "windows")
            return "";
        if (LauncherProviders.busy)
            return I18n.tr("Searching…");
        if (root.appGrid)
            return I18n.format(LauncherProviders.appIndex.length === 1 ? "%1 app" : "%1 apps", [LauncherProviders.appIndex.length]);
        if (root.provider.id === "emoji" && root.term === "" || root.asking || count === 0)
            return "";
        if (root.provider.id === "apps" && root.rows[0].section === "closest")
            return "";
        if (root.term === "" && root.provider.id === "actions")
            return I18n.format("%1 actions", [count]);
        if (root.term === "" && root.provider.id === "clipboard")
            return I18n.format("%1 copied", [count]);
        return I18n.format(count === 1 ? "%1 result" : "%1 results", [count]);
    }

    // The live shortcut keys and the default apps are read once while the
    // launcher is open, the way the welcome guide reads its keycaps.
    Claim {
        active: Launcher.open && !Keybindings.loaded
        onClaimed: Keybindings.refresh()
    }

    Claim {
        active: Launcher.open && !DefaultApplications.loaded
        onClaimed: DefaultApplications.refresh()
    }

    // The view is permanently warm. Reset synchronously on open and ask for
    // focus both now and on the next event-loop turn: the second request
    // covers the layer-surface mapping without clearing any text typed in the
    // meantime.
    function focusInput(): void {
        search.forceActiveFocus();
    }

    function prepareOpen(): void {
        LauncherProviders.selectedProviderId = Launcher.openRequest.tab;
        LauncherProviders.resetPending();
        search.text = Launcher.openRequest.query;
        selected = 0;
        focusInput();
        menu.hide();
        gate.reset();
        toStart();
        Qt.callLater(() => {
            if (Launcher.open)
                root.focusInput();
        });
    }

    function toStart(): void {
        resultList.positionViewAtBeginning();
        appTiles.toStart();
        if (emojiPage.item)
            (emojiPage.item as EmojiPage).toStart();
    }

    // A closed launcher shows nothing, but its query and tab still drive
    // LauncherProviders: a `$` query kept the hidden list rebuilding on every
    // window title and focus change, and the History tab re-read cliphist on
    // every copy. Every open resets to Apps anyway, so the window drops both
    // as soon as its fade-out has unmapped it.
    function resetForClose(): void {
        LauncherProviders.selectedProviderId = "apps";
        search.text = "";
        LauncherProviders.resetPending();
        menu.hide();
        selected = 0;
    }

    Component.onCompleted: {
        if (Launcher.open)
            prepareOpen();
    }

    Connections {
        target: Launcher

        function onOpenChanged() {
            if (Launcher.open)
                root.prepareOpen();
        }

        function onTargetRequested() {
            search.text = "";
            root.selectTab(Launcher.openRequest.tab);
            search.text = Launcher.openRequest.query;
            search.cursorPosition = search.text.length;
        }
    }

    // A prompt opening or closing replaces the field's text: empty for the
    // new prompt, the earlier query when backing out of one.
    Connections {
        target: LauncherProviders

        function onInputReplaced(text) {
            search.text = text;
            search.cursorPosition = search.text.length;
            root.selected = 0;
            root.toStart();
            root.focusInput();
        }

        function onTabRequested(tab) {
            root.selectTab(tab);
        }
    }

    onRowsChanged: {
        selected = Navigation.clampSelection(selected, rows.length);
        Qt.callLater(() => root.revealSelection());
    }
    onSelectedChanged: revealSelection()
    onQueryChanged: {
        selected = 0;
        LauncherProviders.query = query;
        Qt.callLater(() => root.toStart());
    }

    // The icon of a row, in the launcher's surface; null for one out of view.
    function originOf(row): var {
        const at = rows.indexOf(row);
        if (at === -1 || !Launcher.screen)
            return null;
        let icon = null;
        if (appGrid) {
            const tile = appTiles.tileAt(at);
            icon = tile ? tile.icon : null;
        } else {
            const item = resultList.itemAtIndex(at) as ResultRow;
            icon = item ? item.icon : null;
        }
        if (!icon)
            return null;
        const middle = icon.mapToItem(null, icon.width / 2, icon.height / 2);
        return { layer: "qs-launcher", output: Launcher.screen.name, x: middle.x, y: middle.y, size: icon.width };
    }

    function activate(row, copyOnly): void {
        LauncherProviders.activate(row, copyOnly === true, originOf(row));
    }

    // Another tab looks for the same words. Leaving a prompt leaves its text
    // behind, and a typed prefix gives way to the tab that was chosen.
    function selectTab(providerId): void {
        const words = argumentMode ? "" : term;
        LauncherProviders.selectedProviderId = providerId;
        search.text = words;
        LauncherProviders.resetPending();
        selected = 0;
        menu.hide();
        toStart();
        focusInput();
    }

    function cycleTab(offset): void {
        let current = 0;
        const selectedId = root.tabs.some(tab => tab.id === root.provider.id)
            ? root.provider.id : LauncherProviders.selectedProviderId;
        for (let i = 0; i < root.tabs.length; ++i) {
            if (root.tabs[i].id === selectedId) {
                current = i;
                break;
            }
        }
        const next = (current + offset + root.tabs.length) % root.tabs.length;
        root.selectTab(root.tabs[next].id);
    }

    function wrapSelection(offset): void {
        selected = Navigation.wrapSelection(selected, rows.length, offset);
    }

    function pageSelection(offset): void {
        selected = grid ? Navigation.moveInTiles(tileLines(), selected, 0, offset > 0 ? 3 : -3)
            : Navigation.pageSelection(selected, rows.length, offset);
    }

    function tileLines(): var {
        return appGrid ? appTiles.lines : emojiPage.item ? (emojiPage.item as EmojiPage).lines : [];
    }

    function moveInGrid(across, down): void {
        selected = Navigation.moveInTiles(tileLines(), selected, across, down);
    }

    // The grids bring their own selection into view.
    function revealSelection(): void {
        if (grid)
            return;
        if (selected === 0)
            resultList.positionViewAtBeginning();
        else
            resultList.positionViewAtIndex(selected, ListView.Contain);
    }

    // ---- The menu (Ctrl+K, a right click, the footer's button) ------------
    function openMenu(): void {
        const row = selectedRow;
        const entries = LauncherProviders.menuFor(row);
        if (entries.length === 0)
            return;
        menu.row = row;
        menu.title = row.title;
        menu.glyph = row.glyph || "bolt";
        menu.entries = entries;
        menu.show();
    }

    // A menu entry, from the menu itself or by its own keys.
    function runEntry(id): bool {
        const entry = LauncherProviders.menuFor(selectedRow).find(one => one.id === id);
        if (!entry)
            return false;
        perform(selectedRow, entry);
        return true;
    }

    function perform(row, entry): void {
        if (entry.id === "enter")
            activate(row, false);
        else if (entry.id === "new-window" || entry.id === "copy")
            activate(row, true);
        else if (entry.id === "read-text")
            previewPane.runImageOcr();
        else
            LauncherProviders.runMenu(row, entry);
    }

    // Shared by the TextInput and by LauncherWindow's one-frame focus-race
    // fallback. Enter is intentionally handled regardless of modifiers, so
    // it can launch the selected first row even if Super has not yet lifted.
    function handleCommandKey(event): bool {
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0;
        if (menu.open)
            return menu.handleKey(event);
        if (event.key === Qt.Key_Escape && argumentMode) {
            // Backs out of a prompt to the list it came from.
            LauncherProviders.cancelPending();
        } else if (event.key === Qt.Key_Escape) {
            if (query !== "") {
                search.text = "";
                selected = 0;
            } else if (provider.id !== "apps" && provider.id !== Launcher.openRequest.tab) {
                // Back to where it opened, from a tab someone went to.
                selectTab(Launcher.openRequest.tab);
            } else {
                Launcher.close();
            }
        } else if (ctrl && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
            cycleTab((event.key === Qt.Key_Backtab || shift) ? -1 : 1);
        } else if (ctrl && event.key === Qt.Key_K) {
            openMenu();
        } else if (ctrl && event.key === Qt.Key_Z && query === "") {
            return LauncherProviders.undoRemove();
        } else if (ctrl && event.key === Qt.Key_P) {
            return runEntry("pin") || runEntry("keep");
        } else if (ctrl && event.key === Qt.Key_O) {
            return runEntry("show-in-files") || runEntry("open-link") || runEntry("read-text");
        } else if (ctrl && shift && event.key === Qt.Key_C) {
            return runEntry("copy-path");
        } else if (ctrl && event.key === Qt.Key_T && emojiGrid) {
            LauncherProviders.nextTone();
        } else if (grid && !ctrl && (event.key === Qt.Key_Up || event.key === Qt.Key_Down)) {
            moveInGrid(0, event.key === Qt.Key_Down ? 1 : -1);
        } else if (grid && !ctrl && !shift && (event.key === Qt.Key_Left || event.key === Qt.Key_Right)
                && (query === "" || event.key === Qt.Key_Right && search.cursorPosition === query.length
                    || event.key === Qt.Key_Left && selected > 0)) {
            // In a grid the arrows walk the tiles. While something is typed
            // the first tile gives Left back to the text.
            moveInGrid(event.key === Qt.Key_Right ? 1 : -1, 0);
        } else if ((query !== "" || argumentMode)
                && (event.key === Qt.Key_Left || event.key === Qt.Key_Right
                    || event.key === Qt.Key_Home || event.key === Qt.Key_End)) {
            // Let TextInput handle caret, word and selection movement.
            return false;
        } else if (event.key === Qt.Key_Left) {
            cycleTab(-1);
        } else if (event.key === Qt.Key_Right) {
            cycleTab(1);
        } else if (event.modifiers & Qt.AltModifier && event.key >= Qt.Key_1 && event.key <= Qt.Key_8) {
            activate(rows[event.key - Qt.Key_1]);
        } else if (shift && event.key === Qt.Key_Delete
                && LauncherProviders.canRemove(rows[selected])) {
            LauncherProviders.remove(rows[selected]);
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            // Shift+Enter copies a clipboard entry or emoji without pasting,
            // and opens a new window of an app that is open already.
            if (provider.id === "files" && LauncherProviders.fileLoading)
                LauncherProviders.openFirstFile();
            else
                activate(rows[selected], shift);
        } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
            wrapSelection(1);
        } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) {
            wrapSelection(-1);
        } else if (event.key === Qt.Key_PageDown) {
            pageSelection(6);
        } else if (event.key === Qt.Key_PageUp) {
            pageSelection(-6);
        } else if (event.key === Qt.Key_Home) {
            selected = 0;
        } else if (event.key === Qt.Key_End) {
            selected = Math.max(0, rows.length - 1);
        } else {
            return false;
        }
        return true;
    }

    function handleEarlyKey(event): bool {
        if (handleCommandKey(event))
            return true;
        const commandModifiers = Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier;
        if (event.text === "" || event.modifiers & commandModifiers)
            return false;
        focusInput();
        search.insert(search.cursorPosition, event.text);
        return true;
    }

    function esc(value) {
        return (value || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }

    function highlight(value) {
        if (term === "")
            return esc(value);
        const index = (value || "").toLowerCase().indexOf(term.toLowerCase());
        if (index < 0)
            return esc(value);
        return esc(value.slice(0, index))
            + `<font color="${Theme.accentText}">` + esc(value.slice(index, index + term.length)) + "</font>"
            + esc(value.slice(index + term.length));
    }

    // The match highlight is the accent, and it shows on every row: the
    // selected row is a tint rather than an accent field, so there is
    // nothing for it to collide with.
    function titleFor(row) {
        if (!row)
            return "";
        return row.highlight === false ? esc(row.title) : highlight(row.title);
    }

    // ---- Query -----------------------------------------------------------
    // The field leads: the magnifier and a large query. A typed prefix (/ >
    // = @) or a prompt shows what the field now does instead of the
    // magnifier, and names it in a chip.
    Item {
        width: parent.width
        height: root.searchHeight

        Item {
            id: queryLine
            width: parent.width
            // Centred between the card's edge and the rule under the field.
            y: -root.padding / 2
            height: parent.height
        }

        Sym {
            id: searchGlyph
            x: Theme.scaled(6)
            anchors.verticalCenter: queryLine.verticalCenter
            name: root.argumentMode ? root.pendingAction.glyph
                : root.provider.id !== "apps" ? root.provider.glyph : "search"
            size: Theme.scaled(18)
            color: root.mode !== "" || root.argumentMode ? Theme.accentText : Theme.textDim
        }

        TextInput {
            id: search
            anchors.verticalCenter: queryLine.verticalCenter
            x: searchGlyph.x + searchGlyph.width + Theme.scaled(11)
            width: parent.width - x - Theme.scaled(8)
                - (modeChip.visible ? modeChip.width + Theme.scaled(8) : 0)
                - (clearButton.visible ? clearButton.width + Theme.scaled(8) : 0)
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.heading
            font.weight: Theme.weightRegular
            color: Theme.textHi
            selectionColor: Theme.accentSoft
            selectedTextColor: Theme.textHi
            clip: true
            focus: Launcher.open
            Accessible.role: Accessible.EditableText
            Accessible.name: root.searchPlaceholder

            Text {
                visible: search.text === ""
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                text: root.searchPlaceholder
                font: search.font
                color: Theme.textDim
                elide: Text.ElideRight
            }

            Keys.onPressed: event => event.accepted = root.handleCommandKey(event)
        }

        // A typed utility prefix temporarily overrides the selected tab, and
        // a prompt names the action it collects a value for. Clicking the
        // chip removes the prefix, or backs out of the prompt.
        Rectangle {
            id: modeChip
            visible: root.mode !== "" || root.argumentMode
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(4)
            anchors.verticalCenter: queryLine.verticalCenter
            width: modeLabel.implicitWidth + Theme.scaled(18)
            height: Theme.scaled(20)
            radius: Theme.pillRadius
            color: modeMouse.containsMouse ? Theme.hoverFillStrong : Theme.chipHover

            Text {
                id: modeLabel
                anchors.centerIn: parent
                text: root.argumentMode
                    ? (root.pendingAction.argument ? I18n.tr(root.pendingAction.argument.label) : I18n.tr("REMOVE"))
                    : root.mode !== "" ? I18n.tr(root.provider.label) : ""
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                font.weight: Theme.weightMedium
                font.letterSpacing: 0.5
                color: Theme.textHi
            }

            MouseArea {
                id: modeMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (!LauncherProviders.cancelPending())
                        search.text = root.term;
                }
            }
        }

        // Clears the text, as Esc does.
        Rectangle {
            id: clearButton
            visible: root.query !== "" && !modeChip.visible
            anchors.right: parent.right
            anchors.verticalCenter: queryLine.verticalCenter
            width: Theme.scaled(26)
            height: width
            radius: Theme.chipRadius
            color: clearMouse.containsMouse ? Theme.chip : "transparent"
            Accessible.role: Accessible.Button
            Accessible.name: I18n.tr("Clear")
            Accessible.onPressAction: search.text = ""

            Sym {
                anchors.centerIn: parent
                name: "close"
                size: Theme.iconSmall
                color: clearMouse.containsMouse ? Theme.textHi : Theme.textDim
            }

            MouseArea {
                id: clearMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    search.text = "";
                    root.focusInput();
                }
            }
        }

        Rectangle {
            anchors.bottom: parent.bottom
            x: -root.padding
            width: parent.width + root.padding * 2
            height: 1
            color: Theme.hairlineSoft
        }
    }

    // ---- Provider tabs ---------------------------------------------------
    // One segmented track; a typed prefix lights the tab it belongs to.
    Item {
        width: parent.width
        height: root.tabHeight

        Rectangle {
            id: track
            x: Theme.scaled(2)
            anchors.verticalCenter: parent.verticalCenter
            width: tabRow.width + Theme.scaled(5)
            height: Theme.scaled(28)
            radius: Theme.scaled(9)
            color: Theme.tile

            Row {
                id: tabRow
                x: Theme.scaled(2.5)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.scaled(2)

                Repeater {
                    model: root.tabs

                    delegate: Rectangle {
                        id: providerTab

                        required property var modelData
                        readonly property bool active: root.provider.id === modelData.id
                        readonly property string label: I18n.tr(ProviderHelpers.TAB_LABELS[modelData.id])

                        width: tabLabel.implicitWidth + Theme.scaled(20)
                        height: Theme.scaled(23)
                        radius: Theme.scaled(6)
                        color: providerTab.active ? Theme.segmentSelected
                            : providerTabMouse.containsMouse ? Theme.chip : "transparent"
                        border.width: providerTab.active ? Theme.cardEdgeWidth : 0
                        border.color: Theme.cardEdge

                        Behavior on color {
                            ColorAnimation { duration: Theme.chipFadeDuration }
                        }

                        Text {
                            id: tabLabel
                            anchors.centerIn: parent
                            text: providerTab.label
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.secondary
                            font.weight: providerTab.active ? Theme.weightSemibold : Theme.weightMedium
                            color: providerTab.active || providerTabMouse.containsMouse ? Theme.textHi : Theme.textDim

                            Behavior on color {
                                ColorAnimation { duration: Theme.chipFadeDuration }
                            }
                        }

                        Accessible.role: Accessible.PageTab
                        Accessible.name: label
                        Accessible.selected: active
                        Accessible.onPressAction:
                            root.selectTab(providerTab.modelData.id)

                        MouseArea {
                            id: providerTabMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.selectTab(providerTab.modelData.id)
                        }
                    }
                }
            }
        }

        Text {
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(2)
            anchors.verticalCenter: parent.verticalCenter
            text: root.summary
            font.family: Theme.fontNumeric
            font.pixelSize: Theme.typography.metadata
            font.features: Theme.tabularNumberFeatures
            color: Theme.textDim
        }

        Rectangle {
            anchors.bottom: parent.bottom
            x: -root.padding
            width: parent.width + root.padding * 2
            height: 1
            color: Theme.hairlineSoft
        }
    }

    // ---- Results ---------------------------------------------------------
    Item {
        id: body
        width: parent.width
        // Room for the menu too, over a list that is shorter than it.
        height: Math.max(menu.open ? Math.min(root.bodyHeight, menu.needed) : 0,
            root.grid || root.split ? root.bodyHeight
            : root.rows.length > 0 ? Math.min(root.bodyHeight, root.listHeight + root.listPad * 2)
            : emptyState.height)

        // The apps, warm from the start: the first frame has them all.
        LauncherTiles {
            id: appTiles
            anchors.fill: parent
            anchors.topMargin: Theme.scaled(3)
            visible: root.appGrid
            live: Launcher.open && root.appGrid
            items: LauncherProviders.homeRows
            columns: 6
            selected: root.appGrid ? root.selected : 0
            heightOf: section => section === "frequent" ? Theme.scaled(90) : Theme.scaled(70)
            lineGap: Theme.scaled(4)
            headingOf: row => LauncherProviders.sectionTitle(row)
            noteOf: section => section === "frequent" ? "Alt+1–6" : "A–Z" // i18n: untranslated (key names)
            tile: Component { LauncherAppTile {} }
            onHovered: index => root.selected = index
            onPressed: (index, other) => root.activate(root.rows[index], other)
            onMenuAsked: index => {
                root.selected = index;
                root.openMenu();
            }
        }

        Loader {
            id: emojiPage
            anchors.fill: parent
            // Made when the Emoji tab is first shown, and kept.
            active: LauncherProviders.emojiRequested
            visible: root.emojiGrid

            sourceComponent: EmojiPage {}
        }

        Item {
            id: listViewport
            visible: !root.grid
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.topMargin: root.listPad
            anchors.bottom: parent.bottom
            width: root.split ? Theme.scaled(318) : parent.width

        // Spring-gliding frosted glass lens behind the selected result row when
        // Theme.opticalEffects is enabled (0 fps once settled). A held arrow key
        // sends it on before it has arrived, so it is quick and keeps its speed.
        Spring {
            id: lensY
            live: Theme.opticalEffects && Launcher.open
            length: Theme.quick
            to: glassLens.currentRow ? glassLens.currentRow.y + glassLens.currentRow.headingSpace : 0
        }
        Spring {
            id: lensHeight
            live: Theme.opticalEffects && Launcher.open
            length: Theme.brief
            to: glassLens.currentRow ? glassLens.currentRow.height - glassLens.currentRow.headingSpace : root.rowHeight
        }

        Rectangle {
            id: glassLens

            readonly property ResultRow currentRow: resultList.currentItem as ResultRow

            visible: !root.grid && root.rows.length > 0 && currentRow !== null
            z: -1
            width: resultList.width
            y: lensY.value - resultList.contentY
            height: lensHeight.value
            radius: Theme.rowRadius
            color: Theme.selectedFill
            border.width: 1
            border.color: Theme.accentAlpha(Theme.dark ? 0.40 : 0.34)

            // Delicate liquid-glass volume sheen across the gliding lens.
            Rectangle {
                visible: Theme.opticalEffects
                anchors.fill: parent
                radius: parent.radius
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Theme.cardSheenTop }
                    GradientStop { position: 0.6; color: "transparent" }
                }
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.selectedEdgeWidth
                height: Math.round(parent.height * 0.55)
                radius: width / 2
                color: Theme.selectedMark
            }
        }

        ListView {
            id: resultList
            anchors.fill: parent
            clip: true
            model: root.emojiGrid ? [] : root.rows
            // The grids draw their own; the emoji are thousands of rows.
            // Every key hands the list a new array; reusing the rows it
            // releases keeps a keystroke from building them all again.
            reuseItems: true
            currentIndex: root.selected
            highlightFollowsCurrentItem: false
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick

            delegate: ResultRow {}
        }

        LauncherPointerGate {
            id: gate
            frame: body
        }

        // The fade spans most of a row, so a list that goes on below reads
        // as going on rather than as a last row cut off at the edge.
        ScrollChrome {
            anchors.fill: parent
            target: resultList
            anchors.rightMargin: root.split ? 0 : -Theme.scaled(8)
            visible: !root.grid && overflow
            fadeSize: Math.round(root.rowHeight * 0.75)
        }
        }

        LauncherPreviewPane {
            id: previewPane
            visible: root.split
            active: root.split && Launcher.open
            row: root.split ? root.selectedRow : null
            dimmed: menu.open
            anchors.left: listViewport.right
            anchors.leftMargin: Theme.scaled(9)
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: root.listPad + Theme.scaled(2)
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.scaled(8)
            onAct: id => root.runEntry(id)
        }

        // ---- Empty state -------------------------------------------------
        Column {
            id: emptyState
            visible: root.rows.length === 0
            width: parent.width
            topPadding: Theme.scaled(26)
            bottomPadding: Theme.scaled(24)
            spacing: Theme.scaled(7)

            Sym {
                anchors.horizontalCenter: parent.horizontalCenter
                name: LauncherProviders.busy ? "progress_activity" : root.provider.id === "files" && root.term.length < 2
                    || root.argumentMode ? (root.argumentMode ? root.pendingAction.glyph : "folder") : "search_off"
                size: Theme.iconLarge + 2
                color: Theme.textDim
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width - Theme.scaled(40)
                horizontalAlignment: Text.AlignHCenter
                text: LauncherProviders.emptyText
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.weight: Theme.weightMedium
                color: LauncherProviders.error !== "" ? Theme.redText : Theme.textDim
                wrapMode: Text.Wrap
            }
        }

        LauncherMenu {
            id: menu

            property var row: null
            anchors.fill: parent
            z: 60
            onClosed: root.focusInput()
            onChosen: entry => root.perform(menu.row, entry)
        }
    }

    // ---- Key hints -------------------------------------------------------
    // How to move, what Enter does to the selected row, and the menu.
    Item {
        width: parent.width
        height: root.footHeight

        Rectangle {
            x: -root.padding
            width: parent.width + root.padding * 2
            height: 1
            color: Theme.hairlineSoft
        }

        Item {
            id: footLine
            width: parent.width
            // Centred between the rule and the card's edge.
            y: Math.round(root.padding / 2)
            height: parent.height
        }

        Row {
            x: Theme.scaled(2)
            anchors.verticalCenter: footLine.verticalCenter
            spacing: Theme.scaled(12)

            Hint {
                visible: !undo.visible
                keys: menu.open || !root.grid ? ["↑", "↓"] : ["←", "↑", "↓", "→"] // i18n: untranslated (key names)
                label: root.grid && !menu.open ? I18n.tr("Choose") : I18n.tr("Move")
            }

            Hint {
                visible: menu.open
                keys: ["Esc"] // i18n: untranslated (key name)
                label: I18n.tr("Back")
            }

            Hint {
                visible: !menu.open && !undo.visible && root.appGrid
                keys: ["Ctrl", "Tab"] // i18n: untranslated (key names)
                label: I18n.tr("Next tab")
            }

            Hint {
                visible: !menu.open && !undo.visible && root.selectedRow !== null
                    && (root.selectedRow.kind === "clipboard" || root.selectedRow.kind === "emoji")
                keys: ["Shift", "Enter"] // i18n: untranslated (key names)
                label: I18n.tr("Copy only")
            }

            Hint {
                visible: !menu.open && !root.appGrid && root.selectedRow !== null && root.selectedRow.kind === "app"
                    && LauncherProviders.windowOf(root.selectedRow) !== ""
                keys: ["Shift", "Enter"] // i18n: untranslated (key names)
                label: I18n.tr("New window")
            }

            Hint {
                visible: !menu.open && root.emojiGrid && root.selectedRow !== null && root.selectedRow.toned !== ""
                keys: ["Ctrl", "T"] // i18n: untranslated (key names)
                label: I18n.tr("Skin tone")
            }

            // A removed clipboard entry can come back for a moment.
            Hint {
                id: undo
                visible: LauncherProviders.removing !== "" && root.provider.id === "clipboard" && !menu.open
                keys: ["Ctrl", "Z"] // i18n: untranslated (key names)
                label: I18n.tr("Removed. Undo")
                strong: true
                onPressed: LauncherProviders.undoRemove()
            }
        }

        Row {
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(2)
            anchors.verticalCenter: footLine.verticalCenter
            spacing: Theme.scaled(10)
            visible: root.rows.length > 0

            Hint {
                keys: ["Enter"] // i18n: untranslated (key name)
                label: menu.open ? I18n.tr("Choose") : root.enterHint
                strong: true
                onPressed: menu.open ? menu.choose(menu.choices[menu.selected]) : root.activate(root.selectedRow, false)
            }

            Rectangle {
                visible: more.visible
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: Theme.scaled(12)
                color: Theme.stroke
            }

            Hint {
                id: more
                visible: LauncherProviders.menuFor(root.selectedRow).length > 0
                keysLast: true
                keys: ["Ctrl", "K"] // i18n: untranslated (key names)
                label: I18n.tr("More")
                strong: menu.open
                onPressed: menu.open ? menu.hide() : root.openMenu()
            }
        }
    }

    // One result in the list, with its group's heading over the first.
    component ResultRow: Item {
        id: resultRow

        required property var modelData
        required property int index
        readonly property bool isSelected: index === root.selected
        readonly property string heading: root.headingAt(index)
        readonly property int headingSpace: heading !== "" ? root.headingHeight : 0
        readonly property bool asking: modelData.kind === "ask" && !modelData.small
        readonly property bool sum: modelData.kind === "sum"
        readonly property int lineHeight: root.lineHeightOf(modelData)
        readonly property string iconUrl: modelData.kind === "ask" ? Qt.resolvedUrl("assets/ask-ready.png")
            : modelData.thumbnail ? modelData.thumbnail : LauncherProviders.iconSource(modelData.icon)
        // An app whose icon does not resolve shows its monogram tile
        // (Common/Monogram.js, shared with Software), so two such
        // apps still look different.
        readonly property var monogram: modelData.kind === "app"
            ? Monogram.tile(modelData.title, Theme.dark) : null
        readonly property bool showsMonogram: monogram !== null && monogram.letter !== ""
        readonly property var running: LauncherProviders.runningOf(modelData)
        // A second line says where a row leads: an app's kind, an
        // action's effect, a file's folder.
        readonly property string detail: modelData.kind === "ask" ? "“" + modelData.subtitle + "”"
            : modelData.subtitle === modelData.title ? "" : String(modelData.subtitle || "")
        readonly property var keys: LauncherProviders.shortcutKeys(modelData)
        readonly property alias icon: resultIcon
        width: resultList.width
        height: headingSpace + lineHeight
        Accessible.role: Accessible.ListItem
        Accessible.name: modelData.title + (detail !== "" ? ", " + detail : "")
        Accessible.selected: isSelected
        Accessible.onPressAction: root.activate(modelData, false)

        LauncherHeading {
            visible: resultRow.heading !== ""
            width: parent.width
            height: root.headingHeight
            text: resultRow.heading
            note: resultRow.modelData.section === "closest" ? "“" + root.term + "”" : ""
        }

        Item {
            id: rowBox
            y: resultRow.headingSpace
            width: parent.width
            height: resultRow.lineHeight

            Rectangle {
                anchors.fill: parent
                radius: Theme.rowRadius
                visible: rowMouse.containsMouse && !resultRow.isSelected
                color: Theme.chip
            }

            // The sum, with its answer at the right.
            Column {
                visible: resultRow.sum
                x: Theme.scaled(18)
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, answer.x - x - Theme.scaled(16))
                spacing: Theme.scaled(4)

                Text {
                    text: I18n.tr("Calculator")
                    font.family: Theme.fontLabel
                    font.pixelSize: Theme.typography.section
                    font.weight: Theme.weightSemibold
                    color: Theme.accentText
                }

                Text {
                    width: parent.width
                    text: resultRow.sum ? resultRow.modelData.subtitle : ""
                    textFormat: Text.PlainText
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.heading
                    color: Theme.textMid
                    elide: Text.ElideRight
                }
            }

            Text {
                id: answer
                visible: resultRow.sum
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(20)
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, parent.width * 0.62)
                text: resultRow.sum ? resultRow.modelData.title : ""
                textFormat: Text.PlainText
                font.family: Theme.fontNumeric
                font.pixelSize: Theme.typography.displayLarge
                font.weight: Theme.weightBold
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.typography.primary
                // The last answer, while the new one is worked out.
                opacity: LauncherProviders.calcLoading ? 0.55 : 1
                color: Theme.textHi
                elide: Text.ElideRight
            }

            Item {
                id: resultIcon
                visible: !resultRow.sum
                x: Theme.scaled(13)
                anchors.verticalCenter: parent.verticalCenter
                width: resultRow.asking ? Theme.scaled(36) : root.resultIconSize
                height: width

                Image {
                    id: iconImage
                    anchors.fill: parent
                    visible: source !== "" && status !== Image.Error
                    source: resultRow.iconUrl
                    sourceSize: Qt.size(96, 96)
                    fillMode: resultRow.modelData.thumbnail
                        ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                    asynchronous: true
                }

                Rectangle {
                    visible: resultRow.iconUrl === "" || iconImage.status === Image.Error
                    anchors.fill: parent
                    radius: Theme.scaled(8)
                    // A copied colour is its own icon.
                    readonly property var colour: resultRow.modelData.clip === "colour"
                        ? previewPane.colourOf(resultRow.modelData.title) : null
                    color: colour ? colour.qcolor : resultRow.showsMonogram ? resultRow.monogram.fill : Theme.chip
                    border.width: colour ? 1 : 0
                    border.color: Theme.stroke

                    Sym {
                        anchors.centerIn: parent
                        visible: !resultRow.showsMonogram && !parent.colour
                        name: resultRow.modelData.glyph || root.provider.glyph
                        size: Theme.iconMedium
                        animateColor: false
                        color: resultRow.isSelected ? Theme.textHi : Theme.textMid
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: resultRow.showsMonogram
                        text: resultRow.showsMonogram ? resultRow.monogram.letter : ""
                        textFormat: Text.PlainText
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.title
                        font.weight: Theme.weightBold
                        color: resultRow.showsMonogram ? resultRow.monogram.ink : Theme.textHi
                    }
                }
            }

            Column {
                visible: !resultRow.sum
                x: resultIcon.x + resultIcon.width + Theme.scaled(11)
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - x - Theme.scaled(12)
                    - (trailing.width > 0 ? trailing.width + Theme.scaled(10) : 0))
                spacing: Theme.scaled(1)

                Text {
                    width: parent.width
                    textFormat: Text.StyledText
                    text: root.titleFor(resultRow.modelData)
                    font.family: Theme.fontMenu
                    font.pixelSize: resultRow.asking ? Theme.typography.title : Theme.typography.primary
                    font.weight: Theme.weightMedium
                    color: Theme.textHi
                    elide: Text.ElideRight
                }

                Row {
                    visible: resultRow.detail !== "" || resultRow.running !== null
                    width: parent.width
                    spacing: Theme.scaled(5)

                    Text {
                        id: detailText
                        width: Math.min(implicitWidth, parent.width - (place.visible ? place.width + dot.width + parent.spacing * 2 : 0))
                        text: resultRow.detail
                        textFormat: Text.PlainText
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: resultRow.asking ? Theme.textMid : Theme.textDim
                        elide: resultRow.modelData.kind === "file" ? Text.ElideMiddle : Text.ElideRight
                    }

                    // Open already, and where.
                    Rectangle {
                        id: dot
                        visible: resultRow.running !== null
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.scaled(5)
                        height: width
                        radius: width / 2
                        color: Theme.selectedMark
                    }

                    Text {
                        id: place
                        visible: resultRow.running !== null
                        text: resultRow.running !== null ? resultRow.running.workspace || I18n.tr("Running") : ""
                        textFormat: Text.PlainText
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textDim
                    }
                }
            }

            // The keys that open this row today (read from the live
            // keybindings), whether an update waits or a switch is
            // on, and a pin on what is kept.
            Row {
                id: trailing
                anchors.right: parent.right
                anchors.rightMargin: Theme.scaled(11)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.scaled(4)

                Text {
                    visible: text !== ""
                    anchors.verticalCenter: parent.verticalCenter
                    rightPadding: Theme.scaled(4)
                    text: LauncherProviders.stateOf(resultRow.modelData)
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightMedium
                    color: Theme.accentText
                }

                Repeater {
                    model: resultRow.keys

                    delegate: LauncherKeycap {
                        required property string modelData
                        anchors.verticalCenter: trailing.verticalCenter
                        label: modelData
                    }
                }

                Sym {
                    visible: !!resultRow.modelData.pinned
                    anchors.verticalCenter: parent.verticalCenter
                    name: "pin"
                    size: Theme.iconSmall
                    animateColor: false
                    color: Theme.accentText
                }
            }

            MouseArea {
                id: rowMouse
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPositionChanged: mouse => {
                    if (gate.moved(this, mouse))
                        root.selected = resultRow.index;
                }
                onClicked: mouse => {
                    root.selected = resultRow.index;
                    if (mouse.button === Qt.RightButton)
                        root.openMenu();
                    else
                        root.activate(resultRow.modelData,
                            (mouse.modifiers & Qt.ShiftModifier) !== 0);
                }
            }
        }
    }

    // The Emoji tab: the groups, the grid, and the chosen one in full.
    component EmojiPage: Item {
        id: page

        readonly property var lines: emojiTiles.lines
        readonly property string section: root.selectedRow && root.selectedRow.kind === "emoji" ? root.selectedRow.section : ""

        function toStart(): void {
            emojiTiles.toStart();
        }

        LauncherEmojiGroups {
            id: groups
            width: parent.width
            height: root.term === "" ? Theme.scaled(38) : 0
            visible: root.term === ""
            current: page.section
            onChosen: section => {
                const line = page.lines.findIndex(one => one.section === section
                    || section === "used" && one.section === "popular");
                if (line === -1)
                    return;
                root.selected = page.lines[line].first;
                emojiTiles.toLine(line);
                root.focusInput();
            }
        }

        LauncherTiles {
            id: emojiTiles
            anchors.top: groups.bottom
            anchors.topMargin: Theme.scaled(3)
            anchors.bottom: info.top
            width: parent.width
            live: Launcher.open && root.emojiGrid
            items: root.rows.length > 0 && root.rows[0].kind === "emoji" ? root.rows : []
            columns: 12
            gap: Theme.scaled(3)
            selected: root.emojiGrid ? root.selected : 0
            heightOf: () => Theme.scaled(42)
            lineGap: Theme.scaled(2)
            headingOf: row => !row ? "" : row.section === "used" ? I18n.tr("Recent")
                : row.section === "popular" ? I18n.tr("Popular")
                : row.section === "found" ? I18n.tr("Best matches first")
                : I18n.tr(EmojiHelpers.GROUPS[Number(row.section.slice(6))].label)
            tile: Component { LauncherEmojiTile {} }
            onHovered: index => root.selected = index
            onPressed: (index, other) => root.activate(root.rows[index], other)
            onMenuAsked: index => {
                root.selected = index;
                root.openMenu();
            }
        }

        LauncherEmojiInfo {
            id: info
            anchors.bottom: parent.bottom
            width: parent.width
            height: Theme.scaled(52)
            entry: root.selectedRow && root.selectedRow.kind === "emoji" ? root.selectedRow : null
        }
    }

    // Keys and what they do. The ones that do something also take a click.
    component Hint: Item {
        id: hint

        property var keys: []
        property string label: ""
        property bool strong: false
        property bool keysLast: false
        signal pressed()

        width: hintRow.width
        height: Theme.scaled(22)
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: hint.pressed()

        Row {
            id: hintRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(5)
            layoutDirection: hint.keysLast ? Qt.RightToLeft : Qt.LeftToRight

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.scaled(3)

                Repeater {
                    model: hint.keys

                    delegate: LauncherKeycap {
                        required property string modelData
                        label: modelData
                    }
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: hint.label
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                font.weight: hint.strong ? Theme.weightSemibold : Theme.weightRegular
                color: hint.strong ? Theme.textHi : Theme.textDim
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: hint.pressed()
        }
    }
}
