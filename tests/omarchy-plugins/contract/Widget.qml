import QtQuick
import qs.Commons
import qs.Ui
import "ReloadProbe.js" as Probe
BarWidget {
    id: widget
    readonly property int reloadRevision: Probe.revision
    readonly property var shared: bar ? bar.shell.serviceFor(moduleName) : null
    function saveLabel(value) { bar.shell.updateEntryInline(moduleName, { label: value }); }
    Text { text: widget.shared ? String(widget.shared.count) : "waiting" }

    // Later upstream API a current plugin relies on (Solfa, for one).
    readonly property bool motionApi: typeof Style.duration === "function"
        && Style.easeOut.length === 6 && typeof Style.reduceMotion === "boolean"
    readonly property int motionDuration: Style.duration(120)
    readonly property bool motionReduced: Style.reduceMotion
    readonly property string catalogText: I18n.t("agents.addTitle")
    readonly property string fallbackText: I18n.t("example.missing", "Fallback")
    readonly property string pluginText: strings.t("probe.title")
    readonly property real panelBarThickness: "barThickness" in probePanel ? probePanel.barThickness : -1
    readonly property bool hostSlots: fixedEdge === "center" && !inTraySection && !underFullscreen
        && (!bar || (typeof bar.barSizeFor === "function" && bar.popoutAlignOf(widget) === ""))
    Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
    KeyboardPanel { id: probePanel; anchorItem: widget; bar: widget.bar }
}
