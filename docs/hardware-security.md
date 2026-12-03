# Hardware and security qualification

The target is fresh NixOS on non-Apple Intel/AMD x86_64 UEFI PCs, currently on
the nixos-26.11 branch since the move from nixos-unstable described in AGENTS.md.
Current implementation status is developmental. This document distinguishes declarations from tested
hardware support; no physical hardware was qualified during this implementation.

| Area | Native implementation | Qualification still required |
| --- | --- | --- |
| Generic desktop | Hyprland, Quickshell and Qt prebuilt from machine Nixpkgs; PipeWire, portals, Bluetooth, Gutenprint/free HPLIP printing and scanning, Orca/AT-SPI/speech-dispatcher, IBus typing booster, firmware/microcode, NetworkManager | Installed compositor/titlebar runtime, real login, suspend/resume, external displays and peripheral matrix |
| Encryption | LUKS2 root, ext4, separate ESP, zram; runtime ancestry verification gates automatic login | Encrypted fresh install/first boot, wrong/missing unlock, every persistent storage branch and swap |
| Login/authentication | Encrypted: SDDM automatic login once per verified boot, GNOME Keyring unlocked from the disk passphrase; otherwise and after logout, password login; fingerprint/FIDO2 alternatives for sudo, Polkit and lock with password fallback; no crash relogin | Physical readers/keys, PAM failure paths, keyring unlock and lock-before-suspend |
| Firewall | Enabled; LocalSend 53317 TCP/UDP and mDNS 5353 UDP only with local network services; gaming ports explicitly opt-in | Packet-level tests, VPN routing, application/container interactions |
| NVIDIA | NixOS packaged driver, explicit open-module choice, modesetting/power options | Representative supported GPUs, hybrid graphics/PRIME choices, suspend, signing with Secure Boot |
| Dell XPS 2026 | Exact DMI/SKU 0DB9/0DBA (XPS 14/16) and 0E53/0E54 (XPS 13), panel EDID and sensor gates; latest Nixpkgs kernel, panel PSR/Panel Replay quirks, CVS-after-amplifier load order, haptics, speaker filter, adaptive thermald and Intel LPMd ([matched laptops](laptop-support.md)) | All four SKUs, panel variants, audio routing/limiter, repeated suspend/hotplug, fingerprints |
| HP ZBook Ultra G1a | Exact vendor/board 8D01 match; stock amdgpu, ISP4 camera, CS35L54 audio and MT7925; PMF Smart PC off | Panels, audio, camera, s2idle resume, Wi-Fi/Bluetooth after sleep, BIOS settings |
| XPS processed camera | Unsupported; optional user-selected pinned Intel HAL/bins/icamerasrc and PSYS companion; native ISYS/core/CVS stay upstream; private-layout guard before PSYS load | A separately reviewed stock-kernel solution, current kernel BTF/private ABI, HAL paths, v4l2 relay, actual processed frames, camera privacy and suspend/resume |
| Secure Boot | Unsupported; the installer refuses while it is on and tells people to turn it off in the firmware settings, which it never does for them | A signing tool, signed installation media, safe enrollment, key backup/rotation/revocation, NVIDIA/camera module signing and physical boot qualification |

