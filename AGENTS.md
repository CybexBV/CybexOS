# Repository agent instructions

## How to answer

- Always answer concisely and in plain English: short sentences, everyday words, the answer first. Leave out filler,
  jargon and long lists unless someone asks for more detail.

## How agents work here

- Work in a worktree of your own, on a new branch from `main`; never in this folder itself. Worktrees go in
  `/data/t3-worktrees/CybexOS/<name>` (also reached as `~/.t3/worktrees/CybexOS`).
- When a check fails, fix it and try again, at most 3 rounds.
- When you change what people see, add before and after screenshots.
- Commit in small commits and land your branch on `main` with `land` from your worktree, unless you are a workflow
  sub-agent or delegated task (see Git workflow).
- Landing on `main` is not a release. Releases are a separate, deliberate step (see Releases below).
- Once your work is merged, remove your worktree and branch.
- Never publish to the stable channel, build an ISO for testing or release, or touch installed machines unless John
  asks for it. The disposable images the full check builds on The Beast are part of the check.

## Testing

- After a change, run `fast-test` in your worktree. It tests only what changed since `main` (commits, staged and
  unstaged edits, new files). The source, shell and test-script steps and the flake's evaluation run in fast-test's
  Nix container on The Beast (the tests in the dev shell, through `tests/fast-test-container`); only the
  linters, QML lint and the skill's drift check run here on The Dragon: they take seconds, go first or stop The
  Beast's runs when they fail. `fast-test --dry-run` shows what it would run and why.
- fast-test's `vm-tests` step runs the NixOS VM tests a change touches: a changed test, the tests using a changed
  helper in `nix/tests`, and the tests `scripts/vm-test` ties to code (its `COVERS`; give a new VM test the code it
  alone checks). A change touching more than three at once leaves them to the release check. To run
  one yourself: `scripts/vm-test NAME...` (flake check names, e.g. `hyprland-pointer`). It
  runs them on The Beast with KVM. Never build a `vm-test-run-…` derivation there instead: Nix's build sandbox has no
  KVM, the VM runs about five times slower, and timing-bound tests fail for that alone.
- Every VM test sets its own `globalTimeout`: about three times its run in the full check, at least 10 minutes,
  at most 30. A hang then fails in minutes, not after the driver's hour and its retry.
- Exit 0 passed, 1 failed, 2 couldn't run (say so; don't run the full suite here instead). When it fails, its output
  ends with the failing step's last lines; the whole log is in `.git/fast-test/`.
- A failing test runs once more before it counts as failing (fast-test does this itself). Never skip or weaken a test
  to make it pass.
- `tests/run` includes the linters (`tests/lint`: Ruff, ShellCheck, actionlint and deadnix, with the settings in
  `pyproject.toml`, `.shellcheckrc` and `.github/actionlint.yaml`) and the retired-name check
  `scripts/check_leftovers.py`. `tests/shell-checks` runs the QML lint and every
  headless shell test (Settings, Software, Software Update, Welcome, shortcuts, wallpapers and more).
