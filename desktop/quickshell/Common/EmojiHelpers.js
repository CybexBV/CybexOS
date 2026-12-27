// The launcher's emoji: reading the bundled list (assets/emoji/emoji.tsv,
// scripts/update-emoji), finding one by name or by what it means, skin tones
// and the ones used before. No Qt APIs, so Node tests it.

// In the order of the file's group numbers. Each has a button of its own.
var GROUPS = [
    { label: "Smileys", glyph: "mood-smile" },
    { label: "People", glyph: "users" },
    { label: "Animals and nature", glyph: "leaf" },
    { label: "Food and drink", glyph: "coffee" },
    { label: "Travel and places", glyph: "map-pin" },
    { label: "Activities", glyph: "device-gamepad-2" },
    { label: "Objects", glyph: "briefcase" },
    { label: "Symbols", glyph: "hash" },
    { label: "Flags", glyph: "flag" }
];
var USED_GLYPH = "history";

var TONES = [
    { id: "", label: "No skin tone" },
    { id: "🏻", label: "Light" },
    { id: "🏼", label: "Medium-light" },
    { id: "🏽", label: "Medium" },
    { id: "🏾", label: "Medium-dark" },
    { id: "🏿", label: "Dark" }
];

// What a new account sees first, and what wins between equal matches:
// "heart" means the red one before the one with an arrow through it.
var POPULAR = ["😂", "❤️", "👍", "😊", "🙏", "🎉", "🔥", "😍", "😅", "👏", "💪", "✅",
    "😭", "🥰", "😉", "🤔", "👀", "🚀", "✨", "💯", "🙌", "👋", "😎", "🤣"];
var USED_LIMIT = 24;
var USED_KEPT = 72;
// Twenty-five lines of them: past that, another letter is quicker.
var FOUND_LIMIT = 300;

function plain(value) {
    return String(value || "").replace(/\ufe0f/g, "");
}

function parse(text) {
    var popular = {};
    POPULAR.forEach(function(emoji, index) { popular[plain(emoji)] = POPULAR.length - index; });
    return String(text || "").split("\n").filter(function(line) {
        return line !== "" && line.indexOf("# ") !== 0;
    }).map(function(line, index) {
        var field = line.split("\t");
        return field.length < 7 ? null : {
            emoji: field[0],
            group: Number(field[1]) || 0,
            toned: field[2],
            en: { name: field[3], words: field[4] === "" ? [] : field[4].split("|") },
            nl: { name: field[5], words: field[6] === "" ? [] : field[6].split("|") },
            index: index,
            popular: popular[plain(field[0])] || 0
        };
    }).filter(Boolean);
}

function names(entry, language) {
    return language === "nl" ? entry.nl : entry.en;
}

function validTone(tone) {
    return TONES.some(function(entry) { return entry.id === tone; }) ? tone : "";
}

// This emoji in a skin tone; itself where it has none. A couple has two.
function withTone(entry, tone) {
    return tone && entry.toned !== "" ? entry.toned.split("%").join(tone) : entry.emoji;
}

