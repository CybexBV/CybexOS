#!/usr/bin/env python3
"""End-to-end QEMU/KVM qualification suite for transactional Arch Linux Cybex OS.

Drives a disposable Arch Btrfs (+ LUKS2 or plain) UEFI VM through all seven
Council Phase 1 acceptance gates, or runs daily Arch canary staging against a
dated mirror snapshot (`--mode canary`).

All VM disks, OVMF vars, QMP sockets, TMPDIR, and XDG_RUNTIME_DIR stay inside
`--work-dir` (or `$AGENT_RESOURCE_WORKSPACE`), never `/run/user/<uid>`.
"""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, nullcontext
import json
from pathlib import Path
import shlex
import sys
import tempfile
import time
from typing import Any

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

from vm_harness import (  # noqa: E402
    ARCHIVE,
    CANARY_USER_AGENT,
    DEFAULT_PASSWORD,
    DEFAULT_USERNAME,
    MIRROR_SUFFIX,
    VM_EOF,
    ArchVM,
    BaselineError,
    GuestCommandError,
    InfraError,
    HarnessError,
    LocalArchRepoServer,
    VMWorkspace,
    archive_snapshot,
    create_canary_trial,
    create_qcow2,
)

GATE_ORDER: tuple[str, ...] = (
    'boot-layout',
    'rolling-upgrade-confirm',
    'unconfirmed-trial-fallback',
    'rollback-password-continuity',
    'dkms-fail-closed',
    'power-loss-recovery',
    'space-exhaustion-guard',
)

CANARY_GATES: tuple[str, ...] = (
    'boot-layout',
    'rolling-upgrade-confirm',
)

ENTRY_PREFIX = 'cybexos-generations>cybexos-arch-'
SERIAL_CONSOLE = 'console=ttyS0,115200n8'


def arch_entry_id(root_id: str) -> str:
    return ENTRY_PREFIX + root_id


def read_grubenv(vm: ArchVM) -> dict[str, str]:
    script = (
        "python3 - <<'PY'\n"
        'import json\n'
        'from pathlib import Path\n'
        "lines = Path('/efi/EFI/CybexOS/grubenv').read_text(encoding='utf-8').splitlines()[1:]\n"
        'env = {\n'
        "    k: v for line in lines if '=' in line and not line.startswith('#')\n"
        "    for k, v in [line.split('=', 1)]\n"
        '}\n'
        'print(json.dumps(env))\n'
        'PY'
    )
    return vm.run_json(script, timeout=60)


def read_status(vm: ArchVM) -> dict[str, Any]:
    return vm.run_json('cybex update status --json', timeout=120)


def active_root_id(vm: ArchVM) -> str:
    script = (
        "python3 - <<'PY'\n"
        'import json, re\n'
        'from pathlib import Path\n'
        "text = Path('/proc/self/mountinfo').read_text(encoding='utf-8')\n"
        'found = ""\n'
        'for line in text.splitlines():\n'
        "    if ' - ' not in line:\n"
        '        continue\n'
        "    left, right = line.split(' - ', 1)\n"
        '    lp, rp = left.split(), right.split()\n'
        "    if len(lp) >= 6 and len(rp) >= 3 and lp[4] == '/' and rp[0] == 'btrfs':\n"
        "        m = re.search(r'(?:^|,)subvol=/?([^,\\s]+)', rp[2])\n"
        '        if m:\n'
        "            found = m.group(1).lstrip('/')\n"
        'print(json.dumps({"subvol": found}))\n'
        'PY'
    )
    subvol = vm.run_json(script, timeout=60)['subvol']
    if not subvol.startswith('@roots/'):
        raise HarnessError(f'Active root subvolume is not under @roots/: {subvol!r}')
    return subvol[len('@roots/'):]


def list_root_snapshots(vm: ArchVM) -> list[str]:
    script = (
        "python3 - <<'PY'\n"
        'import json, subprocess, tempfile\n'
        'from pathlib import Path\n'
        'src = subprocess.check_output(\n'
        "    ['findmnt', '-n', '-o', 'SOURCE', '--target', '/'], text=True,\n"
        ").strip().split('[')[0]\n"
        'with tempfile.TemporaryDirectory(prefix="qa-btrfs-") as tmp:\n'
        "    subprocess.run(['mount', '-t', 'btrfs', '-o', 'subvolid=5', src, tmp], check=True)\n"
        '    try:\n'
        "        roots = Path(tmp) / '@roots'\n"
        '        names = (\n'
        '            sorted(p.name for p in roots.iterdir() if p.is_dir())\n'
        '            if roots.is_dir() else []\n'
        '        )\n'
        '    finally:\n'
        "        subprocess.run(['umount', tmp], check=False)\n"
        'print(json.dumps(names))\n'
        'PY'
    )
    return list(vm.run_json(script, timeout=60))


def wait_update_state(
    vm: ArchVM,
    expected: tuple[str, ...],
    *,
    timeout: int = 1800,
    previous_tx: str | None = None,
    poll_seconds: float = 2.0,
) -> dict[str, Any]:
    deadline = time.monotonic() + timeout
    last: dict[str, Any] = {}
    while time.monotonic() < deadline:
        last = read_status(vm)
        tx = last.get('transaction')
        state = str(last.get('state', ''))
        if previous_tx and tx == previous_tx and state not in expected:
            time.sleep(poll_seconds)
            continue
        if state in expected:
            return last
        if state in ('failed', 'rolled-back', 'interrupted', 'held', 'recovery-failed') and state not in expected:
            extra = ''
            if state == 'recovery-failed':
                _, diag = vm.command(
                    "python3 - <<'PY'\n"
                    'from pathlib import Path\n'
                    "p = Path('/efi/EFI/CybexOS/grubenv')\n"
                    "if p.exists():\n"
                    "    raw = p.read_bytes()\n"
                    "    print('grubenv len:', len(raw), 'head:', repr(raw[:300]), 'tail:', repr(raw.rstrip(b'#')[-200:]))\n"
                    "else:\n"
                    "    print('grubenv missing')\n"
                    'PY\n'
                    'ls -la /efi/EFI/CybexOS 2>&1 || true\n'
                    'journalctl -b -u "systemd-fsck*" -u cybexos-boot-started.service -u cybexos-recover.service -n 40 --no-pager 2>&1 || true',
                    timeout=30, check=False,
                )
                extra = f'\n--- recovery-failed diagnostics ---\n{diag}'
            raise HarnessError(
                f'Update entered unexpected terminal state {state!r}: {json.dumps(last)[:2000]}{extra}'
            )
        time.sleep(poll_seconds)
    raise HarnessError(
        f'Timed out waiting for update state {expected}; last status: {json.dumps(last)[:2000]}'
    )


def request_stage(vm: ArchVM, scope: str = 'local') -> str | None:
    try:
        previous = read_status(vm).get('transaction')
    except Exception as error:
        raise BaselineError(f'Cannot read pre-stage update status: {error}') from error
    vm.run_stdout(f'cybex update stage {shlex.quote(scope)} --json', timeout=180)
    return str(previous) if previous else None


def dismiss_if_finished(vm: ArchVM) -> None:
    status = read_status(vm)
    tx = status.get('transaction')
    if tx and status.get('state') in (
        'failed', 'interrupted', 'rolled-back', 'ready', 'stale', 'held',
    ):
        vm.command(f'cybex update discard {shlex.quote(str(tx))} --json', timeout=120, check=False)


