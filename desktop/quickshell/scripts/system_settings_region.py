"""Read region services; stage persistent NixOS declarations for changes.

On Arch Linux (base "arch" in /etc/cybexos/release.json, capability
immediateRegion) nothing is staged: cybexos-arch-region applies the timezone
at once and generates and sets a language for the next sign-in, through
pkexec and its own polkit action.
"""
import json
import os
import socket
import struct
import time

TIME = 'org.freedesktop.timedate1'
LOCALE = 'org.freedesktop.locale1'
# systemd's timedatectl lists the Zone and Link names of tzdata.zi; NixOS
# patches its zoneinfo path to /etc/zoneinfo.
ZONEINFO = ('/etc/zoneinfo', '/usr/share/zoneinfo')
_LOCALE_CHARS = frozenset('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.@+-')
_ZONE_CHARS = frozenset('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_+-/.')
LOCALE_CACHE_LIMIT = 1048576
RELEASE = '/etc/cybexos/release.json'
# Arch Linux's fixed system paths; the helper validates every value again as root.
ARCH_REGION = '/usr/bin/cybexos-arch-region'
ARCH_PKEXEC = '/usr/bin/pkexec'
ARCH_SUPPORTED = '/usr/share/i18n/SUPPORTED'
# Seconds for the authorization prompt and locale-gen together.
ARCH_APPLY_TIMEOUT = 180
DBUS_TIMEOUT = 5
DBUS_MESSAGE_LIMIT = 1048576


def __getattr__(name):
    # Lazy-load subprocess on first fallback/apply (or test patch) so cached
    # D-Bus snapshots never import subprocess/threading/selectors/warnings.
    if name == 'subprocess':
        import subprocess
        globals()['subprocess'] = subprocess
        return subprocess
    raise AttributeError(f'module {__name__!r} has no attribute {name!r}')


def base():
    """The installation's base from its release record; NixOS by default."""
    try:
        with open(os.environ.get('CYBEXOS_RELEASE_FILE') or RELEASE, encoding='utf-8') as stream:
            release = json.loads(stream.read(65536))
    except (OSError, ValueError):
        return 'nixos'
    return 'arch' if isinstance(release, dict) and release.get('base') == 'arch' else 'nixos'


def supported_locales(path=ARCH_SUPPORTED):
    """Arch Linux's generatable UTF-8 locales (/usr/share/i18n/SUPPORTED), or None."""
    try:
        with open(path, encoding='utf-8', errors='replace') as source:
            lines = source.read(4194304).splitlines()
    except OSError:
        return None
    found = set()
    for line in lines:
        words = line.split()
        if len(words) >= 2 and not words[0].startswith('#') and words[1].upper() == 'UTF-8' \
                and _valid_locale_name(words[0]):
            found.add(words[0].replace('.utf8', '.UTF-8'))
    return sorted(found) or None


def _valid_locale_name(value):
    return isinstance(value, str) and 1 <= len(value) <= 128 and all(ch in _LOCALE_CHARS for ch in value)


def _valid_zone_name(value):
    return (isinstance(value, str) and 1 <= len(value) <= 128 and not value.startswith('/')
            and '..' not in value and all(ch in _ZONE_CHARS for ch in value))


def _which(command):
    for directory in os.environ.get('PATH', '').split(os.pathsep):
        if not directory:
            continue
        candidate = os.path.join(directory, command)
        if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return candidate
    return ''


def choices(command):
    subprocess = globals().get('subprocess') or __getattr__('subprocess')
    result = subprocess.run(command, capture_output=True, text=True, timeout=5, check=False,
                            env={**os.environ, 'LC_ALL': 'C', 'SYSTEMD_PAGER': ''})
    if result.returncode:
        raise ValueError('System region choices are unavailable. Check systemd and language packages.')
    return sorted(set(result.stdout.splitlines()))


_choices = choices


def tzdata_cache_path():
    base = os.environ.get('XDG_CACHE_HOME') or os.path.join(os.path.expanduser('~'), '.cache')
    return os.path.join(base, 'cybexos', 'tzdata-cache.json')


