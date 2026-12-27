const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");

const N = load("LauncherNavigation.js");

test("launcher selection stays valid for empty and single-result lists", () => {
    for (const selected of [-1, 0, 7]) {
        assert.equal(N.clampSelection(selected, 0), 0);
        assert.equal(N.wrapSelection(selected, 0, 1), 0);
        assert.equal(N.pageSelection(selected, 0, 6), 0);
        assert.equal(N.clampSelection(selected, 1), 0);
        assert.equal(N.wrapSelection(selected, 1, -1), 0);
        assert.equal(N.pageSelection(selected, 1, -6), 0);
    }
});

test("launcher result movement wraps at both list boundaries", () => {
    assert.equal(N.wrapSelection(0, 8, -1), 7);
    assert.equal(N.wrapSelection(7, 8, 1), 0);
    assert.equal(N.wrapSelection(3, 8, 1), 4);
});

// Execute the shipped handler, including its ordering of modifier/prompt
// branches. Helper-only selection tests cannot detect query loss on Ctrl+Left.
function handlerFixture(query = "", argumentMode = false) {
    const fs = require("node:fs");
    const path = require("node:path");
    const vm = require("node:vm");
    const { shellDir } = require("./shell.cjs");
    const source = fs.readFileSync(path.join(shellDir, "LauncherView.qml"), "utf8");
    const handler = source.match(/    function handleCommandKey\(event\): bool \{[^]*?^    }/m)[0].replace(": bool", "");
    const Qt = Object.fromEntries(["Escape", "Tab", "Backtab", "Left", "Right", "Home", "End", "1", "8", "Delete", "P", "Return", "Enter", "Down", "Up", "PageDown", "PageUp", "K", "Z", "O", "C", "T"].map((name, index) => ["Key_" + name, index + 100]));
    Object.assign(Qt, {ControlModifier: 1, ShiftModifier: 2, AltModifier: 4, MetaModifier: 8});
    const context = {Qt, query, argumentMode, search: {text: query}, selected: 2, rows: [1, 2, 3, 4], cycles: [], activated: [],
        provider: {id: "apps"}, grid: false, emojiGrid: false, moves: [], entries: [], tabs: [],
        menu: {open: false, handleKey(event) { context.entries.push("key"); return true; }},
        LauncherProviders: {cancelPending() {}, canRemove() { return false; }, undoRemove() { context.entries.push("undo"); return true; },
            nextTone() { context.entries.push("tone"); }},
        Launcher: {close() { context.closed = true; }, openRequest: {tab: "apps"}},
        openMenu() { context.entries.push("menu"); },
        runEntry(id) { context.entries.push(id); return id === context.offers; },
        selectTab(id) { context.tabs.push(id); },
        moveInGrid(across, down) { context.moves.push([across, down]); },
        cycleTab(offset) { context.cycles.push(offset); },
        activate(row, copy) { context.activated.push([row, copy]); },
        wrapSelection(offset) { context.selected += offset; }, pageSelection(offset) { context.selected += offset; }};
    vm.createContext(context);
    vm.runInContext(handler, context);
    context.press = (key, modifiers = 0) => context.handleCommandKey({key: Qt["Key_" + key], modifiers});
    return context;
}

test("Enter starts a pending file search both with stale rows and before the first row", () => {
    for (const key of ["Return", "Enter"]) {
        for (const rows of [[], [1, 2, 3]]) {
            const view = handlerFixture("/notes");
            view.provider.id = "files";
            view.rows = rows;
            let searches = 0;
            view.LauncherProviders.fileLoading = true;
            view.LauncherProviders.openFirstFile = () => { searches++; };
            assert.equal(view.press(key), true);
            assert.equal(searches, 1);
            assert.deepEqual(view.activated, []);
            view.LauncherProviders.fileLoading = false;
            view.rows = [1, 2, 4];
            assert.equal(view.press(key), true);
            assert.deepEqual(view.activated, [[4, false]]);
            assert.equal(searches, 1);
        }
    }
});

test("nonempty queries and argument prompts retain caret, word and selection navigation", () => {
    for (const query of ["fire fox", "/some/path", ">echo hello", "!action", "=2+2"])
        for (const key of ["Left", "Right", "Home", "End"])
            for (const modifiers of [0, 1, 2, 3, 8]) {
                const view = handlerFixture(query);
                assert.equal(view.press(key, modifiers), false, `${query}: ${key}/${modifiers}`);
                assert.equal(view.search.text, query);
                assert.equal(view.selected, 2);
                assert.deepEqual(view.cycles, []);
            }
    for (const key of ["Left", "Right", "Home", "End"])
        assert.equal(handlerFixture("", true).press(key), false);
});

