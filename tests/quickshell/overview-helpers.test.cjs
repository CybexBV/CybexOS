const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");

const H = load("OverviewHelpers.js");
const { windowScore } = load("LauncherProviders.js");

// ---- workspaces ---------------------------------------------------------

test("special workspaces stay out; named regular workspaces stay in", () => {
    assert.equal(H.isSpecialWorkspace({ id: -98, name: "special:scratchpad" }), true);
    assert.equal(H.isSpecialWorkspace({ id: -99, name: "special" }), true);
    assert.equal(H.isSpecialWorkspace({ id: -50, name: "" }), true, "the special id range alone");
    assert.equal(H.isSpecialWorkspace({ id: -1, name: "" }), true, "Hyprland's invalid id");
    assert.equal(H.isSpecialWorkspace({ id: 0, name: "" }), true);
    assert.equal(H.isSpecialWorkspace(null), true);
    assert.equal(H.isSpecialWorkspace({ id: 3, name: "3" }), false);
    assert.equal(H.isSpecialWorkspace({ id: -1337, name: "music" }), false);
});

test("the grid shows occupied and visible workspaces, then one new slot", () => {
    const workspaces = [
        { id: 3, name: "3", monitor: "DP-1", active: false },
        { id: 1, name: "1", monitor: "eDP-1", active: true },
        { id: 2, name: "2", monitor: "eDP-1", active: false },
        { id: 5, name: "5", monitor: "DP-1", active: true },
        { id: -98, name: "special:scratchpad", monitor: "eDP-1", active: false },
        { id: -1337, name: "music", monitor: "eDP-1", active: false }
    ];
    const windows = [
        { address: "a", workspaceId: 1 },
        { address: "b", workspaceId: 3 },
        { address: "c", workspaceId: 3 },
        { address: "d", workspaceId: -1337 }
    ];
    const entries = H.workspaceEntries(workspaces, windows);
    assert.deepEqual(entries.map(entry => entry.id), [1, 3, 5, -1337, 2],
        "empty hidden 2 is skipped, empty current 5 stays, named after numbered, new last");
    assert.deepEqual(entries.map(entry => entry.isNew), [false, false, false, false, true]);
    assert.equal(entries[1].windows, 2);
    assert.equal(entries[2].windows, 0);
    assert.equal(entries[0].monitor, "eDP-1");
    assert.equal(entries.at(-1).id, 2, "the new slot fills the lowest free id");
});

// ---- grid ---------------------------------------------------------------

function inside(layout, width, height) {
    for (const cell of layout.cells) {
        assert.ok(cell.x >= 0 && cell.y >= 0, JSON.stringify(cell));
        assert.ok(cell.x + cell.width <= width + 1, `${cell.x}+${cell.width} > ${width}`);
        assert.ok(cell.y + cell.height <= height + 1, `${cell.y}+${cell.height} > ${height}`);
    }
}

test("the grid picks the column count with the largest tiles and stays in bounds", () => {
    const options = { spacing: 20, labelHeight: 30, maxTileWidth: 10000 };
    for (const count of [1, 2, 3, 4, 5, 7, 10, 16]) {
        for (const [width, height] of [[1600, 800], [800, 1200], [3000, 600]]) {
            const layout = H.gridLayout(count, width, height, 16 / 9, options);
            assert.equal(layout.cells.length, count);
            assert.equal(layout.rows, Math.ceil(count / layout.columns));
            inside(layout, width, height);
            // No other column count would have given bigger tiles.
            for (let columns = 1; columns <= count; columns++) {
                const rows = Math.ceil(count / columns);
                const tile = Math.min((width - 20 * (columns - 1)) / columns,
                    ((height - 20 * (rows - 1)) / rows - 30) * 16 / 9);
                assert.ok(layout.tileWidth >= Math.floor(tile) - 1,
                    `${count} in ${width}x${height}: ${columns} columns would fit ${tile}`);
            }
        }
    }
});

