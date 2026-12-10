"""Personal input preferences. Reloads preserve the final user.lua layer."""
import hashlib
import json
import math
import os
from pathlib import Path
import socket

MAX_BYTES = 262144
_TOKEN_CHARS = frozenset('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-')
SHORTCUTS = ('', 'grp:alt_shift_toggle', 'grp:ctrl_shift_toggle', 'grp:caps_toggle')
# Hyprland's own socket answers what `hyprctl` would, without starting it.
MAX_REPLY = 4194304
SOCKET_TIMEOUT = 5
OPTIONS = (('kb_layout', 'str'), ('kb_variant', 'str'), ('kb_options', 'str'),
           ('touchpad:tap_to_click', 'bool'), ('touchpad:natural_scroll', 'bool'), ('sensitivity', 'float'))
# Re-run only the personal input layer in the running configuration, as a
# reload would, and report the loader's contained error the same way.
RELOAD_PREFERENCES = ('_G.__cybexos_input_error = nil; package.loaded["input_preferences"] = nil; '
                      'require("input_preferences"); assert(__cybexos_input_error == nil, __cybexos_input_error)')
CATALOG_LIMIT = 8388608


def _is_token(value):
    return isinstance(value, str) and 1 <= len(value) <= 64 and all(ch in _TOKEN_CHARS for ch in value)


def run(args):
    import subprocess
    result = subprocess.run(args, capture_output=True, text=True, timeout=8, check=False)
    if result.returncode:
        raise ValueError('Could not apply this change to the desktop. Try again.')
    return result.stdout.strip()


_default_run = run


def hyprland_request(request):
    """Hyprland's reply to one socket request, or None when it cannot be asked.

    The request and reply are exactly hyprctl's (`j/devices`, `/eval CODE`,
    `[[BATCH]]...`). None means: use hyprctl instead.
    """
    signature = os.environ.get('HYPRLAND_INSTANCE_SIGNATURE', '')
    if not signature or '/' in signature or signature in ('.', '..'):
        return None
    runtime = os.environ.get('XDG_RUNTIME_DIR') or f'/run/user/{os.getuid()}'
    path = os.path.join(runtime, 'hypr', signature, '.socket.sock')
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM | socket.SOCK_CLOEXEC) as connection:
            connection.settimeout(SOCKET_TIMEOUT)
            connection.connect(path)
            connection.sendall(request.encode())
            chunks, size = [], 0
            while True:
                chunk = connection.recv(65536)
                if not chunk:
                    break
                size += len(chunk)
                if size > MAX_REPLY:
                    return None
                chunks.append(chunk)
        return b''.join(chunks).decode('utf-8')
    except (OSError, UnicodeError, ValueError):
        return None


def json_replies(text, count):
    """Split a batch reply into its JSON documents; None unless exactly `count`."""
    decoder = json.JSONDecoder()
    values, index = [], 0
    try:
        while True:
            while index < len(text) and text[index].isspace():
                index += 1
            if index == len(text):
                break
            value, index = decoder.raw_decode(text, index)
            values.append(value)
    except (ValueError, RecursionError):
        return None
    return values if len(values) == count else None


