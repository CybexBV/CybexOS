// One day on the Today panel: where its events and reminders lie on the hour
// line, and what is said about it. Keep this file free of Qt APIs so
// tests/quickshell/day-helpers.test.cjs runs the exact rules under Node.

function listOf(value) {
    return Array.isArray(value) || value instanceof Array ? value : [];
}

// The clock's own hours, so a day on which the clock changes keeps 24 lines.
function hourOf(ms) {
    var date = new Date(ms);
    return date.getHours() + date.getMinutes() / 60;
}

function onDay(event, startMs, endMs) {
    return !!event && event.startMs < endMs && event.endMs > startMs;
}

// All day, or one that began before the day and outlasts it.
function wholeDay(event, startMs, endMs) {
    return event.allDay === true || event.startMs <= startMs && event.endMs >= endMs;
}

// Places a day, in pixels from its midnight.
//   metrics: { hour, block, pill, gap, now } - an hour's height, the least an
//   event takes, a reminder's height, the room between two, and where now is
//   (-1 on any other day).
// Gives { whole, blocks, pills }: `whole` has no place on the line. Events
// that share an hour stand side by side (`column` of `columns`). A reminder
// that rings during an event stands `beside` it, and that event is `narrow`.
function layout(events, reminders, startMs, endMs, metrics) {
    var whole = [];
    var blocks = [];
    listOf(events).forEach(function(event) {
        if (!onDay(event, startMs, endMs))
            return;
        if (wholeDay(event, startMs, endMs)) {
            whole.push(event);
            return;
        }
        var from = event.startMs <= startMs ? 0 : hourOf(event.startMs);
        var to = event.endMs >= endMs ? 24 : hourOf(event.endMs);
        var height = Math.max(metrics.block, (to - from) * metrics.hour - metrics.gap);
        blocks.push({ event: event, top: Math.min(from * metrics.hour, 24 * metrics.hour - height), height: height,
            column: 0, columns: 1, narrow: false });
    });
    blocks.sort(function(a, b) { return a.top - b.top || b.height - a.height; });

    // Runs of events that overlap, each in the first column that is free.
    var runs = [];
    blocks.forEach(function(block) {
        var run = runs[runs.length - 1];
        if (!run || block.top >= run.bottom) {
            run = { top: block.top, bottom: 0, ends: [], blocks: [] };
            runs.push(run);
        }
        var column = 0;
        while (column < run.ends.length && run.ends[column] > block.top)
            column++;
        run.ends[column] = block.top + block.height;
        run.bottom = Math.max(run.bottom, block.top + block.height);
        block.column = column;
        run.blocks.push(block);
    });
    runs.forEach(function(run) {
        run.blocks.forEach(function(block) { block.columns = run.ends.length; });
    });

    var pills = [];
    var last = -Infinity;
    listOf(reminders).slice().sort(function(a, b) { return a.due - b.due; }).forEach(function(reminder) {
        var due = Number(reminder.due) * 1000;
        if (due < startMs || due >= endMs)
            return;
        var at = hourOf(due) * metrics.hour;
        var top = Math.max(at - metrics.pill / 2, last + metrics.gap);
        // Clear of the line that says what time it is.
        if (metrics.now >= 0 && at >= metrics.now && top < metrics.now + metrics.gap)
            top = Math.max(top, metrics.now + metrics.gap);
        last = top + metrics.pill;
        var run = runs.find(function(one) { return one.top < last && one.bottom > top; });
        if (run)
            run.blocks.forEach(function(block) { block.narrow = true; });
        pills.push({ reminder: reminder, top: top, beside: run !== undefined });
    });
    return { whole: whole, blocks: blocks, pills: pills };
}

// What today comes down to, from now on:
//   "during" an event that runs, free "until" the next, "after" the last, or
//   "open" when there is none. `events` and `reminders` are still to come.
function outlook(events, reminders, nowMs, startMs, endMs) {
    var timed = [];
    var whole = [];
    listOf(events).forEach(function(event) {
        if (onDay(event, startMs, endMs))
            (wholeDay(event, startMs, endMs) ? whole : timed).push(event);
    });
    var left = timed.filter(function(event) { return event.endMs > nowMs; });
    var running = left.filter(function(event) { return event.startMs <= nowMs; })
        .sort(function(a, b) { return b.startMs - a.startMs || a.endMs - b.endMs; });
    var coming = left.filter(function(event) { return event.startMs > nowMs; })
        .sort(function(a, b) { return a.startMs - b.startMs || a.endMs - b.endMs; });
    return {
        kind: running.length > 0 ? "during" : coming.length > 0 ? "until" : timed.length > 0 ? "after" : "open",
        event: running[0] || coming[0] || null,
        events: left.length,
        reminders: listOf(reminders).filter(function(reminder) {
            var due = Number(reminder.due) * 1000;
            return due > nowMs && due < endMs;
        }).length,
        whole: whole
    };
}

// The time left in whole hours and minutes, never less than a minute: a
// reminder about to ring is "in 1 min".
function remaining(leftMs) {
    var minutes = Math.max(1, Math.ceil(Number(leftMs) / 60000) || 1);
    return { hours: Math.floor(minutes / 60), minutes: minutes % 60 };
}

// The half hour under the pointer, in minutes from midnight.
function slotAt(y, hour) {
    return Math.max(0, Math.min(47, Math.floor(y / hour * 2))) * 30;
}

if (typeof module !== "undefined" && module.exports)
    module.exports = { layout: layout, outlook: outlook, remaining: remaining, slotAt: slotAt, hourOf: hourOf };
