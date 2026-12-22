// Pure layout, filtering and keyboard rules for the window overview
// (OverviewView.qml, Super+Tab). The view reads Hyprland's objects into plain
// records and asks this module where everything goes, so the grid arithmetic,
// the window placement inside a workspace and the arrow-key rules are tested
// under Node without a compositor. Keep this file free of Qt APIs.

function finite(value, fallback) {
    var number = Number(value);
    return isFinite(number) ? number : fallback;
}

// Hyprland numbers special workspaces (the scratchpad and any other
// `special:` name) from -99 up to -2 and names them "special" or
// "special:<name>"; -1 is its invalid id. Special workspaces are overlays
// toggled over a real one rather than places, so the overview leaves them
// out. Named regular workspaces (ids from -1337 down) stay in.
function isSpecialWorkspace(workspace) {
    if (!workspace)
        return true;
    var id = finite(workspace.id, 0);
    var name = String(workspace.name === undefined || workspace.name === null ? "" : workspace.name);
    return /^special(?::|$)/.test(name) || id === 0 || (id < 0 && id >= -99);
}

// Positive ids first in number order, then named workspaces in the order
// Hyprland created them (their ids count down from -1337).
function compareWorkspaces(a, b) {
    if (a.id > 0 && b.id > 0)
        return a.id - b.id;
    if (a.id > 0 || b.id > 0)
        return a.id > 0 ? -1 : 1;
    return b.id - a.id;
}

// The lowest positive id nothing uses. A gap is filled first, which keeps
// the window reachable with Super+number.
function newWorkspaceId(ids) {
    var taken = {};
    ((Array.isArray(ids) || ids instanceof Array) ? ids : []).forEach(function(id) { taken[id] = true; });
    var candidate = 1;
    while (taken[candidate])
        candidate++;
    return candidate;
}

// The overview's workspaces: every occupied workspace plus the ones shown on
// a monitor right now (an empty current workspace is still where you are),
// and one empty "new workspace" slot last.
//
//   workspaces: [{ id, name, monitor, active }]
//   windows:    [{ address, workspaceId }]  (special workspaces already out)
function workspaceEntries(workspaces, windows, options) {
    var counts = {};
    var windowWorkspaces = {};
    ((Array.isArray(windows) || windows instanceof Array) ? windows : []).forEach(function(window) {
        if (window && window.workspaceId !== undefined) {
            counts[window.workspaceId] = (counts[window.workspaceId] || 0) + 1;
            if (!windowWorkspaces[window.workspaceId] || window.workspaceKind === "named")
                windowWorkspaces[window.workspaceId] = { id: window.workspaceId,
                    name: window.workspaceName, kind: window.workspaceKind, workspaceName: window.workspaceName };
        }
    });
    var seen = {};
    var entries = [];
    ((Array.isArray(workspaces) || workspaces instanceof Array) ? workspaces : []).forEach(function(workspace) {
        if (isSpecialWorkspace(workspace))
            return;
        var id = finite(workspace.id, 0);
        if (windowWorkspaces[id] && windowWorkspaces[id].kind === "named")
            workspace = Object.assign({}, workspace, windowWorkspaces[id]);
        var count = counts[id] || 0;
        if (seen[id] || (count === 0 && !workspace.active))
            return;
        seen[id] = true;
        entries.push({
            id: id,
            name: String(workspace.name || id),
            workspaceName: String(workspace.workspaceName !== undefined ? workspace.workspaceName : workspace.name || id),
            kind: workspace.kind || (workspace.name && workspace.name !== String(id) ? "named" : id > 0 ? "numbered" : "named"),
            monitor: String(workspace.monitor || ""),
            windows: count,
            isNew: false
        });
    });
    // Hyprland reports a window's move before its workspace list catches up;
    // a window must never vanish because its workspace is momentarily unknown.
    Object.keys(counts).forEach(function(key) {
        var id = Number(key);
        if (seen[id] || isSpecialWorkspace({ id: id, name: "" }))
            return;
        seen[id] = true;
        var native = windowWorkspaces[id];
        var name = String(native.name || id);
        entries.push({ id: id, name: name, workspaceName: name,
            kind: native.kind || (name !== String(id) || id < 0 ? "named" : "numbered"),
            monitor: "", windows: counts[key], isNew: false });
    });
    entries.sort(compareWorkspaces);
    entries.push({
        // With the module present only it may allocate IDs. The fallback
        // keeps the existing shared behavior when no snapshot is available.
        id: options && options.authoritative ? 0
            : newWorkspaceId(entries.map(function(entry) { return entry.id; })),
        name: "",
        monitor: "",
        windows: 0,
        isNew: true
    });
    return entries;
}

