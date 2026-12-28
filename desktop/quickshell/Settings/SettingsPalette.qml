pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/PageColours.js" as PageColours
import "../Common/SettingsSearchData.js" as SearchData
import "../Panes"
import "../Popovers"
import "../Popovers/Drawer"

// Searching in Settings ("/", Ctrl+K, Ctrl+F, or typing in the window's search
// field): what is found takes the page's place while the field holds the
// keyboard. It finds pages, settings — showing each one's current value — and
// things to do, such as changing the password or running the system check.
// Enter goes to the row and highlights it; Ctrl+Enter flips a switch where it
// stands. The index is SettingsSearchData: rows, their hidden terms ("dnd",
// "vrr") and actions.
Item {
    id: root

    // The window's search field (Popovers/WellField).
    required property WellField field
    property int margin: Theme.scaled(11)
    property bool open: false
    property int selection: 0
    readonly property string query: open ? field.text.trim() : ""
    readonly property var entries: open ? number(build(query)) : []
    readonly property var choices: entries.filter(entry => entry.kind !== "heading")
    signal finished()
    signal moveRequested()

    visible: open
    Accessible.role: Accessible.Pane
    Accessible.name: I18n.tr("Search settings")

    onQueryChanged: selection = 0

    function show(text) {
        look(text);
        field.input.forceActiveFocus();
        field.input.cursorPosition = field.text.length;
    }

    // With this in the field; every page while it is empty.
    function look(text) {
        if (field.text !== text)
            field.text = text;
        if (!open) {
            selection = 0;
            resultsFlick.contentY = 0;
            open = true;
        }
    }

    // Away without moving the keyboard: something else was pressed.
    function put() {
        open = false;
        field.text = "";
    }

    function hide() {
        put();
        finished();
    }

    function handleKey(event) {
        if (event.key === Qt.Key_Down) {
            root.look(field.text);
            root.move(1);
        } else if (event.key === Qt.Key_Up) {
            root.move(-1);
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (root.open)
                root.activate(root.choices[root.selection], (event.modifiers & Qt.ControlModifier) !== 0);
            else
                root.look(field.text);
        } else if (event.key === Qt.Key_Escape && root.open) {
            root.hide();
        } else {
            return;
        }
        event.accepted = true;
    }

    function pageEntry(page) {
        return { kind: "page", title: page.label, crumb: page.group ? I18n.tr(page.group) : "",
            glyph: page.glyph, page: page.id, tab: "", key: "", anchor: "" };
    }

    // Each choice carries its position, so a delegate (which holds a copy
    // of its entry) can tell whether it is the selected one.
    function number(list) {
        let next = 0;
        return list.map(entry => entry.kind === "heading" ? entry
            : Object.assign({}, entry, { choice: next++ }));
    }

    function build(text) {
        const q = text.toLowerCase();
        const out = [];
        if (q === "") {
            out.push({ kind: "heading", title: I18n.tr("Pages") });
            for (const page of Settings.pages)
                out.push(pageEntry(page));
            return out;
        }
        const pages = [];
        for (const page of Settings.pages) {
            const words = [page.label, page.description].concat((page.tabs || []).map(tab => tab.label));
            if (words.join(" ").toLowerCase().indexOf(q) !== -1)
                pages.push(pageEntry(page));
        }
        const rows = SearchData.search(q, I18n.tr).slice(0, 8).map(row => ({
            kind: "row", title: I18n.tr(row.label),
            crumb: I18n.tr(row.pageLabel) + " › " + I18n.tr(row.group),
            glyph: Settings.pageInfo(row.page).glyph, page: row.page, tab: row.tab || "",
            key: row.key, anchor: row.anchor || row.key, widget: row.widget || "" }));
        const actions = SearchData.searchActions(q, I18n.tr).slice(0, 4).map(entry => ({
            kind: "action", title: I18n.tr(entry.label), crumb: I18n.tr(entry.crumb), glyph: "bolt",
            action: entry.action, page: entry.page || "", tab: entry.tab || "", anchor: entry.anchor || "" }));
        if (pages.length) {
            out.push({ kind: "heading", title: I18n.tr("Pages") });
            out.push(...pages.slice(0, 3));
        }
        if (rows.length) {
            out.push({ kind: "heading", title: I18n.tr("Settings") });
            out.push(...rows);
        }
        if (actions.length) {
            out.push({ kind: "heading", title: I18n.tr("Actions") });
            out.push(...actions);
        }
        return out;
    }

    // A keyed row's current value as a phrase: booleans by a switch, short
    // values as text, anything structured left unsaid.
    function valueOf(entry) {
        void Settings.revision;
        if (entry.kind !== "row" || !entry.key)
            return undefined;
        return Settings[entry.key];
    }

    function valueText(value) {
        if (value === undefined || value === null || typeof value === "boolean" || typeof value === "object")
            return "";
        const text = String(value);
        if (text.length > 22 || text.startsWith("#"))
            return "";
        return text.charAt(0).toUpperCase() + text.slice(1);
    }

    function go(page, tab) {
        if (tab)
            Settings.setTab(page, tab);
        Settings.page = page;
    }

    function highlight(key) {
        Settings.highlightKey = "";
        Settings.highlightKey = key;
    }

    function activate(entry, toggle) {
        if (!entry)
            return;
        if (toggle) {
            if (entry.kind === "row" && typeof valueOf(entry) === "boolean")
                Settings.set(entry.key, !Settings[entry.key]);
            return;
        }
        hide();
        if (entry.kind === "page") {
            Settings.selectPage(entry.page);
            Settings.announcement = I18n.format("%1 page.", [entry.title]);
            return;
        }
        if (entry.kind === "row") {
            if (entry.widget)
                Settings.openWidgetSettings(entry.widget);
            else
                go(entry.page, entry.tab);
            highlight(entry.anchor);
            Settings.announcement = I18n.format("%1, %2 row.", [entry.crumb, entry.title]);
            return;
        }
        run(entry);
    }

    function run(entry) {
        if (entry.page)
            go(entry.page, entry.tab);
        if (entry.anchor)
            highlight(entry.anchor);
        switch (entry.action) {
        case "software-update":
            Updates.show();
            break;
        case "system-check":
            Doctor.refresh();
            break;
        case "shuffle-wallpaper":
            Wallpaper.shuffle();
            Settings.announcement = I18n.tr("Shuffled the wallpaper.");
            break;
        case "back-up-now":
            if (Backup.configured && !Backup.running)
                Backup.backupNow();
            break;
        case "welcome":
            Welcome.show("");
            break;
        case "settings-file":
            Settings.saveNow();
            Qt.callLater(() => {
                Settings.closePanel();
                AppEnvironment.openDefault(Settings.filePath);
            });
            break;
        }
    }

    function move(delta) {
        if (choices.length === 0)
            return;
        selection = Math.max(0, Math.min(choices.length - 1, selection + delta));
        const item = results.itemFor(choices[selection]);
        if (item)
            resultsFlick.revealItem(item);
    }

    MouseArea {
        width: parent.width
        height: head.y + head.height
        cursorShape: Qt.SizeAllCursor
        onPressed: root.moveRequested()
    }

    PanelHead {
        id: head
        x: root.margin
        y: root.margin
        width: parent.width - x * 2
        glyph: "search"
        tint: PageColours.of("home")
        title: root.query === "" ? I18n.tr("All settings") : I18n.format("“%1”", [root.query])
        detail: root.query === "" ? I18n.tr("Type to find a setting")
            : root.choices.length === 1 ? I18n.tr("1 found") : I18n.format("%1 found", [root.choices.length])
        closeName: I18n.tr("Close")
        onClosed: Settings.closePanel()
    }

    Flickable {
        id: resultsFlick
        x: root.margin
        y: head.y + head.height
        width: parent.width - x
        height: Math.max(0, foot.y - y)
        contentHeight: results.implicitHeight + root.margin
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        function revealItem(item) {
            const top = item.mapToItem(results, 0, 0).y;
            // The first of a group brings its name along.
            const wanted = top - Theme.scaled(24);
            if (wanted < contentY)
                contentY = Math.max(0, wanted);
            else if (top + item.height > contentY + height)
                contentY = top + item.height - height + Theme.scaled(6);
        }

        Column {
            id: results
            width: parent.width - root.margin

            function itemFor(entry) {
                const index = root.entries.indexOf(entry);
                return index < 0 ? null : resultRepeater.itemAt(index);
            }

            Repeater {
                id: resultRepeater
                model: root.entries

                delegate: Item {
                    id: result
                    required property var modelData
                    required property int index
                    readonly property bool heading: modelData.kind === "heading"
                    readonly property bool selected: !heading && modelData.choice === root.selection
                    readonly property var value: root.valueOf(modelData)
                    // A group's results are one tile, each drawing its part.
                    readonly property bool first: !heading && root.entries[index - 1]?.kind === "heading"
                    readonly property bool last: !heading && (index === root.entries.length - 1
                        || root.entries[index + 1]?.kind === "heading")
                    readonly property int inset: Theme.scaled(3)

                    width: results.width
                    height: heading ? caption.implicitHeight
                        : Theme.scaled(40) + (first ? inset : 0) + (last ? inset : 0)

                    PaneCaption {
                        id: caption
                        visible: result.heading
                        first: result.index === 0
                        text: result.heading ? result.modelData.title : ""
                    }

                    Rectangle {
                        visible: !result.heading
                        anchors.fill: parent
                        color: Theme.controlTile
                        topLeftRadius: result.first ? Theme.controlTileRadius : 0
                        topRightRadius: topLeftRadius
                        bottomLeftRadius: result.last ? Theme.controlTileRadius : 0
                        bottomRightRadius: bottomLeftRadius
                    }

                    Rectangle {
                        visible: !result.heading
                        x: result.inset
                        y: result.first ? result.inset : 0
                        width: parent.width - x * 2
                        height: Theme.scaled(40)
                        radius: Theme.concentricRadius(Theme.controlTileRadius, result.inset)
                        color: result.selected || resultMouse.containsMouse ? Theme.controlTileHover : "transparent"
                        border.width: result.selected ? Theme.chosenEdge : 0
                        border.color: Theme.chosenInk
                        Accessible.role: Accessible.ListItem
                        Accessible.name: result.heading ? "" : result.modelData.title + ", " + result.modelData.crumb
                        Accessible.selected: result.selected
                        Accessible.onPressAction: root.activate(result.modelData, false)

                        ControlMark {
                            id: glyphTile
                            x: Theme.scaled(9.5)
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.scaled(26)
                            glyph: result.modelData.glyph || "search"
                            glyphSize: Theme.scaled(15, Theme.typeScale)
                            tint: PageColours.of(result.modelData.page || "home")
                            on: true
                        }
                        Column {
                            anchors.left: glyphTile.right
                            anchors.leftMargin: Theme.scaled(9.5)
                            anchors.right: trailing.left
                            anchors.rightMargin: Theme.controlSpacing
                            anchors.verticalCenter: parent.verticalCenter

                            Text {
                                width: parent.width
                                text: result.modelData.title || ""
                                elide: Text.ElideRight
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.primary
                                font.weight: Theme.weightSemibold
                                color: Theme.textHi
                                Accessible.ignored: true
                            }
                            Text {
                                width: parent.width
                                visible: text !== ""
                                text: result.modelData.crumb || ""
                                elide: Text.ElideRight
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.secondary
                                color: Theme.textMid
                                Accessible.ignored: true
                            }
                        }
                        Item {
                            id: trailing
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.scaled(10)
                            anchors.verticalCenter: parent.verticalCenter
                            width: toggle.visible ? toggle.width : valueLabel.visible ? valueLabel.implicitWidth : go.width
                            height: parent.height

                            Toggle {
                                id: toggle
                                visible: typeof result.value === "boolean"
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                checked: result.value === true
                                accessibleName: result.modelData.title
                                onToggled: root.activate(result.modelData, true)
                            }
                            Text {
                                id: valueLabel
                                visible: !toggle.visible && text !== ""
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.valueText(result.value)
                                font.family: Theme.fontMenu
                                font.pixelSize: Theme.typography.secondary
                                font.features: Theme.tabularNumberFeatures
                                color: Theme.textMid
                            }
                            Sym {
                                id: go
                                visible: !toggle.visible && !valueLabel.visible
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                name: "chevron-right"
                                size: Theme.iconMedium
                                color: Theme.textMid
                            }
                        }
                        MouseArea {
                            id: resultMouse
                            anchors.fill: parent
                            anchors.rightMargin: toggle.visible ? trailing.width + Theme.scaled(14) : 0
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.activate(result.modelData, false)
                        }
                    }
                }
            }

            Text {
                visible: root.query !== "" && root.choices.length === 0
                width: parent.width
                padding: Theme.scaled(10)
                text: I18n.format("Nothing matches “%1”. Try a setting’s name, its group, or a page.", [root.query])
                wrapMode: Text.Wrap
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.primary
                color: Theme.textMid
            }
        }
    }

    ScrollChrome {
        anchors.fill: resultsFlick
        target: resultsFlick
        visible: overflow
        edgeColor: Theme.appSurface
    }

    Item {
        id: foot
        anchors.bottom: parent.bottom
        width: parent.width
        height: Theme.scaled(35)

        Rectangle {
            width: parent.width
            height: 1
            color: Theme.hairlineSoft
        }
        Row {
            x: root.margin + Theme.scaled(4)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.scaled(13)

            Repeater {
                model: [
                    { keys: ["↑", "↓"], verb: I18n.tr("Choose") },
                    { keys: ["Enter"], verb: I18n.tr("Open") },
                    { keys: ["Ctrl", "Enter"], verb: I18n.tr("Switch on or off") },
                    { keys: ["Esc"], verb: I18n.tr("Back") }
                ]
                delegate: Row {
                    id: hint
                    required property var modelData
                    spacing: Theme.scaled(4)

                    Repeater {
                        model: hint.modelData.keys
                        delegate: KeyCap {
                            required property string modelData
                            anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                            label: modelData
                        }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: hint.modelData.verb
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                        color: Theme.textMid
                    }
                }
            }
        }
    }
}