def read_tzdata_cache(path, key):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
        with os.fdopen(fd, 'rb') as source:
            raw = source.read(LOCALE_CACHE_LIMIT + 1)
        value = json.loads(raw) if len(raw) <= LOCALE_CACHE_LIMIT else None
    except (OSError, ValueError, RecursionError):
        return None
    if not isinstance(value, dict) or value.get('key') != key:
        return None
    zones = value.get('zones')
    if (not isinstance(zones, list) or len(zones) < 2 or len(zones) > 4096
            or not all(_valid_zone_name(item) for item in zones)):
        return None
    return zones


def write_tzdata_cache(path, key, zones):
    import tempfile
    try:
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        fd, name = tempfile.mkstemp(prefix='.tzdata-', dir=os.path.dirname(path))
        try:
            with os.fdopen(fd, 'w', encoding='utf-8') as target:
                json.dump({'key': key, 'zones': zones}, target, separators=(',', ':'))
            os.replace(name, path)
        finally:
            if os.path.exists(name):
                os.unlink(name)
    except OSError:
        pass


def tzdata_zones():
    """timedatectl list-timezones, read from tzdata.zi as systemd reads it.

    Zone lines name a zone in their second word and Link lines in their
    third; UTC is always offered. A name without its zone file is left out,
    as distributions that split the legacy links out of tzdata do. None
    when there is no readable tzdata.zi.
    """
    cache_path = tzdata_cache_path()
    for directory in ZONEINFO:
        tzfile = os.path.join(directory, 'tzdata.zi')
        key = None
        try:
            real_dir = os.path.realpath(directory)
            real_file = os.path.realpath(tzfile)
            info = os.stat(real_file)
            dir_info = os.stat(real_dir)
            key = [real_dir, dir_info.st_mtime_ns, real_file, info.st_mtime_ns, info.st_size]
        except OSError:
            continue
        hit = read_tzdata_cache(cache_path, key)
        if hit is not None:
            return hit
        try:
            with open(tzfile, encoding='utf-8') as source:
                lines = source.read(16777216).splitlines()
        except (OSError, UnicodeError):
            continue
        zones = {'UTC'}
        for line in lines:
            words = line.split()
            if len(words) > 1 and words[0][0] in 'Zz':
                zones.add(words[1])
            elif len(words) > 2 and words[0][0] in 'Ll':
                zones.add(words[2])
        files = zone_files(directory)
        found = sorted(zone for zone in zones if zone == 'UTC' or zone in files
                       or os.path.isfile(os.path.join(directory, zone)))
        if len(found) > 1:
            if all(_valid_zone_name(item) for item in found):
                write_tzdata_cache(cache_path, key, found)
            return found
    return None


def zone_files(directory):
    """Every zone file name under a zoneinfo directory, without a stat each."""
    names = set()
    for root, folders, files in os.walk(directory):
        if root == directory:
            # Alternative copies of the whole database, never listed.
            folders[:] = [folder for folder in folders if folder not in ('posix', 'right')]
        prefix = os.path.relpath(root, directory)
        names.update(name if prefix == '.' else prefix + '/' + name for name in files)
    return names


def timezones():
    zones = tzdata_zones() if choices is _choices else None
    return zones or choices(['timedatectl', 'list-timezones', '--no-pager'])


def locale_cache_key():
    archive = os.environ.get('LOCALE_ARCHIVE')
    if not archive:
        return None
    try:
        real = os.path.realpath(archive)
        info = os.stat(real)
        tool = os.path.realpath(_which('locale')) if _which('locale') else ''
    except (OSError, ValueError):
        return None
    return [real, info.st_mtime_ns, info.st_size, os.environ.get('LOCPATH', ''), tool]


def locale_cache_path():
    base = os.environ.get('XDG_CACHE_HOME') or os.path.join(os.path.expanduser('~'), '.cache')
    return os.path.join(base, 'cybexos', 'locales-cache.json')