- **The full check** is the `nixos.yml` workflow on The Beast's runners: four jobs at once, about 30 minutes
  when The Beast is quiet, up to an hour when it is full.
  A failing check runs once more before it counts.
  The source job runs the source tests, the linters and the shell tests; the checks job builds every flake check
  (`checks.x86_64-linux.*`, VM tests included). The image job installs this commit's ISO, plain and encrypted.
  The upgrade job moves a VM on the previous release to this commit with that release's own updater
  ([docs/releasing.md](docs/releasing.md#the-upgrade)). It runs for a release: on the release commit before
  every beta (see Releases), which also covers everything merged since the last one. Ordinary fixes and changes land
  on `main` without it, whatever paths they touch (owner's decision, 2026-11-26); pushes to `main` don't start it.
  A new round keeps the VM, installation and upgrade results when only tests, notes or documentation changed
  (owner's decision, 2026-12-22; `release/product.json` lists which files those are).
  It also runs in the background (owner's decision, 2026-12-22): `idle-check.yml` starts it for `main` when nobody
  waits for a check and The Beast is quiet, and keeps a `main-check` issue open while `main` fails. Never wait for
  that run, and don't hold a landing for it. The Nixpkgs and vendor update workflows start it on their own branches
  (see Releases).
  The daily Arch canary, `arch-canary.yml` (owner's decision, 2026-12-19), is separate: it tests
  Arch's moving repositories, not a NixOS release, and never starts `nixos.yml`.
  `release/beta` starts and follows the full check for a release. Otherwise start it with
  `gh workflow run nixos.yml --repo CybexBV/CybexOS --ref <branch>` and follow it with
  `scripts/watch-full-check <run id>`, not `gh run watch`: it stops with exit 1 at the first failed step, and
  with exit 3 when a step runs far longer than in the last passing run. Then act on that step's log at once instead
  of waiting for the end. Never run it on The Dragon.

## Git workflow

- Direct commits and pushes to `main` are supported. A pull request is not required.
- Work on your own branch. Make small, focused commits with imperative
  messages (`Apply the chosen pointer to X11 apps`).
- End every commit message with your co-author line, naming the model you run
  as, for example `Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>`.
- Commit `flake.lock` changes in the same commit as the change that caused
  them.
- A workflow sub-agent or delegated task in a worktree does not push, rebase
  shared branches or merge into `main` unless its task says so: the
  orchestrator merges. The exception is a direct instruction (next section).
- Other sessions push to `main` too, and workflows push
  the `nixpkgs-update` and `vendor-update` branches; fetch before branching
  and before choosing a version.

## Direct instructions: land on main

When John gives you an instruction directly (a session in the main checkout, `/home/john/Code/CybexOS`, or in a T3
worktree of it, not a workflow sub-agent or delegated task):

1. Implement in a worktree of your own; when T3 started you in one, work there. Other sessions use the main checkout
   too. Commit as above.
2. Verify with `fast-test` (it runs the VM tests the change touches), plus a Nix build of what changed when one
   exists (on The Beast). No full check: that
   waits for the release.
3. Land from your worktree, everything committed: `land --what "<what changed, lower case>"`. Run it in the
   background and wait for it. Other sessions land too, so it lands one branch at a time: it merges the newest `main`
   into your branch, runs `fast-test` against that `main` and pushes one merge commit of exactly what it tested.
   `land status` shows who lands and who waits. When it stops, `main` is untouched: fix what it says in your branch,
   commit, and run it again. Never merge into `main` or push it by hand, and don't commit in the worktree while it
   runs. Then delete the branch and worktree.
4. Finish with what changed and that it waits for the next release. Do not publish a release unless John asks for
   one.

## Releases

- Cybex OS releases have a beta and a stable channel
  ([docs/releasing.md](docs/releasing.md#channels)). Each release pins its
  Nixpkgs revision. Between releases machines take tested NixOS package
  snapshots on their own schedule (daily by default).
- Release only when John asks for one, as often as he asks (owner's
  decision, 2026-11-27, dropping the cap of two beta releases a week while
  the project is under active development).
- To publish a beta:
  - Set `VERSION` to the next patch version, past the highest of `VERSION`,
    the repository's `v*` tags and `/data/pxe/iso`.
  - Run `release/nixpkgs-snapshot pin`, so the release carries the newest NixOS packages that work on every
    machine, and commit `flake.lock` with the release.
  - Rewrite `release/notes.md` in the shape the file already has: `# Cybex OS
    X.Y.Z`, one short paragraph per change that says what the person notices,
    then the closing line about ISO and qualification.
  - Look for an open `main-check` issue (`gh issue list --label main-check`): what fails on `main` fails the release
    too. Fix it first.
  - Commit `Prepare Cybex OS X.Y.Z release` on top of `main` (after merging
    what the release brings) and push it to a `release-X.Y.Z` branch, not to
    `main`.
  - Run `release/beta X.Y.Z` from that branch, in the background, and wait for it. It starts the full check,
    follows it, publishes to beta when it passes and merges the branch into `main`. One run covers the release
    and the merged work; `release/publish` refuses a commit without a
    passing dispatched `nixos.yml` run for that commit. The work goes on when your thread stops: run the same
    command again to follow it, or with `--status`.
  - Exit 1 means a step failed: it says which, with its log. Fix forward, commit, push and run the same command
    again right away; don't wait for the rest of the run. A fix to a test alone keeps the other results.
  - Work that landed on `main` during the check goes in the next release; it never
    forces another check.
    When it says the tag already exists at another commit, or the version
    is not newer than a published one, another session published first: take
    the next version. When your own run failed after pushing the tag, run `release/beta`
    again from the same commit: it finishes that release, including
    download.cybex.net's channels, which are what machines read.
- `release/promote VERSION` moves a beta release to stable after a week on
  beta, its passing full check and stable-updater compatibility, and only
  with John's explicit OK. `--stable`, `--now` and a shorter `--soak` are
  John's decision alone.
- Never fix stable from a maintenance branch: fix forward on `main`.
- The repository is `CybexBV/CybexOS`. Updaters before 1.0.32 still find
  releases as `CybexHQ/CybexOS`, through GitHub's redirect. Keep the CybexHQ
  account, and never create a repository called CybexOS under it, until no
  machine runs an updater that old: the redirect would stop, or the name
  would serve someone else's releases.
- No workflow publishes releases or pushes `main` (owner's decision,
  2026-11-24, replacing the automatic vendor beta releases of 2026-11-07 and
  2026-11-10). They push branches, start the full check on them and open
  issues; merge a branch after its full check passes:
  - **Nixpkgs updates** (`nixpkgs-update.yml`, weekly): `flake.lock`'s
    Nixpkgs moves on the `nixpkgs-update` branch
    ([docs/releasing.md](docs/releasing.md#nixpkgs-updates)). A failing one
    means the next Nixpkgs doesn't work with Cybex OS yet; machines are not
    affected, because they only take the revision a release pins. Fix it on
    `main`: the workflows replace their branches on every run.
  - **NixOS package snapshots** (`nixpkgs-snapshots.yml`, four times a day; owner's decision, 2026-12-24): tries
    NixOS's newest packages with the current releases on GitHub's runners and adds what passes to the signed list
    machines read. It pushes nothing and starts no full check. Its `nixpkgs-snapshots` issue names what fails; stop
    a bad snapshot with `release/nixpkgs-snapshot yank` ([docs/releasing.md](docs/releasing.md#nixos-package-snapshots)).
  - **Vendor updates** (`vendor-updates.yml`, daily): one
    `vendor-update` branch with a commit per verified pin update
    ([docs/releasing.md](docs/releasing.md#vendor-updates)).
  - **Background check** (`idle-check.yml`, hourly; owner's decision, 2026-12-22): starts the full check for an
    unchecked `main` when nobody waits for one, and opens or closes the `main-check` issue
    ([docs/releasing.md](docs/releasing.md#the-background-check)). `release/beta` cancels it when a release starts.
  - **Arch canary** (`arch-canary.yml`, daily; owner's decision,
    2026-12-19): stages an Arch Linux update from today's mirror snapshot
    in a disposable VM. A failure sets the circuit-breaker `hold` flag in
    the signed manifest, so Arch machines skip that snapshot; a pass clears
    it. It publishes no release and pushes no `main`
    ([docs/arch.md](docs/arch.md#canary-and-hold)).

## Installation and lifecycle contract (NixOS and Arch Linux)

- Cybex OS supports two base operating systems (owner's decision,
  2026-12-19). People choose one at a fresh installation from the shared live
  ISO:
  - **NixOS** is the default and the one the ISO preloads. Releases pin
    Nixpkgs on `nixos-26.11`. Every NixOS rule below still holds unchanged.
  - **Arch Linux** is a rolling release from Arch's mirrors. Updates are
    staged as a Btrfs root snapshot (`@roots/<id>`, with a persistent `@var`
    and pacman's database at `DBPath=/usr/lib/sysimage/pacman`), so the
    database moves with the root it describes. The ESP is mounted at `/efi`
    and holds content-addressed kernel blobs and a standalone GRUB. A new
    root boots once as a trial and rolls back on its own if it fails.
    Background updates run weekly by default. Details:
    [docs/arch.md](docs/arch.md).
- Target fresh installations on either base. Do not add installation
  migration between the bases, compatibility shims, or other provisioning or
  update paths.
- `nix/modules` defines the shared installation contract for the ISO, installed
  system, configuration tools and lifecycle. `install` and `bootstrap` invoke
  the same fresh installer, available only in the live environment.
- Vendor files are immutable. Personal modules and machine-owned locks belong
  in `/etc/nixos`; secrets/state stay outside the Nix store. Never overwrite
  personal packages, services, VPNs, widgets, preferences, data or skills to make
  an update pass. Never implicitly refresh unrelated personal inputs.
- Nixpkgs always follows the **latest stable NixOS release** (`nixos-YY.MM`),
  not the rolling `nixos-unstable` branch. Move to each new release once it is
  out (May and November) as a qualified Cybex OS update. Take no packages from
  `nixos-unstable` or another branch: Quickshell, Hyprland, Qt and the rest stay
  at the release's versions. The kernel stays `linuxPackages_latest`, which the
  release itself keeps current. The tree follows `nixos-26.11` since NixOS
  called it final on 2026-12-03 (the move is its own release, with an ISO and
  qualification: [docs/nixos-26.11-move.md](docs/nixos-26.11-move.md)).
  Installed machines move from `nixos-unstable` through the updater, which
  moves them only forward. Make each later branch move (27.05 next) the same
  way: its own release once NixOS calls it final, after checking that no
  package gets older than on the machines' current branch. Keep `"unstable"`
  in `release/compatibility.json` until no machine runs nixos-unstable.
- Hardware support targets non-Apple Intel/AMD x86_64 UEFI PCs only. Every
  enabled Cybex OS system and installation medium must retain the exact, unmodified selected
  Nixpkgs `linuxPackages_latest` kernel derivation. Never obtain hardware
  support through a kernel fork, patch, custom kernel configuration/rebuild,
  alternate package set or package overlay. Stock prebuilt kernels only;
  stop a candidate before compilation if its kernel is not prebuilt. Ordinary
  packaged external modules (including NVIDIA) remain allowed.
  `nix/kernel-packages.nix` extends the ZFS module package set, not the kernel;
  preserve that distinction. Preserve personal declarations and machine locks:
  refuse an unsupported candidate with a reason rather than overwrite them.
- Arch installations keep the same stock-kernel rule: the exact, unmodified
  `linux` package from Arch's `[core]`, never a custom, patched or rebuilt
  kernel. Out-of-tree DKMS modules (NVIDIA, the optional XPS IPU7 camera)
  must build for the target kernel inside the staged root; if one does not,
  staging fails closed and the running system stays as it is.
- Arch's `[cybexos]` repository sits below `[core]` and `[extra]` in
  `pacman.conf`, so Arch's own packages always win. It ships only free,
  redistributable packages: Cybex OS itself and the few packages Arch lacks
  or that need a fix. Never put proprietary binaries in it or on the public
  R2 downloads; proprietary apps come from Flathub or from vendor downloads
  the machine verifies itself. Follow Arch's own Hyprland and Qt: no fork,
  and no exact `qt6-base` version pin that would deadlock an upgrade. The
  repository's metadata and the canary's `hold` flag are anchored in the
  offline-signed Ed25519 manifest; a machine refuses repository data the
  manifest does not vouch for.
- Profiles and upstream reports are not physical qualification. A profile may
  support named features while explicitly declaring others unsupported (such
  as the built-in XPS IPU7 camera). Keep the optional user-selected camera
  recipe and its fail-closed ABI guard without auto-selecting it or claiming
  capture support. Record exact hardware, firmware, source identity, exercised
  features and exclusions when qualifying; never infer success from detection,
  evaluation, a build or a different operating system's results.
- Secure Boot remains unsupported until signed media/payload, safe key
  enrollment and external-module trust are implemented and physically tested.
  A hardware profile does not solve these requirements. Never disable firmware
  verification to make installation or qualification pass. People turn Secure
  Boot off themselves to install: the docs, the installer's stop screen and its
  messages say so, and the installer never does it for them (owner's decision,
  2026-11-29).
- Each Cybex OS release pins one Nixpkgs revision (its `flake.lock`), the one
  its full check built. Between releases, machines move their Nixpkgs to a
  tested snapshot of the same NixOS branch, on the schedule the person chooses
  (daily by default, weekly, or only with releases; owner's decision,
  2026-12-24, replacing the release-only rule of 2026-11-24). A snapshot is a
  channel release that passed `release/nixpkgs-snapshot`'s tests with the exact
  Cybex OS version the machine runs, from the signed list, confirmed by NixOS
  itself. Never the channel head untested, and never backwards
  ([docs/updates.md](docs/updates.md#nixos-packages-on-their-own-schedule)).
  Releases keep the full check. The
  updater's lock change and, for a release on another NixOS branch, the
  literal `nixpkgs.url` rewrite in `/etc/nixos/flake.nix` are part of the
  update path, not a migration. Nixpkgs packages come prebuilt
  from cache.nixos.org, guarded by the updater's prebuilt check
  (`lifecycle/cybexos/prebuilt.py`, `nix/modules/prebuilt.nix`). Only Cybex
  OS's own packages, unfree vendor downloads, kernel modules and machine
  configuration build locally; fix an uncached Nixpkgs build through
  configuration, never an overlay, and check releases with
  `scripts/check-prebuilt`. Cybex OS follows the machine Nixpkgs and is pinned
  to a published GitHub release's exact revision and NAR identity. Do not change
  `system.stateVersion` during routine updates.
- Claude Code and Codex update for each account beside the staged update, on
  the NixOS base (owner's decision, 2026-12-24): verified copies in the
  account's own data folder, no rebuild, password, boot entry or restart. The
  release still ships its pinned copies, and root only ever runs those. It is
  the only update path of its kind; add no other tool or app to it without
  John's word ([docs/updates.md](docs/updates.md#claude-code-and-codex-for-each-account)).
  Google Chrome and 1Password are machine-managed pins like the other apps.
- Preserve password fallback, encryption-gated automatic login after disk
  unlock (once per boot, keyring unlocked from the disk passphrase), firewall
  protections and supported hardware. Hardware stack
  failure blocks qualification; it must not silently remove support or disable
  Secure Boot.
- Validate changes through the actual staged updater. Source/fixture tests and
  a Nix build are not end-to-end installation, runtime or physical hardware
  qualification. Test ISO/source parity and use the exact same source identity
  for release artifacts and qualification. Record what was actually exercised.
- Do not modify the running workstation, partition existing systems, publish
  a release John didn't ask for (see Releases), or reboot the
  host without explicit authorization. Use isolated
  build/test environments and preserve unrelated work.

## ISO testing location

- Always place completed ISOs for testing in `/data/pxe/iso`.
- The PXE host is **thebeast (`10.10.0.7`)**, reached with
  `ssh john@10.10.0.7`. Its `/data/pxe/README.md` documents the service.
  A development machine's directory with the same path is not the served tree;
  copy the verified final ISO/checksum to the Beast before refreshing it.
- Build in a unique task-specific staging directory, then copy the completed
  ISO and its SHA-256 checksum into `/data/pxe/iso`.
- Serve only the latest Cybex OS ISO. Every new ISO goes to PXE and iVentoy is
  refreshed. Once its checksum verifies in `/data/pxe/iso`, remove every older
  `cybexos-*.iso` and its `.sha256` from that directory before the refresh.
  Leave other operating systems' images alone. If the copy or checksum fails,
  keep the existing images. Always ignore PXE client connections, such as
  an established connection to iVentoy's port 10809: they never block
  removing an older image, a refresh or a restart, so don't check for them or
  wait on them. Local staging copies follow the cleanup rules below.
- ISOs are production builds without a prerelease tag: `VERSION` is a final
  version (`1.0.0` from 2026-10-31, after `1.0.0-beta.34`). Each new ISO takes
  the next version. Before freezing its source, increment the patch number in
  `VERSION` (for example `1.0.0` to `1.0.1`) past the highest version in
  `VERSION`, the `v*` tags and `/data/pxe/iso`, so the boot menu, release metadata and file
  name agree. `VERSION` is the only file to change; test fixtures pin their
  own versions. Change the major or minor number only by a deliberate release
  decision. Serve the build's ISO as `cybexos-<VERSION>.iso` with
  `cybexos-<VERSION>.iso.sha256` naming that file, for example
  `cybexos-1.0.1.iso`, without date or task suffixes. Never reuse a served
  number; rebuilds before the copy keep it.
- After adding, replacing, or removing a testing ISO, refresh iVentoy's image
  list before handoff. Finish copying and verifying the checksum first; keep
  incomplete ISOs outside the served ISO tree. Use ASCII filenames without
  spaces and permissions that allow iVentoy to read the files.
- Prefer **ISO Management → Refresh** in the PXE host's iVentoy web UI
  (`http://10.10.0.7:26000`; deployment details are in the Beast's
  `/data/pxe/README.md`).
  On the PXE host, the equivalent requests below were verified with iVentoy
  1.0.41. They use the installed UI's internal API, so recheck
  `http://127.0.0.1:26000/vtoy_image.html` after an iVentoy upgrade:

  ```bash
  curl --fail-with-body --silent --show-error --max-time 30 \
    -H 'Content-Type: application/json' \
    -d '{"method":"refresh_img_list"}' http://127.0.0.1:26000/iventoy/json
  curl --fail-with-body --silent --show-error --max-time 10 \
    -H 'Content-Type: application/json' \
    -d '{"method":"query_status"}' http://127.0.0.1:26000/iventoy/json
  curl --fail-with-body --silent --show-error --max-time 10 \
    -H 'Content-Type: application/json' \
    -d '{"method":"get_img_tree"}' http://127.0.0.1:26000/iventoy/json
  ```

- Require `result: success` from refresh; HTTP success alone is insufficient.
  If busy, wait for the current operation before retrying. Poll `query_status`
  until refresh completes, require PXE status `running`, and verify the
  expected filename in `get_img_tree` (and absence of any removed filename).
  Also check `systemctl is-active iventoy.service`.
- Refresh normally keeps the service running. If it fails or leaves stale
  entries/counts, use `sudo systemctl restart iventoy.service`, then repeat
  the status/list checks.
  A restart can bring iVentoy up with defaults (DHCP server `0.0.0.0`): it
  cannot start PXE and loops. This happened on both restarts on 2026-10-31.
  Once `/opt/iventoy/data/config.dat` was missing at start; once the stopping
  process itself saved it without the network settings. Copy `config.dat`
  aside first, and afterwards require the log's `Recover: ip:10.10.0.7` line. If it
  is missing, stop the unit, put the copy (or the one in
  `/data/pxe/config-backups/initial-config.tar.gz`) back, and start it.
  Use systemd rather than launching a second `iventoy.sh` process. The unit's
  `-R start` restores PXE with its saved configuration; see
  [upstream startup documentation](https://www.iventoy.com/en/doc_start.html).
  Local deployment details are in `/data/pxe/README.md`.

## Build and test artifact cleanup

- Always clean up when you complete a task, without waiting to be asked.
  This covers everything the task created: mockups, review screenshots and
  previews (in `/data/tmp`, `/tmp` or elsewhere), preview servers, temporary
  git worktrees and their branches once merged, VMs, leases and builds.
  A mockup or review artifact kept for the user's review is removed as soon
  as the work it shows is implemented, committed or abandoned.
- Clean up disposable artifacts created during your task before final handoff,
  including failed/retried image builds, test ISOs, VM disks, extracted root
  filesystems, temporary logs, and screenshots. This includes outputs outside
  the checkout, especially `~/.local/share/cybexos/images/`.
- Use a unique task-specific output directory and track what you create.
  Arrange cleanup with traps or `finally` blocks where practical so failures
  and interruptions also clean up. Stop task-owned VMs/processes and unmount
  task-owned mounts before removing their files.
- Retain only requested deliverables and artifacts still needed for review or
  unresolved diagnostics. Remove intermediate and superseded attempts; record
  useful findings in repository documentation instead of retaining large
  images solely as evidence. Report any retained artifacts with their paths,
  sizes, and reason for keeping them in the final handoff.
- Delete only artifacts you created or have verified are disposable and within
  the user's authorized cleanup scope. Do not infer that another task's files
  are stale from their name or age alone. Never blanket-delete
  `~/.local/share/cybexos`: it can also contain active releases, runtime
  configuration, user themes/plugins, and persistent data.
- Verify cleanup at the end of the task by checking the output directories
  and their disk usage. Do not leave orphaned build/test processes or mounts.

## Live Quickshell testing

- Keep exactly one live Quickshell menubar. The normal live instance is the
  process owned by `quickshell.service`; never leave a source-tree `qs -d` or
  `qs -p` process running beside it.
- At the start and end of every live shell test, automatically compare
  `systemctl --user show quickshell.service -p MainPID --value` with every PID
  returned by `pgrep -x qs`. Inspect each extra PID's command line and cgroup,
  then terminate only confirmed unmanaged/developer instances. Never use a
  blanket `pkill qs`.
- Prefer deploying the configuration and testing through
  `quickshell.service`. If a direct source-tree `qs -d -p ...` session is
  necessary, stop `quickshell.service` first and arrange cleanup that always
  terminates the developer process and restores the service, including when
  the test fails or is interrupted.
- A live test is not complete until `quickshell.service` is active, its
  `MainPID` is the sole remaining `qs` PID, and the current invocation's
  journal has been checked for QML errors.
- Scope process comparisons to the authenticated user's UID; another user's
  independent desktop session is not an unmanaged menubar. Updater health
  reports extra developer processes without terminating them. The live-test
  guard may terminate only the confirmed task/developer instances above.
- Count Nixpkgs' Qt-wrapped Quickshell (`.quickshell-wrapped`, with Linux
  `comm` truncated to `.quickshell-wra`) in these comparisons as well as
  `pgrep -x qs`; the wrapper is the same upstream executable, not a second shell.
