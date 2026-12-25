# App and tool updates, 2026-12-24

What was tried for [Claude Code and Codex in each account](../updates.md#claude-code-and-codex-for-each-account)
and the [Google Chrome and 1Password pins](../updates.md#machine-managed-app-updates).

## The makers' real releases, in a throwaway VM on The Beast

A NixOS test VM with a network, Cybex OS's own module and the user timer's
service, started once by hand. No session variables were set.

| Step | Result |
| --- | --- |
| Shipped copies | Claude Code 2.1.353, Codex 0.179.0 |
| `systemctl --user start cybexos-tools-update` | Claude Code 2.1.358 and Codex 0.180.0 downloaded, verified, tried and switched in 15.6 s |
| `claude --version`, `codex --version` without `NIX_LD` | the new versions, through nix-ld |
| Codex's voice helper, with an empty environment | starts and ends without an error; no microphone was tried |
| Root's `claude --version` | 2.1.353, the shipped copy |
| `claude update`, `codex update` | both refuse |
| Space used | 804 MB with one version of each |
| `cybex update tools --rollback claude` | back to 2.1.353; the next update leaves 2.1.358 out |

The same run in a VM with an IPv6 address that leads nowhere took 158 s:
Python waits 30 s per connection before it tries IPv4. The updater's other checks
do the same.

## Google Chrome and 1Password

`app_pins.py` read both makers' signed lists live: Google Chrome 159.0.8154.112
and 1Password 8.12.50. Nixpkgs had 158.0.8127.107 and 8.12.46. Both pins
built on The Beast through `nix/packages/vendor-apps.nix`, and that Chrome
printed its version. 1Password's `.deb` holds the same files as the `.tar.gz`
Nixpkgs takes, apart from the two install scripts and `install.sh`. The
new 1Password was not started; `browser-1password` ran with Nixpkgs' version.

## Two systems that differ in an app

The same machine built twice, with 1Password at 8.12.46 and at 8.12.50: 2,466 store
paths each, 26 of them different, among them the polkit, D-Bus, AppArmor and
mandb units. `closure.py` found the two equal apart from 1Password in 1.2 s.
The same with Google Chrome 158 to 159, Brave Origin 1.101.67 to 1.101.68 and
Ardia 0.2.52 to 0.2.53 at once.

## Codex's signature

OpenAI signed the archive of all seven stable releases looked at, from 0.165.0
to 0.180.0, each time naming its release workflow and that release's tag. The
0.180.0 file is the test's fixture. `cosign` would have added 141 MB to every
installation, `openssl` adds nothing.

With this check in place the timer's service took the same two real updates in
the same kind of VM, in 22.5 s. Starting an account's copy costs about 2 ms more
than the shipped one, for the check of who can change it.

## Screens

Before and after, in English and Dutch: `app-and-tool-updates-software-update-*`
and `app-and-tool-updates-settings-*` in this folder. The Settings "after"
pictures show the whole Updates group; on a computer that dialog is at most
660 px high and scrolls.

## Not tried

An installed computer, a real update from an earlier release, a signed-in
session of either tool across an update, and an app update that installs itself
through the real staged updater.