def read_locale_cache(path, key):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
        with os.fdopen(fd, 'rb') as source:
            raw = source.read(LOCALE_CACHE_LIMIT + 1)
        value = json.loads(raw) if len(raw) <= LOCALE_CACHE_LIMIT else None
    except (OSError, ValueError, RecursionError):
        return None
    if not isinstance(value, dict) or value.get('key') != key:
        return None
    locales = value.get('locales')
    if (not isinstance(locales, list) or len(locales) > 4096
            or not all(_valid_locale_name(item) for item in locales)):
        return None
    return locales


def write_locale_cache(path, key, locales):
    import tempfile
    try:
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        fd, name = tempfile.mkstemp(prefix='.locales-', dir=os.path.dirname(path))
        try:
            with os.fdopen(fd, 'w', encoding='utf-8') as target:
                json.dump({'key': key, 'locales': locales}, target, separators=(',', ':'))
            os.replace(name, path)
        finally:
            if os.path.exists(name):
                os.unlink(name)
    except OSError:
        pass


def installed_locales(cached=False):
    # localectl enumerates mutable locale directories. NixOS installs an
    # archive selected by LOCALE_ARCHIVE, which glibc's locale tool reads.
    # The page's list may come from a cache keyed on that archive; choices
    # that are applied are always checked against `locale -a` itself.
    key = locale_cache_key() if cached and choices is _choices else None
    path = locale_cache_path() if key else None
    if key:
        hit = read_locale_cache(path, key)
        if hit is not None:
            return hit
    locales = sorted({value.replace('.utf8', '.UTF-8') for value in choices(['locale', '-a'])
                      if value.endswith(('.utf8', '.UTF-8'))})
    if key and all(_valid_locale_name(item) for item in locales):
        write_locale_cache(path, key, locales)
    return locales


# ---- A minimal read-only D-Bus client ------------------------------------
# Reading two property sets this way avoids importing PyGObject on every
# page load. Anything unexpected returns None and Gio answers instead.

_ALIGN = {'y': 1, 'g': 1, 'v': 1, 'n': 2, 'q': 2, 'b': 4, 'i': 4, 'u': 4, 'h': 4, 's': 4, 'o': 4, 'a': 4,
          'x': 8, 't': 8, 'd': 8, '(': 8, '{': 8}
_FIXED = {'y': 'B', 'b': 'I', 'n': 'h', 'q': 'H', 'i': 'i', 'u': 'I', 'h': 'I', 'x': 'q', 't': 'Q', 'd': 'd'}


def _type_end(signature, index):
    code = signature[index]
    if code == 'a':
        return _type_end(signature, index + 1)
    if code in '({':
        close = ')' if code == '(' else '}'
        index += 1
        while signature[index] != close:
            index = _type_end(signature, index)
        return index + 1
    if code not in _ALIGN:
        raise ValueError('unsupported D-Bus type')
    return index + 1


def _types(signature):
    result, index = [], 0
    while index < len(signature):
        end = _type_end(signature, index)
        result.append(signature[index:end])
        index = end
    return result


