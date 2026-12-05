// What programs the shell starts take from the session rather than from the
// shell (Common/AppEnvironment.qml). Free of Qt APIs so
// app-environment.test.cjs can run it under Node.
//
// quickshell.service gives the shell an empty QT_QPA_PLATFORMTHEME
// (nix/modules/desktop.nix) so its own pickers stay its own. An app started
// from the launcher, the dock or Settings inherits the shell's environment,
// so a Qt app would ignore the desktop's colours and dark mode while the same
// app from a key binding follows them.

// The variables an app gets back from the session.
var SESSION_KEYS = ["QT_QPA_PLATFORMTHEME"];
// A plugin name or a list of them. `systemctl show-environment` quotes any
// other value ($'...'), which is then left as the shell has it.
var PLAIN = /^[A-Za-z0-9_.:+-]*$/;

// `systemctl --user show-environment` output -> the variables to give apps:
// the session's value, or null (unset) where the session has none.
function overridesFrom(text) {
    const found = {};
    for (const line of String(text || "").split("\n")) {
        const equals = line.indexOf("=");
        if (equals > 0 && SESSION_KEYS.indexOf(line.slice(0, equals)) !== -1)
            found[line.slice(0, equals)] = line.slice(equals + 1);
    }
    const overrides = {};
    for (const key of SESSION_KEYS) {
        if (!Object.prototype.hasOwnProperty.call(found, key))
            overrides[key] = null;
        else if (PLAIN.test(found[key]))
            overrides[key] = found[key];
    }
    return overrides;
}

// Quickshell.execDetached()'s context for a command (a list) with `overrides`
// and, over them, `extra`. No environment key at all when both are empty, so
// the command runs exactly as a plain list would.
function context(command, overrides, extra) {
    const environment = Object.assign({}, overrides || {}, extra || {});
    const result = { command: Array.from(command || []) };
    if (Object.keys(environment).length > 0)
        result.environment = environment;
    return result;
}

// The shell runs in quickshell.service, which is kept out of swap
// (nix/modules/desktop.nix). An app it starts goes into a scope of its own in
// app.slice instead, so it swaps like any other program and outlives a shell
// restart. The command stays a list: the sh only passes it on, and starts
// it as before where cybexos-launch is missing (a checkout's test session).
var SCOPED = 'command -v cybexos-launch >/dev/null 2>&1 && exec cybexos-launch -- "$@"; exec "$@"';
function scoped(command) {
    return ["sh", "-c", SCOPED, "cybexos-launch"].concat(Array.from(command || []));
}

var exported = {
    SESSION_KEYS: SESSION_KEYS,
    overridesFrom: overridesFrom,
    context: context,
    scoped: scoped
};

if (typeof module !== "undefined" && module.exports)
    module.exports = exported;
