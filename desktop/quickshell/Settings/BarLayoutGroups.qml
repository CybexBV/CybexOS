import QtQuick
import "../Common"
import "../Common/AgentHelpers.js" as AgentHelpers
import "../Popovers"

// The bar's own layout, background and behavior, beneath the widget editor
// on the Bar page.
Column {
    id: page

    readonly property bool floating: Settings.barStyle === "floating"
    // Named heights. Default is the shipped value, so a fresh bar reads as a
    // choice rather than as an unnamed number.
    readonly property var heightPresets: [
        { value: 30, label: I18n.tr("Compact") },
        { value: 34, label: I18n.tr("Classic") },
        { value: Settings.defaults.barHeight, label: I18n.tr("Default") },
        { value: 42, label: I18n.tr("Roomy") }
    ]
    // The bar never draws shorter than its controls (Theme.barHeight), so a
    // preset below that floor would change nothing at this text size and
    // density; offer only the heights the bar can actually take.
    readonly property int drawableFloor: Theme.chipHeight + 8
    readonly property var drawablePresets: heightPresets.filter(preset => preset.value >= drawableFloor)
    readonly property bool heightIsPreset: drawablePresets.some(preset => preset.value === Settings.barHeight)
    // View state, not a setting: Custom is what the picker shows for a height
    // no preset names, and what it keeps showing once picked — the slider
    // must not fold away under a drag that passes over 34 or 42.
    property bool customHeight: false
    readonly property bool showCustomHeight: customHeight || !heightIsPreset

    // A search result whose row is folded away lands on the row that
    // unfolds it instead: the same wash SettingsRow draws for its own key.
    readonly property bool floatingRowSought: !floating
        && (Settings.highlightKey === "gap" || Settings.highlightKey === "barRadius")
    readonly property bool island: Settings.barStyle === "island"
    readonly property bool islandRowSought: !island && /^island[A-Z]/.test(Settings.highlightKey)
    component SearchWash: Rectangle {
        property bool active: false
        z: -1
        anchors.fill: parent
        anchors.leftMargin: -6
        anchors.rightMargin: -6
        radius: Theme.rowRadius
        color: Theme.accentAlpha(0.12)
        opacity: active ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.chipFadeDuration } }
    }

    spacing: Theme.settingsGroupSpacing

    // A reset that includes the height (its own chip, the page's reset,
    // Reset all) hands the picker back to the preset the restored value
    // names. A drag never does: set() drops the undo snapshot before it
    // writes, so the snapshot only holds barHeight during a reset or undo.
    Connections {
        target: Settings
        function onBarHeightChanged() {
            if (Settings.resetSnapshot !== null && Settings.resetSnapshot.barHeight !== undefined)
                page.customHeight = false;
        }
    }

    SettingsGroup {
        width: parent.width
        title: I18n.tr("Layout")

        PickerRow {
            width: parent.width
            label: I18n.tr("Position")
            settingKey: "position"
            model: [
                { value: "top", label: I18n.tr("Top") },
                { value: "bottom", label: I18n.tr("Bottom") }
            ]
        }

        // Gap and radius only mean something to a floating bar, so they
        // appear under Style for Floating instead of sitting there disabled.
        // Their values are kept while hidden; resetting Style restores them
        // with it.
        PickerRow {
            width: parent.width
            label: I18n.tr("Style")
            settingKey: "barStyle"
            resetKeys: ["barStyle", "gap", "barRadius"]
            hint: page.floatingRowSought ? "Edge gap and Corner radius appear for the Floating style"
                : page.islandRowSought ? I18n.tr("This choice appears for the Island style")
                : Settings.barStyle === "island" ? I18n.tr("Hover over the clock for music or the calendar. Click to keep it open.") : ""
            model: [
                { value: "hug", label: I18n.tr("Hug") },
                { value: "floating", label: I18n.tr("Floating") },
                { value: "attached", label: I18n.tr("Attached") },
                { value: "island", label: I18n.tr("Island") }
            ]

            SearchWash {
                active: page.floatingRowSought || page.islandRowSought
            }
        }

        Revealer {
            id: floatingReveal
            width: parent.width
            reveal: page.floating
            Column {
                width: floatingReveal.width
                spacing: Theme.settingsRowSpacing
                SliderRow {
                    width: parent.width
                    label: I18n.tr("Edge gap")
                    settingKey: "gap"
                    min: 4; max: 20; step: 1; unit: "px"
                }
                SliderRow {
                    width: parent.width
                    label: I18n.tr("Corner radius")
                    settingKey: "barRadius"
                    min: 0; max: 30; step: 1; unit: "px"
                }
            }
        }

        // Presets for the common heights and Custom for the rest. The picker
        // writes barHeight itself; Custom only reveals the slider and keeps
        // the current value.
        PickerRow {
            id: heightRow
            width: parent.width
            label: I18n.tr("Height")
            model: page.drawablePresets.concat([{ value: "custom", label: I18n.tr("Custom") }])
            current: page.showCustomHeight ? "custom" : Settings.barHeight
            caption: page.showCustomHeight ? "" : I18n.format("%1 px", [Settings.barHeight])
            // The bar never draws shorter than its controls; say so rather
            // than leave a preset that changes nothing unexplained.
            hint: Theme.barHeight > Settings.barHeight
                ? I18n.format("Drawn at %1 px: the bar grows to fit its controls at this text size", [Theme.barHeight]) : ""
            dirty: Settings.barHeight !== Settings.defaults.barHeight
            resetKeys: ["barHeight"]
            onPicked: value => {
                if (value === "custom") {
                    page.customHeight = true;
                } else {
                    page.customHeight = false;
                    Settings.set("barHeight", value);
                }
            }

            // Search lands on the height through the slider's key. While the
            // slider is folded away, this row takes the highlight instead.
            SearchWash {
                active: Settings.highlightKey === "barHeight" && !page.showCustomHeight
            }
        }

        Revealer {
            id: customHeightReveal
            width: parent.width
            reveal: page.showCustomHeight
            SliderRow {
                width: customHeightReveal.width
                label: I18n.tr("Custom height")
                resetLabel: "Height"
                settingKey: "barHeight"
                min: 28; max: 60; step: 1; unit: "px"
            }
        }
    }

    // What the clock's island does beside telling the time. Kept while another
    // style is chosen, like the floating bar's gap.
    SettingsGroup {
        width: parent.width
        visible: page.island
        title: I18n.tr("Island")

        SwitchRow {
            width: parent.width
            label: I18n.tr("Live information")
            settingKey: "islandInfo"
            description: I18n.tr("Shows music, updates, reminders and a low battery beside the clock, and who uses the camera or microphone")
        }
        SwitchRow {
            width: parent.width
            label: I18n.tr("Show notifications in the island")
            settingKey: "islandNotices"
            description: I18n.tr("Otherwise they appear in a corner of the screen")
        }
        SwitchRow {
            width: parent.width
            label: I18n.tr("Show volume and brightness in the island")
            settingKey: "islandLevels"
            description: I18n.tr("Otherwise they appear in a panel of their own")
        }
        SwitchRow {
            width: parent.width
            label: I18n.tr("Windows beside the island")
            settingKey: "islandSpace"
            description: Settings.position !== "top" ? I18n.tr("Only with the island at the top of the screen")
                : Settings.autoHide || !Settings.exclusive ? I18n.tr("Windows already have this room, because the bar reserves none")
                : I18n.tr("Windows run to the top of the screen where the island covers nothing in them. Tabs, titles and terminals always stay clear")
        }
        SwitchRow {
            width: parent.width
            label: I18n.tr("Screenshots on the shelf")
            settingKey: "islandShots"
            description: I18n.tr("Keeps the last six of today at hand, beside the files you drop on the island")
        }
        Repeater {
            model: ["claude", "codex"].filter(agent => Agents.program(agent).installed)
            delegate: ActionRow {
                id: agentRow
                required property string modelData
                readonly property var program: Agents.program(modelData)
                width: parent.width
                label: I18n.format("Follow %1", [AgentHelpers.NAMES[modelData]])
                hint: program.error || (!program.connected
                    ? I18n.format("Shows when it works, asks or is done, and lets you answer. Adds a line for each event to %1",
                        [modelData === "claude" ? "~/.claude/settings.json" : "~/.codex/hooks.json"])
                    : modelData === "codex" && !Agents.heard.codex
                        ? I18n.tr("Connected. Type /hooks in Codex and trust the ones from Cybex OS")
                        : I18n.tr("Connected. Your conversations stay in its own window"))
                ActionButton {
                    enabled: Agents.busyWith === ""
                    label: agentRow.program.connected ? I18n.tr("Disconnect") : I18n.tr("Connect")
                    onTriggered: agentRow.program.connected ? Agents.disconnectFrom(agentRow.modelData)
                        : Agents.connectTo(agentRow.modelData)
                }
            }
        }
    }

    BarBackgroundGroup {
        width: parent.width
    }

    SettingsGroup {
        width: parent.width
        title: I18n.tr("Behaviour")

        SwitchRow {
            width: parent.width
            label: I18n.tr("Auto-hide")
            settingKey: "autoHide"
            description: I18n.tr("Hides when idle; point at the screen edge to bring it back")
        }
        SwitchRow {
            width: parent.width
            label: I18n.tr("Reserve space")
            settingKey: "exclusive"
            description: I18n.tr("Tiled windows stay clear of the bar instead of going under it")
        }
    }

}
