#!/usr/bin/env python3
"""Settings UI audit for a disposable, installed Cybex OS qualification VM.

The --prepare option injects tests/qml/settings-audit-ipc.fragment into a private
copy of the shell. Controls and system helpers are unchanged. This script is
not safe for a personal desktop: it deliberately changes the test user's
preferences. A guest marker, hostname and QEMU identity are required.
"""
import argparse
import atexit
import json
import os
from pathlib import Path
import re
import select
import shutil
import socket
import subprocess
import time
import traceback


class Audit:
    def __init__(self, report):
        assert os.geteuid() == 0, 'The disposable guest audit must run as root'
        assert Path('/run/cybexos-settings-audit').exists(), 'Disposable guest marker is required'
        assert Path('/etc/hostname').read_text().strip() in ('cybexos-qa', 'cybexqa-cybexos')
        assert 'QEMU' in Path('/sys/class/dmi/id/sys_vendor').read_text()
        self.report_path = report
        self.report = {'scope': 'installed NixOS VM; test-only shell introspection; real controls and helpers',
                       'tests': [], 'pages': {}, 'settings': {}}
        self.prefix = ['runuser', '-u', 'cybexqa', '--', 'env']
        pid = self.user(['systemctl', '--user', 'show', 'quickshell.service', '-p', 'MainPID', '--value'], initial=True).strip()
        environ = Path('/proc', pid, 'environ').read_bytes().split(b'\0')
        self.prefix += [value.decode() for value in environ if value.split(b'=', 1)[0] in
                       (b'PATH', b'XKB_CONFIG_ROOT', b'QML_IMPORT_PATH', b'QT_PLUGIN_PATH', b'HYPRLAND_INSTANCE_SIGNATURE', b'WAYLAND_DISPLAY')]
        self.prefix += ['HOME=/home/cybexqa', 'XDG_RUNTIME_DIR=/run/user/1000',
                        'DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus']
        self.shell_identity = (pid, self.user(['systemctl', '--user', 'show', 'quickshell.service',
                                              '-p', 'InvocationID', '--value']))
        self._sock_path = Path('/run/user/1000/cybexos-test-eval.sock')
        self._sock = None
        self._sock_file = None
        self._req_id = 0
        atexit.register(self._close_socket)

    def _close_socket(self):
        if self._sock_file is not None:
            try:
                self._sock_file.close()
            except OSError:
                pass
            self._sock_file = None
        if self._sock is not None:
            try:
                self._sock.close()
            except OSError:
                pass
            self._sock = None

    def _connect_socket(self, timeout=30.0):
        self._close_socket()
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(timeout)
        try:
            sock.connect(str(self._sock_path))
        except OSError:
            sock.close()
            raise
        self._sock = sock
        self._sock_file = sock.makefile('rwb', buffering=0)

    def _evaluate_socket(self, expression, timeout=30.0):
        # Drop any stale idle connection (e.g. after a shell restart) before
        # sending so a dead peer never receives a mutating expression.
        if self._sock is not None:
            try:
                if select.select([self._sock], [], [], 0)[0]:
                    self._close_socket()
            except OSError:
                self._close_socket()
        reused = self._sock is not None
        if not reused:
            self._connect_socket(timeout=timeout)
        self._req_id += 1
        req_id = self._req_id
        payload = (json.dumps({'id': req_id, 'fn': 'evaluate', 'args': [expression]}) + '\n').encode('utf-8')
        try:
            self._sock.sendall(payload)
        except (BrokenPipeError, ConnectionResetError):
            if not reused:
                self._close_socket()
                raise
            # Idle connection closed right before send; reconnect once.
            self._connect_socket(timeout=timeout)
            self._sock.sendall(payload)
        try:
            line = self._sock_file.readline()
        except OSError:
            self._close_socket()
            raise
        if not line:
            self._close_socket()
            raise OSError('Test eval socket closed before reply')
        reply = json.loads(line.decode('utf-8'))
        assert reply.get('id') == req_id, (req_id, reply)
        if 'error' in reply:
            raise AssertionError((expression, reply))
        return reply.get('result')

    def user(self, command, *, initial=False, input=None, timeout=30):
        prefix = self.prefix
        if initial:
            prefix = prefix + ['XDG_RUNTIME_DIR=/run/user/1000', 'DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus']
        return subprocess.run(prefix + command, input=input, text=True, capture_output=True,
                              timeout=timeout, check=True).stdout.strip()

    def evaluate(self, expression):
        # Prefer the persistent test-only Unix socket (zero runuser/PAM/qs
        # process spawns). Fall back to cybexos-runtime ipc only when the socket
        # is not listening yet; never re-run a request after sending it.
        try:
            return self._evaluate_socket(expression)
        except (FileNotFoundError, ConnectionRefusedError):
            pass
        # Rendering the first page in a VM can outlast the shortcut's two
        # seconds. Give IPC the same budget as user(), without repeating an edit.
        body = self.user(['CYBEXOS_IPC_TIMEOUT=30', 'cybexos-runtime', 'ipc', 'settings-audit', 'evaluate', expression])
        value = json.loads(body)
        assert value['success'], (expression, value)
        return value.get('value')

    def wait(self, expression, timeout=30):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            try:
                value = self.evaluate(expression)
                if value:
                    return value
            except (subprocess.TimeoutExpired, subprocess.CalledProcessError, OSError):
                # Monitor trials can briefly interrupt the shell IPC socket.
                # Retry the observation, never the mutating operation.
                pass
            time.sleep(.025)
        raise AssertionError('Timed out: ' + expression)

    # Views the audit names, as the 2026-10 pages and tabs hold them: About
    # became Home, Keyboard shortcuts a Keyboard tab, Storage & cleanup the
    # Disk space and Recovery points tabs of Backup & storage, and Dictation
    # the second tab of Assistant (Ask Cybex is its first).
    VIEWS = {'about': ('home', ''), 'shortcuts': ('keyboard', 'shortcuts'), 'keyboard': ('keyboard', 'layouts'),
             'storage': ('backup', 'storage'), 'recovery': ('backup', 'recovery'), 'backup': ('backup', 'backups'),
             'assistant': ('assistant', 'ask'), 'dictation': ('assistant', 'dictation')}
    KINDS = {'bar': 'ModulesPage', 'control': 'DrawerPage', 'shortcuts': 'ShortcutsPage',
             'storage': 'StoragePage', 'recovery': 'StoragePage',
             'about': 'HomePage', 'dictation': 'DictationPage'}

    def page(self, page):
        target, tab = self.VIEWS.get(page, (page, ''))
        self.evaluate('Settings.showPanel(' + json.dumps(target) + ')')
        if tab:
            self.evaluate('Settings.setTab(' + json.dumps(target) + ',' + json.dumps(tab) + ')')
        kind = self.KINDS.get(page, page.capitalize()+'Page')
        self.wait('Settings.page === ' + json.dumps(target) + ' && Settings.tab === ' + json.dumps(tab)
                  + ' && shell.auditPageReady(' + json.dumps(kind) + ')')
        time.sleep(.05)

    def edit(self, value, *, key='', label=''):
        self.evaluate('shell.auditEdit(' + ','.join(map(json.dumps, (label, key, value))) + ')')

    def action(self, text):
        self.evaluate('shell.auditAction(' + json.dumps(text) + ')')

    def saved(self):
        try:
            self.wait('!Settings.savePending && !Settings.writeInFlight')
            assert not self.evaluate('Settings.persistenceError')
        except AssertionError as error:
            state = self.evaluate('({pending: Settings.savePending, writing: Settings.writeInFlight, '
                                  'ready: Settings.ready, loadError: Settings.loadErrorText, '
                                  'saveError: Settings.saveError, message: Settings.announcement})')
            raise AssertionError(f'Settings did not save: {state}') from error
        return json.loads(Path('/home/cybexqa/.config/cybexos/shell.json').read_text())

    def test(self, name, fn):
        started = time.monotonic()
        result = {'name': name}
        try:
            detail = fn()
            result.update(result='passed')
            if detail is not None:
                result['detail'] = detail
        except Exception as error:
            result.update(result='failed', error=str(error), traceback=traceback.format_exc())
        result['seconds'] = round(time.monotonic() - started, 3)
        self.report['tests'].append(result)
        self.report_path.write_text(json.dumps(self.report, indent=2) + '\n')
        print(json.dumps(result), flush=True)
        return result['result'] == 'passed'

    def guard(self):
        pid = self.user(['systemctl', '--user', 'show', 'quickshell.service', '-p', 'MainPID', '--value'])
        names = {'qs', '.quickshell-wra'}
        pids = []
        for path in Path('/proc').iterdir():
            try:
                if path.name.isdigit() and path.stat().st_uid == 1000 and (path/'comm').read_text().strip() in names:
                    pids.append(path.name)
            except (OSError, ProcessLookupError):
                pass
        assert pids == [pid], (pid, pids)
        assert self.user(['systemctl', '--user', 'is-active', 'quickshell.service']) == 'active'
        invocation = self.user(['systemctl', '--user', 'show', 'quickshell.service', '-p', 'InvocationID', '--value'])
        assert (pid, invocation) == self.shell_identity, ('Managed shell restarted during audit', self.shell_identity, (pid, invocation))
        guard = Path(__file__).resolve().parent/'lib/quickshell-live'
        try:
            self.user(['bash', '-c', 'export QS_LIVE_READ_ONLY=1; source "$1" && qs_live_check_journal',
                       'settings-audit', str(guard)])
        except subprocess.CalledProcessError as error:
            raise AssertionError(error.stderr[-6000:]) from error
        return {'mainPID': pid, 'shellPIDs': pids, 'currentInvocationJournal': 'passed'}

    def prepare(self):
        self.guard()
        source=Path(__file__).resolve().parents[1]
        target=Path('/home/cybexqa/settings-test-source')
        assert not target.is_symlink()
        target.mkdir(exist_ok=True)
        installed_qs = Path('/etc/cybexos/runtime/quickshell')
        target_qs = target / 'desktop/quickshell'
        if installed_qs.is_dir():
            def _ignore_top_quickshell(directory, names):
                return {'quickshell'} if Path(directory) == source / 'desktop' and 'quickshell' in names else set()
            shutil.copytree(source / 'desktop', target / 'desktop',
                            ignore=_ignore_top_quickshell, dirs_exist_ok=True)
            if target_qs.exists():
                shutil.rmtree(target_qs)
            # Preserve @1 mtimes so Qt loads precompiled sibling .qmlc/.jsc
            # bytecode directly, along with .qsb shaders and __pycache__/*.pyc.
            shutil.copytree(installed_qs.resolve(), target_qs, symlinks=True, copy_function=shutil.copy2)
        else:
            shutil.copytree(source / 'desktop', target / 'desktop', dirs_exist_ok=True)
        shutil.copytree(source / 'assets', target / 'assets', dirs_exist_ok=True)
        shutil.copyfile(source / 'VERSION', target / 'VERSION')
        shell = target_qs / 'ShellMain.qml'
        if not shell.is_file():
            shell = target_qs / 'shell.qml'
        os.chmod(shell.parent, shell.parent.stat().st_mode | 0o200)
        os.chmod(shell, shell.stat().st_mode | 0o200)
        contents = shell.read_text()
        assert '    SettingsWindow {}' in contents, shell
        contents = contents.replace('    SettingsWindow {}', '    SettingsWindow { id: auditSettingsWindow }', 1)
        fragment = (source / 'tests/qml/settings-audit-ipc.fragment').read_text()
        assert '    id: shell' in contents, shell
        shell.write_text(contents.replace('    id: shell', '    id: shell\n' + fragment, 1))
        # Invalidate only the patched entry's bytecode; keep all sibling .qmlc/.jsc intact.
        shell.with_suffix('.qmlc').unlink(missing_ok=True)
        subprocess.run(['git','init',str(target)],check=True,capture_output=True)
        for path in [target,*target.rglob('*')]:
            if not path.is_symlink():os.chown(path,1000,100)
        config=Path('/home/cybexqa/.config/cybexos/dev-source')
        # A fresh account has no Cybex OS settings yet.
        for directory in (config.parent.parent, config.parent):
            if not directory.exists():
                directory.mkdir()
                os.chown(directory,1000,100)
        config.write_text(str(target)+'\n')
        os.chown(config,1000,100)
        self._close_socket()
        self.user(['systemctl','--user','restart','quickshell.service'])
        self.shell_identity = tuple(self.user(['systemctl', '--user', 'show', 'quickshell.service',
                                               '-p', key, '--value']) for key in ('MainPID', 'InvocationID'))
        self.wait('Settings.loaded',timeout=60)
        return self.guard()

    def appearance_detail(self, detail):
        current = self.evaluate('shell.auditPage().detail')
        if current == detail:
            return
        if current:
            self.evaluate('shell.auditPage().backToOverview()')
        if detail:
            name = json.dumps('appearanceLink-' + detail)
            self.evaluate('shell.auditItems().find(item => item.visible && item.objectName === '
                          + name + ').Accessible.pressAction()')
        self.wait('shell.auditPage().detail === ' + json.dumps(detail))

    def appearance_rows(self):
        # Inspect each row on its own screen. Details stay mounted while hidden.
        rows = []
        for detail in ['', *self.evaluate('Object.keys(shell.auditPage().labels)')]:
            self.appearance_detail(detail)
            if detail == 'colours':
                self.edit('fixed', key='paletteMode')
            elif detail == 'effects':
                self.edit('custom', key='surfaceBorderMode')
                self.edit(2, key='surfaceBorderWidth')
                self.edit(False, label='Match shell style')
                self.edit('custom', key='pluginBorderMode')
                self.edit(2, key='pluginBorderWidth')
            rows.extend(row for row in self.evaluate('shell.auditRows()') if row.get('detail', '') == detail)
        self.appearance_detail('')
        return rows

    def inventory(self, page):
        self.page(page)
        self.evaluate('shell.auditItems().filter(item => /^SettingsDisclosure_/.test(String(item))).forEach(item => item.open = true)')
        if page == 'notifications':
            self.edit('custom', key='notifQuiet')
        if page == 'bar':
            self.edit('custom', label='Height')
            self.edit('floating', key='barStyle')
            self.evaluate('shell.auditRow("", "barColorMode").commit("custom")')
        rows = self.appearance_rows() if page == 'appearance' else self.evaluate('shell.auditRows()')
        self.report['pages'][page] = rows
        service = {'keyboard':'input', 'touchpad':'input', 'sound':'sound', 'network':'network',
                   'accounts':'accounts', 'region':'region', 'security':'security'}.get(page)
        if service:
            self.wait('SystemSettings[' + json.dumps(service) + '].loaded || SystemSettings[' + json.dumps(service) + '].error !== ""')
            status = self.evaluate('({loaded:SystemSettings.'+service+'.loaded,error:SystemSettings.'+service+'.error})')
            assert status['loaded'] and not status['error'], status
        if page == 'displays':
            self.wait('DisplaySettings.loaded || DisplaySettings.error !== ""')
            assert not self.evaluate('DisplaySettings.error'), self.evaluate('DisplaySettings.error')
        return {'rows':len(rows), 'visible':sum(row['visible'] for row in rows)}

    def scalar(self, page, row):
        key = row['key']
        if page == 'appearance':
            self.appearance_detail(row.get('detail', ''))
        snapshot = self.evaluate('Settings.snapshot()')
        baseline = self.evaluate('Settings[' + json.dumps(key) + ']')
        control = row['control']
        if key in ('gap', 'barRadius'):
            self.edit('floating', key='barStyle')
        if key in ('notifQuietStart', 'notifQuietEnd'):
            self.edit('custom', key='notifQuiet')
        if control.startswith('Toggle_'):
            values = [not baseline, baseline]
        elif row.get('choices'):
            values = [choice.get('value', choice.get('id')) if isinstance(choice, dict) else choice for choice in row['choices']]
        elif control.startswith('HSlider_'):
            values = [row['min'], row['max'], baseline]
        elif control.startswith('SettingsField_'):
            values = [0,435,1425,baseline] if row['type'].startswith('TimeRow_') else ['#123abc', baseline] if 'Color' in key else [baseline]
        else:
            raise AssertionError('Unhandled settings control ' + control)
        applied = []
        try:
            for value in values:
                if key == 'theme' and not value:
                    continue
                self.edit(value, key=key)
                self.wait('Settings['+json.dumps(key)+'] === '+json.dumps(value))
                if key == 'theme':
                    self.wait('!Themes.busy')
                actual = self.evaluate('Settings[' + json.dumps(key) + ']')
                assert actual == value or isinstance(actual, (int, float)) and abs(actual-value) < .0001, (key, value, actual)
                saved = self.saved()
                assert saved.get(key, self.evaluate('Settings.defaults['+json.dumps(key)+']')) == actual, (key, saved.get(key), actual)
                applied.append(value)
        finally:
            if key == 'theme':
                self.wait('!Themes.busy')
                self.evaluate('Settings.applyValues('+json.dumps(snapshot)+',"Audit restore","")')
            else:
                self.evaluate('Settings.set('+json.dumps(key)+','+json.dumps(baseline)+')')
            self.saved()
        self.report['settings'][key] = applied
        return {'key':key, 'values':applied}

    def input_preferences(self):
        self.page('touchpad')
        self.wait('SystemSettings.input.loaded && !SystemSettings.input.loading')
        baseline = self.evaluate('shell.auditPage().editState.draft')
        for label, key in [('Tap to click','tap'), ('Natural scrolling','naturalScroll'),
                           ('Swipe between workspaces','workspaceSwipe')]:
            self.edit(not baseline[key], label=label)
        sensitivity = .35 if baseline['sensitivity'] != .35 else -.35
        self.edit(sensitivity, label='Pointer sensitivity')
        assert self.evaluate('shell.auditPage().editState.dirty')
        # A pending edit survives destroying and rebuilding its page.
        self.page('about')
        self.page('touchpad')
        assert self.evaluate('shell.auditPage().editState.dirty')
        self.action('Discard')
        assert self.evaluate('shell.auditPage().editState.draft') == baseline
        self.edit(not baseline['tap'], label='Tap to click')
        self.edit(not baseline['naturalScroll'], label='Natural scrolling')
        self.edit(not baseline['workspaceSwipe'], label='Swipe between workspaces')
        self.edit(sensitivity, label='Pointer sensitivity')
        self.action('Apply')
        self.wait('!SystemSettings.input.busy && !!shell.auditPage()?.editState && !shell.auditPage().editState.dirty')
        assert not self.evaluate('SystemSettings.input.error'), self.evaluate('SystemSettings.input.error')
        self.wait('!SystemSettings.input.loading')
        actual = self.evaluate('SystemSettings.input.snapshot.touchpad')
        assert actual['tap'] != baseline['tap'] and actual['naturalScroll'] != baseline['naturalScroll'], actual
        assert actual['workspaceSwipe'] != baseline['workspaceSwipe'] and abs(actual['sensitivity']-sensitivity)<.001, actual
        document = json.loads(Path('/home/cybexqa/.config/cybexos/input.json').read_text())
        assert document['touchpad']['tap'] == actual['tap']
        self.evaluate('shell.auditPage().editState.draft='+json.dumps(baseline))
        self.action('Apply')
        self.wait('!SystemSettings.input.busy && !!shell.auditPage()?.editState && !shell.auditPage().editState.dirty && !SystemSettings.input.loading')
        assert not self.evaluate('SystemSettings.input.error')
        return {'liveTouchpadOptions':actual, 'discard':True, 'navigationPersistence':True, 'restored':True}

    def keyboard_preferences(self):
        self.page('keyboard')
        self.wait('SystemSettings.input.loaded && !SystemSettings.input.loading')
        baseline = self.evaluate('shell.auditPage().editState.draft')
        self.action('Add layout')
        assert len(self.evaluate('shell.auditPage().editState.draft.layouts')) == len(baseline['layouts'])+1
        layouts = [{'layout':'us','variant':'intl'}, {'layout':'nl','variant':''}]
        if baseline['layouts'] == layouts:
            layouts = [{'layout':'us','variant':''}, {'layout':'de','variant':''}]
        self.evaluate('shell.auditPage().editLayouts('+json.dumps(layouts)+')')
        for shortcut in ['', 'grp:alt_shift_toggle', 'grp:ctrl_shift_toggle', 'grp:caps_toggle']:
            self.edit(shortcut, label='Shortcut')
            assert self.evaluate('shell.auditPage().editState.draft.shortcut') == shortcut
        self.edit('grp:alt_shift_toggle', label='Shortcut')
        self.action('Apply')
        self.wait('!SystemSettings.input.busy && !!shell.auditPage()?.editState && !shell.auditPage().editState.dirty && !SystemSettings.input.loading')
        assert not self.evaluate('SystemSettings.input.error'), self.evaluate('SystemSettings.input.error')
        actual = self.evaluate('SystemSettings.input.snapshot.keyboard')
        assert actual['layouts'] == layouts, actual
        self.action('Next layout')
        self.wait('!SystemSettings.input.busy && !SystemSettings.input.loading')
        assert not self.evaluate('SystemSettings.input.error')
        changed = self.evaluate('SystemSettings.input.snapshot.keyboard.active')
        assert changed != actual['active'], (actual, changed)
        self.action('Move up')
        assert self.evaluate('shell.auditPage().editState.draft.layouts[0].layout') == layouts[1]['layout']
        self.action('Discard')
        self.evaluate('shell.auditPage().editState.draft='+json.dumps(baseline))
        self.action('Apply')
        self.wait('!SystemSettings.input.busy && !!shell.auditPage()?.editState && !shell.auditPage().editState.dirty && !SystemSettings.input.loading')
        return {'layouts':actual['layouts'], 'switch':changed, 'reorderAndDiscard':True, 'restored':True}

    def keyboard_stability(self):
        self.guard()
        for _ in range(8):
            self.keyboard_preferences()
            self.guard()
        return {'applySwitchRemoveCycles': 8, 'managedShellUnchanged': True}

    def workspaces(self):
        self.page('workspaces')
        self.wait('DesktopWorkspaces.ready')
        for mode in ['per-monitor','shared']:
            self.edit(mode, label='Workspace mode')
            self.wait('DesktopWorkspaces.mode === '+json.dumps(mode))
            assert not self.evaluate('DesktopWorkspaces.error')
        layouts = self.evaluate('shell.auditRow("Default workspace layout", "").model')
        for entry in layouts:
            self.edit(entry['value'], label='Default workspace layout')
            self.wait('DesktopWorkspaces.defaultLayout === '+json.dumps(entry['value']))
            assert not self.evaluate('DesktopWorkspaces.error')
        self.edit('dwindle', label='Default workspace layout')
        self.wait('DesktopWorkspaces.defaultLayout === "dwindle"')
        for entry in [{'value':'floating'}, {'value':'dwindle'}, {'value':'default'}]:
            self.edit(entry['value'], label='Layout')
            self.wait('shell.auditPage().selectedLayout === '+json.dumps(entry['value']))
        for enabled in [False,True]:
            self.edit(enabled, label='Floating titlebars')
            self.wait('DesktopWorkspaces.titlebarsEnabled === '+json.dumps(enabled))
        return {'modes':['per-monitor','shared'], 'layouts':[entry['value'] for entry in layouts], 'perWorkspace':True, 'titlebars':True}

    def default_applications(self):
        self.page('applications')
        self.wait('!DefaultApplications.busy && Object.keys(DefaultApplications.roles).length === 10')
        labels={'browser':'Web browser','password':'Password manager','terminal':'Terminal','editor':'Text editor','files':'File manager',
                'mail':'Email','music':'Music player','video':'Video player','pdf':'PDF viewer','image':'Image viewer'}
        result={}
        for role,label in labels.items():
            state=self.evaluate('DefaultApplications.roles['+json.dumps(role)+']')
            result[role]=[]
            for choice in state['choices']:
                self.edit(choice['value'],label=label)
                self.wait('!DefaultApplications.busy')
                assert not self.evaluate('DefaultApplications.error'), self.evaluate('DefaultApplications.error')
                actual=json.loads(self.user(['cybexos-apps','status']))['roles'][role]
                assert actual['selected']==choice['value'],actual
                result[role].append(choice['value'])
            if state['selected']:
                self.edit(state['selected'],label=label)
            else:
                # Nothing was set (email links): back to Cybex OS's default.
                self.user(['cybexos-apps','reset',role])
                self.evaluate('(DefaultApplications.refresh(), true)')
            self.wait('!DefaultApplications.busy')
        return result

    def persistence_and_reset(self):
        self.page('appearance')
        self.appearance_detail('')
        self.edit('light',key='themeMode')
        self.appearance_detail('access')
        self.edit(True,key='reducedMotion')
        expected=self.evaluate('Settings.snapshot()')
        self.saved()
        self.guard()
        self._close_socket()
        self.user(['systemctl','--user','restart','quickshell.service'])
        self.shell_identity = tuple(self.user(['systemctl', '--user', 'show', 'quickshell.service',
                                               '-p', key, '--value']) for key in ('MainPID', 'InvocationID'))
        deadline=time.monotonic()+30
        while True:
            try:
                if self.evaluate('Settings.loaded'):break
            except (subprocess.SubprocessError,ValueError,AssertionError,OSError):pass
            assert time.monotonic()<deadline,'shell did not restart'
            time.sleep(.05)
        assert self.evaluate('Settings.snapshot()') == expected
        self.page('appearance')
        self.evaluate('Settings.resetSection("appearance", "Appearance")')
        self.wait('Settings.themeMode === Settings.defaults.themeMode && Settings.undoAvailable')
        self.evaluate('Settings.undoReset()')
        assert self.evaluate('Settings.snapshot()') == expected
        # Unknown personal keys survive a normal UI write.
        path=Path('/home/cybexqa/.config/cybexos/shell.json')
        value=json.loads(path.read_text()); value['settingsAuditUnknown']={'keep':'personal'}
        path.write_text(json.dumps(value))
        self.wait('Settings.sourceDocument.settingsAuditUnknown !== undefined')
        self.edit('dark',key='themeMode')
        assert self.saved()['settingsAuditUnknown']=={'keep':'personal'}
        return {'shellRestart':True, 'resetUndo':True, 'preservedUnknownPersonalKey':True}

    def display_trial(self):
        self.page('displays')
        self.wait('DisplaySettings.loaded && !DisplaySettings.loading && shell.auditPage().drafts.length > 0')
        selected=self.evaluate('shell.auditPage().selected')
        scale=1.25 if selected['scale'] != 1.25 else 1.5
        self.edit(scale,label='Scale')
        assert self.evaluate('shell.auditPage().dirty')
        self.action('Discard')
        assert not self.evaluate('shell.auditPage().dirty')
        self.edit(scale,label='Scale')
        self.action('Apply')
        self.wait('!DisplaySettings.busy && (DisplaySettings.preview !== null || DisplaySettings.error !== "")')
        assert not self.evaluate('DisplaySettings.error'),self.evaluate('DisplaySettings.error')
        live=json.loads(self.user(['hyprctl','-j','monitors']))
        assert abs(live[0]['scale']-scale)<.001,live
        self.action('Revert now')
        self.wait('!DisplaySettings.busy && DisplaySettings.preview === null && !DisplaySettings.loading')
        assert abs(json.loads(self.user(['hyprctl','-j','monitors']))[0]['scale']-selected['scale'])<.001
        self.wait('!shell.auditPage().dirty')
        self.edit(scale,label='Scale')
        self.action('Apply')
        self.wait('!DisplaySettings.busy && DisplaySettings.preview !== null')
        self.action('Keep changes')
        self.wait('!DisplaySettings.busy && DisplaySettings.preview === null && !DisplaySettings.loading')
        path=Path('/home/cybexqa/.config/cybexos/displays.json')
        saved=json.loads(path.read_text())
        assert any(abs(monitor['scale']-scale)<.001 for monitor in saved['monitors'].values()),saved
        self.wait('!shell.auditPage().dirty')
        self.edit(selected['scale'],label='Scale')
        self.action('Apply')
        self.wait('!DisplaySettings.busy && DisplaySettings.preview !== null')
        # Leaving the page rolls a pending trial back without saving it.
        self.page('about')
        self.wait('!DisplaySettings.busy && DisplaySettings.preview === null')
        assert abs(json.loads(self.user(['hyprctl','-j','monitors']))[0]['scale']-scale)<.001
        self.page('displays')
        self.wait('!DisplaySettings.loading')
        self.edit(selected['scale'],label='Scale')
        self.action('Apply')
        self.wait('!DisplaySettings.busy && DisplaySettings.preview !== null')
        self.action('Keep changes')
        self.wait('!DisplaySettings.busy && DisplaySettings.preview === null && !DisplaySettings.loading')
        return {'trial':True,'discard':True,'keep':True,'revert':True,'pageExitRollback':True,'restored':True}

    def network_trial(self):
        self.page('network')
        self.wait('SystemSettings.network.loaded && !SystemSettings.network.loading && !!shell.auditPage().draft')
        self.evaluate('shell.auditPage().load(shell.auditPage().profiles.find(p => p.active).uuid)')
        before=self.evaluate('shell.auditPage().draft')
        self.edit(not before['autoconnect'],label='Autoconnect')
        assert self.evaluate('shell.auditPage().dirty')
        self.action('Discard')
        assert not self.evaluate('shell.auditPage().dirty')
        # DNS/metering exercise a real active NetworkManager checkpoint.
        metered=1 if before['metered'] != 1 else 2
        self.edit(metered,label='Metered connection')
        self.action('Apply')
        self.wait('!SystemSettings.network.busy && (SystemSettings.network.preview !== null || SystemSettings.network.error !== "")')
        assert not self.evaluate('SystemSettings.network.error'),self.evaluate('SystemSettings.network.error')
        self.action('Revert now')
        self.wait('!SystemSettings.network.busy && SystemSettings.network.preview === null && !SystemSettings.network.loading')
        self.wait('!shell.auditPage().dirty')
        self.edit(metered,label='Metered connection')
        self.action('Apply')
        self.wait('!SystemSettings.network.busy && SystemSettings.network.preview !== null')
        self.action('Keep changes')
        self.wait('!SystemSettings.network.busy && SystemSettings.network.preview === null && !SystemSettings.network.loading')
        self.wait('!shell.auditPage().dirty')
        assert self.evaluate('shell.auditPage().saved.metered')==metered
        self.edit(before['metered'],label='Metered connection')
        self.action('Apply')
        self.wait('!SystemSettings.network.busy && SystemSettings.network.preview !== null')
        self.action('Keep changes')
        self.wait('!SystemSettings.network.busy && SystemSettings.network.preview === null && !SystemSettings.network.loading')
        return {'activeProfile':before['name'],'discard':True,'checkpoint':True,'revert':True,'keep':True,'restored':True}

    def idle_and_night_light(self):
        self.page('power')
        original_lock = self.evaluate('Settings.idleLockMins')
        self.edit(10,key='idleLockMins')
        self.saved()
        self.wait('SysInfo.idleTimeoutsApplied === SysInfo.idleTimeoutsKey(Settings)')
        assert not self.evaluate('SysInfo.idleTimeoutsError'),self.evaluate('SysInfo.idleTimeoutsError')
        assert self.user(['systemctl','--user','is-active','hypridle.service'])=='active'
        for mode in ['30m','1h','always','off']:
            self.edit(mode,label='Duration')
            self.wait('SysInfo.idleInhibitMode === '+json.dumps(mode)+' && !SysInfo.idleInhibitPending')
            assert not self.evaluate('SysInfo.idleInhibitError'),self.evaluate('SysInfo.idleInhibitError')
            assert self.evaluate('SysInfo.idleInhibitEffective')==(mode!='off')
        self.page('displays')
        self.edit(True,key='nightLight')
        self.wait('!SysInfo.nightLightPending && (SysInfo.nightLightEffective || SysInfo.nightLightError !== "")')
        assert not self.evaluate('SysInfo.nightLightError'),self.evaluate('SysInfo.nightLightError')
        self.edit(4100,key='warmth')
        self.saved()
        self.edit(False,key='nightLight')
        self.wait('!SysInfo.nightLightPending && !SysInfo.nightLightEffective')
        assert not self.evaluate('SysInfo.nightLightError')
        self.evaluate('Settings.set("idleLockMins",'+json.dumps(original_lock)+')')
        self.saved()
        return {'stayAwakeModes':['30m','1h','always','off'],'realHyprsunsetStartStop':True}

    def idle_restart_burst(self):
        self.page('power')
        before = self.evaluate('Settings.snapshot()')
        pids = []
        try:
            for value in [5,10]*4:
                self.edit(value,key='idleLockMins')
                self.saved()
                self.wait('SysInfo.idleTimeoutsApplied === SysInfo.idleTimeoutsKey(Settings)')
                assert not self.evaluate('SysInfo.idleTimeoutsError')
                assert self.user(['systemctl','--user','is-active','hypridle.service']) == 'active'
                pids.append(self.user(['systemctl','--user','show','hypridle.service','-p','MainPID','--value']))
            assert len(set(pids)) >= 7, pids
            return {'rapidSavedTimeoutChanges':8,'idleLockServiceStayedActive':True,'servicePIDs':pids}
        finally:
            self.evaluate('Settings.applyValues('+json.dumps(before)+',"Audit restore","")')
            self.saved()

    def notifications(self):
        self.page('notifications')
        self.edit(True,label='Focus')
        assert self.evaluate('Notifs.dnd')
        self.edit(False,label='Focus')
        self.edit('custom',key='notifQuiet')
        for key in ['notifQuietStart','notifQuietEnd']:
            for value in [0,435,1425]:
                self.edit(value,key=key)
                assert self.evaluate('Settings['+json.dumps(key)+']')==value
        self.edit('off',key='notifQuiet')
        for corner in ['top-left','top-right','bottom-left','bottom-right']:
            self.edit(corner,key='notifPosition')
            assert self.saved()['notifPosition']==corner
        self.action('Send test')
        self.wait('Notifs.entries.length > 0')
        return {'doNotDisturb':True,'customQuietTimes':True,'corners':4,'realNotification':True}

    def audio(self):
        modules=[]
        processes=[]
        try:
            for name in ['qa_output_a','qa_output_b']:
                modules.append(self.user(['pactl','load-module','module-null-sink','sink_name='+name,
                                          'sink_properties=device.description='+name]))
            modules.append(self.user(['pactl','load-module','module-remap-source',
                                      'master=qa_output_a.monitor','source_name=qa_microphone']))
            self.user(['pactl','set-default-sink','qa_output_a'])
            self.user(['pactl','set-default-source','qa_microphone'])
            self.page('sound')
            self.evaluate('SystemSettings.sound.refresh()')
            self.wait('Audio.ready && Audio.sourceReady && !!shell.auditPage().outputInfo && !!shell.auditPage().inputInfo')
            self.edit(.37,label='Volume')
            self.wait('Math.abs(Audio.level - .37) < .02')
            sink=next(s for s in json.loads(self.user(['pactl','-f','json','list','sinks'])) if s['name']=='qa_output_a')
            # Quickshell exposes a perceptual volume; pactl's raw amplitude
            # follows PipeWire's cubic mapping. Both must actually change.
            assert 0 < next(iter(sink['volume'].values()))['value'] < 65536,sink['volume']
            self.evaluate('shell.auditRow("Volume", "").muteToggled()')
            self.wait('Audio.muted')
            sink=next(s for s in json.loads(self.user(['pactl','-f','json','list','sinks'])) if s['name']=='qa_output_a')
            assert sink['mute']
            self.evaluate('shell.auditRow("Volume", "").muteToggled()')
            self.wait('!Audio.muted')
            self.edit(-.5,label='Balance')
            self.wait('!SystemSettings.sound.busy && !!shell.auditPage().outputInfo && Math.abs(shell.auditPage().outputInfo.balance + .5) < .05')
            self.edit(.42,label='Input volume')
            self.wait('Math.abs(Audio.sourceLevel - .42) < .02')
            self.evaluate('shell.auditRow("Input volume", "").muteToggled()')
            self.wait('Audio.sourceMuted')
            self.evaluate('shell.auditRow("Input volume", "").muteToggled()')
            self.wait('!Audio.sourceMuted')
            self.evaluate('shell.auditItems().find(item => /^ChoiceRow_/.test(String(item)) && item.label === "qa_output_b").activated()')
            self.wait('Audio.outputSink && Audio.outputSink.name === "qa_output_b"')
            assert self.user(['pactl','get-default-sink'])=='qa_output_b'
            return {'nativePipeWireOutputs':2,'nativeMicrophone':True,'volume':True,'mute':True,'balance':True,'defaultOutput':True}
        finally:
            for process in processes:
                process.terminate()
                process.wait(timeout=5)
            for module in reversed(modules):
                self.user(['pactl','unload-module',module])

    def backup(self):
        self.page('backup')
        self.wait('!Backup.busy')
        destination=Path('/var/tmp/settings-audit-backups')
        destination.mkdir(exist_ok=True)
        os.chown(destination,1000,100)
        sample=Path('/home/cybexqa/Documents/settings-audit-sample.txt')
        sample.parent.mkdir(exist_ok=True)
        sample.write_text('settings audit recovery sample\n')
        os.chown(sample,1000,100)
        self.action('Set up…')
        self.evaluate('shell.auditPage().folder='+json.dumps(str(destination)))
        self.action('Continue')
        self.wait('!Backup.busy && (Backup.pendingKey !== "" || Backup.error !== "")',timeout=180)
        assert not self.evaluate('Backup.error'),self.evaluate('Backup.error')
        self.action('I saved it, back up now')
        self.wait('!Backup.busy && Backup.configured')
        self.wait('!Backup.running && !Backup.starting',timeout=180)
        for enabled in [False,True]:
            self.edit(enabled,label='Automatic backups')
            self.wait('!Backup.busy')
            assert not self.evaluate('Backup.error'),self.evaluate('Backup.error')
        self.evaluate('Backup.loadSnapshots()')
        self.wait('!Backup.busy && Backup.snapshotsLoaded')
        snapshots=self.evaluate('Backup.snapshots')
        assert snapshots,snapshots
        sample.write_text('changed after backup\n')
        self.evaluate('Backup.restore('+json.dumps(snapshots[0]['id'])+',"Documents/settings-audit-sample.txt")')
        self.wait('!Backup.starting && !Backup.running',timeout=180)
        restored=list(Path('/home/cybexqa/Restored').rglob('settings-audit-sample.txt'))
        assert any(path.read_text()=='settings audit recovery sample\n' for path in restored),restored
        assert sample.read_text()=='changed after backup\n'
        return {'encryptedResticRepository':True,'keyring':True,'recoveryKeyConfirmation':True,
                'automaticToggle':True,'snapshot':True,'restoreIntoNewFolder':True,'originalPreserved':True}

    def widget_options(self):
        self.page('bar')
        baseline=self.evaluate('Settings.snapshot()')
        modules=self.evaluate('shell.auditPage().entries.filter(e=>!e.plugin).map(e=>e.id)')
        result={}
        self.report['widgetOptions'] = result
        try:
            for module in modules:
                self.evaluate('Settings.openWidgetSettings('+json.dumps(module)+')')
                self.wait('shell.auditItems().some(item => item.moduleId === '+json.dumps(module)+')')
                time.sleep(.3)
                rows=self.evaluate('shell.auditRows()')
                result[module]=[]
                for index,row in enumerate(rows):
                    if row.get('module') != module or not row['visible'] or not row.get('control') or row['reason']:
                        continue
                    if module == 'updates' and 'automatically' in row['label']:
                        result[module].append({'label':row['label'],'result':'requires-polkit-fixture'})
                        continue
                    control=row['control']
                    initial=row.get('value')
                    if control.startswith('Toggle_'):
                        values=[not initial,initial]
                    elif row.get('choices'):
                        values=[choice.get('value') if isinstance(choice,dict) else choice for choice in row['choices']]
                    elif control.startswith('HSlider_'):
                        values=[row['min'],row['max'],initial]
                    else:
                        # Endpoint, path and credential fields need their own
                        # local service fixtures; never contact a real account.
                        result[module].append({'label':row['label'],'result':'requires-service-fixture'})
                        continue
                    def exercise():
                        for value in values:
                            self.evaluate('shell.auditEditAt('+str(index)+','+json.dumps(value)+')')
                            self.wait('JSON.stringify(shell.auditRows()['+str(index)+'].value) === '+json.dumps(json.dumps(value,separators=(',',':'))))
                            self.saved()
                        self.evaluate('shell.auditEditAt('+str(index)+','+json.dumps(initial)+')')
                        self.saved()
                        return {'module':module,'label':row['label'],'values':values}
                    passed = self.test('widget: '+module+' / '+row['label'], exercise)
                    result[module].append({'label':row['label'],'result':'passed' if passed else 'failed','values':values})
                self.evaluate('shell.auditItems().find(item => /^ModulesPage_/.test(String(item))).closeSubPage()')
        finally:
            self.evaluate('Settings.applyValues('+json.dumps(baseline)+',"Audit restore","")')
            self.saved()
        return result

    def wallpaper(self):
        self.page('wallpaper')
        before=self.evaluate('Settings.snapshot()')
        try:
            folder=Path('/home/cybexqa/Pictures/settings-audit-wallpapers')
            folder.mkdir(parents=True,exist_ok=True)
            os.chown(folder,1000,100)
            for name in ['first.png','second.png']:
                shutil.copyfile(Path(__file__).resolve().parents[1]/'assets/brand/favicon/icon-512.png',folder/name)
                os.chown(folder/name,1000,100)
            self.evaluate('Wallpaper.requestDirectory('+json.dumps(str(folder))+')')
            self.wait('!Wallpaper.loading && Wallpaper.files.length === 2')
            files=self.evaluate('Wallpaper.files')
            picker='shell.auditItems().find(item => /^WallpaperPicker_/.test(String(item)))'
            self.evaluate(picker+'.tab="library"')
            for path in files[:2]:
                self.evaluate(picker+'.chooseLocal({path:'+json.dumps(path)+',fileName:Wallpaper.basename('+json.dumps(path)+')})')
                self.evaluate(picker+'.useSelected()')
                self.wait('Settings.wall === Wallpaper.basename('+json.dumps(path)+')')
                self.saved()
            self.evaluate('shell.auditItems().filter(item => /^SettingsDisclosure_/.test(String(item))).forEach(item => item.open=true)')
            for mode in ['Off','15m','1h','1d']:
                self.edit(mode,key='shuffle')
                assert self.saved()['shuffle']==mode
            self.action('Shuffle now')
            self.wait('Settings.wall !== '+json.dumps(Path(files[1]).name))
            # A nonexistent folder cannot replace the last usable collection.
            previous=self.evaluate('Settings.wallDir')
            self.evaluate('Wallpaper.requestDirectory("/home/cybexqa/does-not-exist-audit")')
            self.wait('Wallpaper.directoryError !== ""')
            assert self.evaluate('Settings.wallDir')==previous
            return {'localPicker':2,'rotationChoices':4,'shuffle':True,'invalidFolderPreservesCollection':True}
        finally:
            self.evaluate('Settings.applyValues('+json.dumps(before)+',"Audit restore","")')
            self.saved()

    def appearance_extras(self):
        self.inventory('appearance')
        before=self.evaluate('Settings.snapshot()')
        try:
            for color in self.evaluate('shell.auditPage().accentChoices'):
                self.evaluate('shell.auditItems().find(item => item.visible && item.objectName === '
                              + json.dumps('appearanceSwatch-' + color) + ').Accessible.pressAction()')
                self.wait('Settings.accent === '+json.dumps(color))
                self.saved()
            self.appearance_detail('colours')
            self.edit('fixed',key='paletteMode')
            for hue in [0,120,240,359]:
                self.edit(hue,label='Accent hue')
                assert self.evaluate('Settings.accent').startswith('#')
            self.appearance_detail('effects')
            self.edit('custom',key='surfaceBorderMode')
            self.edit(2,key='surfaceBorderWidth')
            self.wait('shell.auditRow("", "surfaceBorderOpacity").disabledReason === ""')
            row=next(row for row in self.evaluate('shell.auditRows()') if row['key']=='surfaceBorderOpacity')
            self.scalar('appearance',row)
            self.appearance_detail('themes')
            # Saving is the theme gallery's last tile (no separate button).
            self.evaluate('shell.auditItems().find(item => item.Accessible?.name === "Save current as theme…").Accessible.pressAction()')
            self.edit('Settings audit theme',label='Theme name')
            self.action('Save')
            self.wait('!Themes.busy && Themes.entries.some(e => e.name === "Settings audit theme")')
            assert not self.evaluate('Themes.error'),self.evaluate('Themes.error')
            entry=self.evaluate('Themes.entries.find(e => e.name === "Settings audit theme")')
            self.evaluate('shell.auditItems().find(item => item.Accessible?.name === '+json.dumps(entry['name'])+').Accessible.pressAction()')
            self.wait('!Themes.busy')
            return {'accentPresets':True,'hueBounds':True,'borderOpacityBounds':True,'customThemeSaveApply':True}
        finally:
            self.evaluate('Settings.applyValues('+json.dumps(before)+',"Audit restore","")')
            self.saved()

    def network_addresses(self):
        self.user(['nmcli','connection','add','type','ethernet','con-name','settings-audit-inactive',
                   'ifname','qa-unused0','connection.autoconnect','no'])
        try:
            self.page('network')
            self.evaluate('SystemSettings.network.refresh()')
            self.wait('!SystemSettings.network.loading && shell.auditPage().profiles.some(p => p.name === "settings-audit-inactive")')
            self.evaluate('shell.auditPage().load(shell.auditPage().profiles.find(p => p.name === "settings-audit-inactive").uuid)')
            self.edit(True,label='Autoconnect')
            self.edit(2,label='Metered connection')
            def ip_edit(family,label,value):
                self.evaluate('shell.auditEditRow(shell.auditWalk(shell.auditItems().find(item => /^IpSettings_/.test(String(item)) && item.title === '+json.dumps(family)+')).find(item => item.label === '+json.dumps(label)+'),'+json.dumps(value)+')')
            for family,address,gateway,dns in [('IPv4','192.0.2.10/24','192.0.2.1','192.0.2.53'),
                                                ('IPv6','2001:db8::10/64','2001:db8::1','2001:db8::53')]:
                ip_edit(family,'Method','manual')
                assert self.evaluate('shell.auditPage().problem')
                ip_edit(family,'Address','invalid')
                assert self.evaluate('shell.auditPage().problem')
                ip_edit(family,'Address',address)
                ip_edit(family,'Gateway',gateway)
                ip_edit(family,'Automatic DNS',False)
                ip_edit(family,'DNS servers',dns)
            assert not self.evaluate('shell.auditPage().problem')
            self.action('Apply')
            self.wait('!SystemSettings.network.busy && !SystemSettings.network.loading && !shell.auditPage().dirty')
            assert not self.evaluate('SystemSettings.network.error'),self.evaluate('SystemSettings.network.error')
            # What NetworkManager stored, field by field: the switch turned
            # Autoconnect on (the profile was made with it off) and Metered
            # went from Automatic to No. Unescaped, so IPv6 reads as written.
            fields=['connection.autoconnect','connection.metered','ipv4.method','ipv4.addresses',
                    'ipv4.gateway','ipv4.dns','ipv6.method','ipv6.addresses','ipv6.gateway','ipv6.dns']
            stored=self.user(['nmcli','--escape','no','-g',','.join(fields),'connection','show','settings-audit-inactive'])
            actual=dict(zip(fields,stored.split('\n')))
            expected={'connection.autoconnect':'yes','connection.metered':'no',
                      'ipv4.method':'manual','ipv4.addresses':'192.0.2.10/24','ipv4.gateway':'192.0.2.1','ipv4.dns':'192.0.2.53',
                      'ipv6.method':'manual','ipv6.addresses':'2001:db8::10/64','ipv6.gateway':'2001:db8::1','ipv6.dns':'2001:db8::53'}
            assert actual==expected,stored
            for family in ['IPv4','IPv6']:
                ip_edit(family,'Method','disabled')
            assert self.evaluate('shell.auditPage().problem')=='Enable at least one IP version'
            self.action('Discard')
            return {'realInactiveNetworkManagerProfile':True,'IPv4AndIPv6Manual':True,
                    'addressGatewayDNSAutoconnectMetering':True,'invalidAddressAndBothDisabledBlocked':True}
        finally:
            self.user(['nmcli','connection','delete','settings-audit-inactive'])

    def plugin_lifecycle(self):
        source=Path('/home/cybexqa/settings-audit-plugin')
        source.mkdir(exist_ok=True)
        manifest={'id':'audit.settings','apiVersion':1,'name':'Settings audit widget',
                  'version':'1.0.0','entrypoint':'Widget.qml'}
        (source/'manifest.json').write_text(json.dumps(manifest))
        (source/'Widget.qml').write_text('import QtQuick\nText { required property var pluginApi; text: "Audit widget" }\n')
        for path in [source,*source.iterdir()]: os.chown(path,1000,100)
        self.user(['git','init',str(source)])
        self.user(['git','-C',str(source),'add','.'])
        self.user(['git','-C',str(source),'-c','user.name=Settings audit','-c','user.email=audit@example.invalid','commit','--allow-empty','-m','Fixture'])
        self.page('plugins')
        self.edit(str(source),label='Source')
        self.action('Install')
        self.wait('!UserPlugins.busy && UserPlugins.plugins.some(p => p.id === "audit.settings")')
        assert not self.evaluate('UserPlugins.error'),self.evaluate('UserPlugins.error')
        row='shell.auditItems().find(item => /^PluginRow_/.test(String(item)) && item.plugin.id === "audit.settings")'
        for enabled in [True,False,True]:
            self.evaluate('shell.auditControl('+row+').toggled('+json.dumps(enabled)+')')
            self.wait('!UserPlugins.busy')
            assert not self.evaluate('UserPlugins.error'),self.evaluate('UserPlugins.error')
        for arguments in [['update','audit.settings','--preview'],['update','audit.settings']]:
            self.evaluate(row+'.run('+json.dumps(arguments)+')')
            self.wait('!UserPlugins.busy')
            assert not self.evaluate('UserPlugins.error'),self.evaluate('UserPlugins.error')
        self.evaluate(row+'.confirmRemoval=true')
        self.action('Cancel')
        assert self.evaluate('UserPlugins.plugins.some(p => p.id === "audit.settings")')
        self.evaluate(row+'.confirmRemoval=true')
        self.action('Remove')
        self.wait('!UserPlugins.busy && !UserPlugins.plugins.some(p => p.id === "audit.settings")')
        assert not self.evaluate('UserPlugins.error'),self.evaluate('UserPlugins.error')
        return {'localGitInstall':True,'enableDisable':True,'updatePreviewAndApply':True,'removalCancelConfirm':True}

    def bar_layout(self):
        self.page('bar')
        before=self.evaluate('Settings.snapshot()')
        try:
            for preset in ['focused','everything']:
                self.evaluate('shell.auditPage().preset='+json.dumps(preset)+';Settings.applyModulePreset('+json.dumps(preset)+')')
                expected=self.evaluate('Settings.modulePresetIds('+json.dumps(preset)+')')
                actual=self.evaluate('Object.values(Settings.mods).reduce((a,b)=>a.concat(b),[]).filter(m=>m.on).map(m=>m.id)')
                assert sorted(expected)==sorted(actual),(expected,actual)
                self.saved()
            entries=self.evaluate('shell.auditPage().entries')
            for entry in entries:
                if entry.get('plugin'): continue
                self.evaluate('shell.auditPage().setEnabled(shell.auditPage().entries.find(e=>e.key==='+json.dumps(entry['key'])+'),false)')
                self.wait('!shell.auditPage().membershipBusy')
                self.evaluate('shell.auditPage().setEnabled(shell.auditPage().entries.find(e=>e.key==='+json.dumps(entry['key'])+'),true)')
                self.wait('!shell.auditPage().membershipBusy')
            return {'presets':2,'eachBuiltinMembership':len(entries),'saved':True}
        finally:
            self.evaluate('Settings.applyValues('+json.dumps(before)+',"Audit restore","")')
            self.saved()

    def bar_background(self):
        self.page('bar')
        baseline = self.evaluate('Settings.snapshot()')
        try:
            choices = self.evaluate('Settings.barColorChoices')
            for choice in choices:
                self.evaluate('shell.auditRow("", "barColorMode").commit('+json.dumps(choice['id'])+')')
                self.wait('Settings.barColorMode === '+json.dumps(choice['id']))
                assert self.saved()['barColorMode'] == choice['id']
            self.evaluate('shell.auditRow("", "barColorMode").commit("custom")')
            for key, values in [('barCustomHue',[0,120,359]),
                                ('barCustomSaturation',[0,50,100]),
                                ('barCustomLightness',[0,50,100])]:
                for value in values:
                    self.edit(value,key=key)
                    assert self.saved()[key] == value
                    assert re.fullmatch(r'#[a-fA-F0-9]{6}',self.evaluate('Settings.effectiveBarColor'))
            return {'backgroundChoices':len(choices),'customHueSaturationLightnessBounds':True}
        finally:
            self.evaluate('Settings.applyValues('+json.dumps(baseline)+',"Audit restore","")')
            self.saved()

    def vpn(self):
        import base64
        path=Path('/home/cybexqa/Downloads/qa-settings-vpn.conf')
        path.parent.mkdir(exist_ok=True)
        path.write_text('[Interface]\nPrivateKey = '+base64.b64encode(os.urandom(32)).decode()+
                        '\nAddress = 192.0.2.2/32\n')
        os.chown(path,1000,100)
        path.chmod(0o600)
        self.page('network')
        self.wait('SystemSettings.network.loaded && !SystemSettings.network.loading')
        group='shell.auditItems().find(item => /^VpnGroup_/.test(String(item)))'
        self.evaluate(group+'.run("import", {path:'+json.dumps(str(path))+'})')
        self.wait('!SystemSettings.network.busy && !SystemSettings.network.loading && SystemSettings.network.snapshot.vpns.some(p=>p.name==="qa-settings-vpn")')
        assert not self.evaluate(group+'.failure'),self.evaluate(group+'.failure')
        uuid=self.evaluate('SystemSettings.network.snapshot.vpns.find(p=>p.name==="qa-settings-vpn").uuid')
        try:
            self.edit(True,label='qa-settings-vpn')
            self.wait('!SystemSettings.network.busy && !SystemSettings.network.loading')
            assert not self.evaluate(group+'.failure'),self.evaluate(group+'.failure')
            assert uuid in self.user(['nmcli','-g','UUID','connection','show','--active'])
            self.edit(False,label='qa-settings-vpn')
            self.wait('!SystemSettings.network.busy && !SystemSettings.network.loading')
            assert uuid not in self.user(['nmcli','-g','UUID','connection','show','--active'])
            self.action('Remove qa-settings-vpn…')
            self.action('Cancel')
            self.action('Remove qa-settings-vpn…')
            self.action('Remove')
            self.wait('!SystemSettings.network.busy && !SystemSettings.network.loading && !SystemSettings.network.snapshot.vpns.some(p=>p.name==="qa-settings-vpn")')
            return {'wireguardImport':True,'realInterfaceActivation':True,'disconnect':True,
                    'removeCancelConfirm':True,'externalPeerHandshake':'requires a peer'}
        finally:
            subprocess.run(self.prefix+['nmcli','connection','delete',uuid],capture_output=True)
            path.unlink()

    def display_formats(self):
        self.page('displays')
        self.wait('DisplaySettings.loaded && !DisplaySettings.loading && shell.auditPage().selected !== null')
        results=[]
        for label in ['Resolution','Refresh rate','Rotation','Flipped','Adaptive sync']:
            row=next(row for row in self.evaluate('shell.auditRows()') if row['label']==label)
            choices=row.get('choices')
            values=[entry['value'] for entry in choices] if choices else [True,False]
            if label=='Resolution': values=values[:3]
            baseline=row['value']
            for value in values:
                if value==baseline:continue
                self.edit(value,label=label)
                self.wait('shell.auditPage().dirty')
                assert not self.evaluate('shell.auditPage().problem'),self.evaluate('shell.auditPage().problem')
                self.action('Apply')
                self.wait('!DisplaySettings.busy && (DisplaySettings.preview !== null || DisplaySettings.error !== "")')
                assert not self.evaluate('DisplaySettings.error'),self.evaluate('DisplaySettings.error')
                live=json.loads(self.user(['hyprctl','-j','monitors']))
                if label=='Rotation': assert live[0]['transform']%4==value%4,live
                if label=='Flipped': assert (live[0]['transform']>=4)==value,live
                self.action('Revert now')
                self.wait('!DisplaySettings.busy && DisplaySettings.preview === null && !DisplaySettings.loading && !shell.auditPage().dirty')
                results.append({'control':label,'value':value})
        # The independent trial watchdog restores the compositor on timeout.
        scale=self.evaluate('shell.auditPage().selected.scale')
        self.edit(1.25 if scale!=1.25 else 1.5,label='Scale')
        self.action('Apply')
        self.wait('!DisplaySettings.busy && DisplaySettings.preview !== null')
        self.wait('!DisplaySettings.busy && DisplaySettings.preview === null && !DisplaySettings.loading',timeout=45)
        assert abs(json.loads(self.user(['hyprctl','-j','monitors']))[0]['scale']-scale)<.001
        return {'trials':results,'watchdogRollback':True,'physicalVRR':'not measurable on virtio-vga'}

    def control_center(self):
        before=self.evaluate('Settings.snapshot()')
        try:
            self.page('control')
            drawer='shell.auditItems().find(item=>/^DrawerPage_/.test(String(item)))'
            self.wait(drawer+' !== undefined')
            shown=self.evaluate('Settings.shownTiles')
            for tile in self.evaluate(drawer+'.tiles'):
                control='shell.auditItems().find(item=>item.objectName==='+json.dumps('controlTile-'+tile)+')'
                for enabled in [tile not in shown,tile in shown]:
                    self.evaluate(control+'.toggled('+json.dumps(enabled)+')')
                    assert (tile in self.saved().get('controlTiles',shown))==enabled, tile
            order=self.evaluate('Settings.controlTiles')
            self.evaluate(drawer+'.beginDrag(1);'+drawer+'.moveDrop(1);'+drawer+'.commitTileDrag()')
            changed=self.evaluate('Settings.controlTiles')
            assert changed[2]==order[1] and changed[1]==order[2]
            self.evaluate(drawer+'.beginDrag(1);'+drawer+'.moveDrop(-1);'+drawer+'.cancelTileDrag()')
            assert self.evaluate('Settings.controlTiles')==changed
            for row in self.evaluate('shell.auditRows()'):
                if not row.get('control') or not row['visible'] or row['reason']:continue
                if row['control'].startswith('Toggle_'):
                    for value in [not row['value'],row['value']]:self.edit(value,label=row['label'])
                elif row['control'].startswith('HSlider_'):
                    for value in [row['min'],row['max'],row['value']]:self.edit(value,label=row['label'])
                self.saved()
            return {'allTileToggles':True,'reorderCommitCancel':True,'contentsHoverWidth':True}
        finally:
            self.evaluate('Settings.applyValues('+json.dumps(before)+',"Audit restore","")')
            self.saved()

    def hotspot(self):
        subprocess.run(['modprobe','mac80211_hwsim','radios=2'],check=True,capture_output=True)
        try:
            self.user(['nmcli','radio','wifi','on'])
            self.page('network')
            self.evaluate('SystemSettings.network.refresh()')
            self.wait('!SystemSettings.network.loading && SystemSettings.network.snapshot.hotspot.supported')
            group='shell.auditItems().find(item=>/^HotspotGroup_/.test(String(item)))'
            self.edit('Settings audit hotspot',label='Network name')
            self.action('Save')
            self.wait('!SystemSettings.network.busy && !SystemSettings.network.loading')
            assert not self.evaluate(group+'.failure'),self.evaluate(group+'.failure')
            self.edit(True,label='Hotspot')
            self.wait('!SystemSettings.network.busy && !SystemSettings.network.loading',timeout=90)
            assert not self.evaluate(group+'.failure'),self.evaluate(group+'.failure')
            self.wait('SystemSettings.network.snapshot.hotspot.active')
            self.action('Show password and QR code')
            self.wait('NetworkOverlayState.open')
            self.evaluate('NetworkOverlayState.close()')
            self.edit('Settings audit renamed',label='Network name')
            self.action('Save')
            self.wait('!SystemSettings.network.busy && !SystemSettings.network.loading')
            assert not self.evaluate(group+'.failure'),self.evaluate(group+'.failure')
            assert self.evaluate('SystemSettings.network.snapshot.hotspot.ssid')=='Settings audit renamed'
            self.edit(False,label='Hotspot')
            self.wait('!SystemSettings.network.busy && !SystemSettings.network.loading')
            assert not self.evaluate('SystemSettings.network.snapshot.hotspot.active')
            uuid=self.evaluate('SystemSettings.network.snapshot.hotspot.uuid')
            self.user(['nmcli','connection','delete',uuid])
            return {'simulatedKernelRadio':True,'realNetworkManagerAP':True,'rename':True,
                    'joinCard':True,'stop':True,'physicalRadio':'not qualified'}
        finally:
            subprocess.run(['modprobe','-r','mac80211_hwsim'],capture_output=True)

    def multiple_displays(self):
        self.user(['hyprctl','output','create','headless','SETTINGS-AUDIT'])
        try:
            self.page('displays')
            self.evaluate('DisplaySettings.refresh()')
            self.wait('!DisplaySettings.loading && shell.auditPage().drafts.some(d=>d.name==="SETTINGS-AUDIT")')
            second=self.evaluate('shell.auditPage().drafts.find(d=>d.name==="SETTINGS-AUDIT")')
            first=self.evaluate('shell.auditPage().drafts.find(d=>d.name!=="SETTINGS-AUDIT")')
            self.evaluate('shell.auditPage().selectedKey='+json.dumps(second['key']))
            for label,value in [('Mirror',first['key']),('Use this display',False)]:
                self.edit(value,label=label)
                assert not self.evaluate('shell.auditPage().problem'),self.evaluate('shell.auditPage().problem')
                self.action('Apply')
                self.wait('!DisplaySettings.busy && (DisplaySettings.preview !== null || DisplaySettings.error !== "")')
                assert not self.evaluate('DisplaySettings.error'),self.evaluate('DisplaySettings.error')
                self.action('Revert now')
                self.wait('!DisplaySettings.busy && DisplaySettings.preview === null && !DisplaySettings.loading && !shell.auditPage().dirty')
            arrangement='shell.auditItems().find(item=>/^DisplayArrangement_/.test(String(item)))'
            self.evaluate(arrangement+'.nudged('+json.dumps(second['key'])+',"left")')
            assert self.evaluate('shell.auditPage().dirty')
            self.action('Apply')
            self.wait('!DisplaySettings.busy && (DisplaySettings.preview !== null || DisplaySettings.error !== "")')
            assert not self.evaluate('DisplaySettings.error'),self.evaluate('DisplaySettings.error')
            self.action('Revert now')
            self.wait('!DisplaySettings.busy && DisplaySettings.preview === null && !DisplaySettings.loading && !shell.auditPage().dirty')
            return {'secondHeadlessOutput':True,'mirrorTrial':True,'disableTrial':True,'arrangeTrial':True}
        finally:
            self.user(['hyprctl','output','remove','SETTINGS-AUDIT'])

    def late_credentials(self):
        # Run this explicitly just after a fresh graphical login, without
        # --prepare or any preceding test that could initialize Secret Service.
        started=float(Path('/proc/uptime').read_text().split()[0])
        assert started < 90, 'Run late_credentials immediately after a fresh boot/login'
        def owner():
            return self.user(['busctl','--user','call','org.freedesktop.DBus',
                              '/org/freedesktop/DBus','org.freedesktop.DBus',
                              'GetNameOwner','s','org.freedesktop.secrets'])
        initial=owner()  # Queries the bus; does not activate Secret Service.
        while float(Path('/proc/uptime').read_text().split()[0]) < 180:
            time.sleep(5)
        assert owner()==initial, 'The initialized login keyring exited after login'
        locked=self.user(['busctl','--user','get-property','org.freedesktop.secrets',
                          '/org/freedesktop/secrets/collection/login',
                          'org.freedesktop.Secret.Collection','Locked'])
        assert locked=='b false',locked
        try:
            self.user(['secret-tool','store','--label=Settings late-login audit',
                       'cybexos','settings-late-login-audit'],input='late-login-value',timeout=15)
            assert self.user(['secret-tool','lookup','cybexos','settings-late-login-audit'],timeout=15)=='late-login-value'
        finally:
            self.user(['secret-tool','clear','cybexos','settings-late-login-audit'],timeout=15)
        return {'daemonOwnerPreserved':True,'unlockedAfter180SecondsUptime':True,'credentialStoreLookup':True}

    def administration(self):
        def clients():return json.loads(self.user(['hyprctl','clients','-j']))
        def new_window(before, *, allow_reuse=False):
            deadline=time.monotonic()+30
            while time.monotonic()<deadline:
                windows=[c for c in clients() if (allow_reuse or c['address'] not in before) and c.get('mapped') and c.get('visible',True)]
                active=json.loads(self.user(['hyprctl','activewindow','-j']))
                if any(c['address']==active.get('address') for c in windows):return windows
                time.sleep(.2)
            raise AssertionError(clients())
        def close_windows(windows):
            for c in windows:self.user(['hyprctl','dispatch','hl.dsp.window.close({window='+json.dumps('address:'+c['address'])+'})'])
        self.page('recovery')
        self.wait('Maintenance.snapshot.space.total > 0 && !Maintenance.busy')
        for key, values in [('automatic',[True,False]),('keepConfirmed',[5,10,20,50,100]),('keepDays',[30,60,90,180,365])]:
            for value in values:
                labels={'automatic':'Automatic weekly cleanup','keepConfirmed':'Recovery points to keep','keepDays':'Days of recovery history'}
                self.evaluate('shell.auditEdit(I18n.tr('+json.dumps(labels[key])+'),"",'+json.dumps(value)+')')
                actual=self.evaluate('shell.auditPage().draft.'+key)
                assert actual==value,(key,value,actual)
        self.action('Discard')
        assert not self.evaluate('shell.auditPage().dirty')
        self.page('home')
        self.wait('!ShellHealth.busy')
        self.action('Refresh')
        self.wait('!ShellHealth.busy && ShellHealth.serviceActive')
        expected=self.evaluate('Settings.snapshot()')
        unknown=self.saved().get('settingsAuditUnknown')
        self.action('Reset all')
        self.wait('Settings.undoAvailable')
        assert self.saved().get('settingsAuditUnknown')==unknown
        self.evaluate('Settings.undoReset()')
        assert self.evaluate('Settings.snapshot()')==expected
        self.saved()
        # The first Open action is the Welcome guide.
        self.action('Open')
        self.wait('Welcome.open')
        self.evaluate('Welcome.dismiss()')
        self.page('applications')
        self.action('Open Software…')
        self.wait('Software.open')
        self.evaluate('Software.close()')
        self.page('home')
        before={c['address'] for c in clients()}
        self.evaluate('shell.auditWalk(shell.auditRow("Settings file","")).find(i=>/^SettingsAction_/.test(String(i))).triggered()')
        self.wait('!Settings.panelOpen')
        close_windows(new_window(before,allow_reuse=True))
        self.page('wallpaper')
        self.evaluate('shell.auditItems().filter(i=>/^SettingsDisclosure_/.test(String(i))).forEach(i=>i.open=true)')
        original=self.evaluate('Settings.wallDir')
        folder=Path('/home/cybexqa/settings-open-folder-audit');folder.mkdir(exist_ok=True)
        try:
            self.evaluate('Settings.wallDir='+json.dumps(str(folder)))
            self.wait('Wallpaper.dir === '+json.dumps(str(folder)))
            before={c['address'] for c in clients()}
            self.action('Open')
            self.wait('!Settings.panelOpen')
            close_windows(new_window(before,allow_reuse=True))
        finally:
            self.evaluate('Settings.wallDir='+json.dumps(original))
            self.saved();folder.rmdir()
        self.page('accounts')
        self.wait('SystemSettings.accounts.loaded && !SystemSettings.accounts.busy')
        snapshot=self.evaluate('SystemSettings.accounts.snapshot')
        assert snapshot['available'] and not snapshot['accounts'],snapshot
        # Add account opens Settings' own picker; choosing a kind closes
        # Settings and opens GOA's dialog for it (cybexos-goa-account). Closing
        # that dialog adds nothing, and Settings comes back saying it was cancelled.
        self.action('Add account')
        self.wait('SystemSettings.accountPickerOpen && SystemSettings.accountProvidersLoaded && Settings.panelOpen')
        types=self.evaluate('SystemSettings.accountProviders.map(p => p.type)')
        assert {'google','ms_graph','owncloud'}<=set(types) and 'fedora' not in types,types
        self.evaluate('SystemSettings.addAccount("google", "Google")')
        self.wait('!Settings.panelOpen && !SystemSettings.accountPickerOpen')
        deadline=time.monotonic()+30
        while True:
            account=[c for c in clients() if c.get('class','')=='cybexos-online-accounts']
            if account:break
            assert time.monotonic()<deadline,clients()
            time.sleep(.2)
        for c in account:self.user(['hyprctl','dispatch','hl.dsp.window.close({window='+json.dumps('address:'+c['address'])+'})'])
        self.wait('!SystemSettings.externalBusy && Settings.panelOpen && Settings.page === "accounts"')
        assert self.evaluate('SystemSettings.accountNotice')=='The sign-in was cancelled.'
        assert not self.evaluate('SystemSettings.accounts.snapshot.accounts.length')
        for page, action, identity in [('sound','Open','pavucontrol'),('network','Advanced connection editor','nm-connection-editor')]:
            self.page(page)
            self.action(action)
            self.wait('!Settings.panelOpen')
            deadline=time.monotonic()+30
            while True:
                windows=[c for c in clients() if identity in c.get('class','').lower()]
                if windows:break
                assert time.monotonic()<deadline,clients()
                time.sleep(.2)
            for c in windows:self.user(['hyprctl','dispatch','hl.dsp.window.close({window='+json.dumps('address:'+c['address'])+'})'])
            self.wait('!SystemSettings.externalBusy')
        self.page('security')
        self.action('Change password')
        self.wait('!Settings.panelOpen')
        deadline=time.monotonic()+30
        while True:
            password=[c for c in clients() if c.get('title')=='Change your Cybex OS password']
            if password:break
            assert time.monotonic()<deadline,clients()
            time.sleep(.2)
        for c in password:self.user(['hyprctl','dispatch','hl.dsp.window.close({window='+json.dumps('address:'+c['address'])+'})'])
        self.page('about')
        before={c['address'] for c in clients()}
        self.evaluate('Settings.openExternalUrl("https://example.com")')
        self.wait('!Settings.panelOpen')
        close_windows(new_window(before,allow_reuse=True))
        return {'retentionDraftChoices':12,'discard':True,'healthRefresh':True,'resetAllUndo':True,
                'welcome':True,'software':True,'accountsWindow':True,'passwordWindow':True,
                'advancedAudioWindow':True,'advancedNetworkWindow':True,
                'settingsFileVisible':True,'wallpaperFolderVisible':True,'externalBrowserVisible':True}

    # The full check runs the pages in two VMs side by side (nix/tests/settings-audit.nix):
    # these in the first, every other page, new ones included, in the second. On
    # 2026-12-21 they took 236 and 223 of the 459 seconds.
    FIRST_PART = {'appearance', 'assistant', 'power', 'wallpaper', 'displays', 'touchpad'}

    def run(self, *, scalars=True, part=0):
        self.test('one managed shell before audit', self.guard)
        # Every page, and the second views of the tabbed ones.
        pages = self.evaluate('Settings.validPages') + ['shortcuts', 'recovery', 'storage', 'dictation']
        assert self.FIRST_PART <= set(pages), 'FIRST_PART names pages Settings does not have: ' + str(self.FIRST_PART - set(pages))
        if part:
            pages = [page for page in pages if (page in self.FIRST_PART) == (part == 1)]
        for page in pages:
            if self.test('page: '+page, lambda page=page:self.inventory(page)) and scalars:
                rows = self.report['pages'][page]
                for row in rows:
                    if row['key'] and row.get('control') and row['visible'] and not row['reason']:
                        self.test('preference: '+row['key'], lambda row=row,page=page:self.scalar(page,row))
        self.test('one managed shell after audit', self.guard)
        self.evaluate('Settings.closePanel()')
        return not any(test['result']=='failed' for test in self.report['tests'])