// The workspace grid. Each cell is a label line above a tile with the
// monitor's aspect ratio. The column count is the one that gives the largest
// tiles; when the cap makes several equal, the fewest rows win, so a handful
// of workspaces reads as one row. Rows are centred, the last one included.
function gridLayout(count, width, height, aspect, options) {
    var o = options || {};
    var spacing = Math.max(0, finite(o.spacing, 24));
    var label = Math.max(0, finite(o.labelHeight, 24));
    var maxTile = Math.max(1, finite(o.maxTileWidth, Infinity));
    var n = Math.max(0, Math.floor(finite(count, 0)));
    var ratio = finite(aspect, 0) > 0 ? Number(aspect) : 16 / 9;
    var empty = { columns: 0, rows: 0, tileWidth: 0, tileHeight: 0, labelHeight: label, cells: [] };
    if (n === 0 || !(width > 0) || !(height > 0))
        return empty;

    var best = null;
    for (var columns = 1; columns <= n; columns++) {
        var rows = Math.ceil(n / columns);
        var byWidth = (width - spacing * (columns - 1)) / columns;
        var byHeight = ((height - spacing * (rows - 1)) / rows - label) * ratio;
        var tile = Math.min(byWidth, byHeight, maxTile);
        if (!(tile > 0))
            continue;
        if (best === null || tile > best.tile + 0.01
                || (Math.abs(tile - best.tile) <= 0.01 && rows < best.rows))
            best = { columns: columns, rows: rows, tile: tile };
    }
    if (best === null)
        return empty;

    var tileWidth = Math.max(1, Math.floor(best.tile));
    var tileHeight = Math.max(1, Math.floor(tileWidth / ratio));
    var cellHeight = label + tileHeight;
    var totalHeight = best.rows * cellHeight + (best.rows - 1) * spacing;
    var top = Math.max(0, (height - totalHeight) / 2);
    var cells = [];
    for (var index = 0; index < n; index++) {
        var row = Math.floor(index / best.columns);
        var column = index % best.columns;
        var inRow = row === best.rows - 1 ? n - row * best.columns : best.columns;
        var rowWidth = inRow * tileWidth + (inRow - 1) * spacing;
        var left = (width - rowWidth) / 2;
        cells.push({
            x: Math.round(left + column * (tileWidth + spacing)),
            y: Math.round(top + row * (cellHeight + spacing)),
            width: tileWidth,
            height: cellHeight,
            tileY: label,
            tileHeight: tileHeight
        });
    }
    return {
        columns: best.columns,
        rows: best.rows,
        tileWidth: tileWidth,
        tileHeight: tileHeight,
        labelHeight: label,
        cells: cells
    };
}

// A box of `aspect` centred in width × height: a workspace on a monitor of
// another shape than the overview's own sits letterboxed in its cell.
function fitAspect(width, height, aspect) {
    var w = Math.max(0, finite(width, 0));
    var h = Math.max(0, finite(height, 0));
    var ratio = finite(aspect, 0) > 0 ? Number(aspect) : (h > 0 ? w / h : 1);
    var fitWidth = Math.min(w, h * ratio);
    var fitHeight = ratio > 0 ? fitWidth / ratio : h;
    return {
        x: Math.round((w - fitWidth) / 2),
        y: Math.round((h - fitHeight) / 2),
        width: Math.round(fitWidth),
        height: Math.round(fitHeight)
    };
}