def reject_duplicates(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError('Duplicate input preference key')
        result[key] = value
    return result


def validate(document):
    if not isinstance(document, dict) or type(document.get('v')) not in (int, float) or document['v'] != 1:
        raise ValueError('Unsupported input preferences version')
    keyboard = document.get('keyboard', {})
    touchpad = document.get('touchpad', {})
    if not isinstance(keyboard, dict) or not isinstance(touchpad, dict):
        raise ValueError('Invalid input preferences')
    if 'layouts' in keyboard:
        layouts = keyboard['layouts']
        if not isinstance(layouts, list) or not 1 <= len(layouts) <= 4:
            raise ValueError('Choose between one and four keyboard layouts')
        for entry in layouts:
            if (not isinstance(entry, dict) or not isinstance(entry.get('layout'), str)
                    or not _is_token(entry['layout']) or not isinstance(entry.get('variant', ''), str)
                    or (entry.get('variant') and not _is_token(entry['variant']))):
                raise ValueError('Invalid keyboard layout or variant')
    if 'shortcut' in keyboard and keyboard['shortcut'] not in SHORTCUTS:
        raise ValueError('Invalid layout switching shortcut')
    for key in ('tap', 'naturalScroll', 'workspaceSwipe'):
        if key in touchpad and type(touchpad[key]) is not bool:
            raise ValueError('Touchpad switches must be true or false')
    if 'sensitivity' in touchpad:
        value = touchpad['sensitivity']
        if type(value) not in (int, float) or not math.isfinite(value) or not -1 <= value <= 1:
            raise ValueError('Touchpad sensitivity must be between -1 and 1')
    return document


def valid_catalog(value):
    if not isinstance(value, list) or len(value) > 4096:
        return False
    expected_item = {'value', 'label', 'variants'}
    expected_var = {'value', 'label'}
    default_var = {'value': '', 'label': 'Default'}
    for item in value:
        if (not isinstance(item, dict) or item.keys() != expected_item
                or not _is_token(item['value']) or not isinstance(item['label'], str)):
            return False
        variants = item['variants']
        if not isinstance(variants, list) or variants[:1] != [default_var]:
            return False
        for variant in variants[1:]:
            if (not isinstance(variant, dict) or variant.keys() != expected_var
                    or not _is_token(variant['value']) or not isinstance(variant['label'], str)):
                return False
    return True


def catalog_cache(path):
    """The cache file for this exact evdev.xml, or None when it is not cached.

    Only read-only system data (the Nix store, /usr/share) is cached; a file
    this user can still edit is parsed each time.
    """
    try:
        real = os.path.realpath(path)
        info = os.stat(real)
        if os.access(real, os.W_OK):
            return None
    except (OSError, TypeError, ValueError):
        return None
    base = os.environ.get('XDG_CACHE_HOME') or os.path.join(os.path.expanduser('~'), '.cache')
    identity = json.dumps([real, info.st_mtime_ns, info.st_size])
    return os.path.join(base, 'cybexos', f'xkb-catalog-{hashlib.sha256(identity.encode()).hexdigest()}.json')


def read_catalog_cache(cache):
    try:
        fd = os.open(cache, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
        with os.fdopen(fd, 'rb') as source:
            raw = source.read(CATALOG_LIMIT + 1)
        value = json.loads(raw) if len(raw) <= CATALOG_LIMIT else None
        return value if valid_catalog(value) else None
    except (OSError, ValueError, RecursionError):
        return None


def write_catalog_cache(cache, value):
    """Atomic, private write; the previous catalog's cache file goes."""
    import tempfile
    cache_path = Path(cache)
    try:
        cache_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        fd, name = tempfile.mkstemp(prefix='.xkb-catalog-', dir=cache_path.parent)
        try:
            with os.fdopen(fd, 'w', encoding='utf-8') as target:
                json.dump(value, target, ensure_ascii=False, separators=(',', ':'))
            os.replace(name, cache_path)
        finally:
            if os.path.exists(name):
                os.unlink(name)
        for stale in cache_path.parent.glob('xkb-catalog-*.json'):
            if stale.name != cache_path.name:
                stale.unlink(missing_ok=True)
    except OSError:
        pass


def catalog(path=None):
    # NixOS has no /usr/share. The desktop wrapper sets libxkbcommon's own
    # XKB_CONFIG_ROOT to the xkeyboard-config that libxkbcommon was built with.
    if path is None:
        path = os.path.join(os.environ.get('XKB_CONFIG_ROOT') or '/usr/share/X11/xkb', 'rules/evdev.xml')
    # The registry is large and changes only with xkeyboard-config, so its
    # parsed form is kept beside its identity (path, mtime and size).
    cache = catalog_cache(path)
    cached = read_catalog_cache(cache) if cache else None
    if cached is not None:
        return cached
    result = parse_catalog(path)
    if cache and valid_catalog(result):
        write_catalog_cache(cache, result)
    return result


def parse_catalog(path):
    import xml.etree.ElementTree as ET
    result = []
    for layout in ET.parse(path).getroot().findall('./layoutList/layout'):
        info = layout.find('configItem')
        name = info.findtext('name', '')
        if not _is_token(name):
            continue
        variants = [{'value': '', 'label': 'Default'}]
        for entry in layout.findall('./variantList/variant/configItem'):
            variant = entry.findtext('name', '')
            if _is_token(variant):
                variants.append({'value': variant, 'label': entry.findtext('description', variant)})
        result.append({'value': name, 'label': info.findtext('description', name), 'variants': variants})
    return result


class InputSettings:
    def __init__(self):
        self.path = Path(os.environ.get('XDG_CONFIG_HOME') or Path.home() / '.config') / 'cybexos/input.json'

    def read(self):
        if self.path.is_symlink():
            raise ValueError('Input preferences are a symlink; edit the linked file directly.')
        try:
            with self.path.open('rb') as source:
                raw = source.read(MAX_BYTES + 1)
        except FileNotFoundError:
            raw = b''
        if len(raw) > MAX_BYTES:
            raise ValueError('Input preferences are too large')
        try:
            document = validate(json.loads(raw, object_pairs_hook=reject_duplicates)) if raw else {'v': 1}
        except (ValueError, UnicodeError, RecursionError) as error:
            raise ValueError('Input preferences are invalid. Repair input.json before applying changes.') from error
        return document, hashlib.sha256(raw).hexdigest(), raw

    def option(self, name, field):
        return self.option_value(json.loads(run(['hyprctl', '-j', 'getoption', 'input:' + name])), field)

    @staticmethod
    def option_value(value, field):
        if not isinstance(value, dict):
            raise ValueError('Hyprland did not report its input configuration')
        if field == 'bool':
            # Current Hyprland reports Boolean options as JSON booleans;
            # older releases encoded the same switches as integer 0/1.
            # Do not coerce strings such as "false" into a true switch.
            if 'bool' in value and type(value['bool']) is bool:
                return value['bool']
            if 'bool' not in value and type(value.get('int')) is int and value['int'] in (0, 1):
                return bool(value['int'])
            raise ValueError('Hyprland did not report its input configuration')
        if field not in value:
            raise ValueError('Hyprland did not report its input configuration')
        return value[field]

    def live(self):
        """Hyprland's input options and devices from one batched socket request.

        None when the socket cannot answer them all, and whenever `run` is
        replaced (tests), so the hyprctl path is the one exercised there.
        """
        if run is not _default_run:
            return None
        reply = hyprland_request('[[BATCH]]' + ';'.join(['j/getoption input:' + name for name, _ in OPTIONS]
                                                         + ['j/devices']))
        values = json_replies(reply, len(OPTIONS) + 1) if reply is not None else None
        if values is None:
            return None
        return {name: self.option_value(value, field)
                for (name, field), value in zip(OPTIONS, values)}, values[-1]

    def snapshot(self):
        document, version, _ = self.read()
        live = self.live()
        if live is None:
            layouts = str(self.option('kb_layout', 'str')).split(',')
            variants = str(self.option('kb_variant', 'str')).split(',')
            options = str(self.option('kb_options', 'str')).split(',')
            devices = json.loads(run(['hyprctl', '-j', 'devices']))
            touchpad = {'tap': self.option('touchpad:tap_to_click', 'bool'),
                        'naturalScroll': self.option('touchpad:natural_scroll', 'bool'),
                        'sensitivity': float(self.option('sensitivity', 'float'))}
        else:
            values, devices = live
            layouts, variants, options = (str(values[name]).split(',')
                                          for name in ('kb_layout', 'kb_variant', 'kb_options'))
            touchpad = {'tap': values['touchpad:tap_to_click'],
                        'naturalScroll': values['touchpad:natural_scroll'],
                        'sensitivity': float(values['sensitivity'])}
        return {'version': version, 'catalog': catalog(), 'preferences': document,
                'keyboard': {'layouts': [{'layout': name, 'variant': variants[index] if index < len(variants) else ''}
                                         for index, name in enumerate(layouts)],
                             'shortcut': next((option for option in options if option.startswith('grp:')), ''),
                             'active': [{'name': item.get('name', ''), 'layout': item.get('active_keymap', '')}
                                        for item in devices.get('keyboards', []) if item.get('main', False)]},
                'touchpad': {'tap': touchpad['tap'],
                             'naturalScroll': touchpad['naturalScroll'],
                             # A gesture, which Hyprland does not report as an
                             # option: input.lua registers it unless saved off.
                             'workspaceSwipe': document.get('touchpad', {}).get('workspaceSwipe', True),
                             'sensitivity': touchpad['sensitivity']}}

    def reload_in_place(self, patch):
        """Apply saved preferences by re-running only input_preferences.lua.

        Equivalent to a reload only when nothing loads after it that could
        override input (user.lua) and no gesture has to be re-registered
        (workspaceSwipe). True when Hyprland confirmed; None when it could
        not be asked, so the caller reloads; a refusal raises.
        """
        user = Path(os.environ.get('XDG_CONFIG_HOME') or Path.home() / '.config') / 'cybexos/hypr/user.lua'
        if run is not _default_run or 'workspaceSwipe' in patch or os.path.lexists(user):
            return None
        reply = hyprland_request('/eval ' + RELOAD_PREFERENCES)
        if reply is None:
            return None
        if reply.strip().lower() != 'ok':
            raise ValueError('Hyprland rejected the saved input preferences')
        return True

    def atomic_write(self, raw):
        import tempfile
        fd, name = tempfile.mkstemp(prefix='.input-', dir=self.path.parent)
        try:
            with os.fdopen(fd, 'wb') as target:
                target.write(raw)
                target.flush()
                os.fsync(target.fileno())
            os.replace(name, self.path)
            directory = os.open(self.path.parent, os.O_RDONLY | os.O_DIRECTORY)
            try:
                os.fsync(directory)
            finally:
                os.close(directory)
        finally:
            if os.path.exists(name):
                os.unlink(name)

    def dispatch(self, request):
        action = request.get('action', 'snapshot')
        if action == 'snapshot':
            return self.snapshot()
        if action == 'switch':
            reply = hyprland_request('/switchxkblayout all next') if run is _default_run else None
            if reply is None:
                run(['hyprctl', 'switchxkblayout', 'all', 'next'])
            elif reply.startswith('error:'):
                # hyprctl exits non-zero for exactly these replies.
                raise ValueError('Could not apply this change to the desktop. Try again.')
            return {'message': 'Keyboard layout switched'}
        if action != 'apply' or request.get('section') not in ('keyboard', 'touchpad'):
            raise ValueError('Unknown input operation')
        section = request['section']
        patch = request.get('values')
        allowed = {'keyboard': {'layouts', 'shortcut'},
                   'touchpad': {'tap', 'naturalScroll', 'workspaceSwipe', 'sensitivity'}}[section]
        if not isinstance(patch, dict) or not patch or set(patch) - allowed:
            raise ValueError('Invalid input change')
        self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        import copy
        import fcntl
        lock_fd = os.open(self.path.with_suffix('.lock'), os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        with os.fdopen(lock_fd, 'w') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            document, version, previous = self.read()
            if request.get('version') != version:
                raise ValueError('Input preferences changed elsewhere. Discard the pending edits and refresh before applying.')
            candidate = copy.deepcopy(document)
            candidate.setdefault(section, {}).update(patch)
            validate(candidate)
            if section == 'keyboard' and 'layouts' in patch:
                available = {item['value']: {variant['value'] for variant in item['variants']} for item in catalog()}
                for entry in patch['layouts']:
                    if entry.get('variant', '') not in available.get(entry['layout'], set()):
                        raise ValueError('That keyboard layout or variant is not installed')
                # Preserve future per-layout metadata for unchanged identities.
                old = {(entry['layout'], entry.get('variant', '')): entry for entry in document.get('keyboard', {}).get('layouts', [])}
                candidate[section]['layouts'] = [{**old.get((entry['layout'], entry.get('variant', '')), {}), **entry}
                                                  for entry in patch['layouts']]
            payload = (json.dumps(candidate, ensure_ascii=False, allow_nan=False, indent=2) + '\n').encode()
            if len(payload) > MAX_BYTES:
                raise ValueError('Input preferences are too large')
            try:
                self.atomic_write(payload)
                if not self.reload_in_place(patch):
                    output = run(['hyprctl', 'reload'])
                    if output.lower() != 'ok':
                        raise ValueError('Hyprland rejected the input configuration')
                    # The loader contains errors to keep the compositor alive;
                    # reload's acknowledgement alone therefore cannot prove success.
                    output = run(['hyprctl', 'eval', 'assert(__cybexos_input_error == nil, __cybexos_input_error)'])
                    if output.lower() != 'ok':
                        raise ValueError('Hyprland rejected the saved input preferences')
            except Exception as error:
                if previous:
                    self.atomic_write(previous)
                else:
                    self.path.unlink(missing_ok=True)
                try:
                    run(['hyprctl', 'reload'])
                except Exception:
                    raise ValueError('Input preferences were restored, but Hyprland could not reload. Sign out to restore the session.') from error
                raise ValueError('Could not apply the change, so your previous settings were restored.') from error
        # Hash the exact committed bytes, including the newline. Re-reading
        # after releasing the lock could return another writer's version.
        return {'version': hashlib.sha256(payload).hexdigest(),
                'message': 'Input preferences saved. Personal Hyprland overrides still take precedence.'}
