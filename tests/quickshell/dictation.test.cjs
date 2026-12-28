const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { load, shellDir, untranslated } = require("./shell.cjs");

const repo = path.resolve(shellDir, "../..");

function read(relative) {
    return untranslated(fs.readFileSync(path.join(shellDir, relative), "utf8"));
}

const dictation = read("Common/Dictation.qml");
const orb = read("DictationOrb.qml");
const light = read("Common/VoiceOrb.qml");
const offer = read("DictationOffer.qml");
const history = read("DictationHistory.qml");
const page = read("Settings/DictationPage.qml");

test("the shell's dictations record to a file and type the finished words once", () => {
    // Settings gives Voxtype the model and languages: a per-recording --model
    // would run a separate, non-streaming transcriber, and --language never
    // reached the daemon at all.
    for (const [label, source] of [["Dictation", dictation], ["Assistant", read("Common/Assistant.qml")]]) {
        assert.match(source, /exec voxtype record start --file="\$2"/, label);
        assert.doesNotMatch(source, /voxtype --(?:model|language)|record start[^\n]*--(?:model|language)/, label);
        assert.match(source, /rm -f -- "\$2" "\$2\.done" "\$2\.live" "\$2\.wav"/,
            `${label} clears the last session's transcript, outcome, live words and recording`);
    }
    assert.match(dictation, /path: root\.sessionActive \? root\.transcriptPath \+ "\.live" : ""/);
    assert.match(dictation, /path: root\.transcriptPath \+ "\.done"/);
    // Corrections, tidy-up, typing and history happen in one helper run.
    assert.match(dictation, /deliverProc\.command = \["python3", root\.script, "deliver", root\.transcriptPath,\s*"--options", JSON\.stringify\(deliveryOptions\(\)\)\];/);
    for (const key of ["dictationCorrections", "dictationTidy", "dictationPolishAgent",
        "dictationTidyCode", "dictationHistory", "dictationKeepAudio"])
        assert.match(dictation.slice(dictation.indexOf("function deliveryOptions()")), new RegExp(`options\\.${key}`), key);
    // The live words show the corrections they will be typed with.
    assert.match(dictation, /readonly property string shownText: SettingsHelpers\.applyDictationCorrections\(liveText,/);
    // The orb keeps the words off the screen unless Live text is on.
    assert.match(orb, /readonly property string words: Settings\.modOpts\.indicators\.dictationLiveText && \(listening \|\| phase === "finishing"\)\s*\? tail\(Dictation\.shownText\) : ""/);
    // "streaming" is a recording: the menubar must not read it as idle.
    assert.match(dictation, /readonly property bool recording: state === "recording" \|\| state === "streaming"/);
    assert.match(dictation, /\["idle", "recording", "streaming", "transcribing"\]\.indexOf\(value\)/);
    // A change handler may run before dependent bindings re-evaluate.
    const handler = dictation.slice(dictation.indexOf("onStateChanged: {"), dictation.indexOf("FileView {"));
    assert.match(handler, /if \(state === "recording" \|\| state === "streaming"\) \{/);
    assert.doesNotMatch(handler, /\bif \((?:recording|busy|transcribing)\b/);
});

test("the daemon is reconfigured only between dictations", () => {
    assert.match(dictation,
        /if \(!Settings\.loaded \|\| root\.busy \|\| root\.sessionActive \|\| applyProc\.running\) \{\s*restart\(\);/);
    assert.match(dictation, /"--live", root\.options\.dictationLiveText \? "1" : "0"/);
});

test("the offer comes once, after typed words, and only while it can help", () => {
    const typed = dictation.slice(dictation.indexOf("id: deliverProc"), dictation.indexOf("id: historyProc"));
    assert.match(typed, /if \(!root\.options\.dictationPrompted && root\.statusKnown\s*&& root\.options\.dictationModel === "base" && !root\.recommendedInstalled\)\s*root\.showOffer\(\);/);
    assert.match(dictation, /Settings\.setModuleOption\("indicators", "dictationPrompted", true\)/);
    // The offer recommends Parakeet where it knows both languages, Whisper turbo elsewhere.
    assert.match(dictation, /readonly property string recommendedModel: parakeetFits \? "parakeet" : "large-v3-turbo"/);
    assert.match(offer, /Dictation\.downloadRecommended\(\)/);
    // A download that finished is chosen; removing it chooses the built-in model first.
    assert.match(dictation, /if \(result === "done"\) \{[\s\S]*?root\.downloadModel === "parakeet" \? "parakeet" : "large-v3-turbo"\)/);
    assert.match(dictation, /function removeModel\(name\) \{[\s\S]*?if \(options\.dictationModel === setting\)\s*Settings\.setModuleOption\("indicators", "dictationModel", "base"\);\s*removeProc\.command/);
    // A chosen model that the languages no longer fit is not given to Voxtype.
    assert.match(dictation, /if \(chosen === "parakeet" && parakeetInstalled && parakeetFits\)\s*return "parakeet";/);
    assert.match(dictation, /readonly property string applyKey: JSON\.stringify\(\[effectiveModel, languages,/);
});

test("tidy-up can be skipped for the words as said, and the original is a click away", () => {
    assert.match(dictation, /function typeOriginal\(\) \{[\s\S]*?Quickshell\.execDetached\(\["touch", transcriptPath \+ "\.original"\]\);/);
    assert.match(dictation, /function copyOriginal\(\) \{[\s\S]*?Quickshell\.execDetached\(\["wl-copy", "--", text\]\);/);
    assert.match(orb, /readonly property bool clickable: root\.listening \|\| \(root\.tidying && !Dictation\.originalRequested\)/);
    assert.match(orb, /if \(root\.phase === "done"\)\s*Dictation\.copyOriginal\(\);\s*else\s*Dictation\.openHistory\(\);/);
    // The orb says something of a finished dictation only when there is something to say.
    assert.match(orb, /readonly property bool doneNote: phase === "done" && \(result\.tidied === true \|\| result\.polishFailed === true\)/);
});

test("the history opens from the menubar, a shortcut and Settings, and gives the keyboard back", () => {
    // Keyboard first, then the dismissal grab, as the launcher does on Hyprland 0.56.
    assert.match(history, /WlrLayershell\.keyboardFocus: !shown \|\| claim\.lettingGo \? WlrKeyboardFocus\.None\s*: dismissalGrab\.active \? WlrKeyboardFocus\.OnDemand : WlrKeyboardFocus\.Exclusive/);
    assert.match(history, /HyprlandFocusGrab \{\s*id: dismissalGrab\s*active: root\.shown && root\.dismissalGrabReady\s*windows: \[root\]\s*onCleared: Dictation\.closeHistory\(\)/);
    // Typing an entry again closes the history first, so the words go below.
    assert.match(dictation, /function typeEntry\(id\) \{\s*closeHistory\(\);\s*historyCommand\(\["type", id\]\);/);
    const indicators = read("Bar/Modules/Indicators.qml");
    assert.match(indicators, /case "dictation":\s*if \(mouseButton === Qt\.MiddleButton\)\s*Dictation\.toggleHistory\(\);/);
    const shell = read("shell.qml");
    assert.match(shell, /name: "dictationHistory"[\s\S]{0,120}onPressed: Dictation\.toggleHistory\(\)/);
    assert.match(shell, /DictationOrb \{\}\s*DictationOffer \{\}\s*DictationHistory \{\}/);
    const bindings = fs.readFileSync(path.join(repo, "desktop/hypr/bindings.lua"), "utf8");
    assert.match(bindings, /bind\(mainMod \.\. " \+ CTRL \+ SHIFT \+ X", hl\.dsp\.global\("quickshell:dictationHistory"\),/);
    // History commands run one at a time, with the retention Settings chose.
    assert.match(dictation, /\.concat\(\["--retention", options\.dictationHistory\]\)/);
    assert.match(page, /Settings\.closePanel\(\);\s*Dictation\.openHistory\(\);/);
});

test("neither surface takes the keyboard from the window being dictated into", () => {
    // Two windows: the orb, and what the pointer holds to click or drag it.
    assert.equal(orb.match(/WlrLayershell\.keyboardFocus: WlrKeyboardFocus\.None/g).length, 2);
    assert.equal(orb.match(/WlrLayershell\.layer: WlrLayer\.Overlay/g).length, 2);
    // The glow around the sphere lets clicks through.
    assert.match(orb, /mask: Region \{\s*item: root\.action !== "" \? caption : null\s*\}/);
    assert.match(orb, /mask: Region \{\s*item: sphere\s*shape: RegionShape\.Ellipse\s*\}/);
    assert.match(offer, /WlrLayershell\.keyboardFocus: shown \? WlrKeyboardFocus\.OnDemand : WlrKeyboardFocus\.None/);
    assert.doesNotMatch(offer, /WlrKeyboardFocus\.Exclusive/);
});

test("Alt+Space, F9, Super+Ctrl+X and the microphone key toggle dictation in the shell", () => {
    const bindings = fs.readFileSync(path.join(repo, "desktop/hypr/bindings.lua"), "utf8");
    const toggles = bindings.match(/bind\("[^"]*"[^\n]*quickshell:dictationToggle[^\n]*\n[^\n]*/g)
        .concat(bindings.match(/bind\(mainMod[^\n]*quickshell:dictationToggle[^\n]*\n[^\n]*/g));
    assert.equal(toggles.length, 4, toggles.join("\n"));
    for (const binding of toggles) {
        assert.match(binding, /"dictation\.toggle"\)/);
        assert.doesNotMatch(binding, /locked = true/, "never typed into the lock screen");
    }
    assert.doesNotMatch(bindings, /voxtype/);
    const shell = read("shell.qml");
    assert.match(shell, /name: "dictationToggle"[\s\S]{0,120}onPressed: Dictation\.toggle\(\)/);
    assert.match(shell, /DictationOrb \{\}\s*DictationOffer \{\}/);
});

test("Settings → Assistant has a Dictation tab, which the old links open", () => {
    const settings = read("Common/Settings.qml");
    assert.match(settings, /\{ id: "dictation", label: "Dictation"/);
    assert.match(settings, /dictation: "assistant"\n/);
    assert.match(read("Settings/SettingsView.qml"), /case "assistant": return tab === "dictation" \? dictationPage : assistantPage;/);
    assert.match(read("shell.qml"), /function settings\(\): void \{ Dictation\.openSettings\(\); \}/);
    assert.match(dictation, /Settings\.showPanel\("dictation", /);
});

test("the seeded Voxtype configuration reads the finished recording, detects silence and loads the model on demand", () => {
    const toml = fs.readFileSync(path.join(repo, "desktop/defaults/voxtype.toml"), "utf8");
    for (const line of ['model = "base"', 'language = "en"', "streaming = false",
        "on_demand_loading = true", "revision_mode = false", "enabled = true", 'backend = "energy"'])
        assert.ok(toml.includes(`\n${line}\n`), line);
    const desktop = fs.readFileSync(path.join(repo, "nix/modules/desktop.nix"), "utf8");
    assert.match(desktop, /ExecStart = "\$\{cfg\.dictationPackage\}\/bin\/voxtype daemon"/,
        "a command-line --on-demand-loading would override live text");
    const options = fs.readFileSync(path.join(repo, "nix/modules/default.nix"), "utf8");
    const voxtypePatches = [
        "01-comma-separated-languages.patch",
        "02-parakeet-sliding-window.patch",
        "03-sliding-window-backlog-and-whole-transcript.patch",
        "04-daemon-live-preview-and-recordings.patch",
    ];
    for (const name of voxtypePatches)
        assert.match(options, new RegExp(`\\.\\./patches/voxtype/${name.replace(/\./g, "\\.")}`), name);
    // ONNX Runtime from Nixpkgs runs Parakeet, which the patch streams.
    assert.match(options, /pkgs\.voxtype\.override \{ vulkanSupport = true; onnxSupport = true; \}/);
    // Nixpkgs' Rust builds link onig_sys and libsqlite3-sys to system
    // libraries; this build (unlike NixOS's cached one) compiles both.
    assert.match(options, /buildInputs = \(old\.buildInputs or \[ \]\) \+\+ \[ pkgs\.oniguruma pkgs\.sqlite \]/);
    const parakeetPatch = fs.readFileSync(path.join(repo, "nix/patches/voxtype/02-parakeet-sliding-window.patch"), "utf8");
    assert.match(parakeetPatch, /\+fn parakeet_streams_by_window\(model: &str\) -> bool \{/);
    const daemonPatch = fs.readFileSync(path.join(repo, "nix/patches/voxtype/04-daemon-live-preview-and-recordings.patch"), "utf8");
    assert.match(daemonPatch, /\+fn write_recording\(transcript: &std::path::Path, samples: &\[f32\], sample_rate: u32\) \{/);
    // whisper.cpp's vector instructions, off in every Nix build unless asked
    // for, and a unit that does not start on a processor without them.
    for (const flag of ["GGML_SSE42", "GGML_AVX", "GGML_AVX2", "GGML_FMA", "GGML_F16C", "GGML_BMI2"])
        assert.match(options, new RegExp(`${flag} = "ON"`), flag);
    assert.match(desktop, /unitConfig\.ConditionCPUFeature = \[ "sse4_2" "avx" "avx2" "f16c" "bmi2" \]/);
    const helper = fs.readFileSync(path.join(shellDir, "scripts/dictation.py"), "utf8");
    assert.match(helper, /CPU_FEATURES = \("sse4_2", "avx", "avx2", "fma", "f16c", "bmi2"\)/);
    assert.match(dictation, /readonly property bool available: Settings\.developerToolsConfigured && cpuSupported/);
});

test("the orb listens only while it is asked to, and rests under reduced motion", () => {
    // The peak monitor holds the microphone open: only while recording.
    assert.match(orb, /enabled: root\.listening && !!Audio\.source && !Audio\.sourceMuted/);
    assert.match(orb, /VoiceOrb \{[\s\S]*advance\(seconds, microphone\.enabled \? microphone\.peak : 0\)/);
    assert.match(light, /readonly property bool animate: !Theme\.reducedMotion/);
    assert.match(orb, /running: root\.visible && \(orb\.animate \|\| root\.listening\)/);
    // Without a GPU or optical effects a plain disc says the same.
    assert.match(orb, /active: !orb\.glassActive && root\.visible/);
});

test("the orb floats where Settings puts it, and listens without showing words", () => {
    const helpers = load("SettingsHelpers.js");
    const defaults = helpers.normalizeModOpts({}).indicators;
    assert.equal(defaults.dictationOrb, "top");
    assert.equal(defaults.dictationLiveText, false);
    for (const [value, kept] of [["center", "center"], ["bottom", "bottom"], ["custom", "custom"], ["left", "top"]])
        assert.equal(helpers.normalizeModOpts({ indicators: { dictationOrb: value } }).indicators.dictationOrb, kept);
    for (const [value, kept] of [[0.25, 0.25], [-1, 0], [7, 1], ["0.2", 0.5], [NaN, 0.5]])
        assert.equal(helpers.normalizeModOpts({ indicators: { dictationOrbX: value } }).indicators.dictationOrbX, kept);
    assert.match(orb, /switch \(options\.dictationOrb\) \{\s*case "custom":/);
    assert.match(page, /page\.setOpt\("dictationOrb", value\)/);
});

test("a drag moves the orb and keeps it there, and is not a click", () => {
    // The window under the pointer stays put: only the orb's own follows.
    assert.match(orb, /left: root\.home\.x - Math\.round\(root\.sphereSize \/ 2\)/);
    assert.match(orb, /left: root\.center\.x - Math\.round\(root\.implicitWidth \/ 2\)/);
    assert.match(orb, /Settings\.setModuleOptions\("indicators", \{\s*dictationOrb: "custom",/);
    assert.match(orb, /onClicked: \{\s*if \(moved \|\| !clickable\)\s*return;/);
    // It never leaves the screen, nor hides under a drag that ends the dictation.
    assert.match(orb, /visible: phase !== "" \|\| dragging \|\|/);
});

test("the orb keeps its shape and size whatever it hears", () => {
    const shader = fs.readFileSync(path.join(shellDir, "Shaders/voice_orb.frag"), "utf8");
    assert.match(shader, /float radius = ubuf\.u_radius \* clamp\(ubuf\.u_appear, 0\.0, 1\.0\);/);
    // The voice shows in the light inside.
    assert.match(shader, /glow \*= stepLen \* \([^;]*ubuf\.u_level/);
});

test("the orb is calm while it thinks, however long it has been in use", () => {
    const shader = fs.readFileSync(path.join(shellDir, "Shaders/voice_orb.frag"), "utf8")
        .replace(/\/\/.*$/gm, "");
    // A fade times a running clock spins through all the time gone by: after a
    // minute of dictating that was 18 turns in half a second.
    for (const product of shader.match(/[^;+(),]*\*[^;+(),]*/g))
        assert.ok(!(/u_(think|warm|done|fail|level|swell|surge)\b/.test(product) && /u_(time|flow)\b/.test(product)), product);
    // Thinking slows the light down, and each breath starts drawn in.
    assert.match(light, /flow \+= seconds \* \(0\.5 \+ 2\.4 \* level - 0\.12 \* think\);/);
    assert.match(light, /breathing = think > 0\.001 \? breathing \+ seconds \* think : 0;/);
    assert.match(light, /u_breath: 0\.5 - 0\.5 \* Math\.cos\(orb\.breathing/);
});

test("the orb tells a voice from the room it is in", () => {
    const voiceLevel = load("VoiceLevel.js");
    // Feeds peaks as PwNodePeakMonitor reports them, 60 a second.
    const listen = (state, seconds, peak) => {
        const heard = [];
        for (let i = 0; i < seconds * 60; ++i) {
            state = voiceLevel.step(state, peak(i / 60), 1 / 60);
            heard.push(state.voice);
        }
        return { state, heard, most: Math.max(...heard), mean: heard.reduce((a, b) => a + b, 0) / heard.length };
    };
    // Measured on a Studio Display: a silent room 0.13-0.20, speech 0.35-0.6.
    for (const [name, gain] of [["as measured", 1], ["a quieter microphone", 0.55], ["a louder one", 1.5]]) {
        const room = t => gain * (0.165 + 0.035 * Math.sin(t * 40));
        const speech = t => gain * (Math.sin(t * 14) > 0 ? 0.52 : 0.20);
        const quiet = listen(voiceLevel.QUIET, 2, room);
        assert.ok(quiet.heard.slice(60).every(value => value < 0.25), `${name}: silence is calm (${quiet.most})`);
        const talk = listen(quiet.state, 4, speech);
        assert.ok(talk.most > 0.9, `${name}: speech is bright (${talk.most})`);
        assert.ok(Math.min(...talk.heard.slice(-60)) < 0.35, `${name}: it falls between syllables`);
        assert.ok(listen(talk.state, 1, room).mean < 0.25, `${name}: calm again after speech`);
    }
    // A stream that has not started is silence, and leaves the scale alone.
    assert.equal(listen(voiceLevel.QUIET, 1, () => 0).most, 0);
    assert.equal(listen(voiceLevel.QUIET, 1, () => 0).state.floor, voiceLevel.QUIET.floor);
});

test("the orb's window goes away with it", () => {
    // Its opacity stays 1 with animations on: it must not keep the window, and
    // the clock that draws it, going.
    assert.match(orb, /visible: phase !== "" \|\| dragging \|\| orb\.appear > 0\.004 \|\| caption\.opacity > 0\.001\n/);
});

test("the speaker ends a dictation; a silence does where Settings says so", () => {
    const voiceLevel = load("VoiceLevel.js");
    const helpers = load("SettingsHelpers.js");
    const run = (turn, seconds, voice) => {
        for (let i = 0; i < seconds * 60; ++i)
            turn = voiceLevel.listen(turn, voice(i / 60), 1 / 60);
        return turn;
    };
    assert.equal(run(voiceLevel.UNSPOKEN, 30, () => 0).spoke, false, "thinking first is fine");
    // Key presses are heard for a few hundredths of a second.
    assert.equal(run(voiceLevel.UNSPOKEN, 10, t => t % 0.25 < 0.05 ? 0.9 : 0).spoke, false, "typing is not speech");
    const talk = run(voiceLevel.UNSPOKEN, 5, t => t % 0.4 < 0.2 ? 0.8 : 0);
    assert.ok(talk.spoke && talk.silent < 0.5, "syllables are not pauses");
    const paused = run(talk, 1.5, () => 0);
    assert.ok(paused.silent > 1.4 && paused.silent < 2, "a short pause goes on");
    assert.ok(run(paused, 0.3, () => 0.6).silent === 0, "speaking again starts over");
    assert.ok(run(paused, 0.6, () => 0).silent >= 2, "a silence ends it");

    assert.match(orb, /if \(root\.phase === "listening"\) \{\s*turn = VoiceLevel\.listen\(turn, voice, seconds\);\s*if \(turn\.silent >= VoiceLevel\.patience\(turn, root\.options\.dictationAutoStop\)\)\s*Dictation\.stop\(\);/);
    // Off, only a microphone nobody talks to is turned off.
    assert.equal(voiceLevel.patience(talk, 0), 60);
    assert.equal(voiceLevel.patience(talk, 5), 5);
    for (const chosen of [0, 3, 10])
        assert.equal(voiceLevel.patience(voiceLevel.UNSPOKEN, chosen), 30, "thinking first is fine");
    assert.ok(run(voiceLevel.UNSPOKEN, 30.1, () => 0).silent >= 30, "silence counts from the start");
    const kept = value => helpers.normalizeModOpts({ indicators: { dictationAutoStop: value } }).indicators.dictationAutoStop;
    // 2, the default it had, is today's: off.
    assert.deepEqual([undefined, 0, 2, 3, 5, 10, 1, "3"].map(kept), [0, 0, 0, 3, 5, 10, 0, 0]);
    // The clock hears it with reduced motion too, and without a GPU.
    assert.match(orb, /running: root\.visible && \(orb\.animate \|\| root\.listening\)/);
});

test("a sound without words in it ends the dictation", () => {
    // Voxtype publishes an outcome before it goes idle, except when the model
    // returned nothing or failed: the orb waited two minutes for it.
    assert.match(dictation, /if \(state === "idle" && sawRecording && phase === "finishing"\)\s*noOutcome\.restart\(\);\s*else\s*noOutcome\.stop\(\);/);
    assert.match(dictation, /id: noOutcome\s*interval: 1000\s*onTriggered: \{\s*if \(root\.phase !== "finishing"\)\s*return;\s*root\.failure = "words";\s*root\.finish\("empty"\);/);
    assert.match(dictation, /function finish\(outcome\) \{[^}]*noOutcome\.stop\(\);/);
    assert.match(orb, /case "empty":\s*return Dictation\.failure === "words" \? "No words recognized"\s*: Dictation\.failure === "nothing" \? "There is no dictation to type again"\s*: "No speech heard";/);
});

test("Escape ends a dictation, and is the window's own the rest of the time", () => {
    const escape = load("DictationEscape.js");
    const { spawnSync } = require("node:child_process");
    const lua = require("./keybindings-support.cjs").luaBinary();
    assert.ok(lua, "Lua is required: run these tests through nix develop");
    // Hyprland's side: what each `hyprctl eval` leaves bound.
    const world = `
local bound, timers = {}, {}
hl = { dsp = { global = function(name) return name end },
  bind = function(key, action) local entry = { key = key, action = action }; table.insert(bound, entry)
    return { remove = function() for i, item in ipairs(bound) do if item == entry then table.remove(bound, i) return end end
      error("removed twice") end } end,
  timer = function(run, spec) assert(spec.type == "oneshot"); table.insert(timers, { run = run, after = spec.timeout }) end }
local function show(when) print(when .. "=" .. #bound .. (bound[1] and ":" .. bound[1].key .. ":" .. bound[1].action or "")) end
`;
    const [on, off] = [escape.lua(true), escape.lua(false)].map(code => `do ${code} end\n`);
    const result = spawnSync(lua, ["-"], { encoding: "utf8", input: `${world}
${off} show("start") ${on} show("listening") ${on} show("again") ${off} show("done") ${off} show("twice")
timers[1].run() show("late timer") ${on} timers[2].run() show("older timer") timers[3].run() show("left behind") ${off} show("end")
print(timers[1].after)` });
    assert.equal(result.stderr, "");
    const key = "1:Escape:quickshell:dictationFinish";
    assert.deepEqual(result.stdout.trim().split("\n"), ["start=0", `listening=${key}`, `again=${key}`, "done=0", "twice=0",
        "late timer=0", `older timer=${key}`, "left behind=0", "end=0", String(escape.LONGEST)]);
    // Held past the longest dictation there is.
    const seeded = fs.readFileSync(path.join(repo, "desktop/defaults/voxtype.toml"), "utf8");
    assert.ok(escape.LONGEST > 1000 * Number(seeded.match(/max_duration_secs = (\d+)/)[1]));

    assert.match(dictation, /ownsEscape: phase === "starting" \|\| phase === "listening"/);
    assert.match(dictation, /function finishListening\(\) \{\s*if \(phase === "starting" \|\| phase === "listening"\)\s*stop\(\);/);
    const shell = read("shell.qml");
    assert.match(shell, /name: "dictationFinish"[^}]*onPressed: Dictation\.finishListening\(\)/);
});

test("words go only where they were going, and wait otherwise", () => {
    const { allows } = load("DictationTargetHelpers.js");
    const at = (address, box = "", blocked = false) => ({address, box, blocked});
    assert.ok(allows(at("abc"), at("abc")));
    assert.ok(allows(at("", "Ask Cybex"), at("", "Ask Cybex")), "a box of the shell's own on an empty desktop");
    assert.ok(!allows(at("abc"), at("def")), "another window");
    assert.ok(!allows(at("abc"), at("")), "it closed");
    assert.ok(!allows(at("abc"), at("abc", "Launcher")), "the launcher opened over it");
    assert.ok(!allows(at("", "Launcher"), at("")), "the launcher closed");
    assert.ok(!allows(at(""), at("")), "no window at all");
    assert.ok(!allows(at("abc"), at("abc", "", true)), "a password is asked for");
    assert.ok(!allows(null, at("abc")));

    assert.match(dictation, /onPhaseChanged: \{\s*if \(phase === "finishing"\)\s*target = DictationTarget\.snapshot\(\);/);
    assert.match(dictation, /stdinEnabled: true/);
    // After a restart of the shell no event has named the window in use yet.
    const place = read("Common/DictationTarget.qml");
    assert.match(place, /running: true\s*command: \["hyprctl", "-j", "activewindow"\][\s\S]*?if \(root\.heard\)\s*return;/);
    assert.match(dictation, /deliverProc\.write\(DictationTarget\.allows\(root\.target, event\.window\) \? "type\\n" : "hold\\n"\)/);
    assert.match(dictation, /code === 4\) \{\s*root\.finish\("held"\);/);
    // Held words stay while you go to the right window.
    assert.match(dictation, /interval: root\.phase === "held" \? 15000/);
});

test("Alt+Shift+Space types the last dictation again", () => {
    const bindings = fs.readFileSync(path.join(repo, "desktop/hypr/bindings.lua"), "utf8");
    assert.match(bindings, /bind\("ALT \+ SHIFT \+ SPACE", hl\.dsp\.global\("quickshell:dictationAgain"\),/);
    assert.match(read("shell.qml"), /name: "dictationAgain"[^}]*onPressed: Dictation\.typeLast\(\)/);
    assert.match(dictation, /function typeLast\(\) \{\s*if \(busy \|\| sessionActive \|\| deliverProc\.running\)\s*return;/);
    // The orb names the key as it is set, and is not in the way of the window.
    assert.match(orb, /Keybindings\.keysFor\("dictation\.again"\)/);
    assert.match(orb, /item: root\.action !== "" \? caption : null/);
    assert.match(orb, /readonly property var goal: listening \? DictationTarget : working \? Dictation\.target : null/);
});

test("the history lists its dictations by day, with what is asked once around them", () => {
    const H = load("DictationHistoryHelpers.js");
    const at = (day, hour) => new Date(2026, 11, day, hour).getTime() / 1000;
    const entries = [{ id: "c", time: at(28, 12), text: "The invoice is right", app: "Thunderbird", words: 4 },
        { id: "b", time: at(28, 9), text: "Released tonight", app: "Slack", words: 2, status: "held" },
        { id: "a", time: at(27, 23), text: "Best small speakers", app: "Firefox", words: 3 }];
    const kinds = rows => rows.map(row => row.id || row.kind).join(" ");
    const list = (query, suggested, from = entries) => H.rows(from, H.searched(from), query, suggested);
    assert.equal(kinds(H.rows(entries, [], "", true)), "suggestion day c b day a all");
    // A search is about the words and the app, and nothing else is in the way.
    assert.equal(kinds(list(" INVOICE", true)), "day c");
    assert.equal(kinds(list("firefox", false)), "day a");
    assert.equal(kinds(list("nothing", true)), "");
    assert.equal(kinds(list("", true, [])), "");
    // The list keeps its rows by key, so no two are the same.
    const rows = H.rows(entries, [], "", true);
    assert.equal(new Set(rows.map(row => row.key)).size, rows.length);
    // The arrows skip what is no dictation.
    assert.deepEqual([[-1, 1], [2, 1], [3, 1], [5, 1], [2, -1], [rows.length, -1]].map(([from, step]) => H.nextEntry(rows, from, step)), [2, 3, 5, -1, -1, 5]);
    const now = new Date(2026, 11, 28, 13).getTime();
    assert.deepEqual([at(28, 0), at(27, 23), at(26, 23)].map(time => H.dayOf(time, now)), ["today", "yesterday", "earlier"]);
});

test("this week's words are the ones typed since Monday", () => {
    const H = load("DictationHistoryHelpers.js");
    const entry = (day, words, status = "typed") => ({ time: new Date(2026, 11, day, 9).getTime() / 1000, words, status });
    // 21 December 2026 is a Monday.
    const entries = [entry(27, 7), entry(24, 5, "copied"), entry(21, 100), entry(20, 1000), entry(23, 9, "failed"), entry(22, 9, "held")];
    assert.equal(H.weekWords(entries, new Date(2026, 11, 27, 23).getTime()), 112);
    assert.equal(H.weekWords(entries, new Date(2026, 11, 28, 1).getTime()), 0, "a new week starts empty");
    assert.equal(H.weekWords([], Date.now()), 0);
});

test("a deleted dictation goes for good only once Undo is gone", () => {
    assert.match(dictation, /function deleteEntry\(id\) \{\s*if \(discarded !== id\)\s*letGo\(\);\s*discarded = id;\s*\}/);
    assert.match(dictation, /function closeHistory\(\) \{\s*historyOpen = false;\s*letGo\(\);/);
    assert.match(dictation, /Component\.onDestruction: \{\s*if \(discarded !== ""\)\s*Quickshell\.execDetached\(\["python3", script, "history", "delete", discarded\]\);/);
});
