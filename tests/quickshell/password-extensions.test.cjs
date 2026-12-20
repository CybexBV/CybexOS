const test = require("node:test");
const assert = require("node:assert/strict");
const { load } = require("./shell.cjs");
const { extensionUrl } = load("PasswordExtensions.js");

test("the browser opens the selected manager's official store listing", () => {
    for (const [manager, chromeId, firefoxSlug] of [
        ["onepassword", "aeblfdkhhhdcdjpifhhbdiojplfjncoa", "1password-x-password-manager"],
        ["bitwarden", "nngceckbapebfimnlniiiahkandclblb", "bitwarden-password-manager"],
        ["keepassxc", "oboonakemofpalcgghocfoadofidjkkk", "keepassxc-browser"],
        ["protonpass", "ghmbeldphafepmbegfdlkpapadhbakde", "proton-pass"]
    ]) {
        for (const browser of ["google-chrome", "brave-browser", "chromium-browser", "vivaldi-stable", "ardia"])
            assert.equal(extensionUrl(browser + ".desktop", manager), "https://chromewebstore.google.com/detail/" + chromeId);
        for (const browser of ["firefox", "librewolf"])
            assert.equal(extensionUrl(browser + ".desktop", manager), "https://addons.mozilla.org/firefox/addon/" + firefoxSlug + "/");
    }
});

test("offer only standalone extensions for sandboxed browsers and respect opt-out", () => {
    for (const browser of ["app.zen_browser.zen.desktop", "org.chromium.Chromium.desktop"]) {
        assert.equal(extensionUrl(browser, "keepassxc"), "");
        assert.ok(extensionUrl(browser, "bitwarden"));
    }
    for (const manager of ["none", "", "unknown", "constructor"])
        assert.equal(extensionUrl("firefox.desktop", manager), "");
    assert.equal(extensionUrl("unknown.desktop", "onepassword"), "");
});
