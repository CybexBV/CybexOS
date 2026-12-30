// Shared update capabilities and presentation; no Qt APIs, so behavior is testable.
function active(state) {
    return ["discovering", "building", "validating", "activating", "recovering", "firmware"].includes(state);
}

function pending(request) {
    return ["queued", "running", "unknown"].includes((request || {}).state);
}

// Status starts a Python CLI, even when there is nothing to update. While
// closed and idle, FileView watchers on /var/lib/cybexos catch state changes
// without periodic polling; keep the 2 s cadence while visible, active or
// awaiting trial-boot confirmation.
function statusPollInterval(appOpen, runActive, state) {
    return appOpen || runActive || state === "awaiting-login" ? 2000 : 0;
}

function validSources(value) {
    // "ahead": this machine runs a newer Cybex OS than its channel's newest
    // release, after moving to stable or a withdrawn release. Not an error.
    // "held": Arch Linux's signed canary hold pauses today's snapshot.
    const states = ["available", "current", "ahead", "held", "unpublished", "unavailable", "unreachable", "unknown"];
    return value && typeof value === "object" && ["upstream", "cybexos"].every(name =>
        value[name] && states.includes(value[name].state)
        && (value[name].state !== "available" || (typeof value[name].available === "string"
            && value[name].available.trim() !== "")));
}

function validDeployment(value) {
    const states = ["idle", "unavailable", "discovering", "building", "validating", "ready", "stale",
        "activating", "firmware", "awaiting-boot", "awaiting-login", "done", "recovering", "failed",
        "interrupted", "rolled-back", "recovery-failed", "held"];
    return value && states.includes(value.state) && (value.state !== "ready"
        || (/^[a-f0-9]{32}$/.test(value.transaction || "")
            && /^[a-f0-9]{64}$/.test(value.reviewToken || "")
            && (Array.isArray(value.packageChanges) || value.packageChanges instanceof Array) && typeof value.changes === "string"));
}

// The release channel in `cybex update status`; "" when the machine declares
// none or the status predates channels. Never guessed.
function channel(deployment) {
    const value = ((deployment || {}).channel || {}).selected;
    return ["stable", "beta"].includes(value) ? value : "";
}

// How often the machine takes NixOS packages (`cybex update packages`); ""
// when the status names no choice: Arch Linux, or a status from before it.
function packages(deployment) {
    const value = (deployment || {}).packages;
    return ["daily", "weekly", "release"].includes(value) ? value : "";
}

function scope(sources, selected) {
    const vendor = selected.includes("cybexos") && sources.cybexos.state === "available";
    // NixOS packages that come with the available release (tested with it, or
    // its pinned Nixpkgs revision) are prepared with it, never on their own.
    const withRelease = sources.cybexos.state === "available" && !!sources.upstream.release
        && sources.upstream.release === sources.cybexos.available;
    const upstream = selected.includes("upstream") && sources.upstream.state === "available"
        && (!withRelease || vendor);
    return upstream && vendor ? "both" : upstream ? "upstream" : vendor ? "cybexos"
        : (sources.apps || {}).state === "available" ? "apps"
        : (sources.firmware || {}).state === "available" ? "firmware" : "";
}

// Arch Linux has no separate sources: its packages and Cybex OS's come from
// one pinned mirror snapshot in one transaction, so any system scope reads as
// that one combined update.
function scopeLabel(value, base) {
    if (base === "arch" && ["both", "upstream", "cybexos"].includes(value))
        return "Arch Linux and Cybex OS";
    return value === "both" ? "NixOS packages and Cybex OS"
        : value === "upstream" ? "NixOS packages" : value === "cybexos" ? "Cybex OS"
        : value === "apps" ? "App updates"
        : value === "firmware" ? "Device firmware" : "Your system configuration";
}

