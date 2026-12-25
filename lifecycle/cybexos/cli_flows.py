"""Guided interactive flows and high-level subcommands for `cybex`."""

from __future__ import annotations

import json
import os
from pathlib import Path
import re
import subprocess
import time

from . import cli_format as fmt
from . import paths
from .common import Failure, read

REQUEST_BIN = paths.executable('cybexos-request')
RECORDS_BIN = paths.executable('cybexos-update-records')
ROUTINE_BIN = paths.executable('cybexos-update-routine')
UPDATE_RECORDS_BIN = RECORDS_BIN
UPDATE_ROUTINE_BIN = ROUTINE_BIN
_DEFAULT_REQUEST_BIN = REQUEST_BIN
_DEFAULT_RECORDS_BIN = RECORDS_BIN
_DEFAULT_ROUTINE_BIN = ROUTINE_BIN
# Preparing from these sources is what background preparation does unasked.
ROUTINE_SCOPES = ('upstream', 'cybexos', 'both', 'apps', 'firmware')
POLL_INTERVAL = 0.5
BUSY_STATES = ('discovering', 'building', 'validating', 'activating', 'recovering', 'firmware')


def records_bin():
    """The update-records helper's resolved path: its Polkit action names
    exactly that file (exec.path), so pkexec must be given the resolved path."""
    if RECORDS_BIN != _DEFAULT_RECORDS_BIN:
        target = RECORDS_BIN
    elif UPDATE_RECORDS_BIN != _DEFAULT_RECORDS_BIN:
        target = UPDATE_RECORDS_BIN
    else:
        target = paths.executable('cybexos-update-records')
    return os.path.realpath(target)


def run_records(action, *extra):
    """Read history or a build log through `cybexos-update-records`, which the
    administrator at the computer runs without a password."""
    return run_privileged(action, *extra, program=records_bin())


def routine_request(action, values):
    """Update steps the administrator at the computer takes without a password
    (`cybexos-update-routine`, nix/modules/lifecycle.nix): preparing an update
    from its trusted sources, as background preparation does; keeping a trial
    boot that passed its checks, as automatic confirmation does; discarding an
    unapplied preview or dismissing a finished failure. None of them changes
    the running system. Installing, restoring and policy changes still ask."""
    values = list(values)
    return ((action == 'stage' and len(values) == 1 and values[0] in ROUTINE_SCOPES)
            or (action == 'confirm' and not values)
            or (action == 'discard' and len(values) == 1 and isinstance(values[0], str)
                and re.fullmatch('[0-9a-f]{32}', values[0]) is not None))


def update_program(action, *values):
    """The helper that runs this request: the routine helper's resolved path (its
    Polkit action names exactly that file), otherwise `cybexos-request`."""
    if routine_request(action, values):
        if ROUTINE_BIN != _DEFAULT_ROUTINE_BIN:
            target = ROUTINE_BIN
        elif UPDATE_ROUTINE_BIN != _DEFAULT_ROUTINE_BIN:
            target = UPDATE_ROUTINE_BIN
        else:
            target = paths.executable('cybexos-update-routine')
        return os.path.realpath(target)
    if REQUEST_BIN != _DEFAULT_REQUEST_BIN:
        return REQUEST_BIN
    return paths.executable('cybexos-request')


def run_privileged(action, *extra, pkexec=None, expect_json=True, program=None):
    """Run one validated request through setuid pkexec: `cybexos-request`,
    or the routine helper for the update steps that ask no password."""
    from . import cli
    wrapper = pkexec or cli._pkexec()
    program = program or update_program(action, *extra)
    result = subprocess.run(
        [wrapper, program, action, *extra],
        text=True,
        capture_output=True,
    )
    if result.returncode != 0:
        message = _extract_error(result.stderr) or _extract_error(result.stdout)
        if not message:
            if result.returncode in (126, 127):
                message = 'Administrator authorization was cancelled.'
            else:
                message = f'The request failed (exit {result.returncode}).'
        raise Failure(message)
    if not expect_json:
        return result.stdout
    text = result.stdout.strip()
    if not text:
        return {}
    try:
        return json.loads(text)
    except ValueError:
        return {'raw': text}


def _extract_error(text):
    text = (text or '').strip()
    if not text:
        return ''
    for line in reversed(text.splitlines()):
        line = line.strip()
        if line.startswith('{') and line.endswith('}'):
            try:
                parsed = json.loads(line)
                if isinstance(parsed, dict) and isinstance(parsed.get('error'), str):
                    return parsed['error']
            except ValueError:
                pass
    return text


