# NixOS packages on the computer's own schedule

The plan for the step after the [move to NixOS 26.11](nixos-26.11-move.md).
John decided it on 2026-12-02, after a council (GPT Sol, Claude Opus, Muse
Wonder, Gemini Neon; read-only, one round). Nothing here is built yet.

## Why

Today NixOS packages (apps, kernel, libraries) reach a machine only through
a Cybex OS release that pins a newer Nixpkgs
([updates](updates.md#nixpkgs-comes-with-the-release)). Releases 1.0.32 to
1.0.45 all pinned Nixpkgs `2786a2a` (2026-11-21), so machines got no package
or kernel updates for over a week. The weekly `nixpkgs-update` branch passed
its full check, but it may not be merged before the 26.11 move
([releasing](releasing.md#nixpkgs-updates)).

John wants the computer to decide when packages update: a sensible default,
and a setting for how quickly updates arrive. Cybex OS releases keep
installing as soon as they are published.

## What changes

The rule "machines move Nixpkgs only to a release's revision" (owner's
decision, 2026-11-24) is replaced once this ships. Machines may then also
move to a **tested channel snapshot** on their own branch. Every other rule
stays: prebuilt packages only, the stock `linuxPackages_latest` kernel,
personal modules and locks untouched, never backwards, and a move to another
NixOS branch only with a Cybex OS release.

Cybex OS releases keep the full check on The Beast. Of 22 dispatched release
checks from 2026-11-24 to 2026-12-02, 7 failed, and some caught what `fast-test` missed:
1.0.43's broken installations, 1.0.38's Files hang and 1.0.40's launcher
timeouts. Only the full check's upgrade job tests the previous release's own
updater, and a broken updater can't be fixed by a later release.

## Design

### Tested snapshots

- A daily workflow on GitHub's hosted runners (not The Beast) looks at the
  `nixos-26.11` **channel** revision. That revision is one Hydra built and
  cached. Never use the branch head or an older commit from its history:
  those commits are not cached.
- For a new revision it checks the current stable and beta releases against
  it:
  - evaluation of `system`, `product`, `xps-system` and `nvidia-evaluation`;
  - `scripts/check-prebuilt` for default, `--nvidia`, `--catalogue` and the
    hardware profiles, run with that revision's own Nix;
  - a build of Cybex OS's own local packages and `nvidia-kernels`, without
    unfree vendor downloads.
- A passing revision is added to a small Ed25519-signed JSON list published on
  `download.cybex.net` (`https://download.cybex.net/cybexos/snapshots/`): rev,
  narHash, lastModified, branch and the time it was tested. Machines read and
  verify it through the same signed `download.cybex.net` path (`trust.py`),
  with zero `api.github.com` calls. A failure opens an issue.
- An entry marked `"yanked": true` stops machines that haven't installed it
  yet. It is the quick stop for a bad snapshot, without a release.
- The daily canary removed on 2026-11-24 (`4d20a468`) did most of these
  checks and is a starting point.

### The setting

Software Update gets one setting for NixOS packages:

- **Weekly** (default): once a week, the newest tested snapshot that is at
  least 7 days old.
- **As soon as available**: the newest tested snapshot.
- **Only with Cybex OS releases**: today's behaviour.

Machines on "As soon as available", John's included, run new snapshots a
week before everyone else. Preparation stays automatic. Installing still
needs the person's click, as today.

### Updater fixes first

1. **Trial boot for package updates.** Today an update that leaves the
   kernel, early-boot image, login screen and session script unchanged
   becomes the default without a trial boot (`activation.py`,
   `boot_unchanged` and `packages_only`). A new Mesa, Qt or Hyprland could
   then break the next login. Snapshot updates get the one-time trial boot.
2. **Wider health checks** before confirmation: PipeWire and WirePlumber, the
   desktop portals, the keyring after encrypted automatic login, and a
   working `pkexec`. Respect units that were already failing before.
3. **Fail closed on unknown Nix output.** `prebuilt.parse_dry_run` reads
   Nix's text output. Output it doesn't recognise must hold the update, not
   pass it (the 1.0.16 kind of failure). Release metadata also names the
   Nix series the updater was checked with.
4. **Hold a fixed-output hash mismatch** like a failed build (`staging.py`,
   `failed()`), so it doesn't come back every day.

Keep the release-alone fallback (`cli.stage_update`) separate from the
snapshot picker. A list that can't be reached means "unknown", never
"current".

## Order

1. Ship the 26.11 move as its own release ([plan](nixos-26.11-move.md)).
2. Ship the updater fixes and the snapshot reader in a normal, full-checked
   release, with the setting at "Only with Cybex OS releases" for everyone.
   The upgrade test covers the new code.
3. Start the snapshot workflow. John's machines use "As soon as available"
   for 2–4 weeks.
4. A release makes "Weekly" the default.

Before step 4, the full check must also show, with the real staged updater
in a VM on an installed release:

- a snapshot-only update, including password login and encrypted automatic
  login with an unlocked keyring;
- a held or yanked snapshot that leaves the machine unchanged;
- a failed trial boot that falls back;
- release-alone still working when the list can't be reached.

Then update [updates](updates.md#nixpkgs-comes-with-the-release),
[releasing](releasing.md#nixpkgs-updates) and AGENTS.md to describe the new
path, and retire or keep the weekly `nixpkgs-update` branch as a canary.

## Risks, highest first

1. A kernel or NVIDIA update hangs at boot. The previous version returns
   only after the person switches the computer off and on; there is no
   watchdog.
2. A feature breaks (sound, suspend, an app) while the desktop still starts,
   so the update is confirmed. The person rolls back by hand.
3. An app upgrades its data (a Firefox profile, a database). Rolling back
   the system doesn't undo that.
4. A bug in the new picker reaches every machine at once. Release-alone and
   the yank list limit it.
5. Security fixes arrive up to about a week later on the weekly default.

On nixos-unstable this would be unsafe. Most past incidents happened there,
and a snapshot newer than 26.11's branch point would keep machines on
unstable (`inputs.held_back`). So it waits for 26.11.
