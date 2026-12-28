// How the window switcher lays out its cards and walks their rows
// (WindowSwitcherWindow.qml). Kept free of Qt APIs so
// tests/quickshell/switcher-helpers.test.cjs can run it under Node.

// How many cards side by side look right: three for up to six windows, then
// as many as keep the panel about the shape of a screen.
function wantedColumns(count) {
    return count <= 3 ? Math.max(1, count) : Math.max(3, Math.ceil(Math.sqrt(count * 4 / 3)));
}

// The grid for `count` windows in width × height. Cards keep their size while
// they fit; when they don't, they shrink, over more columns if that leaves
// them larger, down to `minWidth`. Only below that do the rows scroll.
//
//   m: { cardWidth, minWidth, ratio (a picture's height by its width),
//        padding (around a card's picture), nameHeight, gap }
//   → { columns, rows, cardWidth, cardHeight, pictureHeight, width, height,
//       contentHeight }
function grid(count, width, height, m) {
    var n = Math.max(0, Math.floor(count));
    var pictureOf = function(card) { return Math.round((card - 2 * m.padding) * m.ratio); };
    var heightOf = function(card) { return pictureOf(card) + 2 * m.padding + m.nameHeight; };
    var best = { columns: 1, card: 0 };
    var wanted = wantedColumns(n);
    for (var columns = 1; columns <= n; columns++) {
        var rows = Math.ceil(n / columns);
        var row = (height - m.gap * (rows - 1)) / rows;
        var card = Math.floor(Math.min(m.cardWidth, (width - m.gap * (columns - 1)) / columns,
            (row - 2 * m.padding - m.nameHeight) / m.ratio + 2 * m.padding));
        if (card > best.card || (card === best.card && Math.abs(columns - wanted) < Math.abs(best.columns - wanted)))
            best = { columns: columns, card: card };
    }
    if (best.card < m.minWidth) {
        best.columns = Math.max(1, Math.min(n, Math.floor((width + m.gap) / (m.minWidth + m.gap))));
        best.card = Math.max(1, Math.min(m.cardWidth, Math.floor((width + m.gap) / best.columns) - m.gap));
    }
    var needed = Math.max(1, Math.ceil(n / best.columns));
    var cardHeight = heightOf(best.card);
    var contentHeight = needed * cardHeight + (needed - 1) * m.gap;
    return {
        columns: best.columns, rows: needed, cardWidth: best.card, cardHeight: cardHeight,
        pictureHeight: pictureOf(best.card), width: best.columns * best.card + (best.columns - 1) * m.gap,
        height: Math.min(contentHeight, Math.max(cardHeight, Math.floor(height))), contentHeight: contentHeight
    };
}

// The card above or below, around from the first row to the last and back. A
// row that ends sooner gives its last card.
function rowStep(index, count, columns, direction) {
    var rows = Math.ceil(count / Math.max(1, columns));
    if (rows < 2)
        return index;
    var row = (Math.floor(index / columns) + direction + rows) % rows;
    return Math.min(count - 1, row * columns + index % columns);
}

// Where the rows scroll to, from `at`, for the card at `top` to be seen whole.
function reveal(at, top, cardHeight, height) {
    return Math.max(top + cardHeight - height, Math.min(at, top));
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { wantedColumns: wantedColumns, grid: grid, rowStep: rowStep, reveal: reveal };
