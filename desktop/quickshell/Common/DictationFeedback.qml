pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import "KeybindEditor.js" as KeybindEditor
import "VoiceLevel.js" as VoiceLevel

// One microphone monitor and one silence timer for the entire dictation,
// including moves between screens, a fullscreen window and a change of bar.
Singleton {
    id: root

    readonly property string phase: Dictation.phase
    readonly property var result: Dictation.lastResult
    // A finished dictation says something only when it was tidied (the
    // original is a click away) or polishing did not answer.
    readonly property bool doneNote: phase === "done" && (result.tidied === true || result.polishFailed === true)
    readonly property bool listening: phase === "starting" || phase === "listening"
    readonly property bool tidying: phase === "tidying"
    readonly property bool working: phase === "finishing" || phase === "typing" || tidying
    readonly property bool problem: phase === "failed" || phase === "empty"
    // The words wait for a window: none was in use, or another than before.
    readonly property bool held: phase === "held"
    // Where the words go: what is in use now, and once stopped what was then.
    readonly property var goal: listening ? DictationTarget : working ? Dictation.target : null
    readonly property bool nowhere: listening && !DictationTarget.present
    // The one action a finished dictation offers.
    readonly property string action: phase === "done" && result.tidied === true ? I18n.tr("Copy original")
        : held || phase === "failed" && result.id ? I18n.tr("Open history") : ""
    readonly property string agentName: Settings.modOpts.indicators.dictationPolishAgent === "codex"
        ? "Codex" : "Claude"

    // The key to type held words with, as it is set now; "" when it has none.
    readonly property string againKey: {
        if (!Keybindings.loaded)
            return "Alt+Shift+Space";
        const keys = Keybindings.keysFor("dictation.again");
        return keys.length > 0 ? KeybindEditor.display(keys[0]).join("+") : "";
    }
    Claim {
        active: root.held && !Keybindings.loaded
        onClaimed: Keybindings.refresh()
    }

    // The end of what was said, cut at a word.
    function tail(text) {
        const limit = 110;
        if (text.length <= limit)
            return text;
        const cut = text.slice(text.length - limit);
        const space = cut.indexOf(" ");
        return "…" + (space > 0 && space < 30 ? cut.slice(space + 1) : cut);
    }

    readonly property string words: Settings.modOpts.indicators.dictationLiveText && (listening || phase === "finishing")
        ? tail(Dictation.shownText) : ""
    // What is happening, for a screen reader and, when it needs saying, beside the orb.
    function status(hovered) {
        switch (phase) {
        case "starting": return I18n.tr("Starting…");
        case "listening": return I18n.tr("Listening…");
        case "finishing": return I18n.tr("Finishing…");
        case "tidying":
            return Dictation.tidyMode !== "polish" ? I18n.tr("Tidying…")
                : hovered ? I18n.tr("Click to type it as said")
                : I18n.format("Polishing with %1…", [agentName]);
        case "typing": return I18n.tr("Typing…");
        case "done":
            return result.polishFailed === true
                ? I18n.format("Typed with basic tidy-up: %1 did not answer", [agentName])
                : I18n.format("Typed %1 words · tidied", [result.words || 0]);
        case "held":
            return againKey !== "" ? I18n.format("Not typed yet. Click the right window and press %1.", [againKey])
                : I18n.tr("Not typed yet. Your words are in history.");
        case "copied": return I18n.tr("Copied to the clipboard. Paste with Ctrl+V.");
        case "empty":
            return Dictation.failure === "words" ? I18n.tr("No words recognized")
                : Dictation.failure === "nothing" ? I18n.tr("There is no dictation to type again")
                : I18n.tr("No speech heard");
        case "failed":
            switch (Dictation.failure) {
            case "microphone": return I18n.tr("The microphone did not start");
            case "timeout": return I18n.tr("Dictation took too long to finish");
            case "typing": return result.id ? I18n.tr("Your words could not be typed. They are in history.")
                : I18n.tr("Your words could not be typed");
            default: return I18n.tr("Dictation failed");
            }
        default: return "";
        }
    }
    readonly property string statusText: status(false)
    readonly property string captionText: nowhere ? I18n.tr("No window in use. Click where the words should go.")
        : words !== "" ? words
        : tidying && Dictation.tidyMode === "polish" || problem || held || phase === "copied" || doneNote ? statusText
        : goal ? goal.name : ""

    function act() {
        if (root.phase === "done")
            Dictation.copyOriginal();
        else
            Dictation.openHistory();
    }

    readonly property var options: Settings.modOpts.indicators
    property var hearing: VoiceLevel.QUIET
    property var turn: VoiceLevel.UNSPOKEN
    property double began: 0
    readonly property real level: listening ? hearing.voice || 0 : 0
    onListeningChanged: {
        hearing = VoiceLevel.QUIET;
        turn = VoiceLevel.UNSPOKEN;
        began = Date.now();
    }

    PwNodePeakMonitor {
        id: microphone
        node: Audio.source
        enabled: root.listening && !!Audio.source && !Audio.sourceMuted
    }

    function listen(seconds) {
        hearing = VoiceLevel.step(hearing, microphone.enabled ? microphone.peak : 0, seconds);
        const voice = hearing.voice;
        if (root.phase === "listening") {
            turn = VoiceLevel.listen(turn, voice, seconds);
            if (turn.silent >= VoiceLevel.patience(turn, root.options.dictationAutoStop))
                Dictation.stop();
        }
    }

    FrameAnimation {
        running: root.listening
        onTriggered: root.listen(Math.min(frameTime, 0.05))
    }
}
