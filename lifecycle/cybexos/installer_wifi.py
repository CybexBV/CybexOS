"""The Wi-Fi network joined in the live installer, kept for the installed system.

NetworkManager owns /etc/NetworkManager/system-connections on both bases, as
private files of root that no update replaces: NixOS leaves it alone, and an
Arch update takes the live directory along (backends/arch/etc_merge.py). The
profile holds the network's password, so it goes from file to file: never to a
command, a log, the Nix store or the machine's configuration.
"""
import os
from pathlib import Path
import re
import stat

from .common import atomic

CONNECTIONS = 'etc/NetworkManager/system-connections'
LIVE = (Path('/etc/NetworkManager/system-connections'), Path('/run/NetworkManager/system-connections'))
SECTIONS = ('connection', 'wifi', 'wifi-security', '802-1x', 'ipv4', 'ipv6', 'proxy')
# How NetworkManager wrote these sections before, and still reads them.
ALIASES = {'802-11-wireless': 'wifi', '802-11-wireless-security': 'wifi-security'}
# True of this boot only: the installed system may name its adapter differently.
LIVE_ONLY = ('interface-name', 'timestamp', 'permissions')
# A company network that needs only a user name and password. Everything else,
# such as a certificate, names a file the installed system does not have.
ENTERPRISE = frozenset({
    'eap', 'identity', 'anonymous-identity', 'password', 'password-flags', 'phase1-peaplabel', 'phase1-peapver',
    'phase2-auth', 'phase2-autheap', 'domain-match', 'domain-suffix-match', 'altsubject-matches', 'subject-match',
    'phase2-domain-match', 'phase2-domain-suffix-match', 'phase2-altsubject-matches', 'phase2-subject-match', 'system-ca-certs'})
SECRETS = {'wpa-psk': 'psk', 'sae': 'psk', 'none': 'wep-key0'}


def portable(text):
    """The profile for another system, or None when it would not work there."""
    sections, current = {}, None
    for line in text.splitlines():
        header = re.fullmatch(r'\[([^\[\]]+)\]\s*', line)
        if header:
            current = ALIASES.get(header[1], header[1])
            sections.setdefault(current, [])
        elif current and line.strip() and not line.lstrip().startswith('#') and '=' in line:
            key, _, value = line.partition('=')
            sections[current].append((key.strip(), value))

    def value(section, key):
        return dict(sections.get(section, ())).get(key, '').strip()

    if value('connection', 'type') not in ('wifi', '802-11-wireless') or value('wifi', 'mode') not in ('', 'infrastructure'):
        return None
    if 'wifi-security' in sections:
        method = value('wifi-security', 'key-mgmt')
        if method in SECRETS:
            secret = SECRETS[method]
            if not value('wifi-security', secret) or value('wifi-security', secret + '-flags') not in ('', '0'):
                return None
        elif method == 'wpa-eap':
            keys = {key for key, _ in sections.get('802-1x', ())}
            if (not keys <= ENTERPRISE or 'tls' in value('802-1x', 'eap').split(';') or not value('802-1x', 'identity')
                    or not value('802-1x', 'password') or value('802-1x', 'password-flags') not in ('', '0')):
                return None
        elif method != 'owe':
            return None
    return '\n'.join(f'[{name}]\n' + ''.join(f'{key}={item}\n' for key, item in sections[name]
                                             if name != 'connection' or key not in LIVE_ONLY)
                     for name in SECTIONS if name in sections)


def joined(run, live=LIVE):
    """The profile file of the Wi-Fi network in use, else of the one used last; None without one."""
    # sensitive: names of networks are no business of the installation log.
    listed = run('nmcli', '--terse', '--escape', 'no', '--fields', 'UUID,TYPE,TIMESTAMP,ACTIVE,FILENAME', 'connection', 'show',
                 timeout=20, sensitive=True)
    found = []
    for line in str(listed).splitlines():
        fields = line.split(':', 4)
        if len(fields) != 5 or fields[1] not in ('802-11-wireless', 'wifi') or not fields[2].isdigit():
            continue
        path = Path(fields[4])
        # A profile that never connected has no time: its password may be wrong.
        if path.parent in live and (fields[3] == 'yes' or int(fields[2])):
            found.append((fields[3] == 'yes', int(fields[2]), path))
    return max(found)[2] if found else None


def read_private(path):
    descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(descriptor, encoding='utf-8') as stream:
        details = os.fstat(descriptor)
        if not stat.S_ISREG(details.st_mode) or details.st_uid != os.geteuid() or details.st_size > 65536:
            return ''
        return stream.read()


def keep(run, target, live=LIVE):
    """Give the new system the joined Wi-Fi network; whether it got one."""
    source = joined(run, live)
    profile = portable(read_private(source)) if source else None
    if not profile:
        return False
    directory = Path(target)
    for name in Path(CONNECTIONS).parts:
        directory = directory / name
        if directory.is_symlink():
            return False
        if not directory.exists():
            directory.mkdir()
            directory.chmod(0o700 if name == 'system-connections' else 0o755)
    atomic(directory / source.name, profile.encode(), 0o600)
    return True
