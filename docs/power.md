# Lid handling and external displays

The installed system's lid policy is defined in `nix/modules/power.nix` and
`desktop/power/lid_guard.py`. It uses DRM connector `status`, independently of
the compositor's outputs, DPMS and the connector's `enabled` state.

- A connected external display inhibits logind's `handle-lid-switch` action,
  including with the lid closed and the display turned off by hypridle.
- Losing the last external connection while the lid is already closed keeps
  that inhibitor for three seconds. Reconnecting cancels the deadline. Further
  disconnected events do not extend it, and the deadline samples DRM again.
- Three seconds matches `external-monitor-toggle` and covers subsecond
  DisplayPort retraining without a long delay after a real unplug.
- With the lid open and no external connection, no lid inhibitor is held.
  Closing an undocked laptop therefore still suspends immediately.

Logind's three lid actions default to `suspend`: ordinary, external power and
docked. The selective inhibitor supplies the display policy instead of
logind's enabled-output/dock-switch heuristic. Once it is released, logind
rechecks the closed lid and requests normal suspend. Hypridle's sleep delay
inhibitor and `before_sleep_cmd = cybexos-session-action lock` still secure the
session before sleep. Manual suspend and the 30-minute battery-only idle rule
are unaffected because the guard never inhibits `sleep` or `idle`.

The service starts before the login screen. It watches DRM udev events and
logind's lid property rather than polling ACPI. Systemd retains the inhibitor
file descriptor across service restarts so an update cannot expose a closed
lid to logind between processes. The replacement takes a fresh inhibitor
before releasing the inherited one; a disconnect during a restart gets a fresh
three-second grace. Stopping the unit releases the stored descriptor; the
unit therefore sets `stopIfChanged = false`, so a configuration switch
restarts it after activation instead of stopping it beforehand. Before that
(applying 1.0.47 → 1.0.50 on 2026-12-04), the switch's stop released the
stored inhibitor and logind suspended the closed lid in the middle of
activation. The service is required by updater health checks. The live installer keeps its
separate no-suspend policy; its offline installed-system payload uses the same
power module as an ordinary installation.

For diagnosis, inspect `journalctl -b -u cybexos-lid-guard -u systemd-logind`,
`systemd-inhibit --list`, and `/sys/class/drm/card*-*/status`. A connected output
must retain the lid inhibitor even when its `enabled` file reads `disabled`.

Regression checks are `tests/nixos/test_lid_guard.py`, the existing
`tests/quickshell/session-action.test.cjs`, `checks.x86_64-linux.parity` and
`checks.x86_64-linux.lid-guard`. The latter uses real logind, real DRM udev
events and a virtual input lid in a disposable NixOS VM. DRM connection files
and the final sleep operation are fixtures; physical DPMS, firmware
suspend/resume and the desktop lock screen still need hardware qualification.
The lifecycle VM also checks that the actual staged updater includes the
service and its required health declaration in the candidate system.

On 2026-11-02, the 18 lid regressions and 13 existing session-action tests
passed, as did `nix flake check --no-build`, the parity build and the lifecycle
source build (980 Python tests, its integration scripts and 25 system-settings
tests). The lid VM passed in 29 seconds, covering DPMS-disabled connection,
short dropout, sustained disconnect, immediate undocked lid close, manual
suspend, guard restart, logind restart and inhibitor teardown. The lifecycle
VM passed in 203 seconds, including real local updater staging, candidate
service/health checks and interrupted-worker recovery. This exercised staging,
not applying an update or an ISO installation. No workstation configuration
was changed and no physical laptop suspend/resume was performed.

## Apple Studio Display XDR