def configure_guest_staging_sources(
    vm: ArchVM,
    repo_server: LocalArchRepoServer | None,
) -> dict[str, Any]:
    """Point the disposable guest's mirrorlist and/or `[cybexos]` repo at `repo_server`."""
    if repo_server is None:
        return {'configured': False}
    configured: dict[str, Any] = {'configured': True}
    mirror = repo_server.guest_mirror_url if repo_server.mirror_url else 'https://geo.mirror.pkgbuild.com/$repo/os/$arch'
    vm.upload_file('/etc/pacman.d/mirrorlist', f'Server = {mirror}\n', mode='0644')
    configured['mirrorUrl'] = mirror
    if repo_server.repo_dir is not None:
        script = (
            "python3 - <<'PY'\n"
            'from pathlib import Path\n'
            'import re\n'
            f'url = {repo_server.guest_repo_url!r}\n'
            "path = Path('/etc/pacman.conf')\n"
            "text = path.read_text(encoding='utf-8')\n"
            "lines = text.splitlines()\n"
            'out, in_cybexos, replaced = [], False, False\n'
            'for line in lines:\n'
            '    s = line.strip()\n'
            "    if s.startswith('[') and s.endswith(']'):\n"
            "        in_cybexos = s == '[cybexos]'\n"
            '        out.append(line)\n'
            '        continue\n'
            "    if in_cybexos and re.match(r'^Server\\s*=', s):\n"
            '        if not replaced:\n'
            '            out.append(f"Server = {url}")\n'
            '            replaced = True\n'
            '        continue\n'
            '    out.append(line)\n'
            "path.write_text('\\n'.join(out) + '\\n', encoding='utf-8')\n"
            'PY'
        )
        vm.run_stdout(script, timeout=60)
        configured['repoUrl'] = repo_server.guest_repo_url
    return configured


class InstallError(HarnessError):
    """The live ISO reached the installer, which failed on the requested pair."""


def install_arch_from_iso(
    vm: ArchVM,
    *,
    encrypted: bool,
    proprietary: bool = False,
    username: str = DEFAULT_USERNAME,
    password: str = DEFAULT_PASSWORD,
    repo_server: LocalArchRepoServer | None = None,
    rolling: bool = False,
) -> dict[str, Any]:
    """Perform an unattended fresh Arch Linux installation from the shared live ISO."""
    plan: dict[str, Any] = {
        'base': 'arch',
        'disk': '/dev/vda',
        'serial': vm.disk_serial,
        'hostname': 'cybexos-arch-qa',
        'username': username,
        'timezone': 'UTC',
        'locale': 'en_US.UTF-8',
        'keyboard': 'us',
        'encrypted': encrypted,
        'autoLogin': encrypted,
        'nvidiaOpen': True,
        'serialConsole': True,
        'features': {
            'developer': False,
            'proprietary': proprietary,
            'steam': False,
            'docker': False,
            'connectedWidgets': False,
        },
    }
    vm.upload_file('/run/qa-arch-plan.json', json.dumps(plan) + '\n', mode='0600')
    secrets = json.dumps({'password': password})
    env_parts = [f'CYBEXOS_EXTRA_KERNEL_PARAMS={SERIAL_CONSOLE}']
    if repo_server is not None and (repo_server.repo_dir or (rolling and repo_server.baseline_repo_dir)):
        repo = repo_server.guest_baseline_repo_url if rolling else repo_server.guest_repo_url
        env_parts.append(f'CYBEXOS_ARCH_REPO_URL={shlex.quote(repo)}')
    if repo_server is not None and (rolling or repo_server.mirror_url):
        mirror = repo_server.guest_baseline_url if rolling else repo_server.guest_mirror_url
        env_parts.append(f'CYBEXOS_ARCH_MIRROR={shlex.quote(mirror)}')
    if repo_server is not None and repo_server.ca_path:
        env_parts.append('CYBEXOS_TEST_CA_FILE=/run/qa-ca.pem')
    env_prefix = 'env ' + ' '.join(env_parts) + ' '
    with repo_server.baseline_channels() if rolling and repo_server else nullcontext():
        if rolling and repo_server and repo_server.baseline_repo_dir and vm.test_keys:
            # Independently signed VM bundles have different disposable keys.
            # The next boot restores the candidate map from vm.test_keys.
            keys = repo_server.baseline_repo_dir.parent / 'trust-keys.json'
            if keys.is_file():
                vm.upload_file('/run/cybexos/trust-keys.json', keys.read_bytes())
        try:
            vm.run_stdout(
                'systemctl stop cybexos-installer-ui.service cybexos-installerd.service || true\n'
                f'{env_prefix}cybexos-install --plan-file /run/qa-arch-plan.json --secrets-fd 3 '
                '--development-source "$(cat /etc/cybexos/installer-source)" '
                f'3< <(printf %s {shlex.quote(secrets)})',
                timeout=10800,
            )
        except GuestCommandError as error:
            log_tail = ''
            try:
                _, log_tail = vm.command(
                    'tail -n 120 /run/cybexos-installer.log 2>/dev/null || true',
                    timeout=30, check=False,
                )
            except Exception:
                pass
            detail = f'{error}\n--- /run/cybexos-installer.log ---\n{log_tail}' if log_tail else str(error)
            if rolling and repo_server and repo_server.baseline_repo_dir:
                raise BaselineError(f'Cannot install the passing baseline: {detail}') from error
            raise InstallError(detail) from error
        except Exception as error:
            is_baseline = bool(rolling and repo_server and repo_server.baseline_repo_dir)
            is_timeout = isinstance(error, TimeoutError) or type(error).__name__ == 'TIMEOUT'
            alive, exit_status, signal_status = _reap_process_status(
                vm, wait_seconds=5.0 if isinstance(error, VM_EOF) else 0.0,
            )
            if is_timeout and alive:
                if is_baseline:
                    raise BaselineError(f'Baseline installer timed out: {error}') from error
                raise InstallError(f'Candidate installer timed out: {error}') from error
            # With `-no-reboot`, a guest reboot/triple-fault makes QEMU exit cleanly with status 0.
            if not alive and exit_status == 0 and signal_status is None:
                if is_baseline:
                    raise BaselineError(f'Baseline guest rebooted/crashed during install: {error}') from error
                raise InstallError(f'Candidate guest rebooted/crashed during install: {error}') from error
            raise InfraError(f'Installer did not return a guest exit status: {error}') from error
    result = {'result': 'passed', 'base': 'arch', 'encrypted': encrypted}
    if rolling and repo_server is not None:
        result['baselineUrl'] = repo_server.baseline_url
    return result


# ---- Council Phase 1 Acceptance Gates ---------------------------------------