class _Reader:
    def __init__(self, data, endian):
        self.data, self.endian, self.pos, self.depth = data, endian, 0, 0

    def align(self, size):
        self.pos += -self.pos % size
        if self.pos > len(self.data):
            raise ValueError('truncated D-Bus message')

    def fixed(self, code):
        size = struct.calcsize(_FIXED[code])
        self.align(size)
        value = struct.unpack_from(self.endian + _FIXED[code], self.data, self.pos)[0]
        self.pos += size
        return bool(value) if code == 'b' else value

    def text(self, length):
        end = self.pos + length
        if end >= len(self.data) or self.data[end] != 0:
            raise ValueError('malformed D-Bus string')
        value = self.data[self.pos:end].decode('utf-8')
        self.pos = end + 1
        return value

    def value(self, kind):
        self.depth += 1
        if self.depth > 32:
            raise ValueError('D-Bus value nested too deeply')
        try:
            code = kind[0]
            if code in _FIXED:
                return self.fixed(code)
            if code in 'so':
                return self.text(self.fixed('u'))
            if code == 'g':
                return self.text(self.fixed('y'))
            if code == 'v':
                inner = _types(self.value('g'))
                if len(inner) != 1:
                    raise ValueError('malformed D-Bus variant')
                return self.value(inner[0])
            if code == '(':
                members = _types(kind[1:-1])
                if not members:
                    raise ValueError('empty D-Bus struct')
                self.align(8)
                return tuple(self.value(item) for item in members)
            if code == 'a':
                length = self.fixed('u')
                element = kind[1:]
                self.align(_ALIGN[element[0]])
                end = self.pos + length
                if end > len(self.data):
                    raise ValueError('truncated D-Bus array')
                if element[0] == '{':
                    key, item = _types(element[1:-1])
                    result = {}
                    while self.pos < end:
                        self.align(8)
                        name = self.value(key)
                        result[name] = self.value(item)
                else:
                    result = []
                    while self.pos < end:
                        result.append(self.value(element))
                if self.pos != end:
                    raise ValueError('malformed D-Bus array')
                return result
            raise ValueError('unsupported D-Bus type')
        finally:
            self.depth -= 1


def _pad(buffer, size):
    buffer.extend(b'\0' * (-len(buffer) % size))


def _method_call(serial, destination, path, interface, member, argument=None):
    fields = bytearray()
    # The field array starts at offset 16, a multiple of 8, so alignment
    # within it equals alignment within the message.
    for code, kind, value in ((1, 'o', path), (2, 's', interface), (3, 's', member), (6, 's', destination),
                              *(((8, 'g', 's'),) if argument is not None else ())):
        _pad(fields, 8)
        fields += bytes((code, 1)) + kind.encode() + b'\0'
        encoded = value.encode()
        if kind == 'g':
            fields += bytes((len(encoded),)) + encoded + b'\0'
        else:
            _pad(fields, 4)
            fields += struct.pack('<I', len(encoded)) + encoded + b'\0'
    body = b''
    if argument is not None:
        encoded = argument.encode()
        body = struct.pack('<I', len(encoded)) + encoded + b'\0'
    message = bytearray(b'l\x01\x00\x01' + struct.pack('<III', len(body), serial, len(fields)))
    message += fields
    _pad(message, 8)
    return bytes(message + body)


def _receive(connection, size):
    data = bytearray()
    while len(data) < size:
        chunk = connection.recv(size - len(data))
        if not chunk:
            raise OSError('D-Bus connection closed')
        data += chunk
    return bytes(data)


def _read_message(connection, limit=DBUS_MESSAGE_LIMIT):
    head = _receive(connection, 16)
    endian = {ord('l'): '<', ord('B'): '>'}.get(head[0])
    if endian is None or head[3] != 1:
        raise ValueError('unexpected D-Bus message')
    body_length, serial, fields_length = struct.unpack_from(endian + 'III', head, 4)
    total = 16 + fields_length + (-(16 + fields_length) % 8) + body_length
    if total > limit:
        raise ValueError('D-Bus message too large')
    data = head + _receive(connection, total - 16)
    reader = _Reader(data, endian)
    reader.pos = 12
    fields = dict(reader.value('a(yv)'))
    reader.align(8)
    body = reader.value('(' + fields.get(8, '') + ')') if body_length else ()
    if reader.pos != len(data):
        raise ValueError('unexpected trailing bytes in D-Bus message')
    return head[1], fields, body


