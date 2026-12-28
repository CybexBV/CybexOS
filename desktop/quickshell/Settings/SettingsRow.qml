import QtQuick
import "../Common"

// The skeleton every settings row shares: a name, one quiet line under it
// that explains it, and its control at the end of the line. A concrete row —
// SwitchRow, PickerRow, SliderRow, SelectRow, SettingsTextRow — declares only
// its control and ends it at `contentRight`, so every control on a page lines
// up on one right-hand edge however long the labels are. The row reports where
// its control begins as `controlLeft`; the words take the room before it, and
// the quiet line goes under the whole row where that room is too small for it.
//
// Rows on one tile stand under each other without lines between them. A
// changed row wears a small accent mark before its name; the button that takes
// the change back appears beside the name while the pointer is over the row or
// the button itself holds keyboard focus.
//
// `settingKey` names a key in Settings, and a row that sets one needs nothing
// else: `stored` reads the value, `dirty` compares it against the default,
// `commit()` writes it, and the reset chip restores it and announces itself as
// `resetLabel` — the row's own label unless the announcement has to be more
// specific than the label ("Duration" reads as nothing on its own; "Toast
// duration" reads as something).
//
// A row whose value does not live in Settings leaves `settingKey` empty and
// wires `dirty` and `onResetRequested` itself. That is every row in
// ModuleDetailView, which stores per-module options rather than settings.
//
// `hint` is that quiet line, drawn by SettingsHint: a switch's description, a
// picker's note, a live status.
// A row that cannot apply right now names why in `disabledReason`; the row
// then stops taking input, dims its control, and shows the reason in place
// of the hint, so a greyed-out control never has to be guessed at.
Item {
    id: root

    property string label
    property color labelColor: Theme.textHi
    property string settingKey: ""
    // A search destination for a row without a settings key
    // (SettingsSearchData.js `anchor`): search and Show in Settings find it by this.
    property string searchAnchor: ""
    property string resetLabel: label
    property bool offerUndo: false
    property bool dirty: settingKey !== ""
        && Settings[settingKey] !== Settings.defaults[settingKey]
    // What the reset chip restores — the argument to Settings.resetKeys().
    // Usually just this row's key, but a mode picker whose companion values
    // only make sense under one mode restores them together.
    property var resetKeys: settingKey === "" ? [] : [settingKey]
    property string hint: ""
    // A technical reason after the hint (a tool's own message), which
    // SettingsHint keeps behind a "Details" disclosure.
    property string hintDetail: ""
    // info | active | warning | error — see SettingsHint.
    property string hintTone: "info"
    property string disabledReason: ""
    readonly property bool unavailable: disabledReason !== ""
    // Subclasses fade their control, never the reason beside it. `enabled`
    // reads false inside a disabled group too, which must not look live.
    readonly property real controlOpacity: enabled ? 1 : 0.45

    // Reflow metrics. Each row reserves a different slice of the narrow line
    // for its own control, and the switch row's label sits 2px lower because
    // its control is taller than the text beside it.
    property real narrowHeight: Theme.settingsStackOffset + Theme.settingsControlHeight
    property int narrowLabelY: 0
    property int narrowLabelInset: 100
    // Most rows use the theme's compact label column. A page can reserve more
    // room for a longer label without changing every settings page or losing
    // alignment between the rows in that page.
    property int minimumLabelWidth: 0
    // Where this row's control begins. Subclasses bind it to their control's
    // x; the label takes everything to its left.
    property real controlLeft: labelWidth

    signal resetRequested()

    readonly property bool narrow: width < Theme.settingsNarrowWidth
    property int markInset: Theme.settingsMarkInset
    // Where a row's control starts: the mark gutter plus the label column.
    readonly property int labelWidth: markInset
        + (Theme.settingsLabelWidth >= root.minimumLabelWidth
            ? Theme.settingsLabelWidth : root.minimumLabelWidth)
    readonly property int endInset: Theme.settingsEndInset
    readonly property real contentRight: width - endInset
    readonly property real labelTextHeight: labelText.implicitHeight
    readonly property var stored: settingKey === "" ? undefined : Settings[settingKey]
    // A search jump, or Show in Settings, flashes the row; the guide's ring
    // then marks it while it lasts (SettingsGuide.qml).
    readonly property bool highlighted: (settingKey !== "" && Settings.highlightKey === settingKey)
        || (searchAnchor !== "" && Settings.highlightKey === searchAnchor)

    // Air above and below the control, inside the row.
    readonly property int rowPad: narrow ? Theme.scaled(3) : Theme.scaled(6)
    property real wideHeight: Theme.panelRowHeight + rowPad * 2
    // Where the control starts on a narrow row, under the name.
    readonly property real stackTop: rowPad + Theme.settingsStackOffset
    // Beside the control when there is room to read it there, else under it.
    // On a narrow row only a control that shares the name's line has it beside.
    readonly property bool hintBeside: narrow ? narrowHeight < Theme.settingsStackOffset + Theme.settingsControlHeight
        : controlLeft - markInset >= Theme.scaled(210, Theme.typeScale)
    readonly property real wordsHeight: labelText.implicitHeight
        + (hintBeside && hintLine.visible ? hintLine.height : 0)
    // The control line. Controls centre on it rather than on the row, which
    // grows by a hint that goes under it.
    readonly property real lineHeight: narrow ? Math.max(narrowHeight, hintBeside ? wordsHeight : 0) + rowPad * 2
        : Math.max(Theme.scaled(40), wideHeight, wordsHeight + Theme.scaled(12))
    height: lineHeight + (hintLine.visible && !hintBeside
        ? hintLine.height + (narrow ? Theme.scaled(2) : 0) + Theme.scaled(4) : 0)
    enabled: !unavailable

    function commit(value) {
        if (root.settingKey !== "")
            Settings.set(root.settingKey, value, root.offerUndo ? root.resetLabel : "");
    }

    function requestReset() {
        if (root.resetKeys.length > 0)
            Settings.resetKeys(root.resetKeys, root.resetLabel);
        root.resetRequested();
    }

    // Search landed here: a short accent wash over the whole row, so the eye
    // finds it before the highlight clears.
    Rectangle {
        id: wash
        anchors.fill: parent
        radius: Theme.concentricRadius(Theme.controlTileRadius, Theme.scaled(3))
        color: Theme.accentAlpha(0.16)
        opacity: root.highlighted ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.chipFadeDuration } }
    }

    HoverHandler {
        id: rowHover
    }

    Rectangle {
        id: mark
        x: Math.round((root.markInset - width) / 2)
        y: labelText.y + Math.round((labelText.implicitHeight - height) / 2)
        width: Theme.scaled(5)
        height: width
        radius: width / 2
        color: Theme.accent
        visible: root.dirty
    }

    Text {
        id: labelText
        anchors.left: parent.left
        anchors.leftMargin: root.markInset
        y: root.narrow && !root.hintBeside ? root.rowPad + root.narrowLabelY : (root.lineHeight - root.wordsHeight) / 2
        readonly property real room: Math.max(0, root.narrow ? parent.width - root.narrowLabelInset - root.markInset
            : Math.max(root.labelWidth - root.markInset,
                root.controlLeft - root.markInset - Theme.controlSpacing))
        width: Math.min(implicitWidth, room - (undoChip.visible ? undoChip.width : 0))
        text: root.label
        textFormat: Text.PlainText
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.control
        font.weight: Theme.weightSemibold
        color: root.unavailable ? Theme.textDim : root.labelColor
        elide: Text.ElideRight
        verticalAlignment: Text.AlignVCenter
    }

    SettingsHint {
        id: hintLine
        x: root.markInset
        inset: false
        y: root.hintBeside ? labelText.y + labelText.implicitHeight
            : root.lineHeight - (root.narrow ? root.rowPad - Theme.scaled(2) : Theme.scaled(3))
        width: Math.max(0, root.hintBeside && root.narrow ? labelText.room
            : (root.hintBeside ? root.controlLeft - Theme.scaled(14) : root.contentRight) - x)
        text: root.unavailable ? root.disabledReason : root.hint
        detail: root.unavailable ? "" : root.hintDetail
        tone: root.unavailable ? "info" : root.hintTone
    }

    UndoChip {
        id: undoChip
        row: root
        x: labelText.x + labelText.width
        y: labelText.y + Math.round((labelText.implicitHeight - height) / 2)
        visible: root.dirty
        Accessible.name: I18n.format("Reset %1 to default", [Settings.resetName(root.resetLabel)])
        // Revealed by the pointer or by keyboard focus; kept in the tab
        // order the whole time it is visible so it stays reachable.
        opacity: rowHover.hovered || activeFocus ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.chipFadeDuration } }
        onClicked: root.requestReset()
    }
}