The Studio Display XDR drops its picture about 22 seconds after Linux lets
its USB hubs autosuspend. The display-side DisplayPort adapter reports an
unplug and the output disconnects, while the display's camera, speakers and
Thunderbolt link stay up. Two Dell XPS 14 (DA14260) owners reproduced it over
Thunderbolt at 5K 120 Hz and 60 Hz; keeping the hubs awake kept the picture
for their test runs, and one ran two weeks with USB autosuspend off
([Omarchy #7388](https://github.com/omacom/omarchy/issues/7388)). The reports
show the hubs asleep and the picture lost, not that one causes the other.

`nix/modules/power.nix` therefore sets `power/control=on` for the display's
USB 3.1 hub (`05ac:8012`), its USB 2.0 hub (`05ac:8011`) and the display
itself (`05ac:1116`), on `add` and on `bind`, after the hub driver has turned
autosuspend on. It is narrower than `usbcore.autosuspend=-1`, which would keep
every USB device awake on battery. Other Apple displays that use the same hub
IDs are kept awake as well; the cost is small, and such a display usually
charges the laptop.

`checks.x86_64-linux.lid-guard` plugs gadgets with the hub's ID and another
Apple ID into a dummy USB host and checks that only the hub stays `on`. No
Studio Display XDR was connected for this change: the picture drop, the
ZBook Ultra G1a and the lock screen's display-off (which, per the same issue,
can still need a replug) are not tested here.

## The screen dims before it locks

When nobody has touched the computer, the screen dims slowly over the last ten
seconds before the idle lock. Any input brings it back at once and the lock does
not come. hypridle calls the shell for it (`cybexos-runtime ipc cover dim` and
`wake`), so whatever holds the lock off, such as a playing video or **Stay
awake**, holds the dimming off too. It is a plain fade that warns, so **Reduce
motion** leaves it on. Without an idle lock, or when the screen is already off
by then, there is nothing to dim. Without the shell the lock comes as always. A
`~/.config/cybexos/hypr/hypridle.conf` of your own dims only if it says so.

`Common/ScreenCover.qml` draws it, and `nix/tests/screen-cover.nix` proves with
the real hypridle that the screen comes back.

## Stay awake and idle timers

The menubar's Stay awake control holds a systemd idle inhibitor through
`Common/SysInfo.qml`. Its Off state must release both an existing inhibitor
and a process start queued before Quickshell's post-reload hook. Process
synchronization follows the derived `idleInhibited` property's change signal;
the mode's earlier signal can still observe the previous derived value. A
request reenabled while the previous process is stopping resumes after exit.

On 2026-11-04, a real Quickshell regression reproduced an inhibitor surviving
an Off startup policy and an expired remembered request. External preference
changes could also leave the process running with Stay awake off. The fix
cancels queued starts and observes the updated enabled state. It preserves
timed requests across shell reloads and keeps the existing battery-only idle
suspend and external-display lid policies.

`python3 -B -m unittest discover -s tests/nixos -p test_idle_inhibit.py -v`
loads the production singleton in a private, windowless Quickshell. It checks
Off startup, remembered requests, expired timers, preference changes,
unplugging and rapid off/on requests. Settings, battery state, the inhibitor
command and service restarts are fixtures: no live desktop or real logind
inhibitor is changed. This tests QML/process behavior, not physical sleep.

Validation on 2026-11-04: the six real-engine idle regressions, 1,030 Python
source tests, the lifecycle integration scripts, 25 system-settings tests,
99 focused JavaScript tests and linting of 506 QML files passed. The desktop
package and ISO/source parity check built successfully. The actual staged
updater was exercised in disposable lifecycle VMs but did not reach Ready:
the offline fixture lacked bootstrap and ShellCheck outputs; carrying those
cached outputs allowed the prebuilt check to pass, then further missing
Nixpkgs build inputs failed to download (including libssh2 security patches).
The experimental fixture changes were discarded. No update was applied to
the workstation and no physical suspend/resume was tested.

## Battery history

Press the battery's line at the top of the Control Center for the last 24
hours: the charge at each hour's end as one line against 100%, 50% and 0%,
fainter where the laptop was asleep or off and the level is estimated, with
what it uses now and how long the screen was on. Pointing at an hour gives its
charge and how much it changed.

- The levels and the time on external power come from UPower's own charge
  record (`GetHistory`, read by `desktop/quickshell/scripts/battery-history.py`
  only while it is on screen). UPower keeps a week of it in `/var/lib/upower`
  across reboots, so the chart is full from the first day. States charging,
  fully charged and pending charge count as external power. UPower also adds
  a 0% row in the unknown state each time it starts; it is not a reading and
  is skipped.
- The screen-on time is the shell's own tally (`Common/BatteryHistory.qml`),
  kept on laptops from session start in
  `~/.local/state/cybexos/battery-history.json`. While someone is at the
  machine the screen counts as on; once the session is idle, Hyprland's DPMS
  state answers. A gap of more than three minutes between its once-a-minute
  records is a suspend and counts as neither.
- UPower records a reading only when the percentage changes. An hour
  without one that the shell saw awake kept its level (idle, or held at a
  charge limit). An hour without one that the shell did not see awake either
  was asleep or switched off: its bar is drawn faint, on the line between the
  readings either side, and pointing at it says the level is estimated.
  Before UPower's start rows were skipped, a reboot put a 0% reading in this
  line, and the hours after it looked like charging all day.
- "Battery used" adds up every drop, so charge used and charged back within
  the day still counts and can pass 100%.

`tests/quickshell/battery-history.test.cjs` covers the model and
`tests/nixos/test_battery_history.py` the helper against a stand-in `busctl`.
Neither reads a real battery.

## The battery is nearly empty

`Common/BatteryWarning.qml` warns twice, at UPower's own levels
(`/etc/UPower/UPower.conf`; 20% and 5% unless changed):

- **Low:** an ordinary message with how long there is left. It leaves by
  itself, and Focus holds it back like any other.
- **Critical:** one that stays until it is dismissed, also over Focus, quiet
  hours and a full-screen window. It says how long there is and what happens
  after that, and keeps both true while it is up.

Both offer **Save power** (the power-saver profile; not when it is on already,
or when there are no profiles) and **Fine for now**. Each is said once until
the battery has charged past the low level. The charger takes the message
away; unplugging a battery that is still nearly empty brings the critical one
back.

What happens at the end is UPower's answer (`GetCriticalAction`), not an
assumption. The time counts down to that moment (2% by default), not to 0%,
so it is shorter than the Control Center's. **On an ordinary Cybex OS
installation the computer turns off.** NixOS asks UPower for `HybridSleep`,
which writes memory to a swap disk; Cybex OS has compressed swap in memory
(zram) only, so UPower falls back to turning off. With swap on a disk large
enough to hibernate, the message says that the computer goes to sleep.

`tests/quickshell/battery-warning.test.cjs` covers the levels and the words,
and `tests/notifications.py` the messages, with a stand-in battery. No real
battery was run empty.

## Log out, restart and shut down

The Control Center, Software Update and Super+Shift+M all end the session
through `cybexos-session-action`. Before it logs out, restarts or shuts down,
it sends SIGTERM to the apps that own a window (`hyprctl clients`) and to tray
apps (the StatusNotifierWatcher's items), and waits up to five seconds for them
to exit. The shell and Hyprland stay up meanwhile. Without this, an app could
lose its Wayland connection before it had quit: 1Password crashed at every log
out or restart and opened its next start with a black "quit unexpectedly" box
(2026-12-03). An app still running after five seconds gets the session's usual
SIGTERM. A restart or shutdown started outside the desktop (the power button,
`systemctl poweroff` in a terminal) does not wait for apps.
