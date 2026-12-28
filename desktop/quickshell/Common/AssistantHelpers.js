.import "AgentModels.js" as AgentModels

// Assistant selection, display and conversation rules shared by QML and Node tests.
// Super+I held this long is push-to-talk; a shorter press is a tap.
var HOLD_MS = 280;

var AGENT_IDS = ["claude", "codex"];
var AGENT_LABELS = { claude: "Claude Code", codex: "Codex" };
// Brand marks bundled with the shell (BrandIcons.qml).
var AGENT_ICONS = { claude: "claude", codex: "openai" };

// The approval card's glyph for each kind of request.
var APPROVAL_GLYPHS = { command: "terminal", edit: "edit", apply: "deployed_code_update", other: "security" };

var ACTIVE_STATUSES = ["running", "waiting"];
var FINISHED_STATUSES = ["completed", "stopped", "failed"];
// "auto" follows the `cybex agent` default when it is one of ours and
// installed, then Claude Code, then Codex. An explicit choice that is not
// installed is still returned: the service reports it as missing, which
// tells the person what to install.
function resolveAgent(setting, agents, preferred) {
    var installed = function(id) {
        return !!(agents && agents[id] && agents[id].available);
    };
    if (setting === "claude" || setting === "codex")
        return setting;
    var ready = function(id) {
        return installed(id) && agents[id].auth === "ready";
    };
    if (AGENT_IDS.indexOf(preferred) !== -1 && ready(preferred))
        return preferred;
    for (var j = 0; j < AGENT_IDS.length; j++) {
        if (ready(AGENT_IDS[j]))
            return AGENT_IDS[j];
    }
    if (AGENT_IDS.indexOf(preferred) !== -1 && installed(preferred))
        return preferred;
    for (var i = 0; i < AGENT_IDS.length; i++) {
        if (installed(AGENT_IDS[i]))
            return AGENT_IDS[i];
    }
    return "claude";
}

function anyAgent(agents) {
    return AGENT_IDS.some(function(id) {
        return !!(agents && agents[id] && agents[id].available);
    });
}

// The model sent with a turn; "default" leaves it to the agent's own config.
function modelFor(agent, claudeModel, codexModel) {
    var value = agent === "codex" ? codexModel : claudeModel;
    return value && value !== "default" ? value : "";
}

// Retry and Undo run in Software even after the agent has finished.
function appWorking(turn) {
    return !!turn && (turn.installs || []).some(item => item.state === "installing" || item.state === "removing");
}

function active(turn) {
    return !!turn && (ACTIVE_STATUSES.indexOf(turn.status) !== -1 || appWorking(turn));
}

function finished(turn) {
    return !!turn && FINISHED_STATUSES.indexOf(turn.status) !== -1 && !appWorking(turn);
}

// "8 s", "1 min 05 s", "12 min": the worker pill's elapsed time.
function elapsedLabel(ms) {
    var seconds = Math.max(0, Math.floor((ms || 0) / 1000));
    if (seconds < 60)
        return seconds + " s";
    var minutes = Math.floor(seconds / 60);
    if (minutes >= 10)
        return minutes + " min";
    var rest = seconds % 60;
    return minutes + " min " + (rest < 10 ? "0" : "") + rest + " s";
}

// A ~/-relative path reads better in a narrow card than the full home path.
function displayPath(path, home) {
    var value = String(path || "");
    if (home && (value === home || value.indexOf(home + "/") === 0))
        return "~" + value.slice(home.length);
    return value;
}