function split(value) {
    return String(value || "").toLowerCase().split(/[\s:,.()“”"!’'-]+/).filter(Boolean);
}

// How well one typed word finds an emoji in one language.
function tokenScore(text, token) {
    if (text.lower === undefined) {
        text.lower = text.name.toLowerCase();
        text.parts = split(text.name);
        text.lowerWords = text.words.map(function(word) { return word.toLowerCase(); });
        text.all = text.lower + "|" + text.lowerWords.join("|");
    }
    // Most emoji are ruled out here, so a key costs little.
    if (text.all.indexOf(token) === -1)
        return -1;
    if (text.lower === token)
        return 1000;
    if (text.parts.indexOf(token) !== -1)
        return 800;
    if (text.lowerWords.indexOf(token) !== -1)
        return 700;
    if (text.parts.some(function(part) { return part.indexOf(token) === 0; }))
        return 600;
    // One letter starts a word of nearly every emoji.
    if (token.length < 2)
        return -1;
    if (text.lowerWords.some(function(word) {
        return word.indexOf(token) === 0 || word.indexOf(" " + token) !== -1;
    }))
        return 500;
    // Dutch joins its words: "handdruk" is found by "druk" too.
    return token.length > 2 && text.lower.indexOf(token) !== -1 ? 200 : -1;
}

// Every typed word must fit, all in one language: "red heart", "rood hart".
function score(entry, query, language) {
    var typed = String(query || "").trim().toLowerCase();
    if (plain(typed) === plain(entry.emoji))
        return 2000;
    var tokens = split(typed);
    if (tokens.length === 0)
        return typed.length > 1 && entry.en.words.concat(entry.nl.words).indexOf(typed) !== -1 ? 700 : -1;
    var best = -1;
    [entry.en, entry.nl].forEach(function(text, at) {
        var total = 0;
        for (var i = 0; i < tokens.length; i++) {
            var one = tokenScore(text, tokens[i]);
            if (one < 0)
                return;
            total += one;
        }
        // Between equals the plainest name wins: the Netherlands' flag comes
        // before that of the Caribbean Netherlands.
        total = total / tokens.length + (text.lower === typed ? 600 : 0)
            + Math.max(0, 40 - 10 * text.parts.length);
        if ((at === 1) === (language === "nl"))
            total += 50;
        best = Math.max(best, total);
    });
    return best;
}

function row(entry, language, tone, section) {
    var text = names(entry, language);
    return {
        providerId: "emoji",
        kind: "emoji",
        section: section,
        title: text.name.charAt(0).toUpperCase() + text.name.slice(1),
        subtitle: text.words.slice(0, 6).join(", "),
        value: withTone(entry, tone),
        base: entry.emoji,
        toned: entry.toned,
        entry: entry
    };
}

// The best matches first. Emoji used before and popular ones win between
// matches that are as good.
function search(entries, query, options) {
    var used = usedOrder(options.usage);
    return entries.map(function(entry) {
        var value = score(entry, query, options.language);
        if (value < 0)
            return null;
        var at = used.indexOf(entry.emoji);
        return { entry: entry, score: value + (entry.popular ? 100 + entry.popular : 0)
            + (at === -1 ? 0 : 150 - Math.min(100, at)) };
    }).filter(Boolean).sort(function(a, b) {
        return b.score - a.score || a.entry.index - b.entry.index;
    }).slice(0, FOUND_LIMIT).map(function(found) { return row(found.entry, options.language, options.tone, "found"); });
}

// Nothing typed: the ones used last (popular ones on a new account), then
// every group in Unicode's order.
function browse(entries, options) {
    var byEmoji = {};
    entries.forEach(function(entry) { byEmoji[plain(entry.emoji)] = entry; });
    var used = usedOrder(options.usage).slice(0, USED_LIMIT);
    var first = used.length > 0 ? used : POPULAR;
    return first.map(function(emoji) { return byEmoji[plain(emoji)]; }).filter(Boolean)
        .map(function(entry) { return row(entry, options.language, options.tone, used.length > 0 ? "used" : "popular"); })
        .concat(entries.map(function(entry) {
            return row(entry, options.language, options.tone, "group-" + entry.group);
        }));
}

// ---- what was used before --------------------------------------------------
// {"tone": "🏽", "used": ["❤️", …]}, the last used first.
function parseUsage(text) {
    var value;
    try {
        value = JSON.parse(String(text || ""));
    } catch (error) {
        value = null;
    }
    var used = value && (Array.isArray(value.used) || value.used instanceof Array) ? value.used : [];
    return {
        tone: validTone(value && value.tone),
        used: used.filter(function(emoji, index) {
            return typeof emoji === "string" && emoji !== "" && emoji.length <= 32 && used.indexOf(emoji) === index;
        }).slice(0, USED_KEPT)
    };
}

function usedOrder(usage) {
    return usage && usage.used ? usage.used : [];
}

function withUsed(usage, emoji) {
    return { tone: usage.tone, used: [emoji].concat(usage.used.filter(function(other) {
        return other !== emoji;
    })).slice(0, USED_KEPT) };
}

function texts() {
    return GROUPS.concat(TONES).map(function(entry) { return entry.label; });
}

if (typeof module !== "undefined" && module.exports)
    module.exports = {
        GROUPS: GROUPS, USED_GLYPH: USED_GLYPH, TONES: TONES, POPULAR: POPULAR, USED_LIMIT: USED_LIMIT,
        USED_KEPT: USED_KEPT, parse: parse, withTone: withTone, validTone: validTone, score: score,
        search: search, browse: browse, parseUsage: parseUsage, withUsed: withUsed, texts: texts
    };
