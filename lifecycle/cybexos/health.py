"""Read-only desktop probes used after activation and authenticated trial boot."""
from pathlib import Path
import pwd
import re
import time

from .common import Failure, parse


LUA_HEALTH = '''
assert(not __cybexos_displays_error, "display preferences did not load")
assert(not __cybexos_input_error, "input preferences did not load")
assert(not __cybexos_workspaces_error, "workspace module did not load")
local state = __cybexos_workspaces
assert(type(state) == "table", "workspace module is absent")
assert(state.error == "", "workspace or titlebar runtime reported an error")
assert(state.capabilities.scrolling == true, "scrolling layout is unavailable")
assert(state.capabilities.titlebars == true, "native titlebar plugin is unavailable")
'''

# Read-only guard brackets: begin records the managed shell invocation and its
# journal cursor; end requires that same MainPID/InvocationID and validates
# entries logged after the cursor. Neither starts, restarts or stops a unit or
# terminates a process.
LIVE_BEGIN = '''
export QS_LIVE_READ_ONLY=1
source "$1" || exit 1
qs_live_begin || exit 1
qs_live_wait_ipc 15 shell ping >/dev/null || exit 1
printf 'qs-live-identity %s %s%s\\n' "$QS_LIVE_BEGIN_PID" "$QS_LIVE_BEGIN_INVOCATION" "${QS_LIVE_BEGIN_CURSOR:+ $QS_LIVE_BEGIN_CURSOR}"
'''
LIVE_END = '''
export QS_LIVE_READ_ONLY=1
source "$1" || exit 1
QS_LIVE_BEGIN_PID=$2
QS_LIVE_BEGIN_INVOCATION=$3
QS_LIVE_BEGIN_CURSOR=${4:-}
qs_live_end
'''


SYSTEM_UNIT = re.compile(r'[A-Za-z0-9_.@:-]+\.(service|target)')
USER_UNIT = re.compile(r'[A-Za-z0-9_.@:-]+\.service')


def declared_units(declaration):
    if (not isinstance(declaration, dict) or declaration.get('schema') != 1
            or not isinstance(declaration.get('units'), list) or not declaration['units']):
        raise Failure('System health service declaration is missing or invalid; inspect /etc/cybexos/health-services.json')
    for unit in declaration['units']:
        if not isinstance(unit, str) or not SYSTEM_UNIT.fullmatch(unit):
            raise Failure('Invalid system health unit declaration')
    return declaration['units']


def unit_active(run, unit):
    # The updater's Runner returns raw output ("active\n"); a baseline that
    # misread it would excuse every declared unit.
    try:
        return run('systemctl', 'is-active', unit).strip() == 'active'
    except Exception:
        return False


def inactive_units(run, declaration):
    """Declared units that are not active now: the updater's health baseline."""
    return [unit for unit in declared_units(declaration) if not unit_active(run, unit)]


def preexisting_arguments(arguments, pattern=SYSTEM_UNIT):
    units = set()
    for argument in arguments:
        unit = argument.removeprefix('--preexisting=')
        if unit == argument or not pattern.fullmatch(unit):
            raise Failure('Invalid health argument: ' + argument)
        units.add(unit)
    return units


def system_services(run, declaration, preexisting=()):
    # Health rejects regressions. A declared unit that was already inactive
    # before the change being checked (the updater records that baseline) does
    # not fail it: otherwise a hardware blocker such as the XPS camera's kernel
    # ABI guard would reject every deployment, and the rollback after it.
    for unit in declared_units(declaration):
        if unit not in preexisting and not unit_active(run, unit):
            raise Failure(f'{unit} is not active; inspect systemctl status {unit} and its journal before retrying')


def desktop_sessions(run, runtime):
    """(user, command prefix) for every signed-in Hyprland session."""
    sessions = []
    for directory in sorted(Path(runtime).glob('[0-9]*')):
        try:
            user = pwd.getpwuid(int(directory.name))
        except KeyError:
            continue
        prefix = ['runuser', '-u', user.pw_name, '--', 'env', f'XDG_RUNTIME_DIR={directory}',
                  f'DBUS_SESSION_BUS_ADDRESS=unix:path={directory}/bus']
        try:
            if run(*prefix, 'systemctl', '--user', 'is-active', 'hyprland-session.target').strip() != 'active':
                continue
        except Exception:
            continue
        sessions.append((user.pw_name, prefix))
    return sessions


PKEXEC = '/run/wrappers/bin/pkexec'


def audio(prefix, run):
    """PipeWire answers, with its session manager running."""
    run(*prefix, 'timeout', '10', 'wpctl', 'status')
    if not user_unit_active(prefix, run, 'wireplumber.service'):
        raise Failure('wireplumber.service is not active')


