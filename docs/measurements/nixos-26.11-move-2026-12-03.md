# NixOS 26.11 move: nothing gets older (2026-12-03)

NixOS 26.11 was announced on 2026-12-03 (NixOS/nixpkgs#567567,
discourse.nixos.org/t/nixos-26-11-released/81616), with `nixos-26.11` at
`status = "stable"` in NixOS/infra's `channels.nix`. The move commit locks
`ddb397fda8b255035d717e1d2b9170f57a8edfc7` (lastModified 2026-12-02 10:48 UTC),
the head of both `refs/heads/nixos-26.11` and
`channels.nixos.org/nixos-26.11/git-revision` that day.

Ancestry (GitHub compare): the previous pin `2786a2a7` is 4,512 commits behind
it and 0 ahead; the recorded branch-off `8d7adf10` (`inputs.BRANCH_OFF`) is 838
behind and 0 ahead. So every machine on a published release moves strictly
forward.

Versions, evaluated on The Beast (`nix eval --impure` over both revisions,
`allowUnfree`; evaluation only, nothing built):

| Package | Pin (unstable `2786a2a7`) | 26.11 (`ddb397fd`) |
| --- | --- | --- |
| `linuxPackages_latest.kernel` | 7.3.5 | 7.3.7 |
| `linuxPackages.kernel` | 6.18.64 | 6.18.66 |
| NVIDIA `stable` / `production` | 595.112.07 | 620.73.04 |
| NVIDIA `legacy_580` | 580.196.07 | 580.196.07 |
| `linux-firmware` | 20261019 | 20261124 |
| `systemd` | 262 | 262.2 |
| `polkit` | 127 | 128 |
| `glib` / `gtk4` | 2.90.0 / 4.24.0 | 2.90.1 / 4.24.1 |
| `firefox` / `thunderbird` | 160.0.1 / 160.0 | 161.0 / 161.0 |
| `google-chrome` | 158.0.8127.36 | 158.0.8127.107 |
| `chromium` | 158.0.8127.36 | 158.0.8127.88 |
| `brave` | 1.100.58 | 1.100.59 |
| `podman` | 6.1.4 | 6.2.1 |
| `flatpak` | 1.18.4 | 1.18.6 |
| `git` / `gh` | 2.56.0 / 2.105.0 | 2.56.1 / 2.106.0 |
| `kitty` / `nodejs` / `tailscale` | 0.51.0 / 24.22.2 / 1.104.6 | 0.51.1 / 24.22.3 / 1.104.7 |

The same on both: Hyprland 0.57.2, Quickshell 0.3.2, Qt 6.12.0, Mesa 26.3.1,
PipeWire 1.6.11, WirePlumber 0.5.19, NetworkManager 1.58.1, Nix 2.35.6,
`zfs_2_4` 2.4.4, gnome-keyring 50.0, xdg-desktop-portal-hyprland 1.5.0,
Voxtype 1.1.1, whisper-cpp 1.9.5, matugen 4.2.0, hyprlock 0.9.7, hypridle
0.1.8, SDDM 0.21.0, 1Password 8.12.46, codex 0.171.0, opencode 2.3.0,
evolution-ews 3.62.0, gnome-online-accounts 3.58.1, fwupd 2.1.10, BlueZ 5.87,
Python 3.14.10, Plymouth, GRUB 2.14, Docker 29.9.3, thermald 2.5.13, Xwayland
24.1.15, uwsm 0.27.2, Ghostty 1.4.0. Both call themselves NixOS 26.11
"Zokor".

Result: no package that Cybex OS installs or offers gets older. The desktop's
reviewed runtime series (Quickshell 0.3, Qt 6.11–6.12, Hyprland 0.56–0.57)
still match. The changes people may notice are NVIDIA 595 → 620, kernel
7.3.7 and the newer firmware; they need hardware qualification.