// A smaller box of the same shape inside `box`: at most `maxWidth` wide,
// centred across the top of it so a label above still sits on its edge.
// With no window open, the New workspace tile is a place to go, not a
// preview, and this keeps it from outweighing the one action on screen.
function compactBox(box, maxWidth) {
    var bw = Math.max(0, finite(box && box.width, 0));
    var bh = Math.max(0, finite(box && box.height, 0));
    var width = Math.min(bw, Math.max(1, finite(maxWidth, bw)));
    return {
        x: Math.round(finite(box && box.x, 0) + (bw - width) / 2),
        y: Math.round(finite(box && box.y, 0)),
        width: Math.round(width),
        height: bw > 0 ? Math.round(bh * width / bw) : 0
    };
}

function pair(value) {
    return (Array.isArray(value) || value instanceof Array) && value.length >= 2
        && isFinite(Number(value[0])) && isFinite(Number(value[1]))
        ? [Number(value[0]), Number(value[1])] : null;
}

// Where each window sits inside a workspace tile of width × height, scaled
// from its layout geometry (`at`/`size` from `hyprctl clients`, global
// logical coordinates) relative to its monitor. Rects are clamped into the
// tile and kept at least `minSize` so a sliver stays clickable.
//
// Stacking follows the screen: tiled windows under floating ones, a
// fullscreen window over everything, and within each the more recently
// focused (lower focusHistoryID) on top. Windows Hyprland has not reported
// geometry for yet — opened since the last refresh — share the tile in a
// small grid above the rest, so a window is never invisible.
//
// Returns { address: { x, y, width, height, z } }.
function windowRects(windows, monitor, width, height, options) {
    var tileWidth = Math.max(1, finite(width, 1));
    var tileHeight = Math.max(1, finite(height, 1));
    var minSize = Math.max(1, finite(options && options.minSize, 12));
    var mx = finite(monitor && monitor.x, 0);
    var my = finite(monitor && monitor.y, 0);
    var mw = Math.max(1, finite(monitor && monitor.width, tileWidth));
    var mh = Math.max(1, finite(monitor && monitor.height, tileHeight));
    var sx = tileWidth / mw;
    var sy = tileHeight / mh;

    function clampSpan(start, length, limit) {
        var from = Math.max(0, Math.min(limit, start));
        var to = Math.max(0, Math.min(limit, start + length));
        var span = Math.min(limit, Math.max(minSize, to - from));
        if (from + span > limit)
            from = Math.max(0, limit - span);
        return { from: from, span: span };
    }

    var placed = [];
    var unplaced = [];
    ((Array.isArray(windows) || windows instanceof Array) ? windows : []).forEach(function(window) {
        if (!window || !window.address)
            return;
        var at = pair(window.at);
        var size = pair(window.size);
        var layer = window.fullscreen ? 2 : window.floating ? 1 : 0;
        var focus = finite(window.focusHistoryID, 1000000);
        if (window.fullscreen) {
            placed.push({ address: window.address, layer: layer, focus: focus,
                x: 0, y: 0, width: tileWidth, height: tileHeight });
            return;
        }
        if (at === null || size === null || size[0] <= 0 || size[1] <= 0) {
            unplaced.push(window);
            return;
        }
        var horizontal = clampSpan((at[0] - mx) * sx, size[0] * sx, tileWidth);
        var vertical = clampSpan((at[1] - my) * sy, size[1] * sy, tileHeight);
        placed.push({ address: window.address, layer: layer, focus: focus,
            x: horizontal.from, y: vertical.from,
            width: horizontal.span, height: vertical.span });
    });

    placed.sort(function(a, b) {
        return a.layer - b.layer || b.focus - a.focus;
    });
    var out = {};
    var z = 1;
    placed.forEach(function(rect) {
        out[rect.address] = {
            x: Math.round(rect.x), y: Math.round(rect.y),
            width: Math.round(rect.width), height: Math.round(rect.height), z: z++
        };
    });

    if (unplaced.length > 0) {
        var columns = Math.ceil(Math.sqrt(unplaced.length));
        var rows = Math.ceil(unplaced.length / columns);
        var cellWidth = tileWidth / columns;
        var cellHeight = tileHeight / rows;
        var inset = 0.08;
        unplaced.forEach(function(window, index) {
            var column = index % columns;
            var row = Math.floor(index / columns);
            out[window.address] = {
                x: Math.round(column * cellWidth + cellWidth * inset),
                y: Math.round(row * cellHeight + cellHeight * inset),
                width: Math.round(Math.max(minSize, cellWidth * (1 - 2 * inset))),
                height: Math.round(Math.max(minSize, cellHeight * (1 - 2 * inset))),
                z: z++
            };
        });
    }
    return out;
}