Secure Boot installation stops before erasure. Cybex OS carries no Secure Boot
signing tool: Lanzaboote was removed on 2026-11-28 because nothing could use it
yet (owner's decision). Bringing Secure Boot back means choosing and adding a
signing tool again, and completing signed media, enrollment and module signing,
before any machine may use it. A hardware profile match does not make it
supported. Existing firmware verification must not be disabled to get the
installer to boot. Signing keys would belong outside the store and source, with
root-only permissions.
The kernel must enforce the intended signing/lockdown policy, and installation
media must authenticate its external compressed system payload as well as its
boot executable. A signed UKI alone does not establish either property. No
Secure Boot or tamper-resistance qualification is claimed.

NVIDIA driver selection is independent of proprietary applications. Selecting
the driver permits only its required unfree NVIDIA packages even with the
proprietary application group disabled; the open kernel module still needs
proprietary userspace. PRIME offload keeps the integrated GPU as the desktop
renderer and exposes explicit offload for applications.

The XPS camera recipes retain the processed ISP path rather than presenting a
raw sensor node as a working camera. A sensor name or loaded driver is not
capture qualification. The guarded external companion must never shadow an
upstream core/ISYS/CVS module. An absent/unreviewed BTF layout refuses loading.
Do not extend a reviewed layout signature based only on a matching kernel
version. Compare compiled structure sizes/offsets and test actual frames.
On the selected physical camera system, explicitly run
`xps-ipu7-camera-frame-check --device /dev/video50` with the actual processed
relay device. It skips warm-up buffers and requires complete, changing frames
in memory. It never saves images or runs automatically; a static scene can
require moving an object to prove freshness. Its source fixtures do not
qualify physical capture.
On the currently selected Linux 7.3 kernel, the compiled stock BTF reports an
`ipu7_bus_device` size of 1008 bytes with `auxdrv` at offset 872. Neither
reviewed signature accepts this layout; Linux 7.2.11 has the same mismatch.
A task-local unstripped PSYS build matched the stock layout for eight inspected
structures, but the ninth could not be parsed and no processed frames were
available. That probe does not authorize extending the signature. The managed
ABI service fails closed and blocks camera initialization on this configuration;
update health reports it without holding back updates. This is a concrete XPS camera release
blocker for any claim of processed camera support, despite the optional camera
system building successfully. Do not disable the guard. The official stock XPS
configuration leaves the camera off and declares it unsupported. Other named
features can be physically accepted with that exclusion explicitly recorded;
this does not qualify the camera or Secure Boot.

The relay retains the `ov08x40-uf` sensor, 180-degree rotation and 1920x1080
NV12 output. Initialization acquires CVS before probing the sensor; suspend
quiesces the relay and resume reruns initialization without unloading upstream
core, ISYS or CVS. Raw ISYS nodes lose the desktop uaccess grant before seat
ACL processing. These declarations still require privacy and capture tests.

Pinned vendor camera sources need requalification at every relevant kernel/HAL
change and should be removed when Nixpkgs supplies the full processed stack.

All enabled Cybex OS systems and installation media retain the exact `linuxPackages_latest` kernel from
the selected machine Nixpkgs source, with no Cybex kernel patches, forks,
custom configuration/rebuilds or package overlays. The evaluation check compares
derivation identity, including the installer and its installed payload; equal
version strings do not establish identity. ZFS's module-package-set extension
and ordinary packaged external modules such as NVIDIA do not modify the kernel
itself and keep their local-build allowance. A kernel missing from the cache
must stop staging before compilation, even when listed as an expected build
or marked local-only. Personal declarations and locks must not be rewritten to
pass the check. This is a product policy check, not a sandbox for hostile Nix
expressions or a replacement for module-signing trust.

The flake's `kernel-policy` check reads every approved profile ID from
`lifecycle/cybexos/hardware-profiles.json` and evaluates it with the full shared
module, alongside the default system, installer/payload, existing exact
XPS/ZBook profiles and NVIDIA choices. The runtime assertion applies even when no hardware profile is selected,
including cached or locally present custom kernels. The `hardware-profiles` check tests
individual settings, personal opt-outs and unchanged power/boot policy.

Hardware-sensitive releases need focused source tests, kernel identity and
installer parity evaluation, affected system/external-module builds, and the
real staged-updater prebuilt check. Repeat physical tests for the affected
display/GPU, audio, networking, sleep/power and authentication paths on each
claimed model/variant. Record source identities, firmware, feature results and
unsupported features using the [laptop acceptance checklist](laptop-support.md#accepting-a-physical-laptop-result).
Detection and successful evaluation/builds only establish declarations; mark
an untested profile experimental. A physical result can accept a listed set of
features while excluding the XPS camera. It cannot remove separate security
release blockers or claim whole-device support from partial evidence.

The exact XPS profile enables adaptive thermald alongside Power Profiles
Daemon and Nixpkgs' prebuilt `intel-lpmd` (which replaced the earlier pinned
source build and now tracks Nixpkgs; it has not yet been re-qualified on
physical XPS hardware, and the XPS 13 `0E53` SKU stays excluded until tested —
note this in the next release notes).
Its platform checks remain intact. The Panther Lake (M204) policy is Intel's
with its automatic low-power mode on in Balanced and Power Saver: idle work
stays on the low-power cores and the policy sets the SoC power slider, while
PPD keeps EPP/EPB ([laptop support](laptop-support.md#why-each-xps-quirk-exists)).
Do not infer measured power savings from the daemon being installed. LPMd,
thermald and camera initialization participate in system health checks when
applicable; power, thermal safety and repeated sleep require physical tests.

AppArmor, restricted kernel inspection/ptrace, sudo authentication and Polkit
remain enabled; sudo stops asking only when the person turns on
[Sudo without password](sudo.md). The replaced system qualified SELinux in
enforcing mode.
Enabling AppArmor on NixOS does not reproduce that broad mandatory access
control policy: the current explicit application exception supports Chromium
user namespaces and is not equivalent service/application confinement. A
reviewed native confinement policy, enforced-profile/process coverage and
negative access tests are still required before release. Do not report the
AppArmor enable flag as security parity. This is a separate security release
blocker alongside Secure Boot. Login passwords are initialized through stdin in the target;
subsequent `passwd` changes persist across rebuilds. No login password/hash is
embedded in Nix source. Runtime VPN/credential files use root-private paths or
NetworkManager's persistent secret storage. Nix evaluation/build logs can contain
administrator-supplied module text: keep secrets out of declarations as well as
out of Git. The updater shows private logs only to an administrator: one at the computer
(an active local `wheel` session) or after administrator authentication.

Settings enrolls/removes fingerprints and security-key credentials through their
persistent APIs. Authentication policy belongs to personal NixOS modules:
set `cybexos.authentication.fingerprint = true;` or `false`, then preview with
`cybex update stage local` and apply the reviewed transaction. Settings displays
the active policy without offering a switch that bypasses the staged lifecycle.
The exception is **Sudo without password** ([sudo](sudo.md)): every generation
declares the sudoers include it uses, and Settings owns only whether the
primary user's one NOPASSWD rule exists, through an authenticated helper.
Firmware has a separate explicit action in the Update drawer; its device writes
are outside Nix generations and cannot be undone by a system rollback.

NetworkManager's OpenVPN, OpenConnect, SSH and maintained Libreswan plugins are
included. Libreswan supplies Cisco-compatible IKEv1/IPsec, as recommended by
[GNOME's security notice](https://blogs.gnome.org/mcatanzaro/2026/09/15/privilege-escalation-vulnerabilities-in-networkmanager-plugins/).
The archived networkmanager-vpnc 1.4.0 remains vulnerable to
CVE-2026-91840/91841 and is excluded; insecure packages are not globally
permitted. Real Cisco gateway authentication, routing, DNS and reconnect still
require qualification. The native wrapped T3 Code AppImage builds but needs runtime
qualification; native titlebar/compositor integration is still being completed.
Connected account services have native declarations; their real
account/credential flows remain unqualified. Installing a related
command is not proof of product parity. See the current
[validation record](validation.md).
