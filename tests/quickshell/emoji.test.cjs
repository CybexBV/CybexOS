// The launcher's Emoji tab: the bundled list (scripts/update-emoji), finding
// an emoji by name or meaning, skin tones and the ones used before.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { load, shellDir } = require("./shell.cjs");

const E = load("EmojiHelpers.js");
const entries = E.parse(fs.readFileSync(path.join(shellDir, "assets/emoji/emoji.tsv"), "utf8"));
const find = (query, options = {}) => E.search(entries, query,
    { language: "en", tone: "", usage: E.parseUsage(""), ...options }).map(row => row.value);

test("the bundled list has every group, both languages and whole skin tones", () => {
    assert.ok(entries.length > 1900, String(entries.length));
    assert.deepEqual([...new Set(entries.map(entry => entry.group))], E.GROUPS.map((_, index) => index));
    assert.equal(new Set(entries.map(entry => entry.emoji)).size, entries.length);
    for (const entry of entries) {
        assert.ok(entry.en.name && entry.nl.name, entry.emoji);
        assert.doesNotMatch(entry.emoji, /[🏻🏼🏽🏾🏿]/u, "one row an emoji; its tones are not rows");
        for (const tone of entry.toned ? E.TONES : [])
            assert.doesNotMatch(E.withTone(entry, tone.id), /%/, entry.emoji);
    }
    assert.ok(entries.some(entry => entry.emoji === "#️⃣"), "the keycap is no comment");
    for (const emoji of E.POPULAR)
        assert.ok(entries.some(entry => entry.emoji === emoji), emoji);
});

test("a name, a meaning or a Dutch word finds it, the likeliest first", () => {
    for (const [query, emoji, language] of [["heart", "❤️"], ["love", "❤️"], ["liefde", "❤️", "nl"], ["rood hart", "❤️", "nl"], ["party", "🎉"],
        ["feest", "🎉", "nl"], ["thumbs up", "👍"], ["+1", "👍"], ["fire", "🔥"], ["lol", "😂"], ["netherlands", "🇳🇱"], ["nederland", "🇳🇱", "nl"],
        ["coffee", "☕"], ["❤️", "❤️"], ["FIRE ", "🔥"]])
        assert.equal(find(query, { language })[0], emoji, query);
    assert.equal(find("liefde")[0], "❤️", "Dutch words work in an English session too");
    assert.ok(find("heart").length > 20, "every match is there, not the first eight");
    for (const query of ["zzqxv", "red zzqxv", "(", "."])
        assert.deepEqual(find(query), [], query);
});

test("one used before wins between equal matches", () => {
    const before = find("cat");
    const other = before[2];
    assert.equal(find("cat", { usage: { tone: "", used: [other] } })[1], other);
});

test("a skin tone reaches every emoji that has one, twice for a couple", () => {
    const tone = E.TONES[3].id;
    assert.equal(find("waving hand", { tone })[0], "👋🏽");
    const couple = entries.find(entry => entry.en.name === "couple with heart: woman, man");
    assert.equal(E.withTone(couple, tone), "👩🏽‍❤️‍👨🏽");
    assert.equal(find("fire", { tone })[0], "🔥");
    assert.equal(E.validTone("🔥"), "");
});

test("nothing typed shows the recent ones, or popular ones to a new account, then every group", () => {
    const options = { language: "en", tone: "", usage: E.parseUsage("") };
    const fresh = E.browse(entries, options);
    assert.deepEqual(fresh.slice(0, E.POPULAR.length).map(row => row.value), E.POPULAR);
    assert.equal(fresh[0].section, "popular");
    assert.equal(fresh.length, entries.length + E.POPULAR.length);
    const used = E.browse(entries, { ...options, usage: { tone: "", used: ["🦊", "gone", "🔥"] } });
    assert.deepEqual(used.filter(row => row.section === "used").map(row => row.value), ["🦊", "🔥"]);
});

test("what was used is kept in order, bounded and read back safely", () => {
    let usage = E.parseUsage("");
    for (const emoji of ["🔥", "❤️", "🔥"])
        usage = E.withUsed(usage, emoji);
    assert.deepEqual(usage.used, ["🔥", "❤️"]);
    for (let index = 0; index < 200; index++)
        usage = E.withUsed(usage, "e" + index);
    assert.equal(usage.used.length, E.USED_KEPT);
    assert.deepEqual(E.parseUsage(JSON.stringify({ tone: "🏽", used: ["🔥", "🔥", 3, "", "x".repeat(99)] })), { tone: "🏽", used: ["🔥"] });
    for (const broken of ["{", "[]", "null", '{"tone":"<b>","used":"🔥"}'])
        assert.deepEqual(E.parseUsage(broken), { tone: "", used: [] }, broken);
});
