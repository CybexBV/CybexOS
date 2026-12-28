pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "Common"
import "Common/DictationHistoryHelpers.js" as History
import "Common/PageColours.js" as PageColours
import "Dictations"
import "Popovers"
import "Popovers/Drawer"

// Dictations (docs/dictation.md): what was dictated, newest first, kept on
// this computer for as long as Settings → Assistant → Dictation says.
// One that could not be typed waits here to be typed again. Opened
// from the menubar's dictation action (middle click), Super+Ctrl+Shift+X, the
// pill after a failure, and Settings. It takes the keyboard while open and
// closes on Escape or a click elsewhere; typing an entry
// again closes it first, so the words go to the window underneath.
PanelWindow {
    id: root

    readonly property bool shown: Dictation.historyOpen
    visible: shown || motion.present
    screen: Screens.focused
    readonly property bool atBottom: Settings.position === "bottom"
    readonly property int barClearance: Theme.barTopMargin + Theme.barHeight + 8
    readonly property bool sharesBarScreen: Screens.hasBar(root.screen)
    readonly property int inset: sharesBarScreen ? barClearance : 12
    // Around the panel: for its shadow without glass, and for buttons' names.
    readonly property int pad: Theme.scaled(24)
    anchors {
        top: !atBottom
        bottom: atBottom
        right: true
    }
    // qmllint disable unqualified
    margins {
        top: atBottom ? 0 : root.inset - root.pad
        bottom: atBottom ? root.inset - root.pad : 0
        right: 12 - root.pad
    }
    // qmllint enable unqualified
    implicitWidth: card.width + pad * 2
    implicitHeight: card.height + pad * 2
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-dictation-history"
    // As the launcher does: Exclusive takes the keyboard as the window maps;
    // the dismissal grab follows once the window is active (on Hyprland 0.56
    // a grab installed with the map keeps the keyboard from arriving), and
    // then OnDemand lets an outside click reach the grab's dismissal.
    WlrLayershell.keyboardFocus: !shown || claim.lettingGo ? WlrKeyboardFocus.None
        : dismissalGrab.active ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive

    mask: Region {
        x: root.pad
        y: root.pad
        width: card.width
        height: card.height
    }

    readonly property bool keyboardActive: root.contentItem.Window.active
    property bool dismissalGrabReady: false
    onKeyboardActiveChanged: {
        if (keyboardActive && shown)
            dismissalGrabReady = true;
    }

    KeyboardClaim {
        id: claim
        wanted: root.shown
        held: root.keyboardActive
    }

    HyprlandFocusGrab {
        id: dismissalGrab
        active: root.shown && root.dismissalGrabReady
        windows: [root]
        onCleared: Dictation.closeHistory()
    }

    // ---- what it is showing ---------------------------------------------------
    property bool searching: false
    property string editing: ""
    // The draft of the one being changed, and which were unfolded. Kept here,
    // not in a row: the list reuses its rows as they scroll out of view.
    property string draft: ""
    property var unfolded: ({})
    property string copied: ""
    property bool clearing: false
    // The dictation the keyboard goes to.
    property string at: ""
    // "Today" becomes "Yesterday" while it is open.
    property double now: Date.now()

    readonly property var suggestion: Dictation.openSuggestions.length > 0 ? Dictation.openSuggestions[0] : null
    readonly property var entries: {
        const byId = {};
        for (const entry of Dictation.historyEntries)
            byId[entry.id] = entry;
        return byId;
    }
    // Nothing is listed for a panel nobody sees.
    readonly property var texts: visible && searching ? History.searched(Dictation.historyEntries) : []
    readonly property var rows: visible ? History.rows(Dictation.historyEntries, texts, searching ? search.text : "", suggestion !== null) : []
    // The row the keyboard goes to: the first one, until it has been somewhere.
    readonly property int atRow: {
        const kept = at === "" ? -1 : rowOf(at);
        return kept >= 0 ? kept : History.nextEntry(rows, -1, 1);
    }
    readonly property int weekWords: visible ? History.weekWords(Dictation.historyEntries.filter(entry => entry.id !== Dictation.discarded), now) : 0
    readonly property string kept: {
        switch (Settings.modOpts.indicators.dictationHistory) {
        case "forever": return I18n.tr("Kept until you delete them");
        case "session": return I18n.tr("Not saved, except words that could not be typed");
        default: return I18n.tr("Kept for 30 days");
        }
    }

    onShownChanged: {
        dismissalGrabReady = shown && keyboardActive;
        if (!shown) {
            motion.close();
            return;
        }
        searching = false;
        search.text = "";
        editing = "";
        unfolded = {};
        copied = "";
        clearing = false;
        at = "";
        now = Date.now();
        icons = {};
        list.positionViewAtBeginning();
        resting.forceActiveFocus();
        motion.open();
    }

    Timer {
        interval: 60000
        repeat: true
        running: root.shown
        onTriggered: root.now = Date.now()
    }

    Timer {
        id: copiedReset
        interval: 1500
        onTriggered: root.copied = ""
    }

    // An app's icon, asked for once: the list builds its rows all the time.
    // "" for one that is gone.
    property var icons: ({})
    function iconOf(appClass) {
        if (!appClass)
            return "";
        if (!(appClass in icons)) {
            const app = Dock.entryFor({ entryId: Dock.entryIdFor(appClass) });
            icons[appClass] = Icons.path(app && app.icon !== "" ? app.icon : appClass);
        }
        return icons[appClass];
    }

    function dayLabel(seconds) {
        const day = History.dayOf(seconds, now);
        const said = day === "today" ? I18n.tr("Today") : day === "yesterday" ? I18n.tr("Yesterday")
            : I18n.formatDate(new Date(seconds * 1000), "dddd d MMMM");
        // A Dutch weekday starts small, and here it is a heading.
        return said.charAt(0).toUpperCase() + said.slice(1);
    }

    // ---- search ------------------------------------------------------------------
    function openSearch(text) {
        searching = true;
        search.input.forceActiveFocus();
        if (text) {
            search.text = text;
            search.input.cursorPosition = text.length;
        }
    }

    function closeSearch() {
        searching = false;
        search.text = "";
        resting.forceActiveFocus();
    }

    // ---- the keyboard's way through the list ------------------------------------------
    function rowAt(index: int): var {
        return list.itemAtIndex(index);
    }

    // To the dictation in this row, once the list has built it.
    function takeRow(index) {
        if (index < 0)
            return;
        at = rows[index].id;
        list.positionViewAtIndex(index, ListView.Contain);
        list.forceLayout();
        const row = rowAt(index);
        if (row && row.entryItem)
            row.entryItem.takeFocus();
    }

    function rowOf(id) {
        return rows.findIndex(row => row.kind === "entry" && row.id === id);
    }

    function step(from, key) {
        const back = key === Qt.Key_Up || key === Qt.Key_End;
        const next = History.nextEntry(rows, key === Qt.Key_Home ? -1 : key === Qt.Key_End ? rows.length : from, back ? -1 : 1);
        if (next >= 0)
            takeRow(next);
        else if (key === Qt.Key_Up && searching)
            search.input.forceActiveFocus();
        else if (key === Qt.Key_Up)
            list.positionViewAtBeginning();
        else
            list.positionViewAtEnd();
    }

    // Clear of the faded edges.
    function reveal(item) {
        if (!FocusModality.keyboard)
            return;
        const place = item.mapToItem(list.contentItem, 0, 0).y;
        const top = place - chrome.fadeSize;
        const bottom = place + item.height + chrome.fadeSize;
        const last = list.originY + Math.max(0, list.contentHeight - list.height);
        const wanted = item.height + chrome.fadeSize * 2 > list.height || top < list.contentY ? top
            : bottom > list.contentY + list.height ? bottom - list.height : list.contentY;
        list.contentY = Math.max(list.originY, Math.min(last, wanted));
    }

    // ---- what a dictation asks for ---------------------------------------------------------
    function change(id) {
        draft = entries[id].text || "";
        editing = id;
        at = id;
        Qt.callLater(() => takeRow(rowOf(id)));
    }

    function stopChanging(save) {
        const id = editing;
        if (save)
            Dictation.editEntry(id, draft);
        editing = "";
        Qt.callLater(() => takeRow(rowOf(id)));
    }

    function remove(id) {
        Dictation.deleteEntry(id);
        at = id;
        Qt.callLater(() => takeRow(rowOf(id)));
    }

    function restore(id) {
        Dictation.undoDelete();
        Qt.callLater(() => takeRow(rowOf(id)));
    }

    // Escape takes back the innermost step first.
    function back() {
        if (editing !== "")
            stopChanging(false);
        else if (clearing)
            clearing = false;
        else if (searching)
            closeSearch();
        else
            Dictation.closeHistory();
    }

    SurfaceMotion {
        id: motion
        mover: mover
        grower: card
        travel: root.atBottom ? Theme.popoutTravel : -Theme.popoutTravel
        smallest: Theme.popoutInitialScale
        Component.onCompleted: rest()
    }

    Item {
        id: mover
        width: parent.width
        height: parent.height

        RectangularShadow {
            visible: !Theme.glassActive
            anchors.fill: card
            scale: card.scale
            radius: card.radius
            blur: Theme.scaled(16)
            spread: 0
            offset.y: Theme.scaled(4)
            color: Theme.shadowColor
        }

        Rectangle {
            id: card

            readonly property real side: Theme.scaled(11)
            // What the screen leaves the list, and no more than it needs to be
            // read at ease.
            readonly property real listRoom: Math.max(Theme.scaled(120), Math.min(Theme.scaled(410),
                (root.screen ? root.screen.height : 800) - root.inset - 12 - side * 2 - head.height))

            x: root.pad
            y: root.pad
            width: Math.min(Theme.scaled(435), (root.screen ? root.screen.width : 1280) - 24)
            height: side * 2 + head.height + body.height
            transformOrigin: root.atBottom ? Item.Bottom : Item.Top
            radius: Theme.controlPanelRadius
            color: Theme.panelSurface
            border.width: Math.max(1, Theme.surfaceBorderWidth)
            border.color: Theme.surfaceBorderWidth > 0 ? Theme.surfaceBorderColor : Theme.stroke
            Accessible.role: Accessible.Dialog
            Accessible.name: I18n.tr("Dictation history")

            FocusScope {
                id: content
                anchors.fill: parent
                anchors.margins: card.side
                focus: true
                Keys.onEscapePressed: root.back()
                // Typing searches, as it always did here.
                Keys.onPressed: event => {
                    const held = event.modifiers & ~(Qt.ShiftModifier | Qt.KeypadModifier);
                    if (event.key === Qt.Key_F && event.modifiers === Qt.ControlModifier)
                        root.openSearch("");
                    else if ([Qt.Key_Up, Qt.Key_Down].includes(event.key) && root.rowOf(root.at) >= 0)
                        root.takeRow(root.rowOf(root.at));
                    else if ([Qt.Key_Up, Qt.Key_Down, Qt.Key_Home, Qt.Key_End].includes(event.key))
                        root.step(-1, event.key);
                    else if (!root.searching && root.editing === "" && !held && event.text > " " && event.text !== "\u007f")
                        root.openSearch(event.text);
                    else
                        return;
                    event.accepted = true;
                }

                // Has the keyboard while nothing in particular does. The scope
                // itself would hand it back to the search field, seen or not.
                Item {
                    id: resting
                    focus: true
                }

                PanelHead {
                    id: head
                    objectName: "dictationsHead"
                    glyph: "mic"
                    tint: PageColours.of("assistant")
                    title: I18n.tr("Dictations")
                    detail: root.weekWords === 1 ? I18n.tr("1 word this week")
                        : root.weekWords > 0 ? I18n.format("%1 words this week", [root.weekWords.toLocaleString(I18n.dateLocale, "f", 0)])
                        : Settings.modOpts.indicators.dictationHistory === "session" ? I18n.tr("Not saved") : root.kept
                    named: !root.searching
                    onClosed: Dictation.closeHistory()

                    HeadButton {
                        objectName: "dictationsSearch"
                        glyph: "search"
                        held: root.searching
                        accessibleName: root.searching ? I18n.tr("Close search") : I18n.tr("Search dictations")
                        onClicked: if (root.searching) root.closeSearch(); else root.openSearch("")
                    }
                    HeadButton {
                        objectName: "dictationsSettings"
                        glyph: "settings"
                        accessibleName: I18n.tr("Dictation settings")
                        onClicked: {
                            Dictation.closeHistory();
                            Dictation.openSettings();
                        }
                    }
                }

                WellField {
                    id: search
                    visible: root.searching
                    width: head.room
                    height: Theme.scaled(34)
                    y: Math.round((head.height - Theme.scaled(8) - height) / 2)
                    glyph: "search"
                    placeholder: I18n.tr("Search dictations")
                    input.objectName: "dictationQuery"
                    input.Accessible.searchEdit: true
                    onAccepted: root.takeRow(History.nextEntry(root.rows, -1, 1))
                }

                Item {
                    id: body
                    y: head.height
                    width: parent.width
                    height: root.rows.length === 0 ? quiet.implicitHeight + Theme.scaled(48)
                        : Math.min(list.contentHeight, card.listRoom)

                    Text {
                        id: quiet
                        objectName: "dictationsQuiet"
                        visible: root.rows.length === 0
                        anchors.centerIn: parent
                        width: parent.width - Theme.scaled(24)
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        text: !Dictation.historyLoaded ? I18n.tr("Loading…")
                            : root.searching && search.text.trim() !== "" ? I18n.format("No dictation has “%1” in it", [search.text.trim()])
                            : I18n.tr("No dictations yet. Press F9 to dictate.")
                        textFormat: Text.PlainText
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textMid
                        Accessible.role: Accessible.StaticText
                        Accessible.name: text
                    }

                    // Only the rows in view (and some around them) exist: a
                    // thousand dictations don't build a thousand rows at once.
                    // The model diffs by key, so the refresh after typing, copying
                    // or deleting keeps the rows and the scroll position.
                    ListView {
                        id: list
                        objectName: "dictationsList"
                        visible: root.rows.length > 0
                        anchors.fill: parent
                        clip: true
                        interactive: contentHeight > height + 1
                        boundsBehavior: Flickable.StopAtBounds
                        reuseItems: true
                        cacheBuffer: 400
                        keyNavigationEnabled: false
                        model: ScriptModel {
                            values: root.rows
                            objectProp: "key"
                        }

                        delegate: Item {
                            id: row

                            required property var modelData
                            required property int index
                            readonly property Item entryItem: modelData.kind === "entry" ? holder.item as Item : null

                            // One that waits to be used again is only not drawn:
                            // the keyboard would still find it.
                            ListView.onPooled: visible = false
                            ListView.onReused: visible = true

                            width: list.width
                            height: holder.height + (modelData.kind === "entry" || modelData.kind === "suggestion" ? Theme.controlGap : 0)

                            Loader {
                                id: holder
                                width: parent.width
                                sourceComponent: row.modelData.kind === "entry" ? entryRow : row.modelData.kind === "day" ? dayRow
                                    : row.modelData.kind === "suggestion" ? suggestionRow : allRow
                            }

                            Component {
                                id: dayRow

                                Text {
                                    leftPadding: Theme.scaled(5.4)
                                    topPadding: Theme.scaled(4.5)
                                    bottomPadding: Theme.scaled(5.4)
                                    text: root.dayLabel(row.modelData.time || 0)
                                    lineHeightMode: Text.FixedHeight
                                    lineHeight: Theme.scaled(17.2)
                                    elide: Text.ElideRight
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.secondary
                                    font.weight: Theme.weightSemibold
                                    color: Theme.textDim
                                    Accessible.role: Accessible.Heading
                                    Accessible.name: text
                                }
                            }

                            Component {
                                id: suggestionRow

                                DictationSuggestion {
                                    objectName: "dictationSuggestion"
                                    suggestion: root.suggestion
                                    onAnswered: yes => {
                                        if (yes)
                                            Dictation.acceptSuggestion(suggestion);
                                        else
                                            Dictation.declineSuggestion(suggestion);
                                        resting.forceActiveFocus();
                                    }
                                }
                            }

                            Component {
                                id: allRow

                                AllDictations {
                                    objectName: "dictationsAll"
                                    kept: root.kept
                                    asking: root.clearing
                                    onAsked: on => root.clearing = on
                                    onCleared: {
                                        root.clearing = false;
                                        resting.forceActiveFocus();
                                        Dictation.clearHistory();
                                    }
                                }
                            }

                            Component {
                                id: entryRow

                                DictationEntry {
                                    id: shownEntry

                                    readonly property string entryId: row.modelData.id || ""
                                    objectName: "dictation-" + entryId
                                    entry: root.entries[entryId] || ({})
                                    icon: root.iconOf(entry.appClass)
                                    deleted: Dictation.discarded === entryId && entryId !== ""
                                    editing: root.editing === entryId && entryId !== ""
                                    draft: root.draft
                                    unfolded: root.unfolded[entryId] === true
                                    justCopied: root.copied === entryId && entryId !== ""
                                    rereading: Dictation.rereading === entryId && entryId !== ""
                                    current: root.atRow === row.index
                                    onTyped: Dictation.typeEntry(entryId)
                                    onCopied: {
                                        Dictation.copyEntry(entryId);
                                        root.copied = entryId;
                                        copiedReset.restart();
                                    }
                                    onChanged: root.change(entryId)
                                    onPlayed: Dictation.playEntry(entryId)
                                    onReread: Dictation.retranscribeEntry(entryId)
                                    onRemoved: root.remove(entryId)
                                    onRestored: root.restore(entryId)
                                    onFolded: root.unfolded = Object.assign({}, root.unfolded, { [entryId]: !unfolded })
                                    onDrafted: text => root.draft = text
                                    onSaved: root.stopChanging(true)
                                    onDropped: root.stopChanging(false)
                                    onStepped: key => root.step(row.index, key)
                                    onReached: {
                                        root.at = entryId;
                                        root.reveal(shownEntry);
                                    }
                                }
                            }
                        }
                    }

                    ScrollChrome {
                        id: chrome
                        anchors.fill: list
                        // Its thumb runs beside the dictations, not over them.
                        anchors.rightMargin: -Theme.scaled(7)
                        target: list
                        visible: list.visible && overflow
                        edgeColor: card.color
                    }
                }
            }

            OpticalRim {
                anchors.fill: parent
                z: 50
                radius: card.radius
            }
        }
    }

    // Pointer vs keyboard modality for focus rings (Common/FocusModality).
    FocusModalityObserver {}
}