def gate_boot_layout(vm: ArchVM, *, encrypted: bool) -> dict[str, Any]:
    """Gate 1: Verify UEFI standalone GRUB, Btrfs subvolume layout, LUKS2, and pacman DBPath."""
    check_script = (
        "python3 - <<'PY'\n"
        'import json, re, subprocess\n'
        'from pathlib import Path\n'
        'mountinfo = Path("/proc/self/mountinfo").read_text(encoding="utf-8")\n'
        'mounts = {}\n'
        'for line in mountinfo.splitlines():\n'
        '    if " - " not in line:\n'
        '        continue\n'
        '    left, right = line.split(" - ", 1)\n'
        '    lp, rp = left.split(), right.split()\n'
        '    if len(lp) >= 6 and len(rp) >= 3:\n'
        '        subvol = ""\n'
        '        m = re.search(r"(?:^|,)subvol=/?([^,\\s]+)", rp[2])\n'
        '        if m:\n'
        '            subvol = m.group(1).lstrip("/")\n'
        '        mounts[lp[4]] = {"fstype": rp[0], "subvol": subvol}\n'
        'pacman_conf = Path("/etc/pacman.conf").read_text(encoding="utf-8")\n'
        'sections = re.findall(r"^\\[([^\\]]+)\\]", pacman_conf, re.M)\n'
        'db_pat = r"^DBPath\\s*=\\s*/usr/lib/sysimage/pacman\\s*$"\n'
        'db_path = bool(re.search(db_pat, pacman_conf, re.M))\n'
        'cmdline = Path("/proc/cmdline").read_text(encoding="utf-8").strip()\n'
        'mk_path = Path("/etc/mkinitcpio.conf")\n'
        'mkinitcpio = mk_path.read_text(encoding="utf-8") if mk_path.is_file() else ""\n'
        'efiboot = subprocess.run(["efibootmgr"], text=True, capture_output=True).stdout\n'
        'mount_keys = ("/", "/efi", "/var", "/home", "/var/log", "/var/cache/pacman/pkg")\n'
        'print(json.dumps({\n'
        '    "grubEfi": Path("/efi/EFI/CybexOS/grubx64.efi").is_file(),\n'
        '    "fallbackEfi": Path("/efi/EFI/BOOT/BOOTX64.EFI").is_file(),\n'
        '    "grubCfg": Path("/efi/EFI/CybexOS/grub.cfg").is_file(),\n'
        '    "grubenv": Path("/efi/EFI/CybexOS/grubenv").is_file(),\n'
        '    "mounts": {k: mounts.get(k) for k in mount_keys},\n'
        '    "dbPathConfigured": db_path,\n'
        '    "localDbExists": Path("/usr/lib/sysimage/pacman/local").is_dir(),\n'
        '    "repoOrder": sections,\n'
        '    "cmdline": cmdline,\n'
        '    "params": json.loads(Path("/etc/cybexos/machine.json").read_text()).get("extraKernelParams", []),\n'
        '    "hasSdEncrypt": "sd-encrypt" in mkinitcpio,\n'
        '    "efiboot": efiboot,\n'
        '}))\n'
        'PY'
    )
    info = vm.run_json(check_script, timeout=120)
    if SERIAL_CONSOLE not in info['params'] or SERIAL_CONSOLE not in info['cmdline'].split():
        raise HarnessError('Missing persistent Arch VM serial console')
    for key in ('grubEfi', 'fallbackEfi', 'grubCfg', 'grubenv'):
        if not info[key]:
            raise HarnessError(f'Missing required standalone GRUB artifact: {key}')
    mounts = info['mounts']
    root_mount = mounts.get('/') or {}
    if (root_mount.get('fstype') != 'btrfs'
            or not str(root_mount.get('subvol', '')).startswith('@roots/')):
        raise HarnessError(f'Root is not mounted from Btrfs @roots/<id>: {root_mount}')
    expected_subvols = {
        '/var': '@var',
        '/home': '@home',
        '/var/log': '@var_log',
        '/var/cache/pacman/pkg': '@var_cache_pacman',
    }
    for mount_point, expected_subvol in expected_subvols.items():
        actual = mounts.get(mount_point) or {}
        if actual.get('fstype') != 'btrfs' or actual.get('subvol') != expected_subvol:
            raise HarnessError(
                f'Expected {mount_point} on Btrfs subvolume {expected_subvol}, got {actual}'
            )
    if not info['dbPathConfigured'] or not info['localDbExists']:
        raise HarnessError('pacman DBPath=/usr/lib/sysimage/pacman is not active')
    sections = info['repoOrder']
    if ('core' not in sections or 'extra' not in sections or 'cybexos' not in sections
            or not (sections.index('core') < sections.index('extra') < sections.index('cybexos'))):
        raise HarnessError(f'Unexpected pacman repo order: {sections}')
    if encrypted:
        if 'rd.luks.name=' not in info['cmdline'] or not info['hasSdEncrypt']:
            raise HarnessError(
                f'Encrypted Arch boot missing sd-encrypt/rd.luks.name: {info["cmdline"]}'
            )
        vm.run_stdout('cryptsetup status cryptroot >/dev/null && cybexos-verify-encryption',
                      timeout=60)
    else:
        vm.run_stdout('! cybexos-verify-encryption', timeout=60)
    return {
        'result': 'passed',
        'rootSubvol': root_mount['subvol'],
        'encrypted': encrypted,
        'repoOrder': sections,
    }


TRIAL_PACKAGE = 'cybexos-boot-theme'


def install_upgrade_fixture(vm: ArchVM) -> None:
    """Repackage the installed, data-only boot theme as an older VM-only generation."""
    # Staging regenerates pacman.conf from machine.json. The upgrade must come
    # from the real signed candidate, so only gen/1 uses a temporary repository.
    vm.run_stdout(r"""
        set -eu -o pipefail
        umask 022
        repo=/run/cybexos-qa/gen/1
        pkg=cybexos-boot-theme
        mkdir -p "$repo/usr/share" /usr/local/share
        cd "$repo"
        pacman -Q "$pkg" > /usr/local/share/cybexos-qa-target
        pacman -Qlq "$pkg" | sed 's,^/,,' > files
        mapfile -t files < files
        test "${#files[@]}" -gt 0
        echo baseline > usr/share/cybexos-qa-baseline
        printf 'pkgname = %s\npkgver = 0-1\npkgdesc = VM baseline theme\narch = any\n' "$pkg" > .PKGINFO
        archive="$pkg-0-1-any.pkg.tar.zst"
        bsdtar --no-recursion --zstd -cf "$archive" .PKGINFO usr/share/cybexos-qa-baseline \
            -C / "${files[@]}"
        export GNUPGHOME
        GNUPGHOME=$(mktemp -d /run/qa-gpg.XXXXXX)
        trap 'rm -rf "$GNUPGHOME"' EXIT
        gpg --batch --pinentry-mode loopback --passphrase '' --quick-generate-key \
            'Disposable VM fixture <qa@example.invalid>' ed25519 sign 1d
        key=$(gpg --batch --with-colons --list-keys | awk -F: '$1=="fpr" {print $10; exit}')
        gpg --batch --export "$key" > "$GNUPGHOME/public.gpg"
        pacman-key --add "$GNUPGHOME/public.gpg"
        pacman-key --lsign-key "$key"
        gpg --batch --detach-sign "$archive"
        repo-add --sign --key "$key" --include-sigs qa.db.tar.gz "$archive"
        sed '/^\[core\]/,$d' /etc/pacman.conf > /run/qa-pacman.conf
        printf '\n[qa]\nSigLevel = Required DatabaseRequired\nServer = file://%s\n' \
            "$repo" >> /run/qa-pacman.conf
        pacman --config /run/qa-pacman.conf -Sy --noconfirm "$pkg"
        pacman-key --delete "$key"
        test "$(pacman -Q "$pkg")" = "$pkg 0-1"
        test -f /usr/share/cybexos-qa-baseline
    """, timeout=180)


def installed_packages(vm: ArchVM) -> dict[str, str]:
    return vm.run_json("""python3 - <<'PY'
import json, subprocess
lines = subprocess.check_output(['pacman', '-Q'], text=True).splitlines()
print(json.dumps(dict(line.split() for line in lines)))
PY""", timeout=120)


