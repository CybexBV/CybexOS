pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/Format.js" as Format

// Expandable live-activity capsule in the center of the menubar. Aggregates
// transient background work (recording, dictation, assistant turns, updates,
// upcoming reminders, and timed focus/awake holds) into one quiet morphing
// pill that collapses to zero width when idle. Reads only already-active
// singletons — zero extra background polling — and uses Theme.bar* tokens
// exclusively so it stays legible on every menubar colour preset.
Item {
    id: root

    required property Bar host

    readonly property bool recordingOn: Recorder.active
    readonly property bool dictationDownload: Dictation.download === "running"
    readonly property bool dictationOn: Dictation.sessionActive || Dictation.busy || dictationDownload
    readonly property bool assistantWaiting: Assistant.available && Assistant.waiting
    readonly property bool assistantWorking: Assistant.available && (Assistant.busy || Assistant.sideBusy)
    readonly property bool updateRunning: Updates.runActive
    readonly property bool updateReady: !Updates.runActive && Updates.ready
    readonly property bool reminderSoon: Reminders.count > 0 && Reminders.nextDueLabel !== ""
    readonly property bool stayAwakeTimed: SysInfo.idleInhibited && SysInfo.idleInhibitRemainingSecs > 0

    readonly property var activities: {
        const list = [];
        if (recordingOn) {
            list.push({
                kind: "recording",
                tone: "red",
                glyph: "radio_button_checked",
                label: Recorder.elapsedLabel !== ""
                    ? I18n.format("REC %1", [Recorder.elapsedLabel]) : I18n.tr("Recording"),
                tooltip: I18n.tr("Recording in progress · Click to stop"),
                progress: -1,
                blink: true
            });
        }
        if (dictationOn) {
            const dlPct = dictationDownload ? Format.clamp01(Dictation.downloadProgress / 100) : -1;
            list.push({
                kind: "dictation",
                tone: "accent",
                glyph: "mic",
                label: dictationDownload
                    ? I18n.format("Voice %1%", [Math.round(Dictation.downloadProgress)])
                    : Dictation.transcribing ? I18n.tr("Transcribing")
                    : Dictation.phase === "tidying" ? I18n.tr("Polishing")
                    : I18n.tr("Listening"),
                tooltip: I18n.tr("Voice dictation active · Click to toggle"),
                progress: dlPct,
                blink: false
            });
        }
        if (assistantWaiting) {
            list.push({
                kind: "assistant-wait",
                tone: "amber",
                glyph: "auto_awesome",
                label: I18n.tr("Needs answer"),
                tooltip: I18n.tr("Assistant is waiting for your reply"),
                progress: -1,
                blink: false
            });
        } else if (assistantWorking) {
            list.push({
                kind: "assistant-busy",
                tone: "accent",
                glyph: "auto_awesome",
                label: Assistant.turn && Assistant.turn.step
                    ? String(Assistant.turn.step) : I18n.tr("Assistant working"),
                tooltip: I18n.tr("Assistant is working · Click to open"),
                progress: -1,
                blink: false
            });
        }
        if (updateRunning) {
            list.push({
                kind: "update-run",
                tone: "accent",
                glyph: "deployed_code_update",
                label: Updates.runPhaseLabel !== "" ? Updates.runPhaseLabel : I18n.tr("Updating"),
                tooltip: I18n.tr("Software Update running · Click to view"),
                progress: -1,
                blink: false
            });
        } else if (updateReady) {
            list.push({
                kind: "update-ready",
                tone: "accent",
                glyph: "deployed_code_update",
                label: I18n.tr("Update ready"),
                tooltip: I18n.tr("Update ready to install · Open Software Update"),
                progress: -1,
                blink: false
            });
        }
        if (reminderSoon) {
            list.push({
                kind: "reminder",
                tone: "neutral",
                glyph: "alarm",
                label: Reminders.nextDueLabel,
                tooltip: Reminders.tooltip !== "" ? Reminders.tooltip : I18n.tr("Upcoming reminder"),
                progress: -1,
                blink: false
            });
        }
        if (stayAwakeTimed) {
            const mins = Math.max(1, Math.ceil(SysInfo.idleInhibitRemainingSecs / 60));
            list.push({
                kind: "awake",
                tone: "neutral",
                glyph: "coffee",
                label: I18n.format("%1m awake", [mins]),
                tooltip: I18n.tr("Stay awake timer active · Click to open Control Center"),
                progress: -1,
                blink: false
            });
        }
        return list;
    }

    readonly property bool active: activities.length > 0
    readonly property var current: active ? activities[0] : null
    readonly property int extraCount: Math.max(0, activities.length - 1)
    readonly property color pillFill: !current ? Theme.barChip
        : current.tone === "red" ? Theme.barRedBg
        : current.tone === "accent" ? Theme.barAccentGlow
        : Theme.barChip
    readonly property color pillStroke: !current ? Theme.barStroke
        : current.tone === "red" ? Theme.barRed
        : current.tone === "amber" ? Theme.barAmber
        : current.tone === "accent" ? Theme.barAccent
        : Theme.barStroke
    readonly property color iconColor: !current ? Theme.barIcon
        : current.tone === "red" ? Theme.barRed
        : current.tone === "amber" ? Theme.barAmber
        : current.tone === "accent" ? Theme.barAccent
        : Theme.barIcon

    readonly property real targetWidth: active
        ? Math.min(Theme.scaled(210), Math.ceil(pillRow.implicitWidth) + Theme.scaled(16))
        : 0

    function triggerAction() {
        if (!current)
            return;
        if (current.kind === "recording") {
            Recorder.toggle("region");
        } else if (current.kind === "dictation") {
            Dictation.toggle();
        } else if (current.kind === "assistant-wait" || current.kind === "assistant-busy") {
            Assistant.toggleShown(host.outputName);
        } else if (current.kind === "update-run" || current.kind === "update-ready") {
            Updates.show();
        } else if (current.kind === "reminder") {
            const pos = pill.mapToItem(host.contentItem, 0, 0);
            Popouts.toggle("reminders", "center", Qt.rect(pos.x, pos.y, pill.width, pill.height), host.outputName);
        } else if (current.kind === "awake") {
            Popouts.openPanel("control", "right", undefined, host.outputName);
        }
    }

    implicitWidth: Math.ceil(animatedWidth)
    implicitHeight: Theme.barHeight
    width: implicitWidth
    height: Theme.barHeight
    clip: true

    property real animatedWidth: targetWidth

    Behavior on animatedWidth {
        enabled: root.host.animationsReady && !Theme.reducedMotion
        NumberAnimation {
            duration: Theme.expandDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.popoutEnterCurve
        }
    }

    Rectangle {
        id: pill
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(0, root.width)
        height: Theme.chipHeight
        radius: Theme.chipRadius
        opacity: root.active ? 1 : 0
        color: root.pillFill
        border.width: root.active ? 1 : 0
        border.color: root.pillStroke

        Behavior on color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }
        Behavior on border.color {
            ColorAnimation { duration: Theme.chipFadeDuration }
        }
        Behavior on opacity {
            enabled: root.host.animationsReady
            NumberAnimation { duration: Theme.chipFadeDuration }
        }

        // Optional determinate progress wash along the capsule floor (e.g. voice model download).
        Rectangle {
            visible: root.current !== null && root.current.progress >= 0
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            height: 2
            width: root.current && root.current.progress >= 0
                ? parent.width * root.current.progress : 0
            radius: 1
            color: Theme.barAccent

            Behavior on width {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
            }
        }

        Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: Theme.scaled(5)

            Sym {
                id: activityGlyph
                anchors.verticalCenter: parent.verticalCenter
                name: root.current ? root.current.glyph : "radio_button_checked"
                size: Theme.barIconSize - 1
                color: root.iconColor
                opacity: root.current && root.current.blink && !Theme.reducedMotion
                    && Recorder.elapsed % 2 === 1 ? 0.45 : 1
            }

            AnimatedText {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, Theme.scaled(140))
                text: root.current ? root.current.label : ""
                animateChange: !Theme.reducedMotion
                font.family: Theme.fontNumeric
                font.pixelSize: Theme.typography.bar
                font.weight: Theme.weightSemibold
                font.features: Theme.tabularNumberFeatures
                color: Theme.barTextHi
                elide: Text.ElideRight
            }

            Rectangle {
                visible: root.extraCount > 0
                anchors.verticalCenter: parent.verticalCenter
                height: Theme.scaled(16)
                width: Math.max(height, extraLabel.implicitWidth + Theme.scaled(6))
                radius: height / 2
                color: Theme.barChipHover

                Text {
                    id: extraLabel
                    anchors.centerIn: parent
                    text: "+" + root.extraCount
                    font.family: Theme.fontNumeric
                    font.pixelSize: Theme.typography.metadata
                    font.weight: Theme.weightBold
                    font.features: Theme.tabularNumberFeatures
                    color: Theme.barTextMid
                    Accessible.ignored: true
                }
            }
        }

        BarHover {
            id: hover
            anchors.fill: parent
            radius: parent.radius
            host: root.host
            target: pill
            hitArea: clickArea
            tint: Theme.barTextHi
            pressed: clickArea.pressed
            pressPoint: Qt.point(clickArea.mouseX, clickArea.mouseY)
        }
    }

    MouseArea {
        id: clickArea
        anchors.fill: parent
        enabled: root.active
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.triggerAction()
    }

    BarTooltip {
        anchors.horizontalCenter: pill.horizontalCenter
        y: pill.y + pill.height + 8
        check: hover.check
        text: root.active && root.current ? root.current.tooltip : ""
    }

    Accessible.role: Accessible.Button
    Accessible.name: root.current ? root.current.label : I18n.tr("Live activity")
    Accessible.description: root.current ? root.current.tooltip : ""
    Accessible.onPressAction: root.triggerAction()
}