test("explicit provider cycling, empty-input shortcuts and modifier-tolerant activation remain available", () => {
    const view = handlerFixture("edited query");
    assert.equal(view.press("Tab", view.Qt.ControlModifier), true);
    assert.deepEqual(view.cycles, [1]);
    const backwards = handlerFixture("", true);
    assert.equal(backwards.press("Backtab", backwards.Qt.ControlModifier | backwards.Qt.ShiftModifier), true);
    assert.deepEqual(backwards.cycles, [-1]);
    for (const [key, direction] of [["Left", -1], ["Right", 1]]) {
        const empty = handlerFixture();
        assert.equal(empty.press(key, empty.Qt.MetaModifier), true);
        assert.deepEqual(empty.cycles, [direction]);
    }
    const empty = handlerFixture();
    assert.equal(empty.press("Home"), true);
    assert.equal(empty.selected, 0);
    assert.equal(empty.press("End"), true);
    assert.equal(empty.selected, 3);
    assert.equal(empty.press("Return", empty.Qt.MetaModifier | empty.Qt.ShiftModifier), true);
    assert.deepEqual(empty.activated, [[4, true]]);
});

test("a grid's lines keep groups apart and arrows keep the column", () => {
    const items = [..."aaaaaa"].map(() => ({ section: "frequent" })).concat([..."bbbbbbbbbbbbbb"].map(() => ({ section: "all" })));
    const lines = N.tileLines(items, 6);
    assert.deepEqual(lines.map(line => [line.section, line.first, line.count, line.heading]),
        [["frequent", 0, 6, true], ["all", 6, 6, true], ["all", 12, 6, false], ["all", 18, 2, false]]);
    assert.deepEqual([0, 5, 6, 11, 12, 19].map(index => N.lineOf(lines, index)), [0, 0, 1, 1, 2, 3]);
    assert.equal(N.moveInTiles(lines, 4, 0, 1), 10, "down keeps the column");
    assert.equal(N.moveInTiles(lines, 16, 0, 1), 19, "a shorter line gives its last tile");
    assert.equal(N.moveInTiles(lines, 19, 0, 1), 19, "the bottom holds");
    assert.equal(N.moveInTiles(lines, 3, 0, -1), 3, "and so does the top");
    assert.equal(N.moveInTiles(lines, 5, 1, 0), 6, "right goes on to the next line");
    assert.equal(N.moveInTiles(lines, 0, -1, 0), 0);
    assert.equal(N.moveInTiles(lines, 2, 0, 3), 19, "a page is three lines");
    assert.deepEqual(N.tileLines([], 6), []);
    assert.equal(N.moveInTiles([], 4, 1, 0), 0);
});

test("arrows walk a grid, and give the text its caret back", () => {
    const apps = handlerFixture();
    apps.grid = true;
    for (const [key, move] of [["Left", [-1, 0]], ["Right", [1, 0]], ["Up", [0, -1]], ["Down", [0, 1]]]) {
        apps.moves.length = 0;
        assert.equal(apps.press(key), true, key);
        assert.deepEqual(apps.moves, [move], key);
    }
    assert.deepEqual(apps.cycles, [], "the tabs stay out of it");
    // Emoji found for a typed word: right from the end of the word goes on
    // into the grid; inside the word both arrows are the caret's.
    const found = handlerFixture("heart");
    Object.assign(found, { grid: true, emojiGrid: true, selected: 0 });
    found.search.cursorPosition = 2;
    assert.equal(found.press("Right"), false);
    assert.equal(found.press("Left"), false);
    found.search.cursorPosition = 5;
    assert.equal(found.press("Right"), true);
    assert.deepEqual(found.moves, [[1, 0]]);
});

test("the menu's keys work without opening it, and Escape goes back before it closes", () => {
    const view = handlerFixture();
    assert.equal(view.press("K", view.Qt.ControlModifier), true);
    assert.deepEqual(view.entries, ["menu"]);
    // Each key names what the row at hand offers; the first that fits runs.
    for (const [key, modifiers, ids] of [["P", 1, ["pin", "keep"]], ["O", 1, ["show-in-files", "open-link", "read-text"]], ["C", 3, ["copy-path"]]])
        for (const id of ids) {
            view.entries.length = 0;
            view.offers = id;
            assert.equal(view.press(key, modifiers), true, id);
            assert.deepEqual(view.entries, ids.slice(0, ids.indexOf(id) + 1));
        }
    view.offers = "";
    assert.equal(view.press("O", 1), false, "a row that offers nothing leaves the key alone");
    view.entries.length = 0;
    assert.equal(view.press("Z", 1), true);
    assert.deepEqual(view.entries, ["undo"]);
    assert.equal(handlerFixture("typed").press("Z", 1), false, "undo in the text is the text's");
    // While it is open every key is the menu's.
    view.menu.open = true;
    view.entries.length = 0;
    view.press("Return");
    assert.deepEqual([view.entries, view.activated], [["key"], []]);

    const files = handlerFixture();
    files.provider.id = "files";
    files.press("Escape");
    assert.deepEqual([files.tabs, files.closed], [["apps"], undefined], "back to where it opened");
    // Super+Ctrl+V opened the clipboard: one Escape closes it.
    const clipboard = handlerFixture();
    clipboard.provider.id = clipboard.Launcher.openRequest.tab = "clipboard";
    clipboard.press("Escape");
    assert.deepEqual([clipboard.tabs, clipboard.closed], [[], true]);
});
