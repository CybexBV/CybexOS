const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir } = require("./shell.cjs");

const repo = path.resolve(__dirname, "../..");
const rules = fs.readFileSync(path.join(repo, "desktop/hypr/looknfeel.lua"), "utf8");

test("window sizes are expressions, never percentage strings Hyprland ignores", () => {
    // Hyprland 0.56 applies `size = "monitor_w*0.6 monitor_h*0.7"` but
    // silently drops `size = { "60%", "70%" }`: the window keeps whatever
    // size its client asked for.
    assert.doesNotMatch(rules, /size\s*=\s*\{\s*"[^"]*%"/);
});

test("Hyprland opens no window of its own and waits on black", () => {
    assert.match(rules, /ecosystem = \{ no_update_news = true, no_donation_nag = true \}/,
        "no \"what's new\" window after an update, no donation window twice a year");
    // Between the boot splash's last frame and the wallpaper.
    assert.match(rules, /misc = \{[^}]*background_color = "rgb\(000000\)"/);
});
