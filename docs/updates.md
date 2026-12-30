# Updates

The machine owns `/etc/nixos/flake.nix` and `flake.lock`:

```nix
inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
inputs.cybexos.url = "github:CybexBV/CybexOS/EXACT_RELEASE_REVISION";
inputs.cybexos.inputs.nixpkgs.follows = "nixpkgs";
```

Add personal inputs explicitly and make their Nixpkgs follow the same root.
The updater rejects duplicate Nixpkgs universes and unrelated lock changes.
Upstream binaries use `cache.nixos.org`; no extra cache key is implicitly trusted.

## NixOS packages on their own schedule

NixOS moves its `nixos-26.11` channel forward almost every day. Machines take
those packages between Cybex OS releases, on the schedule the person chooses in
**Settings → Bar & Control Center → Updates → Update system packages**, or with
`cybex update packages daily|weekly|release` (owner's decision, 2026-12-24):

- **Every day** (default): the newest packages tested with Cybex OS.
- **Every week**: a week after the last time, and only packages tested a week
  ago or longer.
- **With Cybex OS releases**: only the packages a release was checked with.

A machine never takes the channel head itself. It takes a **tested snapshot**:
a channel release that a workflow tried with the Cybex OS releases machines
run, a few times a day ([how](releasing.md#nixos-package-snapshots)). What
passed is in one list, `cybexos/snapshots/nixpkgs.json` on
`download.cybex.net`, signed with a key of its own (`nixpkgs-snapshots-1`)
that can sign nothing else. `lifecycle/cybexos/snapshots.py` takes a snapshot only when

- the list's signature holds, it is no older than one read before, and it
  hasn't expired: each list counts for a week and every run renews it;
- it was tested with the exact Cybex OS version the machine will run;
- it is on the machine's own NixOS branch, and newer than what the machine and
  that release have: packages never move back;
- NixOS itself names that revision as that channel release
  (`releases.nixos.org`), and its content and date are what GitHub gives for
  that revision. So the list's key alone can bring in no other code, and nothing older;
- it wasn't withdrawn, didn't fail on this machine in the last week, and works
  with the machine's hardware: a snapshot can be listed as tested without
  NVIDIA, whose driver often needs weeks for a new kernel series (Linux 7.4,
  December 2026). Machines with that driver wait for the next one.

When the list can't be read, the machine still offers what its release pins.
Without anything newer there it says that the status is unknown, never that it
is up to date.

A snapshot gets fewer checks than a release, so the machine checks more itself:

- Everything must come [prebuilt](#prebuilt-packages-only), as always. Nix's
  answer to that question must be one the updater fully understands.
- An update that changes what the next login starts (Hyprland, Quickshell,
  Mesa, Qt, the login screen, PipeWire, the portal), and not only the kernel or
  the early-boot image, gets a trial boot. If it fails, the previous version returns.
- After installing, and after that boot, sound, the desktop portal, the
  administrator prompt and the keyring of an automatic login must still work
  if they worked before (`health.PROBES`).
- When preparing it fails, the packages the release was checked with are tried
  next, then the release alone, but never over an update that is already
  prepared. The failed snapshot isn't tried again for a week; the next one is.
  The same goes for one the person went back from, until
  `cybex update retry-failed`.
- Right before installing, the list must still vouch for the snapshot: one
  withdrawn since, or gone from the list, is prepared again. Without a
  connection, a list read in the last three days will do.

Preparing stays automatic and installing stays the person's click. A prepared
update that still waits after a day is brought up to date.

### Packages that change nothing here

Most package sets NixOS publishes change nothing on a given computer except
NixOS's own version number and manual. Those are no update (owner's decision,
2026-12-30). Once such a set is built, the updater compares the whole content
of the running and the new system (`closure.only_nixos`). When only NixOS's
version, date and manual differ, nothing is prepared:

- The computer is up to date, and `cybex update check` adds that the newest
  packages change nothing on it (`unchanged` in its JSON). NixOS's version
  number stays behind until the next update that does something.
- `/var/lib/cybexos/unchanged-packages.json` remembers the set for this
  system and release. A newer set, another system (after installing an app, for
  example) or a new Cybex OS release tries again.
- Anything else still arrives: a new version, a package built again at the
  same version, a changed setting or service of NixOS itself, waiting device
  firmware, or two systems that can't be compared.
- With automatic preparation on, the menu bar, Control Center, Home and the
  Updates tab's dot don't point at new NixOS packages alone before preparing them has shown
  that they change something. After half an hour without an answer, as on a metered
  connection, they do.

Before, such a set was [an update to install](measurements/skip-empty-updates-2026-12-30/before.png).
Now the page says that the computer is [up to date](measurements/skip-empty-updates-2026-12-30/after.png).
These use example updates in isolated desktop sessions.

### What a release pins

Each Cybex OS release also pins one Nixpkgs revision: the one in its own
`flake.lock`, which its full check built and checked for uncached packages
(`nixos.yml`, `scripts/check-prebuilt`). `/etc/cybexos/release.json` names it
(`"nixpkgs"`). It is what a fresh installation starts with, what a machine
takes without a newer snapshot, and all it takes with the schedule **With Cybex
OS releases**.

- A Cybex OS update (`both`) moves Nixpkgs to the newest snapshot tested with
  the new release, or else to the revision that release pins.
  Prepared alone (`cybexos`, the fallback below), the release keeps the
  machine's Nixpkgs.
- NixOS packages alone (`upstream`) move to the newest snapshot tested with the
  installed release, or to that release's revision when that is newer than the
  machine's (after a release was installed alone).
- `cybex update check` reports NixOS packages as available only when there is
  such a snapshot or revision for the release it would install (or the
  installed one); `snapshot` and `testedAt` name the snapshot. The
  available release's Nixpkgs pin comes directly from the signed channel
  manifest on `download.cybex.net` with no extra requests (falling back to
  reading `flake.lock` from the immutable source archive on `download.cybex.net`
  if omitted, `Engine.release_pin`).
- A release on a later NixOS branch (from nixos-unstable to nixos-26.11, or
  from 26.11 to 27.05) also rewrites the literal `nixpkgs.url` in the machine
  flake, so the lock stays what the flake declares. Branches only move
  forward: nixos-unstable, then each stable branch in release order
  (`inputs.branch_order`). A release on an earlier branch leaves the machine's
  Nixpkgs where it is. Stable branches before 26.11 are refused.
- A machine whose Nixpkgs is newer than a release's (moved by an updater
  before 1.0.32, or by hand) keeps its own until a release pins a newer one.

The first step still goes the old way. An updater before 1.0.32 installs
1.0.32 with the channel head of that day, so that update can still meet a
package NixOS hasn't built. Updaters from 1.0.27 fall back to the release
alone only when packages are missing, not when a build fails; 1.0.25 and
1.0.26 (stable until 1.0.32) don't fall back at all. So run `cybex update
stage cybexos` once to prepare the release on its own, on the packages the
computer already has, and install it from **Software → Updates**. That path was
checked on 2026-11-24: a VM installed from the v1.0.25 ISO, on stable,
prepared 1.0.32 alone this way and started it with a healthy desktop
(the full check's upgrade job, run `from=v1.0.25`). From then on the installed
updater takes only release revisions. A machine that got ahead of the pinned
revision that way stays on its own Nixpkgs until a release passes it, which
is why 1.0.32 pins the channel head of the day it was checked.

Each release moves its pin to the newest snapshot that works on every machine
([releasing](releasing.md#nixos-package-snapshots)).

The installer and every installed hardware profile default to
`linuxPackages_latest` from that same Nixpkgs input (nixos-26.11). Upstream staging
therefore advances the kernel with Nixpkgs, without a separate kernel input or
a hardware-specific series pin. Personal `boot.kernelPackages` declarations
remain machine-owned. The narrow Linux 7.3 ZFS backport in
`nix/kernel-packages.nix` keeps the installation medium's filesystem support
enabled until Nixpkgs supplies a compatible ZFS release; unsupported future
kernel/module combinations still fail their normal compatibility checks. The
medium goes without ZFS while no release supports its kernel (Linux 7.4 with ZFS 2.4.5).
NVIDIA drivers come from that kernel package set's own Nixpkgs driver
packages: the open modules follow NVIDIA's `stable` driver branch (595 for
Linux 7.3), and the supported 580 closed branch remains independently selected.

Hyprland, hypridle and their libraries come from Nixpkgs unchanged; there is
no compatibility overlay. They advance with the release's Nixpkgs.

## Machine-managed app updates

Some applications come from upstream releases outside Nixpkgs: **Files**
(Folio), **Omasnap**, **Omawrite**, **Brave Origin** and **Ardia** (Stable or
Nightly). **Google Chrome** and **1Password** are Nixpkgs' own packages, which
follow their makers days or weeks later. Each installed computer can check those upstream releases itself
(`lifecycle/cybexos/app_pins.py`) and record newer verified versions in
`/etc/nixos/app-pins.json` (`cybexos.apps.pins`) without waiting for a Cybex OS
release:

- Only apps installed on that computer (`/etc/cybexos/software.json`) are
  checked.
- GitHub-hosted apps use `github.com`'s `/releases/latest` redirect, `git
  ls-remote` and direct release checksum files rather than `api.github.com`,
  so they never consume the shared anonymous GitHub API rate limit.
- Brave Origin and Ardia verify their release archive against the
  vendor's published SHA-256 checksum file over HTTPS. Ardia Nightly finds its
  versions in the feed Ardia's own updater reads, and takes a stable release
  when that is newer than the last nightly.
  Folio, Omasnap and Omawrite resolve their release tag to an immutable commit
  tarball prefetched into the Nix store. Their makers publish no checksum or
  signature, so the hash is this computer's own, of what it downloaded.
- Google Chrome (stable) and 1Password (stable) come from their makers' own
  APT repositories: the pinned [signing key](#signing-keys) signs the
  `InRelease` list, which names the package index by SHA-256, which names the
  `.deb` by SHA-256. Neither list says how long it is valid, so a replay is
  recognised by its date: one older than a list an update already used is
  refused, and so is one older than 30 days (Google signs again about
  daily) or 180 days (1Password signs only with a release). The newest date
  is kept once for the machine (`/var/lib/cybexos/signed-lists.json`). Only the updater
  that installs writes it, under a lock; the desktop's checks read it.
- The pin replaces only the download inside Nixpkgs' `google-chrome` and
  `_1password-gui` (`nix/packages/vendor-apps.nix`). Cybex OS's wrappers,
  policies and native messaging stay around them, and nothing compiles. When a
  new version no longer fits Nixpkgs' package, that app alone stays where it
  is. Only the copy Cybex OS installs follows its pin: `software.json` marks it
  (`pin`), and a personal module's own `pkgs.google-chrome` stays Nixpkgs'.
- Background preparation (`cybexos-update-auto.service`) prepares app updates
  automatically (combined with any Cybex OS or NixOS update, or on their own as
  scope `apps`). An apps-only preparation leaves device firmware for a
  separate review. It can reuse the last two minutes of version lookups
  from background discovery. Checksums and signatures are verified afresh.
- Staging builds candidate pins with per-app fallback: if an upstream release
  breaks a patch or build, only that app stays at its previous working version
  and is skipped until a newer upstream version or Cybex OS release arrives. An
  app whose download fails is left out too, and tried again. What one maker
  publishes, however malformed, never stops the other apps or the system. A
  pin never downgrades an app below the Cybex OS release's built-in version.
- Claude Code and Codex are no longer among them
  ([below](#claude-code-and-codex-for-each-account)). Pins a machine still
  declares for them do nothing, and the next prepared update drops them.

`cybex update check` checks NixOS packages, Cybex OS and managed apps
separately. An
unreachable source is unknown/unavailable, never reported current. Nixpkgs
checks identify the release's revision; preview builds expose the actual
package closure changes.
The menubar shows one icon only when a source has confirmed an available
update. There are no source counts, zero badges or success/error icons.

### Signing keys

Each key is read from its maker's site and must have the pinned primary
fingerprint; signing subkeys may change under it. Read and compared on
2026-12-24. That day each key also verified its maker's current list or manifest.
Codex has no such key: its archives carry a [Sigstore](#codexs-signature)
signature.

| App | Key | Primary fingerprint | Compared with |
| --- | --- | --- | --- |
| Google Chrome | `dl.google.com/linux/linux_signing_key.pub` | `EB4C 1BFD 4F04 2F6D DDCC EC91 7721 F63B D38B 4796` | `arch/vendor/google-chrome.json` and the Fedora prototype's saved key (same file) |
| 1Password | `downloads.1password.com/linux/keys/1password.asc` | `3FEF 9748 469A DBE1 5DA7 CA80 AC2D 6274 2012 EA22` | `arch/vendor/1password.json` and the Fedora prototype's saved key (same file) |
| Claude Code | `downloads.claude.ai/keys/claude-code.asc` | `31DD DE24 DDFA B679 F42D 7BD2 BAA9 29FF 1A7E CACE` | `arch/vendor/claude-code.json` |

## Claude Code and Codex for each account

John decided on 2026-12-24 that these two tools update beside the staged system
update, on the NixOS base, because their makers release almost daily and an
update must not cost a rebuild, a password, a boot entry or a restart. It is
the only such path; everything else in the system still goes through staging.

Every release ships a pinned copy of both, so they work offline and in a new
account. `claude` and `codex` are small launchers
(`nix/packages/agent-tools`). They start this account's own copy when it is
complete, belongs to this account and is newer than the release's, and
otherwise the release's. The copy counts only when no other account can change it:
every file of it, every folder above it up to the root folder, and the way
there past any links must be this account's or root's, and writable by nobody
else. A relative `HOME` or XDG folder never counts, so a project can't
bring its own. That costs about 2 ms per start. Terminals, Ask Cybex, dictation, notes, Claude in
Chrome and T3 Code all start these commands. Root always gets the release's
copy. Both copies run in the same environment, with the makers' own updaters
off.

`cybex update tools` (`lifecycle/cybexos/tools.py`) keeps the account's copies
in `${XDG_DATA_HOME:-~/.local/share}/cybexos/tools/NAME/`:

1. Look up the latest release: Anthropic's `latest`, or GitHub's
   `/releases/latest` redirect for Codex. No GitHub API.
2. Verify it: Anthropic's key on both manifests, with the size and SHA-256 of
   the download and of the unpacked program; for Codex OpenAI's published
   SHA-256 list and [its signature](#codexs-signature).
3. Download at most the published size. A redirect outside the trusted hosts
   is refused before it is followed, and its body is never read.
4. Unpack plain files into a new folder. Codex's package stays whole.
5. Run `--version` in an empty home and environment. The makers' programs start through
   [nix-ld](software-and-defaults.md), as from any user service.
6. Switch in one step, by replacing the file `current`.

An older release never replaces a newer one. The version before is kept, and
older ones go once no process runs them. That is up to about 1.7 GB for an
account with both tools, which home backups leave out. Files the updater did not make are
never touched: it stops and says so. A failure leaves the working version in
place. It is recorded, shown by `cybex update tools --check`, `cybex doctor --json` and
`cybex report`, and never notified. The timer tries a release that failed its
check again after a day, and an interrupted download at its next run.

```sh
cybex update tools                      # update now
cybex update tools --check              # only look
cybex update tools --rollback codex     # back one version; that one is never taken again
cybex update automatic tools on|off     # this account's choice, on by default
```

`cybexos-tools-update.timer` runs in each person's user manager: within six minutes of
sign-in and then about every two hours. It skips metered connections. `cybex
update` updates the tools too, and `cybex update check` lists them. Sessions
that are open keep their version. The choice lives in
`~/.config/cybexos/tools.json` and needs no password. The machine-wide choice
from before (`"tools"` in `update-automatic.json`) no longer counts: its "off"
was the default, written along with every other choice there.

Without nix-ld (`programs.nix-ld.enable = false`) there are no account copies.

What was tried: [measurements](measurements/app-and-tool-updates-2026-12-24.md).

### Codex's signature

OpenAI's checksum list and the archive come from the same GitHub release, so
whoever could replace one could replace both. OpenAI also signs each stable
archive with [Sigstore](https://www.sigstore.dev): GitHub vouches for the
workflow that runs, and Sigstore's public log for the time. The `.sigstore`
file beside the archive holds the whole proof, and
`lifecycle/cybexos/sigstore.py` checks it offline with the `openssl` the
updater already has: the log's signature, the certificate up to Sigstore's
pinned authority and valid at that moment, the signature of this very SHA-256,
and that the signer is exactly
`openai/codex/.github/workflows/rust-release.yml` at the tag `rust-vVERSION`.
`scripts/vendor-pins` asks the same of the copy a release ships.

What this does not cover: the certificate's entry in Sigstore's separate
certificate log is not checked, and somebody who could push a release tag to OpenAI's
repository could also get a signature. When Sigstore changes its keys, or
OpenAI the form of the file, Codex stays at its version until a Cybex OS
release knows the new ones; the shipped copy keeps coming with releases.

## Software Update

Open **Software → Updates** to check, prepare and install updates. The menubar
indicator, Control Center's **Review** button, the launcher's **Updates**
action and `cybexos-software-update` (`cybexos-runtime ipc updates open`)
all take you to this tab in the same window. Searching for “software update”
still works. You can switch tabs or close the window while the worker runs.

**Check again** refreshes system sources and this account's Flathub apps.
The dot on the tab indicates that something needs attention. A prepared
system update stays visible even if the app catalogue or a source fails.
A newer release has its own notice until its replacement is ready.
**Update** on a Flathub row and **Update all** in that section only change
this account's Flathub apps. They never install a prepared system change.

See the [old window](measurements/software-updates-2026-12-30/before-window.png)
and [old tab](measurements/software-updates-2026-12-30/before-tab.png),
then the combined tab in [dark](measurements/software-updates-2026-12-30/after-dark.png)
and [light](measurements/software-updates-2026-12-30/after-light.png) mode
and the [review](measurements/software-updates-2026-12-30/after-review.png).
These captures use example updates in isolated desktop sessions.

### Review and install

**Prepare update** downloads and builds a candidate. The tab shows the
worker's current step, measured progress when available and device instructions
for firmware. The ready summary names the version that will actually install.
It shows the net change in disk use and whether to restart or shut down.

Below the summary the page lists everything that changes, old version to
new: the system's components, the apps, the programs without a window and
every other package. The first 12 other packages show; **Show all** opens
the rest. Pieces of one package at the same versions (`docker-runc` of
`docker`, Qt's modules) are one row. Packages rebuilt at the same version
have no newer version to show, so the page only counts them: a fix in a
library reaches its users this way. Nixpkgs does not label security fixes.

When only files and settings of the system itself change, the summary says
**No package gets a new version**. A package set in which nothing changes
[isn't offered](#packages-that-change-nothing-here).

The worker groups changes as `highlights` in `cybex update status`:
`components` (versions from `/etc/cybexos/components.json`), `apps` (names and
icons from desktop entries), `tools`, `packages` and `rebuilt`, the number of
same-version rebuilds (`null` when the two systems could not be compared). A
system without the manifest still has a review. `cybex update` prints the
same groups.

See the page [before](measurements/update-contents-2026-12-30/before.png) and
after, in [dark](measurements/update-contents-2026-12-30/after-dark.png) and
[light](measurements/update-contents-2026-12-30/after-light.png) mode. These
use example updates in isolated desktop sessions.
**What's new** includes the release notes for skipped versions
(see [combined updates](#combined-updates)).

The three dots open **Technical details** with the sources, full closure
diff, build log and option to discard. Discarding a
prepared change requires confirmation and leaves the running system and
logs intact. A failed, interrupted or rolled-back update can be dismissed
unless recovery still needs attention.

**Install update** opens the review. Choose **Later** to keep the update
ready. Confirming asks for authorization and sends the transaction and
review token for exactly those changes. A different deployment closes
the review. Edits to the personal configuration require a fresh preparation.
Restart, shutdown and returning to the previous version each ask first.

### History and settings

The history button shows system changes and Flathub updates made through
Software in this session. Opening a system entry shows its build log. The
readers use `cybex update history --json` and `cybex update log ID` with
the same access checks as the command line. The sheet releases its copy
of the log on close. The gear opens automatic update choices and the
NixOS package schedule. The release channel stays in Settings.

If activation or restoration restarts `quickshell.service`, the replacement
shell reopens the Updates tab and follows the worker. Only the visible tab
sets `$XDG_RUNTIME_DIR/cybexos-software-update-open`. Leaving it clears
the marker, and a new compositor session ignores the old one.
Control Center keeps pending deployments and failures reachable even
when there is no update indicator.

### What's new after an update

When a confirmed update, kept by the person or by automatic confirmation,
moved Cybex OS to a new version, the up-to-date page reads **You're on Cybex OS
VERSION**, and **What's new** opens a page in the same
window with that release's notes and its important changes (component
versions, old to new).
**Back** or Escape returns. Notes render as Markdown without images or raw
HTML, so the page fetches nothing; only web links open, in the browser.

The data is the worker's completed record: after confirmation, `cybex update
status` still carries the reviewed transaction's `scope`, `installedVersion`,
`availableVersion`, `notes` and `highlights` until the next preparation
replaces them, so no other state is kept. Only a `cybexos` or `both` scope
counts, because those set both versions afresh. An update of NixOS packages
alone keeps the installed Cybex OS version and shows the ordinary up-to-date
page.

Each kept release is announced once per person. With the Updates tab closed,
one notification, **Cybex OS VERSION is ready** (*See what's new.*), takes the
place of **Update complete**, and its action opens What's New. With the tab
open, the page itself is the announcement. The announced version is
remembered in `$XDG_STATE_HOME/cybexos/software-update.json`, so neither a
shell restart nor a new login repeats it.

## Automatic preparation and confirmation

The machine stores three choices in `/var/lib/cybexos/update-automatic.json`.
Preparation and restart confirmation default to on. Installing app updates
automatically requires a separate opt-in. An unreadable file turns all three off.

```sh
cybex update automatic prepare on|off   # download and prepare in the background
cybex update automatic apps on|off      # install verified app updates that need no restart
cybex update automatic confirm on|off   # keep a trial boot that passes its checks
cybex update channel stable|beta        # which Cybex OS releases to follow
```

Each change asks for administrator authorization. **Software → Updates → Update settings**
and **Settings → Bar & Control Center → Updates** offer all three. `cybex update status` reports them as `automatic`,
with this account's own choice for Claude Code and Codex as `tools`.

**Install app updates automatically** works while background
preparation is on. Only upgrades of pinned apps qualify whose makers vouch for
the download with a signature or a published checksum. Files, Omasnap and
Omawrite always wait for a click; when both kinds are available, the others
are prepared and installed first. They also go before new NixOS packages or a
Cybex OS release, once for each set of versions, so that they never wait for
that review. The supervised worker checks the built package changes
against the verified [pins](#machine-managed-app-updates), and then compares the
two built systems themselves (`lifecycle/cybexos/closure.py`). One new version renames
many store paths, among them units that only mention the app, so every changed
path is compared by its content, with each path it mentions replaced by that
one's own identity. Units, `/etc`, commands, polkit actions and everything
else must come out the same. A new dependency, or anything the comparison can't read,
waits for review, and the build log says why.
Other packages, pending personal edits, changes outside the pins, session
restarts, boot changes, replacements of existing previews and authorized
retries all wait for review. A manual preparation always waits too.
The worker uses the same activation, health checks and recovery as a manual
install. Open apps keep running. Open them again to use the update.

After a rollback, discovery pauses the same set of app versions on the same
system and configuration, even after the message is dismissed. A changed
target is checked normally. The existing failed-system check still applies.
Use `cybex update log ID` to investigate. The private log includes desktop
check diagnostics. A missing temporary notification icon handled by the
shell's monogram fallback no longer counts as a broken desktop asset.

**Background preparation** is `cybexos-update-auto.service`, started by its
timer (15 minutes after boot, then every 6 hours, randomized) and by the
desktop when a check finds a new update. The desktop waits ten minutes after
sign-in unless the person checks explicitly. The unit runs only on AC power
(`ConditionACPower`) and skips metered or likely metered NetworkManager
connections. It submits an ordinary supervised `stage` request only when the
updater is idle or done and an update is available. It prepares each target
(personal configuration digest plus available source identities) once:
discarded or installed targets are not prepared again, and a failure of its own
is retried for a new target or after a day. A prepared update that a newer
set would supersede is prepared again ([combined updates](#combined-updates)).
Other ready, stale, restarting, recovering and failed changes belong to the
person, so it leaves them alone. The app policy above is the only permission
to install in the background.

### Combined updates

Updates arrive together, not one restart each. Discovery offers only the
channel's newest Cybex OS release, and one preparation combines it with the
newest NixOS packages tested with it and available device firmware. A machine on 1.0.18
with 1.0.19, 1.0.20 and 1.0.21 published installs 1.0.21 once.

Its notes cover every release it includes. `cybex update check` and the
prepared update carry `releases`, newest first, and `notes`, which are then
the newest release's own notes, a line naming the releases it also includes,
and each skipped release's notes under **From Cybex OS VERSION**, the shape
`release/promote` gives stable notes. The oldest sections are left out when
the whole would exceed 100,000 characters. A single release keeps its notes
unchanged.

A prepared update waiting for review is prepared again when something newer
would replace it: at once for a newer Cybex OS release, for newer NixOS
packages alone once it is a day old, and for newer apps alone once it is three
days old.
A preview background preparation made takes in every available source. One
the person prepared keeps its sources: an update of NixOS packages alone is
not given a release they left out. Personal Software, configuration and
cleanup previews, and firmware-only updates, are never prepared again.

The prepared update stays installable until the new one has built and passed
its checks; only then does it replace it. While the new one prepares, Software
Update shows its progress (one request runs at a time). When it does not
finish, the status returns to the prepared update with a `replacement` record
(`scope`, `version`, `state` `failed` or `waiting`, `error`, `notPrebuilt`,
`requestId`), the request still fails with its error, and the review's
**Cybex OS VERSION is available** card says why and that the update below can
be installed now. Its **Prepare again** is a secondary button: the heading
names the prepared version and **Install update** stays the one primary. Background preparation tries the same newer set again after
a day, or straight away when the set changes. A worker killed mid-way is
reported as interrupted, as any preparation is; prepare again.

**Automatic confirmation** is `cybexos-update-confirm.service`. Twenty seconds
after the signed-in shell sees a trial boot awaiting login, it starts the unit,
which submits the same `confirm` request as **Confirm this boot** did. Health
checks still decide: the system services, Hyprland, exactly one managed
Quickshell and its journal must pass. If confirmation fails, or the policy is
off, the app asks the person to keep the version or go back to the previous
one. Restarting without keeping it returns to the previous generation, as
before. A notification reports a completed update; a new Cybex OS release is
announced with its What's New instead.

Both units take no input. They read the policy and the updater's own state as
root. A polkit rule lets an active local session of a `wheel` member start
exactly these two units without a password. Manual installation, rollback
and policy changes require authorization.

The same steps asked by hand ask no password either, so Software asks
once per update: to install it. **Prepare update** (`cybex update stage
upstream|cybexos|both|apps|firmware`), **Keep this version** (`cybex update
confirm`) and discarding a preview or dismissing a finished failure (`cybex
update discard ID`) run a helper of their own, `cybexos-update-routine`. It
accepts only those requests and queues them as `cybexos-request` would; none
of them changes the running system. Its polkit action
(`org.cybexos.update-routine`) asks no password in an active local session of
a `wheel` member; anyone else authenticates as administrator. Installing
(`apply`), restoring (`rollback`, `retry-failed`), preparing a configuration
change (`stage local`), and channel and automatic policy changes stay behind
`cybexos-request` and ask every time. Each of its jobs has a polkit action of
its own (`org.cybexos.request.apply`, `.rollback`, `.software` and so on,
chosen by the helper's first argument), so the password box says what happens
instead of the command line. All of them ask an administrator's password, at
the computer or over SSH, as pkexec's own action does.

Reading is the same: `cybex update history` and `cybex update log ID` run a
helper of their own, `cybexos-update-records`, which only lists deployments and
prints one build log. Its polkit action (`org.cybexos.update-records`) asks no
password in an active local session of a `wheel` member, so Ask Cybex can look into
an update problem without a prompt per command; anyone else authenticates as
administrator. Build logs can hold private module diagnostics: they reach only
that administrator, never world-readable status.

A missing/untrusted Cybex OS channel does not prevent selecting a confirmed
NixOS package update. Unavailable sources are explained and excluded from the
selected scope. Flathub apps update separately, right away, from Software's
Updates tab ([Flathub](software-and-defaults.md#flathub)); the system review
covers the NixOS generation and Cybex OS source.

Before the first Cybex OS release is published on a machine's channel, an empty
release listing is neutral: the unpublished source is hidden and contributes no
error. NixOS packages the installed release pins remain selected and can be
prepared and installed on their own. An unavailable release repository, an invalid listing,
a tag that does not name an exact commit, a downgrade and a release whose own
`VERSION` or compatibility declaration does not fit remain errors
([releases](releasing.md)).

When the available release's Nixpkgs revision can't be read (GitHub
unreachable or rate limited, or a `flake.lock` that names no valid revision),
`upstream.state` is `unreachable` and says the NixOS package status is unknown;
the release itself is still offered. Discovery creates no deployment or
transaction log, does not retry automatically and needs no account or token.
The desktop's own checks reuse GitHub's answers from the last 3 hours, because
every computer on the same internet connection shares GitHub's 60 requests an
hour; a check you ask for asks again
([what a machine checks](releasing.md#what-an-installed-machine-checks)).

Device firmware is included in **Software → Updates**. Checks
you ask for refresh fwupd's signed metadata, while cached checks reuse its
cached metadata; a firmware-only update uses the same
**Prepare update → Install update** actions when the OS sources are current.
The ready page lists each device and its old/new firmware versions. Preparation
never flashes hardware. The reviewed device releases are bound to the review
token, and installation rejects changed versions instead of silently adding
new releases. A failed firmware check remains unknown, rather than up to date;
it does not block a separately available OS update.

The supervised worker installs firmware after successful OS activation, or on
its own when only firmware is available. Closing the app or restarting the
shell leaves the worker running. Software displays device progress,
unplug/replug instructions, failures and the need for a restart or full
shutdown. Keep external power connected. Firmware changes are outside the Nix
transaction and are not reverted by a generation rollback. A device failure
does not roll back a successfully activated OS. Reboots and shutdowns remain
explicit. The optional terminal CLI is `cybexos-firmware-update interactive`;
the desktop has no separate firmware button or terminal launch.

`cybex update stage upstream|cybexos|both|local|firmware` pins and checks a
selected release before evaluation, snapshots the entire personal configuration and
updates only the chosen inputs. Cybex OS-only updates include its source-declared
vendor dependency graph while preserving root upstream/personal inputs. They
never select code from a moving branch. A failed combined preview normally
prepares the release alone at once. NixOS packages alone (`cybex update stage
upstream`) are only those tested with the installed release; packages a newer
release brings come only with it, so Software offers them only together
and the CLI refuses them alone. `cybex update stage firmware` is the exception: it
prepares device firmware alone from fwupd's cached metadata, changes no
configuration, builds nothing, and stages the reviewed devices and versions
for `cybex update apply`, as Software's firmware-only update
does.

Every stage/apply/discard/rollback/confirm request returns `accepted`, a
`requestId` and its `cybexos-update@ID.service` unit. Acceptance means the request
was queued. `cybex update request ID` returns its durable queued/running/done/
failed result. `cybex update status` includes that result separately from the
current deployment, so preflight errors cannot disappear on the next poll or
shell reload. The reader detects a dead preparation worker as interrupted;
interrupted activation/recovery requires restoration. An unknown worker status
blocks duplicate requests until it can be checked. Authentication cancellation
and helper startup/timeout errors are visible in the review.

`cybex update status` returns the structured `packageChanges`, `highlights`,
full built diff, transaction, review token and `automatic` policy.
`cybex update discard ID` clears an unapplied ready or stale preview, or
dismisses a finished failure; it cannot discard a pending generation or
recovery that needs attention. Its log stays; storage cleanup releases its
downloads and build three days later, like those of a failed, superseded or
interrupted preview ([cleanup](recovery.md)).
`cybex update apply ID TOKEN` runs under a supervised systemd worker and rejects
stale review tokens or intervening personal edits. No widget/module is removed
to make evaluation or runtime checks pass. Actual build progress is phase-based;
private transaction logs hold build diagnostics in full, while the updater
keeps only the last mebibyte of a command's output in memory. After a deliberate reboot and
authenticated desktop login, `cybex update confirm` validates system services,
Hyprland, exactly one managed Quickshell and its current journal.
The app distinguishes **Restart to finish** (before the trial boot) from
finishing after signing in. It never requests a second restart for
confirmation. **Go back to the previous version** and **Try restoring
again** remain explicit when confirmation fails or recovery needs attention.
The question after the restart names both versions beside its buttons (**This
version** and **Previous version**: the Cybex OS release, else the NixOS build,
else the kernel, from `UpdatesHelpers.trialVersions`) and asks you to try what
you use every day before keeping it. Buttons and labels are in sentence case.

Before it changes anything, the updater makes the running system the boot
default. Only the updater and `nixos-rebuild switch` give a system its boot
entry; one started with `nixos-rebuild test` has none, so the updater adds it
first (`select_running`).

A failed deployment is quarantined by complete system identity. An update that
stopped before its own system started is not: nothing is known against it, the
status says `failed` with `notStarted`, and it can be prepared again. Preparing
a quarantined system is refused with what went wrong the last time (`wentBack`
in the status); the app then offers **Allow once more**. Inspect the
cause before using that, or `cybex update retry-failed ID`, to explicitly allow another
preview of it. Retry permission covers prior failures of that exact system and
is consumed only after a successful preview. Recovery is separate from
normal updates; a channel
cannot use a lower semantic version as a normal update.

Cybex OS follows the stable NixOS 26.11 branch since the move from
nixos-unstable ([the move](nixos-26.11-move.md)), and then each new stable release. A release that moves the branch
names it in its pinned `flake.lock` and is qualified like an ISO release.
A release's `release/compatibility.json` lists the branches it supports
(`"nixos": ["unstable", "26.11"]`), not versions. The updater compares that list with
the branch in the machine's own `flake.lock` (`Engine.installed_branch`), not
with its release's: a release prepared alone keeps the machine's Nixpkgs, also
across a branch move. `/etc/cybexos/release.json` names only the release's
pinned Nixpkgs (`"nixpkgs"`, with its branch). Never change
`system.stateVersion` as part of a routine update. On a stable branch the
updater moves `machine.nix`'s value with it, only when the system stays
exactly the same ([the 26.11 move](nixos-26.11-move.md#systemstateversion)).

A machine leaves nixos-unstable for a stable branch only from a revision that
branch contains: one dated no later than where the branch left unstable
(`inputs.BRANCH_OFF`; nixos-26.11 at `8d7adf10`, 2026-11-24). A later one can
hold newer packages than the branch, and packages never go back, so such a
machine keeps nixos-unstable and gets the release alone; `cybex update check`
says why. A branch the updater has no branch-off for is treated the same until
a release that records it is installed.

## Prebuilt packages only

Every Nixpkgs package comes prebuilt from the configured cache
(`cache.nixos.org`). Before it builds a candidate, preparation of a NixOS
package update, a Cybex OS update or a Software change dry-runs the complete
system against this computer's store and caches
(`lifecycle/cybexos/prebuilt.py`). If anything beyond the expected builds below
would compile, it stops before building: the status is `failed`, its phase
"Waiting for NixOS to finish building this change", `notPrebuilt` names the
packages, and nothing changes. The cache now and then says "not found" once for
a package it has held for hours (three times in one check on 2026-12-25), so
preparation asks twice more, 10 and 30 seconds later, before it stops.
`scripts/check-prebuilt` does the same.

The check can't foresee every failure: Cybex OS's own packages build here and
may not build against a new Nixpkgs yet (Voxtype on 2026-11-10), and
configuration is never cached. When the system build itself fails in an
update that moves Nixpkgs, the update waits the same way: phase "Waiting for a
fix to the new NixOS packages", `notPrebuilt` names the packages whose own
builds failed, and nothing changes. The derivations that failed are kept in
`/var/lib/cybexos/failed-builds.json`, so background preparation doesn't
compile the same failure again; a week later, or once Nixpkgs or Cybex OS
changes them, it builds them again. Preparing again by hand always builds
them (the cause may have been a full disk), and the release alone and
Software changes never wait for them. A download that fails (a
fixed-output derivation) is not kept: the network may be the cause.

Nothing that goes wrong with new NixOS packages keeps a published Cybex OS
release back. When a combined update (`both`) fails for any reason, whether
packages NixOS hasn't built, a Nixpkgs that needs a newer Cybex OS, a package
that fails to build, a personal module the new Nixpkgs breaks or a fault in
the check itself, the same request prepares the newer release alone on the
packages this computer already runs (`stage_update` in
`lifecycle/cybexos/cli.py`). The release's own updater then judges the next
NixOS package update, so a fix to the updater always arrives. Only when the
release alone fails too does the request fail. A prepared update that already
holds the release is kept. Updaters before 1.0.32 fall back only for a hold:
on one of those, `cybex update stage cybexos` prepares the release alone.

When only newer NixOS packages are held, there is nothing for the person to
do. Software, Settings and the Control Center read as up to date, with
one quiet line saying plainly that a newer update is waiting for NixOS to
finish building its packages and what happens next (it is prepared
automatically, or can be once they are ready), and no indicator, package
names or "Prepare again" card appear. The hold is kept
after a restart. A different Nixpkgs revision, Cybex OS release or available
firmware is offered as usual. **Waiting for NixOS packages**, with the
package names, remains only for a hold that also has a Cybex OS release
waiting, which preparing the release alone normally resolves. Unknown
candidate identities never suppress an indicator.

A later release normally pins a revision that passes.
With automatic preparation enabled, background preparation retries a package
hold for a changed source or personal configuration, or after a day, including
holds first encountered manually. Other manual failures and personal Software
changes still need the person's attention. Personal configuration previews
(`local`) are not checked.

### When Nixpkgs drops something Cybex OS uses

Nixpkgs sometimes removes or renames a package or option (Brave, on
2026-11-03). The candidate system then stops evaluating, and an update with a
new Nixpkgs revision cannot be prepared until Cybex OS no longer depends on it.
When evaluation of such an update fails, preparation evaluates the same
candidate again with the installed Nixpkgs (`lifecycle/cybexos/
compatibility.py`). If that succeeds, the new Nixpkgs is the cause, and Nix's
error names the module that used what is gone:

- **A Cybex OS module.** The status keeps `incompatible` (origin `cybexos`,
  the file and Nixpkgs' message) and the phase "Waiting for a Cybex OS release
  that supports the new Nixpkgs". Software shows **Waiting for a Cybex
  OS update** with that message. This is a hold like the package wait above:
  background preparation retries it after a day, or at once when a new Cybex
  OS release or Nixpkgs revision appears, and an already prepared update stays
  installable.
- **A personal module** (in `/etc/nixos` or a personal input). The error names
  the file but not its message, which stays in the private log; status files
  are readable by every user. The person updates that file.
- **No module named.** Treated as a hold, like a Cybex OS module.

When the installed Nixpkgs fails as well, the failure is an ordinary one.
Since a release pins the Nixpkgs its full check built, such a change reaches
Cybex OS on a `nixpkgs-update` branch first
([releasing](releasing.md#nixpkgs-updates)).

Two kinds of change become the default generation once activation and its
health checks pass, without a trial boot or restart:

- a Software change that only alters the installed packages, with personal
  configuration unchanged apart from `local/software.json`;
- an update (Cybex OS, NixOS or both, without device firmware) that changes
  nothing starting the computer and logging in use.

Both also require an unchanged boot path, compared by content between the two
generations: the kernel and its modules, early-boot image (initrd) and boot
options, and the login screen. Modules count because the running kernel keeps
the ones it loaded: a new NVIDIA driver's libraries need its new module. The login screen check covers SDDM's unit and configuration (which
names the login screen's theme by its store path, so a changed theme gets a trial boot), the
PAM files for password login, the greeter and the encryption-gated automatic
login, the unit that lets logins start and multi-user.target's drop-in that
starts it, the boot splash's hand-over to the desktop (plymouth-quit's change,
the splash's quit, its timer and the pipe the desktop lets it go through, with
the links that start them), and the `cybexos-session` script it starts and
the session's first command, `cybexos-session-start` (not their
desktop-environment wrappers, which name each release's packages). Activation
does not restart the login screen, so only a boot shows that a changed one still
works. Every other change keeps the trial boot.

Such an update still **recommends** a restart: apps that stayed open keep the
libraries they started with, and new firmware files load only at boot. The
status carries `restart: "Recommended"` and `restartRecommended` with the boot
it finished on; `cybex update status` drops it once the computer has started
again. Software says so on its up-to-date page with a **Restart now**
button, the completion toast and What's New toast say so, and Settings' Home
shows **Restart recommended**. Unlike a required restart it blocks no other
change. A Software change that only alters packages and a verified app
update on its own do not recommend a restart.

### Desktop services during activation

Adding or removing apps never restarts the desktop. The shell
(`quickshell.service`) and the assistant (`cybexos-assistant.service`) find
the machine's packages through `/run/current-system/sw/bin`, which activation
moves, rather than through the `system-path` store path, which names every
installed app. Their unit files, the only thing switch-to-configuration
compares, therefore stay the same, and a new app is on their `PATH` at once.

A change to either service itself still reaches it:

- The shell restarts during activation; the screen goes blank for a moment.
  Apps keep running: the launcher, the dock and app shortcuts start each one
  in a scope of its own in `app.slice` (`cybexos-launch`), not inside
  `quickshell.service` or Hyprland's login session. Those two are kept out of
  swap (`MemorySwapMax=0`, the session's set at login by a PAM hook), so the
  desktop stays quick when apps fill the memory, while the apps swap as usual.
- Activation never restarts the assistant (`X-RestartIfChanged=false`), so an
  update it applies for the person cannot end the answer that reports it.
  Once its unit has changed, the service restarts itself into the new one
  after nothing has run for two minutes: no question running or waiting, no
  waiting routine, nothing being spoken. It exits with status 75, which the
  unit maps to a restart (`RestartForceExitStatus`). With conversations kept
  only for the session (`assistantHistory: "session"`) it waits for the next
  login instead, so the restart never discards them. The last answer is kept
  across the restart. "Always in this conversation" answers are not, so the
  next tool use asks again.

Preparing a change compares both units between the running and the built
system. `cybex update status` reports the result before anything is applied:
`sessionRestarts` lists `{id, unit, when}` (`when` is `apply` or `idle`), and
`desktopRestart` is the sentence to show the person, empty when nothing
restarts. Both are part of the review token. To keep releases that leave
these alone restart-free, the boot splash and the automatic-login encryption
check are packages named without the release version, and the session file
starts `/run/current-system/sw/bin/cybexos-session`;
`checks.x86_64-linux.parity` asserts that a new release version with changed
desktop and updater packages leaves the whole boot path identical.

Cybex OS's modules
use NixOS's cached default builds: Hyprland and its portal as Nixpkgs builds
them, Xwayland without a font path, and every glibc locale. What builds on the
computer by design:

- Cybex OS's own packages and hardware stacks, including the ones no
  package list reaches (Voxtype with its dictation patch, the automatic-login
  encryption check: the internal `cybexos.updates.ownBuilds`). These include
  the release's copies of Codex and Claude Code, the agent CLIs
  Ask Cybex drives: Cybex OS packages the vendors' own release builds
  ([vendor updates](releasing.md#vendor-updates)), so they do not wait for
  NixOS's build farm. Accounts keep newer ones themselves
  ([above](#claude-code-and-codex-for-each-account));
- unfree vendor downloads, which NixOS never caches: Google Chrome,
  1Password, Spotify, ChatGPT, Steam, Brave Origin from Software and NVIDIA's
  userspace. A wrapper without a source of its own (a Wayland launcher,
  Steam's or Zoom's environment) carries its download: the first package of
  its own family below it (`prebuilt.family`). Cybex OS's own wrappers name
  it exactly (`passthru.cybexosLocalBuilds`);
- out-of-tree kernel modules (NVIDIA, the XPS camera, the medium's ZFS);
- Cybex OS's own patched builds: the Libreswan path fix and the XPS camera's
  GStreamer source, HAL and binaries, whose inputs must come prebuilt;
- what `cybexos.updates.expectedBuilds` declares: Steam's runtime and NVIDIA's 32-bit EGL
  platform libraries for Steam, with the 32-bit build tools those need
  (`system.build.cybexosDeclaredBuilds`);
- the machine's own configuration: initrd, PAM, setuid wrappers, dconf.

Everything else must come prebuilt, including what these builds need: an
expected build never covers an uncached Nixpkgs package below it. On
2026-11-10 the channel's ChatGPT needed a codex and a tectonic NixOS had
failed to build; updaters before 1.0.31 let the download cover them and
compiled them until they failed, and before 1.0.32 Cybex OS's own packages
and kernel modules still covered theirs. Only a declared build covers its
inputs, and an unfree download listed there doesn't.

A package you deliberately build from source goes in
`cybexos.updates.expectedBuilds` in your personal configuration; what it needs
that NixOS doesn't prebuild is built too. A package your own configuration takes
from another source than Nixpkgs, such as its maker's flake, is never prebuilt
by NixOS, and newer NixOS packages would build it again. Software names it
(`personalBuilds` in the status, from `system.build.cybexosPersonalBuilds`)
instead of waiting: remove it or list it there. App updates are then still
prepared, without the NixOS packages. Releases run `scripts/check-prebuilt`,
`--nvidia` and `--catalogue` (every Software profile app), and so does the full
check's checks job; each lists any other build and exits 1. A part a Cybex OS
package builds separately goes in its `passthru.cybexosLocalBuilds`.

## Release delivery

Cybex OS updates arrive only as published GitHub releases of `CybexBV/CybexOS`;
there are no publisher keys or channel documents ([releases](releasing.md)).
An installed machine never follows a branch: a release that is not published,
or that is a draft, is not offered. It follows the stable or the beta release
channel ([channels](releasing.md#channels)): new releases reach beta first and
stable once promoted. **Get beta releases** in Settings → Bar & Control
Center → Updates and `cybex update channel stable|beta` choose it; like the
automatic policies, a change asks for administrator authorization. Software
Update offers no channel choice and does not name the channel. A machine running a newer version
than its channel's newest release (after leaving beta) waits for that
channel's next release instead of going back, and says so on the up-to-date
page. An unpublished channel is quietly skipped;
other delivery failures remain visible. NixOS package updates remain usable
when their own list can be read.

See [the investigation](measurements/update-system-audit-2026-10-26.md) for the
original failures and [the implementation record](measurements/update-system-fix-2026-10-26.md)
for validation scope.
