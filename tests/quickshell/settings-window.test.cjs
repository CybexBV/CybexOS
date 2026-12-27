// Opening the settings window must not race its own map: Hyprland focuses a
// new window as it maps, and a focus-by-title sent alongside the map arrives
// before the window exists ("hl.focus: window not found" in the journal).
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { shellDir } = require("./shell.cjs");

function read(relative) {
    return fs.readFileSync(path.join(shellDir, relative), "utf8");
}

function functionSource(source, name) {
    const match = source.match(new RegExp("^    function " + name + "\\([^]*?^    }", "m"));
    assert.ok(match, `function ${name} not found`);
    return match[0];
}

test("only an already-open settings window is raised by title", () => {
    const source = read("Common/Settings.qml");
    let presented = 0;
    const requested = [];
    const pages = [{ id: "home" }, { id: "appearance" }, { id: "power" }, { id: "bar" },
        { id: "keyboard", tabs: [{ id: "layouts" }, { id: "shortcuts" }] },
        { id: "backup", tabs: [{ id: "backups" }, { id: "recovery" }, { id: "storage" }] }];
    const context = {
        page: "appearance", panelOpen: false, panelScreenName: "", highlightKey: "",
        pages, validPages: pages.map(entry => entry.id),
        legacyPages: { modules: "bar", system: "power", shortcuts: "keyboard", storage: "backup", about: "home" },
        legacyTabs: { shortcuts: "shortcuts", storage: "storage" },
        keyPages: { recoveryPoints: "backup" },
        keyTabs: { recoveryPoints: "recovery" },
        pageTabs: { keyboard: "layouts", backup: "backups" },
        openWidgetSettings() {},
        Popouts: { close() {} },
        Screens: { focused: { name: "DP-1" } },
        pageRequested(id) { requested.push(id); },
        presentPanel() { presented++; }
    };
    context.closePanel = () => { context.panelOpen = false; };
    vm.createContext(context);
    for (const name of ["pageInfo", "tabsOf", "setTab", "resolvePage", "resolveTab", "selectPage", "showPanel",
            "showSetting", "togglePanel"])
        vm.runInContext(functionSource(source, name), context);

    context.showPanel("system", "eDP-1");
    assert.equal(context.page, "power", "the retired System id opens the Power page");
    assert.equal(context.panelOpen, true);
    assert.equal(context.panelScreenName, "eDP-1");
    assert.equal(presented, 0, "a window that is only now mapping cannot be focused by title");

    context.showSetting("appearance", "glassEnabled", "DP-2");
    assert.equal(context.page, "appearance");
    assert.equal(context.highlightKey, "glassEnabled");
    assert.deepEqual(requested, ["power"], "only an explicit page choice returns to the overview");
    assert.equal(context.panelScreenName, "eDP-1", "an open window stays on its screen");
    assert.equal(presented, 1, "an open window is raised");

    // A legacy id that names a moved row lands on the row's new page and tab.
    context.showSetting("system", "recoveryPoints", "");
    assert.equal(context.page, "backup");
    assert.equal(context.pageTabs.backup, "recovery");
    // The 2026-10 merges: old ids open the page that holds them, on their tab.
    context.showPanel("shortcuts", "");
    assert.equal(context.page, "keyboard");
    assert.equal(context.pageTabs.keyboard, "shortcuts");
    context.showPanel("keyboard", "");
    assert.equal(context.pageTabs.keyboard, "layouts", "a page asked for by name opens on its first tab");
    context.showPanel("storage", "");
    assert.deepEqual([context.page, context.pageTabs.backup], ["backup", "storage"]);
    context.showPanel("about", "");
    assert.equal(context.page, "home");
    context.showPanel("modules", "");
    assert.equal(context.page, "bar");
    context.showPanel("nonsense", "");
    assert.equal(context.page, "bar", "an unknown id leaves the page alone");

    context.togglePanel();
    assert.equal(context.panelOpen, false);
    context.togglePanel(undefined, "DP-2");
    assert.equal(context.panelScreenName, "DP-2");
    assert.equal(presented, 8);
});

test("the settings window maps unminimized and raises itself when asked", () => {
    const window = read("SettingsWindow.qml");
    const app = read("AppWindow.qml");
    assert.match(window, /^AppWindow \{/m);
    assert.match(window, /open: Settings\.panelOpen/);
    assert.match(window, /openScreen: Screens\.byName\(Settings\.panelScreenName\) \?\? Screens\.focused/);
    assert.match(window, /function onPresentPanel\(\) \{ window\.present\(\); \}/);
    // The output is chosen while the window is hidden; it maps unminimized.
    assert.match(functionSource(app, "remap"),
        /window\.visible = false;[^]*window\.screen = target;\s*window\.visible = true;\s*window\.minimized = false;/);
    // A window that is there is raised by title; one that is gone maps again.
    assert.match(functionSource(app, "present"),
        /if \(!window\.mapped\) \{\s*window\.remap\(\);\s*return;\s*\}\s*window\.minimized = false;\s*Hyprland\.dispatch\('hl\.dsp\.focus\(\{ window = "title:\^' \+ window\.title \+ '\$" \}\)'\);/);
});
