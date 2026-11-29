.pragma library

// The one list of the agents' models and effort levels (docs/assistant.md):
// the Assistant's picker and Settings → Assistant (AssistantHelpers.js) and
// the Notes widget's title generation (SettingsHelpers.js) all read it, so a
// vendor's rename is changed here once. Claude's aliases are the ones the
// installed CLI advertises; the Codex tiers and effort support come from the
// OpenAI model catalog. No Qt APIs: Node tests load it too.

var CLAUDE_MODELS = [
    { value: "fable", label: "Fable" },
    { value: "sonnet", label: "Sonnet" },
    { value: "opus", label: "Opus" }
];
var CODEX_MODELS = [
    { value: "gpt-5.6-luna", label: "Luna" },
    { value: "gpt-5.6-terra", label: "Terra" },
    { value: "gpt-5.6-sol", label: "Sol" }
];

// How hard the agent thinks. Codex alone has "none". `label` is the name
// Settings, the picker's spoken name and its button's name use; `short`
// fits the picker's narrow segments. Shown through I18n.tr (the English
// is the catalog's key; tests/quickshell/i18n-keys.cjs lists them).
var EFFORTS = [
    { value: "none", label: "None", short: "None" },
    { value: "low", label: "Low", short: "Low" },
    { value: "medium", label: "Medium", short: "Med" },
    { value: "high", label: "High", short: "High" },
    { value: "xhigh", label: "Extra high", short: "XHigh" },
    { value: "max", label: "Max", short: "Max" }
];
// The picker's choice that leaves it to the agent's own configuration
// (Settings names whose: "Claude Code's default", "Codex's default").
var DEFAULT_EFFORT = { value: "default", label: "Default", short: "Default" };
var CLAUDE_EFFORTS = EFFORTS.filter(function(choice) { return choice.value !== "none"; });
var CODEX_EFFORTS = EFFORTS;

// What the assistant service accepts as a model name (server.py's MODEL).
var MODEL_PATTERN = /^[A-Za-z0-9][A-Za-z0-9._:\/\[\]-]{0,79}$/;

function models(agent) {
    return agent === "codex" ? CODEX_MODELS : CLAUDE_MODELS;
}

function efforts(agent) {
    return agent === "codex" ? CODEX_EFFORTS : CLAUDE_EFFORTS;
}

// An effort's English name by value, `short` for the picker's segments; a
// value the list does not have is shown as itself.
function effortLabel(value, short) {
    var all = [DEFAULT_EFFORT].concat(EFFORTS);
    for (var i = 0; i < all.length; i++) {
        if (all[i].value === value)
            return short ? all[i].short : all[i].label;
    }
    return String(value || "");
}

function values(choices) {
    return choices.map(function(choice) { return choice.value; });
}

function listed(agent, value) {
    return values(models(agent)).indexOf(value) !== -1;
}

// A saved model for `agent`: "default", one of its listed models, or a name
// the list does not have (yet, or any more: a vendor renamed it), which is
// kept as it is so the choice is not lost and shows as itself. Another
// agent's listed model, or anything the service would refuse, is `fallback`.
function savedModel(agent, value, fallback) {
    if (value === "default" || listed(agent, value))
        return value;
    if (typeof value !== "string" || !MODEL_PATTERN.test(value))
        return fallback;
    var other = agent === "codex" ? "claude" : "codex";
    return listed(other, value) ? fallback : value;
}

// The models to offer: "default" first, then the list and, when `current`
// is a name the list does not have, that name (`unknown: true`), so a picker
// can show what is chosen rather than nothing.
function choices(agent, current) {
    var list = [{ value: "default", label: "Default" }].concat(models(agent));
    if (current && current !== "default" && !listed(agent, current))
        list.push({ value: current, label: current, unknown: true });
    return list;
}

var exported = {
    CLAUDE_MODELS: CLAUDE_MODELS,
    CODEX_MODELS: CODEX_MODELS,
    EFFORTS: EFFORTS,
    DEFAULT_EFFORT: DEFAULT_EFFORT,
    MODEL_PATTERN: MODEL_PATTERN,
    models: models,
    efforts: efforts,
    effortLabel: effortLabel,
    listed: listed,
    savedModel: savedModel,
    choices: choices
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
