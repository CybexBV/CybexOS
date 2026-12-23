"""Bounded, read-only connectivity diagnostics for the live installer."""

import json
import re
import time
from urllib.parse import urlsplit

from .common import CommandFailure, Failure, coded

# What a command prints when a transfer, not the computer or the build, failed.
TRANSIENT = re.compile(
    r'unable to download|could not resolve|couldn.t connect|connection (?:reset|refused|timed out)|'
    r'network is unreachable|temporary failure in name resolution|timeout was reached|'
    r'HTTP (?:error |status )?5\d\d|curl error|'
    # pacman, whose mirror stalled or lacked a file: what it has stays in its cache.
    r'operation too slow|failed retrieving file', re.IGNORECASE)

CACHE_URL = 'https://cache.nixos.org/nix-cache-info'
DNS_ERROR = ('DNS could not resolve cache.nixos.org. Open the network menu and '
             'check the DNS provider and any VPN DNS settings, then retry. No disk has been erased.')
# Arch Linux installs from Arch's mirrors and Cybex OS's own repository, not
# from cache.nixos.org: its check reaches both. The default mirror is Arch's
# own GeoIP redirector; CYBEXOS_ARCH_MIRROR names another (a CI staging proxy).
ARCH_MIRROR = 'https://geo.mirror.pkgbuild.com/$repo/os/$arch'
# The signed channel manifest itself: the directory has no index to probe.
CYBEX_URL = 'https://download.cybex.net/arch/channels/stable.json'


def arch_probe(mirror):
    """A small file every Arch mirror (and pacman proxy) serves: core's database."""
    return mirror.replace('$repo', 'core').replace('$arch', 'x86_64').rstrip('/') + '/core.db'


def _arch_internet(run, notify, note, suffix, mirror, cybex):
    notify('Checking the connection to Arch Linux and Cybex OS…')
    diagnostics(run, note)
    for url in (arch_probe(mirror), cybex):
        host = urlsplit(url).hostname or url
        try:
            run('curl', '--fail', '--silent', '--show-error', '--location', '--proto', '=https', '--proto-redir', '=https',
                '--connect-timeout', '5', '--max-time', '20', '--output', '/dev/null', url, timeout=25)
        except CommandFailure as error:
            note(f'Internet check of {host} failed (curl exit {error.returncode}).')
            if error.returncode == 6:
                raise coded('network', f'DNS could not resolve {host}. Open the network menu and check the DNS provider '
                              'and any VPN DNS settings, then retry.' + suffix) from error
            raise coded('network', f'{host} could not be reached. Arch Linux downloads its packages from it while it '
                          'installs. Check the internet connection, proxy and system clock, then retry.' + suffix) from error
        except (Failure, OSError) as error:
            note('Internet check did not complete.')
            raise coded('network', 'The internet check did not complete. Check the network connection and retry.' + suffix) from error
        note('Verified HTTPS access to ' + url + '.')
    notify('Internet connection ready.')


def diagnostics(run, note):
    # resolv.conf normally shows only the local stub. Record actual upstream
    # servers and routing domains, including a VPN's split-DNS configuration.
    for arguments in (('resolvectl', 'dns'), ('resolvectl', 'domain')):
        note(' '.join(arguments) + ':')
        try:
            note(run(*arguments, timeout=5).strip())
        except (Failure, OSError):
            note('Resolver diagnostics unavailable.')
    try:
        # Never write the complete status: it may contain an authentication URL.
        result = json.loads(run('tailscale', 'status', '--json', timeout=5, sensitive=True))
        state = result.get('BackendState')
        if state in ('NoState', 'NeedsLogin', 'NeedsMachineAuth', 'Stopped', 'Starting', 'Running'):
            note('Tailscale backend state: ' + state)
    except (Failure, OSError, ValueError, AttributeError):
        note('Tailscale status unavailable.')


def ensure_internet(run, notify=lambda _message: None, note=lambda _message: None, *, disk_touched=False,
                    base='nixos', mirror=ARCH_MIRROR, cybex=CYBEX_URL):
    suffix = '' if disk_touched else ' No disk has been erased.'
    if base == 'arch':
        return _arch_internet(run, notify, note, suffix, mirror, cybex)
    notify('Checking the internet connection…')
    diagnostics(run, note)
    try:
        run('curl', '--fail', '--silent', '--show-error', '--connect-timeout', '5',
            '--max-time', '10', '--output', '/dev/null', CACHE_URL, timeout=15)
    except CommandFailure as error:
        note('Internet check failed (curl exit ' + str(error.returncode) + ').')
        if error.returncode == 6:
            raise coded('network', DNS_ERROR.removesuffix(' No disk has been erased.') + suffix) from error
        raise coded('network', 'The installation download service could not be reached. Check the internet '
                      'connection, proxy and system clock, then retry.' + suffix) from error
    except (Failure, OSError) as error:
        note('Internet check did not complete.')
        raise coded('network', 'The internet check did not complete. Check the network connection and retry.' + suffix) from error
    note('Verified HTTPS access to ' + CACHE_URL + '.')
    notify('Internet connection ready.')


def retry_download(operation, check, notify, *, wait=time.sleep, clock=time.monotonic, grace=900):
    """Retry only an explicitly supplied, repeatable download/build operation.

    Disk preparation and credential changes must never be passed here. A build
    error with working connectivity fails normally; transient transfer errors
    get at most three attempts. An offline machine waits for a bounded period
    and resumes the same operation, retaining its target and completed work.
    """
    for attempt in range(3):
        try:
            return operation()
        except CommandFailure as error:
            if attempt == 2:
                raise
            deadline = clock() + grace
            offline = False
            while True:
                try:
                    check()
                    break
                except Failure:
                    offline = True
                    if clock() >= deadline:
                        raise coded('network', 'The network did not return within 15 minutes. Installation stopped; '
                                      'the selected disk has already been changed. See the installation details.') from error
                    notify('Connection interrupted. Reconnect Ethernet or Wi-Fi; installation will resume automatically.')
                    wait(min(5, max(0, deadline - clock())))
            if not offline and not TRANSIENT.search(error.output):
                raise
            notify('Connection restored. Resuming installation…' if offline else 'Retrying the interrupted download…')
            wait(2)