// Returns which split-tile edge zone a point falls in within a workspace tile
// cell: "left", "right", "top", "bottom" in the outer 24% bands, or "move"
// in the central drop region.
function dropZoneFor(cell, x, y) {
    if (!cell || cell.width <= 0 || cell.height <= 0)
        return "move";
    var rx = (x - cell.x) / cell.width;
    var ry = (y - cell.y) / cell.height;
    if (rx < 0 || rx > 1 || ry < 0 || ry > 1)
        return "move";
    var band = 0.24;
    var leftDist = rx;
    var rightDist = 1 - rx;
    var topDist = ry;
    var bottomDist = 1 - ry;
    var minDist = Math.min(leftDist, rightDist, topDist, bottomDist);
    if (minDist > band)
        return "move";
    if (minDist === leftDist)
        return "left";
    if (minDist === rightDist)
        return "right";
    if (minDist === topDist)
        return "top";
    return "bottom";
}

// The cell under a point in grid coordinates, label line included so a drop
// on a workspace's name lands too. -1 when the point is between cells.
function cellAt(cells, x, y) {
    var list = (Array.isArray(cells) || cells instanceof Array) ? cells : [];
    for (var index = 0; index < list.length; index++) {
        var cell = list[index];
        if (x >= cell.x && x < cell.x + cell.width && y >= cell.y && y < cell.y + cell.height)
            return index;
    }
    return -1;
}

// Filter scores by address for the typed query. `scoreFn(title, class,
// query, active)` is LauncherProviders.windowScore, passed in so the overview
// and the launcher's `$` windows provider rank alike. A negative score is a
// miss; with an empty query every window matches.
function filterScores(windows, query, scoreFn) {
    var out = {};
    var q = String(query || "").trim();
    ((Array.isArray(windows) || windows instanceof Array) ? windows : []).forEach(function(window) {
        if (!window || !window.address)
            return;
        var score = q === "" ? 1 : scoreFn(window.title, window.appClass, q, !!window.activated);
        if (score >= 0)
            out[window.address] = score;
    });
    return out;
}

function firstEnabled(items) {
    for (var index = 0; index < items.length; index++)
        if (items[index].enabled)
            return index;
    return -1;
}

// The selectable windows in reading order — workspace by workspace, then
// top-to-bottom and left-to-right inside each — with their centres in grid
// coordinates. `placements` holds { address, cell, rect } records.
function selectionItems(placements, scores) {
    var list = ((Array.isArray(placements) || placements instanceof Array) ? placements : []).map(function(placement) {
        var cell = placement.cell;
        var rect = placement.rect;
        return {
            address: placement.address,
            cellIndex: placement.cellIndex,
            cx: cell.x + finite(placement.offsetX, 0) + rect.x + rect.width / 2,
            cy: cell.y + cell.tileY + finite(placement.offsetY, 0) + rect.y + rect.height / 2,
            enabled: !scores || Object.prototype.hasOwnProperty.call(scores, placement.address)
        };
    });
    list.sort(function(a, b) {
        return a.cellIndex - b.cellIndex || a.cy - b.cy || a.cx - b.cx;
    });
    return list;
}

