pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Common/AssistantTurnViews.js" as AssistantTurnViews
import "../Common/PageColours.js" as PageColours
import "../Common/SettingsGuide.js" as Guide
import "../Common/SettingsSearchData.js" as SearchData
import "../Popovers"

// What the latest answer left behind, under its words, as tiles: the setting
// it points at (with the switch itself for Night light), a system change it
// staged, routines it made, apps it installed, everything it changed, each
// with its own Undo, and new widgets, which stay off until added.
Column {
    id: root

    property var turn: null
    readonly property string turnId: turn ? turn.id || "" : ""
    readonly property var suggestion: turn && turn.status === "completed" && turn.suggestedSetting
        ? Guide.rowFor(SearchData.ROWS, turn.suggestedSetting) : null
    readonly property var installs: turn && turn.installs ? turn.installs : []
    readonly property var changes: turn && turn.changes ? turn.changes.filter(change => change.kind !== "system") : []
    readonly property var routines: turn && turn.routines ? turn.routines : []
    readonly property var plugins: turn && turn.plugins ? turn.plugins : []
    readonly property var widgetsOnBar: UserPlugins.enabledWidgets.map(widget => widget.id)
    // The build this turn staged, while the updater still holds it.
    readonly property bool staged: turn !== null && !!turn.staged
        && Updates.deployment.transaction === turn.staged
    readonly property string deploymentState: staged ? (Updates.deployment.state || "") : ""
    readonly property var closure: AssistantHelpers.closureChanges(
        staged ? Updates.deployment.changes || "" : "", 5)
    // What to do about it is in its own row: the way to Settings comes second.
    readonly property bool acts: nightAction.visible && !nightAction.canUndo
    readonly property bool any: suggestion !== null || staged || routines.length > 0 || installs.length > 0
        || changes.length > 0 || plugins.length > 0

    visible: any
    width: parent ? parent.width : 0
    spacing: Theme.controlGap

    // The change that made a widget: its own row takes it away again.
    function changeOf(pluginId) {
        const change = changes.find(item => item.kind === "plugin" && item.plugin === pluginId && item.undoable);
        return change ? change.id : "";
    }

    onTurnIdChanged: nightAction.changedHere = false

    // Only a row in the local Settings index can be offered. The optional
    // Night light control is the same local action as the Control Center's.
    // No agent-supplied command runs here.
    AssistantTile {
        visible: root.suggestion !== null
        height: visible ? implicitHeight : 0
        topInset: Theme.scaled(4)

        AssistantFact {
            readonly property var place: root.suggestion ? AssistantTools.guidePlace(root.suggestion) : null
            readonly property var page: root.suggestion ? Settings.pageInfo(root.suggestion.page) : null
            glyph: page ? page.glyph || "settings" : "settings"
            tint: PageColours.of(root.suggestion ? root.suggestion.page : "")
            label: place ? place.label : ""
            detail: SysInfo.nightLightError && nightAction.visible ? SysInfo.nightLightError
                : nightAction.visible && nightAction.canUndo
                    ? (Settings.nightLight ? I18n.tr("Night light is on") : I18n.tr("Night light is off"))
                : place ? place.where : ""
            detailColor: SysInfo.nightLightError && nightAction.visible ? Theme.redText : Theme.textMid

            // Read by the tests: what Night light's own button did.
            Item {
                objectName: "assistantNightResult"
                width: 0
                height: 1
                visible: nightAction.visible && (nightAction.canUndo || !!SysInfo.nightLightError)
            }

            PanelButton {
                id: nightAction
                objectName: "assistantNightLight"
                property bool changedHere: false
                property bool requested: false
                visible: root.suggestion !== null && root.suggestion.key === "nightLight"
                enabled: !SysInfo.nightLightPending
                readonly property bool canUndo: changedHere && requested === Settings.nightLight
                    && !SysInfo.nightLightPending && !SysInfo.nightLightError
                primary: !canUndo
                label: canUndo ? I18n.tr("Undo")
                    : Settings.nightLight ? I18n.tr("Turn off") : I18n.tr("Turn on")
                onTriggered: {
                    changedHere = !changedHere || requested !== Settings.nightLight;
                    requested = !Settings.nightLight;
                    SysInfo.toggleNightLight();
                }
            }
        }
    }

    // A system change built and checked by the updater, waiting for review.
    AssistantTile {
        visible: root.staged
        height: visible ? implicitHeight : 0
        topInset: Theme.scaled(4)

        AssistantFact {
            glyph: "deployed_code_update"
            tint: PageColours.of("displays")
            label: root.deploymentState === "ready" ? I18n.tr("A change to the system, built and checked")
                : root.deploymentState === "done" || root.deploymentState === "awaiting-boot"
                    || root.deploymentState === "awaiting-login" ? I18n.tr("Applied")
                : Updates.deployment.phase || ""
            detail: root.deploymentState === "ready" ? I18n.tr("Nothing has changed yet")
                : root.deploymentState === "awaiting-boot" ? Updates.rebootRecommendation : ""

            PanelButton {
                objectName: "assistantReviewChange"
                visible: root.deploymentState === "ready"
                label: I18n.tr("Review change…")
                primary: true
                onTriggered: Assistant.reviewStagedChange()
            }
        }

        // What the build adds, removes and changes.
        Rectangle {
            width: parent.width
            visible: root.deploymentState === "ready" && root.closure.rows.length > 0
            height: visible ? list.implicitHeight + Theme.scaled(16) : 0
            radius: Theme.controlRowRadius
            color: Theme.controlWell

            AssistantClosure {
                id: list
                x: Theme.scaled(10)
                y: Theme.scaled(8)
                width: parent.width - Theme.scaled(20)
                closure: root.deploymentState === "ready" ? root.closure : ({ rows: [], more: 0 })
            }
        }

        Item {
            width: 1
            height: Theme.scaled(8)
            visible: root.deploymentState === "ready" && root.closure.rows.length > 0
        }
    }

    // Routines this answer created: when they run, and their settings.
    AssistantTile {
        visible: root.routines.length > 0
        height: visible ? implicitHeight : 0
        topInset: Theme.scaled(4)

        Repeater {
            model: root.routines

            delegate: AssistantFact {
                id: routine
                required property var modelData
                required property int index
                glyph: "event"
                tint: PageColours.of("assistant")
                label: modelData.title
                detail: Assistant.routineLabel(modelData) + " · "
                    + (modelData.notify === "always" ? I18n.tr("always tells you")
                        : I18n.tr("tells you only when something needs attention"))
                divided: index > 0

                PanelButton {
                    label: I18n.tr("Edit")
                    accessibleName: I18n.tr("Edit") + ": " + routine.modelData.title
                    onTriggered: Assistant.showRoutines()
                }
                PanelButton {
                    label: I18n.tr("Run now")
                    accessibleName: I18n.tr("Run now") + ": " + routine.modelData.title
                    onTriggered: Assistant.runRoutine(routine.modelData.id)
                }
            }
        }
    }

    Repeater {
        model: root.installs

        delegate: AssistantInstall {
            required property var modelData
            width: root.width
            install: modelData
            turnId: root.turnId
        }
    }

    AssistantChanges {
        width: parent.width
        changes: root.changes
        hidden: root.installs.map(item => item.change).concat(root.plugins.map(widget => root.changeOf(widget.id)))
            .filter(Boolean)
    }

    AssistantTile {
        visible: root.plugins.length > 0
        height: visible ? implicitHeight : 0
        topInset: Theme.scaled(4)

        Repeater {
            model: root.plugins

            delegate: AssistantFact {
                id: widget
                required property var modelData
                required property int index
                // Added here, in Settings or with `cybex plugin enable`.
                readonly property bool onBar: AssistantTurnViews.widgetOnBar(modelData.id,
                    Assistant.addedWidgets, root.widgetsOnBar)
                glyph: "widgets"
                tint: PageColours.of("plugins")
                label: modelData.name || modelData.id
                detail: onBar ? modelData.id : I18n.format("%1 · off until added", [modelData.id])
                divided: index > 0

                PanelButton {
                    objectName: "assistantRemoveWidget"
                    readonly property string change: root.changeOf(widget.modelData.id)
                    visible: change !== ""
                    label: I18n.tr("Remove")
                    accessibleName: I18n.tr("Remove") + ": " + widget.label
                    onTriggered: Assistant.undoChanges([change])
                }

                PanelButton {
                    objectName: "assistantAddWidget"
                    visible: !widget.onBar
                    label: I18n.tr("Add to bar")
                    primary: true
                    onTriggered: Assistant.addWidget(widget.modelData.id)
                }

                Row {
                    objectName: "assistantWidgetOnBar"
                    visible: widget.onBar
                    spacing: Theme.scaled(5)

                    Sym {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "check"
                        size: Theme.iconSmall
                        color: Theme.ok
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.tr("On the bar")
                        color: Theme.textMid
                        font.family: Theme.fontMenu
                        font.pixelSize: Theme.typography.secondary
                    }
                }
            }
        }
    }
}