def system_bus_get_all(services):
    """{service: GetAll(service)} from the system bus, or None on any problem."""
    address = os.environ.get('DBUS_SYSTEM_BUS_ADDRESS')
    if address:
        # Only the plain socket path form; Gio handles everything else.
        if not address.startswith('unix:path=') or ',' in address or ';' in address:
            return None
        path = address[len('unix:path='):]
    else:
        path = '/run/dbus/system_bus_socket'
    deadline = time.monotonic() + DBUS_TIMEOUT
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM | socket.SOCK_CLOEXEC) as connection:
            connection.settimeout(DBUS_TIMEOUT)
            connection.connect(path)
            connection.sendall(b'\0AUTH EXTERNAL ' + str(os.getuid()).encode().hex().encode() + b'\r\n')
            reply = b''
            while not reply.endswith(b'\r\n'):
                chunk = connection.recv(512)
                if not chunk or len(reply) > 512:
                    return None
                reply += chunk
            if not reply.startswith(b'OK '):
                return None
            requests = {serial: service for serial, service in enumerate(services, 2)}
            connection.sendall(b'BEGIN\r\n'
                               + _method_call(1, 'org.freedesktop.DBus', '/org/freedesktop/DBus',
                                              'org.freedesktop.DBus', 'Hello')
                               + b''.join(_method_call(serial, service, '/' + service.replace('.', '/'),
                                                       'org.freedesktop.DBus.Properties', 'GetAll', service)
                                          for serial, service in requests.items()))
            results = {}
            while len(results) < len(requests):
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return None
                connection.settimeout(remaining)
                kind, fields, body = _read_message(connection)
                serial = fields.get(5)
                if kind == 3 and (serial in requests or serial == 1):
                    return None
                if kind == 2 and serial in requests:
                    if fields.get(8) != 'a{sv}' or len(body) != 1 or not isinstance(body[0], dict):
                        return None
                    results[requests[serial]] = body[0]
            return results
    except (OSError, ValueError, UnicodeError, struct.error, IndexError, KeyError, TypeError, RecursionError):
        return None