def portal(prefix, run):
    """The desktop portal answers: file dialogs, screen sharing, links from sandboxed apps."""
    # Asked over D-Bus, which starts it: a portal nothing has used yet isn't running.
    run(*prefix, 'busctl', '--user', '--timeout=20', 'get-property', 'org.freedesktop.portal.Desktop',
        '/org/freedesktop/portal/desktop', 'org.freedesktop.portal.FileChooser', 'version')


def administrator(prefix, run):
    """pkexec can ask for the administrator: without it nothing privileged works, updates included."""
    run(*prefix, PKEXEC, '--version')
    found = Path(PKEXEC).stat()
    if found.st_uid != 0 or not found.st_mode & 0o4000:
        raise Failure('pkexec has lost its administrator rights')


def keyring(prefix, run):
    """Automatic login after unlocking the disk also opened the login keyring.

    Only judged after that login. Someone who signed in with a password or a
    finger may well have a locked one.
    """
    listed = parse(run('loginctl', 'list-sessions', '--output=json'))
    uid = int(run(*prefix, 'id', '-u').strip())
    automatic = any(run('loginctl', 'show-session', str(item['session']), '--property=Service', '--value').strip()
                    == 'sddm-autologin' for item in listed if item.get('uid') == uid)
    if automatic and run(*prefix, 'busctl', '--user', '--timeout=20', 'get-property', 'org.freedesktop.secrets',
                         '/org/freedesktop/secrets/collection/login', 'org.freedesktop.Secret.Collection',
                         'Locked').strip() != 'b false':
        raise Failure('the login keyring is locked')


# What the desktop needs that no unit's state shows, each asked for real.
# `keyring` needs a login of its own: only the trial boot can judge it.
PROBES = {'audio': (audio, 'Sound'), 'portal': (portal, 'The desktop portal'),
          'administrator': (administrator, 'The administrator prompt'), 'keyring': (keyring, 'The login keyring')}
PROBE_ATTEMPTS = 5
PROBE_WAIT = 3


def failing_probes(prefix, run, names=PROBES, attempts=1):
    """The probes that fail, and why. Services just restarted get a few tries."""
    failing = {}
    for attempt in range(attempts):
        if attempt:
            time.sleep(PROBE_WAIT)
        failing = {}
        for name in names:
            try:
                PROBES[name][0](prefix, run)
            except Exception as error:
                failing[name] = str(error)
        names = list(failing)
        if not failing:
            break
    return failing


def probe_desktop(prefix, run, names, *, login=False):
    """What worked before the change being checked still does.

    The updater names what its baseline found working, so what was already
    broken, or was never looked at, can't reject an update.
    """
    names = [name for name in names if login or name != 'keyring']
    for name, reason in failing_probes(prefix, run, names, PROBE_ATTEMPTS).items():
        raise Failure(f'{PROBES[name][1]} stopped working: {reason}')


def baseline(run, declaration, sessions):
    """Declared units the running system and its signed-in desktops already lack, and the probes that work there."""
    missing, failing = set(), set()
    for _, prefix in sessions:
        missing.update(inactive_user_units(prefix, run, declaration))
        failing.update(failing_probes(prefix, run))
    return {'units': inactive_units(run, declaration), 'userUnits': sorted(missing), 'probes': [name for name in PROBES if sessions and name not in failing]}


def requested_probes(arguments):
    """Split `--probe=NAME` from the other health arguments."""
    names = [argument.removeprefix('--probe=') for argument in arguments if argument.startswith('--probe=')]
    if any(name not in PROBES for name in names):
        raise Failure('Invalid health argument')
    return names, [argument for argument in arguments if not argument.startswith('--probe=')]


def reported_units(declaration):
    """Optional units that health reports but never fails on (both lists may be absent)."""
    if not isinstance(declaration, dict) or declaration.get('schema') != 1:
        raise Failure('Health service declaration is missing or invalid; inspect /etc/cybexos/health-services.json')
    units, user_units = declaration.get('reportedUnits', []), declaration.get('reportedUserUnits', [])
    if (not isinstance(units, list) or not all(isinstance(unit, str) and SYSTEM_UNIT.fullmatch(unit) for unit in units)
            or not isinstance(user_units, list)
            or not all(isinstance(unit, str) and USER_UNIT.fullmatch(unit) for unit in user_units)):
        raise Failure('Invalid reported health unit declaration')
    return units, user_units


def reported(run, declaration, sessions):
    """Reported units that are not active now. Never a reason to reject a deployment."""
    units, user_units = reported_units(declaration)
    missing = set()
    for _, prefix in sessions:
        missing.update(unit for unit in user_units if not user_unit_active(prefix, run, unit))
    return {'units': [unit for unit in units if not unit_active(run, unit)], 'userUnits': sorted(missing)}