function capabilities(deployment, busy, available, selectedScope) {
    const state = deployment.state || "idle";
    const blocked = busy || active(state) || !available || firmwareRestart(deployment);
    const waiting = ["awaiting-boot", "awaiting-login", "recovery-failed"].includes(state);
    return {
        prepare: !blocked && !waiting && state !== "ready" && selectedScope !== "",
        apply: !blocked && state === "ready" && !!deployment.transaction && !!deployment.reviewToken,
        confirm: !blocked && state === "awaiting-login",
        rollback: !blocked && waiting && !!deployment.transaction,
        // A finished failure is dismissed the same way; files and logs stay.
        // So is an Arch preparation a hold stopped (only Arch writes "held").
        discard: !blocked && ["ready", "stale", "failed", "interrupted", "rolled-back", "held"].includes(state)
            && !!deployment.transaction
    };
}

function overviewVisible(hasUpdates, deployment, error) {
    return hasUpdates || active(deployment.state) || pending(deployment.request) || firmwareRestart(deployment)
        || ["ready", "stale", "awaiting-boot", "awaiting-login", "recovery-failed", "failed", "interrupted"].includes(deployment.state)
        || error !== "";
}

// NixOS packages alone that background preparation has yet to build. Most of
// those sets change nothing on this computer and are then skipped, so nothing
// points at them before that is known.
function unproven(sources, automatic, deployment) {
    const available = name => ((sources || {})[name] || {}).state === "available";
    const value = deployment || {};
    return !!(automatic || {}).prepare && available("upstream") && !["cybexos", "apps", "firmware"].some(available)
        && !firmwareRestart(value)
        && (["idle", "done"].includes(value.state || "idle")
            || (["discovering", "building", "validating"].includes(value.state) && value.scope === "upstream" && !value.replaces));
}

function indicator(hasUpdates, state, holdTarget) {
    return hasUpdates && holdTarget !== "same"
        && !["activating", "firmware", "awaiting-boot", "awaiting-login", "recovering", "recovery-failed"].includes(state);
}

// The worker retains a prebuilt refusal as failed for its command result.
// Only source updates wait for cache outputs. Personal changes need review.
function waitingPackages(deployment) {
    const value = deployment || {};
    const names = value.notPrebuilt;
    return value.state === "failed" && value.changeKind === "update"
        && (Array.isArray(names) || names instanceof Array) && names.length > 0
        && names.every(name => typeof name === "string" && name.trim() !== "") ? names : [];
}

// A Nixpkgs that no longer works with this Cybex OS (lifecycle/cybexos/
// compatibility.py): the update waits for a supporting release. Its details
// (origin, file, Nixpkgs' message) are safe to show. A personal module that
// needs changing is an ordinary failure, not a hold. Null otherwise.
function incompatible(deployment) {
    const value = deployment || {};
    const details = value.incompatible;
    return value.state === "failed" && value.changeKind === "update" && !!details
        && typeof details === "object" && ["cybexos", "unknown"].includes(details.origin) ? details : null;
}

// Waiting for NixOS's cache or for a Cybex OS release, not for the person.
function held(deployment) {
    return waitingPackages(deployment).length > 0 || incompatible(deployment) !== null;
}

// Newer NixOS packages NixOS hasn't built yet, with nothing else to install.
// There is nothing for the person to do, so the system reads as up to date
// and the packages follow once NixOS has them; the worker retries daily. A
// newer Cybex OS release, firmware or newer packages still show as updates
// (lifecycle/cybexos/cli.py prepares a held release on its own).
function quietHold(deployment, sources, holdTarget) {
    return waitingPackages(deployment).length > 0 && incompatible(deployment) === null
        && holdTarget !== "changed" && (((sources || {}).cybexos || {}).state !== "available");
}

