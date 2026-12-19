pragma ComponentBehavior: Bound
import QtQuick
import "Common"
import "Common/LauncherNavigation.js" as Navigation
import "Common/LauncherProviders.js" as ProviderHelpers
import "Common/Monogram.js" as Monogram
import "Common/WandArcHelpers.js" as WandArcHelpers
import "Assistant"
import "Popovers"

// The command palette: a large query field, the All · Apps · Files ·
// Actions · Emoji · History tabs under it, two-line result rows with the
// app's own icon and its live shortcut, and a key-hint footer. The first
// row is selected as you type, so Enter takes the best match at once.
// LauncherProviders owns routing, asynchronous work and activation; this
// permanently warm view renders the normalized rows and scrolls longer
// result sets in place.
Surface {
    id: root

    readonly property real baseWidth: Theme.fitWidth(Theme.scaled(560, Theme.contentScale), availableWidth > 0 ? availableWidth : Theme.scaled(560, Theme.contentScale))
    readonly property bool selectedHasRichPreview: selectedRow !== null && !asking
        && (selectedRow.kind === "window" || selectedRow.kind === "clipboard"
            || selectedRow.kind === "calc" || selectedRow.kind === "file")
    readonly property bool splitPreviewActive: Launcher.open && selectedHasRichPreview
        && (availableWidth <= 0 || availableWidth >= Theme.scaled(840, Theme.contentScale))
    readonly property real splitExtraWidth: splitPreviewActive ? Theme.scaled(280, Theme.contentScale) : 0
    readonly property real listColumnWidth: baseWidth - padding * 2

    implicitWidth: Theme.fitWidth(baseWidth + splitExtraWidth,
        availableWidth > 0 ? availableWidth : baseWidth + splitExtraWidth)
    // Hairlines and gaps are drawn by the sections themselves.
    spacing: 0

    readonly property int maxResults: LauncherProviders.maxResults
    // Rows shown before the list scrolls: six two-line rows.
    readonly property int visibleRows: 6
    readonly property int tabHeight: Theme.scaled(36)
    readonly property int searchHeight: Theme.scaled(52)
    readonly property int footHeight: Theme.scaled(38)
    readonly property int listPad: Theme.scaled(6)
    readonly property int rowHeight: Theme.scaled(52)
    readonly property int resultIconSize: Theme.scaled(34)
    // A selected clipboard image grows its row to show the picture under it.
    readonly property int previewRowHeight: rowHeight * 4
    // Whiz's row, when nothing matched, has room for him and two lines.
    readonly property int askRowHeight: Theme.scaled(58)
    readonly property int askWizSize: Theme.scaled(52)
    readonly property int fullHeight: padding * 2 + tabHeight + searchHeight
        + visibleRows * rowHeight + listPad * 2 + footHeight
    property int selected: 0
    readonly property string query: search.text
    readonly property bool inputActiveFocus: search.activeFocus
    readonly property var provider: LauncherProviders.activeProvider
    readonly property string mode: LauncherProviders.mode
    readonly property string term: LauncherProviders.term
    readonly property var rows: LauncherProviders.rows
    readonly property var tabs: LauncherProviders.tabProviders
    readonly property var pendingAction: LauncherProviders.pendingAction
    readonly property bool argumentMode: LauncherProviders.argumentMode
    readonly property var selectedRow: rows[selected] || null
    readonly property bool selectedPreview: !!(selectedRow && selectedRow.thumbnail)
    // Nothing matched: Whiz's row comes first, and the All tab may still
    // offer the words to Files under him.
    readonly property bool asking: rows.length > 0 && rows[0].kind === "ask"
    readonly property string askQuote: asking ? rows[0].subtitle : ""
    readonly property string searchPlaceholder: argumentMode
        ? (pendingAction.argument ? I18n.tr(pendingAction.argument.placeholder) : I18n.tr("Search web apps"))
        : ({
            applications: I18n.tr("Search applications"),
            files: I18n.tr("Search files by name"),
            emoji: I18n.tr("Search emoji by name"),
            clipboard: I18n.tr("Search clipboard history"),
            actions: I18n.tr("Search actions")
        })[provider.id] || I18n.tr("Search apps, files and actions")
    // What Enter does to the selected row, for the footer's key hint.
    readonly property string enterHint: {
        const row = root.selectedRow;
        if (root.argumentMode)
            return I18n.tr("Confirm");
        if (row && row.kind === "ask")
            return I18n.tr("Ask");
        if (row && row.kind === "file-search")
            return I18n.tr("Search");
        const verb = ProviderHelpers.enterLabel(row ? (row.kind === "app" ? "apps" : row.providerId) : root.provider.id);
        return ({
            Open: I18n.tr("Open"), Run: I18n.tr("Run"), Copy: I18n.tr("Copy"),
            Search: I18n.tr("Search"), Switch: I18n.tr("Switch"), Paste: I18n.tr("Paste")
        })[verb] || I18n.tr("Open");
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
        resultList.positionViewAtBeginning();
        Qt.callLater(() => {
            if (Launcher.open)
                root.focusInput();
        });
    }

    // A closed launcher shows nothing, but its query and tab still drive
    // LauncherProviders: a `$` query kept the hidden list rebuilding on every
    // window title and focus change, and the History tab re-read cliphist on
    // every copy. Every open resets to All anyway, so the window drops both
    // as soon as its fade-out has unmapped it.
    function resetForClose(): void {
        LauncherProviders.selectedProviderId = "apps";
        search.text = "";
        LauncherProviders.resetPending();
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
            resultList.positionViewAtBeginning();
            root.focusInput();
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
        Qt.callLater(() => resultList.positionViewAtBeginning());
    }

    function activate(row, copyOnly): void {
        LauncherProviders.activate(row, copyOnly === true);
    }

    function selectTab(providerId): void {
        LauncherProviders.selectedProviderId = providerId;
        search.text = "";
        LauncherProviders.resetPending();
        selected = 0;
        resultList.positionViewAtBeginning();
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
        selected = Navigation.pageSelection(selected, rows.length, offset);
    }

    function revealSelection(): void {
        if (rows.length === 0)
            resultList.positionViewAtBeginning();
        else
            resultList.positionViewAtIndex(selected, ListView.Contain);
    }

    // Shared by the TextInput and by LauncherWindow's one-frame focus-race
    // fallback. Enter is intentionally handled regardless of modifiers, so
    // it can launch the selected first row even if Super has not yet lifted.
    function handleCommandKey(event): bool {
        if (event.key === Qt.Key_Escape && argumentMode) {
            // Backs out of a prompt to the list it came from.
            LauncherProviders.cancelPending();
        } else if (event.key === Qt.Key_Escape) {
            if (query !== "") {
                search.text = "";
                selected = 0;
            } else {
                Launcher.close();
            }
        } else if (event.modifiers & Qt.ControlModifier
                && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
            cycleTab((event.key === Qt.Key_Backtab
                || event.modifiers & Qt.ShiftModifier) ? -1 : 1);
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
        } else if (event.modifiers & Qt.ShiftModifier
                && event.key === Qt.Key_Delete
                && LauncherProviders.canRemove(rows[selected])) {
            LauncherProviders.remove(rows[selected]);
        } else if (event.modifiers & Qt.ControlModifier && event.key === Qt.Key_P
                && LauncherProviders.canPin(rows[selected])) {
            LauncherProviders.togglePin(rows[selected]);
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            // Shift+Enter copies a clipboard entry or emoji without pasting.
            activate(rows[selected], (event.modifiers & Qt.ShiftModifier) !== 0);
        } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
            wrapSelection(1);
        } else if (event.key === Qt.Key_Up) {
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

    // The match highlight is the accent, and it now shows on every row: the
    // selected row lights a chip rather than an accent field, so there is
    // nothing for it to collide with.
    function titleFor(row) {
        if (!row)
            return "";
        return row.highlight === false ? esc(row.title) : highlight(row.title);
    }

    // ---- Query -----------------------------------------------------------
    // The field leads: the magnifier, a large query and the Esc key cap
    // that closes. A typed prefix (/ > = @) or a prompt shows what the field
    // now does instead of the magnifier, and names it in a chip.
    Item {
        width: parent.width
        height: root.searchHeight

        Sym {
            id: searchGlyph
            x: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            name: root.argumentMode ? root.pendingAction.glyph
                : root.mode !== "" ? root.provider.glyph : "search"
            size: Theme.scaled(22)
            color: Theme.textDim
        }

        TextInput {
            id: search
            anchors.verticalCenter: parent.verticalCenter
            x: searchGlyph.x + searchGlyph.width + Theme.scaled(12)
            width: parent.width - x - Theme.scaled(8)
                - (modeChip.visible ? modeChip.width + Theme.scaled(8) : 0)
                - (clipboardHint.visible ? clipboardHint.implicitWidth + Theme.scaled(12) : 0)
                - (escKey.visible ? escKey.width + Theme.scaled(8) : 0)
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.heading
            font.weight: Theme.weightRegular
            color: Theme.textHi
            selectionColor: Theme.accentSoft
            selectedTextColor: Theme.textHi
            clip: true
            focus: Launcher.open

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

        // The one key the History tab adds. It names what Ctrl+P does to the
        // selected entry; Enter pastes and Shift+Enter copies as elsewhere.
        Text {
            id: clipboardHint
            visible: root.provider.id === "clipboard" && !root.argumentMode
                && root.rows.length > 0
            anchors.right: modeChip.visible ? modeChip.left : escKey.left
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            text: root.selectedRow && root.selectedRow.pinned ? I18n.tr("Ctrl+P unpin") : I18n.tr("Ctrl+P pin")
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightMedium
            color: Theme.textDim
        }

        // A typed utility prefix temporarily overrides the selected tab, and
        // a prompt names the action it collects a value for. Clicking the
        // chip removes the prefix, or backs out of the prompt.
        Rectangle {
            id: modeChip
            visible: root.mode !== "" || root.argumentMode
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(4)
            anchors.verticalCenter: parent.verticalCenter
            width: modeLabel.implicitWidth + 20
            height: 22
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

        // Esc closes; a chip in its place says Esc first leaves the prefix.
        Keycap {
            id: escKey
            visible: !modeChip.visible
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(4)
            anchors.verticalCenter: parent.verticalCenter
            label: "Esc" // i18n: untranslated (key name)
            Accessible.role: Accessible.Button
            Accessible.name: I18n.tr("Close search")

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: Launcher.close()
            }
        }

        // The focused field's accent rule, as the mockup's query row draws it.
        Rectangle {
            anchors.bottom: parent.bottom
            x: -root.padding
            width: parent.width + root.padding * 2
            height: Theme.scaled(2)
            color: Theme.accent
            opacity: search.activeFocus ? 1 : 0

            Behavior on opacity {
                NumberAnimation { duration: Theme.chipFadeDuration }
            }
        }
    }

    // ---- Provider tabs ---------------------------------------------------
    // Text tabs on one rule, the chosen one underlined in the accent. A typed
    // prefix lights the tab it belongs to.
    Item {
        width: parent.width
        height: root.tabHeight

        Row {
            id: tabRow
            x: Theme.scaled(8)
            height: parent.height
            spacing: Theme.scaled(20)

            Repeater {
                model: root.tabs

                delegate: Item {
                    id: providerTab

                    required property var modelData
                    required property int index
                    readonly property bool active:
                        root.provider.id === modelData.id
                    readonly property string label: ({
                        apps: "All",
                        applications: "Apps",
                        files: "Files",
                        actions: "Actions",
                        emoji: "Emoji",
                        clipboard: "History"
                    })[modelData.id] || modelData.label

                    width: tabLabel.implicitWidth
                    height: tabRow.height

                    Text {
                        id: tabLabel
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: -Theme.scaled(1)
                        text: I18n.tr(providerTab.label)
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.body
                        font.weight: providerTab.active ? Theme.weightMedium : Theme.weightRegular
                        color: providerTab.active ? Theme.textHi
                            : providerTabMouse.containsMouse ? Theme.textMid : Theme.textDim

                        Behavior on color {
                            ColorAnimation { duration: Theme.chipFadeDuration }
                        }
                    }

                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: Theme.scaled(3)
                        radius: height / 2
                        color: Theme.accent
                        visible: providerTab.active
                    }

                    Accessible.role: Accessible.PageTab
                    Accessible.name: label
                    Accessible.selected: active
                    Accessible.onPressAction:
                        root.selectTab(providerTab.modelData.id)

                    MouseArea {
                        id: providerTabMouse
                        anchors.fill: parent
                        anchors.margins: -Theme.scaled(6)
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.selectTab(providerTab.modelData.id)
                    }
                }
            }
        }

        Rectangle {
            anchors.bottom: parent.bottom
            x: -root.padding
            width: parent.width + root.padding * 2
            height: 1
            color: Theme.hairline
        }
    }

    // ---- Results ---------------------------------------------------------
    Item {
        id: resultsSplit
        width: parent.width
        height: (root.rows.length > 0 ? root.listPad * 2 : 0)
            + Math.max(listViewport.height, root.splitPreviewActive ? Theme.scaled(236) : 0)
        clip: true

        Item {
            id: listViewport
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.topMargin: root.rows.length > 0 ? root.listPad : 0
            width: root.splitPreviewActive ? root.listColumnWidth : parent.width
            height: Math.min(Math.min(root.visibleRows * root.rowHeight, root.rows.length * root.rowHeight
                    + (root.selectedPreview ? root.previewRowHeight - root.rowHeight : 0)
                    + (root.asking ? root.askRowHeight - root.rowHeight : 0)),
                root.availableHeight > 0 ? Math.max(0, root.availableHeight - root.padding * 2 - root.tabHeight - root.searchHeight - root.footHeight - root.listPad * 2) : root.visibleRows * root.rowHeight)
            clip: true

        // Spring-gliding frosted glass lens behind the selected result row when
        // Theme.opticalEffects is enabled (0 fps once settled).
        Rectangle {
            id: glassLens

            readonly property Item currentRow: resultList.currentItem

            visible: Theme.opticalEffects && root.rows.length > 0 && currentRow !== null
            z: -1
            width: resultList.width
            y: (currentRow ? currentRow.y : 0) - resultList.contentY
            height: currentRow ? currentRow.height : root.rowHeight
            radius: Theme.rowRadius
            color: Theme.accentBgSoft
            border.width: 1
            border.color: Theme.dark
                ? Qt.rgba(1, 1, 1, 0.10)
                : Qt.rgba(Theme.lightInk.r, Theme.lightInk.g, Theme.lightInk.b, 0.12)

            Behavior on y {
                enabled: Theme.opticalEffects && Launcher.open && !resultList.moving
                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
            }

            Behavior on height {
                enabled: Theme.opticalEffects && Launcher.open
                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
            }

            // Delicate top chamfer catch across the gliding glass lens.
            Rectangle {
                x: parent.radius
                y: 1
                width: Math.max(0, parent.width - parent.radius * 2)
                height: 1
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: "transparent" }
                    GradientStop { position: 0.5; color: Theme.dark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.72) }
                    GradientStop { position: 1; color: "transparent" }
                }
            }
        }

        ListView {
            id: resultList
            anchors.fill: parent
            model: root.rows
            // Every key hands the list a new array; reusing the rows it
            // releases keeps a keystroke from building them all again.
            reuseItems: true
            currentIndex: root.selected
            highlightFollowsCurrentItem: false
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick

            delegate: Item {
                id: resultRow

                required property var modelData
                required property int index
                readonly property bool isSelected: index === root.selected
                // Only the selected image shows its picture; every other row
                // keeps the single-line height.
                readonly property bool previewing: isSelected && !!modelData.thumbnail
                // Nothing matched, and this row offers the query to Whiz, who
                // is drawn over it (below).
                readonly property bool asking: modelData.kind === "ask"
                readonly property string iconUrl: modelData.thumbnail
                    ? modelData.thumbnail : LauncherProviders.iconSource(modelData.icon)
                // An app whose icon does not resolve shows its monogram tile
                // (Common/Monogram.js, shared with Software) rather than the
                // Apps tab's grid glyph, so two such apps still look different.
                readonly property var monogram: modelData.kind === "app"
                    ? Monogram.tile(modelData.title, Theme.dark) : null
                readonly property bool showsMonogram: monogram !== null && monogram.letter !== ""
                // A second line says where a row leads: an app's kind, an
                // action's effect, a file's folder. Clipboard entries and
                // emoji are their own content and stay on one line.
                readonly property string detail: modelData.kind === "clipboard" || modelData.kind === "emoji"
                    || modelData.subtitle === modelData.title
                    ? "" : String(modelData.subtitle || "")
                readonly property var keys: LauncherProviders.shortcutKeys(modelData)
                width: resultList.width
                height: asking ? root.askRowHeight
                    : previewing ? root.previewRowHeight : root.rowHeight

                // The selected result lies on a soft accent wash with an accent
                // rule at its leading edge, so it reads at a glance without a
                // full-accent slab across the list.
                Rectangle {
                    id: rowBox
                    width: parent.width
                    height: parent.height
                    radius: Theme.rowRadius
                    color: resultRow.isSelected && !Theme.opticalEffects ? Theme.accentBgSoft
                        : rowMouse.containsMouse && !resultRow.isSelected ? Theme.chip : "transparent"
                }

                Rectangle {
                    visible: resultRow.isSelected && !resultRow.asking
                    x: 0
                    y: Math.round((Math.min(parent.height, root.rowHeight) - height) / 2)
                    width: Theme.scaled(3)
                    height: Math.round(root.rowHeight * 0.53)
                    radius: width / 2
                    color: Theme.accent
                }

                Item {
                    id: resultIcon
                    visible: !resultRow.asking
                    x: Theme.scaled(14)
                    y: Math.round((root.rowHeight - height) / 2)
                    width: root.resultIconSize
                    height: root.resultIconSize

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
                        radius: Theme.scaled(9)
                        color: resultRow.showsMonogram ? resultRow.monogram.fill : Theme.chip

                        Sym {
                            anchors.centerIn: parent
                            visible: !resultRow.modelData.iconText && !resultRow.showsMonogram
                            name: resultRow.modelData.glyph || root.provider.glyph
                            size: Theme.iconMedium
                            animateColor: false
                            color: resultRow.isSelected ? Theme.textHi : Theme.textMid
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: !!resultRow.modelData.iconText
                            text: resultRow.modelData.iconText || ""
                            font.family: Theme.fontMenu
                            font.pixelSize: Theme.typography.heading
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: resultRow.showsMonogram && !resultRow.modelData.iconText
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
                    visible: !resultRow.asking
                    x: resultIcon.x + resultIcon.width + Theme.scaled(12)
                    y: Math.round((root.rowHeight - height) / 2)
                    width: Math.max(0, parent.width - x - Theme.scaled(14)
                        - (trailing.width > 0 ? trailing.width + Theme.scaled(10) : 0))
                    spacing: Theme.scaled(1)

                    Text {
                        width: parent.width
                        textFormat: Text.StyledText
                        text: root.titleFor(resultRow.modelData)
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.primary
                        font.weight: Theme.weightMedium
                        color: Theme.textHi
                        elide: Text.ElideRight
                    }

                    Text {
                        visible: resultRow.detail !== ""
                        width: parent.width
                        text: resultRow.detail
                        textFormat: Text.PlainText
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textDim
                        elide: Text.ElideMiddle
                    }
                }

                // The keys that open this row today (read from the live
                // keybindings), else an action's group ("Capture"), or
                // "Action" where one joins the All results; a pin glyph on a
                // pinned clipboard entry.
                Row {
                    id: trailing
                    visible: !resultRow.asking
                    anchors.right: parent.right
                    anchors.rightMargin: Theme.scaled(14)
                    y: Math.round((root.rowHeight - height) / 2)
                    spacing: Theme.scaled(4)

                    Repeater {
                        model: resultRow.keys

                        delegate: Keycap {
                            required property string modelData
                            anchors.verticalCenter: trailing.verticalCenter
                            label: modelData
                        }
                    }

                    Text {
                        visible: !!resultRow.modelData.tag && resultRow.keys.length === 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.tr(resultRow.modelData.tag || "")
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.metadata
                        font.weight: Theme.weightMedium
                        color: Theme.textDim
                    }

                    Sym {
                        visible: !!resultRow.modelData.pinned
                        anchors.verticalCenter: parent.verticalCenter
                        name: "pin"
                        size: Theme.iconSmall
                        animateColor: false
                        color: Theme.textDim
                    }
                }

                Image {
                    visible: resultRow.previewing
                    x: resultIcon.x
                    y: root.rowHeight
                    width: parent.width - x * 2
                    height: Math.max(0, parent.height - y - Theme.scaled(8))
                    source: resultRow.previewing ? resultRow.modelData.thumbnail : ""
                    sourceSize: Qt.size(512, 512)
                    fillMode: Image.PreserveAspectFit
                    horizontalAlignment: Image.AlignLeft
                    asynchronous: true
                }

                MouseArea {
                    id: rowMouse
                    anchors.fill: rowBox
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: root.selected = resultRow.index
                    onClicked: mouse => {
                        if (mouse.button === Qt.RightButton
                                && LauncherProviders.canRemove(resultRow.modelData))
                            LauncherProviders.remove(resultRow.modelData);
                        else
                            root.activate(resultRow.modelData,
                                (mouse.modifiers & Qt.ShiftModifier) !== 0);
                    }
                }
            }
        }

        // Whiz over the list's one row when nothing matched, the row under
        // him keeping the highlight and the pointer. He outlives the row:
        // every key rebuilds the list, and typing on past a miss must not
        // rebuild him with it.
        Loader {
            active: root.asking
            width: resultList.width
            height: root.askRowHeight
            sourceComponent: AskWiz {}
        }

        // The fade spans most of a row, so a list that goes on below reads
        // as going on rather than as a last row cut off at the edge.
        ScrollChrome {
            anchors.fill: parent
            target: resultList
            fadeSize: Math.round(root.rowHeight * 0.75)
        }
        }

        LauncherPreviewPane {
            id: previewPane
            visible: root.splitPreviewActive
            active: root.splitPreviewActive
            row: root.selectedRow
            anchors.left: listViewport.right
            anchors.leftMargin: Theme.scaled(10)
            anchors.right: parent.right
            anchors.top: listViewport.top
            anchors.bottom: parent.bottom
        }
    }

    // ---- Empty state -----------------------------------------------------
    Column {
        visible: root.rows.length === 0
        width: parent.width
        topPadding: 18
        bottomPadding: 12
        spacing: 6

        Sym {
            anchors.horizontalCenter: parent.horizontalCenter
            name: "search_off"
            size: Theme.iconLarge + 2
            color: Theme.textDim
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width - 40
            horizontalAlignment: Text.AlignHCenter
            text: LauncherProviders.emptyText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightBold
            color: LauncherProviders.error !== "" ? Theme.redText : Theme.textDim
            elide: Text.ElideRight
        }
    }

    // ---- Key hints -------------------------------------------------------
    // How to move and what Enter does to the selected row, on a rule of its
    // own at the foot of the card.
    Item {
        width: parent.width
        height: root.footHeight

        Rectangle {
            x: -root.padding
            width: parent.width + root.padding * 2
            height: 1
            color: Theme.hairline
        }

        Row {
            x: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: Theme.scaled(3)
            spacing: Theme.scaled(4)

            Keycap { anchors.verticalCenter: parent.verticalCenter; label: "↑" } // i18n: untranslated (key name)
            Keycap { anchors.verticalCenter: parent.verticalCenter; label: "↓" } // i18n: untranslated (key name)

            Text {
                anchors.verticalCenter: parent.verticalCenter
                leftPadding: Theme.scaled(4)
                text: I18n.tr("Navigate")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                color: Theme.textDim
            }
        }

        Row {
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(8)
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: Theme.scaled(3)
            spacing: Theme.scaled(4)
            visible: root.rows.length > 0

            Keycap { anchors.verticalCenter: parent.verticalCenter; label: "Enter" } // i18n: untranslated (key name)

            Text {
                anchors.verticalCenter: parent.verticalCenter
                leftPadding: Theme.scaled(4)
                text: root.enterHint
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                color: Theme.textDim
            }
        }
    }

    // A key as a small outlined cap: the query row's Esc, a row's shortcut
    // and the footer's hints.
    component Keycap: Rectangle {
        property string label: ""

        width: Math.max(height, keycapText.implicitWidth + Theme.scaled(10))
        height: Theme.scaled(20)
        radius: Theme.scaled(5)
        color: Theme.chip
        border.width: 1
        border.color: Theme.hairline

        Text {
            id: keycapText
            anchors.centerIn: parent
            text: parent.label
            textFormat: Text.PlainText
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.metadata
            font.weight: Theme.weightMedium
            color: Theme.textDim
        }
    }

    // ---- Ask Whiz --------------------------------------------------------
    // The launcher's one two-line row: a query nothing matched, offered to
    // the assistant (LauncherProviders.askRows). Whiz is curious beside his
    // name, hands out for what is handed to him, the query is quoted under
    // it, and Enter hands it over. His hands move once as the row appears,
    // then he holds still but for a blink; nothing loops while the launcher
    // is open.
    component AskWiz: Item {
        id: askRow

        // One quick horizontal spark across the row the first time a search
        // misses; never loops while the user keeps typing.
        Timer {
            id: askCastTimer
            interval: 45
            running: true
            onTriggered: {
                if (!askRow.visible || askRow.width <= 0 || askWiz.width <= 0 || enterKey.width <= 0)
                    return;
                const spec = WandArcHelpers.directArc({
                    charRect: { x: askWiz.x, y: askWiz.y, width: askWiz.width, height: askWiz.height },
                    targetPoint: { x: enterKey.x + enterKey.width * 0.5, y: enterKey.y + enterKey.height * 0.5 },
                    cardRect: { x: 0, y: 0, width: askRow.width, height: askRow.height },
                    origin: "star",
                    facing: 1,
                    lift: Theme.scaled(7),
                    sweepDir: 2,
                    margin: Theme.scaled(12),
                    rig: WizArt.wiz
                });
                if (askArc.cast(spec, { color: Theme.accent, radius: Theme.rowRadius, duration: 720 }))
                    askWiz.nudgeStar();
            }
        }

        // A touch below the middle: his hat's tip reaches higher above the
        // middle than his feet reach below it.
        Wiz {
            id: askWiz
            x: Theme.scaled(4)
            y: Math.round((parent.height - height) / 2) + Theme.scaled(2)
            width: root.askWizSize
            height: root.askWizSize
            pose: "curious"
        }

        Column {
            x: askWiz.x + askWiz.width + Theme.scaled(6)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, enterKey.x - x - Theme.scaled(10))
            spacing: Theme.scaled(1)

            Text {
                width: parent.width
                text: I18n.tr("Ask Whiz")
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.heading
                font.weight: Theme.weightMedium
                color: Theme.textHi
                elide: Text.ElideRight
            }

            // The quoted query; its closing mark stays after the ellipsis.
            Row {
                width: parent.width

                Text {
                    width: Math.min(implicitWidth, parent.width - closingQuote.implicitWidth)
                    text: "“" + root.askQuote
                    textFormat: Text.PlainText
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textDim
                    elide: Text.ElideRight
                }

                Text {
                    id: closingQuote
                    text: "”"
                    font.family: Theme.fontMenu
                    font.pixelSize: Theme.typography.secondary
                    color: Theme.textDim
                }
            }
        }

        Rectangle {
            id: enterKey
            anchors.right: parent.right
            anchors.rightMargin: Theme.scaled(12)
            anchors.verticalCenter: parent.verticalCenter
            width: enterLabel.implicitWidth + Theme.scaled(12)
            height: Theme.scaled(20)
            radius: Theme.scaled(5)
            color: "transparent"
            border.width: 1
            border.color: Theme.hairline

            Text {
                id: enterLabel
                anchors.centerIn: parent
                text: "Enter" // i18n: untranslated (key name)
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.metadata
                font.weight: Theme.weightMedium
                color: Theme.textDim
            }
        }

        AssistantMagicArc {
            id: askArc
            objectName: "launcherAskArc"
            z: 5
        }
    }
}