def worker_stopped(unit):
    """Whether a started system unit is no longer running (None: unknown)."""
    try:
        result = subprocess.run(['systemctl', 'show', unit, '-p', 'ActiveState'],
                                text=True, capture_output=True, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return None
    state = result.stdout.strip().removeprefix('ActiveState=') if result.returncode == 0 else ''
    return state in ('inactive', 'failed') if state else None


def wait_for_update(request_id=None, *, previous_tx=None, target_states=None, progress=None, unit=None):
    """Follow a supervised update/stage/apply worker until it reaches a terminal state.

    Without a request ID (a region change), the status still naming
    `previous_tx` is the earlier operation's, whatever its request says: wait
    for the new transaction. `unit` is the worker that should create it; if
    it stops first, its change never started.
    """
    from . import cli
    progress = progress or fmt.ProgressLine()
    terminal = set(target_states or (
        'ready', 'awaiting-boot', 'awaiting-login', 'done',
        'failed', 'interrupted', 'stale', 'rolled-back', 'recovery-failed',
    ))
    started = time.monotonic()
    try:
        while True:
            status = cli.update_status()
            req = None
            if request_id:
                try:
                    req = cli.request_status(request_id)
                except Failure:
                    req = status.get('request') or {}
            else:
                req = status.get('request') or {}

            state = status.get('state', 'idle')
            phase = status.get('phase') or f'Working ({state})…'
            progress.update(phase, status.get('progress'))

            req_state = req.get('state') if isinstance(req, dict) else None
            if req_state == 'failed' and (
                state not in terminal
                or state not in ('failed', 'interrupted', 'stale', 'recovery-failed')
            ):
                error = req.get('error') or status.get('error') or 'The operation failed.'
                progress.finish()
                raise Failure(error)

            same_old = (previous_tx is not None and status.get('transaction') == previous_tx
                        and (request_id is None or req_state in ('queued', 'running', None)))
            # A unit started with --no-block may not have begun yet: allow
            # the same grace as request_status before judging it.
            if (same_old and request_id is None and unit and time.monotonic() - started > 10
                    and worker_stopped(unit)):
                progress.finish()
                raise Failure(f'The change stopped before it was prepared. Check {unit} with '
                              f"'journalctl -b -u {unit}' and 'cybex update status', then try again.")
            if not same_old and state in terminal:
                if request_id is None or req_state in ('done', 'failed', None):
                    progress.finish()
                    return status

            if request_id and req_state == 'done' and state not in BUSY_STATES:
                progress.finish()
                return status

            time.sleep(POLL_INTERVAL)
    except KeyboardInterrupt:
        progress.finish('Still running in the background. Check progress with: cybex update status')
        raise SystemExit(130) from None


def _maintenance_status():
    if paths.is_arch():
        from . import backends
        return backends.get_backend('arch').maintenance_status()
    from .maintenance import public_status
    return public_status()


def wait_for_maintenance(request_id, *, target_states=('ready', 'done', 'failed', 'skipped'), progress=None):
    """Follow a supervised storage cleanup worker until it settles."""
    from . import cli
    progress = progress or fmt.ProgressLine()
    try:
        while True:
            req = cli.request_status(request_id)
            status = _maintenance_status()
            state = status.get('state', 'idle')
            phase = 'Scanning old generations…' if state == 'checking' else 'Cleaning disk space…' if state == 'cleaning' else f'Working ({state})…'
            progress.update(phase)
            if req.get('state') == 'failed':
                progress.finish()
                raise Failure(req.get('error') or status.get('error') or 'Storage cleanup failed.')
            if req.get('state') == 'done' or state in target_states:
                if req.get('state') in ('done', None) and state not in ('checking', 'cleaning'):
                    progress.finish()
                    return status
            time.sleep(POLL_INTERVAL)
    except KeyboardInterrupt:
        progress.finish('Cleanup continues in the background. Check with: cybex cleanup status')
        raise SystemExit(130) from None


def wait_for_flathub(task_id, *, label='Updating Flathub app…', progress=None):
    """Follow a transient user Flathub task until completion."""
    from . import flathub
    progress = progress or fmt.ProgressLine()
    try:
        while True:
            # Only the task record: status() also lists every installed app
            # through two flatpak commands, twice a second.
            task = flathub.current_task() or {}
            if task.get('id') == task_id:
                t_state = task.get('state')
                progress.update(label)
                if t_state == 'done':
                    progress.finish()
                    return task
                if t_state == 'failed':
                    progress.finish()
                    raise Failure(task.get('error') or 'The Flathub change failed.')
            else:
                progress.finish()
                return task
            time.sleep(POLL_INTERVAL)
    except KeyboardInterrupt:
        progress.finish('Flathub change continues in the background.')
        raise SystemExit(130) from None


def resolve_transaction(prefix=None):
    """Resolve an omitted or abbreviated transaction ID to a full 32-hex identifier."""
    from . import cli
    if isinstance(prefix, str) and re.fullmatch(r'[0-9a-f]{32}', prefix):
        return prefix
    current = cli.update_status().get('transaction')
    if not prefix:
        if current:
            return current
        raise Failure('No active transaction found. Specify an ID from "cybex update history".')
    if not re.fullmatch(r'[0-9a-f]{4,31}', prefix):
        raise Failure('Invalid deployment identifier.')
    if isinstance(current, str) and current.startswith(prefix):
        return current
    records = run_records('history')
    matches = [r['id'] for r in (records if isinstance(records, list) else []) if isinstance(r, dict) and str(r.get('id', '')).startswith(prefix)]
    if len(matches) == 1:
        return matches[0]
    if len(matches) > 1:
        raise Failure(f'Ambiguous deployment ID "{prefix}". Give more characters.')
    raise Failure(f'No deployment found starting with "{prefix}".')


def _apply_ready_status(
    status, *, assume_yes=False, prompt_text='Apply this change now?', etc_conflict=None, style=None,
):
    """Show the prepared review highlights, confirm with the user, and apply."""
    style = style or fmt.Style()
    body = fmt.format_highlights(
        status.get('highlights'),
        changes=status.get('changes', ''),
        restart=status.get('restart', ''),
        desktop_restart=status.get('desktopRestart', ''),
        style=style,
    )
    if body:
        print(body)
        print()
    if not fmt.confirm_prompt(prompt_text, assume_yes=assume_yes):
        print(style.dim("Prepared change kept. Run 'cybex update' to apply later, or 'cybex update discard' to cancel."))
        return status
    tx = status.get('transaction')
    token = status.get('reviewToken')
    if not tx or not token:
        raise Failure('The prepared change has no valid review token. Prepare it again.')
    print(style.dim('Applying change (administrator authorization may be required)…'))
    accepted = run_privileged('apply', tx, token, *([etc_conflict] if etc_conflict else []))
    result = wait_for_update(
        accepted.get('requestId'),
        target_states=(
            'awaiting-boot', 'awaiting-login', 'done',
            'failed', 'interrupted', 'stale', 'rolled-back', 'recovery-failed',
        ),
    )
    state = result.get('state')
    if state in ('failed', 'interrupted', 'stale', 'rolled-back', 'recovery-failed'):
        raise Failure(result.get('error') or result.get('phase') or 'Applying the change failed.')
    if state == 'awaiting-boot':
        print(style.ok('✓ Ready.') + ' Restart when convenient to finish.')
        print(style.dim('  Undo anytime: cybex update rollback'))
    elif state == 'done':
        print(style.ok('✓ Applied and active.'))
        print(style.dim('  Undo anytime: cybex update rollback'))
    else:
        print(style.ok('✓ Applied.') + f' ({result.get("phase") or state})')
    return result


# ---- Claude Code and Codex, for this account --------------------------------

def choose_tools(enabled):
    """Record this account's choice; turning it on also looks for updates now."""
    from . import tools
    if not tools.shipped():
        raise Failure('Claude Code and Codex come with the system updates on this computer.')
    tools.choose(enabled)
    if enabled:
        try:
            subprocess.run(['systemctl', '--user', 'start', '--no-block', 'cybexos-tools-update.service'],
                           capture_output=True, timeout=10)
        except (OSError, subprocess.SubprocessError):
            pass  # The timer looks within hours.
    return enabled


def _tool_progress(style):
    return lambda title, before, after: print(style.dim(f'Updating {title} {before} → {after}…'), flush=True)


def handle_tools(args, *, json_mode=False, style=None):
    from . import tools
    style = style or fmt.Style()
    if args.rollback:
        data = tools.rollback(args.rollback)
        print(json.dumps(data) if json_mode else
              style.ok(f"✓ {data['title']} went back from {data['before']} to {data['installed']}.")
              + ' ' + style.dim(f"{data['before']} won't be installed again."))
        return
    if args.check:
        data = tools.discover()
        print(json.dumps(data) if json_mode else fmt.format_tools(data, style=style))
        return
    data = tools.update(background=args.background, progress=None if json_mode else _tool_progress(style))
    print(json.dumps(data) if json_mode else fmt.format_tools(data, style=style))
    # The timer's failures are kept with the tool, and it tries again.
    if not args.background and any(row['state'] in ('failed', 'unreachable', 'foreign') for row in data['tools']):
        raise SystemExit(1)


def update_tools_first(style=None):
    """The tools' part of `cybex update`: its failure never stops the system's."""
    from . import tools
    style = style or fmt.Style()
    if not tools.shipped() or tools.is_root():
        return
    print(style.dim('Checking Claude Code and Codex…'))
    try:
        data = tools.update(progress=_tool_progress(style))
    except Exception as error:  # The system's update goes on.
        print(style.warn(f'Claude Code and Codex were not updated: {error}'))
    else:
        print(fmt.format_tools(data, style=style))
    print()


def interactive_update(
    *, scope=None, assume_yes=False, stage_only=False, etc_conflict=None, style=None,
):
    """Guided `cybex update`: check, stage with live progress, review, confirm, apply."""
    from . import cli
    style = style or fmt.Style()
    cli.require_installed()

    current = cli.update_status()
    state = current.get('state', 'idle')

    if state in BUSY_STATES:
        print(style.accent('An update is already running. Following progress…'))
        current = wait_for_update((current.get('request') or {}).get('id'))
        state = current.get('state', 'idle')

    if state == 'awaiting-boot':
        print(style.warn('An update is already applied and waiting for a restart.'))
        print(style.dim('Restart when convenient to finish.'))
        return
    if state == 'awaiting-login':
        print(style.warn('This boot is waiting for confirmation.'))
        print(style.dim("Run 'cybex update confirm' to keep it, or 'cybex update rollback' to restore the previous system."))
        return

    if state == 'ready' and not scope:
        print(style.bold('A prepared change is ready to apply.'))
        print()
        if stage_only:
            print(fmt.format_update_status(current, style=style))
            return
        _apply_ready_status(
            current, assume_yes=assume_yes, prompt_text='Apply this update now?',
            etc_conflict=etc_conflict, style=style,
        )
        return

    chosen_scope = scope
    if not chosen_scope:
        print(style.dim('Checking for updates…'))
        discovery = cli.run_check()
        vendor = discovery.get('cybexos') or {}
        upstream = discovery.get('upstream') or {}
        apps = discovery.get('apps') or {}
        fw = discovery.get('firmware') or {}
        has_vendor = vendor.get('state') == 'available'
        has_upstream = upstream.get('state') == 'available'
        has_apps = apps.get('state') == 'available'
        has_fw = fw.get('state') == 'available'
        if not (has_vendor or has_upstream or has_apps or has_fw):
            print(fmt.format_update_check(discovery, style=style))
            return
        if has_vendor and has_upstream:
            chosen_scope = 'both'
        elif has_vendor:
            chosen_scope = 'cybexos'
        elif has_upstream:
            chosen_scope = 'upstream'
        elif has_apps:
            chosen_scope = 'apps'
        else:
            chosen_scope = 'firmware'
        if has_vendor:
            print(f'{style.ok("Update available:")} Cybex OS {vendor.get("installed", "")} → {style.ok(vendor.get("available", ""))}')
        elif has_upstream:
            print(style.ok('Arch package updates available.' if paths.is_arch()
                           else 'NixOS package updates available.'))
        elif has_apps:
            names = ', '.join(f'{u.get("title", u.get("name", ""))} {u.get("available", "")}'.strip()
                              for u in (apps.get('updates') or [])[:4])
            print(f'{style.ok("App updates available:")} {names}' if names else style.ok('App updates available.'))
        elif has_fw:
            print(style.ok('Device firmware updates available.'))
        print()

    print(style.dim(f'Preparing {chosen_scope} update (administrator authorization required)…'))
    previous_tx = current.get('transaction')
    accepted = run_privileged('stage', chosen_scope, *([etc_conflict] if etc_conflict else []))
    prepared = wait_for_update(accepted.get('requestId'), previous_tx=previous_tx)
    if prepared.get('state') == 'idle':
        print(style.ok('✓ ' + (prepared.get('phase') or 'Already up to date.')))
        return
    if prepared.get('state') != 'ready':
        raise Failure(prepared.get('error') or prepared.get('phase') or 'Update preparation did not finish.')
    print()
    if stage_only:
        body = fmt.format_highlights(
            prepared.get('highlights'),
            changes=prepared.get('changes', ''),
            restart=prepared.get('restart', ''),
            desktop_restart=prepared.get('desktopRestart', ''),
            style=style,
        )
        if body:
            print(body)
            print()
        print(style.ok('✓ Prepared.') + " Run 'cybex update' to apply, or 'cybex update discard' to cancel.")
        return
    _apply_ready_status(
        prepared, assume_yes=assume_yes, prompt_text='Apply this update now?',
        etc_conflict=etc_conflict, style=style,
    )


# ---- `cybex status` ---------------------------------------------------------

def _personal(path):
    """A person's own JSON file for the overview; damaged or odd counts as absent."""
    try:
        value = read(path, {})
    except (Failure, OSError):
        return {}
    return value if isinstance(value, dict) else {}


def _read_backup_overview():
    config_root = Path(os.environ.get('XDG_CONFIG_HOME', str(Path.home() / '.config'))) / 'cybexos'
    state_root = Path(os.environ.get('XDG_STATE_HOME', str(Path.home() / '.local/state'))) / 'cybexos'
    cfg = _personal(config_root / 'backup.json')
    if not cfg.get('destination'):
        return {'state': 'unconfigured'}
    dest = cfg['destination'].get('display') if isinstance(cfg['destination'], dict) else ''
    if not cfg.get('recoveryKeyConfirmed'):
        return {'state': 'unconfirmed', 'destination': dest}
    # cybexos-backup's own state file: lastSuccess, lastAttempt, lastResult
    # (ok, partial or failed) and lastError.
    st = _personal(state_root / 'backup.json')
    last, attempt = st.get('lastSuccess') or '', st.get('lastAttempt') or ''
    if (st.get('lastResult') == 'failed'
            and (fmt.parse_timestamp(attempt) or 0) > (fmt.parse_timestamp(last) or 0)):
        return {'state': 'failed', 'destination': dest, 'lastTime': attempt, 'error': st.get('lastError') or ''}
    if not last:
        return {'state': 'configured', 'destination': dest}
    ts = fmt.parse_timestamp(last)
    overdue = ts is not None and (time.time() - ts) > 7 * 86400
    return {'state': 'overdue' if overdue else 'ok', 'destination': dest, 'lastTime': last}


def _read_desktop_overview():
    config_root = Path(os.environ.get('XDG_CONFIG_HOME', str(Path.home() / '.config'))) / 'cybexos'
    state_root = Path(os.environ.get('XDG_STATE_HOME', str(Path.home() / '.local/state'))) / 'cybexos'
    recovery = _personal(state_root / 'shell-recovery.json')
    plugins = _personal(config_root / 'plugins.json')
    plugin_map = plugins.get('plugins') if isinstance(plugins.get('plugins'), dict) else {}
    enabled = sum(1 for item in plugin_map.values() if isinstance(item, dict) and item.get('enabled') is True)
    shell_cfg = _personal(config_root / 'shell.json')
    theme = shell_cfg.get('theme') or ''
    return {
        'safeMode': bool(recovery.get('safe')),
        'reason': recovery.get('reason', ''),
        'enabledPlugins': enabled,
        'theme': theme if isinstance(theme, str) else '',
    }


def read_region_state():
    """Read current timezone and system locale without requiring root."""
    timezone = ''
    try:
        res = subprocess.run(
            ['timedatectl', 'show', '--property=Timezone', '--value'],
            text=True, capture_output=True, timeout=5, check=False,
        )
        if res.returncode == 0:
            timezone = res.stdout.strip()
    except (OSError, subprocess.SubprocessError):
        pass
    if not timezone:
        try:
            target = str(Path('/etc/localtime').resolve())
            if 'zoneinfo/' in target:
                timezone = target.split('zoneinfo/', 1)[1]
        except OSError:
            pass

    locale_values = []
    try:
        res = subprocess.run(
            ['busctl', '--system', '--json=short', 'get-property',
             'org.freedesktop.locale1', '/org/freedesktop/locale1',
             'org.freedesktop.locale1', 'Locale'],
            text=True, capture_output=True, timeout=5, check=False,
        )
        if res.returncode == 0:
            parsed = json.loads(res.stdout)
            if isinstance(parsed, dict) and isinstance(parsed.get('data'), list):
                locale_values = [x for x in parsed['data'] if isinstance(x, str)]
    except (OSError, subprocess.SubprocessError, ValueError):
        pass

    locale = next((v[5:] for v in locale_values if v.startswith('LANG=')), '')
    if not locale:
        locale = os.environ.get('LANG', '')
    return {'timezone': timezone, 'locale': locale, 'localeValues': locale_values}


def collect_status():
    """Fast, read-only local overview for `cybex status`."""
    from . import cli
    release = paths.load_release()
    base = paths.os_base()
    caps = paths.capabilities()
    components = (read('/etc/cybexos/components.json', {}) or {}).get('components') or {}
    channel = cli.release_channel().get('selected', '')

    if cli.LIVE_MARKER.exists():
        upd = {'state': 'unavailable', 'phase': cli.LIVE_UPDATE_REASON}
        stor = {}
    else:
        try:
            upd = cli.update_status()
        except Failure:
            upd = {'state': 'unknown'}
        try:
            maint = _maintenance_status()
            space = maint.get('space') or {}
            stor = {
                'available': space.get('available'),
                'total': space.get('total'),
                'low': bool(space.get('low')),
                'cleanable': maint.get('estimatedBytes') if maint.get('state') == 'ready' else 0,
            }
        except (Failure, OSError):
            stor = {}

    result = {
        'version': release.get('version', ''),
        'base': base,
        'capabilities': caps,
        'channel': channel,
        'nixos': components.get('nixos', ''),
        'updates': {
            'state': upd.get('state', 'unknown'),
            'phase': upd.get('phase', ''),
            'availableVersion': upd.get('availableVersion', ''),
            'transaction': upd.get('transaction'),
        },
        'storage': stor,
        'backup': _read_backup_overview(),
        'desktop': _read_desktop_overview(),
        'region': {k: v for k, v in read_region_state().items() if k in ('timezone', 'locale')},
    }
    if base == 'arch':
        result['arch'] = components.get('arch', '')
    return result


# ---- `cybex apps` -----------------------------------------------------------

def _catalogue_path():
    """Base-aware path to the shipped software catalogue."""
    return paths.share_dir() / 'software' / 'catalogue.json'


def _native_source_name():
    """Display source label for native packages on the active OS base."""
    return 'arch' if paths.is_arch() else 'nix'


def _resolve_catalogue_app(query):
    """Match a curated catalogue app by ID, attribute, name (or Arch package on Arch)."""
    from . import software
    try:
        _, apps = software.shipped_catalogue(_catalogue_path().parent)
    except (Failure, OSError):
        return None
    needle = query.casefold()
    for key in ('id', 'attribute', 'name'):
        for app in apps:
            if str(app.get(key, '')).casefold() == needle:
                return app
    if paths.is_arch():
        from .backends.arch import software as arch_software
        sw_src = _catalogue_path().parent
        mapping = arch_software.load_arch_mapping(sw_src)
        vendor_recipes = arch_software.load_vendor_recipes()
        apps_spec = arch_software.load_arch_apps_spec(sw_src)
        for app in apps:
            entry = arch_software.resolve_catalogue_entry(
                app,
                source=sw_src,
                mapping=mapping,
                vendor_recipes=vendor_recipes,
                apps_spec=apps_spec,
            )
            pkg = entry.get('package')
            if isinstance(pkg, str) and pkg.casefold() == needle:
                return app
    return None


def _normalize_source(source):
    return 'nix' if source == 'arch' else source


def _resolve_arch_target(name, source, matched):
    """Resolve a catalogue or direct app query on Arch into ('flathub'|'nix', target_id, label)."""
    from . import flathub
    from .backends.arch import software as arch_software
    sw_src = _catalogue_path().parent
    mapping = arch_software.load_arch_mapping(sw_src)
    vendor_recipes = arch_software.load_vendor_recipes()
    apps_spec = arch_software.load_arch_apps_spec(sw_src)
    if matched:
        resolved = arch_software.resolve_catalogue_entry(
            matched,
            source=sw_src,
            mapping=mapping,
            vendor_recipes=vendor_recipes,
            apps_spec=apps_spec,
        )
        label = matched.get('name') or name
        if resolved['delivery'] == 'flathub':
            fh_id = resolved['flathub']
            if source == 'nix':
                detail = f' ({fh_id})' if fh_id else ''
                raise Failure(
                    f"'{label}' is delivered via Flathub on Arch Linux{detail}. "
                    "Use '--source flathub' or omit '--source'."
                )
            if fh_id and flathub.valid_id(fh_id):
                return ('flathub', fh_id, label)
            raise Failure(f"'{label}' is not available on Arch Linux.")
        if resolved['package']:
            return ('nix', resolved['package'], label)
        raise Failure(f"'{label}' is not available on Arch Linux.")

    kind, pkg_name, _ = arch_software.resolve_software_item(name, mapping, vendor_recipes)
    if kind in ('pacman', 'vendor') and pkg_name:
        return ('nix', pkg_name, name)
    if kind == 'unavailable' and source != 'nix':
        spec = apps_spec.get(name.casefold(), '')
        if spec.startswith('flathub:'):
            fh_id = spec.split(':', 1)[1].strip()
            if flathub.valid_id(fh_id):
                return ('flathub', fh_id, name)
    raise Failure(f"Could not find app '{name}'. Run 'cybex apps search {name}' to search.")


def _resolve_install_target(name, source):
    """Classify an app target into ('flathub', id, label) or ('nix', attr, label)."""
    from . import flathub, software
    source = _normalize_source(source)
    if source == 'flathub':
        if flathub.valid_id(name):
            return ('flathub', name, name)
        if paths.is_arch():
            matched = _resolve_catalogue_app(name)
            if matched:
                from .backends.arch import software as arch_software
                entry = arch_software.resolve_catalogue_entry(matched, source=_catalogue_path().parent)
                fh_id = entry.get('flathub') or matched.get('appstream')
                if fh_id and flathub.valid_id(fh_id):
                    return ('flathub', fh_id, matched.get('name') or name)
        raise Failure(f"'{name}' is not a valid Flathub app ID (for example org.gimp.GIMP). Run 'cybex apps search {name}'.")
    if source == 'auto' and flathub.valid_id(name):
        return ('flathub', name, name)
    matched = _resolve_catalogue_app(name)
    if paths.is_arch():
        return _resolve_arch_target(name, source, matched)
    if matched:
        return ('nix', matched['attribute'], matched.get('name') or matched['attribute'])
    if software.ATTRIBUTE.fullmatch(name):
        return ('nix', name, name)
    raise Failure(f"Could not find app '{name}'. Run 'cybex apps search {name}' to search.")


def _native_inventory():
    if paths.is_arch():
        from . import backends
        return backends.get_backend('arch').software_installed()
    from . import software
    return software.inventory()


def _native_search(query):
    if paths.is_arch():
        from . import backends
        return backends.get_backend('arch').software_search(query)
    from . import software
    return software.search(query)


def _native_check(attributes):
    if paths.is_arch():
        from . import backends
        return backends.get_backend('arch').software_check(attributes)
    from . import software
    return software.check(attributes)


def handle_apps(args, *, json_mode=False, style=None):
    from . import cli, flathub, software
    style = style or fmt.Style()
    cli.require_installed()
    action = args.apps_action
    source = _normalize_source(getattr(args, 'source', 'auto'))

    if action == 'list':
        nix_inv = (_native_inventory() if source in ('all', 'nix')
                   else {'selected': [], 'desired': [], 'packages': []})
        fh_state = flathub.status() if source in ('all', 'flathub') else {'installed': []}
        if json_mode:
            print(json.dumps({'nix': nix_inv, 'flathub': fh_state}))
            return
        print(fmt.format_apps_list(nix_inv, fh_state, show_all=args.all, style=style))
        return

    if action == 'search':
        query = ' '.join(args.query).strip()
        nix_rows, fh_rows, fh_note = [], [], ''
        if source in ('all', 'nix'):
            found = _native_search(query)
            selected = set(found.get('desired') or found.get('selected') or [])
            installed_names = {p.get('name') for p in found.get('packages') or []}
            nix_rows = [
                row | {'installed': row['attribute'] in selected or row['name'] in installed_names}
                for row in found.get('results') or []
            ]
        if source in ('all', 'flathub') and query:
            if flathub.enabled():
                try:
                    fh_rows = (flathub.search(query).get('results') or [])
                except Failure as error:
                    if source == 'flathub':
                        raise
                    fh_note = f'Flathub search skipped: {error}'
            elif source == 'flathub':
                raise Failure('Flathub is turned off on this computer.')
        if json_mode:
            print(json.dumps({'query': query, 'nix': nix_rows, 'flathub': fh_rows}))
            return
        print(fmt.format_apps_search(nix_rows, fh_rows, query, flathub_note=fh_note, style=style))
        return

    if action == 'info':
        target_kind, target_id, label = _resolve_install_target(args.name, args.source)
        if target_kind == 'flathub':
            info = flathub.details(target_id) | {'source': 'flathub'}
        else:
            matched = _resolve_catalogue_app(args.name) or {}
            checked = _native_check([target_id])
            pkg = (checked.get('packages') or {}).get(target_id) or {}
            inv = _native_inventory()
            is_inst = target_id in (inv.get('desired') or []) or any(
                target_id in (p.get('attributes') or []) or p.get('name') == target_id
                for p in inv.get('packages') or []
            )
            info = {
                'source': _native_source_name(),
                'name': matched.get('name') or label,
                'attribute': target_id,
                'version': pkg.get('version', ''),
                'summary': matched.get('summary', ''),
                'downloadBytes': checked.get('downloadBytes', 0),
                'prebuilt': pkg.get('state') == 'prebuilt',
                'installed': is_inst,
            }
        if json_mode:
            print(json.dumps(info))
            return
        print(fmt.format_app_info(info, style=style))
        return

    if action == 'updates':
        data = flathub.updates()
        if json_mode:
            print(json.dumps(data))
            return
        print(fmt.format_flathub_updates(data, style=style))
        return

    if action == 'update':
        started = flathub.start('update', args.ids)
        if json_mode:
            print(json.dumps(started))
            return
        wait_for_flathub(started['task'], label='Updating Flathub apps…')
        print(style.ok('✓ Flathub apps updated.'))
        return

    if action == 'install':
        resolved = [_resolve_install_target(name, args.source) for name in args.names]
        fh_targets = [(tid, label) for kind, tid, label in resolved if kind == 'flathub']
        nix_targets = [(tid, label) for kind, tid, label in resolved if kind == 'nix']

        results = {}
        if fh_targets:
            fh_ids = [tid for tid, _ in fh_targets]
            fh_names = dict(fh_targets)
            started = flathub.start('install', fh_ids, names=fh_names)
            if json_mode and not nix_targets:
                print(json.dumps(started))
                return
            wait_for_flathub(started['task'], label=f'Installing {", ".join(fh_ids)} from Flathub…')
            results['flathub'] = fh_ids
            if not json_mode:
                print(style.ok(f'✓ Installed {", ".join(fh_ids)} from Flathub.'))

        if nix_targets:
            inv = _native_inventory()
            current_desired = list(inv.get('desired') or [])
            wanted_attrs = list(dict.fromkeys(tid for tid, _ in nix_targets))
            to_add = [attr for attr in wanted_attrs if attr not in current_desired]
            if not to_add:
                if json_mode:
                    print(json.dumps({'installed': wanted_attrs, 'changed': False}))
                    return
                print(style.ok('Already installed: ') + ', '.join(wanted_attrs))
                return

            if not json_mode:
                print(style.dim(f'Checking prebuilt availability for {", ".join(to_add)}…'))
            checked = _native_check(to_add)
            problems = []
            for attr in to_add:
                pkg = (checked.get('packages') or {}).get(attr) or {}
                if pkg.get('state') == 'unavailable':
                    reason = pkg.get('reason') or 'unavailable'
                    if reason == 'unfree':
                        if paths.is_arch():
                            problems.append(f'{attr}: proprietary package (enable proprietary apps in /etc/cybexos/machine.json first)')
                        else:
                            problems.append(f'{attr}: proprietary package (enable cybexos.features.proprietary first)')
                    elif reason == 'missing':
                        pkg_label = 'Arch' if paths.is_arch() else 'NixOS'
                        problems.append(f"{attr}: not found in this machine's {pkg_label} packages")
                    else:
                        problems.append(f'{attr}: {reason}')
                elif pkg.get('state') == 'compiles':
                    comp = ', '.join((pkg.get('compiles') or [])[:4])
                    problems.append(f'{attr}: would compile locally ({comp})')
            if problems:
                raise Failure('Cannot install: ' + '; '.join(problems))

            new_packages = sorted(set(current_desired) | set(to_add))
            payload = json.dumps({'packages': new_packages, 'previous': current_desired})
            if not json_mode:
                labels = ', '.join(label for _, label in nix_targets)
                print(style.dim(f'Preparing {labels} (administrator authorization required)…'))
            previous_tx = cli.update_status().get('transaction')
            accepted = run_privileged('software', payload)
            if json_mode:
                print(json.dumps(accepted))
                return
            prepared = wait_for_update(accepted.get('requestId'), previous_tx=previous_tx)
            if prepared.get('state') != 'ready':
                raise Failure(prepared.get('error') or prepared.get('phase') or 'Preparation failed.')
            print()
            _apply_ready_status(prepared, assume_yes=args.yes, prompt_text='Install now?', style=style)
        return

    if action == 'remove':
        inv = _native_inventory()
        current_desired = list(inv.get('desired') or [])
        # Only this account's Flathub apps: removal runs `flatpak uninstall
        # --user`, which treats an app it doesn't have as already gone.
        rows = flathub.status().get('installed') or []
        fh_installed = {row['id']: row for row in rows if row.get('installation') == 'user'}
        fh_system = {row['id'] for row in rows if row.get('installation') == 'system'} - set(fh_installed)
        fh_by_name = {row.get('name', '').casefold(): row['id'] for row in fh_installed.values() if row.get('name')}

        fh_remove, nix_remove = [], []
        for raw in args.names:
            if source in ('auto', 'flathub') and raw in fh_system:
                raise Failure(f"'{raw}' is installed for every account on this computer, not from Software. "
                              f"Remove it with 'flatpak uninstall --system {raw}'.")
            if source in ('auto', 'flathub') and raw in fh_installed:
                fh_remove.append(raw)
                continue
            if source == 'flathub' and raw.casefold() in fh_by_name:
                fh_remove.append(fh_by_name[raw.casefold()])
                continue
            matched = _resolve_catalogue_app(raw)
            if paths.is_arch():
                from .backends.arch import software as arch_software
                sw_src = _catalogue_path().parent
                mapping = arch_software.load_arch_mapping(sw_src)
                vendor_recipes = arch_software.load_vendor_recipes()
                apps_spec = arch_software.load_arch_apps_spec(sw_src)
                arch_fh_id = None
                if matched:
                    entry = arch_software.resolve_catalogue_entry(
                        matched,
                        source=sw_src,
                        mapping=mapping,
                        vendor_recipes=vendor_recipes,
                        apps_spec=apps_spec,
                    )
                    if entry['delivery'] == 'flathub':
                        arch_fh_id = entry['flathub']
                        attr = matched['attribute']
                    else:
                        attr = entry['package'] or matched['attribute']
                else:
                    kind, pkg_name, _ = arch_software.resolve_software_item(
                        raw, mapping, vendor_recipes,
                    )
                    attr = pkg_name if kind in ('pacman', 'vendor') and pkg_name else raw
                    if kind == 'unavailable':
                        spec = apps_spec.get(raw.casefold(), '')
                        if spec.startswith('flathub:'):
                            arch_fh_id = spec.split(':', 1)[1].strip() or None
                if source in ('auto', 'flathub') and arch_fh_id:
                    if arch_fh_id in fh_system:
                        raise Failure(
                            f"'{raw}' is installed for every account on this computer, not from Software. "
                            f"Remove it with 'flatpak uninstall --system {arch_fh_id}'."
                        )
                    if arch_fh_id in fh_installed:
                        fh_remove.append(arch_fh_id)
                        continue
            else:
                attr = matched['attribute'] if matched else raw
            if source in ('auto', 'nix') and attr in current_desired:
                nix_remove.append(attr)
                continue
            if source == 'auto' and raw.casefold() in fh_by_name:
                fh_remove.append(fh_by_name[raw.casefold()])
                continue
            owned = next(
                (p for p in inv.get('packages') or []
                 if attr in (p.get('attributes') or []) or p.get('name') == attr),
                None,
            )
            if owned:
                owner = software.owner(owned)
                raise Failure(
                    f"'{raw}' is managed by {owner} (not Software) and cannot be removed with 'cybex apps remove'."
                )
            raise Failure(f"'{raw}' is not installed via Software or Flathub.")

        if fh_remove:
            started = flathub.start('remove', fh_remove)
            if json_mode and not nix_remove:
                print(json.dumps(started))
                return
            wait_for_flathub(started['task'], label=f'Removing {", ".join(fh_remove)}…')
            if not json_mode:
                print(style.ok(f'✓ Removed {", ".join(fh_remove)} from Flathub.'))

        if nix_remove:
            remaining = [pkg for pkg in current_desired if pkg not in set(nix_remove)]
            payload = json.dumps({'packages': remaining, 'previous': current_desired})
            if not json_mode:
                print(style.dim(f'Preparing removal of {", ".join(nix_remove)} (administrator authorization required)…'))
            previous_tx = cli.update_status().get('transaction')
            accepted = run_privileged('software', payload)
            if json_mode:
                print(json.dumps(accepted))
                return
            prepared = wait_for_update(accepted.get('requestId'), previous_tx=previous_tx)
            if prepared.get('state') != 'ready':
                raise Failure(prepared.get('error') or prepared.get('phase') or 'Preparation failed.')
            print()
            _apply_ready_status(prepared, assume_yes=args.yes, prompt_text='Remove now?', style=style)


# ---- `cybex cleanup` --------------------------------------------------------

def handle_cleanup(args, *, json_mode=False, style=None):
    from . import cli
    style = style or fmt.Style()
    cli.require_installed()
    action = getattr(args, 'cleanup_action', None)

    if action == 'status':
        data = _maintenance_status()
        print(json.dumps(data) if json_mode else fmt.format_cleanup_status(data, style=style))
        return

    if action == 'preview':
        if not json_mode:
            print(style.dim('Checking reclaimable disk space (administrator authorization required)…'))
        accepted = run_privileged('maintenance-preview')
        if json_mode:
            print(json.dumps(accepted))
            return
        preview = wait_for_maintenance(accepted.get('requestId'), target_states=('ready', 'failed'))
        if preview.get('state') != 'ready':
            raise Failure(preview.get('error') or 'Cleanup preview failed.')
        print(fmt.format_cleanup_preview(preview, style=style))
        return

    if action == 'resume':
        accepted = run_privileged('maintenance-resume')
        if json_mode:
            print(json.dumps(accepted))
            return
        result = wait_for_maintenance(accepted.get('requestId'), target_states=('done', 'failed'))
        if result.get('state') != 'done':
            raise Failure(result.get('error') or 'Resuming cleanup failed.')
        print(style.ok(f'✓ Cleanup finished (freed {fmt.human_bytes(result.get("reclaimedBytes", 0))}).'))
        return

    if action == 'pin':
        deployment = resolve_transaction(args.deployment)
        enabled = 'true' if args.state in ('on', 'true') else 'false'
        accepted = run_privileged('maintenance-pin', deployment, enabled)
        if json_mode:
            print(json.dumps(accepted))
            return
        wait_for_maintenance(accepted.get('requestId'), target_states=('idle', 'done', 'failed'))
        verb = 'Pinned' if enabled == 'true' else 'Unpinned'
        print(style.ok(f'✓ {verb} deployment {fmt.short_id(deployment)}.'))
        return

    if action == 'policy':
        current = _maintenance_status()
        previous = current.get('desiredPolicy') or current.get('policy')
        updated = dict(previous)
        changed = False
        if args.automatic is not None:
            updated['automatic'] = args.automatic == 'on'
            changed = True
        if args.keep_confirmed is not None:
            updated['keepConfirmed'] = args.keep_confirmed
            changed = True
        if args.keep_days is not None:
            updated['keepDays'] = args.keep_days
            changed = True
        if not changed:
            print(json.dumps(previous) if json_mode else fmt.format_cleanup_status(current, style=style))
            return
        from .maintenance import policy as validate_policy
        validate_policy(updated)
        payload = json.dumps({'previous': previous, 'policy': updated})
        if paths.is_arch() and paths.capabilities().get('immediateMaintenancePolicy'):
            accepted = run_privileged('maintenance-policy', payload)
            if json_mode:
                print(json.dumps(accepted))
                return
            if accepted.get('requestId'):
                wait_for_maintenance(
                    accepted['requestId'], target_states=('idle', 'done', 'failed')
                )
            print(style.ok('✓ Cleanup policy updated.'))
            return
        previous_tx = cli.update_status().get('transaction')
        accepted = run_privileged('maintenance-policy', payload)
        if json_mode:
            print(json.dumps(accepted))
            return
        prepared = wait_for_update(accepted.get('requestId'), previous_tx=previous_tx)
        if prepared.get('state') != 'ready':
            raise Failure(prepared.get('error') or 'Preparing policy change failed.')
        print()
        _apply_ready_status(prepared, assume_yes=args.yes, prompt_text='Apply cleanup policy?', style=style)
        return

    # Default: `cybex cleanup` or `cybex cleanup run`: preview -> confirm -> clean
    if not json_mode:
        print(style.dim('Checking reclaimable disk space (administrator authorization required)…'))
    accepted = run_privileged('maintenance-preview')
    preview = wait_for_maintenance(accepted.get('requestId'), target_states=('ready', 'failed'))
    if preview.get('state') != 'ready':
        raise Failure(preview.get('error') or 'Cleanup preview failed.')

    est = preview.get('estimatedBytes', 0)
    cands = preview.get('candidates') or []
    orphans = preview.get('orphanSnapshots') or []
    aborted = preview.get('abortedTransactions') or []
    if json_mode:
        print(json.dumps(preview))
        return
    print(fmt.format_cleanup_preview(preview, style=style))
    print()
    if est == 0 and not cands and not orphans and not aborted:
        print(style.ok('Nothing to clean up — disk space is already tidy.'))
        return
    if not fmt.confirm_prompt('Clean up now?', assume_yes=getattr(args, 'yes', False)):
        print(style.dim('Cancelled. Nothing was deleted.'))
        return
    review_id = preview.get('reviewId')
    token = preview.get('reviewToken')
    if not review_id or not token:
        raise Failure('The cleanup review has no valid token. Try again.')
    clean_req = run_privileged('maintenance-clean', review_id, token)
    done = wait_for_maintenance(clean_req.get('requestId'), target_states=('done', 'failed'))
    if done.get('state') != 'done':
        raise Failure(done.get('error') or 'Storage cleanup failed.')
    print(style.ok(f'✓ Freed {fmt.human_bytes(done.get("reclaimedBytes", 0))}.'))


# ---- `cybex region` ---------------------------------------------------------

def _list_timezones():
    res = subprocess.run(['timedatectl', 'list-timezones', '--no-pager'], text=True, capture_output=True, timeout=10, check=False)
    if res.returncode != 0:
        raise Failure('Could not list system timezones.')
    return sorted(line.strip() for line in res.stdout.splitlines() if line.strip())


def _list_locales():
    if paths.is_arch():
        supported = Path('/usr/share/i18n/SUPPORTED')
        if supported.is_file():
            found = set()
            for line in supported.read_text(encoding='utf-8', errors='replace').splitlines():
                parts = line.strip().split()
                if len(parts) >= 2 and parts[1].upper() == 'UTF-8':
                    loc = parts[0]
                    if loc.endswith(('.UTF-8', '.utf8')):
                        found.add(loc.replace('.utf8', '.UTF-8'))
            if found:
                return sorted(found)
    res = subprocess.run(['locale', '-a'], text=True, capture_output=True, timeout=10, check=False)
    if res.returncode != 0:
        raise Failure('Could not list installed locales.')
    return sorted({line.strip().replace('.utf8', '.UTF-8') for line in res.stdout.splitlines() if line.strip().endswith(('.utf8', '.UTF-8'))})


def handle_region(args, *, json_mode=False, style=None):
    from . import cli, configuration
    style = style or fmt.Style()
    action = getattr(args, 'region_action', None)

    if action in (None, 'status'):
        data = read_region_state()
        out = {'timezone': data['timezone'], 'locale': data['locale']}
        print(json.dumps(out) if json_mode else fmt.format_region(out, style=style))
        return

    if action == 'timezones':
        items = _list_timezones()
        if args.filter:
            needle = args.filter.casefold()
            items = [z for z in items if needle in z.casefold()]
        if json_mode:
            print(json.dumps(items))
        else:
            for item in items:
                print(item)
        return

    if action == 'locales':
        items = _list_locales()
        if args.filter:
            needle = args.filter.casefold()
            items = [loc for loc in items if needle in loc.casefold()]
        if json_mode:
            print(json.dumps(items))
        else:
            for item in items:
                print(item)
        return

    if action == 'set':
        cli.require_installed()
        if not args.timezone and not args.locale:
            raise Failure('Specify --timezone and/or --locale.')
        current = read_region_state()
        items = []
        preview_lines = []
        if args.timezone:
            if args.timezone not in _list_timezones():
                raise Failure(f"Unknown timezone '{args.timezone}'. Run 'cybex region timezones' to list valid ones.")
            items.append({'field': 'timezone', 'value': args.timezone, 'previous': current['timezone']})
            preview_lines.append(f'  Timezone   {style.dim(current["timezone"] or "unset")} → {style.ok(args.timezone)}')
        if args.locale:
            normalized = args.locale.replace('.utf8', '.UTF-8')
            if normalized not in _list_locales():
                raise Failure(f"Unknown locale '{args.locale}'. Run 'cybex region locales' to list installed locales.")
            items.append({'field': 'locale', 'value': normalized, 'previous': current['localeValues']})
            preview_lines.append(f'  Locale     {style.dim(current["locale"] or "unset")} → {style.ok(normalized)}')

        payload = {'changes': items}
        configuration.changes(payload)
        immediate = paths.is_arch() and paths.capabilities().get('immediateRegion')
        if not json_mode:
            print(style.bold('Region change'))
            for line in preview_lines:
                print(line)
            print()
            action_text = 'Applying change' if immediate else 'Preparing change'
            print(style.dim(f'{action_text} (administrator authorization required)…'))

        if immediate:
            accepted = run_privileged('region', json.dumps(payload))
            if json_mode:
                print(json.dumps(accepted))
                return
            print(style.ok('✓ Region settings updated.'))
            return

        previous_tx = cli.update_status().get('transaction')
        accepted = run_privileged('region', json.dumps(payload))
        if json_mode:
            print(json.dumps(accepted))
            return
        prepared = wait_for_update(previous_tx=previous_tx, unit='cybexos-region.service')
        if prepared.get('state') != 'ready':
            raise Failure(prepared.get('error') or prepared.get('phase') or 'Regional change preparation failed.')
        print()
        _apply_ready_status(prepared, assume_yes=args.yes, prompt_text='Apply region change now?', style=style)