// Same rules as lifecycle/cybexos/prebuilt.py: unknown identities never hide
// a notification, and a new source or firmware candidate remains discoverable.
function holdTarget(deployment, sources) {
    if (!held(deployment)) return "";
    const available = sources || {};
    if ((available.firmware || {}).state === "available") return "changed";
    if ((available.apps || {}).state === "available") return "changed";
    const selected = deployment.inputs || {};
    let known = false, unknown = false;
    for (const [source, name, field] of [["upstream", "nixpkgs", "available"], ["cybexos", "cybexos", "revision"]]) {
        const candidate = available[source] || {};
        if (candidate.state !== "available") continue;
        const attempted = (selected[name] || {}).rev, revision = candidate[field];
        if (!attempted || !revision) unknown = true;
        else if (attempted !== revision) return "changed";
        else known = true;
    }
    return known && !unknown ? "same" : "unknown";
}

// Arch Linux's calm waits (lifecycle/cybexos/backends/arch/staging.py), where
// the person has nothing to do: a "snapshot" hold while the daily canary
// checks today's Arch packages (the signed manifest's hold flag), or a
// "rebuild" hold while a Cybex OS package is rebuilt for Arch's newer
// Hyprland. The reason is the updater's own sentence. Null otherwise.
//
// The snapshot hold a preparation recorded lasts until a check made after
// it finds the channel open again (holdCleared). A rebuild hold lasts until
// preparing again succeeds: a check cannot see the rebuilt package.
function repoHold(deployment, sources) {
    const value = deployment || {};
    const found = sources || {};
    const text = item => typeof item === "string" ? item.trim() : "";
    const rebuild = value.rebuildHold;
    if (rebuild && typeof rebuild === "object" && rebuild.active === true)
        return { kind: "rebuild", reason: text(rebuild.reason) };
    for (const hold of holdCleared(value, found) ? [found.hold] : [value.hold, found.hold]) {
        if (hold && typeof hold === "object" && hold.active === true)
            return { kind: "snapshot", reason: text(hold.reason) };
    }
    const upstream = found.upstream || {};
    if (upstream.state === "held")
        return { kind: "snapshot", reason: text(upstream.reason) };
    return null;
}

// Whether `sources`, a check that loaded cleanly with no hold, supersedes the
// snapshot hold `deployment` recorded: the canary has cleared it since. An
// answer older than that hold, such as a cached check, never does; without
// both times a clean check wins.
function holdCleared(deployment, sources) {
    const value = deployment || {};
    const found = sources || {};
    const hold = found.hold;
    if (!["available", "current"].includes((found.upstream || {}).state)
            || (hold && typeof hold === "object" && hold.active === true))
        return false;
    const time = item => typeof item === "number" && Number.isFinite(item) ? item : null;
    const heldAt = time(value.finishedAt) !== null ? time(value.finishedAt) : time(value.updatedAt);
    const checkedAt = time(found.checkedAt);
    return heldAt === null || checkedAt === null || checkedAt >= heldAt;
}

// An update that needed no restart, finished on this boot: a restart is
// suggested so apps that stayed open use the new version. Never required,
// so it blocks nothing; `cybex update status` drops it after the next boot.
function restartSuggested(deployment) {
    const value = deployment || {};
    return value.state === "done" && !!value.restartRecommended;
}

function firmwareRestart(deployment) {
    return !active(deployment.state) && deployment.state !== "awaiting-login" && !!(deployment.firmware || {}).needsReboot;
}

// ---- Software Update app ---------------------------------------------------

// Components people recognise, keyed as /etc/cybexos/components.json names
// them. Labels are English catalog keys; views translate them.
var COMPONENTS = {
    cybexos: { label: "Cybex OS", detail: "Desktop, settings and system tools", glyph: "layout-dashboard" },
    nixos: { label: "NixOS", detail: "The base system, its services and libraries", glyph: "package-export" },
    arch: { label: "Arch Linux", detail: "The base system, its services and libraries", glyph: "package-export" },
    kernel: { label: "Linux kernel", detail: "Core of the system and hardware support", glyph: "cpu" },
    graphics: { label: "Graphics drivers", detail: "Mesa drivers for Intel and AMD graphics", glyph: "device-desktop" },
    nvidia: { label: "NVIDIA driver", detail: "Driver for NVIDIA graphics", glyph: "device-desktop" },
    firmware: { label: "Device firmware files", detail: "Wi-Fi, Bluetooth and graphics firmware loaded by Linux", glyph: "devices" },
    hyprland: { label: "Window manager", detail: "Hyprland draws and arranges your windows", glyph: "layout-grid" }
};