EXTENDED = ['input_preferences','keyboard_preferences','keyboard_stability','workspaces','default_applications',
            'display_trial','display_formats','network_trial','network_addresses','vpn',
            'idle_and_night_light','idle_restart_burst','notifications','audio','wallpaper','appearance_extras',
            'bar_layout','bar_background','widget_options','plugin_lifecycle','persistence_and_reset','backup']
EXTENDED += ['control_center','hotspot','multiple_displays','administration']


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--report',type=Path,required=True)
    parser.add_argument('--inventory-only',action='store_true')
    parser.add_argument('--prepare',action='store_true',help='Install test instrumentation in the disposable guest only')
    parser.add_argument('--suite',choices=['preferences','extended','all'],default='preferences')
    parser.add_argument('--part',type=int,choices=[1,2],default=0,help='Only this half of the pages (default: all)')
    parser.add_argument('--only',choices=EXTENDED+['late_credentials'],action='append',help='Run selected extended cases')
    args=parser.parse_args()
    audit=Audit(args.report)
    if args.prepare:
        audit.prepare()
    if args.only:
        methods=args.only
    else:
        if args.suite in ['preferences','all']:
            audit.run(scalars=not args.inventory_only, part=args.part)
        methods=EXTENDED if args.suite in ['extended','all'] else []
    for method in methods:
        audit.test(method,getattr(audit,method))
    audit.test('one managed shell at completion',audit.guard)
    raise SystemExit(1 if any(test['result']=='failed' for test in audit.report['tests']) else 0)


if __name__ == '__main__':
    main()
