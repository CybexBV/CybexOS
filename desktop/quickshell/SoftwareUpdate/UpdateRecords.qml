pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/UpdatesHelpers.js" as Helpers

// Ask the same privileged reader as the command line, only on demand.
// Destroy the reader and its private result with this sheet.
Column {
    id: root
    property string transaction: ""
    property var records: []
    property string logText: ""
    property string message: ""
    spacing: Theme.scaled(8)

    function outcome(row) {
        if (row.retired) return I18n.tr("Retired");
        if (row.failed) return I18n.tr("Failed");
        if (row.good) return I18n.tr("Confirmed");
        return (row.outcome || {}).outcome || I18n.tr("Pending");
    }

    function readRecord() {
        if (reader.running) return;
        message = "";
        logText = "";
        reader.command = transaction ? ["cybex", "update", "log", transaction] : ["cybex", "update", "history", "--json"];
        reader.running = true;
    }
    Component.onCompleted: readRecord()
    CommandRequest {
        id: reader
        timeoutMs: 120000
        onCompleted: (code, body) => {
            if (code === 0 && root.transaction) {
                root.logText = body || I18n.tr("The build log is empty.");
                return;
            }
            if (code === 0) {
                try {
                    const entries = JSON.parse(body);
                    if (Array.isArray(entries) || entries instanceof Array) {
                        root.records = entries.filter(row => row && /^[0-9a-f]{32}$/.test(row.id))
                            .sort((a, b) => b.createdAt - a.createdAt);
                        return;
                    }
                } catch (_) {}
            }
            root.message = code === 126 || code === 127 ? I18n.tr("Authorisation was cancelled or denied. No system change was requested.")
                : I18n.tr("Couldn’t read this update record.");
        }
    }
    Text {
        width: parent.width
        text: reader.running ? I18n.tr("Loading…") : root.message
            || (!root.transaction && !root.records.length ? I18n.tr("No system updates recorded yet.") : "")
        visible: text !== ""
        color: root.message ? Theme.amber : Theme.textMid
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.primary
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
    }
    SectionTitle {
        visible: !root.transaction && Software.flathubHistory.length > 0
        text: I18n.tr("Flathub updates this session")
    }
    Repeater {
        model: root.transaction ? [] : Software.flathubHistory
        delegate: Text {
            required property var modelData
            objectName: "flathubRecord"
            width: root.width
            text: modelData.date.toLocaleString(Qt.locale(), Locale.ShortFormat) + " · "
                + modelData.apps.map(app => (app.name || app.id) + (app.after ? " " + app.after : "")).join(", ")
            color: Theme.textMid
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.primary
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
        }
    }
    SectionTitle {
        visible: !root.transaction && root.records.length > 0
        text: I18n.tr("System changes")
    }
    Repeater {
        model: root.records
        delegate: ReviewLink {
            required property var modelData
            objectName: "updateRecord"
            width: root.width
            title: I18n.tr(Helpers.scopeLabel(modelData.scope, OsBase.base))
                + (modelData.availableVersion ? " · " + modelData.availableVersion : "")
            detail: new Date(modelData.createdAt * 1000).toLocaleString(Qt.locale(), Locale.ShortFormat)
                + " · " + root.outcome(modelData) + " · " + I18n.tr("Build log")
            onTriggered: Updates.openLog(modelData.id)
        }
    }
    TextEdit {
        objectName: "updateLogText"
        visible: root.logText !== ""
        width: parent.width
        text: root.logText
        readOnly: true
        selectByMouse: true
        color: Theme.textMid
        font.family: Theme.fontMono
        font.pixelSize: Theme.typography.metadata
        wrapMode: TextEdit.WrapAnywhere
        textFormat: TextEdit.PlainText
    }
    UpdateButton {
        visible: !reader.running && (root.message || root.transaction)
        text: I18n.tr("Refresh")
        onTriggered: root.readRecord()
    }
}