function component(id) {
    return COMPONENTS[id] || { label: String(id || ""), detail: "", glyph: "package-export" };
}

// The one page the app shows. Worker state wins over discovery: a running,
// prepared or restarting change is shown even when sources are unknown.
function page(m) {
    const state = m.state || "idle";
    const request = m.request || {};
    if (!m.statusLoaded)
        return m.statusError ? "problem" : "checking";
    if (state === "unavailable")
        return "unavailable";
    if (["discovering", "building", "validating"].includes(state))
        return "preparing";
    if (state === "activating" || state === "firmware")
        return "installing";
    if (state === "recovering")
        return "recovering";
    if (pending(request)) {
        const action = request.action || m.requestAction || "";
        if (action === "stage") return "preparing";
        if (action === "apply") return "installing";
        if (action === "confirm") return "finishing";
        if (action === "rollback") return "recovering";
    }
    if (state === "ready")
        return "ready";
    if (state === "awaiting-boot" || m.firmwareRestart)
        return "restart";
    if (state === "awaiting-login")
        return confirmFailed(state, request) || !(m.automatic || {}).confirm ? "confirm" : "finishing";
    // Arch Linux's calm waits (repoHold): nothing to do but wait.
    if (m.repoHold)
        return "held";
    if (m.waitingForPackages) {
        if (m.quietHold)
            return m.sourcesLoaded ? "current" : "checking";
        return m.holdTarget === "changed" && m.hasUpdates ? "available" : "waiting";
    }
    if (["failed", "interrupted", "stale", "rolled-back", "recovery-failed"].includes(state))
        return "problem";
    if (m.hasUpdates)
        return "available";
    if (m.error)
        return "problem";
    return m.sourcesLoaded ? "current" : "checking";
}

// A preparation refused because this computer went back from the very same
// system before: {id, chosen, reason}, or null. `chosen`: the person did.
function wentBack(deployment) {
    const value = (deployment || {}).wentBack;
    return (deployment || {}).state === "failed" && value && /^[a-f0-9]{32}$/.test(value.id || "")
        ? { id: value.id, chosen: value.chosen === true, reason: String(value.reason || "") } : null;
}

// Packages of the person's own that new NixOS packages would build again here
// (lifecycle/cybexos/staging.py PersonalBuild). NixOS never prebuilds them.
function personalBuilds(deployment) {
    const names = (deployment || {}).personalBuilds;
    return (deployment || {}).state === "failed" && (Array.isArray(names) || names instanceof Array)
        && names.every(name => typeof name === "string" && name.trim() !== "") ? names : [];
}

function confirmFailed(state, request) {
    return state === "awaiting-login" && (request || {}).action === "confirm" && (request || {}).state === "failed";
}

// Which problem a problem page explains.
function problem(m) {
    const state = m.state || "idle";
    if (!m.statusLoaded)
        return "status";
    if (["failed", "interrupted", "stale", "rolled-back", "recovery-failed"].includes(state))
        return state;
    return "check";
}