// Arrow-key movement: the nearest enabled window whose centre lies in the
// pressed direction, where drifting sideways costs twice as much as going
// forward. This crosses from one workspace tile into its neighbour naturally.
// With nothing in that direction the selection stays put.
function navigate(items, index, direction) {
    var list = (Array.isArray(items) || items instanceof Array) ? items : [];
    if (list.length === 0)
        return -1;
    var current = list[index];
    if (!current || !current.enabled)
        return firstEnabled(list);
    var dx = direction === "left" ? -1 : direction === "right" ? 1 : 0;
    var dy = direction === "up" ? -1 : direction === "down" ? 1 : 0;
    if (dx === 0 && dy === 0)
        return index;
    var best = index;
    var bestCost = Infinity;
    list.forEach(function(item, candidate) {
        if (candidate === index || !item.enabled)
            return;
        var offsetX = item.cx - current.cx;
        var offsetY = item.cy - current.cy;
        var along = dx !== 0 ? offsetX * dx : offsetY * dy;
        if (along <= 0.5)
            return;
        var across = dx !== 0 ? Math.abs(offsetY) : Math.abs(offsetX);
        var cost = along + across * 2;
        if (cost < bestCost) {
            bestCost = cost;
            best = candidate;
        }
    });
    return best;
}

// Tab and Shift+Tab: the next or previous enabled window in reading order,
// wrapping at the ends.
function step(items, index, delta) {
    var list = (Array.isArray(items) || items instanceof Array) ? items : [];
    var count = list.length;
    if (count === 0)
        return -1;
    var direction = delta < 0 ? -1 : 1;
    var start = index >= 0 && index < count ? index : (direction > 0 ? -1 : count);
    for (var offset = 1; offset <= count; offset++) {
        var candidate = ((start + direction * offset) % count + count) % count;
        if (list[candidate].enabled)
            return candidate;
    }
    return -1;
}

function indexOfAddress(items, address) {
    var list = (Array.isArray(items) || items instanceof Array) ? items : [];
    for (var index = 0; index < list.length; index++)
        if (list[index].address === address)
            return index;
    return -1;
}

// Which window the selection rests on after the windows or the filter
// change: the same window while it is still there and matches; otherwise the
// best filter match when a query is typed, else the focused window, else the
// first match. Returns an address, or "" when nothing matches.
function reselect(items, current, scores, activeAddress, query) {
    var list = (Array.isArray(items) || items instanceof Array) ? items : [];
    var at = indexOfAddress(list, current);
    if (at !== -1 && list[at].enabled)
        return current;
    if (String(query || "").trim() !== "" && scores) {
        var best = -1;
        var bestScore = -Infinity;
        list.forEach(function(item, index) {
            if (item.enabled && scores[item.address] > bestScore) {
                bestScore = scores[item.address];
                best = index;
            }
        });
        if (best !== -1)
            return list[best].address;
    }
    var active = indexOfAddress(list, activeAddress);
    if (active !== -1 && list[active].enabled)
        return activeAddress;
    var first = firstEnabled(list);
    return first === -1 ? "" : list[first].address;
}

// ---- the redesigned overview: a workspace strip and a preview row -------
//
// The overview shows its workspaces as one horizontal strip of small tiles,
// and the windows of one workspace (or, while searching, every match) as a
// row of larger previews below it. The previews keep the windows' order on
// screen, so what is left of something stays left of it.

function list(value) {
    return (Array.isArray(value) || value instanceof Array) ? value : [];
}

// Screen order inside a workspace: left to right, then top to bottom, with
// windows that have no geometry yet and minimized windows after the rest.
// Ties keep the more recently focused window first.
function compareScreenOrder(a, b) {
    var pa = a && !a.minimized ? pair(a.at) : null;
    var pb = b && !b.minimized ? pair(b.at) : null;
    if (pa === null || pb === null) {
        if (pa !== null || pb !== null)
            return pa === null ? 1 : -1;
    } else if (Math.abs(pa[0] - pb[0]) > 1 || Math.abs(pa[1] - pb[1]) > 1) {
        return pa[0] - pb[0] || pa[1] - pb[1];
    }
    return finite(a && a.focusHistoryID, 1000000) - finite(b && b.focusHistoryID, 1000000)
        || String(a && a.address).localeCompare(String(b && b.address));
}

function orderedWindows(windows) {
    return list(windows).filter(function(window) { return window && window.address; })
        .slice().sort(compareScreenOrder);
}