def synced_arch_packages(vm: ArchVM, mirror_url: str, *, include_cybexos: bool = False) -> dict[str, str]:
    """Compare pacman's actual sync databases with the requested dated archive."""
    target = archive_snapshot(mirror_url)
    repos = ['core', 'extra', 'cybexos'] if include_cybexos else ['core', 'extra']
    return vm.run_json(f"""python3 - <<'PY'
import hashlib, json, pathlib, subprocess, urllib.request
for repo in ('core', 'extra'):
    path = pathlib.Path('/usr/lib/sysimage/pacman/sync') / (repo + '.db')
    url = {target!r} + '/' + repo + '/os/x86_64/' + path.name
    request = urllib.request.Request(url, headers={{'User-Agent': {CANARY_USER_AGENT!r}}})
    with urllib.request.urlopen(request, timeout=120) as response, path.open('rb') as db:
        if hashlib.file_digest(response, 'sha256').digest() != hashlib.file_digest(db, 'sha256').digest():
            raise SystemExit('Pacman sync database differs from ' + url)
lines = subprocess.check_output(['pacman', '-Sl', *{repos!r}], text=True).splitlines()
# Keep the first repository's version so [core]/[extra] always take precedence over [cybexos].
packages = {{}}
for _, name, version, *_ in map(str.split, lines):
    packages.setdefault(name, version)
print(json.dumps(packages))
PY""", timeout=300)


def upgraded_package(vm: ArchVM, before: dict[str, str], *, fixture: bool = False,
                     archive_url: str | None = None, include_cybexos: bool = False) -> dict[str, str]:
    """Check all available Arch upgrades, or require the day-zero fixture to advance."""
    after = installed_packages(vm)
    if archive_url:
        synced = synced_arch_packages(vm, archive_url, include_cybexos=include_cybexos)
        upgrade = None
        for name in sorted(before.keys() & synced.keys()):
            old, target = before[name], synced[name]
            if old == target or int(vm.run_stdout(shlex.join(['vercmp', target, old]), timeout=30)) <= 0:
                continue
            if after.get(name) != target:
                raise HarnessError(f'Arch upgrade missing for {name}: expected {target}, got {after.get(name)}')
            if upgrade is None:
                upgrade = {'name': name, 'before': old, 'after': target}
        # A quiet day or optional-only generation bump still proves pacman synced target DBs.
        return upgrade or {'verifiedArchive': archive_url, 'availableUpgrades': 'none'}
    if fixture:
        if before.get(TRIAL_PACKAGE) != '0-1' or after.get(TRIAL_PACKAGE) in (None, '0-1'):
            raise HarnessError('The VM baseline boot theme did not upgrade')
        vm.run_stdout('test ! -e /usr/share/cybexos-qa-baseline && '
                      'test "$(pacman -Q cybexos-boot-theme)" = "$(cat /usr/local/share/cybexos-qa-target)"',
                      timeout=30)
        before = {TRIAL_PACKAGE: before[TRIAL_PACKAGE]}
    for name in sorted(before.keys() & after.keys()):
        old, new = before[name], after[name]
        if old != new and int(vm.run_stdout(shlex.join(['vercmp', new, old]), timeout=30)) > 0:
            return {'name': name, 'before': old, 'after': new}
    raise HarnessError('No installed package version increased in the trial root')


def confirm_trial(vm: ArchVM, *, encrypted: bool, password: str) -> None:
    wait_update_state(vm, ('awaiting-login',), timeout=300)
    vm.run_stdout('cybexos-health system', timeout=180)
    vm.login_desktop(encrypted=encrypted, password=password)
    vm.run_stdout('cybex update confirm --json', timeout=300)
    wait_update_state(vm, ('done',), timeout=300)


def generation_identity(path: Path) -> tuple[int, str]:
    """Read the identity from the same signed envelope the guest authenticated."""
    envelope = json.loads(path.read_bytes())
    payload = json.loads(envelope['payload'])
    return payload['serial'], payload['repoUrl'].rstrip('/')


def check_baseline(vm: ArchVM, server: LocalArchRepoServer) -> None:
    try:
        machine = vm.run_json('cat /etc/cybexos/machine.json', timeout=30)
        state = vm.run_json('cat /var/lib/cybexos/arch-manifest-state.json', timeout=30)
        channel = machine['channel']
        serial = state['channels'][channel]
        url = machine['cybexosRepoUrl'].rstrip('/')
        date = server.baseline_url.removeprefix(ARCHIVE).replace('/', '-')
        if server.canary_channel:
            path = server.baseline_repo_dir.parent / 'channels' / f'{server.canary_channel}.json'
            matches = channel == server.canary_channel and (serial, url) == generation_identity(path)
        else:
            matches = serial == 1 and url.endswith('/gen/1/x86_64')
        matches = matches and state['testedSnapshotDates'][channel] == date
    except Exception as error:
        raise BaselineError(f'Cannot verify the installed baseline: {error}') from error
    if not matches:
        raise BaselineError('Installed generation or snapshot differs from the baseline pair')


def gate_rolling_upgrade_confirm(
    vm: ArchVM,
    *,
    encrypted: bool,
    password: str,
    repo_server: LocalArchRepoServer | None = None,
    screenshots: Path | None = None,
) -> dict[str, Any]:
    """Gate 2: Stage & apply a rolling upgrade, trial-boot into new root, confirm saved_entry."""
    try:
        configure_guest_staging_sources(vm, repo_server)
        vm.run_stdout('cybex update automatic prepare off --json', timeout=60)
        vm.run_stdout('cybex update automatic confirm off --json', timeout=60)

        fixture = vm.fresh_install and repo_server is not None and repo_server.baseline_repo_dir is None
        if fixture:
            install_upgrade_fixture(vm)
        archive_url = None
        include_cybexos = False
        if repo_server is not None and repo_server.baseline_repo_dir is not None:
            if (repo_server.mirror_url
                    and repo_server.mirror_url.startswith(ARCHIVE)
                    and repo_server.baseline_url <= repo_server.mirror_url):
                archive_url = repo_server.mirror_url
                include_cybexos = True
            check_baseline(vm, repo_server)
        before_root = active_root_id(vm)
        before_kernel = vm.run_stdout('uname -r', timeout=30).strip()
        before_packages = installed_packages(vm)
        if archive_url:
            # The update is what is tested here, not Arch's archive.
            repo_server.prepare_update(before_packages)
    except Exception as error:
        raise BaselineError(f'Cannot prepare the rolling baseline: {error}') from error

    scope = 'both' if repo_server is not None else 'upstream'
    previous_tx = request_stage(vm, scope)
    staged = wait_update_state(vm, ('ready',), timeout=3600, previous_tx=previous_tx)
    tx_id = staged['transaction']
    token = staged['reviewToken']

    vm.run_stdout(
        f'cybex update apply {shlex.quote(tx_id)} {shlex.quote(token)} --json',
        timeout=600,
    )
    applied = wait_update_state(vm, ('awaiting-boot',), timeout=300)
    pending = vm.run_json('cat /var/lib/cybexos/pending.json', timeout=60)
    candidate_root = pending['snapshotId']
    if SERIAL_CONSOLE not in pending['kernelParams']:
        raise HarnessError('Trial GRUB entry lost the serial console')
    if repo_server is not None and repo_server.mirror_url and repo_server.mirror_url.startswith(ARCHIVE):
        expected = repo_server.mirror_url + MIRROR_SUFFIX
        if ((repo_server.canary_channel and pending['channel'] != repo_server.canary_channel)
                or pending['mirror'] != expected
                or pending.get('testedSnapshotUrl') != expected):
            raise HarnessError('Staged channel or snapshot differs from the requested target')
        serial = pending.get('manifestSerial')
        url = pending.get('manifestRepoUrl', '').rstrip('/')
        if repo_server.canary_channel:
            pin = repo_server.channels_dir / f'{repo_server.canary_channel}.json'
            if pin.is_file() and (serial, url) != generation_identity(pin):
                raise HarnessError('Staged generation differs from the signed canary target')
        elif repo_server.baseline_repo_dir and (serial != 2 or not url.endswith('/gen/2/x86_64')):
            raise HarnessError('Staged generation differs from the candidate pair')
    if candidate_root == before_root:
        raise HarnessError(f'Staged update did not allocate a new root snapshot ({before_root})')

    grubenv = read_grubenv(vm)
    if (grubenv.get('saved_entry') != arch_entry_id(before_root)
            or grubenv.get('next_entry') != arch_entry_id(candidate_root)):
        raise HarnessError(f'Unexpected trial grubenv after apply: {grubenv}')

    vm.reboot(encrypted=encrypted, password=password)
    if screenshots is not None:
        vm.screenshot(screenshots / 'trial-boot.png')

    trial_root = active_root_id(vm)
    if trial_root != candidate_root:
        raise HarnessError(
            f'Trial boot started @roots/{trial_root}, expected @roots/{candidate_root}'
        )
    after_boot_env = read_grubenv(vm)
    if after_boot_env.get('next_entry'):
        raise HarnessError(f'GRUB did not consume one-shot next_entry: {after_boot_env}')

    upgrade = upgraded_package(
        vm, before_packages, fixture=fixture, archive_url=archive_url,
        include_cybexos=include_cybexos,
    )
    confirm_trial(vm, encrypted=encrypted, password=password)

    confirmed_env = read_grubenv(vm)
    if confirmed_env.get('saved_entry') != arch_entry_id(candidate_root):
        raise HarnessError(f'Confirmation did not promote saved_entry: {confirmed_env}')
    vm.run_stdout('test ! -e /var/lib/cybexos/pending.json', timeout=30)

    return {
        'result': 'passed',
        'transaction': tx_id,
        'beforeRoot': before_root,
        'afterRoot': candidate_root,
        'beforeKernel': before_kernel,
        'afterKernel': vm.run_stdout('uname -r', timeout=30).strip(),
        'upgradedPackage': upgrade,
        'channel': pending['channel'],
        'mirror': pending['mirror'],
        'appliedState': applied.get('state'),
    }