// The status page's icon: one still outline glyph for how things stand,
// drawn on a tile in the page's tone (UpdateView's info().tone). Checking
// and work in progress keep their own glyph, since the progress bar under
// the heading already moves; nothing here animates. The review of a
// prepared update ("ready") has a page of its own and no icon.
function statusIcon(page, problem, confirmFailed) {
    switch (page) {
    case "checking":
        return "refresh";
    case "held":
    case "waiting":
        return "clock";
    case "current":
        return "circle-check";
    case "whats-new":
        return "sparkles";
    case "available":
        return "circle-arrow-up";
    case "preparing":
        return "download";
    case "installing":
    case "finishing":
        return "settings";
    case "recovering":
        return "arrow-back-up";
    case "restart":
        return "power";
    case "confirm":
        return confirmFailed ? "alert-triangle" : "help-circle";
    case "unavailable":
        return "info-circle";
    case "problem":
        return problem === "rolled-back" ? "arrow-back-up"
            : ["interrupted", "stale"].includes(problem) ? "alert-triangle" : "alert-circle";
    }
    return "circle-arrow-up";
}

// The Cybex OS release a person has kept: a confirmed update that moved
// Cybex OS to a new version. The worker's completed record still holds what
// its review showed (release notes and highlights) until the next change
// replaces it. Only a Cybex OS scope sets both versions afresh, so a later
// firmware-only update never reads as that release again, and an update of
// NixOS packages alone keeps the installed version.
function keptRelease(deployment) {
    const value = deployment || {};
    const version = typeof value.availableVersion === "string" ? value.availableVersion.trim() : "";
    if (value.state !== "done" || value.changeKind !== "update" || !["cybexos", "both"].includes(value.scope)
            || version === "" || version === String(value.installedVersion || "").trim())
        return null;
    return { version: version, previous: String(value.installedVersion || ""),
        notes: typeof value.notes === "string" ? value.notes : "",
        components: summary(value).components, transaction: value.transaction || "" };
}

// What "Keep this version" and "Go back" decide between, while a restarted
// update waits for its confirmation: the version running now and the one
// before it, for the most recognisable component the update changed:
// Cybex OS's release, else NixOS (its build date tells two 26.05 builds
// apart), else the Linux kernel. null when the record names none.
var IDENTITY_ORDER = ["cybexos", "nixos", "arch", "kernel"];

function trialVersions(deployment) {
    const value = deployment || {};
    const text = item => typeof item === "string" ? item.trim() : "";
    const installed = text(value.installedVersion), available = text(value.availableVersion);
    if (["cybexos", "both"].includes(value.scope) && installed !== "" && available !== "" && installed !== available)
        return { id: "cybexos", now: available, before: installed };
    const components = summary(value).components;
    for (const id of IDENTITY_ORDER) {
        const row = components.find(item => item && item.id === id);
        if (row && text(row.before) !== "" && text(row.after) !== "" && text(row.before) !== text(row.after))
            return { id: id, now: text(row.after), before: text(row.before) };
    }
    return null;
}

// A semantic release version as comparable parts (a beta before an rc before
// the release itself), or null.
function releaseOrder(value) {
    const match = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-(beta|rc)\.([1-9]\d*))?$/.exec(String(value || ""));
    return match ? [Number(match[1]), Number(match[2]), Number(match[3]),
        { beta: 0, rc: 1 }[match[4]] ?? 2, Number(match[5] || 0)] : null;
}

// A Cybex OS release that a later check found after an update was prepared.
// The review offers to prepare again instead of installing the older set.
// Only a prepared update: a Software or configuration change keeps its own
// selection, which preparing an update again would not carry over.
function newerRelease(deployment, sources) {
    const vendor = ((sources || {}).cybexos) || {};
    const value = deployment || {};
    const found = releaseOrder(vendor.available), prepared = releaseOrder(value.availableVersion);
    if (value.state !== "ready" || value.changeKind !== "update" || vendor.state !== "available" || !found || !prepared)
        return "";
    for (let part = 0; part < found.length; part++)
        if (found[part] !== prepared[part])
            return found[part] > prepared[part] ? vendor.available : "";
    return "";
}

// A kept release is announced once per person; the version is remembered.
function announce(kept, announced) {
    return !!kept && kept.version !== announced;
}