test("an empty or degenerate grid is empty rather than NaN", () => {
    assert.deepEqual(H.gridLayout(0, 100, 100, 1, {}).cells, []);
    assert.deepEqual(H.gridLayout(3, 0, 100, 1, {}).cells, []);
    const layout = H.gridLayout(2, 500, 300, NaN, {});
    assert.equal(layout.cells.length, 2, "a bad aspect falls back to 16:9");
    assert.ok(layout.cells.every(cell => Number.isFinite(cell.x) && Number.isFinite(cell.y)));
});

// ---- windows inside a tile ----------------------------------------------

const monitor = { x: 1920, y: 0, width: 1920, height: 1080 };

test("windows scale from their layout geometry relative to their monitor", () => {
    const rects = H.windowRects([
        { address: "left", at: [1920 + 10, 50], size: [940, 1020], focusHistoryID: 1 },
        { address: "right", at: [1920 + 970, 50], size: [940, 1020], focusHistoryID: 0 }
    ], monitor, 384, 216);
    assert.deepEqual(rects.left, { x: 2, y: 10, width: 188, height: 204, z: 1 });
    assert.deepEqual(rects.right, { x: 194, y: 10, width: 188, height: 204, z: 2 },
        "the more recently focused tiled window sits above");
});

test("rects are clamped into the tile and kept clickable", () => {
    const rects = H.windowRects([
        { address: "offscreen", at: [1920 - 400, -100], size: [600, 300] },
        { address: "sliver", at: [1920 + 100, 100], size: [4, 4] },
        { address: "huge", at: [1000, -500], size: [9000, 9000] }
    ], monitor, 384, 216, { minSize: 12 });
    for (const rect of Object.values(rects)) {
        assert.ok(rect.x >= 0 && rect.y >= 0);
        assert.ok(rect.x + rect.width <= 384 && rect.y + rect.height <= 216, JSON.stringify(rect));
        assert.ok(rect.width >= 12 && rect.height >= 12);
    }
    assert.deepEqual([rects.huge.x, rects.huge.y, rects.huge.width, rects.huge.height], [0, 0, 384, 216]);
});

test("stacking follows the screen: tiled, then floating, then fullscreen", () => {
    const rects = H.windowRects([
        { address: "fullscreen", at: [0, 0], size: [10, 10], fullscreen: true, focusHistoryID: 5 },
        { address: "floating", at: [2000, 100], size: [300, 200], floating: true, focusHistoryID: 9 },
        { address: "tiledRecent", at: [1930, 10], size: [900, 900], focusHistoryID: 0 },
        { address: "tiledOld", at: [2900, 10], size: [900, 900], focusHistoryID: 3 }
    ], monitor, 384, 216);
    const order = Object.entries(rects).sort((a, b) => a[1].z - b[1].z).map(([key]) => key);
    assert.deepEqual(order, ["tiledOld", "tiledRecent", "floating", "fullscreen"]);
    assert.deepEqual(rects.fullscreen, { x: 0, y: 0, width: 384, height: 216, z: 4 },
        "fullscreen covers the tile whatever its stale geometry says");
});

test("windows without geometry yet share the tile in a grid on top", () => {
    const rects = H.windowRects([
        { address: "known", at: [1920, 0], size: [1920, 1080] },
        { address: "new1" },
        { address: "new2", at: "junk", size: [0, 0] },
        { address: "new3", size: [100, 100] }
    ], monitor, 400, 200);
    for (const key of ["new1", "new2", "new3"]) {
        assert.ok(rects[key], key);
        assert.ok(rects[key].z > rects.known.z, `${key} draws above placed windows`);
    }
    assert.notDeepEqual([rects.new1.x, rects.new1.y], [rects.new2.x, rects.new2.y]);
});

test("a point resolves to the cell under it, label included", () => {
    const layout = H.gridLayout(3, 1200, 400, 16 / 9, { spacing: 20, labelHeight: 30 });
    const cell = layout.cells[1];
    assert.equal(H.cellAt(layout.cells, cell.x + 5, cell.y + 5), 1, "on the label line");
    assert.equal(H.cellAt(layout.cells, cell.x + cell.width - 1, cell.y + cell.height - 1), 1);
    assert.equal(H.cellAt(layout.cells, cell.x - 10, cell.y + 40), -1, "in the gap");
    assert.equal(H.cellAt(layout.cells, -5, -5), -1);
});