// The windows the preview row shows. With no query, the previewed
// workspace's windows in screen order. With one, every match on every
// workspace, workspace by workspace in the strip's order, and within one
// workspace in screen order. `scores` is filterScores' result.
function previewWindows(windows, workspaceId, scores, query, workspaceOrder) {
    var searching = String(query || "").trim() !== "";
    var order = {};
    list(workspaceOrder).forEach(function(id, index) { order[id] = index; });
    var chosen = list(windows).filter(function(window) {
        if (!window || !window.address)
            return false;
        if (searching)
            return !!scores && Object.prototype.hasOwnProperty.call(scores, window.address);
        return window.workspaceId === workspaceId;
    });
    if (!searching)
        return orderedWindows(chosen);
    return chosen.slice().sort(function(a, b) {
        var oa = order[a.workspaceId] !== undefined ? order[a.workspaceId] : 100000;
        var ob = order[b.workspaceId] !== undefined ? order[b.workspaceId] : 100000;
        if (oa !== ob)
            return oa - ob;
        if (a.workspaceId !== b.workspaceId)
            return compareWorkspaces({ id: a.workspaceId }, { id: b.workspaceId });
        return compareScreenOrder(a, b);
    });
}

// The strip: one row of `count` tiles of the monitor's aspect, centred in
// `width`, each with a label line under the tile. Cells use gridLayout's
// shape (the tile at tileY inside the cell), so cellAt and dropZoneFor work
// on them unchanged.
function stripLayout(count, width, aspect, options) {
    var o = options || {};
    var spacing = Math.max(0, finite(o.spacing, 16));
    var label = Math.max(0, finite(o.labelHeight, 24));
    var maxTile = Math.max(1, finite(o.maxTileWidth, 200));
    var minTile = Math.max(1, Math.min(maxTile, finite(o.minTileWidth, 48)));
    var n = Math.max(0, Math.floor(finite(count, 0)));
    var ratio = finite(aspect, 0) > 0 ? Number(aspect) : 16 / 9;
    var empty = { tileWidth: 0, tileHeight: 0, labelHeight: label, height: 0, cells: [] };
    if (n === 0 || !(width > 0))
        return empty;
    var fit = (width - spacing * (n - 1)) / n;
    var tileWidth = Math.max(minTile, Math.min(maxTile, Math.floor(fit)));
    // A very long strip shrinks its gaps before its tiles go below minTile.
    var gap = n > 1 ? Math.min(spacing, Math.max(2, (width - tileWidth * n) / (n - 1))) : 0;
    var tileHeight = Math.max(1, Math.floor(tileWidth / ratio));
    var rowWidth = n * tileWidth + (n - 1) * gap;
    var left = Math.max(0, (width - rowWidth) / 2);
    var cells = [];
    for (var index = 0; index < n; index++)
        cells.push({
            x: Math.round(left + index * (tileWidth + gap)),
            y: 0,
            width: tileWidth,
            height: tileHeight + label,
            tileY: 0,
            tileHeight: tileHeight
        });
    return { tileWidth: tileWidth, tileHeight: tileHeight, labelHeight: label,
        height: tileHeight + label, cells: cells };
}