// Release notes as the What's New page renders them, Markdown that never
// fetches anything: images and raw HTML are dropped (an autolink stays a
// link) before the view styles the links the way the shell's other Markdown
// does (NotesHelpers.styleMarkdownLinks). Headings become level 4, which Qt
// draws bold at the text's own size, under the page's heading.
function releaseNotes(text) {
    return String(text || "")
        .replace(/^ {0,3}#{1,6}(?=[ \t]|$)/gm, "####")
        .replace(/!\[[^\]\n]*\]\([^)\n]*\)/g, "")
        .replace(/!\[[^\]\n]*\]\[[^\]\n]*\]/g, "")
        .replace(/<((?:https?:\/\/|mailto:)[^<>\s]+)>/gi, "[$1]($1)")
        .replace(/<\/?[A-Za-z!][^>]*>/g, "")
        .trim();
}

// A version split into what people read: NixOS's release and build date,
// date-stamped firmware, and unstable snapshots. Views format the date.
function versionParts(id, value) {
    const text = String(value || "");
    let match = /^(\d{2}\.\d{2})(?:pre)?\.(\d{4})(\d{2})(\d{2})\./.exec(text);
    if (id === "nixos" && match)
        return { text: match[1], date: match[2] + "-" + match[3] + "-" + match[4] };
    match = /^(\d{4})(\d{2})(\d{2})$/.exec(text) || /(?:^|-)unstable-(\d{4})-(\d{2})-(\d{2})$/.exec(text);
    if (match && Number(match[2]) >= 1 && Number(match[2]) <= 12 && Number(match[3]) >= 1 && Number(match[3]) <= 31)
        return { text: "", date: match[1] + "-" + match[2] + "-" + match[3] };
    return { text: text, date: "" };
}

// The reviewed change as the app presents it. A summary from an older
// worker falls back to the directly installed package list.
function summary(deployment) {
    const value = (deployment || {}).highlights;
    if (value && value.schema === 1)
        return {
            components: (Array.isArray(value.components) || value.components instanceof Array) ? value.components : [],
            apps: (Array.isArray(value.apps) || value.apps instanceof Array) ? value.apps : [],
            tools: (Array.isArray(value.tools) || value.tools instanceof Array) ? value.tools : [],
            packages: (Array.isArray(value.packages) || value.packages instanceof Array) ? value.packages : [],
            background: Number(value.background) || 0,
            // null: this worker doesn't know, so nothing may be ruled out.
            rebuilt: typeof value.rebuilt === "number" ? value.rebuilt : null,
            sizeChange: Number(value.sizeChange) || 0
        };
    const rows = ((deployment || {}).packageChanges || []).filter(row => row.kind !== "rebuilt")
        .map(row => ({ name: row.name, kind: row.kind, before: row.before, after: row.after }));
    return { components: [], apps: [], tools: rows, packages: [], background: 0, rebuilt: null, sizeChange: 0 };
}

// How many packages a review changes. The releases themselves (Cybex OS,
// NixOS, Arch Linux) are not packages.
function changedPackages(review) {
    return review.components.filter(row => !["cybexos", "nixos", "arch"].includes(row.id)).length
        + review.apps.length + review.tools.length + (review.packages.length || review.background);
}

// An update without one new or rebuilt package: files and settings of the
// system itself change. One that changes nothing at all is never prepared
// (lifecycle/cybexos/staging.py).
function onlySystemFiles(review) {
    return review.rebuilt === 0 && changedPackages(review) === 0
        && review.components.length === 1 && review.components[0].id === "nixos";
}