// ---- filtering and selection --------------------------------------------

const windows = [
    { address: "w1", title: "Inbox — Mozilla Firefox", appClass: "firefox", activated: false },
    { address: "w2", title: "~/src", appClass: "kitty", activated: true },
    { address: "w3", title: "Files", appClass: "org.gnome.Nautilus", activated: false }
];

test("filtering ranks windows exactly as the launcher's window provider does", () => {
    assert.deepEqual(Object.keys(H.filterScores(windows, "", windowScore)), ["w1", "w2", "w3"]);
    const scores = H.filterScores(windows, "fire", windowScore);
    assert.deepEqual(Object.keys(scores), ["w1"]);
    assert.equal(scores.w1, windowScore(windows[0].title, "firefox", "fire", false));
    assert.deepEqual(Object.keys(H.filterScores(windows, "nautilus", windowScore)), ["w3"]);
    assert.deepEqual(H.filterScores(windows, "zzz", windowScore), {});
});

function placementsFor(layout) {
    // w1 and w2 side by side on workspace 0, w3 alone on workspace 1.
    const tile = { x: 0, y: 0, width: 160, height: 90 };
    return [
        { address: "w2", cellIndex: 0, cell: layout.cells[0], rect: { ...tile, x: 160 } },
        { address: "w1", cellIndex: 0, cell: layout.cells[0], rect: tile },
        { address: "w3", cellIndex: 1, cell: layout.cells[1], rect: { ...tile, width: 320 } }
    ];
}

test("selection items run in reading order with centres in grid coordinates", () => {
    const layout = H.gridLayout(2, 800, 200, 16 / 9, { spacing: 20, labelHeight: 20, maxTileWidth: 320 });
    const items = H.selectionItems(placementsFor(layout), null);
    assert.deepEqual(items.map(item => item.address), ["w1", "w2", "w3"]);
    assert.equal(items[0].cx, layout.cells[0].x + 80);
    assert.equal(items[0].cy, layout.cells[0].y + 20 + 45);
    assert.ok(items.every(item => item.enabled));
    const filtered = H.selectionItems(placementsFor(layout), { w3: 1 });
    assert.deepEqual(filtered.map(item => item.enabled), [false, false, true]);
});

test("arrow keys move to the nearest window in that direction, across tiles", () => {
    const items = [
        { address: "a", cx: 100, cy: 100, enabled: true },
        { address: "b", cx: 300, cy: 100, enabled: true },
        { address: "c", cx: 700, cy: 110, enabled: true },
        { address: "d", cx: 120, cy: 400, enabled: true },
        { address: "e", cx: 700, cy: 400, enabled: false }
    ];
    assert.equal(H.navigate(items, 0, "right"), 1);
    assert.equal(H.navigate(items, 1, "right"), 2, "on into the next workspace");
    assert.equal(H.navigate(items, 2, "right"), 2, "nothing further: stay");
    assert.equal(H.navigate(items, 2, "left"), 1);
    assert.equal(H.navigate(items, 0, "down"), 3);
    assert.equal(H.navigate(items, 2, "down"), 3, "the disabled match is skipped");
    assert.equal(H.navigate(items, 3, "up"), 0, "the window straight above wins over a nearer diagonal");
    assert.equal(H.navigate(items, 0, "sideways"), 0);
    assert.equal(H.navigate(items, -1, "left"), 0, "no selection starts at the first match");
    assert.equal(H.navigate([], 0, "left"), -1);
});

test("Tab steps through matches in order and wraps", () => {
    const items = [
        { address: "a", enabled: true },
        { address: "b", enabled: false },
        { address: "c", enabled: true }
    ];
    assert.equal(H.step(items, 0, 1), 2);
    assert.equal(H.step(items, 2, 1), 0);
    assert.equal(H.step(items, 0, -1), 2);
    assert.equal(H.step(items, -1, 1), 0);
    assert.equal(H.step([{ address: "x", enabled: false }], 0, 1), -1);
});

