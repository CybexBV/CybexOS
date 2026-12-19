"""Immediate timezone, locale and console keymap configuration for Arch Linux."""
from __future__ import annotations

import json
from pathlib import Path
import re
from typing import Any

from ... import configuration
from ...common import CommandFailure, Failure, Runner, atomic, read

DEFAULT_ZONEINFO = Path('/usr/share/zoneinfo')
DEFAULT_SUPPORTED = Path('/usr/share/i18n/SUPPORTED')
DEFAULT_LOCALE_GEN = Path('/etc/locale.gen')
DEFAULT_MACHINE_JSON = Path('/etc/cybexos/machine.json')

TIMEZONE_RE = re.compile(r'^[A-Za-z0-9_+.-]+(?:/[A-Za-z0-9_+.-]+)*$')
LOCALE_RE = re.compile(r'^[A-Za-z]{2,3}(?:_[A-Za-z0-9]+)?(?:\.[A-Za-z0-9-]+)?(?:@[A-Za-z0-9_]+)?$')
KEYMAP_RE = re.compile(r'^[A-Za-z0-9_+-]{1,64}$')


def validate_timezone(
    timezone: str,
    *,
    zoneinfo_dir: str | Path = DEFAULT_ZONEINFO,
) -> str:
    """Strictly validate an IANA timezone name against `/usr/share/zoneinfo`."""
    if (not isinstance(timezone, str) or not TIMEZONE_RE.fullmatch(timezone)
            or timezone.startswith('/') or '..' in timezone.split('/')):
        raise Failure(f'Invalid timezone: {timezone!r}')
    base = Path(zoneinfo_dir).resolve()
    candidate = (base / timezone).resolve()
    if not candidate.is_relative_to(base) or not candidate.is_file():
        raise Failure(f'Unknown timezone "{timezone}". Choose a valid IANA timezone.')
    return timezone


def supported_locales(supported_path: str | Path = DEFAULT_SUPPORTED) -> set[str]:
    """Read supported UTF-8 locales from `/usr/share/i18n/SUPPORTED`."""
    path = Path(supported_path)
    if not path.is_file():
        raise Failure(f'Supported locale list is missing: {path}')
    locales: set[str] = set()
    for raw in path.read_text(encoding='utf-8', errors='replace').splitlines():
        line = raw.strip()
        if not line or line.startswith('#'):
            continue
        parts = line.split()
        if len(parts) >= 2 and parts[1].upper() == 'UTF-8':
            locales.add(parts[0])
    return locales


def validate_locale(
    locale: str,
    *,
    supported_path: str | Path = DEFAULT_SUPPORTED,
) -> str:
    """Strictly validate a UTF-8 locale against `/usr/share/i18n/SUPPORTED`."""
    if not isinstance(locale, str) or not locale or len(locale) > 80:
        raise Failure(f'Invalid locale: {locale!r}')
    normalized = locale.replace('.utf8', '.UTF-8')
    if not LOCALE_RE.fullmatch(normalized):
        raise Failure(f'Invalid locale: {locale!r}')
    available = supported_locales(supported_path)
    if normalized not in available:
        raise Failure(f'Unsupported locale "{normalized}". Choose a UTF-8 locale from SUPPORTED.')
    return normalized


def validate_keymap(keymap: str, *, run: Any = None) -> str:
    """Validate a console keymap name (and check `localectl list-keymaps` if available)."""
    if not isinstance(keymap, str) or not KEYMAP_RE.fullmatch(keymap):
        raise Failure(f'Invalid console keymap: {keymap!r}')
    if run is not None:
        try:
            listed = run('localectl', 'list-keymaps', '--no-pager', timeout=30).splitlines()
        except (CommandFailure, Failure, OSError):
            listed = []
        if listed and keymap not in {line.strip() for line in listed}:
            raise Failure(f'Unknown console keymap "{keymap}".')
    return keymap


def enable_locale_in_gen(
    locale: str,
    *,
    locale_gen_path: str | Path = DEFAULT_LOCALE_GEN,
) -> bool:
    """Ensure `<locale> UTF-8` is uncommented in `/etc/locale.gen` atomically."""
    path = Path(locale_gen_path)
    target_line = f'{locale} UTF-8'
    lines = (
        path.read_text(encoding='utf-8', errors='replace').splitlines()
        if path.is_file() else []
    )
    changed = False
    found = False
    out: list[str] = []
    for line in lines:
        stripped = line.strip()
        if stripped == target_line:
            found = True
            out.append(line)
            continue
        uncommented = stripped.lstrip('#').strip()
        if uncommented == target_line and not found:
            found = True
            changed = True
            out.append(target_line)
            continue
        out.append(line)
    if not found:
        out.append(target_line)
        changed = True
    if changed or not path.is_file():
        atomic(path, ('\n'.join(out) + '\n').encode('utf-8'), 0o644)
    return changed


