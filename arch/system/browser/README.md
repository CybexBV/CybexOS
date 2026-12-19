# Browser policies and native messaging hosts

The Chromium-family browsers' managed policy (`policies.json`) and the
native messaging hosts for 1Password and Claude Code, as
`nix/modules/applications.nix` declares them. `cybexos-system` installs them
in `/usr/share/cybexos/browser`; the vendor recipes that install Google
Chrome, Brave Origin, 1Password and Claude Code
(`arch/vendor/*.json`, their `files`) put
them where each browser reads them: `/etc/opt/chrome`, `/etc/chromium` and
`/etc/brave`. `cybexos-system-apply` adds the machine's spell-check language
(`SpellcheckLanguage`) from `machine.json`.