test("the selection survives churn and follows the filter", () => {
    const items = [
        { address: "a", enabled: true },
        { address: "b", enabled: true },
        { address: "c", enabled: false }
    ];
    assert.equal(H.reselect(items, "b", null, "a", ""), "b", "still there: kept");
    assert.equal(H.reselect(items, "gone", null, "a", ""), "a", "closed: back to the focused window");
    assert.equal(H.reselect(items, "gone", null, "zzz", ""), "a", "else the first match");
    assert.equal(H.reselect(items, "c", null, "", ""), "a", "a filtered-out selection moves");
    assert.equal(H.reselect(items, "a", { a: 10, b: 900 }, "", "q"), "a",
        "a still-matching choice is not yanked away while typing");
    assert.equal(H.reselect(items, "", { a: 10, b: 900 }, "", "q"), "b", "else the best match");
    assert.equal(H.reselect([{ address: "x", enabled: false }], "x", {}, "x", "q"), "",
        "no match, no selection");
});

// ---- strip, previews and motion -----------------------------------------

test("previews keep screen order: left stays left, then top to bottom", () => {
    const windows = [
        { address: "term", workspaceId: 1, at: [960, 0], size: [960, 1080], focusHistoryID: 0 },
        { address: "files", workspaceId: 1, at: [0, 0], size: [960, 1080], focusHistoryID: 1 },
        { address: "low", workspaceId: 1, at: [0, 600], size: [400, 400], focusHistoryID: 2 },
        { address: "new", workspaceId: 1, focusHistoryID: 3 },
        { address: "min", workspaceId: 1, minimized: true, at: [0, 0], size: [10, 10] },
        { address: "other", workspaceId: 2, at: [0, 0], size: [10, 10] }
    ];
    assert.deepEqual(H.previewWindows(windows, 1, null, "", [1, 2]).map(w => w.address),
        ["files", "low", "term", "new", "min"]);
    // Searching spans every workspace, in the strip's order.
    const scores = { other: 5, term: 1, files: 2 };
    assert.deepEqual(H.previewWindows(windows, 1, scores, "x", [2, 1]).map(w => w.address),
        ["other", "files", "term"]);
    assert.deepEqual(H.previewWindows(windows, 1, {}, "x", [1, 2]), []);
});

test("the strip is one centred row that shrinks to fit", () => {
    const strip = H.stripLayout(3, 1000, 16 / 9, { spacing: 20, labelHeight: 30, maxTileWidth: 200 });
    assert.equal(strip.tileWidth, 200);
    assert.equal(strip.tileHeight, 112);
    assert.equal(strip.height, 142);
    assert.deepEqual(strip.cells.map(c => c.x), [180, 400, 620]);
    assert.ok(strip.cells.every(c => c.y === 0 && c.tileY === 0 && c.height === 142));
    const many = H.stripLayout(12, 600, 16 / 9, { spacing: 20, maxTileWidth: 200, minTileWidth: 40 });
    const last = many.cells[11];
    assert.ok(last.x + last.width <= 600, "a long strip still fits");
    assert.equal(H.cellAt(strip.cells, 410, 130), 1, "a drop on a label lands on its workspace");
    assert.deepEqual(H.stripLayout(0, 1000, 1).cells, []);
});