def _check_previous(field: str, expected: Any, run: Any) -> None:
    if expected is None:
        return
    if field == 'timezone':
        current = run('timedatectl', 'show', '--property=Timezone', '--value', timeout=15).strip()
        if current != expected:
            raise Failure('The current timezone changed. Refresh before applying again.')
    elif field == 'locale':
        try:
            raw = run(
                'busctl', '--system', '--json=short', 'get-property',
                'org.freedesktop.locale1', '/org/freedesktop/locale1',
                'org.freedesktop.locale1', 'Locale',
                timeout=15,
            )
            parsed = json.loads(raw)
            current_list = parsed.get('data') if isinstance(parsed, dict) else None
        except (CommandFailure, Failure, ValueError, OSError):
            return
        if (isinstance(current_list, list) and isinstance(expected, list)
                and sorted(current_list) != sorted(expected)):
            raise Failure('The current locale changed. Refresh before applying again.')


def _update_machine_json(
    machine_path: Path,
    *,
    timezone: str | None = None,
    locale: str | None = None,
    keymap: str | None = None,
) -> None:
    if not machine_path.is_file():
        return
    data = read(machine_path)
    if not isinstance(data, dict):
        return
    updated = dict(data)
    if timezone is not None:
        updated['timezone'] = timezone
    if locale is not None:
        updated['locale'] = locale
    if keymap is not None:
        updated['keyboard'] = keymap
    if updated != data:
        atomic(machine_path, updated, 0o644)


def apply_region(
    payload: dict[str, Any] | None = None,
    *,
    timezone: str | None = None,
    locale: str | None = None,
    keymap: str | None = None,
    run: Any = None,
    zoneinfo_dir: str | Path = DEFAULT_ZONEINFO,
    supported_path: str | Path = DEFAULT_SUPPORTED,
    locale_gen_path: str | Path = DEFAULT_LOCALE_GEN,
    machine_path: str | Path = DEFAULT_MACHINE_JSON,
    check_previous: bool = True,
) -> dict[str, Any]:
    """Apply timezone, locale and/or console keymap immediately on Arch Linux."""
    runner = run or Runner()
    tz_val = timezone
    loc_val = locale
    km_val = keymap
    previous_map: dict[str, Any] = {}

    if payload is not None:
        if 'changes' in payload:
            for item in configuration.changes(payload):
                field = item['field']
                if field == 'timezone':
                    tz_val = item['value']
                    previous_map['timezone'] = item.get('previous')
                elif field == 'locale':
                    loc_val = item['value']
                    previous_map['locale'] = item.get('previous')
        else:
            if not isinstance(payload, dict):
                raise Failure('Invalid regional configuration request.')
            tz_val = payload.get('timezone', tz_val)
            loc_val = payload.get('locale', loc_val)
            km_val = payload.get('keymap', payload.get('keyboard', km_val))

    if tz_val is None and loc_val is None and km_val is None:
        raise Failure('Specify at least one of timezone, locale, or keymap.')

    # Validate every requested field strictly before modifying anything.
    valid_tz = (
        validate_timezone(tz_val, zoneinfo_dir=zoneinfo_dir) if tz_val is not None else None
    )
    valid_loc = (
        validate_locale(loc_val, supported_path=supported_path) if loc_val is not None else None
    )
    valid_km = validate_keymap(km_val, run=runner) if km_val is not None else None

    if check_previous:
        if valid_tz is not None and 'timezone' in previous_map:
            _check_previous('timezone', previous_map['timezone'], runner)
        if valid_loc is not None and 'locale' in previous_map:
            _check_previous('locale', previous_map['locale'], runner)

    relogin_required = False
    if valid_tz is not None:
        try:
            runner('timedatectl', 'set-timezone', valid_tz, timeout=30)
        except (CommandFailure, OSError) as error:
            raise Failure(f'Could not set timezone to {valid_tz}.') from error

    if valid_loc is not None:
        enable_locale_in_gen(valid_loc, locale_gen_path=locale_gen_path)
        try:
            runner('locale-gen', timeout=120)
            runner('localectl', 'set-locale', f'LANG={valid_loc}', timeout=30)
        except (CommandFailure, OSError) as error:
            raise Failure(f'Could not generate and apply locale {valid_loc}.') from error
        relogin_required = True

    if valid_km is not None:
        try:
            runner('localectl', 'set-keymap', valid_km, timeout=30)
        except (CommandFailure, OSError) as error:
            raise Failure(f'Could not set console keymap to {valid_km}.') from error

    _update_machine_json(
        Path(machine_path), timezone=valid_tz, locale=valid_loc, keymap=valid_km,
    )

    result: dict[str, Any] = {
        'applied': True,
        'reloginRequired': relogin_required,
    }
    if valid_tz is not None:
        result['timezone'] = valid_tz
    if valid_loc is not None:
        result['locale'] = valid_loc
    if valid_km is not None:
        result['keymap'] = valid_km
    if relogin_required:
        result['notice'] = 'Sign out and sign back in for every application to use the new locale.'
    return result