def declared_user_units(declaration):
    if (not isinstance(declaration, dict) or declaration.get('schema') != 1
            or not isinstance(declaration.get('userUnits'), list)):
        raise Failure('Desktop health service declaration is missing or invalid; inspect /etc/cybexos/health-services.json')
    for unit in declaration['userUnits']:
        if not isinstance(unit, str) or not USER_UNIT.fullmatch(unit):
            raise Failure('Invalid desktop health unit declaration')
    return declaration['userUnits']


def user_unit_active(prefix, run, unit):
    try:
        return run(*prefix, 'systemctl', '--user', 'is-active', unit).strip() == 'active'
    except Exception:
        return False


def inactive_user_units(prefix, run, declaration):
    return [unit for unit in declared_user_units(declaration) if not user_unit_active(prefix, run, unit)]


def user_services(prefix, run, declaration, preexisting=()):
    # The same regression rule as system_services, for the desktop session.
    for unit in declared_user_units(declaration):
        if unit not in preexisting and not user_unit_active(prefix, run, unit):
            raise Failure(f'{unit} is not active in the desktop session; inspect systemctl --user status {unit} and its journal before retrying')


def desktop(prefix, run, guard, expected=None):
    # Every probe runs inside the guard bracket. A failed begin stops here; a
    # crash or restart at any point before end fails instead of inspecting, or
    # accepting, a replacement shell.
    begun = re.findall(r'^qs-live-identity ([1-9][0-9]*) ([0-9a-fA-F]{32})(?: (\S+))?$',
                       run(*prefix, 'bash', '-c', LIVE_BEGIN, 'cybexos-health', str(guard)), re.M)
    if len(begun) != 1:
        raise Failure('Managed desktop service identity is unavailable; sign out and retry the selected generation')
    pid, invocation, cursor = begun[0]
    probes(prefix, run, pid, expected)
    run(*prefix, 'bash', '-c', LIVE_END, 'cybexos-health', str(guard), pid, invocation, cursor)


def probes(prefix, run, pid, expected):
    environment = run(*prefix, 'systemctl', '--user', 'show-environment')
    signature = next((s.split('=', 1)[1] for s in environment.splitlines()
                      if s.startswith('HYPRLAND_INSTANCE_SIGNATURE=')), None)
    if not signature:
        raise Failure('Compositor environment missing')
    hypr = [*prefix, f'HYPRLAND_INSTANCE_SIGNATURE={signature}', 'hyprctl']
    actual = parse(run(*hypr, '-j', 'version'))
    if expected is not None and actual.get('version') != expected['hyprland']:
        raise Failure('The authenticated desktop is running a different compositor version; sign out and retry the selected generation')
    errors = parse(run(*hypr, '-j', 'configerrors'))
    # Hyprland can represent an empty error buffer as [""]. Only blank
    # strings mean no error; malformed replies must still fail closed.
    if not isinstance(errors, list) or any(not isinstance(error, str) or error.strip() for error in errors):
        raise Failure('Hyprland configuration errors; inspect hyprctl configerrors')
    # Contained Lua failures and native plugin ABI failures are intentionally
    # absent from configerrors. They must still prevent a healthy deployment.
    if run(*hypr, 'eval', LUA_HEALTH).strip() != 'ok':
        raise Failure('Hyprland workspace, titlebar, display or input health failed; inspect compositor diagnostics')
    for attempt in range(26):
        plugins = parse(run(*prefix, 'qs', 'ipc', '--pid', pid, 'call', 'shell', 'listPlugins'))
        if not isinstance(plugins, dict) or not isinstance(plugins.get('discovering'), bool):
            raise Failure('Personal plugin discovery health is unavailable; sign out and retry the selected generation')
        if not plugins['discovering']:
            break
        if attempt == 25:
            raise Failure('Personal plugin discovery did not settle; inspect cybex plugin list and retry')
        time.sleep(1)
    if not isinstance(plugins.get('discoveryError'), str) or plugins['discoveryError']:
        raise Failure('Personal plugin discovery failed; inspect cybex plugin list and its registry. Existing plugins and preferences were retained')
    if not isinstance(plugins, dict) or not isinstance(plugins.get('plugins'), list) or plugins.get('errors'):
        raise Failure('Personal plugins reported runtime errors; inspect cybex plugin list and the current shell journal')
    for plugin in plugins['plugins']:
        if not isinstance(plugin, dict) or (plugin.get('enabled') and plugin.get('error')):
            raise Failure('An enabled personal plugin is incompatible; its files and preferences were retained')