def gate_unconfirmed_trial_fallback(
    vm: ArchVM,
    *,
    encrypted: bool,
    password: str,
) -> dict[str, Any]:
    """Gate 3: Forced panic/power-cycle in an unconfirmed trial falls back automatically."""
    vm.run_stdout('cybex update automatic confirm off --json', timeout=60)
    good_root = active_root_id(vm)

    previous_tx = request_stage(vm, 'local')
    staged = wait_update_state(vm, ('ready',), timeout=1800, previous_tx=previous_tx)
    tx_id = staged['transaction']
    token = staged['reviewToken']
    vm.run_stdout(
        f'cybex update apply {shlex.quote(tx_id)} {shlex.quote(token)} --json',
        timeout=600,
    )
    wait_update_state(vm, ('awaiting-boot',), timeout=300)
    pending = vm.run_json('cat /var/lib/cybexos/pending.json', timeout=60)
    trial_root = pending['snapshotId']

    # Boot once into the unconfirmed trial snapshot.
    vm.reboot(encrypted=encrypted, password=password)
    if active_root_id(vm) != trial_root:
        raise HarnessError(f'Expected trial root {trial_root}, booted {active_root_id(vm)}')
    if read_grubenv(vm).get('next_entry'):
        raise HarnessError('One-shot next_entry remained set during trial boot')

    # Inject a forced kernel panic + abrupt QMP power cycle without confirming.
    vm.inject_panic_and_power_cycle(encrypted=encrypted, password=password)

    recovered_root = active_root_id(vm)
    if recovered_root != good_root:
        raise HarnessError(
            f'GRUB did not fall back to saved_entry @roots/{good_root}; '
            f'booted @roots/{recovered_root}'
        )
    vm.run_stdout('systemctl is-active --quiet cybexos-recover.service', timeout=120)
    status = wait_update_state(vm, ('rolled-back',), timeout=180)
    vm.run_stdout('test ! -e /var/lib/cybexos/pending.json', timeout=30)
    vm.run_stdout(f'test -f /var/lib/cybexos/transactions/{shlex.quote(tx_id)}/failed.json',
                  timeout=30)
    dismiss_if_finished(vm)
    return {
        'result': 'passed',
        'transaction': tx_id,
        'goodRoot': good_root,
        'failedTrialRoot': trial_root,
        'recoveredState': status.get('state'),
    }


def _invoke_password_change(vm: ArchVM, current: str, new: str) -> tuple[int, str]:
    payload = json.dumps({'current': current, 'new': new})
    script = (
        f'PKEXEC_UID=1000 cybexos-password-worker <<< {shlex.quote(payload)}'
    )
    return vm.command(script, timeout=180, check=False)


def gate_rollback_password_continuity(
    vm: ArchVM,
    *,
    encrypted: bool,
    password: str,
) -> dict[str, Any]:
    """Gate 4: Password change refused during awaiting-boot, survives explicit rollback."""
    rotated = 'Cybexos9!Rotated'
    vm.run_stdout('cybex update automatic confirm off --json', timeout=60)
    before_root = active_root_id(vm)

    # Stage and apply a candidate so state becomes awaiting-boot.
    previous_tx = request_stage(vm, 'local')
    staged = wait_update_state(vm, ('ready',), timeout=1800, previous_tx=previous_tx)
    tx_id = staged['transaction']
    token = staged['reviewToken']
    vm.run_stdout(
        f'cybex update apply {shlex.quote(tx_id)} {shlex.quote(token)} --json',
        timeout=600,
    )
    wait_update_state(vm, ('awaiting-boot',), timeout=300)

    # Password change MUST be refused while awaiting-boot.
    rc, output = _invoke_password_change(vm, password, rotated)
    if rc == 0:
        raise HarnessError('Password change was unexpectedly allowed while awaiting-boot')
    if 'restart' not in output.lower():
        raise HarnessError(f'Unexpected awaiting-boot password refusal message: {output}')

    # Reboot into candidate and confirm it.
    vm.reboot(encrypted=encrypted, password=password)
    confirm_trial(vm, encrypted=encrypted, password=password)
    confirmed_root = active_root_id(vm)

    # Password change MUST succeed after confirmation.
    rc, output = _invoke_password_change(vm, password, rotated)
    if rc != 0:
        raise HarnessError(f'Password change after confirmation failed (exit {rc}): {output}')

    # Request explicit rollback to before_root.
    vm.run_stdout(f'cybex update rollback {shlex.quote(tx_id)} --json', timeout=300)
    wait_update_state(vm, ('rolled-back',), timeout=180)
    if read_grubenv(vm).get('saved_entry') != arch_entry_id(before_root):
        raise HarnessError('Explicit rollback did not restore saved_entry to previous root')

    # Reboot into rolled-back root using the NEW password for both LUKS2 and login!
    vm.reboot(encrypted=encrypted, password=rotated)
    if active_root_id(vm) != before_root:
        raise HarnessError(f'Explicit rollback did not boot @roots/{before_root}')

    # Restore original QA password so remaining gates stay uniform.
    rc, output = _invoke_password_change(vm, rotated, password)
    if rc != 0:
        raise HarnessError(f'Restoring QA password after rollback failed (exit {rc}): {output}')
    dismiss_if_finished(vm)
    return {
        'result': 'passed',
        'transaction': tx_id,
        'refusedDuringAwaitingBoot': True,
        'confirmedRoot': confirmed_root,
        'rolledBackTo': before_root,
        'passwordSurvivedRollback': True,
    }