class RegionSettings:
    # Snapshot reads use the small client above; staging reads through Gio.
    wire_reads = True

    def __init__(self):
        self.bus = None

    def gio(self):
        if getattr(self, 'bus', None) is None:
            import sys
            if 'site' not in sys.modules:
                import site
                site.main()
            import gi
            gi.require_version('Gio', '2.0')
            from gi.repository import Gio, GLib
            self.Gio, self.GLib = Gio, GLib
            self.bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)

    def call(self, service, interface, method, signature, values, interactive=False):
        self.gio()
        try:
            flags = (self.Gio.DBusCallFlags.ALLOW_INTERACTIVE_AUTHORIZATION if interactive
                     else self.Gio.DBusCallFlags.NONE)
            return self.bus.call_sync(service, '/' + service.replace('.', '/'), interface, method,
                                      self.GLib.Variant(signature, values), None, flags,
                                      45000 if interactive else 5000, None).unpack()
        except self.GLib.Error as error:
            # Do not expose arbitrary D-Bus error text; identify the actionable cases.
            remote = self.Gio.DBusError.get_remote_error(error) or ''
            if any(word in remote.lower() for word in ('accessdenied', 'notauthorized', 'authfailed', 'cancelled')):
                raise ValueError('Authorization was cancelled or denied. Retry and approve the system prompt.') from error
            raise ValueError('The system region service did not finish. Refresh to check the current value before retrying.') from error

    def properties(self, service):
        if self.wire_reads and service in (TIME, LOCALE):
            # One connection answers both services a snapshot reads.
            if getattr(self, 'wire', None) is None:
                self.wire = system_bus_get_all((TIME, LOCALE)) or {}
            if service in self.wire:
                return self.wire[service]
        return self.call(service, 'org.freedesktop.DBus.Properties', 'GetAll', '(s)', (service,))[0]

    def snapshot(self):
        self.wire = None
        timezone = self.properties(TIME)
        locale = self.properties(LOCALE).get('Locale', [])
        return {'timezone': timezone.get('Timezone', ''),
                'locale': next((value[5:] for value in locale if value.startswith('LANG=')), ''),
                'localeValues': locale,
                'timezones': timezones(),
                'locales': self.locales(cached=True)}

    def locales(self, cached=False):
        # Arch Linux generates a chosen language on demand, so every
        # supported UTF-8 locale is a choice; NixOS offers installed ones.
        if base() == 'arch':
            supported = supported_locales()
            if supported:
                return sorted(set(supported) | set(installed_locales(cached=cached)))
        return installed_locales(cached=cached)

    def dispatch(self, request):
        action = request.get('action', 'snapshot')
        if action == 'snapshot':
            return self.snapshot()
        if action == 'stage':
            # Validation reads go through Gio and the tools themselves.
            self.wire_reads = False
            # One preview for every pending regional change, so a timezone and
            # a language chosen together build one generation and one restart.
            items = request.get('changes')
            if not isinstance(items, list) or not 1 <= len(items) <= 2 \
                    or len({item.get('field') for item in items if isinstance(item, dict)}) != len(items):
                raise ValueError('Choose a timezone or a language to apply')
            staged = []
            for item in items:
                field, value, previous = item.get('field'), item.get('value'), item.get('previous')
                if field == 'timezone':
                    if not isinstance(value, str) or value not in choices(['timedatectl', 'list-timezones', '--no-pager']):
                        raise ValueError('Choose an installed timezone')
                    if previous != self.properties(TIME).get('Timezone', ''):
                        raise ValueError('The timezone changed elsewhere. Discard the pending change and refresh before applying.')
                elif field == 'locale':
                    if not isinstance(value, str) or value not in self.locales():
                        raise ValueError('Choose an installed locale. Install its language pack first if it is missing.')
                    if previous != self.properties(LOCALE).get('Locale', []):
                        raise ValueError('System language settings changed elsewhere. Discard the pending change and refresh before applying.')
                else:
                    raise ValueError('Unknown region operation')
                staged.append((field, value, previous))
            if base() == 'arch':
                return self.apply_arch(staged)
            return self.stage(staged)
        raise ValueError('Unknown region operation')

    def stage(self, items):
        command = ['cybex', 'config', 'region']
        for field, value, previous in items:
            command += [field, value, json.dumps(previous)]
        subprocess = globals().get('subprocess') or __getattr__('subprocess')
        result = subprocess.run(command, capture_output=True, text=True, timeout=50)
        if result.returncode:
            raise ValueError('Regional preview could not start. Check authorization and cybex update status.')
        return {'staged': True, 'message': 'Preparing the system change. Review it in Software → Updates, then restart to use it.'}

    def apply_arch(self, items):
        """Apply now on Arch Linux; a new language is used from the next sign-in."""
        payload = {'changes': [{'field': field, 'value': value, 'previous': previous}
                               for field, value, previous in items]}
        subprocess = globals().get('subprocess') or __getattr__('subprocess')
        try:
            # The polkit prompt waits for the person, and locale-gen then builds
            # the new language: a few minutes, not seconds.
            result = subprocess.run([ARCH_PKEXEC, ARCH_REGION, '--payload', json.dumps(payload)],
                                    capture_output=True, text=True, timeout=ARCH_APPLY_TIMEOUT)
        except subprocess.TimeoutExpired:
            raise ValueError('The region change took too long. Refresh to check the current value before retrying.') from None
        except OSError:
            raise ValueError('The region helper is not installed. Check the Cybex OS installation.') from None
        if result.returncode in (126, 127):
            raise ValueError('Authorization was cancelled or denied. Retry and approve the system prompt.')
        try:
            value = json.loads(result.stdout) if result.returncode == 0 else None
        except ValueError:
            value = None
        if not isinstance(value, dict) or value.get('applied') is not True:
            raise ValueError('The region change could not be applied. Refresh to check the current value before retrying.')
        fields = {field for field, _value, _previous in items}
        relogin = value.get('reloginRequired') is True
        message = ('Timezone changed. The new language takes effect the next time you sign in.'
                   if relogin and 'timezone' in fields
                   else 'The new language takes effect the next time you sign in.' if relogin
                   else 'Timezone changed.')
        return {'staged': False, 'applied': True, 'reloginRequired': relogin, 'message': message}
