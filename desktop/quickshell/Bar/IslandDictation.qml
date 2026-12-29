pragma ComponentBehavior: Bound
import QtQuick
import "../Common"
import "../Common/Format.js" as Format

// The listening line belongs to the clock's screen only. The samples are
// levels, never audio. They go away when the microphone or this view stops.
Item {
    id: root

    required property Bar host
    required property real lineHeight
    required property bool bottomEdge
    readonly property bool listening: DictationFeedback.listening
    readonly property bool working: DictationFeedback.working
    readonly property bool warning: DictationFeedback.nowhere || DictationFeedback.held
    readonly property bool done: DictationFeedback.phase === "done"
    readonly property bool original: DictationFeedback.tidying && !Dictation.originalRequested
    readonly property string action: DictationFeedback.action
    readonly property string words: DictationFeedback.words.replace(/\s+/g, " ")
    readonly property string caption: DictationFeedback.nowhere ? DictationFeedback.captionText : words
    readonly property string status: done && !DictationFeedback.doneNote ? I18n.tr("Dictation complete")
        : DictationFeedback.status(original && pointer.over)
    readonly property bool lower: caption !== "" || action !== ""
    readonly property real extra: lower ? Math.max(Theme.px(28), subline.implicitHeight + Theme.px(8)) : 0
    readonly property real gap: Theme.px(10)
    readonly property color ink: Theme.barLightForeground ? "#90cdff" : "#1d5e94"
    readonly property color tone: DictationFeedback.problem ? Theme.barRedText : warning ? Theme.barAmber
        : done || DictationFeedback.phase === "copied" ? (Theme.barLightForeground ? "#85e7b0" : "#087044") : ink
    readonly property bool clickable: listening || original || action !== ""

    implicitWidth: Math.min(Theme.px(460), Math.max(listening ? Theme.px(292) : Theme.px(170),
        listening ? 0 : note.implicitWidth + Theme.px(68), lower ? subline.implicitWidth + Theme.px(44) : 0))
    implicitHeight: lineHeight + extra
    Accessible.role: clickable ? Accessible.Button : Accessible.StatusBar
    Accessible.name: [status, target.text, caption, action].filter(Boolean).join(". ")
    Accessible.onPressAction: activate()

    function activate() {
        if (listening)
            Dictation.stop();
        else if (original)
            Dictation.typeOriginal();
        else if (action !== "")
            DictationFeedback.act();
    }

    Item {
        id: line
        width: root.width
        height: root.lineHeight
        y: root.bottomEdge ? root.height - height : 0

        Row {
            id: meter
            objectName: "islandMeter"
            visible: root.listening
            anchors.centerIn: parent
            height: parent.height
            spacing: root.gap

            Item {
                width: Theme.px(25)
                height: width
                anchors.verticalCenter: parent.verticalCenter

                AssistantOrb {
                    anchors.fill: parent
                    mode: AssistantOrb.Listening
                    visible: Theme.opticalEffects
                }
                Sym {
                    anchors.centerIn: parent
                    name: "mic"
                    size: Theme.type(16)
                    color: Theme.opticalEffects ? "white" : root.tone
                }
            }

            // Before the first words, and with Live text off, name the
            // destination as the orb does. Keep the meter in the same row.
            Text {
                id: target
                objectName: "islandVoiceTarget"
                anchors.verticalCenter: parent.verticalCenter
                text: DictationFeedback.goal ? [DictationFeedback.goal.name, DictationFeedback.goal.detail].filter(Boolean).join(" · ") : ""
                visible: root.caption === "" && text !== "" && root.width > Theme.px(235)
                width: Math.min(implicitWidth, Theme.px(90))
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: Theme.barTextMid
            }

            Item {
                id: wave
                objectName: "islandWave"
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(1, root.width - Theme.px(76) - elapsed.width - 3 * root.gap
                    - (target.visible ? target.width + root.gap : 0))
                height: Math.min(Theme.px(24), root.lineHeight - Theme.px(6))
                readonly property int count: Math.max(1, Math.floor(width / Theme.px(4)))
                property var samples: []
                property int seconds: 0

                Timer {
                    running: wave.visible
                    repeat: true
                    triggeredOnStart: true
                    interval: 32
                    onTriggered: {
                        wave.seconds = Math.floor(Math.max(0, Date.now() - DictationFeedback.began) / 1000);
                        if (!Theme.reducedMotion)
                            wave.samples = wave.samples.concat([DictationFeedback.level]).slice(-wave.count);
                    }
                    onRunningChanged: if (!running) wave.samples = []
                }

                Repeater {
                    model: wave.visible ? wave.count : 0
                    delegate: Rectangle {
                        required property int index
                        readonly property real fraction: (index + 0.5) / wave.count
                        readonly property real strength: wave.samples[wave.samples.length - wave.count + index] || 0
                        anchors.verticalCenter: parent.verticalCenter
                        x: wave.width * fraction - width / 2
                        width: Theme.px(2.6)
                        height: width + (wave.height - width) * (Theme.reducedMotion ? 0.43 : strength)
                        radius: width / 2
                        color: Theme.barLightForeground
                            ? Qt.rgba(0.42 + 0.43 * fraction, 0.86 - 0.26 * fraction, 1, 1)
                            : Qt.rgba(0.1 + 0.34 * fraction, 0.39 - 0.2 * fraction, 0.65, 1)
                        opacity: Theme.reducedMotion && fraction > DictationFeedback.level ? 0.32 : 1
                    }
                }
            }

            Text {
                id: elapsed
                objectName: "islandElapsed"
                anchors.verticalCenter: parent.verticalCenter
                text: Format.mmss(wave.seconds)
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                font.features: Theme.tabularNumberFeatures
                font.weight: Theme.weightSemibold
                color: Theme.barTextHi
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.px(21)
                height: width
                radius: width / 2
                color: pointer.over ? Theme.barRed : Theme.barRedBg
                Rectangle {
                    anchors.centerIn: parent
                    width: Theme.px(8)
                    height: width
                    radius: Theme.px(2)
                    color: pointer.over ? Theme.barRedFg : Theme.barRedText
                }
            }
        }

        Row {
            visible: !root.listening
            anchors.centerIn: parent
            spacing: root.gap
            Sym {
                anchors.verticalCenter: parent.verticalCenter
                name: root.done ? "check" : DictationFeedback.held ? "pause" : DictationFeedback.problem ? "error"
                    : DictationFeedback.tidying ? "sparkles" : root.working ? "more_horiz" : "content_paste"
                size: Theme.type(17)
                color: root.tone
            }
            Text {
                id: note
                objectName: "islandVoiceStatus"
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(1, Math.min(implicitWidth, root.width - Theme.px(58)))
                text: root.status
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignHCenter
                font.family: Theme.fontMenu
                font.pixelSize: Theme.typography.secondary
                color: root.warning || DictationFeedback.problem ? root.tone : Theme.barTextHi
            }
        }
    }

    Row {
        id: wordsRow
        anchors.horizontalCenter: parent.horizontalCenter
        visible: root.lower
        y: root.bottomEdge ? line.y - height : root.lineHeight
        spacing: Theme.px(4)

        Text {
            id: subline
            objectName: "islandWords"
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(1, Math.min(implicitWidth, root.width - Theme.px(40)))
            text: root.action || root.caption
            textFormat: Text.PlainText
            elide: Text.ElideLeft
            font.family: Theme.fontMenu
            font.pixelSize: Theme.typography.bar
            font.weight: Theme.weightMedium
            color: root.warning && !root.action ? Theme.barAmber : root.action ? root.ink : Theme.barTextHi
            font.underline: root.action !== "" && pointer.over
        }
        Rectangle {
            visible: root.listening && !root.warning
            width: Theme.px(2)
            height: Theme.typography.bar
            radius: width / 2
            color: root.ink
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    PointerCheck {
        id: pointer
        host: root.host
        target: root
        hovered: click.containsMouse
    }
    MouseArea {
        id: click
        anchors.fill: parent
        enabled: root.clickable
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.activate()
    }
}