def gate_dkms_fail_closed(vm: ArchVM, *, encrypted: bool) -> dict[str, Any]:
    """Gate 5: Forced DKMS build failure stops staging closed and leaves live root untouched."""
    del encrypted
    before_root = active_root_id(vm)
    before_env = read_grubenv(vm)
    broken_dir = '/usr/src/cybexos-qa-broken-1.0'
    dkms_conf = (
        'PACKAGE_NAME="cybexos-qa-broken"\n'
        'PACKAGE_VERSION="1.0"\n'
        'BUILT_MODULE_NAME[0]="cybexos_qa_broken"\n'
        'DEST_MODULE_LOCATION[0]="/updates/dkms"\n'
        'MAKE[0]="exit 1"\n'
        'AUTOINSTALL="yes"\n'
    )
    vm.upload_file(f'{broken_dir}/dkms.conf', dkms_conf, mode='0644')
    vm.upload_file(f'{broken_dir}/Makefile', 'all:\n\texit 1\n', mode='0644')
    try:
        previous_tx = request_stage(vm, 'local')
        status = wait_update_state(vm, ('failed', 'ready'), timeout=1800, previous_tx=previous_tx)
        if status.get('state') != 'failed':
            raise HarnessError(
                f'Broken DKMS module did not fail closed (state={status.get("state")})'
            )
        error_text = str(status.get('error', '')).lower()
        if 'dkms' not in error_text:
            raise HarnessError(f'DKMS failure error did not name DKMS: {status}')
        vm.run_stdout('test ! -e /var/lib/cybexos/pending.json', timeout=30)
        if read_grubenv(vm) != before_env:
            raise HarnessError('Failed DKMS stage modified grubenv')
        if active_root_id(vm) != before_root:
            raise HarnessError('Failed DKMS stage altered active root')
        return {'result': 'passed', 'error': status.get('error')}
    finally:
        vm.command(f'rm -rf {shlex.quote(broken_dir)}', timeout=60, check=False)
        dismiss_if_finished(vm)


def gate_power_loss_recovery(
    vm: ArchVM,
    *,
    encrypted: bool,
    password: str,
) -> dict[str, Any]:
    """Gate 6: Abrupt power loss mid-stage and mid-apply is recovered cleanly by cybexos-recover."""
    good_root = active_root_id(vm)

    # Sub-check A: abrupt QMP power loss mid-stage.
    previous_tx = request_stage(vm, 'local')
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline:
        st = read_status(vm)
        if st.get('transaction') != previous_tx and st.get('state') in (
            'discovering', 'building', 'validating', 'ready',
        ):
            break
        time.sleep(0.5)
    vm.hard_power_cycle(encrypted=encrypted, password=password)
    vm.run_stdout('systemctl is-active --quiet cybexos-recover.service', timeout=120)
    mid_stage_status = read_status(vm)
    if active_root_id(vm) != good_root:
        raise HarnessError('Mid-stage power loss changed the active root')
    if read_grubenv(vm).get('saved_entry') != arch_entry_id(good_root):
        raise HarnessError('Mid-stage power loss corrupted grubenv saved_entry')
    dismiss_if_finished(vm)

    # Sub-check B: abrupt QMP power loss mid-apply (interrupted `arming` boot journal).
    journal_payload = json.dumps({
        'schema': 1,
        'phase': 'arming',
        'candidate': 'interrupted-qa',
        'previous': good_root,
        'at': int(time.time()),
    })
    vm.upload_file('/var/lib/cybexos/arch-boot-journal.json', journal_payload + '\n', mode='0600')
    vm.run_stdout('sync', timeout=30)
    vm.hard_power_cycle(encrypted=encrypted, password=password)
    vm.run_stdout('systemctl is-active --quiet cybexos-recover.service', timeout=120)
    vm.run_stdout('test ! -e /var/lib/cybexos/arch-boot-journal.json', timeout=30)
    recovered_env = read_grubenv(vm)
    if (recovered_env.get('saved_entry') != arch_entry_id(good_root)
            or recovered_env.get('next_entry')):
        raise HarnessError(f'Mid-apply journal recovery left bad grubenv: {recovered_env}')

    return {
        'result': 'passed',
        'midStageState': mid_stage_status.get('state'),
        'midApplyJournalRecovered': True,
        'activeRoot': active_root_id(vm),
    }


def gate_space_exhaustion_guard(vm: ArchVM, *, encrypted: bool) -> dict[str, Any]:
    """Gate 7: Low ESP and low Btrfs free space stop staging BEFORE cloning a snapshot."""
    del encrypted
    efi_filler = '/efi/.cybexos-qa-space-fill'
    root_filler = '/var/tmp/.cybexos-qa-btrfs-fill'
    before_snaps = list_root_snapshots(vm)

    # Sub-check A: ESP free space below 128 MiB threshold (FAT32 max file size is 4 GiB).
    try:
        vm.run_stdout(
            'avail_m=$(df -Pm /efi | awk \'NR==2 {print $4}\')\n'
            'rem=$((avail_m - 32))\n'
            f'mkdir -p {shlex.quote(efi_filler)}\n'
            'i=0\n'
            'while [ "$rem" -gt 0 ]; do\n'
            '  chunk=$rem\n'
            '  [ "$chunk" -gt 2048 ] && chunk=2048\n'
            f'  part="{efi_filler}/part-$i"\n'
            '  fallocate -l "${chunk}M" "$part" 2>/dev/null '
            '|| dd if=/dev/zero of="$part" bs=1M count="$chunk" status=none\n'
            '  rem=$((rem - chunk))\n'
            '  i=$((i + 1))\n'
            'done',
            timeout=180,
        )
        previous_tx = request_stage(vm, 'local')
        efi_status = wait_update_state(
            vm, ('failed', 'ready'), timeout=300, previous_tx=previous_tx,
        )
        if efi_status.get('state') != 'failed':
            raise HarnessError('Low ESP space did not block staging')
        if list_root_snapshots(vm) != before_snaps:
            raise HarnessError('Low ESP space guard cloned a snapshot before failing')
    finally:
        vm.command(f'rm -rf {shlex.quote(efi_filler)}', timeout=60, check=False)
        dismiss_if_finished(vm)

    # Sub-check B: Btrfs data free space below 4 GiB threshold.
    try:
        vm.run_stdout(
            'avail_m=$(df -Pm / | awk \'NR==2 {print $4}\')\n'
            'fill_m=$((avail_m - 1024))\n'
            'if [ "$fill_m" -gt 0 ]; then\n'
            f'  fallocate -l "${{fill_m}}M" {shlex.quote(root_filler)} '
            f'|| dd if=/dev/zero of={shlex.quote(root_filler)} bs=1M count="$fill_m" status=none\n'
            'fi\n'
            'sync',
            timeout=300,
        )
        previous_tx = request_stage(vm, 'local')
        root_status = wait_update_state(
            vm, ('failed', 'ready'), timeout=300, previous_tx=previous_tx,
        )
        if root_status.get('state') != 'failed':
            raise HarnessError('Low Btrfs free space did not block staging')
        if list_root_snapshots(vm) != before_snaps:
            raise HarnessError('Low Btrfs space guard cloned a snapshot before failing')
    finally:
        vm.command(f'rm -f {shlex.quote(root_filler)}; sync', timeout=60, check=False)
        dismiss_if_finished(vm)

    return {
        'result': 'passed',
        'efiError': efi_status.get('error'),
        'btrfsError': root_status.get('error'),
        'snapshotsBeforeAndAfter': before_snaps,
    }


