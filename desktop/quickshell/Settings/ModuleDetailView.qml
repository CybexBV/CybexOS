pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/SettingsHelpers.js" as SettingsHelpers

// Built-in options shared by the bar editor and standalone detail view.
// The detail policy control lives here (storage stays in Settings.mods);
// everything else reads and writes Settings.modOpts through setModuleOption.
SettingsPage {
    id: view

    required property string moduleId
    required property string moduleName
    property bool hasDetail: false
    // The editor supplies the heading and scroll container when embedded.
    property bool inlineMode: false
    // The Island draws some of these itself: how an icon folds, which quick
    // actions come out beside the clock and the date have no say there.
    property bool island: false
    signal backRequested()

    readonly property var indicatorMeta: {
        const out = {};
        for (const action of SettingsHelpers.INDICATOR_ACTION_CHOICES)
            out[action.id] = action;
        return out;
    }
    property int indicatorDragIndex: -1
    property int indicatorDropIndex: -1
    readonly property bool indicatorDragActive: indicatorDragIndex !== -1
    readonly property int indicatorRowPitch: 36

    readonly property var opts: Settings.modOpts[moduleId] ?? ({})
    // The old options component can survive one binding update while switching widgets.
    // Actions this installation cannot run are not shown (and cannot be
    // dragged), but keep their saved place; see mergeIndicatorOrder.
    readonly property var indicatorOrder: SettingsHelpers.availableIndicatorIds(
        opts.order || [], Dictation.available)
    readonly property var indicatorEnabledIds: opts.enabled || []
    onModuleIdChanged: {
        cancelIndicatorDrag();
        flushSettling();
    }
    readonly property var optDefaults: Settings.defaults.modOpts[moduleId] ?? ({})
    readonly property var modEntry: {
        const mods = Settings.mods;
        for (const col of ["left", "center", "right"]) {
            const hit = mods[col].find(m => m.id === view.moduleId);
            if (hit)
                return hit;
        }
        return { detail: "auto" };
    }

    function focusFirst() {
        if (!view.inlineMode)
            backAction.forceActiveFocus();
    }

    function optDirty(key) {
        return view.optValue(key) !== view.optDefaults[key];
    }

    function setOpt(key, value) {
        Settings.setModuleOption(view.moduleId, key, value);
    }

    function resetOpt(key) {
        view.dropSettling(key);
        Settings.setModuleOption(view.moduleId, key, view.optDefaults[key]);
    }

    // Sliders report every step of a drag, and each modOpts write clones and
    // normalizes every option and notifies every consumer (the calendar's
    // look-ahead respawns its event helper). Hold the dragged value here and
    // store it where the drag rests.
    property var settlingOpts: ({})
    property string settlingModule: ""

    function optValue(key) {
        return Object.prototype.hasOwnProperty.call(view.settlingOpts, key)
            ? view.settlingOpts[key] : view.opts[key];
    }

    function settleOpt(key, value) {
        if (view.settlingModule !== view.moduleId)
            view.flushSettling();
        const next = Object.assign({}, view.settlingOpts);
        next[key] = value;
        view.settlingModule = view.moduleId;
        view.settlingOpts = next;
        optSettle.restart();
    }

    function dropSettling(key) {
        if (!Object.prototype.hasOwnProperty.call(view.settlingOpts, key))
            return;
        const next = Object.assign({}, view.settlingOpts);
        delete next[key];
        view.settlingOpts = next;
    }

    function flushSettling() {
        optSettle.stop();
        const changes = view.settlingOpts;
        const id = view.settlingModule;
        view.settlingOpts = {};
        view.settlingModule = "";
        if (id !== "" && Object.keys(changes).length > 0)
            Settings.setModuleOptions(id, changes);
    }

    Timer {
        id: optSettle
        interval: 300
        onTriggered: view.flushSettling()
    }

    Component.onDestruction: flushSettling()

    function indicatorEnabled(id) {
        return view.indicatorEnabledIds.indexOf(id) !== -1;
    }

    function setIndicatorEnabled(id, enabled) {
        let next = view.indicatorEnabledIds.filter(candidate => candidate !== id);
        if (enabled)
            next.push(id);
        // Store enablement in the saved order, hidden actions included, so
        // hand-edited settings remain readable and deterministic.
        next = (view.opts.order || []).filter(candidate => next.indexOf(candidate) !== -1);
        view.setOpt("enabled", next);
    }

    function beginIndicatorDrag(index) {
        indicatorDragIndex = index;
        indicatorDropIndex = index;
        const id = view.indicatorOrder[index];
        Settings.announcement = I18n.format("%1 picked up. Use arrow keys to move.",
            [I18n.tr(view.indicatorMeta[id].label)]);
    }

    function moveIndicatorDrop(delta) {
        if (!indicatorDragActive)
            return;
        indicatorDropIndex = Math.max(0, Math.min(view.indicatorOrder.length - 1,
            indicatorDropIndex + delta));
    }

    function cancelIndicatorDrag() {
        indicatorDragIndex = -1;
        indicatorDropIndex = -1;
    }

    function commitIndicatorDrag() {
        if (!indicatorDragActive)
            return;
        const from = indicatorDragIndex;
        const to = indicatorDropIndex;
        const ids = view.indicatorOrder.slice();
        const moved = ids[from];
        cancelIndicatorDrag();
        if (from === to)
            return;
        ids.splice(from, 1);
        ids.splice(to, 0, moved);
        view.setOpt("order", SettingsHelpers.mergeIndicatorOrder(ids, view.opts.order || []));
        Settings.announcement = I18n.format("%1 moved to position %2.",
            [I18n.tr(view.indicatorMeta[moved].label), to + 1]);
    }

    Column {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Theme.settingsRowSpacing

        Row {
            visible: !view.inlineMode
            height: visible ? implicitHeight : 0
            spacing: Theme.settingsContentSpacing

            SettingsAction {
                id: backAction
                text: I18n.tr("Widgets")
                glyph: "arrow_back"
                Accessible.name: I18n.tr("Back to widgets")
                onTriggered: view.backRequested()
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: view.moduleName
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.title
                font.weight: Theme.weightSemibold
                color: Theme.textHi
            }
        }

        SectionHeader {
            visible: !view.inlineMode
            label: I18n.tr("OPTIONS")
        }

        PickerRow {
            visible: view.hasDetail
            width: parent.width
            label: I18n.tr("Detail")
            model: [
                { value: "auto", label: I18n.tr("Auto") },
                { value: "prefer", label: I18n.tr("Prefer detail") },
                { value: "compact", label: I18n.tr("Always compact") }
            ]
            current: view.modEntry.detail
            dirty: view.modEntry.detail !== "auto"
            onPicked: value => Settings.setModuleDetail(view.moduleId, value)
            onResetRequested: Settings.setModuleDetail(view.moduleId, "auto")
        }

        Loader {
            id: optionsLoader
            width: parent.width

            // Detail and the first option are rows of one list. The first
            // row of the options column draws no rule of its own (it sits at
            // the top of its column), so draw the one between them here.
            Rectangle {
                visible: view.hasDetail && optionsLoader.item !== null
                x: Theme.settingsMarkInset
                y: -Math.ceil(Theme.settingsRowSpacing / 2) - 1
                width: Math.max(0, parent.width - x)
                height: 1
                color: Theme.hairlineSoft
            }

            sourceComponent: {
                switch (view.moduleId) {
                case "ws": return wsOptions;
                case "control": return controlOptions;
                case "media": return mediaOptions;
                case "indicators": return indicatorsOptions;
                case "clock": return clockOptions;
                case "weather": return weatherOptions;
                case "notes": return notesOptions;
                case "notifications": return notificationsOptions;
                case "vol": return volOptions;
                case "batt": return battOptions;
                case "updates": return updatesOptions;
                case "tray": return trayOptions;
                default: return null;
                }
            }
        }
    }

    Component {
        id: indicatorsOptions

        Column {
            spacing: Theme.settingsGroupSpacing

            SettingsGroup {
                width: parent.width
                visible: !view.island
                title: I18n.tr("Behaviour")

                PickerRow {
                    width: parent.width
                    label: I18n.tr("Visibility")
                    model: [
                        { value: "hover", label: I18n.tr("Clock hover") },
                        { value: "always", label: I18n.tr("Always show") },
                        { value: "active", label: I18n.tr("Active only") }
                    ]
                    current: view.opts.mode
                    dirty: view.optDirty("mode")
                    onPicked: value => view.setOpt("mode", value)
                    onResetRequested: view.resetOpt("mode")
                }
            }

            SettingsGroup {
                width: parent.width
                visible: !view.island
                title: I18n.tr("Actions")

                SettingsHint {
                    width: parent.width
                    text: Dictation.available
                        ? I18n.tr("Drag to reorder. Hidden recording and dictation controls still return while active so they can be stopped.")
                        : I18n.tr("Drag to reorder. Hidden recording controls still return while active so they can be stopped.")
                }

                Item {
                    width: parent.width
                    height: view.indicatorOrder.length * view.indicatorRowPitch

                    Column {
                        width: parent.width
                        spacing: 2

                        Repeater {
                            id: indicatorActionRepeater
                            model: view.indicatorOrder

                            delegate: Rectangle {
                                id: indicatorRow

                                required property string modelData
                                required property int index
                                readonly property var meta: view.indicatorMeta[modelData]
                                readonly property bool shown: view.indicatorEnabled(modelData)
                                readonly property bool dragged: view.indicatorDragIndex === index

                                width: parent.width
                                height: view.indicatorRowPitch - 2
                                radius: Theme.rowRadius
                                color: "transparent"
                                opacity: dragged ? 0.35 : 1
                                border.width: Theme.focusWidth(activeFocus)
                                border.color: Theme.focusRing
                                activeFocusOnTab: index === 0
                                Accessible.role: Accessible.ListItem
                                Accessible.name: I18n.format("%1 indicator", [I18n.tr(meta.label)])
                                Accessible.description: view.indicatorDragActive
                                    ? I18n.tr("Drag in progress") : I18n.tr("Press Space to pick up")
                                Accessible.selected: dragged
                                Accessible.onPressAction: {
                                    if (view.indicatorDragActive)
                                        view.commitIndicatorDrag();
                                    else
                                        view.beginIndicatorDrag(index);
                                }

                                Keys.onPressed: event => {
                                    if (event.key === Qt.Key_Space) {
                                        if (view.indicatorDragActive)
                                            view.commitIndicatorDrag();
                                        else
                                            view.beginIndicatorDrag(index);
                                        event.accepted = true;
                                    } else if (event.key === Qt.Key_Escape
                                            && view.indicatorDragActive) {
                                        view.cancelIndicatorDrag();
                                        event.accepted = true;
                                    } else if (view.indicatorDragActive
                                            && (event.key === Qt.Key_Up
                                                || event.key === Qt.Key_Down)) {
                                        view.moveIndicatorDrop(event.key === Qt.Key_Up ? -1 : 1);
                                        event.accepted = true;
                                    } else if (!view.indicatorDragActive
                                            && (event.key === Qt.Key_Up
                                                || event.key === Qt.Key_Down)) {
                                        const next = indicatorActionRepeater.itemAt(index
                                            + (event.key === Qt.Key_Up ? -1 : 1));
                                        if (next)
                                            next.forceActiveFocus();
                                        event.accepted = true;
                                    }
                                }

                                MouseArea {
                                    id: indicatorDragArea
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    anchors.right: indicatorToggle.left
                                    cursorShape: view.indicatorDragActive
                                        ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                    preventStealing: true
                                    property real pressY

                                    onPressed: mouse => pressY = mouse.y
                                    onPositionChanged: mouse => {
                                        if (!view.indicatorDragActive) {
                                            if (Math.abs(mouse.y - pressY) < 4)
                                                return;
                                            view.beginIndicatorDrag(indicatorRow.index);
                                        }
                                        const local = indicatorDragArea.mapToItem(
                                            indicatorRow.parent, mouse.x, mouse.y);
                                        view.indicatorDropIndex = Math.max(0, Math.min(
                                            view.indicatorOrder.length - 1,
                                            Math.floor(local.y / view.indicatorRowPitch)));
                                    }
                                    onReleased: {
                                        if (view.indicatorDragActive)
                                            view.commitIndicatorDrag();
                                    }
                                    onCanceled: view.cancelIndicatorDrag()
                                    onClicked: indicatorRow.forceActiveFocus()
                                }

                                // The rule between rows, as SettingsRow draws it.
                                Rectangle {
                                    visible: indicatorRow.index > 0
                                    x: Theme.settingsMarkInset
                                    y: -2
                                    width: Math.max(0, parent.width - x)
                                    height: 1
                                    color: Theme.hairlineSoft
                                }

                                // The grip sits in the modified-mark gutter so
                                // the icon and name line up with row labels.
                                Sym {
                                    id: indicatorHandle
                                    x: Math.max(0, Math.round((Theme.settingsMarkInset - width) / 2) - 1)
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: "drag_indicator"
                                    size: Theme.iconSmall
                                    color: Theme.textDim
                                }

                                Sym {
                                    id: indicatorGlyph
                                    x: Theme.settingsMarkInset
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: indicatorRow.meta.glyph
                                    size: Theme.iconMedium
                                    color: indicatorRow.shown ? Theme.icon : Theme.textFaint
                                }

                                Text {
                                    id: indicatorLabel
                                    anchors.left: indicatorGlyph.right
                                    anchors.leftMargin: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 130
                                    text: indicatorRow.meta.label
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.control
                                    font.weight: Theme.weightMedium
                                    color: indicatorRow.shown ? Theme.textHi : Theme.textLow
                                    elide: Text.ElideRight
                                }

                                Text {
                                    anchors.left: indicatorLabel.right
                                    anchors.leftMargin: 8
                                    anchors.right: indicatorToggle.left
                                    anchors.rightMargin: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: indicatorRow.shown ? "available"
                                        : (indicatorRow.modelData === "dictation"
                                            || indicatorRow.modelData === "recording")
                                            ? "hidden at rest · shown while active" : "hidden"
                                    font.family: Theme.fontMenu
                                    font.pixelSize: Theme.typography.secondary
                                    color: Theme.textDim
                                    elide: Text.ElideRight
                                }

                                Toggle {
                                    id: indicatorToggle
                                    // Ends where every row's control ends,
                                    // clear of the reset column.
                                    anchors.right: parent.right
                                    anchors.rightMargin: Theme.chipHeight + 2
                                    anchors.verticalCenter: parent.verticalCenter
                                    metrics: Theme.switchCompact
                                    checked: indicatorRow.shown
                                    accessibleName: I18n.format("Show %1", [I18n.tr(indicatorRow.meta.label)])
                                    onToggled: value => view.setIndicatorEnabled(
                                        indicatorRow.modelData, value)
                                }
                            }
                        }
                    }

                    Rectangle {
                        visible: view.indicatorDragActive
                        x: 2
                        width: parent.width - 4
                        height: 2
                        radius: 1
                        y: Math.max(0, view.indicatorDropIndex) * view.indicatorRowPitch - 1
                            + (view.indicatorDropIndex > view.indicatorDragIndex
                                ? view.indicatorRowPitch - 2 : 0)
                        color: Theme.accent
                        z: 10
                    }
                }
            }

            // Dictation's own choices have a page under Assistant; the
            // indicator only points there.
            SettingsGroup {
                visible: Dictation.available
                width: parent.width
                title: I18n.tr("Dictation")

                ValueRow {
                    width: parent.width
                    label: I18n.tr("Speech model, words, tidy-up and history")
                    value: ""

                    SettingsAction {
                        text: I18n.tr("Dictation settings")
                        glyph: "arrow_forward"
                        onTriggered: Settings.showPanel("dictation")
                    }
                }
            }

            SettingsGroup {
                width: parent.width
                title: I18n.tr("Screen recording")

                PickerRow {
                    width: parent.width
                    label: I18n.tr("Capture")
                    model: [
                        { value: "region", label: I18n.tr("Region") },
                        { value: "window", label: I18n.tr("Window") },
                        { value: "screen", label: I18n.tr("Screen") }
                    ]
                    current: view.opts.recordingMode
                    dirty: view.optDirty("recordingMode")
                    onPicked: value => view.setOpt("recordingMode", value)
                    onResetRequested: view.resetOpt("recordingMode")
                }

                SwitchRow {
                    width: parent.width
                    label: I18n.tr("Elapsed time")
                    description: I18n.tr("Show the running duration beside the recording icon")
                    checked: view.opts.recordingShowElapsed
                    dirty: view.optDirty("recordingShowElapsed")
                    onToggled: value => view.setOpt("recordingShowElapsed", value)
                    onResetRequested: view.resetOpt("recordingShowElapsed")
                }
            }

            SettingsGroup {
                width: parent.width
                title: I18n.tr("Reminders")

                PickerRow {
                    width: parent.width
                    label: I18n.tr("Active display")
                    model: [
                        { value: "icon", label: I18n.tr("Icon") },
                        { value: "count", label: I18n.tr("Count") }
                    ]
                    current: view.opts.reminderDisplay
                    dirty: view.optDirty("reminderDisplay")
                    onPicked: value => view.setOpt("reminderDisplay", value)
                    onResetRequested: view.resetOpt("reminderDisplay")
                }

                PickerRow {
                    width: parent.width
                    label: I18n.tr("Primary click")
                    model: [
                        { value: "list", label: I18n.tr("Open list") },
                        { value: "quick-add", label: I18n.tr("Quick add") }
                    ]
                    current: view.opts.reminderClick
                    dirty: view.optDirty("reminderClick")
                    onPicked: value => view.setOpt("reminderClick", value)
                    onResetRequested: view.resetOpt("reminderClick")
                }

                PickerRow {
                    width: parent.width
                    label: I18n.tr("Quick add")
                    model: [5, 15, 30, 60].map(minutes =>
                        ({ value: minutes, label: I18n.format("%1 min", [minutes]) }))
                    current: view.opts.reminderMinutes
                    dirty: view.optDirty("reminderMinutes")
                    onPicked: value => view.setOpt("reminderMinutes", value)
                    onResetRequested: view.resetOpt("reminderMinutes")
                }
            }

            SettingsGroup {
                width: parent.width
                title: I18n.tr("Night light")

                PickerRow {
                    width: parent.width
                    label: I18n.tr("At sign-in")
                    model: [
                        { value: "remember", label: I18n.tr("Remember") },
                        { value: "off", label: I18n.tr("Off") },
                        { value: "on", label: I18n.tr("On") }
                    ]
                    current: view.opts.nightLightStartup
                    dirty: view.optDirty("nightLightStartup")
                    onPicked: value => view.setOpt("nightLightStartup", value)
                    onResetRequested: view.resetOpt("nightLightStartup")
                }

                ResponsiveActionRow {
                    width: parent.width
                    description: I18n.tr("Warmth lives with night light on the Displays page")

                    SettingsAction {
                        text: I18n.tr("Night light settings")
                        glyph: "arrow_forward"
                        onTriggered: Settings.showSetting("displays", "nightLight", "")
                    }
                }
            }

            SettingsGroup {
                width: parent.width
                title: I18n.tr("Focus")

                PickerRow {
                    width: parent.width
                    label: I18n.tr("At sign-in")
                    model: [
                        { value: "remember", label: I18n.tr("Remember") },
                        { value: "off", label: I18n.tr("Off") },
                        { value: "on", label: I18n.tr("On") }
                    ]
                    current: view.opts.dndStartup
                    dirty: view.optDirty("dndStartup")
                    onPicked: value => view.setOpt("dndStartup", value)
                    onResetRequested: view.resetOpt("dndStartup")
                }

                PickerRow {
                    width: parent.width
                    label: I18n.tr("Primary click")
                    model: [
                        { value: "always", label: I18n.tr("Until off") },
                        { value: "1h", label: I18n.tr("1 hour") },
                        { value: "quiet-boundary", label: I18n.tr("Quiet boundary") }
                    ]
                    current: view.opts.dndDefaultMode
                    dirty: view.optDirty("dndDefaultMode")
                    onPicked: value => view.setOpt("dndDefaultMode", value)
                    onResetRequested: view.resetOpt("dndDefaultMode")
                }

                ResponsiveActionRow {
                    width: parent.width
                    description: I18n.tr("Quiet hours live on the Notifications page")

                    SettingsAction {
                        text: I18n.tr("Quiet-hours settings")
                        glyph: "arrow_forward"
                        onTriggered: Settings.page = "notifications"
                    }
                }
            }

            SettingsGroup {
                width: parent.width
                title: I18n.tr("Stay awake")

                PickerRow {
                    width: parent.width
                    label: I18n.tr("At sign-in")
                    model: [
                        { value: "remember", label: I18n.tr("Remember") },
                        { value: "off", label: I18n.tr("Off") },
                        { value: "on", label: I18n.tr("On") }
                    ]
                    current: view.opts.idleStartup
                    hint: I18n.tr("Sign-in policy applies after login or reboot. Restarting only the menubar resumes its current state and original deadline.")
                    dirty: view.optDirty("idleStartup")
                    onPicked: value => view.setOpt("idleStartup", value)
                    onResetRequested: view.resetOpt("idleStartup")
                }

                PickerRow {
                    width: parent.width
                    label: I18n.tr("Primary click")
                    model: [
                        { value: "30m", label: I18n.tr("30 min") },
                        { value: "1h", label: I18n.tr("1 hour") },
                        { value: "unplugged", label: I18n.tr("Until unplugged") },
                        { value: "always", label: I18n.tr("Until off") }
                    ]
                    current: view.opts.idleDefaultMode
                    dirty: view.optDirty("idleDefaultMode")
                    onPicked: value => view.setOpt("idleDefaultMode", value)
                    onResetRequested: view.resetOpt("idleDefaultMode")
                }

                SwitchRow {
                    width: parent.width
                    label: I18n.tr("Time remaining")
                    description: I18n.tr("Show the remaining time directly beside a timed icon")
                    checked: view.opts.idleShowRemaining
                    dirty: view.optDirty("idleShowRemaining")
                    onToggled: value => view.setOpt("idleShowRemaining", value)
                    onResetRequested: view.resetOpt("idleShowRemaining")
                }

            }
        }
    }

    Component {
        id: wsOptions

        Column {
            spacing: Theme.settingsRowSpacing

            SliderRow {
                width: parent.width
                label: I18n.tr("Min slots")
                min: 1
                max: 10
                step: 1
                value: view.optValue("minSlots")
                unit: ""
                dirty: view.optDirty("minSlots")
                onMoved: value => view.settleOpt("minSlots", value)
                onResetRequested: view.resetOpt("minSlots")
            }

            SwitchRow {
                width: parent.width
                label: I18n.tr("Hide empty")
                description: I18n.tr("Only show workspaces that have windows")
                checked: view.opts.hideEmpty
                dirty: view.optDirty("hideEmpty")
                onToggled: value => view.setOpt("hideEmpty", value)
                onResetRequested: view.resetOpt("hideEmpty")
            }

            PickerRow {
                width: parent.width
                label: I18n.tr("Style")
                model: [
                    { value: "numbers", label: I18n.tr("Numbers") },
                    { value: "dots", label: I18n.tr("Dots") }
                ]
                current: view.opts.style
                dirty: view.optDirty("style")
                onPicked: value => view.setOpt("style", value)
                onResetRequested: view.resetOpt("style")
            }
        }
    }

    Component {
        id: mediaOptions

        Column {
            spacing: Theme.settingsRowSpacing

            PickerRow {
                width: parent.width
                label: I18n.tr("Title")
                model: [
                    { value: "title-artist", label: I18n.tr("Title — Artist") },
                    { value: "title", label: I18n.tr("Title") },
                    { value: "artist-title", label: I18n.tr("Artist — Title") }
                ]
                current: view.opts.titleFormat
                dirty: view.optDirty("titleFormat")
                onPicked: value => view.setOpt("titleFormat", value)
                onResetRequested: view.resetOpt("titleFormat")
            }

            SliderRow {
                width: parent.width
                label: I18n.tr("Max width")
                min: 120
                max: 360
                step: 20
                value: view.optValue("maxWidth")
                dirty: view.optDirty("maxWidth")
                onMoved: value => view.settleOpt("maxWidth", value)
                onResetRequested: view.resetOpt("maxWidth")
            }
        }
    }

    Component {
        id: clockOptions

        Column {
            spacing: Theme.settingsRowSpacing

            SwitchRow {
                width: parent.width
                label: I18n.tr("Seconds")
                description: I18n.tr("Tick every second instead of every minute")
                checked: view.opts.seconds
                dirty: view.optDirty("seconds")
                onToggled: value => view.setOpt("seconds", value)
                onResetRequested: view.resetOpt("seconds")
            }

            SwitchRow {
                width: parent.width
                visible: !view.island
                label: I18n.tr("Date")
                description: I18n.tr("Show the date next to the time")
                checked: view.opts.showDate
                dirty: view.optDirty("showDate")
                onToggled: value => view.setOpt("showDate", value)
                onResetRequested: view.resetOpt("showDate")
            }

            PickerRow {
                width: parent.width
                label: I18n.tr("Date format")
                model: ["ddd dd", "ddd d MMM", "dd MMM", "dd-MM"].map(fmt =>
                    ({ value: fmt, label: I18n.formatDate(new Date(), fmt) }))
                current: view.opts.dateFormat
                dirty: view.optDirty("dateFormat")
                onPicked: value => view.setOpt("dateFormat", value)
                onResetRequested: view.resetOpt("dateFormat")
            }

            SwitchRow {
                width: parent.width
                label: I18n.tr("Events")
                description: I18n.tr("Show upcoming system-calendar events in the popover")
                checked: view.opts.showEvents
                dirty: view.optDirty("showEvents")
                onToggled: value => view.setOpt("showEvents", value)
                onResetRequested: view.resetOpt("showEvents")
            }

            SliderRow {
                visible: view.opts.showEvents
                width: parent.width
                label: I18n.tr("Look ahead")
                min: 1
                max: 31
                step: 1
                value: view.optValue("daysAhead")
                unit: value === 1 ? "day" : "days"
                valueWidth: 62
                dirty: view.optDirty("daysAhead")
                onMoved: value => view.settleOpt("daysAhead", value)
                onResetRequested: view.resetOpt("daysAhead")
            }

            SliderRow {
                visible: view.opts.showEvents
                width: parent.width
                label: I18n.tr("Refresh")
                min: 5
                max: 60
                step: 5
                value: view.optValue("pollMins")
                unit: "min"
                // Match Look ahead so both tracks end at the same edge.
                valueWidth: 62
                dirty: view.optDirty("pollMins")
                onMoved: value => view.settleOpt("pollMins", value)
                onResetRequested: view.resetOpt("pollMins")
            }

            ResponsiveActionRow {
                visible: view.opts.showEvents
                width: parent.width
                description: I18n.tr("Add or remove calendar accounts")

                SettingsAction {
                    text: I18n.tr("Online accounts")
                    glyph: "manage_accounts"
                    onTriggered: Calendar.manageAccounts()
                }
            }

            SettingsHint {
                width: parent.width
                text: I18n.tr("12/24-hour time is set on the Region & formats page. Account sign-in is handled by GNOME Online Accounts; credentials never enter Quickshell.")
            }
        }
    }

    Component {
        id: weatherOptions

        Column {
            spacing: Theme.settingsRowSpacing

            WeatherLocationPicker {
                property string searchAnchor: "weather-location"
                width: parent.width
            }

            SliderRow {
                width: parent.width
                label: I18n.tr("Update every")
                min: 5
                max: 60
                step: 5
                value: view.optValue("pollMins")
                unit: "min"
                dirty: view.optDirty("pollMins")
                onMoved: value => view.settleOpt("pollMins", value)
                onResetRequested: view.resetOpt("pollMins")
            }
        }
    }

    Component {
        id: notesOptions

        Column {
            spacing: Theme.settingsRowSpacing

            PickerRow {
                width: parent.width
                label: I18n.tr("Title provider")
                model: [
                    { value: "off", label: I18n.tr("Off") },
                    { value: "codex", label: I18n.tr("Codex CLI") },
                    { value: "claude", label: I18n.tr("Claude Code CLI") }
                ]
                current: view.opts.titleProvider
                hint: view.opts.titleProvider === "off"
                    ? "Titles stay local. Choose a CLI to enable Generate in the note editor."
                    : "Uses your existing CLI sign-in. Text is sent when you click Generate or leave a note untitled, up to 12,000 characters."
                dirty: view.optDirty("titleProvider")
                onPicked: value => view.setOpt("titleProvider", value)
                onResetRequested: view.resetOpt("titleProvider")
            }

            PickerRow {
                visible: view.opts.titleProvider === "codex"
                width: parent.width
                label: I18n.tr("Codex model")
                model: SettingsHelpers.NOTE_CODEX_MODEL_CHOICES
                current: view.opts.codexModel
                dirty: view.optDirty("codexModel")
                onPicked: value => view.setOpt("codexModel", value)
                onResetRequested: view.resetOpt("codexModel")
            }

            PickerRow {
                visible: view.opts.titleProvider === "codex"
                width: parent.width
                label: I18n.tr("Effort")
                model: SettingsHelpers.NOTE_CODEX_EFFORT_CHOICES
                current: view.opts.codexEffort
                dirty: view.optDirty("codexEffort")
                onPicked: value => view.setOpt("codexEffort", value)
                onResetRequested: view.resetOpt("codexEffort")
            }

            PickerRow {
                visible: view.opts.titleProvider === "claude"
                width: parent.width
                label: I18n.tr("Claude model")
                model: SettingsHelpers.NOTE_CLAUDE_MODEL_CHOICES
                current: view.opts.claudeModel
                dirty: view.optDirty("claudeModel")
                onPicked: value => view.setOpt("claudeModel", value)
                onResetRequested: view.resetOpt("claudeModel")
            }

            PickerRow {
                visible: view.opts.titleProvider === "claude"
                width: parent.width
                label: I18n.tr("Effort")
                model: SettingsHelpers.NOTE_CLAUDE_EFFORT_CHOICES
                current: view.opts.claudeEffort
                dirty: view.optDirty("claudeEffort")
                onPicked: value => view.setOpt("claudeEffort", value)
                onResetRequested: view.resetOpt("claudeEffort")
            }

        }
    }

    Component {
        id: controlOptions
        // The Control Center has a page of its own.
        ResponsiveActionRow {
            width: parent ? parent.width : 0
            description: I18n.tr("Its tiles, contents and button icon are on a page of their own")
            SettingsAction {
                text: I18n.tr("Control Center settings")
                glyph: "tune"
                onTriggered: Settings.selectPage("control")
            }
        }
    }

    Component {
        id: notificationsOptions

        Column {
            spacing: Theme.settingsRowSpacing

            PickerRow {
                width: parent.width
                label: I18n.tr("Grouping")
                model: [
                    { value: "solo", label: I18n.tr("Separate") },
                    { value: "status", label: I18n.tr("Status group") }
                ]
                current: view.opts.group
                hint: I18n.tr("Groups only with adjacent Volume, Network, Bluetooth, or Battery widgets.")
                dirty: view.optDirty("group")
                onPicked: value => view.setOpt("group", value)
                onResetRequested: view.resetOpt("group")
            }

        }
    }

    Component {
        id: volOptions

        Column {
            spacing: Theme.settingsRowSpacing

            SliderRow {
                width: parent.width
                label: I18n.tr("Scroll step")
                min: 1
                max: 10
                step: 1
                value: view.optValue("step")
                unit: "%"
                dirty: view.optDirty("step")
                onMoved: value => view.settleOpt("step", value)
                onResetRequested: view.resetOpt("step")
            }

            SwitchRow {
                width: parent.width
                label: I18n.tr("Percentage")
                description: I18n.tr("Show the volume number next to the icon")
                checked: view.opts.showPct
                dirty: view.optDirty("showPct")
                onToggled: value => view.setOpt("showPct", value)
                onResetRequested: view.resetOpt("showPct")
            }

            PickerRow {
                width: parent.width
                label: I18n.tr("Middle click")
                model: [
                    { value: "mute", label: I18n.tr("Mute") },
                    { value: "none", label: I18n.tr("Nothing") }
                ]
                current: view.opts.middleClick
                dirty: view.optDirty("middleClick")
                onPicked: value => view.setOpt("middleClick", value)
                onResetRequested: view.resetOpt("middleClick")
            }
        }
    }

    Component {
        id: battOptions

        Column {
            spacing: Theme.settingsRowSpacing

            SwitchRow {
                width: parent.width
                label: I18n.tr("Percentage")
                description: I18n.tr("Show the charge number next to the icon")
                checked: view.opts.showPct
                dirty: view.optDirty("showPct")
                onToggled: value => view.setOpt("showPct", value)
                onResetRequested: view.resetOpt("showPct")
            }

            SliderRow {
                width: parent.width
                label: I18n.tr("Amber below")
                min: 10
                max: 40
                step: 5
                value: view.optValue("warnAt")
                unit: "%"
                dirty: view.optDirty("warnAt")
                onMoved: value => view.settleOpt("warnAt", value)
                onResetRequested: view.resetOpt("warnAt")
            }

            SliderRow {
                width: parent.width
                label: I18n.tr("Alert below")
                min: 5
                max: 20
                step: 5
                value: view.optValue("critAt")
                unit: "%"
                dirty: view.optDirty("critAt")
                onMoved: value => view.settleOpt("critAt", value)
                onResetRequested: view.resetOpt("critAt")
            }
        }
    }

    Component {
        id: updatesOptions

        Column {
            spacing: Theme.settingsRowSpacing

            SliderRow {
                width: parent.width
                label: I18n.tr("Check every")
                min: 10
                max: 240
                step: 10
                value: view.optValue("pollMins")
                unit: "min"
                dirty: view.optDirty("pollMins")
                onMoved: value => view.settleOpt("pollMins", value)
                onResetRequested: view.resetOpt("pollMins")
            }

            // Machine policies rather than shell preferences: the updater
            // reads them as root, so changing one asks for authorization.
            SwitchRow {
                width: parent.width
                label: I18n.tr("Download updates automatically")
                description: I18n.tr("Downloads and checks updates while plugged in and on an unmetered network.")
                checked: Updates.automatic.prepare === true
                disabledReason: !Updates.statusLoaded ? I18n.tr("The update status is unavailable") : Updates.choosingAutomatic ? I18n.tr("Waiting for authorisation…") : ""
                dirty: false
                resetKeys: []
                onToggled: value => Updates.setAutomatic("prepare", value)
            }

            // NixOS packages between Cybex OS releases; Arch Linux has no such choice.
            SelectRow {
                width: parent.width
                objectName: "updatePackages"
                visible: Updates.packages !== ""
                label: I18n.tr("Update system packages")
                hint: I18n.tr("The Linux kernel, drivers and most apps, once they pass Cybex OS's tests.")
                current: Updates.packages
                model: [
                    { value: "daily", label: I18n.tr("Every day") },
                    { value: "weekly", label: I18n.tr("Every week") },
                    { value: "release", label: I18n.tr("With Cybex OS releases") }
                ]
                disabledReason: !Updates.statusLoaded ? I18n.tr("The update status is unavailable") : Updates.choosingChannel ? I18n.tr("Waiting for authorisation…") : ""
                dirty: false
                resetKeys: []
                onPicked: value => Updates.setPackages(value)
            }

            SwitchRow {
                width: parent.width
                visible: !OsBase.arch
                label: I18n.tr("Install app updates automatically")
                description: I18n.tr("Installs verified updates of apps such as Google Chrome and 1Password when nothing else changes and no restart is needed.")
                checked: Updates.automatic.apps === true
                disabledReason: !Updates.statusLoaded ? I18n.tr("The update status is unavailable")
                    : Updates.choosingAutomatic ? I18n.tr("Waiting for authorisation…")
                    : !Updates.automatic.prepare ? I18n.tr("Turn on automatic downloads first.") : ""
                dirty: false
                resetKeys: []
                onToggled: value => Updates.setAutomatic("apps", value)
            }

            // This account's own choice: no authorization, no system change.
            SwitchRow {
                width: parent.width
                visible: Updates.automatic.tools !== undefined
                label: I18n.tr("Update Claude Code and Codex automatically")
                description: I18n.tr("Keeps both current for your account within hours, without a password or a restart.")
                checked: Updates.automatic.tools === true
                disabledReason: !Updates.statusLoaded ? I18n.tr("The update status is unavailable") : ""
                dirty: false
                resetKeys: []
                onToggled: value => Updates.setAutomatic("tools", value)
            }

            SwitchRow {
                width: parent.width
                label: I18n.tr("Finish updates automatically after restarting")
                description: I18n.tr("Keeps the new version once everything passes its checks after you sign in. When off, Software asks you first.")
                checked: Updates.automatic.confirm === true
                disabledReason: !Updates.statusLoaded ? I18n.tr("The update status is unavailable") : Updates.choosingAutomatic ? I18n.tr("Waiting for authorisation…") : ""
                dirty: false
                resetKeys: []
                onToggled: value => Updates.setAutomatic("confirm", value)
            }

            // Only Cybex OS releases follow the channel; NixOS packages do not.
            SwitchRow {
                width: parent.width
                visible: Updates.channel !== ""
                label: I18n.tr("Get beta releases")
                description: I18n.tr("New Cybex OS releases arrive here first, before they reach everyone. Turning this off waits for the next stable release.")
                checked: Updates.channel === "beta"
                disabledReason: !Updates.statusLoaded ? I18n.tr("The update status is unavailable") : Updates.choosingChannel ? I18n.tr("Waiting for authorisation…") : ""
                dirty: false
                resetKeys: []
                onToggled: value => Updates.setChannel(value ? "beta" : "stable")
            }

            SettingsHint {
                width: parent.width
                text: I18n.tr("The indicator appears when system updates are available and opens the Updates tab in Software.")
            }

        }
    }

    Component {
        id: trayOptions

        Column {
            spacing: Theme.settingsRowSpacing

            SwitchRow {
                width: parent.width
                label: I18n.tr("Start expanded")
                checked: view.opts.expanded
                dirty: view.optDirty("expanded")
                onToggled: value => view.setOpt("expanded", value)
                onResetRequested: view.resetOpt("expanded")
            }
        }
    }
}
