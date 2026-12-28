pragma ComponentBehavior: Bound
import QtQuick
import "../../Common"
import "../../Common/QuickEntry.js" as QuickEntry
import ".."

// One line to add anything: "bread in 15 min", "lunch with Eva tomorrow at
// 1". Under it stands what the line becomes, before Enter, and the other
// things it could be. A failure stays under the line, and so does the line.
Column {
    id: root

    required property double nowMs
    property bool canPlan: false
    property bool busy: false
    // What went wrong with the last one; the panel clears it.
    property string error: ""
    // What just happened, with a way back or on.
    property string said: ""
    property string saidAction: ""
    signal added(string kind, var entry)
    signal detailed(var entry)
    signal saidClicked()
    signal edited()

    // The kind chosen by hand, "" for the one the line reads as.
    property string wanted: ""
    readonly property var found: field.text.trim() === "" ? null : QuickEntry.read(field.text, nowMs)
    readonly property string kind: !found ? "" : wanted !== "" ? wanted
        : found.kind === "event" && !canPlan ? "reminder" : found.kind
    readonly property double due: found && kind === "reminder"
        ? QuickEntry.dueFor(found, nowMs, Settings.modOpts.indicators.reminderMinutes) : 0
    readonly property var event: found && kind === "event" ? QuickEntry.eventFor(found, nowMs) : null
    readonly property bool late: kind === "reminder" && due <= nowMs
    readonly property bool complete: found !== null && !late && (kind === "reminder" || found.title !== "")

    function focusField() {
        field.input.forceActiveFocus();
    }

    // A key pressed anywhere on the panel starts the line.
    function begin(text) {
        focusField();
        field.input.insert(field.input.cursorPosition, text);
        root.edited();
    }

    function clear() {
        field.text = "";
        wanted = "";
    }

    function submit() {
        if (!complete || busy)
            return;
        root.added(kind, kind === "event" ? Object.assign({ title: found.title }, event)
            : kind === "reminder" ? { title: found.title, dueMs: found.due > 0 ? Date.now() + found.due - nowMs : due }
            : { title: kind === found.kind ? found.title : field.text.trim() });
    }

    function dayName(ms) {
        const date = new Date(ms);
        const start = new Date(date.getFullYear(), date.getMonth(), date.getDate());
        const today = new Date(nowMs);
        const ahead = Math.round((start - new Date(today.getFullYear(), today.getMonth(), today.getDate())) / 86400000);
        return ahead === 0 ? I18n.tr("today") : ahead === 1 ? I18n.tr("tomorrow")
            : I18n.formatDate(date, date.getFullYear() === today.getFullYear() ? "dddd d MMMM" : "ddd d MMMM yyyy");
    }

    function clock(ms) {
        return Qt.formatTime(new Date(ms), Settings.timeFormat);
    }

    readonly property string becomes: {
        if (!found)
            return "";
        const title = found.title !== "" ? found.title : kind === "reminder" ? I18n.tr("Reminder") : "…";
        if (kind === "note")
            return I18n.tr("Kept in Notes");
        if (kind === "reminder")
            return [title, late ? I18n.tr("that time has passed") : [dayName(due), clock(due)].join(", ")].join(" · ");
        if (!event)
            return "";
        return [title, dayName(event.startMs) + ", " + (event.allDay ? I18n.tr("all day")
            : clock(event.startMs) + "–" + clock(event.endMs))].join(" · ");
    }

    width: parent ? parent.width : 0
    spacing: Theme.scaled(6)

    WellField {
        id: field
        objectName: "todayAdd"
        width: parent.width
        glyph: "add"
        placeholder: I18n.tr("“Bread in 15 min” or “Lunch with Eva tomorrow at 1”")
        accessibleName: I18n.tr("Add a reminder, an event or a note")
        input.Accessible.description: root.becomes
        onEdited: {
            if (text.trim() === "")
                root.wanted = "";
            root.edited();
        }
        onAccepted: root.submit()

        PanelButton {
            objectName: "todayAddButton"
            visible: root.found !== null
            primary: true
            enabled: root.complete && !root.busy
            label: root.busy ? I18n.tr("Adding…") : I18n.tr("Add")
            onTriggered: root.submit()
        }
    }

    Flow {
        visible: root.found !== null
        width: parent.width
        spacing: Theme.scaled(5)
        Accessible.role: Accessible.Grouping
        Accessible.name: I18n.tr("Add it as")

        Repeater {
            model: [
                { kind: "reminder", glyph: "notifications", label: I18n.tr("Reminder") },
                { kind: "event", glyph: "calendar", label: I18n.tr("Event") },
                { kind: "note", glyph: "sticky_note_2", label: I18n.tr("Note") }
            ].filter(item => item.kind !== "event" || root.canPlan)

            delegate: PanelButton {
                required property var modelData
                objectName: "todayAs-" + modelData.kind
                choice: true
                chosen: root.kind === modelData.kind
                glyph: modelData.glyph
                label: modelData.label
                onTriggered: root.wanted = modelData.kind
            }
        }

        PanelButton {
            objectName: "todayMore"
            visible: root.kind === "event"
            label: I18n.tr("More…")
            onTriggered: root.detailed(Object.assign({ title: root.found.title }, root.event))
        }
    }

    Text {
        objectName: "todayBecomes"
        visible: text !== ""
        width: parent.width
        leftPadding: Theme.scaled(4)
        text: root.error !== "" ? root.error : root.becomes
        textFormat: Text.PlainText
        wrapMode: root.error !== "" ? Text.Wrap : Text.NoWrap
        elide: Text.ElideRight
        maximumLineCount: 3
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        font.features: Theme.tabularNumberFeatures
        color: root.error !== "" || root.late ? Theme.redText : Theme.textMid
        Accessible.role: root.error !== "" ? Accessible.AlertMessage : Accessible.StaticText
        Accessible.name: text
    }

    Row {
        visible: root.said !== "" && root.found === null
        leftPadding: Theme.scaled(4)
        spacing: Theme.scaled(8)

        Text {
            width: Math.min(implicitWidth, root.width - action.width - Theme.scaled(16))
            text: root.said
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.secondary
            color: Theme.textMid
            Accessible.role: Accessible.AlertMessage
            Accessible.name: text
        }
        LinkText {
            id: action
            objectName: "todaySaidAction"
            visible: text !== ""
            text: root.saidAction
            font.pixelSize: Theme.typography.secondary
            font.weight: Theme.weightSemibold
            onClicked: root.saidClicked()
        }
    }
}