def run_gates(
    vm: ArchVM,
    gates: list[str],
    *,
    encrypted: bool,
    password: str = DEFAULT_PASSWORD,
    repo_server: LocalArchRepoServer | None = None,
    screenshots: Path | None = None,
) -> dict[str, Any]:
    """Execute the requested acceptance gates in canonical order against a booted Arch VM."""
    results: dict[str, Any] = {}
    for gate in gates:
        if gate == 'boot-layout':
            results[gate] = gate_boot_layout(vm, encrypted=encrypted)
        elif gate == 'rolling-upgrade-confirm':
            results[gate] = gate_rolling_upgrade_confirm(
                vm, encrypted=encrypted, password=password,
                repo_server=repo_server, screenshots=screenshots,
            )
        elif gate == 'unconfirmed-trial-fallback':
            results[gate] = gate_unconfirmed_trial_fallback(
                vm, encrypted=encrypted, password=password,
            )
        elif gate == 'rollback-password-continuity':
            results[gate] = gate_rollback_password_continuity(
                vm, encrypted=encrypted, password=password,
            )
        elif gate == 'dkms-fail-closed':
            results[gate] = gate_dkms_fail_closed(vm, encrypted=encrypted)
        elif gate == 'power-loss-recovery':
            results[gate] = gate_power_loss_recovery(
                vm, encrypted=encrypted, password=password,
            )
        elif gate == 'space-exhaustion-guard':
            results[gate] = gate_space_exhaustion_guard(vm, encrypted=encrypted)
        else:
            raise HarnessError(f'Unknown acceptance gate: {gate}')
    return results


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    source = parser.add_mutually_exclusive_group()
    source.add_argument('--iso', type=Path, help='Shared live ISO to fresh-install Arch Linux')
    source.add_argument(
        '--disk', type=Path,
        help='Pre-installed Arch qcow2 disk image (cloned as a disposable COW overlay)',
    )
    parser.add_argument('--case', choices=('plain', 'encrypted', 'both'), default='encrypted')
    parser.add_argument('--mode', choices=('full', 'canary'), default='full')
    parser.add_argument(
        '--gates',
        help='Comma-separated subset of acceptance gates (default: all 7 in full mode)',
    )
    parser.add_argument(
        '--list-gates', action='store_true', help='Print gate names as JSON and exit',
    )
    parser.add_argument('--work-dir', type=Path, help='Managed workspace for VM disks and sockets')
    parser.add_argument(
        '--repo-dir', type=Path, help='Local staging [cybexos] repository directory',
    )
    parser.add_argument('--baseline-repo-dir', type=Path,
                        help='Verified baseline repo with signed manifests in sibling channels/')
    parser.add_argument('--baseline-snapshot-url', help='Dated Arch archive matching --baseline-repo-dir')
    parser.add_argument('--channels-dir', type=Path, help='Local Arch channel manifests directory')
    parser.add_argument('--canary-channel', choices=('beta', 'stable'), help='trial the signed channel with a VM-only hold')
    parser.add_argument('--canary-manifest', type=Path, help='Pin the offline-signed candidate channel')
    parser.add_argument('--test-keys', type=Path, help='VM-only public keys for the local signed channels')
    parser.add_argument('--tls', action='store_true', default=True, help='use the HTTPS test mirror (default)')
    parser.add_argument('--mirror-url', help='Upstream Arch mirror snapshot URL to proxy')
    parser.add_argument('--ovmf-dir', type=Path, help='Override OVMF firmware directory')
    parser.add_argument('--screenshots', type=Path, help='Directory for QMP screen captures')
    parser.add_argument('--output', type=Path, help='Write JSON qualification evidence here')
    parser.add_argument('--memory-mib', type=int, default=8192)
    parser.add_argument('--cpus', type=int, default=4)
    parser.add_argument('--disk-size', default='70G')
    parser.add_argument('--require-kvm', action='store_true')
    parser.add_argument('--keep-artifacts', action='store_true')
    return parser


def resolve_gates(args: argparse.Namespace) -> list[str]:
    if args.gates:
        chosen = [item.strip() for item in args.gates.split(',') if item.strip()]
        unknown = [item for item in chosen if item not in GATE_ORDER]
        if unknown:
            raise ValueError(f'Unknown gate(s): {", ".join(unknown)}')
        return chosen
    return list(CANARY_GATES if args.mode == 'canary' else GATE_ORDER)


def _reap_process_status(
    vm: ArchVM, *, wait_seconds: float = 0.0,
) -> tuple[bool, int | None, int | None]:
    """Always call `isalive()` so pexpect reaps the child and populates `exitstatus`."""
    proc = vm.process
    if proc is None:
        return False, None, None
    deadline = time.monotonic() + max(0.0, wait_seconds)
    alive = bool(proc.isalive())
    while alive and time.monotonic() < deadline:
        time.sleep(0.05)
        alive = bool(proc.isalive())
    return alive, getattr(proc, 'exitstatus', None), getattr(proc, 'signalstatus', None)


def check_vm_failure(vm: ArchVM, error: Exception) -> None:
    """A live guest timeout or guest reboot/crash (-no-reboot exit 0) fails the trial.
    Abnormal QEMU termination (non-zero exit, signal, or OSError) is an InfraError."""
    if isinstance(error, InfraError):
        raise error
    if isinstance(error, OSError) and not isinstance(error, TimeoutError):
        raise InfraError(f'Lost the QEMU guest: {error}') from error
    is_eof = isinstance(error, VM_EOF)
    alive, exit_status, signal_status = _reap_process_status(
        vm, wait_seconds=5.0 if is_eof else 0.0,
    )
    if is_eof or not alive:
        # With `-no-reboot`, a guest reboot/triple-fault makes QEMU exit cleanly with status 0.
        if not alive and exit_status == 0 and signal_status is None:
            return
        raise InfraError(f'Lost the QEMU guest: {error}') from error


def run_case(
    args: argparse.Namespace,
    *,
    encrypted: bool,
    gates: list[str],
    repo_server: LocalArchRepoServer | None,
) -> dict[str, Any]:
    case_name = 'encrypted' if encrypted else 'plain'
    evidence: dict[str, Any] = {'result': 'running', 'case': case_name, 'gates': {}}
    with VMWorkspace(
        args.work_dir,
        prefix=f'arch-{case_name}-',
        keep_artifacts=args.keep_artifacts,
    ) as ws:
        disk = ws.disks_dir / 'system.qcow2'
        if args.disk is not None:
            create_qcow2(disk, backing_file=args.disk, env=ws.child_env())
            iso = None
        else:
            create_qcow2(disk, size=args.disk_size, env=ws.child_env())
            iso = args.iso.resolve()

        screenshots = (args.screenshots.resolve() / case_name) if args.screenshots else None
        with ArchVM(
            ws,
            disk,
            iso=iso,
            ovmf_dir=args.ovmf_dir,
            memory_mib=args.memory_mib,
            cpus=args.cpus,
            require_kvm=args.require_kvm,
            test_server=repo_server,
            test_keys=args.test_keys,
        ) as vm:
            # An older baseline or a supplied disk can have different installation defaults.
            check_defaults = iso is not None and args.mode == 'full' and not args.baseline_repo_dir
            proprietary = check_defaults and encrypted
            if iso is not None:
                vm.start()
                try:
                    vm.login(live=True)
                except Exception as error:
                    raise InfraError(f'Cannot boot or log in to the live ISO: {error}') from error
                # Check the default vendor install in one full case. A vendor outage
                # must not trip the daily Arch mirror canary.
                evidence['install'] = install_arch_from_iso(
                    vm, encrypted=encrypted, proprietary=proprietary, repo_server=repo_server,
                    rolling=bool(args.baseline_repo_dir) or 'rolling-upgrade-confirm' in gates,
                )
                vm.poweroff()
                vm.iso = None
            vm.start()
            try:
                vm.login(encrypted=encrypted, username=DEFAULT_USERNAME, password=DEFAULT_PASSWORD)
                if check_defaults:
                    vm.run_stdout("""
                        test "$(systemctl --global is-enabled orca.service)" = disabled
                        test "$(plymouth-set-default-theme)" = cybexos
                        lsinitcpio /boot/initramfs-linux.img | grep -F 'plymouth/themes/cybexos/cybexos.script'
                    """, timeout=120)
                    evidence['install'].update(plymouthTheme='cybexos', orcaEnabled=False)
                if proprietary:
                    vm.run_stdout("""(
                        set -e
                        pacman -Q 1password
                        test -x /usr/bin/1password
                        entry=/usr/share/applications/com.onepassword.OnePassword.desktop
                        grep -q '^Exec=/opt/1Password/1password' "$entry"
                        if grep -Eq '^(Hidden|NoDisplay)=true' "$entry"; then exit 1; fi
                        test "$(stat -c %U:%G:%a /opt/1Password/1Password-BrowserSupport)" = root:onepassword:2755
                    )""", timeout=60)
                    evidence['install']['native1Password'] = True
            except Exception as error:
                check_vm_failure(vm, error)
                evidence.update(result='failed', failedGate='first-boot', error=str(error)[-6000:])
                return evidence
            for gate in gates:
                try:
                    evidence['gates'].update(run_gates(
                        vm, [gate], encrypted=encrypted, password=DEFAULT_PASSWORD,
                        repo_server=repo_server, screenshots=screenshots,
                    ))
                except Exception as error:
                    check_vm_failure(vm, error)
                    evidence.update(result='failed', failedGate=gate, error=str(error)[-6000:])
                    return evidence
            evidence['result'] = 'passed'
    return evidence


