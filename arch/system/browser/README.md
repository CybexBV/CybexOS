# Browser policies and native messaging hosts

The Chromium-family browsers' managed policy (`policies.json`) and the
native messaging hosts for 1Password and Claude Code, as
`nix/modules/applications.nix` declares them. `cybexos-system` installs them
in `/usr/share/cybexos/browser`; the vendor recipes that install Google
Chrome, Brave Origin, 1Password and Claude Code
(`arch/vendor/*.json`, their `files`) put
them where each browser reads them: `/etc/opt/chrome`, `/etc/chromium` and
`/etc/brave`. Ardia reads Chromium's policies and both Chrome's and
Chromium's hosts. `cybexos-system-apply` writes Chromium's policies, puts
Ardia on 1Password's list of browsers
(`/etc/1password/custom_allowed_browsers`), and adds the machine's spell-check language
(`SpellcheckLanguage`) from `machine.json`.
