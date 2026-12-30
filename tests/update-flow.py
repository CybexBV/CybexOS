#!/usr/bin/env python3
"""Software's Updates tab with a scripted cybex boundary and private Sway.

The production QML, finite subprocesses, window routing and controls run
unchanged. The fake helpers never authenticate, contact update sources, start
system units, reboot or change the host. Backend worker/build/activation
coverage belongs to NixOS qualification.
"""
import importlib.util
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import shell_native
from shell_guard import process_guard
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace('-', '_'), ROOT / 'tests' / (name + '.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


welcome = load('welcome-guide')
pointer = load('assistant-overlay')

HIGHLIGHTS = {'schema': 1,
    'components': [{'id': 'kernel', 'before': '6.12.55', 'after': '6.12.58'},
                   {'id': 'nixos', 'before': '26.05.20261024.abcdef1', 'after': '26.05.20261027.1234567'},
                   {'id': 'firmware', 'before': '20260917', 'after': '20261014'}],
    'apps': [{'name': 'firefox', 'title': 'Firefox', 'icon': 'firefox', 'kind': 'updated', 'before': '143.0.4', 'after': '144.0.1'}],
    'tools': [{'name': 'hello', 'kind': 'updated', 'before': '1', 'after': '2'}],
    'packages': [{'name': f'library-{number}', 'kind': 'updated', 'before': '1.0', 'after': '1.1'} for number in range(20)],
    'background': 20, 'rebuilt': 7, 'sizeChange': 40000000}
# Files and settings of the system change, and no package does.
SYSTEM_FILES = {'schema': 1, 'components': [{'id': 'nixos', 'before': '26.05.20261024.abcdef1', 'after': '26.05.20261027.1234567'}],
    'apps': [], 'tools': [], 'packages': [], 'background': 0, 'rebuilt': 0, 'sizeChange': 0}
# A kept Cybex OS release as the worker's completed record keeps it.
NOTES = ('## Highlights\n- **Status icons** now show how an update is going.\n'
         '- Software Update opens [What\'s New](https://example.com/notes) after an update is kept.\n'
         '![screenshot](https://example.com/never-fetched.png)\n\n'
         '## Fixes\n- The menubar clock no longer skips a minute.')
def release(before, after, transaction):
    return {'transaction': transaction, 'scope': 'both', 'changeKind': 'update', 'notes': NOTES,
            'installedVersion': before, 'availableVersion': after,
            'highlights': {'schema': 1, 'components': [{'id': 'cybexos', 'before': before, 'after': after}]
                + HIGHLIGHTS['components'][:2], 'apps': [], 'tools': [], 'background': 12, 'sizeChange': 0}}

FAKE = r'''#!/usr/bin/env python3
import json, os, sys, time
from pathlib import Path
root = Path(os.environ['XDG_RUNTIME_DIR'])
args = [arg for arg in sys.argv[1:] if arg != '--json']
if args[:1] != ['update']:
    sys.exit(1)
fixture = json.loads((root / 'fixture.json').read_text())
if args[1:2] == ['check'] and set(args[2:]) <= {'--cached'}:
    with (root / 'checks.jsonl').open('a') as stream:
        stream.write(json.dumps(args[2:]) + '\n')
    if fixture.get('holdCheck'):
        (root / 'checking').touch()
        deadline = time.monotonic() + 30
        while not (root / 'release-check').exists():
            if time.monotonic() >= deadline:
                sys.exit('test never released the update check')
            time.sleep(.02)
    print(json.dumps(fixture['sources']))
elif args[1:] == ['history']:
    print(json.dumps([{'id':'a'*32, 'scope':'upstream', 'createdAt':1700000000, 'good':True}]))
elif args[1:] == ['log', 'a'*32]:
    print('Finished preparing the system.')
elif args[1:] == ['status']:
    print((root / 'status.json').read_text())
else:
    with (root / 'calls.jsonl').open('a') as stream:
        stream.write(json.dumps(args[1:]) + '\n')
    if fixture.get('cancel'):
        sys.exit(126)
    state = json.loads((root / 'status.json').read_text())
    if args[1] == 'automatic':
        state['automatic'][args[2]] = args[3] == 'on'
        (root / 'status.json').write_text(json.dumps(state))
        print(json.dumps({'automatic': state['automatic']}))
        sys.exit(0)
    if args[1] == 'packages':
        assert args[2] in ('daily', 'weekly', 'release')
        state['packages'] = args[2]
        (root / 'status.json').write_text(json.dumps(state))
        print(json.dumps({'packages': state['packages']}))
        sys.exit(0)
    if args[1] == 'channel':
        state['channel'] = {'selected': args[2], 'declared': 'stable', 'override': args[2] != 'stable'}
        (root / 'status.json').write_text(json.dumps(state))
        print(json.dumps({'channel': state['channel']}))
        sys.exit(0)
    if args[1] == 'retry-failed':
        print(json.dumps({'retryAuthorized': args[2], 'sameSystemDeployments': [args[2]]}))
        sys.exit(0)
    request = {'id':'c'*32, 'state':'done', 'action':args[1], 'createdAt':time.time()}
    if fixture.get('reject'):
        request.update(state='failed',error='The worker rejected this request before starting.')
    elif args[1] == 'stage':
        state = {'state':'ready','transaction':'a'*32,'reviewToken':'b'*64,
            'scope':args[2], 'changeKind':'update', 'changes':'hello: 1 → 2',
            'packageChanges':[{'name':'hello','kind':'updated','before':'1','after':'2'}],
            'highlights':HIGHLIGHTS, 'automatic':state['automatic']}
        if fixture.get('firmware'):
            state['firmware'] = fixture['firmware']
    elif args[1] == 'apply':
        assert args[2:] == ['a'*32, 'b'*64]
        state.update(state='awaiting-boot',reviewToken=None)
    elif args[1] == 'discard':
        state = {'state':'idle', 'automatic':state['automatic']}
    elif args[1] == 'confirm':
        state.update(state='done')
    elif args[1] == 'rollback':
        state.update(state='rolled-back')
    state.update(request=request,installedIdentity='installed-lock')
    (root / 'status.json').write_text(json.dumps(state))
    print(json.dumps({'accepted':True,'requestId':request['id']}))
'''.replace('HIGHLIGHTS', repr(HIGHLIGHTS))

# System units and session actions are recorded, never performed. The user
# manager stays real: the shell's own services use it.
SYSTEMCTL = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
if '--user' in args:
    os.execv(REAL, [REAL] + args)
with (Path(os.environ['XDG_RUNTIME_DIR']) / 'units.jsonl').open('a') as stream:
    stream.write(json.dumps(args) + '\n')
'''
# Toasts are recorded. One with actions waits, as notify-send does, until the
# test answers with the action the person chose (or two minutes: dismissed).
NOTIFY_SEND = r'''#!/usr/bin/env python3
import json, os, sys, time
from pathlib import Path
root = Path(os.environ['XDG_RUNTIME_DIR'])
with (root / 'notify.jsonl').open('a') as stream:
    stream.write(json.dumps(sys.argv[1:]) + '\n')
if any(arg.startswith('--action=') for arg in sys.argv[1:]):
    answer = root / 'notify-answer'
    for _ in range(600):
        if answer.exists():
            print(answer.read_text().strip(), flush=True)
            answer.unlink()
            break
        time.sleep(.2)
'''
SESSION_ACTION = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
with (Path(os.environ['XDG_RUNTIME_DIR']) / 'session.jsonl').open('a') as stream:
    stream.write(json.dumps(sys.argv[1:]) + '\n')
'''

IPC = '''
    property var updateTestBar: null
    property var updateTestPopout: null
    property var updateTestWindow: null
    property var updateTestAssistant: null
    // Only shown items count: the review and the status page share names.
    function updateFind(item, name) {
        if (!item || item.visible === false) return null;
        if (item.objectName === name) return item;
        for (const child of item.children || []) {
            const found = shell.updateFind(child, name);
            if (found) return found;
        }
        return null;
    }
    function updateCount(item, name) {
        if (!item || item.visible === false) return 0;
        let count = item.objectName === name ? 1 : 0;
        for (const child of item.children || []) count += shell.updateCount(child, name);
        return count;
    }
    function updateItem(name) {
        return shell.updateFind(updateTestWindow && updateTestWindow.visible ? updateTestWindow.contentItem : null, name)
            || shell.updateFind(updateTestBar ? updateTestBar.contentItem : null, name)
            || shell.updateFind(updateTestPopout ? updateTestPopout.contentItem : null, name);
    }
    IpcHandler {
        target: "update-test"
        function refresh(): void { Updates.refreshStatus(); Updates.check(); }
        function statusOnly(): void { Updates.refreshStatus(); }
        function assistantReply(): void {
            Assistant.show(Screens.focused ? Screens.focused.name : "");
            Assistant.turn = {id: "review-test", agent: "claude", status: "completed",
                prompt: "Prepare my system change", text: "The change is ready for review.",
                staged: Updates.deployment.transaction};
            Assistant.composing = false;
            Assistant.replyOpen = true;
            // An old release's notes must not obscure the staged review.
            Updates.whatsNew = {version: "previous-release", notes: "Old notes", components: []};
        }
        function trigger(name: string): void {
            const item = shell.updateItem(name);
            if (item && item.enabled)
                (item.triggered || item.clicked || item.pressed)();
        }
        // The release channel is set in Settings.
        function channel(name: string): void { Updates.setChannel(name); }
        function schedule(value: string): void {
            const row = shell.updateItem("updatePackageSchedule");
            if (row && row.enabled) row.picked(value);
        }
        function toggle(name: string, value: string): void {
            const item = shell.updateItem(name);
            if (item && item.enabled) item.toggled(value === "true");
        }
        function state(): string {
            const primary = shell.updateItem("updatePrimary");
            const title = shell.updateItem("updateTitle");
            const failure = shell.updateItem("updateRequestError");
            const activity = shell.updateItem("updateActivity");
            const elapsed = shell.updateItem("updateElapsed");
            const progress = shell.updateItem("updateProgress");
            const view = shell.updateItem("updateView");
            const icon = shell.updateItem("updateStatusIcon");
            const notes = shell.updateItem("updateReleaseNotes");
            const island = updateTestPopout && updateTestPopout.island;
            const chip = shell.updateItem(island ? "islandUpdate" : "updateTestIndicator");
            // The clock lives on a centred layer. The full bar starts at x = 0.
            const offset = island ? (updateTestBar.width - updateTestPopout.width) / 2 : 0;
            const rect = chip && chip.enabled && updateTestBar.entrance === 1 && (!island || island.settled)
                ? chip.mapToItem(null, chip.width / 2, chip.height / 2) : null;
            const review = shell.updateFind(updateTestAssistant ? updateTestAssistant.contentItem : null,
                "assistantReviewChange");
            const reviewRect = review ? review.mapToItem(null, review.width/2, review.height/2) : null;
            const content = updateTestWindow && updateTestWindow.visible ? updateTestWindow.contentItem : null;
            return JSON.stringify({loaded: Updates.statusLoaded && Updates.sourcesLoaded,
                busy: Updates.busy, reopenLoaded: Updates.reopenLoaded,
                indicator: Updates.showIndicator, hasUpdates: Updates.hasUpdates, upstream: (Updates.sources.upstream || {}).available,
                state: Updates.deployment.state, error: Updates.error, failure: Updates.requestFailure,
                page: Updates.page, sheet: Updates.sheet, tab: Software.view,
                record: !!shell.updateItem("updateRecord"), log: (shell.updateItem("updateLogText") || {}).text,
                ready: !!shell.updateItem("updateReadyStatus"), open: Updates.appOpen, window: !!content,
                actions: Updates.actions, scope: Updates.selectedScope, automatic: Updates.automatic,
                popout: Popouts.open, panel: Popouts.currentName,
                title: title ? {text: title.text, color: title.color.toString(), expected: "#f3f2ec",
                    dark: Theme.dark} : null,
                primary: primary ? {label: primary.text, enabled: primary.enabled, amber: primary.attention} : null,
                body: view ? view.current.body : null,
                icon: icon ? {glyph: icon.glyph, tone: icon.tone} : null,
                whatsNew: Updates.whatsNew ? Updates.whatsNew.version : null, announced: Updates.announced,
                assistantReply: Assistant.replyOpen,
                assistantReview: reviewRect ? {x: reviewRect.x, y: reviewRect.y} : null,
                notes: notes ? notes.text : null, back: !!shell.updateItem("updateBack"),
                close: !!shell.updateItem("softwareClose"),
                failureText: failure ? failure.text : null,
                newer: (shell.updateItem("updateNewerReleaseDetail") || {text: null}).text,
                trial: shell.updateItem("updateTrialNow") ? [shell.updateItem("updateTrialNow").text,
                    shell.updateItem("updateTrialBefore").text] : null,
                activity: activity ? activity.text : null, elapsed: elapsed ? elapsed.text : null,
                progress: progress ? progress.Accessible.description : null,
                islandStatus: (shell.updateItem("islandClock") || {}).activity,
                footer: !!shell.updateItem("updateFooter"),
                buildLog: !!shell.updateItem("updateBuildLog"),
                components: shell.updateCount(content, "updateComponent"),
                firmwareDevices: shell.updateCount(content, "updateFirmwareDevice"),
                firmwareRequests: shell.updateCount(content, "updateFirmwareRequest"),
                apps: shell.updateCount(content, "updateApp"),
                programs: shell.updateCount(content, "updatePackageChange"),
                packagesListed: shell.updateCount(content, "updateOtherPackage"),
                changeCount: (shell.updateItem("updateChangeCount") || {text: null}).text,
                rebuilt: (shell.updateItem("updateRebuilt") || {text: null}).text,
                details: !!shell.updateItem("updateChanges"),
                restartChip: !!shell.updateItem("updateRestartChip"),
                sourcesLabel: (shell.updateItem("updateSourcesLabel") || {text: null}).text,
                notice: (shell.updateItem("controlNoticeAction") || {label: null}).label,
                sessionPage: !!shell.updateItem("session-reboot"),
                sessionQuestion: !!shell.updateItem("sessionConfirm"),
                automaticToggle: !!shell.updateItem("updateAutomatic"),
                restartSuggested: !!shell.updateItem("updateRestartSuggested"),
                betaSwitch: !!shell.updateItem("updateBeta"),
                channel: Updates.channel,
                packages: (shell.updateItem("updatePackageSchedule") || {}).current,
                chip: rect ? {x: rect.x + offset, y: rect.y, style: Settings.barStyle} : null});
        }
    }
'''


class Session(welcome.Session):
    def copy_source(self):
        self.source.mkdir()
        for name in ('desktop', 'assets'):
            shutil.copytree(ROOT / name, self.source / name, ignore=shutil.ignore_patterns('__pycache__'))
        shutil.copyfile(ROOT / 'VERSION', self.source / 'VERSION')
        subprocess.run(['git', 'init', '-q', str(self.source)], check=True)
        shell = self.source / 'desktop/quickshell'
        entry = shell / 'shell.qml'
        text = entry.read_text().replace('    id: shell', '    id: shell\n' + IPC, 1)
        text = text.replace('Component.onCompleted: outputName = output ? output.name : ""',
            'Component.onCompleted: { outputName = output ? output.name : ""; shell.updateTestBar = barWindow; shell.updateTestPopout = updatePopup; }', 1)
        text = text.replace('            BarPopoutWindow {\n                bar: barWindow',
            '            BarPopoutWindow {\n                id: updatePopup\n                bar: barWindow', 1)
        assert text.count('    SoftwareWindow {}\n') == 1
        text = text.replace('    SoftwareWindow {}\n',
            '    SoftwareWindow { id: updateWindow; Component.onCompleted: shell.updateTestWindow = updateWindow }\n')
        text = text.replace('        id: assistantLoader\n',
            '        id: assistantLoader\n        onItemChanged: shell.updateTestAssistant = item\n', 1)
        entry.write_text(text)
        chip = shell / 'Bar/Modules/Updates.qml'
        chip.write_text(chip.read_text().replace('        id: chip', '        id: chip\n        objectName: "updateTestIndicator"', 1))

    def state(self):
        return self.json_call('update-test', 'state')

    def probe(self):
        return self.state()

    def write_json(self, path, value):
        # The shell can launch a status read during a fixture change.
        temp = path.with_suffix('.tmp')
        temp.write_text(json.dumps(value))
        temp.replace(path)

    def fixture(self, **values):
        path = self.runtime / 'fixture.json'
        value = json.loads(path.read_text()) if path.exists() else {}
        self.write_json(path, value | values)

    def status(self, **values):
        values.setdefault('automatic', {'prepare': False, 'apps': False, 'confirm': True, 'tools': True})
        values.setdefault('channel', {'selected': 'stable', 'declared': 'stable', 'override': False})
        self.write_json(self.runtime / 'status.json', {'installedIdentity':'installed-lock', **values})
        self.call('update-test', 'refresh')

    def trigger(self, name):
        self.call('update-test', 'trigger', name)

    def records(self, name):
        path = self.runtime / name
        return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

    def calls(self):
        return self.records('calls.jsonl')

    def units(self):
        return self.records('units.jsonl')

    def checks(self):
        return self.records('checks.jsonl')

    def toasts(self):
        return self.records('notify.jsonl')

    def icon(self):
        icon = self.state().get('icon') or {}
        return icon.get('glyph'), icon.get('tone')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--screenshots', type=Path)
    args = parser.parse_args()
    if args.screenshots:
        args.screenshots.mkdir(parents=True, exist_ok=True)
    process_guard()
    with tempfile.TemporaryDirectory(prefix='cxu-') as temporary:
        base = Path(temporary)
        imports = shell_native.imports(base)
        session = Session(base, imports)
        session.env.update(CYBEXOS_WELCOME='0', CYBEXOS_ASSISTANT='1')
        session.patch_settings(drawerOverview={'updates':True,'processes':False,'media':False})
        for name, body in (('cybex', FAKE), ('systemctl', SYSTEMCTL.replace('REAL', repr(shutil.which('systemctl')))),
                           ('cybexos-session-action', SESSION_ACTION), ('notify-send', NOTIFY_SEND)):
            (base/'bin'/name).write_text(body)
            (base/'bin'/name).chmod(0o700)
        sources = {'installedIdentity':'installed-lock', 'upstream':{'state':'available','available':'new-revision'},
                   'cybexos':{'state':'unpublished'}}
        session.fixture(sources=sources)
        session.status(state='idle')
        mouse = None
        shot = lambda name: args.screenshots and session.capture(args.screenshots, name)
        try:
            conf = base/'sway.conf'
            conf.write_text('output HEADLESS-1 mode 1440x900\nseat seat0 fallback true\n'
                            'for_window [title="Cybex OS Software"] floating enable, move position center\n')
            sway = base/'sway'
            shutil.copyfile(os.environ.get('CYBEXOS_SWAY_BINARY') or shutil.which('sway'), sway)
            sway.chmod(0o700)
            session.start([str(sway),'-c',str(conf)],'sway.log')
            sockets = session.wait(lambda:[p for p in session.runtime.glob('wayland-*') if p.is_socket()],'compositor')
            session.env['WAYLAND_DISPLAY']=sockets[0].name
            session.env['SWAYSOCK']=str(session.wait(lambda:next(session.runtime.glob('sway-ipc.*.sock'),None),'compositor IPC'))
            session.start_shell('qs-first.log')
            # Both the closed Island and the full bar open the app directly.
            mouse = pointer.VirtualPointer(session.env,1440,900)
            for style in ('island', 'hug'):
                if style == 'hug':
                    session.trigger('softwareClose')
                    session.wait(lambda: not session.state().get('window'), 'closed before changing style')
                    session.patch_settings(v=37, barStyle=style)
                # A bar that was just put in place still slides in: a click goes to where the icon has come to rest.
                seen = []

                def resting():
                    state = session.state()
                    item = state.get('chip') if state.get('loaded') else None
                    seen.append(item if item and item['style'] == style else None)
                    return seen[-1] if len(seen) > 2 and seen[-3] == seen[-2] == seen[-1] else None
                chip = session.wait(resting, f'available update indicator on {style}')
                assert session.state()['scope']=='upstream', session.state()
                mouse.move(chip['x'],chip['y'])
                mouse.button(True); mouse.button(False)
                session.wait(lambda:session.state().get('window') and session.state().get('page')=='available'
                    and session.state().get('primary'), f'Software Update from {style}')
                assert session.state()['tab']=='updates' and session.state()['footer'], session.state()
                assert session.state()['primary']['label']=='Prepare update', session.state()
                assert not session.state()['popout'], 'the indicator opens a window, not a panel'
                assert not session.calls() and not session.units(), (session.calls(), session.units())
                assert session.state()['error'] == '', session.state()
            for mode in ('dark', 'light', 'dark'):
                session.patch_settings(themeMode=mode)
                session.wait(lambda: (title := session.state().get('title'))
                    and title['dark'] == (mode == 'dark') and title['color'] == title['expected'],
                    mode + ' readable title')
                shot('software-update-available-' + mode + '.png')
            # Something new: the accent icon and button.
            assert session.icon()==('circle-arrow-up','accent') and not session.state()['primary']['amber'], session.state()

            # Checking: a still icon while the sources are checked; the bar moves.
            session.fixture(holdCheck=True)
            session.status(state='idle', installedIdentity='moved-lock')
            session.wait(lambda:session.state().get('page')=='checking','checking for updates')
            session.wait(lambda: (session.runtime / 'checking').exists(), 'checker waiting')
            assert session.icon()==('refresh','neutral'), session.state()
            shot('software-update-checking.png')
            session.fixture(holdCheck=False)
            (session.runtime / 'release-check').touch()
            session.status(state='idle')
            session.wait(lambda:session.state().get('page')=='available' and session.state().get('loaded'),'checked again')

            # The window's own close button; Control Center's Review then
            # closes the drawer and opens the same app.
            assert session.state()['close'], session.state()
            session.trigger('softwareClose')
            session.wait(lambda:not session.state().get('window') and not session.state().get('open'),
                'closed by its close button')
            mouse.move(100, 700)
            session.call('popouts','open','control')
            session.wait(lambda:session.state().get('panel')=='control','control center')
            session.wait(lambda:session.state().get('notice')=='Review','the update on the Control Center')
            session.trigger('controlNoticeAction')
            session.wait(lambda:session.state().get('window') and not session.state().get('popout'),
                'shared review from control center')
            assert not session.calls(), session.calls()

            # Click the real assistant card: it hands focus and the visible
            # surface to this exact staged review, without applying anything.
            for already_open in (False, True):
                session.status(state='ready', transaction='a'*32, reviewToken='b'*64,
                    scope='local', changeKind='configuration', changes='hello: 1 → 2',
                    packageChanges=[], highlights=HIGHLIGHTS)
                session.wait(lambda: session.state().get('state') == 'ready', 'assistant staged change')
                if not already_open:
                    session.call('updates', 'close')
                    session.wait(lambda: not session.state().get('window'), 'review initially closed')
                session.call('update-test', 'assistantReply')
                review = session.wait(lambda: session.state().get('assistantReview'), 'assistant review button')
                mouse.move(review['x'], review['y'])
                mouse.button(True); mouse.button(False)
                session.wait(lambda: session.state().get('window') and session.state().get('page') == 'ready'
                    and not session.state().get('assistantReply') and session.state().get('whatsNew') is None,
                    'assistant hands off to the staged review')
                assert not session.calls() and not session.units(), (session.calls(), session.units())
            session.call('assistant', 'hide')
            session.status(state='idle')
            session.wait(lambda: session.state().get('page') == 'available', 'restore available update')

            session.fixture(cancel=True)
            session.trigger('updatePrimary')
            session.wait(lambda:'cancelled' in session.state().get('failure',''),'authorization cancellation')
            time.sleep(2.2)
            assert 'cancelled' in (session.state()['failureText'] or ''), session.state()
            session.fixture(cancel=False,reject=True)
            session.trigger('updatePrimary')
            session.wait(lambda:'worker rejected' in session.state().get('failure',''),'worker failure')
            session.start_shell('qs-reloaded.log')
            session.wait(lambda:'worker rejected' in session.state().get('failure',''),'durable failure after shell restart')
            session.wait(lambda:session.state().get('window'),'open app restored after shell restart')
            session.call('updates','open')
            session.wait(lambda:'worker rejected' in (session.state().get('failureText') or ''),'durable failure in the app')

            # The computer went back from this very update before: preparing it
            # again would be refused, so the button allows it once more first.
            session.fixture(reject=False)
            blocked = {'state':'failed', 'transaction':'a'*32, 'changeKind':'update', 'scope':'upstream',
                'error':'This update was installed here before and the computer went back from it: The desktop check failed.',
                'wentBack':{'id':'e'*32, 'chosen':False, 'reason':'The desktop check failed'}}
            session.status(**blocked)
            session.wait(lambda:session.state().get('title',{}).get('text')=="This update didn't work last time", 'an update that went back')
            assert session.state()['primary']['label']=='Allow once more' and session.icon()==('alert-circle','warn'), session.state()
            shot('software-update-went-back.png')
            session.trigger('updatePrimary')
            session.wait(lambda:session.state().get('page')=='ready', 'prepared after allowing it')
            assert session.calls()[-2:]==[['retry-failed','e'*32],['stage','upstream']], session.calls()
            # The update never started: that says nothing about it, so trying again is enough.
            session.status(state='failed', transaction='a'*32, changeKind='update', scope='upstream', notStarted=True,
                error='cybexos-boot-trial failed (exit 1).')
            session.wait(lambda:session.state().get('title',{}).get('text')=="The update couldn't be installed", 'an update that never started')
            assert session.state()['primary']['label']=='Try again', session.state()
            shot('software-update-not-started.png')
            # A package from the person's own configuration, which no wait brings.
            session.status(state='failed', transaction='a'*32, changeKind='update', scope='upstream',
                personalBuilds=['ardia-0.2.52-nightly.7'], error='ardia-0.2.52-nightly.7 comes from your own NixOS configuration.')
            session.wait(lambda:session.state().get('title',{}).get('text')=='A package you added yourself blocks this update', 'a personal package')
            assert session.icon()==('alert-circle','warn') and 'ardia-0.2.52-nightly.7' in session.state()['body'], session.state()
            shot('software-update-personal-package.png')
            # A tested package set failed, so the updater tried the release's
            # own packages, and they wait too. The offer on screen was made
            # before that: only a new check knows, or Prepare loops.
            # Polls can miss the whole preparation or see it in progress.
            for state, transaction in [('idle', 'f'*32), ('building', 'b'*32)]:
                session.fixture(sources={**sources, 'upstream':{'state':'available','available':'tested-revision'}})
                session.status(state=state, **({'transaction':transaction} if state=='building' else {}))
                page = 'available' if state=='idle' else 'preparing'
                session.wait(lambda:session.state().get('page')==page and session.state().get('upstream')=='tested-revision',
                    'a tested package set')
                session.fixture(sources={**sources, 'upstream':{'state':'available','available':'release-revision'}})
                (session.runtime / 'status.json').write_text(json.dumps({'installedIdentity':'installed-lock', 'state':'failed',
                    'transaction':transaction, 'changeKind':'update', 'scope':'upstream', 'notPrebuilt':['opencode-2.2.5'],
                    'inputs':{'nixpkgs':{'rev':'release-revision'}}, 'automatic':{'prepare':False,'confirm':True}}))
                session.call('update-test', 'statusOnly')
                session.wait(lambda:session.state().get('state')=='failed' and session.state().get('loaded'), 'refused preparation')
                shot('software-update-refused-from-' + state + '.png')
                session.wait(lambda:session.state().get('page')=='current', 'the refusal compared with a new check')
                checks = session.checks()
                session.call('update-test', 'statusOnly')
                time.sleep(.4)
                assert session.checks()==checks, 'the same failure triggered another check'
            session.fixture(sources=sources)

            # A prebuilt refusal of newer NixOS packages alone needs nothing
            # from the person: up to date, with one quiet line and no
            # indicator, package names or red request error, also after a
            # restart. A changed revision is still new.
            held = {'state':'failed', 'transaction':'a'*32, 'changeKind':'update', 'scope':'upstream',
                'requestId':'d'*32, 'notPrebuilt':['opencode-2.2.5'],
                'inputs':{'nixpkgs':{'rev':'new-revision'}},
                'request':{'id':'d'*32, 'action':'stage', 'state':'failed', 'error':'Package not prebuilt'}}
            session.status(**held, automatic={'prepare':True, 'confirm':True})
            session.wait(lambda:session.state().get('page')=='current' and session.state().get('title',{}).get('text')=='Your system is up to date',
                'quiet package wait')
            state = session.state()
            assert not state['indicator'] and not state['failureText'], state
            # It says plainly that a newer update waits for its packages and
            # that nothing is needed from the person.
            assert 'opencode' not in state['body'] and 'A newer update is waiting for NixOS to finish building' in state['body'], state
            assert "you don't need to do anything" in state['body'], state
            assert session.icon()==('circle-check','ok'), state
            shot('software-update-packages-pending.png')
            session.start_shell('qs-waiting-reloaded.log')
            session.wait(lambda:session.state().get('window') and session.state().get('page')=='current'
                and not session.state().get('indicator'), 'quiet package wait after shell restart')
            # Held together with a Cybex OS release, the wait is explained.
            session.fixture(sources={**sources, 'cybexos':{'state':'available','available':'1.1.0','revision':'r'*40}})
            session.status(**{**held, 'scope':'both'}, automatic={'prepare':True, 'confirm':True})
            session.call('update-test','refresh')
            session.wait(lambda:session.state().get('page')=='waiting' and session.state().get('title',{}).get('text')=='Waiting for NixOS packages',
                'package wait with a release')
            state = session.state()
            assert 'opencode-2.2.5' in state['body'] and not state['failureText'], state
            assert state['primary']['label']=='Check again' and state['primary']['enabled'], state
            assert session.icon()==('clock','warn'), state
            shot('software-update-waiting.png')
            session.fixture(sources=sources)
            session.status(**held, automatic={'prepare':True, 'confirm':True})
            session.call('update-test','refresh')
            session.wait(lambda:session.state().get('page')=='current', 'quiet package wait again')
            session.fixture(sources={**sources, 'upstream':{'state':'available','available':'newer-revision'}})
            session.call('update-test','refresh')
            session.wait(lambda:session.state().get('page')=='available' and session.state().get('indicator'),
                'new revision after package hold')
            assert not session.state()['failureText'], session.state()
            session.trigger('updatePrimary')
            session.wait(lambda:session.state().get('page')=='ready','explicit check after package hold')
            assert session.calls()[-1]==['stage','upstream'], session.calls()
            # Reset the scripted request history for the remaining install-once assertions.
            (session.runtime/'calls.jsonl').write_text('')
            session.fixture(sources=sources)
            session.call('update-test','refresh')

            # Real QML presents concurrent compilation truthfully and retains
            # progress/log access after closing and reopening the window.
            session.patch_settings(barStyle='island', islandItems=[{'id':'updates','show':'needed'}])
            telemetry = {'schema':1, 'active':True, 'step':'building',
                'downloads':{'doneBytes':25000000,'expectedBytes':100000000,'active':1,'totalKnown':True},
                'builds':{'done':3,'expected':9,'active':1}, 'components':['window-manager']}
            session.status(state='building',transaction='a'*32,elapsedSeconds=294,progress=telemetry)
            session.wait(lambda:session.state().get('activity')=='Compiling window manager','compilation progress')
            assert session.state()['elapsed']=='Elapsed: 4:54', session.state()
            assert session.icon()==('download','accent'), session.state()
            assert session.state()['progress']=='In progress' and session.state()['buildLog'], session.state()
            session.call('updates','close')
            session.wait(lambda:not session.state().get('window'),'preparing app closed')
            session.wait(lambda:session.state().get('islandStatus')=='Compiling window manager',
                         'the Island keeps the current phase when the app closes')
            shot('island-update-closed.png')
            session.call('updates','open')
            session.wait(lambda:session.state().get('activity')=='Compiling window manager','preparing app reopened')
            telemetry['builds']['active'] = 0
            telemetry['components'] = []
            session.status(state='building',transaction='a'*32,elapsedSeconds=300,progress=telemetry)
            session.wait(lambda:session.state().get('progress')=='25%','measured download progress')
            session.wait(lambda:session.state().get('islandStatus')=='Downloading · 25%', 'measured Island download')
            session.patch_settings(islandItems=[{'id':'updates','show':'open'}])
            session.wait(lambda:session.state().get('islandStatus')=='', 'hide the phase when updates stay in the open island')
            session.patch_settings(islandItems=[{'id':'updates','show':'needed'}])
            session.wait(lambda:session.state().get('islandStatus')=='Downloading · 25%', 'restore the live phase')
            shot('software-update-progress.png')
            session.status(state='idle')
            session.wait(lambda:session.state().get('page')=='available','preparation fixture reset')

            # Preparing again for a newer release did not finish: the
            # prepared update stays installable and the card says why,
            # instead of a generic request failure.
            session.fixture(sources={**sources, 'cybexos':{'state':'available','available':'1.0.2','installed':'1.0.0'}})
            attempt = {'id':'d'*32,'state':'failed','action':'stage','error':'Release endpoint unreachable.',
                       'createdAt':time.time()}
            session.status(state='ready', transaction='a'*32, reviewToken='b'*64, scope='both', changeKind='update',
                           installedVersion='1.0.0', availableVersion='1.0.1', highlights=HIGHLIGHTS,
                           changes='hello: 1 → 2', request=attempt,
                           packageChanges=[{'name':'hello','kind':'updated','before':'1','after':'2'}],
                           replacement={'state':'failed','version':'1.0.2','scope':'both','requestId':'d'*32,
                                        'error':'Release endpoint unreachable.'})
            session.wait(lambda:session.state().get('page')=='ready' and session.state().get('newer'),'kept prepared update')
            state = session.state()
            assert state['newer'] == ('It could not be prepared: Release endpoint unreachable. '
                                      'You can install the update below now.'), state
            assert state['failure'] == '' and 'Release endpoint' not in state['error'], state
            assert state['primary'] == {'label':'Install update','enabled':True,'amber':False}, state
            # The heading names the update that installs, apart from the newer one.
            assert state['title']['text'] == 'Cybex OS 1.0.1' and state['ready'], state
            shot('software-update-kept-prepared.png')
            session.trigger('updatePrimary')
            session.wait(lambda:session.state()['sheet']=='install','review the prepared version')
            session.fixture(sources=sources)
            session.status(state='idle')
            session.wait(lambda:session.state().get('page')=='available' and not session.state()['sheet'],
                'a replaced deployment closes the review')
            session.trigger('updateSheetAccept')
            assert not any(call[0]=='apply' for call in session.calls()), session.calls()

            # Preparation shows the review people read first.
            session.fixture(reject=False)
            session.trigger('updatePrimary')
            session.wait(lambda:session.state().get('page')=='ready' and session.state().get('ready'),'prepared summary')
            state = session.state()
            assert state['primary']['label']=='Install update', state
            assert state['title']['text'] == 'NixOS packages', state
            assert session.calls()[-1]==['stage','upstream'], session.calls()
            assert not state['details'], 'technical details start collapsed'
            assert state['icon'] is None, 'the review of what changes has no status icon'
            # Everything that changes is on the page: kernel, firmware, Firefox,
            # hello and twenty libraries. NixOS itself is no package.
            assert (state['components'], state['apps'], state['programs'], state['packagesListed']) == (3, 1, 1, 12), state
            assert state['changeCount'] == '24 packages change', state
            assert state['rebuilt'].startswith('7 packages are rebuilt at the same version'), state
            shot('software-update-ready.png')
            session.trigger('updateAllPackages')
            session.wait(lambda:session.state()['packagesListed']==20,'every other package')
            session.trigger('updateAllPackages')
            session.wait(lambda:session.state()['packagesListed']==12,'the short list again')
            # An update without a new version of any package says so.
            ready = json.loads((session.runtime/'status.json').read_text())
            session.status(**{**ready, 'highlights':SYSTEM_FILES, 'restartRequired':False})
            session.wait(lambda:session.state().get('changeCount')=='No package gets a new version','an update without new versions')
            state = session.state()
            assert (state['components'], state['programs'], state['packagesListed'], state['rebuilt']) == (1, 0, 0, None), state
            shot('software-update-system-files.png')
            session.status(**ready)
            session.wait(lambda:session.state().get('changeCount')=='24 packages change','the prepared update again')
            session.trigger('updatePrimary')
            session.wait(lambda:session.state()['sheet']=='install' and session.state().get('components')==6 and session.state()['apps']==2,'readable review')
            assert session.calls()[-1]==['stage','upstream'], session.calls()
            shot('software-update-review.png')
            session.trigger('updateSheetAccept')
            session.trigger('updateSheetAccept')
            session.wait(lambda:session.state().get('page')=='restart','reviewed installation')
            session.wait(lambda:session.state().get('islandStatus')=='Restart required', 'restart in the Island')
            assert sum(call[0]=='apply' for call in session.calls())==1, session.calls()
            assert session.calls()[-1]==['apply','a'*32,'b'*64], session.calls()
            assert session.state()['primary']['label']=='Restart now', session.state()
            assert not session.state()['indicator']
            assert session.icon()==('power','warn') and session.state()['primary']['amber'], session.state()
            # Activation restarts the shell with its changed user unit. The app
            # reopens in the replacement shell and follows the update to its result.
            session.status(state='activating',transaction='a'*32,phase='Activating under supervision')
            session.wait(lambda:session.state().get('page')=='installing','installing')
            assert session.icon()==('settings','accent'), session.state()
            # Installing names its stage, as preparing does.
            assert session.state()['activity']=='Installing the new version and checking it…', session.state()
            shot('software-update-installing.png')
            session.start_shell('qs-activation.log')
            session.wait(lambda:session.state().get('window') and session.state().get('page')=='installing',
                'app reopened during activation')
            session.status(state='awaiting-boot',transaction='a'*32)
            session.wait(lambda:session.state().get('page')=='restart','result after the shell restart')
            assert session.state()['primary']=={'label':'Restart now','enabled':True,'amber':True}, session.state()
            shot('software-update-restart.png')
            session.trigger('updatePrimary')
            session.wait(lambda:session.state()['sheet']=='restart','restart confirmation')
            assert not session.records('session.jsonl')
            session.trigger('updateSheetAccept')
            session.wait(lambda:session.records('session.jsonl')==[['reboot']],'restart requested through the session action')

            # Control Center offers the same restart as its one primary
            # action, which opens its session page; Restart there asks first.
            # Counted from here: the window's request above can land twice
            # under this harness, which is not what this part checks.
            time.sleep(2)
            restarts = len(session.records('session.jsonl'))
            session.call('popouts','open','control')
            session.wait(lambda:session.state().get('panel')=='control' and session.state().get('notice')=='Restart…',
                'the Control Center offers the staged restart as its one action')
            session.trigger('controlNoticeAction')
            session.wait(lambda:session.state().get('sessionPage'),'the session page')
            session.trigger('session-reboot')
            session.wait(lambda:session.state().get('sessionQuestion'),'Restart asks first')
            time.sleep(1)
            assert len(session.records('session.jsonl'))==restarts, ('asking must not restart', session.records('session.jsonl'))
            session.trigger('sessionCancel')
            session.wait(lambda:not session.state().get('sessionQuestion'),'cancelled question')
            assert session.state()['popout'], 'cancelling keeps the Control Center open'
            session.trigger('session-reboot')
            session.wait(lambda:session.state().get('sessionQuestion'),'Restart asks again')
            session.trigger('sessionConfirm')
            session.wait(lambda:session.records('session.jsonl')[restarts:]==[['reboot']] and not session.state().get('popout'),
                'confirmed restart through the same session action')

            # After the restart the signed-in desktop confirms automatically.
            session.status(state='awaiting-login',transaction='a'*32)
            session.wait(lambda:session.state().get('page')=='finishing','automatic confirmation')
            assert session.icon()==('settings','accent'), session.state()
            session.wait(lambda:['--no-ask-password','start','--no-block','cybexos-update-confirm.service'] in session.units(),
                'confirmation unit started', timeout=40)
            failed = {'id':'d'*32,'action':'confirm','state':'failed','error':'Hyprland health failed'}
            session.status(state='awaiting-login',transaction='a'*32,request=failed)
            session.wait(lambda:session.state().get('page')=='confirm','failed confirmation asks')
            assert session.state()['primary']['label']=='Keep this version', session.state()
            assert session.icon()==('alert-triangle','warn') and session.state()['primary']['amber'], session.state()
            shot('software-update-confirm.png')
            session.trigger('updatePrimary')
            session.wait(lambda:session.state().get('state')=='done','manual confirmation')
            assert session.calls()[-1]==['confirm'], session.calls()
            assert session.units().count(['--no-ask-password','start','--no-block','cybexos-update-confirm.service'])==1
            session.status(state='awaiting-login', automatic={'prepare':False,'confirm':False},
                **release('1.0.0-beta.20', '1.0.0-beta.21', 'a'*32))
            session.wait(lambda:session.state().get('page')=='confirm','manual confirmation policy')
            assert session.icon()==('help-circle','accent') and not session.state()['primary']['amber'], session.state()
            # The decision names both versions, as its buttons do.
            assert session.state()['trial']==['Cybex OS 1.0.0-beta.21','Cybex OS 1.0.0-beta.20'], session.state()
            shot('software-update-confirm-ask.png')
            # A kept change without a new Cybex OS version reports itself with
            # the plain completion toast.
            assert [toast for toast in session.toasts() if toast[-1]=='Everything passed its checks after the restart.'
                and not any(arg.startswith('--action=') for arg in toast)], session.toasts()

            # Kept with the app open: the up-to-date page names the release and
            # offers What's New. No toast.
            current = {'upstream':{'state':'current'},'cybexos':{'state':'current'}}
            session.fixture(sources=current)
            toasts = len(session.toasts())
            kept = release('1.0.0-beta.20', '1.0.0-beta.21', 'e'*32)
            session.status(state='awaiting-login', automatic={'prepare':False,'confirm':False}, **kept)
            session.wait(lambda:session.state().get('page')=='confirm' and not session.state().get('hasUpdates'),
                'asked to keep the release')
            session.trigger('updatePrimary')
            session.wait(lambda:session.state().get('page')=='current'
                and (session.state().get('title') or {}).get('text')=="You're on Cybex OS 1.0.0-beta.21", 'kept release')
            state = session.state()
            assert state['primary']=={'label':"What's new",'enabled':True,'amber':False}, state
            assert session.icon()==('circle-check','ok'), state
            assert len(session.toasts())==toasts, ('an open app shows the kept release, not a toast', session.toasts()[toasts:])
            record = session.home/'.local/state/cybexos/software-update.json'
            assert json.loads(record.read_text())=={'schema':1,'announced':'1.0.0-beta.21'}, record.read_text()
            shot('software-update-kept.png')

            # What's New: the release notes and important changes, in the app.
            session.trigger('updatePrimary')
            session.wait(lambda:session.state().get('whatsNew')=='1.0.0-beta.21' and session.state().get('components')==3,
                "What's New")
            state = session.state()
            assert state['title']['text']=="What's new in Cybex OS 1.0.0-beta.21" and state['back'] and state['close'], state
            assert session.icon()==('sparkles','accent') and 'Status icons' in state['notes'], state
            assert 'https://example.com/notes' in state['notes'], state
            assert 'never-fetched' not in state['notes'], 'release notes never load images'
            shot('software-update-whats-new.png')
            session.trigger('updateBack')
            session.wait(lambda:not session.state().get('whatsNew') and session.state().get('page')=='current',
                "back from What's New")
            assert session.state()['primary']['label']=="What's new", session.state()

            # Kept while the app is closed: one plain toast, whose action opens
            # What's New. The release is never announced again.
            session.call('updates','close')
            session.wait(lambda:not session.state().get('window'),'closed app')
            later = release('1.0.0-beta.21', '1.0.0-beta.22', 'f'*32)
            session.status(state='awaiting-login', **later)
            session.wait(lambda:session.state().get('state')=='awaiting-login','trial boot of the next release')
            session.status(state='done', **later)
            ready = ['--app-name=Software','--icon=cybexos',"--action=default=What's New",
                "--action=whats-new=What's New",'Cybex OS 1.0.0-beta.22 is ready',"See what's new."]
            session.wait(lambda:ready in session.toasts(),'one toast for the kept release')
            assert session.toasts()[toasts:]==[ready], session.toasts()[toasts:]
            assert not session.state()['window'], 'the toast does not open the app by itself'
            (session.runtime/'notify-answer').write_text('whats-new\n')
            session.wait(lambda:session.state().get('window') and session.state().get('whatsNew')=='1.0.0-beta.22'
                and session.state().get('components')==3, "the toast's action opens What's New")
            session.start_shell('qs-announced.log')
            session.wait(lambda:session.state().get('loaded') and session.state().get('announced')=='1.0.0-beta.22'
                and session.state().get('page')=='current', 'announcement remembered across a shell restart')
            time.sleep(0.3)
            assert session.toasts()[toasts:]==[ready], session.toasts()[toasts:]

            # Up to date: the automatic download choice is a machine policy.
            session.fixture(sources={'upstream':{'state':'current'},'cybexos':{'state':'current'}})
            done = dict(state='done',changeKind='update',scope='upstream',transaction='a'*32,
                installedVersion='1.0.0-beta.22',availableVersion='1.0.0-beta.22',notes='')
            session.status(**done)
            session.wait(lambda:session.state().get('page')=='current' and not session.state().get('hasUpdates')
                and (session.state().get('title') or {}).get('text')=='Your system is up to date','up to date')
            assert not session.state()['indicator'] and not session.state()['automaticToggle'], session.state()
            assert session.state()['primary'] is None, 'NixOS packages alone have no What\'s New'
            assert session.icon()==('circle-check','ok'), session.state()
            assert not session.state()['restartSuggested'], session.state()

            # An update that needed no restart suggests one, without blocking
            # anything and without taking the primary.
            session.status(**done, restartRecommended={'bootId':'this-boot'})
            session.wait(lambda:session.state().get('restartSuggested'),'restart suggested')
            state = session.state()
            assert 'Restart when convenient so open apps use the new version.' in state['body'], state
            assert state['page']=='current' and state['primary'] is None and not state['indicator'], state
            shot('software-update-restart-suggested.png')
            session.status(**done, packages='daily')
            session.wait(lambda:not session.state().get('restartSuggested'),'suggestion gone after a boot')
            shot('software-update-current.png')
            session.trigger('updateHistory')
            session.wait(lambda:session.state()['record'], 'update history')
            session.trigger('updateRecord')
            session.wait(lambda:'Finished preparing' in session.state().get('log',''), 'build log for the selected update')
            session.trigger('updateSheetClose')
            session.trigger('updateSettings')
            session.wait(lambda:session.state()['automaticToggle'] and session.state().get('packages')=='daily',
                'automatic updates and package schedule in settings')
            session.call('update-test','schedule','weekly')
            session.wait(lambda:session.state().get('packages')=='weekly', 'weekly package updates chosen')
            assert session.calls()[-1]==['packages','weekly'], session.calls()
            session.call('update-test','toggle','updateAutomatic','true')
            session.wait(lambda:session.state().get('automatic',{}).get('prepare') is True,'automatic downloads chosen')
            assert session.calls()[-1]==['automatic','prepare','on'], session.calls()
            session.call('update-test','toggle','updateAutomaticApps','true')
            session.wait(lambda:session.state().get('automatic',{}).get('apps') is True,'automatic app installs chosen')
            assert session.calls()[-1]==['automatic','apps','on'], session.calls()
            # Claude Code and Codex are this account's own choice, on unless turned off.
            session.call('update-test','toggle','updateAutomaticTools','false')
            session.wait(lambda:session.state().get('automatic',{}).get('tools') is False,'automatic tool updates turned off')
            assert session.calls()[-1]==['automatic','tools','off'], session.calls()
            session.call('update-test','toggle','updateAutomaticTools','true')
            session.wait(lambda:session.state().get('automatic',{}).get('tools') is True,'automatic tool updates chosen')
            shot('software-update-settings.png')
            session.trigger('updateSheetClose')
            # The release channel is chosen in Settings only; this page offers no
            # switch and names no channel, except to explain a wait after leaving beta.
            assert session.state()['channel']=='stable' and not session.state()['betaSwitch'], session.state()
            session.call('update-test','channel','beta')
            session.wait(lambda:session.state().get('channel')=='beta', 'beta releases chosen')
            assert session.calls()[-1]==['channel','beta'], session.calls()
            state = session.state()
            assert not state['betaSwitch'] and 'beta' not in state['body'], state
            # Back on stable, ahead of its newest release: neutral, no update offered.
            session.fixture(sources={'upstream':{'state':'current'},
                                     'cybexos':{'state':'ahead','installed':'1.0.19','available':'1.0.17','channel':'stable'}})
            session.call('update-test','channel','stable')
            session.wait(lambda:session.state().get('channel')=='stable'
                and 'Cybex OS 1.0.19 is newer than the newest stable release.' in (session.state().get('body') or ''),
                'ahead of the stable channel')
            assert session.calls()[-1]==['channel','stable'], session.calls()
            state = session.state()
            assert state['page']=='current' and not state['indicator'] and not state['hasUpdates'] and not state['error'], state
            assert not state['betaSwitch'], state
            shot('software-update-ahead.png')
            # Background work waits for the session to settle; checking now is
            # the person's explicit go-ahead.
            session.fixture(sources=sources)
            session.call('update-test','refresh')
            session.wait(lambda:session.state().get('hasUpdates'),'update found')
            time.sleep(0.3)
            assert ['--no-ask-password','start','--no-block','cybexos-update-auto.service'] not in session.units()
            session.status(state='done',changeKind='update',automatic={'prepare':True,'confirm':True})
            session.wait(lambda:session.state().get('page')=='available','available again')
            # The desktop's own checks reuse GitHub's recent answers; one
            # someone asks for asks GitHub again.
            assert session.checks() and all(flags == ['--cached'] for flags in session.checks()), session.checks()
            session.call('updates','check')
            session.wait(lambda:session.checks()[-1:] == [[]], 'a fresh check when asked for')
            session.wait(lambda:['--no-ask-password','start','--no-block','cybexos-update-auto.service'] in session.units(),
                'background preparation requested')
            for _ in range(3):
                before_checks = len(session.checks())
                session.call('update-test', 'refresh')
                session.wait(lambda: len(session.checks()) > before_checks and not session.state().get('busy'),
                             'repeated refresh completed')
            time.sleep(0.2)
            assert session.units().count(['--no-ask-password','start','--no-block','cybexos-update-auto.service'])==1, session.units()
            # Nothing outside the page points at NixOS packages alone until
            # preparing them shows that they change something here.
            quiet = {'installedIdentity':'installed-lock','changeKind':'update','scope':'upstream','automatic':{'prepare':True,'confirm':True}}
            for values in ({'state':'done','updatedAt':100}, {'state':'building','updatedAt':110}, {'state':'done','updatedAt':120}):
                session.write_json(session.runtime/'status.json', {**quiet, **values})
                session.wait(lambda:session.state().get('state')==values['state'] and session.state().get('hasUpdates'),
                             'unproven packages: '+values['state'])
                assert not session.state()['indicator'] and not session.state().get('islandStatus'), session.state()
            # These change nothing. The worker was done between two polls.
            session.fixture(sources={**sources,'upstream':{'state':'current','unchanged':'new-revision'}})
            session.write_json(session.runtime/'status.json', {**quiet, 'state':'done','updatedAt':200})
            session.wait(lambda:session.state().get('page')=='current' and not session.state().get('hasUpdates'),'packages that change nothing')
            shot('software-update-nothing-new.png')
            # One that couldn't be prepared needs the person.
            session.fixture(sources=sources)
            session.status(state='failed',changeKind='update',scope='upstream',error='No space left',automatic={'prepare':True,'confirm':True})
            session.wait(lambda:session.state().get('indicator'),'a failed preparation is pointed at')
            session.status(state='done',changeKind='update',automatic={'prepare':True,'confirm':True})
            session.wait(lambda:session.state().get('state')=='done','the last result again')

            session.fixture(sources={'upstream':{'state':'unreachable','error':'offline'},'cybexos':{'state':'unavailable'}})
            session.call('update-test','refresh')
            session.wait(lambda:session.state().get('page')=='problem' and 'offline' in session.state().get('error',''),'discovery error')
            assert not session.state()['indicator']
            assert session.state()['title']['text']=="Couldn't check for updates", session.state()
            assert session.icon()==('alert-circle','warn'), session.state()
            session.status(state='recovery-failed',transaction='a'*32,error='Recovery interrupted')
            session.wait(lambda:session.state().get('state')=='recovery-failed','recovery action')
            assert session.state()['primary']['label']=='Try restoring again', session.state()
            assert session.icon()==('alert-circle','error') and session.state()['primary']['amber'], session.state()
            # The restored machine has its original identity. Even when the
            # switch was missed between polls, discard the previous offer.
            session.fixture(sources={'upstream':{'state':'current'}, 'cybexos':{'state':'current'},
                                     'apps':{'state':'available','available':'codex=0.177.3'}})
            session.call('update-test', 'refresh')
            session.wait(lambda:session.state().get('hasUpdates'), 'app update before rollback')
            session.fixture(sources={'upstream':{'state':'current'}, 'cybexos':{'state':'current'},
                                     'apps':{'state':'rolled-back','available':''}})
            (session.runtime / 'status.json').write_text(json.dumps({
                'state':'rolled-back','transaction':'a'*32,'installedIdentity':'installed-lock',
                'error':'Desktop check failed','automatic':{'prepare':False,'confirm':True}}))
            session.call('update-test', 'statusOnly')
            session.wait(lambda:session.state().get('state')=='rolled-back','rolled back')
            assert session.state()['primary']['label']=='OK', session.state()
            assert session.icon()==('arrow-back-up','warn') and session.state()['primary']['amber'], session.state()
            shot('software-update-rolled-back.png')
            session.trigger('updatePrimary')
            session.wait(lambda:session.state().get('state')=='idle','dismissed')
            assert session.calls()[-1]==['discard','a'*32], session.calls()
            session.wait(lambda:(session.state().get('title') or {}).get('text')=='App update paused'
                         and not session.state().get('indicator'), 'rolled-back apps stay paused')
            # An interrupted or outdated preparation waits for the person.
            for name in ('stale', 'interrupted'):
                session.status(state=name, transaction='a'*32)
                session.wait(lambda:session.state().get('state')==name and session.state().get('primary'), name)
                assert session.icon()==('alert-triangle','warn') and session.state()['primary']['amber'], session.state()
            shot('software-update-interrupted.png')
            # An app-only update with unchanged boot hides the restart badge,
            # names App updates in Technical details, and re-checks on its own
            # when in-place activation finishes instead of keeping stale apps.
            app_sources = {'installedIdentity':'apps-before', 'upstream':{'state':'current'}, 'cybexos':{'state':'current'},
                'apps':{'state':'available','available':'folio=0.8.7',
                        'updates':[{'name':'folio','title':'Files','installed':'0.8.6','available':'0.8.7'}]}}
            session.fixture(sources=app_sources)
            app_highlights = {'schema':1,'components':[],
                'apps':[{'name':'folio','title':'Files','icon':'folder','kind':'updated','before':'0.8.6','after':'0.8.7'}],
                'tools':[],'background':0,'sizeChange':0}
            session.status(state='ready', transaction='a'*32, reviewToken='b'*64, scope='apps', changeKind='update',
                           installedIdentity='apps-before', restartRequired=False, highlights=app_highlights,
                           changes='folio: 0.8.6 -> 0.8.7',
                           packageChanges=[{'name':'folio','kind':'updated','before':'0.8.6','after':'0.8.7'}])
            session.wait(lambda:session.state().get('page')=='ready' and session.state().get('loaded'),
                'app-only ready review')
            state = session.state()
            assert not state['restartChip'], ('app-only update needs no restart badge', state)
            session.trigger('updateDetailsToggle')
            session.wait(lambda:session.state().get('sourcesLabel')=='Sources: App updates',
                'Technical details names App updates')
            session.trigger('updateDiscard')
            session.wait(lambda:session.state()['sheet']=='discard','discard asks first')
            previous = session.calls()
            session.trigger('updateSheetClose')
            session.wait(lambda:not session.state()['sheet'],'declined discard')
            assert session.state()['page']=='ready' and session.calls()==previous, session.state()
            session.status(state='activating', transaction='a'*32, scope='apps', changeKind='update',
                           installedIdentity='apps-before', phase='Activating under supervision')
            session.wait(lambda:session.state().get('page')=='installing','app update activating')
            # Activation finishes in-place: update status ONLY (no manual check)
            # and verify Software Update re-checks and settles on up to date.
            session.fixture(sources={'installedIdentity':'apps-after', 'upstream':{'state':'current'},
                'cybexos':{'state':'current'}, 'apps':{'state':'current','available':'','updates':[]}})
            (session.runtime / 'status.json').write_text(json.dumps({
                'installedIdentity':'apps-after', 'state':'done', 'transaction':'a'*32, 'scope':'apps',
                'changeKind':'update', 'restartRecommended':{'bootId':'this-boot'},
                'automatic':{'prepare':False,'confirm':True},
                'channel':{'selected':'stable','declared':'stable','override':False}}))
            session.call('update-test', 'statusOnly')
            session.wait(lambda:session.state().get('page')=='current' and session.state().get('loaded')
                and not session.state().get('hasUpdates') and not session.state().get('indicator'),
                'in-place app update re-checks and shows up to date')
            session.fixture(sources=sources)
            session.status(state='unavailable', available=False)
            session.wait(lambda:session.state().get('page')=='unavailable','updates after installation')
            assert session.icon()==('info-circle','neutral'), session.state()
            shot('software-update-unavailable.png')

            # Firmware uses the same review/install flow, including when the
            # Nix sources are current. Device actions stay inside the app.
            device = {'id':'bios', 'name':'System Firmware', 'vendor':'Example',
                'from':'1', 'to':'2', 'needsReboot':True, 'affectsFde':True}
            firmware = {'state':'available', 'devices':[device]}
            session.fixture(sources={'upstream':{'state':'current'},'cybexos':{'state':'current'},
                'firmware':firmware}, firmware=firmware)
            session.status(state='idle')
            session.wait(lambda:session.state().get('page')=='available' and session.state().get('scope')=='firmware',
                'firmware-only update discovered')
            session.trigger('updatePrimary')
            session.wait(lambda:session.state().get('page')=='ready' and session.state().get('firmwareDevices')==1,
                'firmware in the regular review')
            assert session.state()['primary']['label']=='Install update', session.state()
            assert session.calls()[-1]==['stage','firmware'], session.calls()
            session.trigger('updatePrimary')
            session.wait(lambda:session.state()['sheet']=='install','confirm firmware installation')
            session.trigger('updateSheetAccept')
            session.wait(lambda:session.state().get('page')=='restart','firmware uses ordinary install')
            session.status(state='firmware',firmware={**firmware, 'state':'installing', 'current':'bios',
                'percent':42, 'requests':[{'id':'bios','kind':'immediate','message':'Reconnect the device.'}]})
            session.wait(lambda:session.state().get('page')=='installing' and session.state().get('firmwareRequests')==1
                and session.state().get('progress')=='42%', 'firmware progress and instructions inside the app')
            assert session.icon()==('settings','accent'), session.state()
            session.wait(lambda:session.state().get('islandStatus')=='Installing… 42%', 'measured firmware in the Island')
            session.start_shell('qs-firmware.log')
            session.wait(lambda:session.state().get('window') and session.state().get('firmwareRequests')==1,
                'firmware instructions survive shell restart')
            session.status(state='done',firmware={**firmware,'state':'done','needsReboot':True, 'needsShutdown':True})
            session.wait(lambda:session.state().get('page')=='restart' and session.state().get('primary',{}).get('label')=='Shut down now',
                'firmware full shutdown requirement')
            session.wait(lambda:session.state().get('islandStatus')=='Shutdown required', 'shutdown in the Island')
            assert not session.state()['indicator'], session.state()
            assert session.icon()==('power','warn') and session.state()['primary']['amber'], session.state()

            # Closing the app forgets it: neither a later shell restart nor
            # another session's marker reopens it.
            marker = session.runtime/'cybexos-software-update-open'
            assert marker.read_text().strip(), 'the open app is remembered for this session'
            session.call('updates','close')
            session.wait(lambda:not session.state().get('window'),'closed app')
            assert marker.read_text()=='', repr(marker.read_text())
            session.start_shell('qs-closed.log')
            session.wait(lambda: session.state().get('reopenLoaded') and session.state().get('loaded'),
                         'closed app state settled')
            time.sleep(0.2)
            assert not session.state()['open'], session.state()
            marker.write_text('another-session\n')
            session.start_shell('qs-other-session.log')
            session.wait(lambda: session.state().get('reopenLoaded') and session.state().get('loaded'),
                         'other session state settled')
            time.sleep(0.2)
            assert not session.state()['open'], session.state()
            for log in session.logs:
                if log.name.startswith('qs-'):
                    errors=[line for line in log.read_text(errors='replace').splitlines() if welcome.ERRORS.search(line)]
                    assert not errors, '\n'.join(errors)
            print('PASS: menubar and Control Center open the app, authorization cancellation, durable worker errors, '
                  'shell restart, durable package waits without duplicate indicators, newer-candidate discovery, '
                  'readable review, install once, reopening after the activation restart, restart '
                  '(also from Control Center, confirmed in its session row), '
                  'automatic and manual confirmation, a still status icon in the page\'s tone on every status page, '
                  'a kept release and What\'s New, one toast whose action opens What\'s New and is never repeated, '
                  'NixOS packages alone just up to date, '
                  'automatic download policy and single background request, discovery error, recovery, dismissal '
                  'firmware-only review, graphical device progress, instructions and shutdown requirement, '
                  'and no reopening once closed or in another session')
        except BaseException:
            for log in session.logs:
                if log.exists(): print(log.name, log.read_text(errors='replace')[-16000:])
            raise
        finally:
            if mouse: mouse.close()
            session.stop()
            for pid in welcome.own_processes(session.runtime):
                try: os.kill(pid,15)
                except ProcessLookupError: pass
            time.sleep(.2)
            process_guard(session.runtime)
            assert not welcome.own_processes(session.runtime)


if __name__=='__main__':
    main()
