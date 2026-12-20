// Offer the publisher's store listing in the selected browser. Only the
// browser can install the extension and ask for the profile owner's consent.
var EXTENSIONS = {
    onepassword: ["aeblfdkhhhdcdjpifhhbdiojplfjncoa", "1password-x-password-manager"],
    bitwarden: ["nngceckbapebfimnlniiiahkandclblb", "bitwarden-password-manager"],
    keepassxc: ["oboonakemofpalcgghocfoadofidjkkk", "keepassxc-browser"],
    protonpass: ["ghmbeldphafepmbegfdlkpapadhbakde", "proton-pass"]
};

var CHROMIUM = ["google-chrome.desktop", "brave-browser.desktop", "chromium-browser.desktop",
                "chromium.desktop", "vivaldi-stable.desktop", "vivaldi.desktop", "ardia.desktop"];
var FIREFOX = ["firefox.desktop", "librewolf.desktop"];
var CHROMIUM_FLATPAKS = ["com.google.Chrome.desktop", "com.brave.Browser.desktop",
                         "org.chromium.Chromium.desktop", "com.vivaldi.Vivaldi.desktop"];
var FIREFOX_FLATPAKS = ["app.zen_browser.zen.desktop", "org.mozilla.firefox.desktop",
                        "io.gitlab.librewolf-community.desktop"];

function managerId(desktop) {
    switch (desktop) {
    case "com.onepassword.OnePassword.desktop":
    case "1password.desktop": return "onepassword";
    case "bitwarden.desktop":
    case "com.bitwarden.desktop.desktop": return "bitwarden";
    case "org.keepassxc.KeePassXC.desktop": return "keepassxc";
    case "me.proton.Pass.desktop":
    case "proton-pass.desktop": return "protonpass";
    default: return "";
    }
}

function extensionUrl(browserDesktop, managerId) {
    if (!Object.prototype.hasOwnProperty.call(EXTENSIONS, managerId))
        return "";
    const extension = EXTENSIONS[managerId];
    // KeePassXC-Browser requires a native messaging proxy. Other managers
    // can sign in within the extension even in a sandboxed browser.
    const standalone = managerId !== "keepassxc";
    if (CHROMIUM.includes(browserDesktop) || (standalone && CHROMIUM_FLATPAKS.includes(browserDesktop)))
        return "https://chromewebstore.google.com/detail/" + extension[0];
    if (FIREFOX.includes(browserDesktop) || (standalone && FIREFOX_FLATPAKS.includes(browserDesktop)))
        return "https://addons.mozilla.org/firefox/addon/" + extension[1] + "/";
    return "";
}

if (typeof module !== "undefined") module.exports = { extensionUrl, managerId };