// The preview row: each window at the same scale, keeping its shape, in
// screen order, split into as few rows as give the largest previews.
// `sizes` are the windows' logical sizes ([w, h] or { width, height });
// a window without one previews at `fallback` (16:10 of the monitor).
// A card is the window's frame; its label line sits under it.
//
// Returns { scale, cards: [{ x, y, width, height }] } in area coordinates.
function previewLayout(sizes, width, height, options) {
    var o = options || {};
    var spacing = Math.max(0, finite(o.spacing, 24));
    var label = Math.max(0, finite(o.labelHeight, 28));
    var maxScale = Math.max(0.01, finite(o.maxScale, 0.6));
    var maxRows = Math.max(1, Math.floor(finite(o.maxRows, 3)));
    var minSide = Math.max(1, finite(o.minSize, 24));
    var fallback = pair(o.fallback) || [1280, 800];
    var w = Math.max(0, finite(width, 0));
    var h = Math.max(0, finite(height, 0));
    var natural = list(sizes).map(function(size) {
        var value = pair(size) || (size ? pair([size.width, size.height]) : null);
        return value !== null && value[0] > 0 && value[1] > 0 ? value : fallback;
    });
    var n = natural.length;
    if (n === 0 || !(w > 0) || !(h > 0))
        return { scale: 0, rows: 0, cards: [] };

    function split(rows) {
        var perRow = Math.ceil(n / rows);
        var out = [];
        for (var start = 0; start < n; start += perRow)
            out.push(natural.slice(start, start + perRow));
        return out;
    }

    var best = null;
    for (var rows = 1; rows <= Math.min(n, maxRows); rows++) {
        var groups = split(rows);
        var scale = maxScale;
        var tallest = 0;
        groups.forEach(function(group) {
            var sum = group.reduce(function(total, size) { return total + size[0]; }, 0);
            scale = Math.min(scale, (w - spacing * (group.length - 1)) / sum);
            tallest += Math.max.apply(null, group.map(function(size) { return size[1]; }));
        });
        scale = Math.min(scale, (h - groups.length * label - spacing * (groups.length - 1)) / tallest);
        if (!(scale > 0))
            continue;
        if (best === null || scale > best.scale + 1e-6)
            best = { scale: scale, groups: groups };
    }
    if (best === null)
        return { scale: 0, rows: 0, cards: [] };

    var s = best.scale;
    var rowHeights = best.groups.map(function(group) {
        return Math.max.apply(null, group.map(function(size) { return Math.max(minSide, size[1] * s); }));
    });
    var total = rowHeights.reduce(function(sum, value) { return sum + value + label; }, 0)
        + spacing * (best.groups.length - 1);
    var y = Math.max(0, (h - total) / 2);
    var cards = [];
    best.groups.forEach(function(group, row) {
        var widths = group.map(function(size) { return Math.max(minSide, size[0] * s); });
        var rowWidth = widths.reduce(function(sum, value) { return sum + value; }, 0)
            + spacing * (group.length - 1);
        var x = (w - rowWidth) / 2;
        group.forEach(function(size, index) {
            var cardHeight = Math.max(minSide, size[1] * s);
            cards.push({
                x: Math.round(x),
                // Frames share their row's bottom edge, so the labels line up.
                y: Math.round(y + rowHeights[row] - cardHeight),
                width: Math.round(widths[index]),
                height: Math.round(cardHeight)
            });
            x += widths[index] + spacing;
        });
        y += rowHeights[row] + label + spacing;
    });
    return { scale: s, rows: best.groups.length, cards: cards };
}

// Where a window really is on `output` (logical, relative to the output's
// top-left), which is where its preview glides to as it is chosen and from
// as the overview opens. null when that is unknown or another output's:
// such a window just fades.
function screenRect(window, output) {
    if (!window || window.minimized || !output)
        return null;
    var ow = finite(output.width, 0);
    var oh = finite(output.height, 0);
    if (!(ow > 0) || !(oh > 0))
        return null;
    var ox = finite(output.x, 0);
    var oy = finite(output.y, 0);
    var at = pair(window.at);
    var size = pair(window.size);
    if (window.fullscreen) {
        if (at !== null && (at[0] < ox || at[0] >= ox + ow || at[1] < oy || at[1] >= oy + oh))
            return null;
        return { x: 0, y: 0, width: ow, height: oh };
    }
    if (at === null || size === null || !(size[0] > 0) || !(size[1] > 0))
        return null;
    var cx = at[0] + size[0] / 2;
    var cy = at[1] + size[1] / 2;
    if (cx < ox || cx >= ox + ow || cy < oy || cy >= oy + oh)
        return null;
    return { x: at[0] - ox, y: at[1] - oy, width: size[0], height: size[1] };
}

