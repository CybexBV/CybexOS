# Recovery, persistence and garbage collection

The updater serializes operations with a machine lock and publishes status and
pending records with fsync and atomic rename. Downloads use atomic cached files.
Evaluation/build happens in a private staged configuration; neither changes the
working system. Each transaction retains its full configuration, lock file,
input archive identities, candidate and previous system, and actual diff.
Indirect Nix GC roots protect these inputs and known-good systems.

Activation tests the candidate before selecting its boot configuration. It saves
a durable pending record first. Failure restores the previous system and its
configuration. Before rollback, working personal edits are copied into the
transaction's `personal-before-rollback` directory; they are not discarded.
NixOS service-warning exit 4 is checked through the declared health services;
unrelated failed units do not prevent restoration. Genuine activation errors
still fail closed. A busy recovery unit defers to the supervised operation that
holds the lock, and rollback disarms a rejected trial before updating boot files.
An interruption at application boundaries is recovered by `cybexos-recover`,
which stays completed for the rest of that boot so activation cannot start a
second recovery worker. Interrupted staging is reported and can be staged again.

`cybex update status` reports `recovery-failed` if restoration itself fails.
The durable pending record remains, and further previews are blocked. Inspect
`cybex update log ID` for private build, activation and restoration output;
correct the reported cause, then run `cybex update rollback ID` to retry the
retained restoration. The desktop keeps its Rollback and private-log controls
available. Rebooting into the retained known-good boot entry also resumes
recovery. A failed restoration never reports the previous generation as
restored, and its transaction retains both the original activation error and
the restoration error. These steps preserve personal configuration and state;
they do not promise application-data rollback. Flathub apps live outside system
generations too: a rollback neither removes nor downgrades them
([Flathub](software-and-defaults.md#flathub)).

The previous generation stays the persistent boot default. The candidate is a
one-shot trial, selected once. A change whose boot path is unchanged skips the
trial and becomes the default after activation and health
([which changes](updates.md)). A failed boot requires a user-selected reset or
reboot; the next boot returns to the previous default. There is no unattended
reboot or hardware watchdog reset. A successful fresh boot and authenticated
Hyprland/Quickshell login must pass `cybex update confirm` before the candidate
becomes the persistent default. Systems that ran and failed are quarantined against normal
reapplication. `cybex update history` and `cybex update rollback [ID]` expose the
retained identities and restore coherent system/updater configuration.

Installed machines boot GRUB with the installation medium's theme. Its menu is
hidden: GRUB waits one second, and **Esc** opens **Startup options** with the
newest **Cybex OS VERSION**, **Earlier versions ›**, **Firmware settings** and
**Shut down**. Each time the boot loader is installed, `cybexos-boot-menu`
titles every generation in **Earlier versions** with its Cybex OS version and
time, and labels it with an identifier derived from its exact system; titles
never select. `cybexos-boot-trial` keeps the persistent selection in GRUB's
environment block (`/boot/grub/grubenv`) as `saved_entry` and arms the trial
as `next_entry`, which GRUB clears as it boots that entry. The top-level
**Cybex OS** entry always follows the newest generation, so it is never pinned.
It is highlighted when it is the selected system. Selecting another entry by
hand boots it once and leaves the default unchanged.

GRUB marks every Linux start as pending (`cybexos_boot=pending`), and
`cybexos-boot-started.service` clears the mark once the system reaches
`multi-user.target`. When a start never got there, the next boot shows the
menu with **The last start didn't finish** and starts the default after 30
seconds, unless an earlier version is chosen. Turning the computer off at the
disk passphrase also leaves the mark, so the notice then appears once without
anything being wrong. An unconfirmed update trial still returns to the previous
version by itself, and Software Update explains that after sign-in.

System health requires what a person needs to use and repair the computer: the
boot target, NetworkManager, the login manager and, in an authenticated
desktop, the idle lock. When Libreswan is enabled, its managed `ipsec.service`
must also be active so Cisco IPsec connections have their required daemon.
Exact XPS hardware also requires thermald, its thermal protection. Add critical
personal services in `/etc/nixos/local/*.nix`, for example
`cybexos.updates.additionalHealthServices = [ "personal.service" ];`.
The shared modules generate `/etc/cybexos/health-services.json` for the updater;
disabled optional services are not required. Failed checks identify the unit
and retain the pending recovery record instead of accepting the deployment.

Optional devices are reported, not required. On exact XPS hardware these are
the haptic touchpad daemon, Intel LPMd, the processed camera's booted-kernel ABI
check, initialization and relay, and, in the desktop, speaker tuning;
`cybexos.updates.reportedHealthServices` adds more. A reported unit that is not
running is listed as `healthWarnings` in `cybex update status`, as a failed
service in `cybex doctor` and in the diagnostics report. It never rejects or
rolls back a deployment, even one that broke it, and is not counted among the
units a deployment newly failed: holding back a whole update, security fixes
included, over a camera or speaker filter is the wrong trade. Hardware
regressions are caught by release qualification instead. An ABI failure still
blocks camera relay startup. These checks do not prove processed frames,
privacy, image quality or suspend/resume; those require physical qualification.

Required health judges what a deployment changes. Before activation the updater
runs `cybexos-health baseline`, which records the required system units and
signed-in desktop units that are already inactive, and keeps that baseline in
the pending record. Those units do not fail the candidate, its trial boot,
confirmation, or restoration of the generation that already lacked them;
`cybex update status` lists them as `preexistingHealth`. Any other required
unit, including one that was active before, still fails closed. An explicit
rollback, which has no activation baseline, records the running system's state
instead. Without the baseline, a required unit that was already failing
rejected every deployment and the rollback after it, leaving restoration
pending and every preview blocked.

From live media, unlock/mount the target filesystem and ESP, inspect
`/var/lib/cybexos/transactions` and its deployment records, and select the
retained previous system using its `switch-to-configuration boot` inside
`nixos-enter`, followed by `cybexos-boot-trial --restore SYSTEM` so the boot
selection pins it. Restore `/etc/nixos` to that record's retained configuration
as well. This is an offline repair requiring explicit administrator intent, not a
routine update shortcut. Keep backups of ESP contents.

Regular configuration Git metadata remains persistent outside source snapshots;
selected writable trees reference the retained metadata directory. Follow the
`.git` target before deleting any old working directory. Repeated rollback makes
a fresh working selection and preserves edits in earlier selections instead of
reusing them as the retained deployment configuration.

System generations are not filesystem snapshots. Home files, credentials,
NetworkManager profiles, VPN keys, plugin data and service databases remain
persistent through activation and rollback. Personal backups remain separate.
Future data/schema migrations require an application-aware backup, explicit
migration metadata, tested rollback policy and compatible old readers. Never
silently downgrade a newer database or unknown preference schema.

Open **Settings → Backup & storage**: **Disk space** shows store filesystem
capacity and reviews cleanup; **Recovery points** sets retention and pins
confirmed recovery points. That tab calls them recovery points throughout:
**Recovery points to keep** counts confirmed deployments, and **Going back**
says what a recovery point restores and that the boot menu lists them; the
terms "confirmed deployment" and "NixOS system generation" appear only in
those rows' secondary lines. Manual cleanup
requires authentication and a current review token. Pin/configuration/history
changes invalidate an earlier review. Estimates count uncompressed NAR bytes;
shared paths and filesystem compression can make reclaimed disk space differ.

Retention keeps at least five confirmed deployments and 30 days of history,
plus pins, the running system and its fallback, selected personal configurations,
the current preview or result, and unresolved transactions. Updates of NixOS
packages alone come almost daily
([updates](updates.md#nixos-packages-on-their-own-schedule)), so by age they
stay a week; the newest five confirmed deployments stay whatever they are. A failed build
without pending activation can still be cleaned up, while its input roots and
diagnostics are retained. Cleanup also runs while a prepared update
waits for review, keeping that preview whole; an interrupted cleanup must be
recovered before the preview can be applied.

A transaction that ended unconfirmed records how it ended: `outcome.json`
says discarded, failed (staging), superseded (a newer preview replaced it) or
interrupted; `failed.json` marks a rollback. Three days after that, cleanup
releases its input and system roots and retires it, as long as a confirmed
deployment matches this boot. Three days leave time to read its log, retry
over a weekend or prepare it again with its downloads still in the store;
the weekly cleanup then stops last week's abandoned previews from keeping
gigabytes reachable. A failed trial's boot generation stays: its system can
also be that of a generation kept for another reason. Its
record, log, `failed.json` and retry permission stay, so a system that
failed health checks still needs `cybex update retry-failed`. A rolled-back
confirmed deployment then follows the confirmed-deployment retention above.
Without a recorded ending, or without a confirmed deployment for this boot,
a transaction keeps every root.
Before the first confirmed deployment,
manual cleanup collects garbage while retaining every recovery reference;
automatic cleanup skips that boot. Another kept transaction's input and
fallback roots remain protected. Cleanup removes only managed GC references
and matching obsolete system-profile generations. Other Nix profiles and roots
remain authoritative. Documents, downloads, application data, logs, transaction
records, lock files and saved personal edits are not deleted. Retired records
remain visible in history and cannot be rolled back after their store roots
have been released.

A durable cleanup journal and the updater's operation lock serialize profile
pruning, boot-entry regeneration, root release and Nix garbage collection.
When cleanup deletes system generations, boot entries are regenerated from the
confirmed running system before old kernels can be collected, and its confirmed
boot selection is restored; a cleanup that only releases roots leaves the boot
loader alone. An interruption keeps the journal and blocks new
deployments. **Resume cleanup**, `cybex maintenance resume`, or boot recovery
continues idempotently from the initiating confirmed system. Inspect the private
`/var/lib/cybexos/maintenance.log` and the supervised system service on failure.
Settings detects a stopped worker and offers recovery from the durable journal,
including after reopening the desktop.

Weekly cleanup is enabled by default on fresh installations. Disable it or
change retention in **Settings → Backup & storage → Recovery points**; preferences change the
machine-owned `local/maintenance.json` through a staged preview and apply. An
explicit personal opt-out remains respected. The persistent weekly timer runs
with idle I/O priority and randomized delay. It
obeys retention/pins and skips active updates, an unconfirmed boot or unresolved
recovery. Generic Nix automatic GC remains disabled by default so the Cybex OS
retention policy owns automatic cleanup. Physical boot/recovery qualification
is a separate launch requirement.

For scripting, use `cybex maintenance status`, `preview`, `clean REVIEW TOKEN`,
`pin DEPLOYMENT true|false`, `policy JSON`, `request ID`, and `resume`.

When something on the installed system does not work, `cybex doctor` runs a
read-only [system check](system-check.md) of drivers, services, sound,
storage, the clock and the desktop. `cybex report` collects a redacted
diagnostic bundle for a bug report.