test("previews share one scale, keep their shapes and wrap only when it helps", () => {
    const one = H.previewLayout([[960, 1080], [960, 1080]], 1600, 600, { spacing: 20, labelHeight: 40, maxScale: 0.6 });
    assert.equal(one.rows, 1);
    assert.equal(one.cards.length, 2);
    assert.ok(Math.abs(one.cards[0].width / one.cards[0].height - 960 / 1080) < 0.02, "shape kept");
    assert.ok(one.cards[0].x < one.cards[1].x, "order kept");
    assert.equal(one.cards[0].y + one.cards[0].height, one.cards[1].y + one.cards[1].height, "bottoms line up");
    const capped = H.previewLayout([[400, 300]], 2000, 2000, { maxScale: 0.5 });
    assert.equal(capped.cards[0].width, 200, "a lone small window is not blown up");
    const wide = H.previewLayout(Array(6).fill([1920, 1080]), 1200, 900, { spacing: 20, labelHeight: 40 });
    assert.ok(wide.rows > 1, "six wide windows take more than one row");
    for (const card of wide.cards) {
        assert.ok(card.x >= 0 && card.x + card.width <= 1200);
        assert.ok(card.y >= 0 && card.y + card.height <= 900);
    }
    const fallback = H.previewLayout([undefined], 1000, 1000, { fallback: [800, 400], maxScale: 1 });
    assert.equal(fallback.cards[0].width / fallback.cards[0].height, 2, "no geometry yet: the fallback shape");
    assert.deepEqual(H.previewLayout([], 100, 100).cards, []);
});

test("a window's real place is relative to the output, or unknown", () => {
    const output = { x: 1920, y: 0, width: 2560, height: 1440 };
    assert.deepEqual(H.screenRect({ at: [1930, 40], size: [800, 600] }, output),
        { x: 10, y: 40, width: 800, height: 600 });
    assert.deepEqual(H.screenRect({ fullscreen: true, at: [1920, 0] }, output),
        { x: 0, y: 0, width: 2560, height: 1440 });
    assert.equal(H.screenRect({ at: [10, 40], size: [800, 600] }, output), null, "another output");
    assert.equal(H.screenRect({ minimized: true, at: [1930, 40], size: [800, 600] }, output), null);
    assert.equal(H.screenRect({ at: [1930, 40] }, output), null);
    assert.equal(H.screenRect(null, output), null);
});

test("the glide starts on the card and ends exactly on the window", () => {
    const card = { x: 100, y: 200, width: 400, height: 300 };
    const target = { x: 0, y: 0, width: 800, height: 600 };
    assert.deepEqual(H.glide(card, target, 0), { x: 0, y: 0, xScale: 1, yScale: 1 });
    const end = H.glide(card, target, 1);
    assert.deepEqual(end, { x: -100, y: -200, xScale: 2, yScale: 2 });
    // Scale about the top-left, then translate: the card's corners land on
    // the target's.
    assert.equal(card.x + 0 * end.xScale + end.x, target.x);
    assert.equal(card.x + card.width * end.xScale + end.x, target.x + target.width);
    assert.deepEqual(H.glide(card, target, 0.5), { x: -50, y: -100, xScale: 1.5, yScale: 1.5 });
    assert.deepEqual(H.glide(card, null, 1), { x: 0, y: 0, xScale: 1, yScale: 1 }, "no target, no movement");
    assert.deepEqual(H.glide(card, target, 7), end, "progress is clamped");
});

test("preview keys walk the row; the strip shows the apps in order", () => {
    const items = H.previewItems(["a", "b"], [{ x: 0, y: 0, width: 10, height: 10 }, { x: 20, y: 0, width: 10, height: 10 }]);
    assert.deepEqual(items.map(i => [i.address, i.cx, i.cy, i.enabled]), [["a", 5, 5, true], ["b", 25, 5, true]]);
    assert.equal(H.navigate(items, 0, "right"), 1);
    assert.equal(H.navigate(items, 0, "up"), 0, "nothing above: the view moves to the strip");
    const marks = H.stripMarks([
        { address: "r", workspaceId: 1, appClass: "term", at: [900, 0], size: [1, 1] },
        { address: "l", workspaceId: 1, appClass: "files", at: [0, 0], size: [1, 1] },
        { address: "x", workspaceId: 2, appClass: "music" },
        { address: "m", workspaceId: 1, appClass: "notes" }
    ], 1, 2);
    assert.deepEqual(marks, { shown: [{ address: "l", appClass: "files" }, { address: "r", appClass: "term" }], more: 1 });
});
