# Releases

A Cybex OS release is published as a GitHub release of `CybexBV/CybexOS` (with
a semantic tag `v1.2.3` / `v1.2.3-beta.1` matching `VERSION`) and mirrored to
`download.cybex.net` as an immutable source tarball (`cybexos/src/<commit>.tar.gz`)
listed in Ed25519-signed channel manifests (`cybexos/channels/stable.json` and
`cybexos/channels/beta.json`). Installed machines verify the manifest signature
against pinned public keys (`cybexos-release-1`) and never call `api.github.com`
or require any account or credential. A release is always installed by exact
commit and content (NAR) identity, never by following a moving branch.

## Channels

Each machine follows a release channel. **Stable** takes the newest published
release that is neither marked as a prerelease nor has a prerelease version;
**beta** takes the newest published release of either kind, so a beta machine
is never behind stable. Drafts and tags that are not semantic versions are
ignored. NixOS packages don't wait for a release: machines on either channel take
snapshots tested with the release they run
([updates](updates.md#nixos-packages-on-their-own-schedule)).

A release reaches beta first. `release/publish` creates it as a GitHub
prerelease; `release/promote` later clears that flag on the same release, so
stable machines install exactly the tag, commit and content that beta machines
already ran. Nothing is rebuilt and the version does not change. A release
that is never promoted stays beta-only, and stable machines move straight to
the next promoted one (1.0.17 to 1.0.19, skipping 1.0.18). Versions stay plain
`MAJOR.MINOR.PATCH`; a `-beta.N` or `-rc.N` version is possible but can never
reach stable.

The machine's configuration declares its channel
(`cybexos.updates.channel`; the installer writes the medium's, stable for a
final ISO). An administrator can choose the other one at runtime with
`cybex update channel stable|beta` or **Get beta releases** in Settings →
Bar & Control Center → Updates; Software Update itself offers no channel
choice. The choice is kept in
`/var/lib/cybexos/update-channel.json`, so it needs no rebuild and survives a
generation rollback; choosing the declared channel again removes it.
`cybex update channel` without an argument and `cybex update status`
(`channel`) report `{selected, declared, override}`.

A machine is never moved back to an older version. After moving from beta to
stable, or when its release is withdrawn, it can run a newer version than its
channel's newest release. Discovery then reports the neutral state `ahead`
(`installed`, and the channel's newest as `available`): no error, no update
indicator, and Software Update's up-to-date page says that Cybex OS updates
resume with the channel's next release, and so do NixOS package updates, which
releases pin. A Cybex OS update
prepared on beta becomes stale when the machine moves to stable, and
installation checks the channel again; moving to beta keeps a prepared
update, since every stable release is on beta too.

## What an installed machine checks

`cybex update check` and `cybex update stage cybexos` read the single
Ed25519-signed channel manifest from `https://download.cybex.net/cybexos/channels/<channel>.json`
with bounded responses and an ETag (`If-None-Match` / `304 Not Modified`) cache.
Background desktop checks (`cybex update check --cached`) reuse a recent
manifest for 15 minutes (`trust.CHECK_MAX_AGE`); manual checks and every update
revalidate immediately. Each release entry in the signed manifest already carries
its exact commit, content hash (`narHash`), source archive URL
(`https://download.cybex.net/cybexos/src/<commit>.tar.gz`), release notes, and
pinned Nixpkgs revision, so discovery makes a single HTTPS GET with zero
`api.github.com` requests. Staging then:

1. verifies the Ed25519 manifest signature against the pinned public key
   (`trust.TRUSTED_KEYS`), downloads the release archive from
   `download.cybex.net/cybexos/src/<commit>.tar.gz` via
   `nix store prefetch-file --unpack --name source --expected-hash <narHash>`,
   and confirms the unpacked NAR hash matches the signed manifest;
2. reads the release's own `VERSION`, `release/compatibility.json` and
   `flake.lock` from that store path. The version must equal the release, its
   Nixpkgs pin must agree with the manifest, and the schema, configuration and
   plugin APIs, minimum updater API, architecture and NixOS branch must suit
   this machine;
3. locks the machine flake to `github:CybexBV/CybexOS/<commit>` with that exact
   revision and NAR hash (resolved directly from the prefetched store path).

All of this precedes evaluation of the selected code. A version older than the
installed one is refused (explicit generation rollback is separate), and so is
a published version whose commit or content changed after this machine
installed it. An endpoint failure or invalid signature means unknown
availability, never current. Interrupted downloads do not change the working
lock.

The security boundary is the Ed25519 release signing key (`cybexos-release-1`,
held offline by maintainers in `~/.config/cybexos/release-signing.key`) and the
repository itself: whoever can push a `v*` tag, publish a release and sign the
channel manifests reaches machines on that channel. GitHub Releases continue to
be updated alongside `download.cybex.net` so machines running pre-R2 updaters
(1.0.62 and earlier) can still upgrade cleanly onto the signed R2 path.

Installation media install only their own bundled source
([installation](installation.md#release-identity)); a release published later
never changes what a tested ISO installs.

## Publishing

Development commits may be pushed directly to `main`. To publish a release:

1. Set `VERSION` to a new version (tags are never reused), write
   `release/notes.md` and commit them on top of `main`, after merging what
   the release brings. Push that commit to a `release-VERSION` branch, not to
   `main` yet.
2. Run `release/beta VERSION` from that branch (owner's decision, 2026-12-22).
   It starts [the full check](#the-full-check) on the branch, follows it, runs
   `release/publish` once it passes and merges the branch into `main`. The work
   runs in a user service, so it goes on when the thread or terminal that
   started it ends; run the command again to follow it again, or with
   `--status` to see how it stands. When a step fails it stops at once, with
   the end of that step's log: fix it, commit, push and run the same command
   for the next round, without waiting for the rest of the run
   ([what a new round reuses](#what-a-new-round-reuses)). One check covers the
   release and the work merged into it: prepare `VERSION` and the notes first,
   then check. Look for an open `main-check` issue before that: what
   [the background check](#the-background-check) found on `main` fails the
   release too.
3. By hand it is the same steps: once a dispatched `nixos.yml` run has passed,
   run `release/publish VERSION` from a clean checkout of the branch, equal
   to `origin/release-VERSION` (owner's decision, 2026-11-26; `main` equal to
   `origin/main` still works). Then merge the branch into `main` with
   `git merge --no-ff release-VERSION` and push `main`. Work that landed on
   `main` during the check waits for the next release instead of forcing
   another check.
   `release/publish` checks the version against `VERSION`, `release/compatibility.json` and
   the notes, refuses a tag on another commit, refuses a commit without a
   passing dispatched `nixos.yml` run for that commit,
   creates and pushes the annotated `vVERSION` tag and creates the GitHub
   release with `gh` as a prerelease:
   it reaches beta machines only. Pass asset paths (an ISO and its checksum)
   to upload them with the release, or `--dry-run` to only report the result.
   `--stable` publishes straight to both channels and marks the release as
   the latest. Keep it for an urgent fix, or a release that needs no beta
   period; a prerelease version refuses it, and so does a release that
   machines on the current stable release cannot install (the compatibility
   check `release/promote` makes, below). Every publish, beta included,
   makes the same check against the newest published release: machines on
   it run its updater.

   When `gh` fails after the tag is pushed (a network failure, an
   interrupted upload), run the same command again from the same commit: a
   tag that already names this commit is kept, and the release is created,
   or the draft `gh` left behind gets its assets and is published. When the
   release is already published at this commit but download.cybex.net's
   channels don't list it yet, the same command brings them up to date. A
   tag on another commit, or a version older than one already published,
   means another session published that version first: take the next one.

   `release/sync-r2` names the release it must list (`--expect
   beta=X.Y.Z`; promote passes `stable=X.Y.Z`) and reads GitHub's release
   listing again until it shows it, for up to three minutes. A listing read
   seconds after `gh release create` can still lack the new release; signed
   as it was, it left 1.0.70 off the beta channel without an error. If the
   release never shows up, nothing is uploaded and publish fails.
4. Once the release has proven itself on beta, run
   `release/promote VERSION`. It changes nothing about the release's source:
   it clears the prerelease flag, marks it as the latest and replaces its notes
   with stable notes. Before that it checks that every stable machine can
   install it:
   - it is a published, final version, still a prerelease, and newer than the
     current stable release;
   - its commit passed the full check;
   - it has been on beta for at least 7 days (`--soak HOURS` changes the
     minimum; `--now` skips it for an urgent fix; both are the owner's
     decision);
   - its `release/compatibility.json` suits the current stable release:
     `minUpdater` at most that release's updater API, the same schema,
     configuration and plugin APIs, all of its architectures, its NixOS
     branch (the one that release's own `flake.lock` follows) and every
     other branch its `compatibility.json` lists: machines that installed a
     release alone keep the branch they had.

   Stable machines skip the beta releases in between, so their What's New
   should cover those too. Promotion proposes combined notes, the release's
   own followed by a section per skipped beta release, and opens them in
   `$VISUAL`/`$EDITOR` when run in a terminal. `--notes FILE` supplies them
   instead. It asks for confirmation (`--yes` skips it) and `--dry-run` only
   prints the result. A refused promotion changes nothing. An installed
   machine that skipped published releases on its own channel combines their
   notes the same way when it updates
   ([combined updates](updates.md#combined-updates)), so a beta release's
   notes need cover only that release.

### Vendor updates

Packages Nixpkgs maintains move with the Nixpkgs revision each release pins. The vendor
downloads Cybex OS pins itself only move when this repository does, so
`scripts/vendor-pins` lists them and compares each with its upstream release.
The **vendor-updates** workflow (`.github/workflows/vendor-updates.yml`) runs it
daily on a GitHub-hosted runner:

- **Brave Origin, Ardia (both channels), Codex and Claude Code** are updated automatically, each
  only once its download checks out against the vendor's own checksums:
  - Brave Origin follows Brave's stable releases
    (`nix/packages/brave/release.json`), accepted when GitHub's digest and
    Brave's published `.sha256` agree; its check is
    `checks.x86_64-linux.browser-1password`.
  - Ardia uses its stable Linux download
    (`arch/vendor/ardia.json`). GitHub’s digest must match Ardia’s published
    SHA-256. The Nix build tests the browser, CLI and desktop entries, and
    `checks.x86_64-linux.browser-ardia` its link with 1Password.
  - Ardia Nightly has a recipe of its own (`arch/vendor/ardia-nightly.json`,
    with the same install rules) and takes the newest version, nightly or
    stable, that has a Linux download in the feed of Ardia's own updater
    (`appcast.xml` on its latest stable release).
  - Codex follows OpenAI's stable releases (`rust-vX.Y.Z`, never the alphas
    in between; `nix/packages/codex/release.json`). The pin is the
    `codex-package` archive OpenAI's installer uses, accepted when GitHub's
    digest and OpenAI's `codex-package_SHA256SUMS` agree and OpenAI's release
    workflow [signed it](updates.md#codexs-signature).
  - Claude Code follows Anthropic's `latest` channel
    (`nix/packages/claude-code/release.json`): the compressed native build
    its installer downloads, accepted when Anthropic's release key (fingerprint
    `31DD DE24 DDFA B679 F42D 7BD2 BAA9 29FF 1A7E CACE`, as Claude Code's setup
    documentation publishes it) has signed both release manifests. The
    package build checks the unpacked executable against the signed
    `manifest.json` as well.
  - Codex and Claude Code are the agent CLIs Ask Cybex drives. These pins are the
    copies a release ships; every account then keeps a newer one itself
    ([updates](updates.md#claude-code-and-codex-for-each-account)). Both are Cybex OS
    packages built from those prebuilt downloads, never compiled on the
    computer, so an update does not wait for NixOS's build farm. Their check,
    `checks.x86_64-linux.agent-clis`, runs both offline: their versions,
    Codex's bundled tools and its app-server answering the assistant's
    `initialize`, and every Claude Code option the assistant passes.

  One run updates every pin that is behind (`scripts/vendor-pins update
  NAME...`, all or none). Then two jobs work side by side, each on a runner of
  its own with the new pins: one runs `nix flake check --no-build` and
  `tests/run`, the other builds the packages and runs each updated pin's
  checks. When both passed, a last job runs
  `release/vendor-branch`: it commits each pin as `Update TITLE to VERSION`,
  with its release-notes paragraph in the message, on a
  `vendor-update` branch (replacing the one before), pushes it, starts the full check on
  it and keeps a `vendor-update` issue. It never pushes `main` or publishes
  (owner's decision, 2026-11-24, replacing the automatic beta releases of
  2026-11-07 and 2026-11-10): merge the branch once its full check passes and
  take it into the next beta release. A failed run pushes none of them and
  keeps a `vendor-updates` issue open with the attempted updates.

  Before the package checks, `scripts/vendor-downloads` fetches the downloads
  nothing can substitute (unfree vendor files in the checks' systems; the
  1Password check leaves Spotify out since its snap host failed for days):
  from the workflow's Actions cache when it holds them, else from the vendor,
  three times a few minutes apart when its host can't be reached (GitHub's
  runners lost api.snapcraft.io for days from 2026-11-11). A cached file
  enters the Nix store only through its pinned hash. The cache keeps one set,
  the newest.

  Voxtype, mdview, Folio and the other packages Cybex OS compiles itself take a
  quarter of an hour on these runners and hardly ever change from one day to
  the next. `scripts/built-packages` keeps them in a second Actions cache that
  Nix substitutes from; one that did change is compiled as before.
- **T3 Code, Omawrite and Folio** stay under human review. The
  `vendor-pins-behind` issue lists the versions and links to the run.
  T3 Code needs a manual review of its connected widget API.
  For each newer Omawrite or Folio, a separate read-only job runs
  `release/vendor_review.py` on a clean copy of the exact base commit.
  It resolves the release tag to a commit and computes the Nix hash.
  This hash pins what the runner fetched. It carries no vendor endorsement.
  When Folio splits its tests, the job recognises their CMake declarations,
  checks the LocalSend, thumbnail and file operation patch targets, moves
  the substitutions and runs the full registered suite through CTest.
  The report links the upstream commit if its diff removed the original
  and added all seven test files.
  The plugin tests get private copies of `env` and `true` because Folio
  checks every parent directory and the Nix store can be group writable.
  The permission checks and the application stay unchanged.
  An unfamiliar layout or a failed substitution stops the proposal.
- Each proposal must pass the prebuilt check, package build, upstream
  suite and a disposable Hyprland VM. The VM opens Omawrite and Files,
  asks Files to show an item over D-Bus and cancels Open and Save dialogs.
  Only then does the issue link directly to the `review-folio` or
  `review-omawrite` artifact for that run attempt. Each stays available for
  seven days. It contains the patch and `review.md` with
  the base commit, upstream comparison, hash and checks. Inspect the
  source and patch before applying it with `git apply` on a review
  branch at that base. Run the normal checks and land as usual.
  These jobs cannot push, merge, publish or change the automatic pins.
  A failure here leaves the independent automatic update running.
  Filtered and rehearsal runs skip proposals.
- The XPS IPU7 camera recipe is never compared or updated automatically.

Run it with **Run workflow** to push available updates at once, with
`pins` naming only some automatic pins (for example `codex claude-code` while
another pin's update needs a person), or with `rehearse` to run every check
with the current pins without pushing anything.
`scripts/vendor-pins status` shows the same comparison locally.

The read-only **Investigate package failures** workflow inspects failed
vendor and weekly Nixpkgs runs and failed qualification on their update
branches. Its summary links the run and names recognised download, hash,
substitution or driver errors. It reads logs as data and only runs code from
the default branch. For an unknown failure, inspect the linked step.

### NixOS package snapshots

Machines take NixOS packages between releases from a signed list of tested
snapshots ([updates](updates.md#nixos-packages-on-their-own-schedule); owner's
decision, 2026-12-24). The **nixpkgs-snapshots** workflow
(`.github/workflows/nixpkgs-snapshots.yml`, `release/nixpkgs-snapshot`) keeps it,
four times a day on GitHub's own runners: it never waits for The Beast.

1. `find` asks NixOS for its newest channel release, and whether the newest
   stable and beta Cybex OS releases were tested with it. Usually there is
   nothing to do and the run ends after a minute.
2. `test` does for each of those releases what a machine would, with that
   release's own source and the new packages' own Nix: evaluate the systems, check that
   everything comes prebuilt (Software's apps and every approved laptop profile
   included), build what a machine builds, and start the desktop in a VM.
   NVIDIA's driver is judged on its own: when only that fails, the snapshot is
   listed `without` it and machines that have it wait.
3. `publish` adds what passed to the list, signs it and uploads it. It also runs
   when there was nothing to test: machines trust a list for a week, so that an
   old one can't hide a withdrawal for long. When the workflow fails for longer,
   machines report that they can't tell, and keep what they have.

`main` is tried too. Its result holds back no machine; it shows early what the
next release would trip over. Whatever fails is in the `nixpkgs-snapshots`
issue, which closes by itself. A failure harms no machine: they keep what they
have. Fix Cybex OS on `main` when it is ours to fix.

Snapshot build failures include the Nixpkgs comparison for each tested
release and the first failed derivation in the issue. A matching HTTP 429 or
5xx download failure triggers one retry with identical inputs. A hash failure
or NVIDIA DRM API error stops that retry. The report names the driver, kernel
and failing symbol when available. For a new kernel it checks the recent
Nixpkgs history for a diff that added that exact version. The link gives
reviewers a starting point. Only reproducing the failure across a change
can establish its cause. Missing upstream history has no effect on a result.
The check never changes the kernel or relaxes the NVIDIA checks. A successful
VM run says nothing about physical hardware.

After publishing a Cybex OS release its snapshots start again at the next run,
because a snapshot counts only with the version it was tested with. Start the
workflow by hand (**Run workflow**) to have them at once.

```sh
release/nixpkgs-snapshot show                    # the list machines read
release/nixpkgs-snapshot yank REVISION "reason"  # stop a bad one, today
release/nixpkgs-snapshot pin                     # flake.lock for the next release
```

`yank` stops every machine that hasn't installed it yet; machines that have it
get the next snapshot, or go back themselves. It needs the signing key, on The Dragon in
`~/.config/cybexos/nixpkgs-snapshots-1.key`; the workflow has the same key as
the `CYBEXOS_SNAPSHOT_SIGNING_KEY` secret of the `arch-canary` environment, which also
holds the upload credentials and serves only `main`. The key can sign this list
and nothing else (`trust.SNAPSHOT_KEY_ID`). To replace it, ship the new public
key in a release first.

### Nixpkgs updates

A release pins the Nixpkgs revision its full check builds. `release/nixpkgs-snapshot
pin` moves `flake.lock` to the newest snapshot that works on every machine, in the
release's own commit; a snapshot without NVIDIA is skipped.

The **nixpkgs-update** workflow (`.github/workflows/nixpkgs-update.yml`) also
runs the full check, installations included, on the head of `nixos-26.11` every
Monday, on the `nixpkgs-update` branch (replaced each time), with a
`nixpkgs-update` issue. It never pushes `main` or publishes.

- When it passes, merge the branch with `git merge --no-ff` when no release is
  about to move the pin anyway.
- When it fails, that Nixpkgs doesn't work with Cybex OS yet. Fix Cybex OS on
  `main` (or a branch of your own): the next run replaces the branch.

Fix forward on `main`: there are no maintenance branches. When stable needs a
fix while beta carries changes that are not ready, revert those on `main` or
publish the fix as the next version and promote it at once. A fix built on an
older branch would give beta machines a newer version without beta's changes.

Raise `minUpdater` in `release/compatibility.json` only with an overlap release
that the previous updater can install, and promote that overlap release before
one that requires it: `release/promote` refuses a release the current stable
updater cannot install. Installed machines refuse a release that changes
`configurationApi` or `pluginApi`.

## The full check

The **NixOS qualification** workflow (`.github/workflows/nixos.yml`) is the
full check. It gates every release: `release/publish` and `release/promote`
refuse a commit without a successful dispatched run for exactly that commit
(runs that pushes to `main` started before 2026-11-26 count too). A run
checks out the commit it was started for (each job verifies it); a pull
request's run would check a merge commit, so it never counts. Nor does a run whose upgrade
started from another release (`-f from=`, below): its title says so, and
the gate needs the upgrade from the release just before `VERSION`.

`release/beta` starts it for a release, on the release commit before a beta,
which covers everything merged since the last release (owner's decision,
2026-11-26). Ordinary fixes land on `main` after `fast-test` without it,
whichever paths they touch; pushes to `main` and pull requests don't start it.
Start it by hand with
`gh workflow run nixos.yml --repo CybexBV/CybexOS --ref <branch>`.

It has three jobs, which start at once, each in a runner lane of its own on
The Beast (since 2026-12-22; two jobs before that, which took about 40 minutes):

- **source**, without VMs: the source tests (`tests/run`, which includes the
  linters in `tests/lint`: Ruff, ShellCheck, actionlint and deadnix, and the
  retired-name check `scripts/check_leftovers.py`), the shell tests
  (`tests/shell-checks`: QML lint and every headless Quickshell test), the
  assistant's, Omasnap's and Folio's own suites, which time themselves and so
  want a quiet runner, and what machines would compile
  (`scripts/check-prebuilt`).
- **checks**: **every** other flake check (`checks.x86_64-linux.*`).
  `scripts/ci-check-groups` sorts the flake's own list, so a new check is part
  of the gate the moment it is added: `shell-startup` alone, because it measures
  a startup time; then the systems, the matched XPS and NVIDIA stacks, the
  source checks and the machines and disk images the VM tests run; then the VM
  tests (`scripts/run-vm-checks`), three at a time, as they take up to 8 GiB
  each, the longest first. Each VM test has a time limit of its own (`globalTimeout`, about three
  times its usual run, 10 to 30 minutes), so a hung test fails in minutes
  rather than after the driver's hour and its retry. The Settings audit is two
  tests with half of the pages each: whole, it took eight minutes, twice as
  long as any other.
- **image** (`scripts/full-check-image`): builds this commit's ISO, and
  meanwhile takes the path people take, from the previous release's ISO
  ([below](#the-upgrade)). It checks this ISO against the source (`fast-test`
  compares the packages alone when how they are built changes:
  `scripts/check-image-parity --packages`) and installs it twice, plain and
  encrypted, in two VMs at once; a failed installation runs once more in fresh
  VMs before it counts.

Every step runs after a failed one too, so one run reports every failure. A
failing test step or check runs once more before it counts, as with `fast-test`
(`scripts/once-more`, `scripts/build-checks`, `scripts/run-vm-checks`), and a warning on the run names it
so a flaky test stays visible. Follow a run with
`scripts/watch-full-check <run id>`, as `release/beta` does: it stops at the
first failed step and shows the end of its log when GitHub has it already
(`--to-the-end` keeps following), and when a step runs half as long again as in
the last passing run plus 10 minutes, so a stuck step is looked at while the
run goes on.

### What a new round reuses

A fix to a test, the notes or the documentation leaves Cybex OS itself the
same, so a new round doesn't check it again (owner's decision, 2026-12-22: 7 of
the 19 fixes between rounds since 1.0.36 were like that, and each cost a whole
run). `release/product.json` lists which files are the product:

- **VM tests and systems.** The flake builds the checks' machines from the
  product's files alone, so such a commit gives the same derivations and the
  lane's Nix cache has their results. The lifecycle test and `checks.system`
  use the exact source, whose identity the updater compares, and always run.
- **Installations and the upgrade.** The image job asks GitHub for a run whose
  image job did the work itself and passed, at most two days ago, on a commit
  with the same product files and the same image job, and since when no other
  release came out (`scripts/image-reuse`). It then keeps that result; a notice
  on the run links to it.

Measured on 2026-12-22: a round that changed eight VM tests took 14.5 minutes,
12 seconds of it for the image job. The round before it, with a new `VERSION`,
took 53 minutes on a Beast with all 64 threads busy, 14 of them waiting for
memory; its jobs should need about 30 on a quiet one.

The source job always runs. A changed `VERSION` is a changed product, so every
release installs and upgrades its own ISO at least once. When a new round
starts, `release/beta` lets the run before it go on if the product is the same,
for the new one to use, and cancels it otherwise.

When a package starts to take a file from a folder `release/product.json`
leaves out, add the file to its `but` list; `tests/nixos/test_full_check.py`
says so.

### The background check

The **idle-check** workflow (`.github/workflows/idle-check.yml`,
`scripts/idle-check`) runs the full check on `main` when nobody waits for one,
so a problem shows before a release does (owner's decision, 2026-12-22,
replacing "no nightly run" of 2026-11-26: that rule kept the check from holding
up small fixes, and this one holds nothing up). Every hour it looks whether the
head of `main` is unchecked, 30 minutes old and no other full check is queued
or running, then starts one with the `idle` input. Its jobs take turns in the
`cybexos-idle` lane, which starts a VM only while The Beast keeps 64 GiB free
beside it, so a run takes an hour or more. The Nixpkgs and vendor update
workflows start their checks in that lane too.

While `main` fails, a `main-check` issue names the steps and what landed since
the last pass; it closes with the next one that passes. `release/beta` cancels
background checks, because their memory is needed, and the next hour starts them
again.

### The upgrade

The image job also installs the previous published release from its
own ISO and lets that release's own updater move the machine to this commit, as if it
were published as the next release (`scripts/qualify-upgrade`). The previous
release is the newest published one older than `VERSION`: on a release
branch the newest release, on any other branch the one before it. The
`from` input of the workflow names another (`gh workflow run nixos.yml
--ref <branch> -f from=v1.0.25`); such a run is titled
"NixOS qualification (upgrade from v1.0.25)" and doesn't qualify a release.

The old updater can't be changed, so the job answers it at the network. A
small HTTPS stand-in for api.github.com runs on the runner; the guest trusts
its throwaway test CA and reaches it through `/etc/hosts`, until the next
boot. It serves the release listing with this commit's `VERSION` as the
newest release (replacing a published one of that version) and that tag's
commit. A machine on beta meets it as a prerelease, as `release/publish`
publishes it; a stable one as a promoted release; every other request, such as a release's `flake.lock` or a source
tarball, goes on to GitHub unchanged, so the job needs the pushed commit.

In the guest, `cybex update check` must offer the release, then the updater
prepares it as people would: 1.0.25 and 1.0.26 the release alone (`cybex
update stage cybexos`), later ones what Software Update offers, and on an
updater before 1.0.32 the release alone again when that fails. It applies
the update. When the boot changed, it trial-boots, signs in and the desktop
confirms it; when it didn't, the updater activates it at once and makes it
the boot default, and the job restarts and signs in. The machine must then
run this commit (`/etc/cybexos/release.json` and the `cybexos` lock), the
Nixpkgs revision that updater should have chosen (the release's own from
1.0.32 on), and a healthy desktop. The JSON evidence names both releases, the
ISO's checksum, each step and every request the stand-in answered.

With the `snapshot` input (`-f snapshot=nixos-26.11.3468.a70507a5bf7d`, any
channel release newer than the pin) the updated machine then takes that NixOS
package snapshot with the new release's updater, as machines do between
releases: it is offered, refused once withdrawn, installed, trial-booted and
confirmed. Use it after a change to that path (`snapshots.py`, activation,
health); it adds a second update to the job.

`scripts/qualify-upgrade run ISO --from TAG --to TAG` runs the same test
outside the workflow, for example with `--to` a published release. A plain
installation in one VM of 16 GiB and 12 cores.

### The runners

The jobs run on self-hosted runners (`cybexos-source`, `cybexos-checks`,
`cybexos-image`, and `cybexos-idle` for background runs). The Beast starts
them through ci-platform's `github-runners`.
Standard hosted runners do not provide enough space for the complete desktop,
build dependencies, ISO copies and installation VMs. Provision a fresh,
single-job disposable x86_64 Linux VM with at least 256 GiB of disk, 32 GiB
RAM, four CPU cores and accessible nested KVM; for the source job 120 GiB, 16 GiB
and no KVM do. The preflight (`scripts/check-ci-capacity`) requires 160 GiB
free for the Nix store plus 32 GiB for work (192 GiB when they share a
filesystem), at least 24 GiB available memory (28 GiB for the image job: the
upgrade's VM of 16 GiB beside an installation's of 12 GiB), and KVM.
Nix runs up to four builds at once and lets each use every core of the
runner (16 on The Beast's).
Discard the runner, workspace and attached disks after each job, except the
runner slot's cache volume at `/cache`. Since 2026-11-26 (owner's decision) the
full check keeps a Nix binary cache there (`scripts/ci-nix-cache`): each job
saves what it built, also after a failure, and the next job on that slot
substitutes it instead of building it again. That covers Cybex OS's own
packages, kernel modules, the previous release's ISO (the previous release's
image job built it; this one builds it again for the upgrade) and checks that
passed: a check whose inputs did not change since a passing run is not run
again. When a slot volume reaches
70% full, `ci-nix-cache` prunes the oldest unreferenced cache entries down to
45% while keeping every kept path's transitive closure intact (falling back to
a full clear only if pruning cannot free enough space), and refreshes timestamps
on entries used by each run so recent builds stay warm; a cache never fails the
job.

A runner boots only into memory The Beast really has free, so on a busy day a
job can wait: both big jobs together need 64 GiB, with 32 GiB left over. On
2026-12-22 the image job once waited 54 minutes that way.

Each lane has one slot, so a job always finds the cache its last run filled.
Until 2026-12-22 all jobs shared three slots and met it 17 times in 44 (checks)
and 11 times in 44 (image). Two releases checked at once wait for each other.
When the runners mount a volume all slots share at `/shared-cache`
(ci-platform's `shared_cache_gib`), the script keeps the cache there instead,
and falls back to the slot's own when it can't prepare it. The lane had one
for an hour on 2026-11-27: sharing worked, but while VMs with it booted, other
VMs' disks stayed busy after they stopped and their deletes failed (Portal's
too), so it was switched off again until that is understood.

The runner must have
no workstation data, persistent credentials, production network access or
production PXE mount. Runner provisioning and isolation are owner-managed, not
an instruction to enroll the running workstation as a runner.

Nixpkgs supplies Quickshell, Qt, Hyprland, applications and fonts through the
machine's Nixpkgs input (nixos-26.11) and upstream binary cache, prebuilt.
Cybex OS supplies the desktop interface, assets, native notification-image
module and extensions. Narrow Intel camera/OMaWrite/font source pins are source
derivations, not another Nixpkgs universe; requalify their ABI/license
constraints when updating them. Before publishing, `scripts/check-prebuilt`,
`--nvidia` and `--catalogue` must report no build beyond the expected ones
([Prebuilt packages only](updates.md#prebuilt-packages-only)).
T3 Code is an exact hashed upstream nightly AppImage wrapped with Nixpkgs;
Nixpkgs already packages `t3code` (its bar widget is the
`digitalpals.t3code` plugin now). Replace that source recipe with the maintained Nixpkgs package after
product runtime qualification; its successful wrapper build is not desktop
validation.
ChatGPT is Nixpkgs' maintained `chatgpt` package, so it updates with the
machine Nixpkgs rather than with a Cybex OS release. Cybex OS adds only the
exact-executable AppArmor user-namespace allowance for its Chromium sandbox
(`lib/chatgpt/ChatGPT`) and the package's cache cleanup rule; keep both if
Nixpkgs moves the executable.

Nixpkgs removed `brave` and `brave-origin` on 2026-11-03
([NixOS/nixpkgs#582838](https://github.com/NixOS/nixpkgs/pull/582838)):
browsers there need a committer among their maintainers. Cybex OS keeps the
last Nixpkgs recipe in `nix/packages/brave/make-brave.nix` and pins the
official Origin Debian asset in `nix/packages/brave/release.json`, built
against the machine Nixpkgs' libraries. Cybex OS is now the browser's only
maintainer: the vendor-updates workflow follows every Brave stable release
([vendor updates](#vendor-updates)), and the weekly
[Nixpkgs update](#nixpkgs-updates) shows when the recipe needs changing for a
Nixpkgs rename.
They remain part of the explicit proprietary-application choice and require
installed runtime, security and redistribution qualification.

Origin keeps its own profile, `BraveSoftware/Brave-Origin`, where 1Password
installs its browser host only since 8.12.42, and only once it has run; Cybex OS
also installs that host in Chromium's system directory. Run
`checks.x86_64-linux.browser-1password` on every Origin or 1Password update: it
checks that Origin still finds the host, that 1Password still accepts the
Origin executable, and that the entry still matches 1Password's own.

The maintained NetworkManager Libreswan plugin uses Nixpkgs sources and a
scoped helper-path correction: the selected recipe points to `libexec/`, while
Libreswan 5 installs its daemon/controller helpers in `libexec/ipsec/`.
Build-time assertions check each replacement target. Cybex OS uses the native
NixOS `ipsec.service` to manage the backend; the plugin's legacy standalone
startup expects a removed `_stackmanager` helper. A working managed service is
therefore required and must pass installed health qualification.
Remove the override after the upstream recipe is
corrected and the installed VPN path qualifies; it does not suppress or patch
the archived vpnc plugin's vulnerabilities.
The reviewed desktop runtime series live in `desktop/runtime-compatibility.json`;
a candidate outside that matrix fails staging until qualified.

No durable Cybex OS binary cache is configured. Before advertising fast public
updates, provision a public Nix cache (for example an object-store-backed Nix
cache or Cachix), publish its independent Nix cache signing public key and
substituter URL, and prebuild each release/architecture. Add cache trust
through the shared module after reviewing that key, and review the licences of
the whole uploaded closure first (no unfree vendor downloads). GitHub Actions
artifacts and GitHub Release download archives are not a public Nix binary
cache. Source builds remain possible.

Physical/security qualification should include mandatory access control and
firewall evidence. Record enforced profile/process coverage, negative access
probes and packet-level policy behavior. AppArmor being enabled alone cannot
satisfy the mandatory access control check.
