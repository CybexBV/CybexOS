pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import Quickshell.Services.Pipewire
import "../Common"
import "../Common/AssistantHelpers.js" as AssistantHelpers
import "../Popovers/Drawer"

// Ask Cybex on its panel (owner's design, 2026-12-28, docs/assistant.md): a
// head with the living orb and what is going on, one line at the foot that is
// always there to type in, and between them whatever the moment asks for:
// ideas, what you say, the work, the answer, a decision, your conversations or
// the accounts to choose from. A tray over the line holds what belongs to it:
// who answers, and the steps behind an answer.
//
// It is one sheet of glass in the Control Center's family. The orb lights it:
// blue and violet, amber while something waits for the person, red when an
// answer did not come. The line stays where it is on the screen; the panel
// grows and shrinks above it.
FocusScope {
    id: root

    // What it shows: "start", "setup", "talk", "thread", "history", "work" or
    // "reply"; "" while it is closed, when it keeps what it showed.
    property string view: ""
    property string shownView: "start"
    // The height it may use.
    property real room: 600
    // On screen, or on its way.
    readonly property bool live: view !== ""

    readonly property real inset: Theme.scaled(11)
    readonly property real gap: Theme.scaled(8)
    readonly property bool talking: shownView === "talk"
    readonly property bool warned: shownView === "work" && Assistant.waiting
    readonly property bool failed: shownView === "reply" && Assistant.turn !== null && Assistant.turn.status === "failed"
    // The microphone's level, for the orb.
    readonly property real level: Assistant.listening ? peaks.peak : 0

    // ---- which tray is out -------------------------------------------------------
    property string tray: ""
    property var stepsTurn: null
    readonly property string stepsOf: tray === "steps" && stepsTurn ? stepsTurn.id || "" : ""

    objectName: "assistantPanel"

    onViewChanged: {
        if (view === "" || view === shownView)
            return;
        tray = "";
        shownView = view;
        enter.restart();
        if (Assistant.focusRequested)
            Qt.callLater(root.takeFocus);
    }
    onLiveChanged: if (!live) tray = ""

    function togglePicker() {
        if (!AssistantHelpers.anyAgent(Assistant.agents)) {
            const screen = Assistant.screenName;
            Assistant.hide();
            Settings.showPanel("assistant", screen);
            return;
        }
        if (shownView === "reply")
            Assistant.followReply();
        tray = tray === "model" ? "" : "model";
    }

    function toggleSteps(turn) {
        const again = stepsOf !== "" && stepsOf === turn.id;
        stepsTurn = turn;
        tray = again ? "" : "steps";
    }

    // ---- the keyboard ---------------------------------------------------------------
    // To the line, or to nothing in particular while it waits for a decision:
    // never to a button, so a stray Enter answers nothing.
    function takeFocus() {
        if (shownView === "setup" || !line.typable)
            calm.forceActiveFocus();
        else
            line.takeFocus();
    }

    // The panel itself: a scope would hand the keyboard to the button that had
    // it last.
    Item {
        id: calm
        objectName: "assistantCalm"
        focus: true
        Accessible.role: Accessible.Pane
        Accessible.name: [head.title, head.detail].filter(part => part !== "").join(". ")
    }

    // Esc backs out one step at a time.
    function backOut() {
        if (tray !== "") {
            tray = "";
            return;
        }
        switch (shownView) {
        case "talk":
            Assistant.cancelListening();
            return;
        case "history":
            if (Assistant.confirmingClear)
                Assistant.confirmingClear = false;
            else if (Assistant.historyQuery !== "")
                Assistant.historyQuery = "";
            else
                Assistant.backFromHistory();
            return;
        case "work":
            Assistant.focusRequested = false;
            Assistant.workingOpen = false;
            return;
        case "reply":
            Assistant.closeReply();
            return;
        }
        Assistant.closeComposer();
    }

    function submit() {
        switch (line.use) {
        case "words":
            if (Assistant.listening)
                Assistant.stopListening(true);
            return;
        case "search":
            if (pages.pageOf(shownView))
                (pages.pageOf(shownView) as AssistantHistory).openFirst();
            return;
        case "aside": {
            const words = Assistant.asideDraft.trim();
            if (words === "")
                return;
            // A question of its own: alongside, or up next.
            Assistant.asideDraft = "";
            Assistant.send(words, true);
            return;
        }
        }
        tray = "";
        if (shownView === "reply")
            Assistant.followReply();
        Assistant.send();
    }

    // Spoken, a reply goes through the conversation, which listens.
    function talk() {
        tray = "";
        if (shownView === "reply")
            Assistant.reply();
        Assistant.toggleMicrophone();
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Escape) {
            root.backOut();
            event.accepted = true;
        } else if (root.talking && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            if (Assistant.voiceLatched)
                root.submit();
            event.accepted = true;
        } else if (event.text !== "" && event.text >= " " && event.text !== "\u007f" && line.visible
                && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
            // Typed while a button had the keyboard: the words are for the line.
            if (line.typable) {
                line.type(event.text);
                event.accepted = true;
            } else if (Assistant.listening && Assistant.voiceLatched) {
                Assistant.stopListening(false);
                event.accepted = true;
            }
        }
    }

    Connections {
        target: Assistant

        function onFocusComposer() {
            Qt.callLater(root.takeFocus);
        }
        // An answer that came while the panel watched: the orb says so.
        function onHasReplyChanged() {
            if (Assistant.hasReply && root.live && Assistant.turn.status === "completed")
                orb.glow();
        }
        function onDraftChanged() {
            orb.wake();
        }
        function onWaitingChanged() {
            if (Assistant.focusRequested)
                Qt.callLater(root.takeFocus);
        }
    }

    // ---- how tall ---------------------------------------------------------------------
    // Everything but the view in the middle.
    readonly property real chrome: inset * 2 + head.height + gap
        + (notice.visible ? notice.height + gap : 0)
        + (speech.visible ? speech.height + gap : 0)
        + (line.visible ? line.height + gap : 0)
    readonly property real natural: pages.current ? pages.current.implicitHeight : 0
    // Where it ends: the tray takes its room from a long view, never from
    // the panel.
    readonly property real restingBody: Math.max(0, Math.min(natural, room - chrome - trays.full))
    readonly property real fullHeight: Math.min(room, chrome + trays.full + restingBody - (restingBody > 0 ? 0 : gap))
    // What is drawn now, on the way there.
    readonly property real body: Math.max(0, height - chrome - trays.height)

    implicitHeight: fullHeight
    height: grow.value

    Spring {
        id: grow
        to: root.fullHeight
        live: root.settled
        length: Theme.steady
    }

    // The first height of each opening is simply where it is.
    property bool settled: false
    onVisibleChanged: place()
    Component.onCompleted: place()

    function place() {
        settled = false;
        if (visible)
            Qt.callLater(() => { if (root) root.settled = root.visible; });
    }

    // ---- the sheet ----------------------------------------------------------------------
    RectangularShadow {
        visible: !Theme.glassActive
        anchors.fill: sheet
        radius: sheet.radius
        blur: Theme.scaled(18)
        spread: 0
        offset.y: Theme.scaled(4)
        color: Theme.shadowColor
    }

    Rectangle {
        id: sheet
        anchors.fill: parent
        radius: Theme.controlPanelRadius
        color: Theme.popoutSurface
        border.width: Theme.surfaceBorderWidth
        border.color: Theme.surfaceBorderColor
    }

    // The orb's light on it, cut by the sheet's own corners.
    Item {
        id: lit
        anchors.fill: parent
        visible: Theme.opticalEffects && !Settings.highContrast
        layer.enabled: visible
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: litMask
        }

        CoverLight {
            width: root.talking ? Theme.scaled(690) : Theme.scaled(416)
            height: width
            x: orb.x + orb.width / 2 - width / 2
            y: orb.y + orb.height / 2 - height / 2
            lit: true
            strength: Theme.dark ? 0.3 : 0.2
            colour: root.failed ? "#ff5a5a" : root.warned ? "#ffb340" : "#5a6cff"
            middle: root.failed ? Qt.rgba(1, 0.35, 0.35, 0.66) : root.warned ? Qt.rgba(1, 0.7, 0.25, 0.66) : "#b04ce0"

            Behavior on width {
                enabled: root.settled && !Theme.reducedMotion
                NumberAnimation { duration: Theme.slow; easing.type: Easing.OutCubic }
            }
            Behavior on colour {
                ColorAnimation { duration: Theme.surfaceDuration }
            }
            Behavior on middle {
                ColorAnimation { duration: Theme.surfaceDuration }
            }
        }
    }

    Rectangle {
        id: litMask
        anchors.fill: parent
        radius: sheet.radius
        color: "white"
        visible: false
        layer.enabled: lit.visible
    }

    // ---- what is on it --------------------------------------------------------------------
    AssistantHead {
        id: head
        x: root.inset
        y: root.inset
        width: root.width - root.inset * 2
        view: root.shownView
    }

    Item {
        id: middle
        x: root.inset
        y: head.y + head.height + root.gap
        width: head.width
        height: root.body

        NumberAnimation on opacity {
            id: enter
            running: false
            from: 0
            to: 1
            duration: Theme.popoutContentFadeDuration
            easing.type: Easing.OutCubic
        }

        // One page for each view, built the first time it shows and kept:
        // opening the panel again builds nothing. Hidden, they run no
        // animation or timer.
        Repeater {
            id: pages
            readonly property Item current: pageOf(root.shownView)
            property int built: 0

            function pageAt(index: int): var {
                return itemAt(index);
            }

            function pageOf(name) {
                // Asked again as each page is built.
                for (let i = 0; i < count && built > 0; i++) {
                    const page = pageAt(i);
                    if (page && page.modelData.name === name)
                        return page.item as Item;
                }
                return null;
            }

            model: [
                { name: "start", content: start }, { name: "setup", content: setup }, { name: "talk", content: talk },
                { name: "work", content: work }, { name: "reply", content: reply }, { name: "thread", content: thread },
                { name: "history", content: history }
            ]

            delegate: Loader {
                id: page
                required property var modelData
                readonly property bool current: root.shownView === modelData.name
                property bool used: false
                width: middle.width
                active: used || current && root.live
                visible: current && root.visible
                sourceComponent: modelData.content
                onLoaded: {
                    pages.built++;
                    Qt.callLater(() => { if (page) page.used = true; });
                }
            }
        }
    }

    Component {
        id: start
        AssistantStart {
            viewport: root.body
            resting: root.restingBody
        }
    }
    Component {
        id: setup
        AssistantSetup {}
    }
    Component {
        id: talk
        AssistantTalk {
            viewport: root.body
        }
    }
    Component {
        id: work
        AssistantWorking {
            viewport: root.body
            resting: root.restingBody
        }
    }
    Component {
        id: reply
        AssistantReply {
            viewport: root.body
            resting: root.restingBody
            stepsOf: root.stepsOf
            onStepsRequested: turn => root.toggleSteps(turn)
            onEdited: {
                line.takeFocus();
                line.toEnd();
            }
        }
    }
    Component {
        id: thread
        AssistantThread {
            viewport: root.body
            stepsOf: root.stepsOf
            onStepsRequested: turn => root.toggleSteps(turn)
            onEdited: {
                line.takeFocus();
                line.toEnd();
            }
        }
    }
    Component {
        id: history
        AssistantHistory {
            viewport: root.body
        }
    }

    // ---- over the line --------------------------------------------------------------------
    // From the foot up, so the line stays where it is while the rest grows.
    ControlTray {
        id: trays
        x: root.inset
        y: (notice.visible ? notice.y : speech.visible ? speech.y : line.visible ? line.y : root.height - root.inset + root.gap)
            - root.gap - height
        width: head.width
        gap: root.gap
        animated: root.settled
        current: root.tray
        trays: [
            { name: "model", content: picker },
            { name: "steps", content: stepsList }
        ]
    }

    Component {
        id: picker
        AssistantModelPicker {
            continuing: root.shownView === "thread" || root.shownView === "reply"
            onCloseRequested: root.tray = ""
        }
    }
    Component {
        id: stepsList
        AssistantSteps {
            steps: root.stepsTurn && root.stepsTurn.steps ? root.stepsTurn.steps : []
        }
    }

    // What just happened to the question ("Wait a moment…", why it could not
    // go), by the line it is about.
    Text {
        id: notice
        objectName: "assistantNotice"
        x: root.inset + Theme.scaled(6)
        y: (speech.visible ? speech.y : line.y) - root.gap - height
        width: head.width - Theme.scaled(12)
        visible: line.visible && Assistant.notice !== "" && !(root.shownView === "reply" && Assistant.turn
            && (Assistant.turn.installs || []).some(item => item.undoError === Assistant.notice))
        text: Assistant.notice
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        maximumLineCount: 4
        elide: Text.ElideRight
        color: Theme.textMid
        font.family: Theme.fontMenu
        font.pixelSize: Theme.typography.secondary
        Accessible.role: Accessible.AlertMessage
        Accessible.name: text
    }

    // Sentence by sentence while the answer is read aloud.
    Rectangle {
        id: speech
        x: root.inset + Theme.scaled(6)
        y: line.y - root.gap - height
        width: head.width - Theme.scaled(12)
        height: Theme.scaled(3)
        radius: height / 2
        visible: line.visible && Assistant.speaking && Assistant.speechCount > 0
        color: Theme.controlWell

        Rectangle {
            width: parent.width * Math.min(1, (Assistant.speechIndex + 1) / Math.max(1, Assistant.speechCount))
            height: parent.height
            radius: parent.radius
            color: Theme.accent

            Behavior on width {
                NumberAnimation { duration: Theme.chipFadeDuration }
            }
        }
    }

    AssistantLine {
        id: line
        x: root.inset
        y: root.height - root.inset - height
        width: head.width
        visible: root.shownView !== "setup"
        use: root.talking ? "words" : root.shownView === "history" ? "search"
            : root.shownView === "work" ? (Assistant.canAskAside ? "aside" : "wait") : "ask"
        replying: root.shownView === "thread" || root.shownView === "reply"
        pickerOpen: root.tray === "model"
        onSubmitted: root.submit()
        onPickerRequested: root.togglePicker()
        onTalkRequested: root.talk()
        onDownPressed: {
            const list = pages.pageOf("history") as AssistantHistory;
            if (list)
                list.focusFirst();
        }
    }

    // ---- the orb -----------------------------------------------------------------------------
    AssistantLight {
        id: orb
        objectName: "assistantOrb"
        readonly property AssistantTalk stage: pages.current as AssistantTalk
        readonly property bool wide: root.talking && stage !== null
        property real centreX: wide ? root.width / 2 : head.x + head.spotX
        property real centreY: wide ? middle.y + stage.spotY : head.y + head.spotY

        width: wide ? stage.spot : head.spot
        x: centreX - width / 2
        y: centreY - width / 2
        live: root.visible && root.live
        peak: root.level
        mood: root.talking ? (Assistant.transcribing ? "thinking" : "listening")
            : root.failed ? "failed" : root.warned ? "waiting"
            : root.shownView === "work" ? "thinking" : "ready"

        // It travels between its places; while the panel grows it stays put.
        Behavior on width {
            enabled: root.settled && !Theme.reducedMotion
            NumberAnimation { duration: Theme.slow; easing.type: Easing.OutCubic }
        }
        Behavior on centreX {
            enabled: root.settled && !Theme.reducedMotion
            NumberAnimation { duration: Theme.slow; easing.type: Easing.OutCubic }
        }
        Behavior on centreY {
            enabled: root.settled && !Theme.reducedMotion
            NumberAnimation { duration: Theme.slow; easing.type: Easing.OutCubic }
        }
    }

    OpticalRim {
        anchors.fill: sheet
        z: 50
        radius: sheet.radius
    }

    // Dropped files and images go with the question.
    DropArea {
        anchors.fill: parent
        keys: ["text/uri-list"]
        onDropped: drop => {
            if (drop.hasUrls) {
                if (root.shownView === "reply")
                    Assistant.followReply();
                Assistant.attachUrls(drop.urls);
                drop.accept();
            }
        }
    }

    Claim { active: root.live && !Keybindings.loaded; onClaimed: Keybindings.refresh() }

    // The microphone's level, only while recording.
    PwObjectTracker {
        objects: Assistant.listening && Pipewire.defaultAudioSource ? [Pipewire.defaultAudioSource] : []
    }

    PwNodePeakMonitor {
        id: peaks
        node: Pipewire.defaultAudioSource
        enabled: Assistant.listening && Dictation.recording
    }
}
