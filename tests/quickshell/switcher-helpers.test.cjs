// The window switcher's grid: how many cards side by side, how large, and
// where the arrow keys go (WindowSwitcherWindow.qml).
const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");

const H = load("SwitcherHelpers.js");
// The sizes at the normal text size, and the room on a 1440 × 900 screen.
const M = { cardWidth: 229, minWidth: 145, ratio: 112 / 202, padding: 7, nameHeight: 34, gap: 9 };
const grid = (count, width = 1350, height = 810) => H.grid(count, width, height, M);

test("up to six windows stand three across, at their full size", () => {
    assert.deepEqual([1, 2, 3, 4, 5, 6].map(count => grid(count).columns), [1, 2, 3, 3, 3, 3]);
    for (let count = 1; count <= 6; count++)
        assert.equal(grid(count).cardWidth, 229);
    assert.equal(grid(6).rows, 2);
    assert.equal(grid(6).width, 3 * 229 + 2 * 9);
    assert.equal(grid(6).height, grid(6).contentHeight);
});

test("many windows fit before anything scrolls, and nothing is cut off", () => {
    for (const [width, height] of [[1350, 810], [1276, 676], [1830, 990], [680, 1200]]) {
        let last = Infinity;
        for (let count = 1; count <= 64; count++) {
            const g = grid(count, width, height);
            assert.ok(g.width <= width, `${count} in ${width}: ${g.width} wide`);
            assert.ok(g.height <= height, `${count} in ${height}: ${g.height} high`);
            assert.ok(g.columns * g.rows >= count && g.columns * (g.rows - 1) < count);
            assert.ok(g.cardWidth >= M.minWidth);
            if (g.contentHeight === g.height) {
                assert.ok(g.cardWidth <= last, "a window more never makes the cards larger");
                last = g.cardWidth;
            } else {
                // Rows scroll once a whole one more would have to fit.
                const columns = Math.floor((width + M.gap) / (M.minWidth + M.gap));
                assert.equal(g.columns, Math.min(count, columns), "as many cards side by side as there can be");
            }
        }
    }
    assert.equal(grid(24).contentHeight, grid(24).height, "24 windows on a laptop need no scrolling");
    assert.ok(grid(64).contentHeight > grid(64).height);
});

test("a screen narrower than one card still shows one", () => {
    const g = grid(5, 120, 300);
    assert.equal(g.columns, 1);
    assert.ok(g.cardWidth <= 120);
});

test("up and down walk the rows and go around, to the last card of a shorter row", () => {
    // Five cards: 0 1 2 over 3 4.
    assert.equal(H.rowStep(0, 5, 3, 1), 3);
    assert.equal(H.rowStep(2, 5, 3, 1), 4);
    assert.equal(H.rowStep(4, 5, 3, 1), 1);
    assert.equal(H.rowStep(1, 5, 3, -1), 4);
    assert.equal(H.rowStep(1, 3, 3, 1), 1, "one row: stay");
});

test("rows scroll only as far as the chosen one needs", () => {
    assert.equal(H.reveal(0, 100, 150, 400), 0);
    assert.equal(H.reveal(0, 320, 150, 400), 70);
    assert.equal(H.reveal(200, 160, 150, 400), 160);
});