// Closure changes from `nix store diff-closures` as rows for the review card:
// "obsidian: ∅ → 1.9.12, +148.2 MiB" becomes {name, change, kind}.
function closureChanges(text, limit) {
    var rows = [];
    String(text || "").replace(/\x1b\[[0-?]*[ -/]*[@-~]/g, "").split("\n").forEach(function(line) {
        var match = /^\s*([^:]+):\s*(.+?)\s*$/.exec(line);
        if (!match)
            return;
        var change = match[2];
        var kind = /∅ →/.test(change) ? "added" : /→ ∅/.test(change) ? "removed" : "changed";
        rows.push({ name: match[1].trim(), change: change, kind: kind });
    });
    var max = limit || 8;
    return { rows: rows.slice(0, max), more: Math.max(0, rows.length - max) };
}

// Turns a service failure into the one action that would fix it.
function errorAction(kind, agent) {
    switch (kind) {
    case "auth": return { label: "Sign in", auth: true };
    case "missing": return { label: "Settings", page: "assistant" };
    case "service": return { label: "Start the assistant", unit: "cybexos-assistant.service" };
    default: return null;
    }
}

// A finished turn's reply as it is copied: the text, without the trailing
// whitespace Markdown leaves behind.
function copyText(turn) {
    return String(turn && turn.text || "").replace(/\s+$/, "");
}

// A whole conversation as it is copied: each question, then its answer.
function conversationText(conversation) {
    return ((conversation && conversation.turns) || []).map(function(turn) {
        var answer = turn.status === "failed" ? (turn.error || "") : (turn.text || "");
        return "> " + String(turn.prompt || "").split("\n").join("\n> ") + "\n\n" + answer.replace(/\s+$/, "");
    }).join("\n\n");
}

// ---- conversation history ---------------------------------------------------
// The new box lists this many recent conversations under its suggestions.
var RECENT_LIMIT = 3;
var DAY_MS = 24 * 3600 * 1000;

function startOfDay(ms, offsetDays) {
    var d = new Date(ms);
    return new Date(d.getFullYear(), d.getMonth(), d.getDate() + (offsetDays || 0)).getTime();
}

// The heading a conversation is listed under: "today", "yesterday", "week"
// (the five days before) or "older".
function historyGroup(at, now) {
    if (at >= startOfDay(now, 0))
        return "today";
    if (at >= startOfDay(now, -1))
        return "yesterday";
    if (at >= startOfDay(now, -6))
        return "week";
    return "older";
}

// How a row reads its time: "now", "minutes" (value), "time" (today),
// "yesterday", "weekday" (the last week) or "date". The view formats the
// time, weekday and date in the shell's language.
function historyTime(at, now) {
    var minutes = Math.floor(Math.max(0, now - at) / 60000);
    if (minutes < 1)
        return { kind: "now", value: 0 };
    if (minutes < 60)
        return { kind: "minutes", value: minutes };
    var group = historyGroup(at, now);
    if (group === "today")
        return { kind: "time", value: at };
    if (group === "yesterday")
        return { kind: "yesterday", value: at };
    if (group === "week")
        return { kind: "weekday", value: at };
    return { kind: "date", value: at };
}

// Rows under their day headings, newest first, headings in order.
function groupConversations(rows, now) {
    var order = ["today", "yesterday", "week", "older"];
    var groups = {};
    (rows || []).forEach(function(row) {
        var key = historyGroup(row.updatedAt || 0, now);
        (groups[key] = groups[key] || []).push(row);
    });
    return order.filter(function(key) { return !!groups[key]; }).map(function(key) {
        return { group: key, rows: groups[key] };
    });
}

// A row's status, live while its question runs in the service.
function liveStatus(row, turn) {
    if (row && turn && turn.conversation === row.id && active(turn))
        return turn.status;
    return row ? row.status : "";
}

// Clicking the bar button, a tap of Super+I or the launcher opens a new
// conversation, unless the last one still needs the person: a question
// running or waiting for an answer, or an answer they have not seen.
function opensLastConversation(state) {
    return !!(state.busy || (state.unread && state.hasReply));
}

// Zero and -1 denote an unknown workspace, including on non-Hyprland compositors.
function knownWorkspace(id) {
    return typeof id === "number" && isFinite(id) && id !== 0 && id !== -1;
}

function onWorkspace(all, placed, active) {
    return !!all || !knownWorkspace(placed) || !knownWorkspace(active) || placed === active;
}

// A Hyprland client that covers its display, from its IPC object: fullscreen
// 2 or 3. 1 is maximized, which keeps the bar and its tiled place.
function coversDisplay(ipc) {
    return !!ipc && (ipc.fullscreen === true || Number(ipc.fullscreen) >= 2);
}

// Whether a window covers that workspace, among Hyprland's toplevels
// ({ workspace: { id }, lastIpcObject }).
function fullscreenOn(toplevels, id) {
    if (!knownWorkspace(id))
        return false;
    return Array.prototype.some.call(toplevels || [], function(top) {
        return !!top && !!top.workspace && top.workspace.id === id && coversDisplay(top.lastIpcObject);
    });
}

// ---- replies ------------------------------------------------------------------
// A reply as blocks the assistant draws one by one (AssistantMarkdown.qml), so each has
// its own spacing and look rather than Qt's Markdown defaults (paragraphs
// without space between them, deep list indents):
//   {kind: "text", text}             a paragraph; single newlines break the line
//   {kind: "heading", level, text}
//   {kind: "label", text}            a short line ending in ":" that introduces a list
//   {kind: "group", items: [{title, text}]}   a bullet list whose items all start
//                                    with a bold lead-in ("**Title:** rest")
//   {kind: "list", ordered, items: [{marker, text}]}
//   {kind: "quote", text}, {kind: "table", text}, {kind: "rule"}
//   {kind: "code", lang, text}       a fenced block, with its own Copy button
// Text stays Markdown; inlineHtml() draws a block's inline formatting. An
// unclosed fence (a reply still streaming) runs to the end.
var LABEL_MAX = 60;
var GROUP_TITLE_MAX = 80;

function lineIndent(line) {
    var width = 0;
    for (var i = 0; i < line.length; i++) {
        if (line.charAt(i) === " ")
            width += 1;
        else if (line.charAt(i) === "\t")
            width += 4 - width % 4;
        else
            break;
    }
    return width;
}

function thematicBreak(line) {
    return /^\s{0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$/.test(line);
}

// A list item's line; a lone "-" or "1." is an item still being written.
function listItemOf(line) {
    var match = /^(\s*)([-*+]|\d{1,9}[.)])(?:[ \t]+(.*)|[ \t]*)$/.exec(line);
    if (!match || thematicBreak(line))
        return null;
    return {
        indent: lineIndent(match[1]),
        ordered: /\d/.test(match[2]),
        marker: match[2],
        text: match[3] || ""
    };
}

// "**The details:**" or "The details:" alone on its line, before a list.
function labelText(text) {
    var line = String(text || "").trim();
    if (line === "" || line.indexOf("\n") !== -1)
        return "";
    var wrapped = /^(\*\*|__)([\s\S]+)\1$/.exec(line);
    if (wrapped)
        line = wrapped[2].trim();
    if (line.charAt(line.length - 1) !== ":")
        return "";
    line = line.slice(0, -1).trim();
    var inner = /^(\*\*|__)([\s\S]+)\1$/.exec(line);
    if (inner)
        line = inner[2].trim();
    return line !== "" && line.length <= LABEL_MAX ? line : "";
}

// "**Title:** rest", "**Title.** rest", "**Title** — rest", "**Title**: rest"
// or a bold title alone. A bold word that only starts a sentence ("**Don't**
// unplug it") is no title. While a reply streams, the last item may still be
// typing its lead-in.
function leadIn(text, last) {
    var source = String(text || "");
    var match = /^(\*\*|__)([\s\S]+?)\1([\s\S]*)$/.exec(source);
    if (match) {
        var inside = match[2].trim();
        var separated = /[:.]$/.test(inside) || /^\s*(?::|—|–|-(?=\s))/.test(match[3]) || match[3].trim() === "";
        var title = inside.replace(/\s*[:.]$/, "").trim();
        if (!separated || title === "" || title.length > GROUP_TITLE_MAX || title.indexOf("\n") !== -1)
            return null;
        return { title: title, text: match[3].replace(/^\s*(?::|—|–|-(?=\s))?\s*/, "") };
    }
    var partial = /^(\*\*|__)([^*_\n]*)$/.exec(source);
    if (last && partial && partial[2].length <= GROUP_TITLE_MAX)
        return { title: partial[2].trim(), text: "" };
    return null;
}

function listBlock(list) {
    var items = list.items.map(function(item) {
        return { marker: item.marker, text: item.lines.join("\n").replace(/\s+$/, "") };
    });
    if (!list.ordered) {
        var rows = [];
        for (var i = 0; i < items.length; i++) {
            var row = leadIn(items[i].text, i === items.length - 1);
            if (!row)
                break;
            rows.push(row);
        }
        if (rows.length === items.length && rows.length > 0)
            return { kind: "group", items: rows };
    }
    return {
        kind: "list",
        ordered: list.ordered,
        items: items.map(function(item) {
            return { marker: list.ordered ? item.marker.replace(")", ".") : "", text: item.text };
        })
    };
}

function proseBlocks(lines, blocks) {
    var paragraph = [];
    var list = null;
    var quote = null;
    var table = null;

    function flushParagraph() {
        var joined = paragraph.join("\n").replace(/^\s+|\s+$/g, "");
        if (joined !== "")
            blocks.push({ kind: "text", text: joined });
        paragraph = [];
    }
    function flushList() {
        if (list)
            blocks.push(listBlock(list));
        list = null;
    }
    function flushQuote() {
        if (quote)
            blocks.push({ kind: "quote", text: quote.join("\n").replace(/^\s+|\s+$/g, "") });
        quote = null;
    }
    function flushTable() {
        if (table)
            blocks.push({ kind: "table", text: table.join("\n") });
        table = null;
    }
    function flushAll() {
        flushParagraph();
        flushList();
        flushQuote();
        flushTable();
    }

    for (var i = 0; i < lines.length; i++) {
        var line = lines[i].replace(/\r$/, "");
        if (line.trim() === "") {
            flushParagraph();
            flushQuote();
            flushTable();
            if (list)
                list.blank = true;
            continue;
        }
        var item = listItemOf(line);
        var indent = lineIndent(line);
        var heading = /^\s{0,3}(#{1,6})[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$/.exec(line);
        var interrupts = !!heading || thematicBreak(line) || /^\s{0,3}>/.test(line) || /^\s*\|/.test(line);

        if (list) {
            var last = list.items[list.items.length - 1];
            if (item && item.indent <= list.indent + 1 && item.ordered === list.ordered) {
                list.items.push({ marker: item.marker, lines: [item.text] });
                list.blank = false;
                continue;
            }
            if (!interrupts && (indent >= list.indent + 2 || (!list.blank && !item))) {
                // A nested item reads as a line of its own inside its parent.
                var nested = indent >= list.indent + 2 ? listItemOf(line) : null;
                last.lines.push(nested ? (nested.ordered ? nested.marker.replace(")", ".") + " " : "◦ ") + nested.text
                    : line.trim());
                list.blank = false;
                continue;
            }
            flushList();
        }

        if (heading) {
            flushAll();
            blocks.push({ kind: "heading", level: heading[1].length, text: heading[2] });
            continue;
        }
        // A setext underline; one "-" is more likely a list item being written.
        if (paragraph.length > 0 && /^\s{0,3}(={2,}|-{2,})[ \t]*$/.test(line)) {
            var title = paragraph.join("\n").trim();
            paragraph = [];
            blocks.push({ kind: "heading", level: line.trim().charAt(0) === "=" ? 1 : 2, text: title });
            continue;
        }
        if (thematicBreak(line)) {
            flushAll();
            blocks.push({ kind: "rule" });
            continue;
        }
        var quoted = /^\s{0,3}>[ \t]?(.*)$/.exec(line);
        if (quoted) {
            flushParagraph();
            flushTable();
            quote = quote || [];
            quote.push(quoted[1]);
            continue;
        }
        flushQuote();
        if (/^\s*\|/.test(line)) {
            flushParagraph();
            table = table || [];
            table.push(line);
            continue;
        }
        flushTable();
        if (item) {
            flushParagraph();
            // A short line ending in ":" right before the list names it.
            var previous = blocks[blocks.length - 1];
            var label = previous && previous.kind === "text" ? labelText(previous.text) : "";
            if (label !== "")
                blocks[blocks.length - 1] = { kind: "label", text: label };
            list = { ordered: item.ordered, indent: item.indent, blank: false,
                items: [{ marker: item.marker, lines: [item.text] }] };
            continue;
        }
        paragraph.push(line);
    }
    flushAll();
}

function markdownBlocks(text) {
    var lines = String(text || "").split("\n");
    var blocks = [];
    var prose = [];
    var code = null;
    for (var i = 0; i < lines.length; i++) {
        var line = lines[i];
        var fence = /^\s{0,3}(`{3,}|~{3,})\s*([^`\s]*)/.exec(line);
        if (code === null && fence) {
            proseBlocks(prose, blocks);
            prose = [];
            code = { marker: fence[1], lang: fence[2] || "", lines: [] };
        } else if (code !== null && new RegExp("^\\s{0,3}" + code.marker.charAt(0) + "{" + code.marker.length + ",}\\s*$").test(line)) {
            blocks.push({ kind: "code", lang: code.lang, text: code.lines.join("\n") });
            code = null;
        } else if (code !== null) {
            code.lines.push(line);
        } else {
            prose.push(line);
        }
    }
    if (code !== null)
        blocks.push({ kind: "code", lang: code.lang, text: code.lines.join("\n") });
    proseBlocks(prose, blocks);
    return blocks;
}

// A block's inline Markdown as the small HTML subset Qt's rich text draws:
// bold, italics, strikethrough, `code` on a faint chip, links (web, mail and
// bare URLs), and a line break for each newline. Everything else, raw HTML
// included, shows as written. `style`: {link, code, mono} — the link colour,
// the code chip's fill and the monospace family.
function escapeHtml(text) {
    return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}

function inlineHtml(text, style) {
    var options = style || {};
    var tokens = [];
    function token(html) {
        tokens.push(html);
        return "" + (tokens.length - 1) + "";
    }
    function link(href, labelHtml) {
        var inner = options.link ? "<font color=\"" + escapeHtml(options.link) + "\">" + labelHtml + "</font>" : labelHtml;
        return token("<a href=\"" + escapeHtml(href) + "\">" + inner + "</a>");
    }
    var source = String(text || "").replace(/[]/g, "");

    // Code spans first: nothing inside them is Markdown.
    var out = "";
    var i = 0;
    while (i < source.length) {
        if (source.charAt(i) !== "`") {
            out += source.charAt(i);
            i += 1;
            continue;
        }
        var run = 1;
        while (source.charAt(i + run) === "`")
            run += 1;
        var ticks = source.substr(i, run);
        var close = -1;
        var search = i + run;
        while (search < source.length) {
            var at = source.indexOf(ticks, search);
            if (at === -1)
                break;
            if (source.charAt(at + run) !== "`" && source.charAt(at - 1) !== "`") {
                close = at;
                break;
            }
            search = at + run;
            while (source.charAt(search) === "`")
                search += 1;
        }
        if (close === -1) {
            out += ticks;
            i += run;
            continue;
        }
        var code = source.slice(i + run, close).replace(/\n/g, " ");
        if (/^ [\s\S]*[^ ][\s\S]* $/.test(code))
            code = code.slice(1, -1);
        var css = "white-space:pre-wrap;";
        if (options.mono)
            css += "font-family:'" + String(options.mono).replace(/['"<>]/g, "") + "';";
        if (options.code)
            css += "background-color:" + escapeHtml(options.code) + ";";
        out += token("<span style=\"" + css + "\"> " + escapeHtml(code) + " </span>");
        i = close + run;
    }
    source = out;

    source = source.replace(/\\([!-\/:-@\[-`{-~])/g, function(match, character) {
        return token(escapeHtml(character));
    });
    source = source.replace(/<((?:https?:\/\/|mailto:)[^\s<>]+)>/gi, function(match, href) {
        return link(href, escapeHtml(href));
    });
    source = source.replace(/!?\[([^\]\n]*)\]\(\s*<?([^)\s>]+)>?(?:\s+(?:"[^"\n]*"|'[^'\n]*'))?\s*\)/g,
        function(match, label, href) {
            if (match.charAt(0) === "!")
                return label;
            return link(href, inlineHtml(label, { mono: options.mono, code: options.code }));
        });
    source = source.replace(/(^|[\s(])((?:https?:\/\/)[^\s<>]+?)(?=[.,;:!?)\]]*(?:\s|$))/gi, function(match, before, href) {
        return before + link(href, escapeHtml(href));
    });

    source = escapeHtml(source);
    source = source.replace(/\*\*(?=\S)([\s\S]*?\S)\*\*/g, "<b>$1</b>");
    source = source.replace(/(^|[^A-Za-z0-9_])__(?=\S)([\s\S]*?\S)__(?![A-Za-z0-9_])/g, "$1<b>$2</b>");
    source = source.replace(/~~(?=\S)([\s\S]*?\S)~~/g, "<s>$1</s>");
    source = source.replace(/(^|[^*\\])\*(?=[^\s*])([\s\S]*?[^\s*\\])\*(?!\*)/g, "$1<i>$2</i>");
    source = source.replace(/(^|[^A-Za-z0-9_])_(?=[^\s_])([\s\S]*?[^\s_])_(?![A-Za-z0-9_])/g, "$1<i>$2</i>");
    source = source.replace(/(?: {2,}|\\)?\n/g, "<br>");

    var restored = source;
    for (var guard = 0; guard < 4 && //.test(restored); guard++) {
        restored = restored.replace(/(\d+)/g, function(match, index) {
            return tokens[Number(index)];
        });
    }
    return restored;
}

// The reply's first paragraph as its headline: the first sentence stands out,
// the rest of the paragraph follows quieter. Null when the paragraph has no
// short first sentence to lead with. A sentence still streaming leads whole.
var LEAD_SENTENCE_MAX = 180;
var ABBREVIATIONS = /(?:^|[\s(])(?:e\.g|i\.e|etc|vs|approx|incl|Mr|Mrs|Ms|Dr|St|No|Nr)\.$/i;

function balanced(text) {
    var source = String(text).replace(/`[^`]*`/g, "");
    var count = function(pattern) {
        var found = source.match(pattern);
        return found ? found.length : 0;
    };
    return count(/\*\*/g) % 2 === 0 && count(/__/g) % 2 === 0 && count(/`/g) % 2 === 0
        && count(/\[/g) === count(/\]/g) && count(/\(/g) === count(/\)/g);
}

function leadParts(text) {
    var source = String(text || "").replace(/^\s+|\s+$/g, "");
    if (source === "")
        return null;
    var pattern = /[.!?…]["'”’)\]*_]*(?=\s)/g;
    var match;
    while ((match = pattern.exec(source)) !== null) {
        var end = match.index + match[0].length;
        var first = source.slice(0, end);
        if (ABBREVIATIONS.test(first) || !balanced(first))
            continue;
        if (first.length > LEAD_SENTENCE_MAX)
            return null;
        return { first: first, rest: source.slice(end).replace(/^\s+/, "") };
    }
    return source.length <= LEAD_SENTENCE_MAX ? { first: source, rest: "" } : null;
}

// ---- what changed ------------------------------------------------------------------
// "barOpacity" reads "Bar opacity" when the settings index has no label for it.
function humanizeKey(key) {
    var words = String(key || "").replace(/([a-z0-9])([A-Z])/g, "$1 $2").replace(/[_-]+/g, " ").trim();
    return words === "" ? "" : words.charAt(0).toUpperCase() + words.slice(1).toLowerCase();
}

// A setting's value as a change row shows it: On/Off, 80% for a 0–1
// opacity, a short text.
function formatValue(value, present) {
    if (present === false)
        return "default";
    if (value === null || value === undefined)
        return "none";
    if (value === true)
        return "On";
    if (value === false)
        return "Off";
    if (typeof value === "number") {
        if (value > 0 && value < 1 && String(value).length <= 5)
            return Math.round(value * 100) + "%";
        return String(value);
    }
    if (typeof value === "string")
        return value === "" ? "empty" : value.length > 28 ? value.slice(0, 27) + "…" : value;
    var text = JSON.stringify(value);
    return text.length > 28 ? text.slice(0, 27) + "…" : text;
}

function settingRow(key, rows) {
    for (var i = 0; i < (rows || []).length; i++) {
        if (rows[i].key === key)
            return rows[i];
    }
    return null;
}

// A setting's value where the file had none: the default it stood at, when
// `defaults` (Settings.defaults) knows the key, so a row reads "Off → On"
// rather than "default → On".
function settingValue(key, value, present, defaults) {
    if (present === false && defaults && Object.prototype.hasOwnProperty.call(defaults, key))
        return formatValue(defaults[key], true);
    return formatValue(value, present);
}

// One change from the service's log as a row reads: what, old → new, and
// whether Undo is offered (docs/assistant.md). A setting is named as
// Settings names it, with where it lives ("Appearance · Theme") in `place`
// and that page in `page`;
// `defaults` resolves a value the file did not hold yet.
function changeRow(change, rows, defaults) {
    var c = change || {};
    var row = { id: c.id, kind: c.kind, status: c.status, undoable: !!c.undoable, at: c.at || 0,
        question: c.question || "", conversation: c.conversation || "", label: "", before: "", after: "",
        detail: "", place: "", page: "", glyph: "edit", action: "undo" };
    switch (c.kind) {
    case "setting": {
        var found = settingRow(c.key, rows);
        row.label = found ? found.label : humanizeKey(c.key);
        row.place = found ? [found.pageLabel || "", found.group || ""].filter(function(part) { return part !== ""; })
            .join(" · ") : "";
        row.page = found ? found.page || "" : "";
        row.before = settingValue(c.key, c.before, c.hadBefore, defaults);
        row.after = settingValue(c.key, c.after, c.hasAfter, defaults);
        row.glyph = /^(wall|palette|theme|accent|font|bar|glass)/i.test(c.key || "") ? "palette" : "tune";
        break;
    }
    case "file":
        row.label = c.path || "";
        row.detail = (c.files && c.files[0] && c.files[0].op) || c.op || "modified";
        row.glyph = "description";
        row.action = row.detail === "created" ? "delete" : "undo";
        break;
    case "plugin":
        row.label = c.name || c.plugin || "";
        row.detail = c.op || "created";
        row.glyph = "widgets";
        row.action = c.op === "created" ? "remove" : "undo";
        break;
    case "app":
        row.label = (c.app && (c.app.name || c.app.id)) || "";
        row.detail = c.op || "installed";
        row.glyph = "apps";
        row.action = c.op === "installed" ? "remove" : "undo";
        break;
    case "routine":
        row.label = (c.routine && c.routine.title) || "";
        row.detail = c.op === "deleted" ? "removed" : "created";
        row.glyph = "repeat";
        row.action = c.op === "created" ? "remove" : "undo";
        break;
    case "system":
        row.label = "System change";
        row.detail = c.transaction || "";
        row.glyph = "deployed_code_update";
        row.action = "review";
        break;
    }
    return row;
}

// Rows under day headings, as History groups conversations.
function groupChanges(changes, now) {
    return groupConversations((changes || []).map(function(change) {
        return Object.assign({}, change, { updatedAt: change.at || 0 });
    }), now);
}

// ---- the suggestion that fits the moment ----------------------------------------------
var SITUATION_MS = 3600 * 1000;
var REPEATS = 3;

// The one situational suggestion, or null: a failure first, then a kept
// update, then a warning repeated in notifications. `state` holds the
// moments the shell noticed: {now, updateFailed: {at, version}, kept: {at,
// version}, warnings: [{key, summary, at}], dismissedAt}. Each lasts an hour
// and ends once used or when the assistant is asked something else (dismissedAt).
function situation(state) {
    var s = state || {};
    var now = s.now || 0;
    var fresh = function(at) {
        return typeof at === "number" && at > 0 && now - at < SITUATION_MS && at > (s.dismissedAt || 0);
    };
    if (s.updateFailed && fresh(s.updateFailed.at))
        return { kind: "update-failed", at: s.updateFailed.at, version: s.updateFailed.version || "" };
    if (s.kept && fresh(s.kept.at))
        return { kind: "kept", at: s.kept.at, version: s.kept.version || "" };
    var counts = {};
    var latest = {};
    (s.warnings || []).forEach(function(warning) {
        if (!fresh(warning.at))
            return;
        counts[warning.key] = (counts[warning.key] || 0) + 1;
        if (!latest[warning.key] || warning.at > latest[warning.key].at)
            latest[warning.key] = warning;
    });
    var best = null;
    Object.keys(counts).forEach(function(key) {
        if (counts[key] >= REPEATS && (!best || latest[key].at > best.at))
            best = { kind: "repeated", at: latest[key].at, summary: latest[key].summary, count: counts[key] };
    });
    return best;
}

// Whether a notification reads as something going wrong, which earns it an
// Ask Cybex action and counts toward a repeated warning.
function looksLikeFailure(summary, body, critical) {
    if (critical)
        return true;
    return /\b(fail(ed|s|ure)?|error|could ?n[o']t|can ?n[o']t|unable|disconnected|lost|crash(ed)?|denied|problem)\b/i
        .test(String(summary || "") + " " + String(body || "").slice(0, 400));
}

// ---- agent and model ------------------------------------------------------------------
// The models come from AgentModels.js, which Settings and Notes read too.
// `current`, a chosen model the list does not have (a vendor renamed it),
// is offered as itself (`unknown: true`) rather than as nothing.
function modelChoices(agent, current) {
    return AgentModels.choices(agent, current);
}

function modelLabel(agent, value) {
    var choices = modelChoices(agent);
    for (var i = 0; i < choices.length; i++) {
        if (choices[i].value === value)
            return choices[i].label;
    }
    return value || "Default";
}

// How hard the agent thinks (AgentModels.js, its labels too). "default"
// leaves it to the agent's own configuration; Codex also has "none".
var CLAUDE_EFFORTS = [AgentModels.DEFAULT_EFFORT].concat(AgentModels.efforts("claude"));
var CODEX_EFFORTS = [AgentModels.DEFAULT_EFFORT].concat(AgentModels.efforts("codex"));

function effortChoices(agent) {
    return agent === "codex" ? CODEX_EFFORTS : CLAUDE_EFFORTS;
}

// The picker's segment widths in a track `room` wide with `gap` between
// them, each needing `needed[i]` for its whole label: equal while every
// label fits its share; else each label's own width and the rest of the room
// shared equally, so a longer word ("Default") is not cut off; equal again
// when even that does not fit, and the labels elide.
function segmentWidths(room, gap, needed) {
    var count = needed.length;
    if (count === 0)
        return [];
    var inner = Math.max(0, room - gap * (count - 1));
    var equal = inner / count;
    var total = needed.reduce(function(sum, width) { return sum + width; }, 0);
    if (needed.every(function(width) { return width <= equal; }) || total > inner)
        return needed.map(function() { return equal; });
    var share = (inner - total) / count;
    return needed.map(function(width) { return width + share; });
}

// The effort sent with a turn: "" leaves it to the agent, like modelFor.
function effortFor(agent, claudeEffort, codexEffort) {
    var value = agent === "codex" ? codexEffort : claudeEffort;
    if (!value || value === "default")
        return "";
    return effortChoices(agent).some(function(choice) { return choice.value === value; }) ? value : "";
}

// ---- telling the person ----------------------------------------------------------------
// A question that took this long earns a notification when it finishes out of sight.
var NOTIFY_AFTER_MS = 20000;

var NOTIFY_APP_NAME = "Ask Cybex";

function ownNotification(appName) {
    return appName === NOTIFY_APP_NAME;
}

// Whether a turn's moment ("finished" or "waiting") becomes a notification.
function notifies(setting, moment, boxVisible, durationMs) {
    if (setting === "never")
        return false;
    if (setting === "closed" && boxVisible)
        return false;
    if (moment === "waiting")
        return true;
    return durationMs >= NOTIFY_AFTER_MS;
}

// ---- the window in front ----------------------------------------------------------------------
// A window's title without its app's name at the end, which its chip already
// says: "Hotels in Lisbon — Mozilla Firefox" is "Hotels in Lisbon".
function windowTitle(title, app) {
    var text = String(title || "").trim();
    var name = String(app || "").trim().toLowerCase();
    if (name === "")
        return text;
    var cut = text.match(/^(.*\S)\s+[—–|-]\s+([^—–|]+)$/);
    if (!cut)
        return text;
    var tail = cut[2].trim().toLowerCase();
    return tail.indexOf(name) !== -1 || name.indexOf(tail) !== -1 ? cut[1].trim() : text;
}

// Whether that app shows pages, by its own desktop entry or its class.
function isBrowser(categories, appClass) {
    var listed = [];
    for (var i = 0; categories && i < categories.length; i++)
        listed.push(String(categories[i]));
    return listed.indexOf("WebBrowser") !== -1
        || /firefox|chrom(e|ium)|brave|vivaldi|librewolf|epiphany|falkon/i.test(String(appClass || ""));
}

// ---- attachments ----------------------------------------------------------------------------
var IMAGE_EXTENSIONS = ["png", "jpg", "jpeg", "webp", "gif"];
var ATTACHMENT_GLYPHS = { window: "window", selection: "select", image: "photo", text: "warning", file: "attach_file" };

function attachmentGlyph(kind) {
    return ATTACHMENT_GLYPHS[kind] || "attach_file";
}
var MAX_ATTACHMENTS = 8;

function isImagePath(path) {
    var match = /\.([A-Za-z0-9]+)$/.exec(String(path || ""));
    return !!match && IMAGE_EXTENSIONS.indexOf(match[1].toLowerCase()) !== -1;
}

// file:///home/a%20b.txt → /home/a b.txt; anything not a local file → "".
function localPath(url) {
    var text = String(url || "");
    if (text.indexOf("file://") !== 0)
        return text.charAt(0) === "/" ? text : "";
    try {
        return decodeURIComponent(text.slice(7).replace(/^localhost/, ""));
    } catch (e) {
        return "";
    }
}

function lineCount(text) {
    var value = String(text || "").replace(/\n+$/, "");
    return value === "" ? 0 : value.split("\n").length;
}

function sizeLabel(bytes) {
    var value = Math.max(0, bytes || 0);
    if (value < 1024)
        return value + " B";
    if (value < 1024 * 1024)
        return Math.round(value / 1024) + " KB";
    return (value / 1024 / 1024).toFixed(1) + " MB";
}

var exported = {
    HOLD_MS: HOLD_MS,
    AGENT_IDS: AGENT_IDS,
    AGENT_LABELS: AGENT_LABELS,
    AGENT_ICONS: AGENT_ICONS,
    APPROVAL_GLYPHS: APPROVAL_GLYPHS,
    resolveAgent: resolveAgent,
    anyAgent: anyAgent,
    modelFor: modelFor,
    active: active,
    appWorking: appWorking,
    finished: finished,
    elapsedLabel: elapsedLabel,
    displayPath: displayPath,
    closureChanges: closureChanges,
    errorAction: errorAction,
    copyText: copyText,
    RECENT_LIMIT: RECENT_LIMIT,
    startOfDay: startOfDay,
    historyGroup: historyGroup,
    historyTime: historyTime,
    groupConversations: groupConversations,
    liveStatus: liveStatus,
    opensLastConversation: opensLastConversation,
    knownWorkspace: knownWorkspace,
    onWorkspace: onWorkspace,
    coversDisplay: coversDisplay,
    fullscreenOn: fullscreenOn,
    conversationText: conversationText,
    markdownBlocks: markdownBlocks,
    inlineHtml: inlineHtml,
    leadParts: leadParts,
    LEAD_SENTENCE_MAX: LEAD_SENTENCE_MAX,
    humanizeKey: humanizeKey,
    formatValue: formatValue,
    settingRow: settingRow,
    settingValue: settingValue,
    changeRow: changeRow,
    groupChanges: groupChanges,
    SITUATION_MS: SITUATION_MS,
    situation: situation,
    looksLikeFailure: looksLikeFailure,
    modelChoices: modelChoices,
    modelLabel: modelLabel,
    effortChoices: effortChoices,
    segmentWidths: segmentWidths,
    effortFor: effortFor,
    NOTIFY_AFTER_MS: NOTIFY_AFTER_MS,
    NOTIFY_APP_NAME: NOTIFY_APP_NAME,
    ownNotification: ownNotification,
    notifies: notifies,
    windowTitle: windowTitle,
    isBrowser: isBrowser,
    isImagePath: isImagePath,
    localPath: localPath,
    lineCount: lineCount,
    sizeLabel: sizeLabel,
    MAX_ATTACHMENTS: MAX_ATTACHMENTS,
    attachmentGlyph: attachmentGlyph
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