def _make_repo_server(args: argparse.Namespace, gates: list[str]) -> LocalArchRepoServer | None:
    if not (args.repo_dir is not None or args.channels_dir is not None or args.mirror_url
            or (args.iso and 'rolling-upgrade-confirm' in gates)):
        return None
    return LocalArchRepoServer(
        repo_dir=args.repo_dir,
        baseline_repo_dir=args.baseline_repo_dir,
        baseline_snapshot_url=args.baseline_snapshot_url,
        channels_dir=args.channels_dir,
        mirror_url=args.mirror_url,
        tls=args.tls,
        canary_channel=args.canary_channel,
        work_dir=args.work_dir,
    )


def _run_one_trial(
    args: argparse.Namespace,
    encrypted: bool,
    gates: list[str],
    repo_server: LocalArchRepoServer | None,
) -> tuple[str, dict[str, Any], list[dict[str, Any]]]:
    label = 'encrypted' if encrypted else 'plain'
    owns_server = repo_server is None
    with ExitStack() as stack:
        server = repo_server
        if owns_server:
            created = _make_repo_server(args, gates)
            server = stack.enter_context(created) if created is not None else None
        try:
            if server is not None and server.mirror_url and server.mirror_url.startswith(ARCHIVE):
                server.prepare_databases()
            result = run_case(
                args, encrypted=encrypted, gates=gates, repo_server=server,
            )
        except InstallError as error:
            result = {'result': 'failed', 'failedGate': 'install', 'error': str(error)[-6000:]}
        except Exception as error:
            result = {'result': 'failed', 'error': str(error)[-6000:]}
        if result['result'] == 'failed' and server is not None and server.silences:
            result['networkSilences'] = server.silences[-20:]
        requests = server.summary() if (owns_server and server is not None) else []
    return label, result, requests


def run_trials(args: argparse.Namespace, cases: tuple[bool, ...], gates: list[str], report: dict) -> None:
    with ExitStack() as stack:
        if args.work_dir:
            args.work_dir.mkdir(parents=True, exist_ok=True)
        if args.canary_channel:
            trial = Path(stack.enter_context(tempfile.TemporaryDirectory(dir=args.work_dir)))
            create_canary_trial(trial, args.canary_channel, args.mirror_url,
                                serial=2 if args.baseline_repo_dir else 1)
            if args.canary_manifest:
                (trial / 'channels' / f'{args.canary_channel}.json').write_bytes(args.canary_manifest.read_bytes())
            args.test_keys = trial / 'trust-keys.json'
            args.channels_dir = trial / 'channels'
        if len(cases) == 1:
            created = _make_repo_server(args, gates)
            repo_server = stack.enter_context(created) if created is not None else None
            label, result, _ = _run_one_trial(args, cases[0], gates, repo_server)
            report['cases'][label] = result
            if repo_server is not None:
                report['repoProxyRequests'] = repo_server.summary()
        else:
            # Give each concurrent VM its own LocalArchRepoServer so baseline_channels()
            # swaps never race across plain and encrypted installations.
            all_requests: list[dict[str, Any]] = []
            with ThreadPoolExecutor(max_workers=len(cases)) as pool:
                futures = [pool.submit(_run_one_trial, args, enc, gates, None) for enc in cases]
                for future in futures:
                    label, result, requests = future.result()
                    report['cases'][label] = result
                    all_requests.extend(requests)
            if all_requests:
                report['repoProxyRequests'] = all_requests


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.list_gates:
        print(json.dumps({'full': list(GATE_ORDER), 'canary': list(CANARY_GATES)}, indent=2))
        return 0
    if args.canary_channel and (args.mode != 'canary' or not args.mirror_url
                                or args.test_keys or args.repo_dir or args.channels_dir):
        parser.error('--canary-channel requires a canary mirror trial without a local repository')
    if args.canary_manifest and not args.canary_channel:
        parser.error('--canary-manifest requires --canary-channel')
    if args.test_keys and not (args.channels_dir and args.repo_dir):
        parser.error('--test-keys needs --channels-dir and --repo-dir')
    if (args.baseline_repo_dir is None) != (args.baseline_snapshot_url is None):
        parser.error('Supply --baseline-repo-dir and --baseline-snapshot-url together')
    if args.baseline_repo_dir and not (args.iso and (args.canary_channel or (args.repo_dir and args.channels_dir))):
        parser.error('A baseline pair needs --iso and either --canary-channel or a local candidate repository')
    if args.iso is None and args.disk is None:
        parser.error('supply either --iso or --disk')
    try:
        gates = resolve_gates(args)
    except ValueError as error:
        parser.error(str(error))

    cases = (False, True) if args.case == 'both' else (args.case == 'encrypted',)
    report: dict[str, Any] = {
        'kind': 'arch-transactional-vm-evidence',
        'mode': args.mode,
        'mirrorUrl': args.mirror_url,
        'gates': gates,
        'cases': {},
    }

    try:
        run_trials(args, cases, gates, report)
    except Exception as error:
        if args.mode != 'canary':
            raise
        print(f'Canary runner failed: {error}', file=sys.stderr)
        return 2

    report['result'] = (
        'passed'
        if all(item.get('result') == 'passed' for item in report['cases'].values())
        else 'failed'
    )
    rendered = json.dumps(report, indent=2) + '\n'
    if args.output is not None:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered, encoding='utf-8')
    print(rendered)
    # With no separate baseline, installation and the first boot already
    # exercise the candidate. Failures before the installer have no gate.
    if args.mode == 'canary':
        candidate_gates = {'rolling-upgrade-confirm'}
        if args.iso and not args.baseline_repo_dir:
            candidate_gates.update({'install', 'first-boot', 'boot-layout'})
        # Neither does a silent archive say anything about today's packages.
        if any(case['result'] == 'failed' and (case.get('failedGate') not in candidate_gates or case.get('networkSilences'))
               for case in report['cases'].values()):
            return 2
    return 0 if report['result'] == 'passed' else 1


if __name__ == '__main__':
    sys.exit(main())