// Release notes as short plain items. Each Markdown list item or paragraph is
// one item however its lines wrap; headings are dropped, and emphasis, code
// and links keep only their text.
function noteItems(text, limit) {
    const max = limit || 6;
    const items = [];
    let open = false;
    for (const raw of String(text || "").split(/\r?\n/)) {
        const line = raw.trim();
        if (line === "" || /^#/.test(line)) {
            open = false;
            continue;
        }
        const marker = /^(?:[-*+\u2022]|\d+[.)])\s+/.exec(line);
        if (marker || !open)
            items.push(line.slice(marker ? marker[0].length : 0));
        else
            items[items.length - 1] += " " + line;
        open = true;
    }
    const plain = items.map(noteText).filter(item => item !== "");
    return { items: plain.slice(0, max), more: plain.length > max };
}

function noteText(text) {
    return text
        .replace(/!\[[^\]\n]*\]\([^)\n]*\)/g, "")
        .replace(/\[([^\]\n]+)\]\([^)\n]*\)/g, "$1")
        .replace(/`([^`]+)`/g, "$1")
        .replace(/(\*\*|__)(\S(?:.*?\S)?)\1/g, "$2")
        .replace(/(^|[^\w*])\*(\S(?:[^*]*?\S)?)\*(?!\w)/g, "$1$2")
        .replace(/(^|\W)_(\S(?:[^_]*?\S)?)_(?!\w)/g, "$1$2")
        .trim();
}

// Net size change in decimal units, signed; "" when it rounds to nothing.
function sizeChange(bytes) {
    const value = Number(bytes) || 0;
    const magnitude = Math.abs(value);
    if (magnitude < 500000)
        return "";
    const sign = value < 0 ? "\u2212" : "+";
    return magnitude >= 1e9 ? sign + (magnitude / 1e9).toFixed(1) + " GB" : sign + Math.round(magnitude / 1e6) + " MB";
}

// A discovered target, so background preparation is requested once for it.
function targetKey(sources, installedIdentity) {
    const pick = source => source && source.state === "available" ? source.available || "" : "";
    const parts = [installedIdentity || "", pick((sources || {}).upstream), pick((sources || {}).cybexos),
        ((sources || {}).firmware || {}).devices || []];
    const apps = pick((sources || {}).apps);
    if (apps !== "") parts.push(apps);
    return JSON.stringify(parts);
}

// A prepared update counts too: a newer release prepares it again, so the
// updates arrive together (lifecycle/cybexos/automatic.py decides).
// A "held" preparation counts once its hold has cleared: while it holds,
// repoHold keeps hasUpdates false (only Arch writes "held").
function autoPrepare(hasUpdates, automatic, state, busy, waitingForPackages, preparedUpdate) {
    return hasUpdates && !!(automatic || {}).prepare && !busy
        && (["idle", "done", "held"].includes(state || "idle") || (state === "failed" && waitingForPackages === true)
            || (state === "ready" && preparedUpdate === true));
}

// A prepared update of NixOS packages and/or Cybex OS, which preparing
// again replaces once the new one is ready.
function preparedUpdate(deployment) {
    const value = deployment || {};
    return value.state === "ready" && value.changeKind === "update"
        && ["upstream", "cybexos", "both", "apps"].includes(value.scope);
}

// Preparing a prepared update again did not finish, so it stays installable.
// The attempt as the review shows it, or null: its own release when a newer
// one is offered, or a packages-only attempt, never an older release's.
function replacement(deployment, newer) {
    const value = deployment || {};
    const attempt = value.replacement;
    if (!preparedUpdate(value) || !attempt || !["failed", "waiting"].includes(attempt.state))
        return null;
    const version = typeof attempt.version === "string" ? attempt.version : "";
    if (newer ? version !== newer : version !== "" && version !== value.availableVersion)
        return null;
    return { state: attempt.state, error: String(attempt.error || ""), version: version,
        scope: ["upstream", "cybexos", "both", "apps"].includes(attempt.scope) ? attempt.scope : value.scope };
}

// The failed request that prepared again; the review reports it instead.
function replacementRequest(deployment) {
    const value = deployment || {};
    const attempt = value.replacement || {};
    return !!attempt.requestId && attempt.requestId === (value.request || {}).id && preparedUpdate(value);
}

// Optional worker telemetry. Old workers and malformed counters retain a
// useful phase label without manufacturing an overall completion percentage.
const PREPARATION_LABELS = { inputs: "Preparing update sources", evaluating: "Preparing the system",
    downloading: "Downloading packages", building: "Building system components", checking: "Checking compatibility",
    "window-manager": "Compiling window manager", "graphics-backend": "Compiling graphics backend",
    "window-decorations": "Compiling window decorations", desktop: "Building the desktop" };

function firmwareProgress(deployment) {
    const percent = (deployment.firmware || {}).percent;
    return deployment.state === "firmware" && Number.isFinite(percent) && percent >= 0 && percent <= 100
        ? percent / 100 : -1;
}

function preparation(deployment) {
    const value = deployment || {};
    const progress = value.progress;
    const count = n => Number.isSafeInteger(n) && n >= 0 ? n : 0;
    const fallback = PREPARATION_LABELS[value.state === "validating" ? "checking"
        : value.state === "discovering" ? "inputs" : "evaluating"];
    if (!progress || progress.schema !== 1 || progress.active !== true || value.state === "validating")
        return { label: fallback, fraction: -1, downloads: null, builds: null };
    const downloads = progress.downloads || {};
    const builds = progress.builds || {};
    const d = { done: count(downloads.doneBytes), expected: count(downloads.expectedBytes), active: count(downloads.active) };
    const b = { done: count(builds.done), expected: count(builds.expected), active: count(builds.active) };
    const components = (Array.isArray(progress.components) || progress.components instanceof Array) ? progress.components : [];
    const component = components.find(id => ["window-manager", "graphics-backend", "window-decorations", "desktop"].includes(id));
    const label = b.active ? PREPARATION_LABELS[component || "building"]
        : d.active ? PREPARATION_LABELS.downloading
        : ["inputs", "evaluating", "building", "downloading"].includes(progress.step) ? PREPARATION_LABELS[progress.step] : fallback;
    const measurable = !b.active && d.active > 0 && downloads.totalKnown === true && d.expected > 0 && d.done <= d.expected;
    return { label: label, fraction: measurable ? d.done / d.expected : -1,
        downloads: d.active || d.done ? d : null, builds: b.active || b.expected || b.done ? b : null };
}

function elapsed(seconds) {
    const value = Number.isFinite(seconds) && seconds >= 0 ? Math.floor(seconds) : 0;
    const pad = n => String(n).padStart(2, "0");
    return value >= 3600 ? Math.floor(value / 3600) + ":" + pad(Math.floor(value / 60) % 60) + ":" + pad(value % 60)
        : Math.floor(value / 60) + ":" + pad(value % 60);
}

function downloadSize(bytes) {
    const value = Number.isFinite(bytes) && bytes >= 0 ? bytes : 0;
    return value >= 1e9 ? (value / 1e9).toFixed(1) + " GB"
        : value >= 1e6 ? (value / 1e6).toFixed(1) + " MB" : Math.round(value / 1000) + " KB";
}

if (typeof module !== "undefined") module.exports = {
    active, pending, statusPollInterval, validSources, validDeployment, channel, packages, scope, scopeLabel, capabilities, firmwareRestart, restartSuggested,
    overviewVisible, indicator, waitingPackages, incompatible, held, quietHold, holdTarget, repoHold, holdCleared, COMPONENTS, component, page, wentBack, personalBuilds, confirmFailed, problem, statusIcon, keptRelease,
    announce, releaseNotes, versionParts, releaseOrder, newerRelease, IDENTITY_ORDER, trialVersions,
    summary, changedPackages, onlySystemFiles, unproven, noteItems, sizeChange, targetKey, autoPrepare, preparedUpdate, replacement, replacementRequest, PREPARATION_LABELS, preparation, firmwareProgress, elapsed, downloadSize
};