// The transform that puts a card drawn at `card` over `target` by
// `progress` (0 = the card where it is laid out, 1 = exactly on target):
// a scale about the card's top-left, then a translation. Both rects are in
// the same coordinates. Returns identity without a target.
function glide(card, target, progress) {
    var p = Math.max(0, Math.min(1, finite(progress, 0)));
    var cw = finite(card && card.width, 0);
    var ch = finite(card && card.height, 0);
    if (!target || !(cw > 0) || !(ch > 0) || p === 0)
        return { x: 0, y: 0, xScale: 1, yScale: 1 };
    return {
        x: (finite(target.x, 0) - finite(card.x, 0)) * p,
        y: (finite(target.y, 0) - finite(card.y, 0)) * p,
        xScale: 1 + (finite(target.width, cw) / cw - 1) * p,
        yScale: 1 + (finite(target.height, ch) / ch - 1) * p
    };
}

// Keyboard items for the preview row, in the order shown, with centres for
// navigate(). Every shown preview is selectable.
function previewItems(addresses, cards) {
    var out = [];
    list(addresses).forEach(function(address, index) {
        var card = list(cards)[index];
        if (!card)
            return;
        out.push({ address: address, cellIndex: 0,
            cx: card.x + card.width / 2, cy: card.y + card.height / 2, enabled: true });
    });
    return out;
}

// The small app marks in a strip tile: the workspace's windows in screen
// order, at most `limit`, and how many more there are.
function stripMarks(windows, workspaceId, limit) {
    var max = Math.max(0, Math.floor(finite(limit, 4)));
    var own = orderedWindows(list(windows).filter(function(window) {
        return window && window.workspaceId === workspaceId;
    }));
    return { shown: own.slice(0, max).map(function(window) {
        return { address: window.address, appClass: window.appClass || "" };
    }), more: Math.max(0, own.length - max) };
}

// ---- three fingers on the touchpad ---------------------------------------

// How far they go to open it all the way, as Hyprland's own workspace swipe
// (gestures.workspace_swipe_distance in desktop/hypr/input.lua).
var SWIPE_LENGTH = 220;

// How far open it is, 0 to 1, with the fingers `travel` further up than where
// they took hold of it at `base`.
function swipeReach(base, travel) {
    return Math.max(0, Math.min(1, base + travel / SWIPE_LENGTH));
}

// Their speed in reaches a second, evened out over a few movements: a
// touchpad reports in small uneven steps.
function swipeSpeed(speed, moved, ms) {
    if (!(ms > 0))
        return speed;
    return speed + (moved / SWIPE_LENGTH / ms * 1000 - speed) * Math.min(1, ms / 40);
}

// Whether it opens when they let go: a flick decides by its direction, a slow
// one by where it ends, sooner for what was meant than for turning back.
function swipeOpens(reach, speed, wasOpen) {
    if (Math.abs(speed) > 1.5)
        return speed > 0;
    return reach > (wasOpen ? 0.65 : 0.35);
}

// The wallpaper behind the windows is there before they are halfway, as when
// a key opens it.
function swipePresence(reach) {
    var part = Math.max(0, Math.min(1, reach / 0.6));
    return part * part * (3 - 2 * part);
}

var exported = {
    swipeReach: swipeReach,
    swipeSpeed: swipeSpeed,
    swipeOpens: swipeOpens,
    swipePresence: swipePresence,
    isSpecialWorkspace: isSpecialWorkspace,
    compareWorkspaces: compareWorkspaces,
    newWorkspaceId: newWorkspaceId,
    workspaceEntries: workspaceEntries,
    gridLayout: gridLayout,
    fitAspect: fitAspect,
    compactBox: compactBox,
    windowRects: windowRects,
    cellAt: cellAt,
    dropZoneFor: dropZoneFor,
    filterScores: filterScores,
    selectionItems: selectionItems,
    navigate: navigate,
    step: step,
    indexOfAddress: indexOfAddress,
    reselect: reselect,
    compareScreenOrder: compareScreenOrder,
    orderedWindows: orderedWindows,
    previewWindows: previewWindows,
    stripLayout: stripLayout,
    previewLayout: previewLayout,
    screenRect: screenRect,
    glide: glide,
    previewItems: previewItems,
    stripMarks: stripMarks
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
