"""The installer screen's state service, driven over its real Unix socket.

A scripted stand-in for `cybexos-install --json-ui` records every request, so
these tests check what the daemon sends to the one disk-writing worker: the
reviewed plan, the token-bound install request, and nothing else.
"""
import asyncio
import fcntl
import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import shutil
import signal
import sys
import tempfile
import unittest
from unittest.mock import AsyncMock, Mock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'lifecycle'))
loader = importlib.machinery.SourceFileLoader('cybexos_installerd', str(ROOT / 'installer/cybexos-installerd'))
spec = importlib.util.spec_from_loader(loader.name, loader)
daemon = importlib.util.module_from_spec(spec)
loader.exec_module(daemon)

PASSWORD = 'correct horse battery'
# The tests' worker writes to no disk, so most of them replace this.
RELEASED = daemon.disk_released

WORKER = r'''#!PYTHON
import json, os, sys
if '--arch-availability' in sys.argv:
    print(open(os.environ['FAKE_ARCH']).read()); sys.exit()
log = open(os.environ['FAKE_WORKER_LOG'], 'a')
def emit(**values):
    print(json.dumps(values), flush=True)
def ready():
    emit(event='ready', release='TEST', unreleased=False, hardware={'nvidia': False},
         disks=[{'path': '/dev/vda', 'serial': 'QA-DISK', 'model': 'QA Disk', 'size': 80 * 1024**3,
                 'available': True, 'reason': '', 'filesystems': ['ext4']},
                {'path': '/dev/sda', 'serial': 'USB', 'model': 'Stick', 'size': 8 * 1024**3,
                 'available': False, 'reason': 'Too small', 'filesystems': []}])
emit(event='network', message='Internet connection ready.')
ready()
reviews = 0
token = ''
for line in sys.stdin:
    request = json.loads(line)
    log.write(json.dumps(request) + '\n'); log.flush()
    action = request.get('action')
    if action == 'review':
        reviews += 1
        token = 'token-%d' % reviews
        emit(event='review', plan=request['plan'], token=token)
    elif action == 'rescan':
        ready()
    elif action == 'install':
        if request.get('token') != token or request.get('confirmed') is not True:
            emit(event='error', message='unconfirmed'); break
        if os.path.exists(os.environ['FAKE_WORKER_FAILURE'] + '.early'):
            break  # It took the request and died before it said a word.
        emit(event='started')
        emit(event='disk-writing', id='own')
        failure = os.environ['FAKE_WORKER_FAILURE']
        if os.path.exists(failure):
            emit(event='stage', stage=4, total=6, message='Stage 4')
            emit(event='progress', done=2, total=5, name='firefox-161.0')
            text = open(failure).read()
            os.unlink(failure)
            print(text, flush=True)
            break
        for stage in range(1, 7):
            emit(event='stage', stage=stage, total=6, message='Stage %d' % stage)
        emit(event='complete', username='ada', encrypted=True, hostname='ada-cybexos')
        break
    elif action == 'cancel':
        emit(event='cancelled'); break
'''


def zoneinfo(directory):
    root = Path(directory)
    (root / 'Europe').mkdir(parents=True)
    for name in ('Europe/Amsterdam', 'Europe/Kyiv', 'UTC'):
        (root / name).write_bytes(b'TZif')
    (root / 'iso3166.tab').write_text('# comment\nNL\tNetherlands\nUA\tUkraine\n')
    (root / 'zone.tab').write_text('# comment\nNL\t+5222+00454\tEurope/Amsterdam\nUA\t+5026+03031\tEurope/Kyiv\tmost of Ukraine\n'
                                   'XX\t+0000+00000\tAtlantis/Lost\n')
    (root / 'tzdata.zi').write_text('# version 2026c\nL Europe/Kyiv Europe/Kiev\nL Europe/Kyiv Etc/Ignored\n')
    return root


class TimezoneTableTests(unittest.TestCase):
    def test_zone_tab_countries_aliases_and_canonical_names(self):
        with tempfile.TemporaryDirectory() as directory:
            table = daemon.timezone_table(zoneinfo(directory))
        self.assertEqual([zone[0] for zone in table['zones']], ['Europe/Amsterdam', 'Europe/Kyiv'],
                         'zones without TZif data are not offered')
        self.assertEqual(table['zones'][0][1:4], ['NL', 52.37, 4.9])
        self.assertEqual(table['countries']['NL'], 'Netherlands')
        self.assertEqual(table['aliases'], {'Europe/Kiev': 'Europe/Kyiv'})
        self.assertEqual(table['tzdata'], '2026c')
        self.assertEqual(daemon.canonical_zone('Europe/Kiev', table), 'Europe/Kyiv')
        self.assertEqual(daemon.canonical_zone('UTC', table), 'UTC')
        self.assertEqual(daemon.canonical_zone('Etc/GMT+5', table), 'Etc/GMT+5')
        self.assertIsNone(daemon.canonical_zone('Etc/GMT+15', table))
        self.assertIsNone(daemon.canonical_zone('Mars/Olympus', table))

    def test_names_mirror_the_worker(self):
        reserved = {'root', 'nixos', 'messagebus'}
        self.assertEqual(daemon.username_problem('ada', reserved), '')
        for name in ('Ada', '1ada', 'ada.l', '', 'a' * 32):
            self.assertIn('lowercase', daemon.username_problem(name, reserved))
        self.assertIn('reserved', daemon.username_problem('messagebus', reserved))
        self.assertEqual(daemon.hostname_for('ada'), 'ada-cybexos')
        self.assertEqual(daemon.hostname_for('a' * 31), 'a' * 23 + '-cybexos')
        self.assertEqual(daemon.full_name_problem('José García'), '')
        self.assertNotEqual(daemon.full_name_problem('a:b'), '')
        self.assertIn('hyphen', daemon.hostname_problem('ada-', reserved))
        self.assertEqual(daemon.hostname_problem('ada-pc', reserved), '')

class DaemonTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.root = Path(tempfile.mkdtemp(prefix='nid-'))
        self.addCleanup(shutil.rmtree, self.root, True)
        etc, run, binary = self.root / 'etc', self.root / 'run', self.root / 'bin'
        for directory in (etc, run, binary):
            directory.mkdir()
        (etc / 'installer').write_text('fresh-install-only\n')
        (etc / 'installer-defaults.json').write_text(json.dumps({key: True for key in daemon.FEATURES}))
        (etc / 'installer-layout.json').write_text(json.dumps({'minimumDiskGiB': 64, 'espGiB': 16}))
        (etc / 'installer-reserved-names.json').write_text(json.dumps(['messagebus', 'nobody']))
        (etc / 'installer-region.json').write_text(json.dumps({'timezone': 'UTC', 'locale': 'en_US.UTF-8', 'desktopKeyboard': 'us'}))
        (etc / 'release.json').write_text(json.dumps({'version': '1.0.0-test'}))
        worker = binary / 'cybexos-install'
        worker.write_text(WORKER.replace('PYTHON', sys.executable))
        worker.chmod(0o755)
        self.log = self.root / 'worker.log'
        self.commands = []

        async def quiet(command):
            self.commands.append(command)

        fixtures = [
            patch.object(daemon, 'ETC', etc), patch.object(daemon, 'RUNTIME', run),
            patch.object(daemon, 'INSTALLER_LOCK', run / 'installer.lock'), patch.object(daemon, 'WRITTEN', run / 'installer.written'),
            patch.object(daemon, 'MOUNTS', run / 'mountinfo'), patch.object(daemon, 'POWER_SUPPLIES', run / 'power'),
            patch.object(daemon, 'disk_released', return_value=True),
            patch.object(daemon, 'SOCKET', run / 'control.sock'), patch.object(daemon, 'KEYBOARD_ENV', run / 'keyboard.env'),
            patch.object(daemon, 'geoip_zone', return_value='Europe/Amsterdam'),
            patch.object(daemon, 'run_quiet', side_effect=quiet),
            patch.object(daemon, 'graphics_names', return_value=['QA GPU']),
            patch.object(daemon, 'detect', return_value={'nvidia': False}),
            patch.dict(os.environ, {'PATH': f'{binary}{os.pathsep}{os.environ.get("PATH", "")}',
                                    'FAKE_WORKER_LOG': str(self.log), 'FAKE_WORKER_FAILURE': str(self.root / 'failure.json'),
                                    'FAKE_ARCH': str(self.root / 'arch.json'), 'TZDIR': str(zoneinfo(self.root / 'zoneinfo')),
                                    'CYBEXOS_INSTALLER_GROUP': 'nonexistent-group'}),
        ]
        for fixture in fixtures:
            fixture.start()
            self.addCleanup(fixture.stop)
        self.service = daemon.Daemon([], network_helper='')
        self.stop = asyncio.Event()
        self.task = asyncio.create_task(self.service.serve())
        for _ in range(100):
            if (run / 'control.sock').exists():
                break
            await asyncio.sleep(0.02)
        self.reader, self.writer = await asyncio.open_unix_connection(str(run / 'control.sock'), limit=daemon.MAX_LINE)
        self.received = []

    async def asyncTearDown(self):
        self.writer.close()
        await self.service.shutdown(self.stop)
        self.task.cancel()
        try:
            await self.task
        except (asyncio.CancelledError, Exception):
            pass

    async def send(self, **request):
        self.writer.write((json.dumps(request) + '\n').encode())
        await self.writer.drain()

    async def until(self, predicate, timeout=10):
        async def wait():
            while True:
                line = await self.reader.readline()
                self.assertTrue(line, 'the daemon closed the connection')
                self.received.append(line.decode())
                message = json.loads(line)
                if predicate(message):
                    return message
        return await asyncio.wait_for(wait(), timeout)

    async def test_an_external_disk_says_so_and_is_never_chosen_ahead(self):
        for tran, path, bus in (('usb', '/dev/sda', 'USB'), ('sata', '/dev/sda', 'SATA'), ('nvme', '/dev/nvme0n1', 'NVMe'),
                                (None, '/dev/sda', 'Disk'), (None, '/dev/vda', 'Virtual')):
            self.assertEqual(self.service.disk_view({'path': path, 'tran': tran})['bus'], bus)
        for tran, chosen in (('usb', ''), ('sata', '/dev/sda')):
            self.service.draft['disk'] = ''
            disk = {'path': '/dev/sda', 'model': 'T7', 'size': 10**12, 'available': True, 'reason': '', 'tran': tran}
            self.service.handle_event({'event': 'ready', 'hardware': {'nvidia': False}, 'disks': [disk]})
            self.assertEqual(self.service.draft['disk'], chosen, 'an external disk can be a backup')

    async def confirm(self):
        """Confirm the review that is shown, as the screen does."""
        await self.send(action='install', review=self.service.snapshot().get('reviewId'))

    def requests(self):
        return [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []

    async def setup_phase(self):
        static = await self.until(lambda m: m['type'] == 'static')
        self.assertEqual(static['version'], '1.0.0')
        self.assertIn('messagebus', static['reserved'])
        state = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'setup' and m['draft']['timezone'] == 'Europe/Amsterdam')
        # Review and install wait for a connection; without a helper none is reported.
        self.service.state['network']['connected'] = True
        return state

    async def test_hello_counts_the_screen_without_sending_the_static_message_again(self):
        await self.setup_phase()
        await self.send(action='hello', client='screen')
        state = await self.until(lambda m: m['type'] == 'state' and m['screens'] == 1)
        self.assertEqual(state['phase'], 'setup')
        # Another client, as automation, sees the attached screen.
        reader, writer = await asyncio.open_unix_connection(str(self.root / 'run/control.sock'), limit=daemon.MAX_LINE)
        try:
            first = [json.loads(await reader.readline()) for _ in range(2)]
            self.assertEqual([m['type'] for m in first], ['static', 'state'])
            self.assertEqual(first[1]['screens'], 1)
        finally:
            writer.close()
        # Saying hello again, or as another client, sends one snapshot and no static message.
        await self.send(action='hello', client='screen')
        await self.send(action='hello')
        await self.until(lambda m: m['type'] == 'state')
        await self.send(action='draft', values={'username': 'ada'})
        await self.until(lambda m: m['type'] == 'state' and m['draft']['username'] == 'ada')
        received = [json.loads(line)['type'] for line in self.received]
        self.assertEqual(received.count('static'), 1, received)

    async def test_completed_install_accepts_one_power_request_and_blocks_new_disk_actions(self):
        await self.setup_phase()
        self.service.handle_event({'event': 'complete', 'username': 'ada', 'encrypted': True})
        with patch.object(daemon, 'request_power', new_callable=AsyncMock) as power:
            await self.send(action='power', kind='reboot')
            pending = await self.until(lambda m: m['type'] == 'state' and m['power']['busy'])
            self.assertEqual(pending['power'], {'busy': True, 'kind': 'reboot', 'error': ''})
            await self.send(action='power', kind='poweroff')
            await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
            await self.confirm()
            await self.send(action='hello')
            state = await self.until(lambda m: m['type'] == 'state' and m['power']['busy'])
            self.assertEqual(state['phase'], 'complete')
            power.assert_awaited_once_with('reboot')
        self.assertEqual(self.requests(), [])

    async def test_power_failure_survives_reconnect_and_can_be_retried(self):
        await self.setup_phase()
        self.service.handle_event({'event': 'complete', 'username': 'ada', 'encrypted': True})
        with patch.object(daemon, 'request_power', new_callable=AsyncMock,
                          side_effect=daemon.Failure('Firmware setup is not supported.')) as power:
            await self.send(action='power', kind='firmware')
            failed = await self.until(lambda m: m['type'] == 'state' and m['power']['error'])
            self.assertEqual(failed['phase'], 'complete')
            self.assertFalse(failed['power']['busy'])
            await self.send(action='hello', client='screen')
            state = await self.until(lambda m: m['type'] == 'state' and m['power']['error'])
            self.assertEqual(state['power']['error'], 'Firmware setup is not supported.')
            power.side_effect = None
            await self.send(action='power', kind='reboot')
            await self.until(lambda m: m['type'] == 'state' and m['power']['busy'] and not m['power']['error'])
            await self.send(action='hello')
            await self.until(lambda m: m['type'] == 'state' and m['power']['busy'])
            self.assertEqual(power.await_args_list[-1].args, ('reboot',))

    async def test_power_actions_are_refused_while_installing(self):
        await self.setup_phase()
        self.service.handle_event({'event': 'started'})
        with patch.object(daemon, 'request_power', new_callable=AsyncMock) as power:
            for kind in ('reboot', 'poweroff', 'firmware'):
                await self.send(action='power', kind=kind)
                refused = await self.until(lambda m: m['type'] == 'state' and m['power']['error'])
                self.assertEqual(refused['phase'], 'installing')
                self.assertFalse(refused['power']['busy'])
                self.assertIn('Installation is in progress', refused['power']['error'])
            power.assert_not_called()

    async def test_a_detached_installer_blocks_power_until_its_lock_is_released(self):
        await self.setup_phase()
        with daemon.INSTALLER_LOCK.open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            self.service.handle_event({'event': 'error', 'message': 'Another installer is running. Return to its window or wait for it to finish'})
            with patch.object(daemon, 'request_power', new_callable=AsyncMock) as power:
                for kind in ('reboot', 'poweroff', 'firmware'):
                    await self.send(action='power', kind=kind)
                    state = await self.until(lambda m: m['type'] == 'state' and (m['power']['busy'] or m['power']['error']))
                    self.assertFalse(state['power']['busy'])
                    self.assertIn('Installation is in progress', state['power']['error'])
                power.assert_not_called()
        with patch.object(daemon, 'request_power', new_callable=AsyncMock) as power:
            await self.send(action='power', kind='reboot')
            await self.until(lambda m: m['type'] == 'state' and m['power']['busy'])
            power.assert_awaited_once_with('reboot')

    async def test_restart_checks_the_installer_lock_before_the_new_worker_reports(self):
        await self.setup_phase()
        with daemon.INSTALLER_LOCK.open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            restarted = daemon.Daemon([], network_helper='')
            with patch.object(daemon, 'request_power', new_callable=AsyncMock) as power:
                await restarted.handle_request(self.writer, {'action': 'power', 'kind': 'poweroff'})
                power.assert_not_called()
                self.assertFalse(restarted.state['power']['busy'])
                self.assertIn('Installation is in progress', restarted.state['power']['error'])

    async def test_wifi_connect_waits_for_background_poll_and_errors_survive_polling(self):
        await self.setup_phase()
        if self.service.network_task:
            await self.service.network_task
        entered, release = asyncio.Event(), asyncio.Event()
        commands = []

        async def network(command, request):
            commands.append((command, dict(request) if request else None))
            if len(commands) == 1:
                entered.set()
                await release.wait()

        with patch.object(self.service, 'run_network', side_effect=network):
            self.service.network('snapshot', None)
            await entered.wait()
            await self.send(action='network-connect', network={'ssid': 'Home', 'password': PASSWORD})
            await self.send(action='draft', values={'username': 'responsive'})
            await self.until(lambda m: m['type'] == 'state' and m['draft']['username'] == 'responsive')
            self.assertEqual(len(commands), 1)
            release.set()
            await self.service.network_task
        self.assertEqual([c[0] for c in commands], ['snapshot', 'wifi', 'snapshot'])
        self.assertEqual(commands[1][1], {'ssid': 'Home', 'password': PASSWORD})
        self.assertNotIn(PASSWORD, ''.join(self.received))

    async def test_network_cancellation_kills_and_reaps_helper(self):
        await self.setup_phase()
        if self.service.network_task:
            await self.service.network_task
        pidfile = self.root / 'network.pid'
        helper = self.root / 'network.py'
        helper.write_text(f'import os, pathlib, time\npathlib.Path({str(pidfile)!r}).write_text(str(os.getpid()))\ntime.sleep(60)\n')
        self.service.network_helper = str(helper)
        task = asyncio.create_task(self.service.run_network('snapshot', None))
        try:
            for _ in range(100):
                if pidfile.exists():
                    break
                await asyncio.sleep(.01)
            self.assertTrue(pidfile.exists())
        finally:
            task.cancel()
            with self.assertRaises(asyncio.CancelledError):
                await task
        with self.assertRaises(ProcessLookupError):
            os.kill(int(pidfile.read_text()), 0)

    async def test_a_missing_network_is_told_from_a_medium_problem_and_only_it_retries_by_itself(self):
        state = await self.setup_phase()
        self.assertIsNone(state['preflight'])
        service, connected = self.service, {'success': True, 'devices': [
            {'type': 'ethernet', 'interface': 'enp1', 'connected': True, 'stateCode': 100}]}
        helper = self.root / 'network.py'
        helper.write_text(f'print({json.dumps(json.dumps(connected))})\n')
        if service.network_task:
            await service.network_task
        service.network_helper = str(helper)
        for kind, given, phase, requests in (('medium', None, 'preflight', []), ('medium', 'medium', 'preflight', []),
                                             ('network', 'network', 'loading', [{'action': 'retry'}])):
            with self.subTest(kind=kind, given=given), patch.object(service, 'worker_send') as sent:
                service.handle_event({'event': 'preflight-error', 'message': 'Stopped.', **({'kind': given} if given else {})})
                self.assertEqual(service.snapshot()['preflight'], {'kind': kind})
                await service.run_network('snapshot', None)
                self.assertEqual(service.state['phase'], phase)
                self.assertEqual([call.args[0] for call in sent.call_args_list], requests)
        self.assertIsNone(service.snapshot()['preflight'])

    async def test_disk_parts_and_the_kept_network_reach_the_screen(self):
        state = await self.setup_phase()
        self.assertEqual([disk['parts'] for disk in state['disks']], [[], []], 'a worker without parts lists none')
        self.assertIs(state['draft']['keepNetwork'], True)
        part = {'label': 'Windows', 'kind': 'ntfs', 'size': 5}
        view = self.service.disk_view({'path': '/dev/vda', 'parts': [part, 'odd', *[{'size': 1}] * 20]})
        self.assertEqual(view['parts'][:2], [part, {'label': '', 'kind': '', 'size': 1}])
        self.assertEqual(len(view['parts']), 12)
        await self.send(action='draft', values={'keepNetwork': False})
        await self.until(lambda m: m['type'] == 'state' and m['draft']['keepNetwork'] is False)
        self.assertIs(daemon.Daemon([], network_helper='').draft['keepNetwork'], False)

    async def test_package_progress_is_real_monotonic_and_calm(self):
        state = await self.setup_phase()
        self.assertIsNone(state['progress'])
        service = self.service
        service.handle_event({'event': 'started'})
        for value in ({'done': 3, 'total': 2}, {'done': -1, 'total': 2}, {'done': 0, 'total': 0}, {'done': True, 'total': 2}, {}):
            service.handle_event({'event': 'progress', **value})
            self.assertIsNone(service.state['progress'])
        await asyncio.sleep(0)
        with patch.object(service, 'flush', wraps=service.flush) as flush:
            for done in range(100):
                service.handle_event({'event': 'progress', 'done': done, 'total': 200, 'name': f'package-{done}'})
            state = await self.until(lambda m: m['type'] == 'state' and m['progress'])
            self.assertEqual(state['progress'], {'done': 99, 'total': 200, 'name': 'package-99'})
            self.assertEqual(flush.call_count, 1, 'a burst becomes one snapshot')
        service.handle_event({'event': 'progress', 'done': 5, 'total': 90, 'name': 'x' * 99})
        self.assertEqual(service.state['progress'], {'done': 99, 'total': 200, 'name': 'x' * 64})
        service.handle_event({'event': 'error', 'message': 'Stopped.'})
        self.assertEqual(service.state['progress']['done'], 99, 'a failure keeps the last count')
        await self.send(action='start-over')
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'setup' and m['progress'] is None)

    async def fail_installing(self, **event):
        """Install, and let the worker fail with this event (or just stop)."""
        (self.root / 'failure.json').write_text(json.dumps({'event': 'error', **event}) if event else 'Killed')
        await self.send(action='draft', values={'username': 'ada', 'screen': 'software'})
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and not m['reviewPending'])
        await self.confirm()
        return await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'error')

    async def test_a_failure_names_its_kind_and_try_again_ends_in_a_new_review(self):
        state = await self.setup_phase()
        self.assertIsNone(state['failure'])
        state = await self.fail_installing(code='download', message='nixos-install failed (exit 1).')
        self.assertEqual({key: state['failure'][key] for key in ('code', 'retry', 'stage')},
                         {'code': 'download', 'retry': True, 'stage': 4})
        self.assertEqual(state['failure']['elapsed'], state['elapsed'])
        self.assertEqual(state['error'], 'nixos-install failed (exit 1).')
        self.assertEqual(state['progress'], {'done': 2, 'total': 5, 'name': 'firefox-161.0'})
        first = [r for r in self.requests() if r['action'] == 'review'][-1]['plan']
        self.received.clear()
        await self.send(action='try-again')
        state = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and not m['reviewPending'])
        self.assertTrue(state['diskTouched'], 'the first attempt erased the disk')
        self.assertEqual((state['failure'], state['progress'], state['error']), (None, None, ''))
        self.assertNotIn('setup', {json.loads(line).get('phase') for line in self.received}, 'no step in between')
        self.assertEqual([r['action'] for r in self.requests()], ['review', 'install', 'review'], 'nothing installs by itself')
        self.assertEqual(self.requests()[-1]['plan'], first)
        # The person confirms once more, with the password they typed before.
        await self.confirm()
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'complete')
        self.assertEqual(self.requests()[-1]['secrets'], {'password': PASSWORD})
        self.assertEqual(self.service.password, '', 'a completed installation needs no password')
        self.assertNotIn(PASSWORD, ''.join(self.received) + (self.root / 'run/draft.json').read_text())

    async def test_a_finished_worker_never_speaks_for_the_next_one(self):
        # On a slow computer the old worker's last lines and its exit are read
        # while the next one is still being started.
        await self.setup_phase()
        create = asyncio.create_subprocess_exec

        async def slowly(*args, **options):
            await asyncio.sleep(1)
            return await create(*args, **options)
        starting = patch.object(asyncio, 'create_subprocess_exec', slowly)
        starting.start()
        self.addCleanup(starting.stop)

        def slow():
            stdout = self.service.worker.stdout
            readline = stdout.readline

            async def late():
                line = await readline()
                await asyncio.sleep(0.3)
                return line
            stdout.readline = late
        slow()
        await self.fail_installing(code='download', message='Stopped.')
        await self.send(action='try-again')
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and not m['reviewPending'])
        slow()
        self.service.handle_event({'event': 'error', 'message': 'Stopped.'})
        await self.send(action='start-over')
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'setup')

    async def test_a_worker_that_just_stops_leaves_a_disk_nobody_knows_and_only_a_restart_helps(self):
        await self.setup_phase()
        state = await self.fail_installing()
        self.assertEqual((state['failure']['code'], state['failure']['retry']), ('interrupted', False))
        self.assertEqual((state['diskTouched'], state['restartRequired']), (True, True))
        self.assertEqual(self.service.password, '')
        worker = self.service.worker
        for action in ('start-over', 'try-again', 'text-installer'):
            await self.service.handle_request(self.writer, {'action': action})
        self.assertIs(self.service.worker, worker, 'a new worker started on a disk that is still in use')
        self.assertFalse([command for command in self.commands if 'cybexos-installer-text-switch.service' in command])
        with patch.object(daemon, 'request_power', new_callable=AsyncMock) as power:
            await self.send(action='power', kind='reboot')
            await self.until(lambda m: m['type'] == 'state' and m['power']['busy'])
            power.assert_awaited_once_with('reboot')

    async def test_a_failure_that_leaves_the_disk_in_use_needs_a_restart(self):
        await self.setup_phase()
        daemon.disk_released.return_value = False
        state = await self.fail_installing(code='build', message='nixos-install failed (exit 1).')
        self.assertEqual((state['failure']['code'], state['failure']['retry'], state['restartRequired']), ('build', False, True))
        daemon.disk_released.assert_called_with('/dev/vda')
        self.assertEqual(self.service.password, '')

    async def test_a_second_try_never_reviews_another_disk_by_itself(self):
        await self.setup_phase()
        await self.fail_installing(code='download', message='Stopped.')
        with patch.object(self.service, 'handle_event', wraps=self.service.handle_event) as handled:
            def changed(value):
                if value['event'] == 'ready':
                    value['disks'][0]['serial'] = 'ANOTHER-DISK'
                return Daemon.handle_event(self.service, value)
            Daemon = daemon.Daemon
            handled.side_effect = changed
            await self.send(action='try-again')
            state = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'setup')
        self.assertIn('no longer available', state['error'])
        self.assertEqual((state['draft']['screen'], state['draft']['disk']), ('disk', ''))
        self.assertEqual(self.service.password, '')
        self.assertEqual([r['action'] for r in self.requests()], ['review', 'install'])

    async def test_starting_over_never_says_the_disk_is_untouched_again(self):
        await self.setup_phase()
        await self.fail_installing(code='disk', message='Stopped.')
        await self.send(action='start-over')
        state = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'setup')
        self.assertTrue(state['diskTouched'])
        self.service.handle_event({'event': 'error', 'message': 'The worker stopped before it wrote.'})
        self.assertEqual((self.service.state['diskTouched'], self.service.state['restartRequired']), (True, False))

    async def reviewed(self, **draft):
        await self.setup_phase()
        await self.send(action='draft', values={'username': 'ada', 'screen': 'software', **draft})
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
        return await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and not m['reviewPending'])

    async def test_a_disk_that_changed_is_chosen_and_reviewed_again(self):
        await self.reviewed()
        service = self.service
        # A new review finds another disk, or other partitions, than the screen showed.
        with patch.object(service, 'worker_send'):
            service.change_draft({'encrypted': False})
            service.handle_event({'event': 'validation-error', 'message': 'Changed.', 'diskChanged': True})
        state = service.snapshot()
        self.assertEqual((state['phase'], state['draft']['screen'], state['draft']['disk'], state['disks'], state['diskChanged']),
                         ('setup', 'disk', '', [], True))
        self.assertIn('Search again', state['error'])
        self.assertEqual((service.password, service.token, service.reviewed, service.review_pending), ('', '', None, False))
        # Reading the disks again doesn't choose the only one ahead this time.
        await self.send(action='rescan')
        scanning = await self.until(lambda m: m['type'] == 'state' and m['scanning'])
        self.assertEqual((scanning['disks'], scanning['error']), ([], ''))
        found = await self.until(lambda m: m['type'] == 'state' and not m['scanning'] and m['disks'])
        self.assertEqual((found['draft']['disk'], found['diskChanged']), ('', False))
        await self.send(action='draft', values={'disk': '/dev/sda'})  # Not one that can be used.
        await self.send(action='draft', values={'disk': '/dev/vda'})
        await self.until(lambda m: m['type'] == 'state' and m['draft']['disk'] == '/dev/vda')

    async def test_the_last_look_before_starting_can_still_refuse_the_disk(self):
        await self.reviewed()
        service = self.service
        with patch.object(service, 'worker_send') as sent:
            await self.confirm()
            await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'installing')
            self.assertEqual(sent.call_args.args[0]['action'], 'install')
        service.handle_event({'event': 'validation-error', 'message': 'Changed.', 'diskChanged': True})
        self.assertEqual((service.state['phase'], service.draft['screen'], service.password), ('setup', 'disk', ''))
        self.assertFalse(service.state['diskTouched'])
        # Once it has started, no late answer goes back to the choices.
        service.update(phase='installing')
        service.handle_event({'event': 'started'})
        service.handle_event({'event': 'validation-error', 'message': 'late', 'diskChanged': True})
        self.assertEqual(service.state['phase'], 'installing')

    async def test_a_choice_stands_only_for_the_disk_it_was_made_for(self):
        await self.setup_phase()
        service = self.service
        disk = lambda serial, path='/dev/sda', tran='sata': {'path': path, 'serial': serial, 'size': 10**12, 'available': True, 'tran': tran}
        ready = lambda *disks: service.handle_event({'event': 'ready', 'hardware': {'nvidia': False}, 'disks': list(disks)})
        ready(disk('ONE'), disk('TWO', '/dev/sdb'))
        self.assertEqual(service.draft['disk'], '')
        service.change_draft({'disk': '/dev/sda', 'screen': 'software'})
        ready(disk('ONE'), disk('TWO', '/dev/sdb'))
        self.assertEqual((service.draft['disk'], service.draft['screen']), ('/dev/sda', 'software'), 'the same disk stays chosen')
        # The kernel gave the names the other way round.
        ready(disk('TWO'), disk('ONE', '/dev/sdb'))
        self.assertEqual((service.draft['disk'], service.draft['screen']), ('', 'disk'))
        # The same goes for a restarted service, which only has the saved draft.
        for serial, chosen in (('TWO', '/dev/sda'), ('ONE', '')):
            service.change_draft({'disk': '/dev/sda'})
            service.flush()
            restarted = daemon.Daemon([], network_helper='')
            restarted.region_attempted = True
            restarted.handle_event({'event': 'ready', 'hardware': {'nvidia': False}, 'disks': [disk(serial), disk('THREE', '/dev/sdb')]})
            self.assertEqual(restarted.draft['disk'], chosen)
            restarted.pending_push.cancel()

    async def test_nothing_is_reviewed_or_installed_from_an_unclear_submission(self):
        await self.reviewed()
        service = self.service
        # A second submission while a review is shown or on its way: nobody knows which password counts.
        await self.send(action='review', password=PASSWORD + '2', confirm=PASSWORD + '2')
        state = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'setup')
        self.assertEqual((state['error'], service.password), ('Type your password again to continue.', ''))
        with patch.object(service, 'worker_send') as sent:
            for _ in range(2):
                await service.handle_request(self.writer, {'action': 'review', 'password': PASSWORD, 'confirm': PASSWORD})
            self.assertEqual((sent.call_count, service.password, service.review_pending), (1, '', False))
            # Back, or a choice changed on another screen, takes a review back that is still on its way.
            for request in ({'action': 'back'}, {'action': 'draft', 'values': {'encrypted': False}}):
                await service.handle_request(self.writer, {'action': 'review', 'password': PASSWORD, 'confirm': PASSWORD})
                self.assertTrue(service.review_pending)
                await service.handle_request(self.writer, request)
                self.assertEqual((service.review_pending, service.password, service.state['phase']), (False, '', 'setup'))
        self.assertFalse([r for r in self.requests() if r['action'] == 'install'])

    async def test_one_confirmation_installs_exactly_the_reviewed_plan_or_nothing(self):
        await self.reviewed()
        service = self.service
        with patch.object(service, 'worker_send') as sent:
            service.draft['timezone'] = 'UTC'  # Behind the review's back.
            await service.handle_request(self.writer, {'action': 'install', 'review': service.snapshot().get('reviewId')})
            sent.assert_not_called()
        self.assertEqual((service.state['phase'], service.state['error'], service.password, service.token),
                         ('setup', 'Type your password again to continue.', '', ''))
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and not m['reviewPending'])
        # A handoff that fails keeps neither the confirmation nor the password.
        with patch.object(service.worker.stdin, 'write', side_effect=RuntimeError('closed')):
            await service.handle_request(self.writer, {'action': 'install', 'review': service.snapshot().get('reviewId')})
        self.assertEqual((service.state['phase'], service.password, service.token), ('setup', '', ''))
        self.assertIn('not running', service.state['error'])
        self.assertFalse(service.state['diskTouched'])
        self.assertFalse([r for r in self.requests() if r['action'] == 'install'])

    async def test_a_request_is_echoed_so_the_screen_can_tell_its_answer(self):
        await self.setup_phase()
        await self.send(action='review', password='short', confirm='short', reviewRequest=7)
        state = await self.until(lambda m: m['type'] == 'state' and m['reviewRequest'] == 7)
        self.assertTrue(state['error'], 'a refusal is an answer too')
        for number in ('8', True, 0, -1, 2**63, None):
            await self.send(action='review', password='short', confirm='short', reviewRequest=number)
        await self.send(action='draft', values={'username': 'ada'}, reviewRequest=9)
        await self.until(lambda m: m['type'] == 'state' and m['reviewRequest'] == 9)
        self.assertEqual({json.loads(line).get('reviewRequest') for line in self.received} - {None}, {0, 7, 9})

    async def test_passwords_the_new_system_could_not_use_whole_are_refused(self):
        await self.setup_phase()
        await self.send(action='draft', values={'username': 'ada'})
        await self.send(action='review', password='é' * 129, confirm='é' * 129)
        await self.until(lambda m: m['type'] == 'state' and 'shorter password' in m['error'])
        await self.send(action='review', password='é' * 128, confirm='é' * 128)
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and not m['error'])
        self.assertNotIn('é', ''.join(self.received))

    async def test_a_named_step_stands_until_the_next_stage(self):
        await self.setup_phase()
        service = self.service
        service.handle_event({'event': 'started'})
        for value, step in (({'event': 'stage', 'stage': 4, 'message': 'Building'}, ''),
                            ({'event': 'activity', 'message': 'Setting up the boot loader…', 'step': True}, 'Setting up the boot loader…'),
                            ({'event': 'activity', 'message': 'Building and downloading packages'}, 'Setting up the boot loader…'),
                            ({'event': 'stage', 'stage': 5, 'message': 'Account'}, '')):
            service.handle_event(value)
            self.assertEqual((service.state['step'], service.state['message']), (step, value['message']))

    async def test_network_boot_and_battery_are_said_only_when_certain(self):
        await self.setup_phase()
        mounts, supplies = daemon.MOUNTS, daemon.POWER_SUPPLIES
        self.assertFalse(daemon.network_boot(), 'no answer is not a yes')
        for line, network in (('30 1 43:0 / /iso ro - iso9660 /dev/nbd0 ro', True), ('30 1 8:16 / /iso ro - iso9660 /dev/sdb ro', False),
                              ('30 1 43:0 / /mnt ro - ext4 /dev/nbd0 ro', False)):
            mounts.write_text('22 1 0:20 / /proc rw - proc proc rw\n' + line + '\n')
            self.assertIs(daemon.network_boot(), network, line)

        def supply(name, **facts):
            shutil.rmtree(supplies, True)
            (supplies / name).mkdir(parents=True)
            for key, value in facts.items():
                (supplies / name / key).write_text(value + '\n')
        self.assertFalse(daemon.on_battery())
        for name, facts, battery in (('BAT0', {'type': 'Battery', 'present': '1', 'status': 'Discharging'}, True),
                                     ('BAT0', {'type': 'Battery', 'present': '1', 'status': 'Charging'}, False),
                                     ('BAT1', {'type': 'Battery', 'present': '0', 'status': 'Discharging'}, False),
                                     ('hidpp_battery_0', {'type': 'Battery', 'scope': 'Device', 'status': 'Discharging'}, False),
                                     ('hidpp_battery_0', {'type': 'Battery', 'status': 'Discharging'}, False),
                                     ('macsmc-battery', {'type': 'Battery', 'scope': 'System', 'status': 'Discharging'}, True),
                                     ('AC', {'type': 'Mains', 'online': '0'}, False)):
            supply(name, **facts)
            self.assertIs(daemon.on_battery(), battery, (name, facts))
        supply('BAT0', type='Battery', status='Discharging')
        self.assertFalse(self.service.snapshot()['onBattery'], 'choosing a language needs no charger')
        self.service.update(phase='review')
        self.assertTrue(self.service.snapshot()['onBattery'])
        supply('BAT0', type='Battery', status='Charging')
        self.assertFalse(self.service.snapshot()['onBattery'])

    async def test_another_installation_is_waited_for_and_its_own_record_says_how_it_ended(self):
        await self.setup_phase()
        endings = [
            ({'disk': '/dev/vda', 'outcome': 'complete', 'username': 'ada', 'hostname': 'ada-pc', 'encrypted': True},
             {'phase': 'complete', 'result': {'username': 'ada', 'hostname': 'ada-pc', 'encrypted': True}, 'restartRequired': False}),
            ({'disk': '/dev/vda', 'outcome': 'failed', 'code': 'download', 'message': 'curl failed'},
             {'phase': 'error', 'error': 'curl failed', 'restartRequired': False}),
            ({'disk': '/dev/vda', 'outcome': 'writing'},
             {'phase': 'error', 'error': 'The installation ended. Its result is unknown.', 'restartRequired': True}),
            ('damaged', {'phase': 'error', 'error': 'The installation ended. Its result is unknown.', 'restartRequired': True})]
        for record, ending in endings:
            with self.subTest(record=record):
                daemon.WRITTEN.unlink(missing_ok=True)
                service = daemon.Daemon([], network_helper='')
                with daemon.INSTALLER_LOCK.open('a') as lock:
                    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    service.other_installer = True
                    await service.start_worker()
                    self.assertIsNone(service.worker, 'no second worker beside a running installation')
                    waiting = service.snapshot()
                    self.assertEqual((waiting['phase'], waiting['failure']['code'], waiting['failure']['retry']), ('error', 'other-installer', False))
                    self.assertIsNone(waiting['diskTouched'], 'nobody can say that the disk is untouched')
                    await service.handle_request(self.writer, {'action': 'start-over'})
                    self.assertEqual(service.state['failure']['code'], 'other-installer')
                daemon.WRITTEN.write_text(record if isinstance(record, str) else json.dumps(record))
                self.assertIs(daemon.installer_busy(), False)
                await service.begin()
                state = service.snapshot()
                self.assertEqual({key: state[key] for key in ending}, ending)
                self.assertTrue(state['diskTouched'])
                service.pending_push.cancel()
        # It ended before it wrote anything: this screen simply goes on.
        daemon.WRITTEN.unlink()
        service = daemon.Daemon([], network_helper='')
        service.other_installer = True
        with patch.object(service, 'start_worker', new_callable=AsyncMock) as started:
            await service.begin()
            started.assert_awaited_once_with()
        self.assertFalse(service.other_installer)

    def test_a_disk_is_released_only_when_nothing_holds_it(self):
        part = lambda **values: {'path': '/dev/vda2', 'type': 'part', 'mountpoints': [None], **values}
        for children, free in (([], True), ([part()], True), ([part(mountpoints=['/run/target'])], False), ([part(mountpoints=['[SWAP]'])], False),
                               ([part(children=[{'type': 'crypt', 'mountpoints': [None]}])], False)):
            answer = json.dumps({'blockdevices': [{'path': '/dev/vda', 'type': 'disk', 'mountpoints': [None], 'children': children}]})
            with patch.object(daemon.subprocess, 'run', return_value=Mock(stdout=answer)):
                self.assertIs(RELEASED('/dev/vda'), free, children)
        for broken in ('', '{}', '{"blockdevices": []}', '{"blockdevices": [1]}'):
            with patch.object(daemon.subprocess, 'run', return_value=Mock(stdout=broken)):
                self.assertFalse(RELEASED('/dev/vda'), broken)
        with patch.object(daemon.subprocess, 'run', side_effect=OSError):
            self.assertFalse(RELEASED('/dev/vda'))

    # ── what an independent review found (2026-12-24) ───────────────────────

    async def test_a_confirmation_counts_only_for_the_review_it_was_given_for(self):
        old = (await self.reviewed()).get('reviewId')
        service = self.service
        # The clock changed the plan after the person saw it, and a new review is complete.
        await self.send(action='draft', values={'timezone': 'Europe/Kiev'})
        state = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and not m['reviewPending']
                                 and m['draft']['timezone'] == 'Europe/Kyiv')
        with patch.object(service, 'worker_send') as sent:
            for given in ({}, {'review': ''}, {'review': old}, {'review': True}, {'review': None}):
                await service.handle_request(self.writer, {'action': 'install', **given})
                self.assertEqual((service.state['phase'], sent.call_count), ('review', 0), given)
            self.assertTrue(state['reviewId'])
            self.assertNotEqual(state['reviewId'], old)
            await service.handle_request(self.writer, {'action': 'install', 'review': state['reviewId']})
            self.assertEqual((service.state['phase'], sent.call_count), ('installing', 1))
        self.assertEqual(service.snapshot()['reviewId'], '', 'a used review can not be confirmed again')
        self.assertNotIn(service.reviewed and 'token-2', ''.join(self.received), 'the worker\'s token never leaves the service')

    async def test_a_saved_choice_never_moves_to_another_disk(self):
        await self.setup_phase()
        disk = lambda **values: {'path': '/dev/sda', 'serial': 'SAME', 'wwn': '0x1', 'size': 10**12, 'available': True, 'tran': 'sata',
                                 'device': 'first', **values}
        service = self.service
        ready = lambda which, *disks: which.handle_event({'event': 'ready', 'hardware': {'nvidia': False}, 'disks': list(disks)})
        ready(service, disk(), disk(path='/dev/sdb', serial='TWO', device='second'))
        service.change_draft({'disk': '/dev/sda', 'screen': 'software'})
        service.flush()
        # The service restarts, and the only disk now is another one: even its serial number is no proof.
        for replacement in (disk(serial='OTHER', device='third'), disk(device='third')):
            restarted = daemon.Daemon([], network_helper='')
            restarted.region_attempted = True
            ready(restarted, replacement)
            self.assertEqual((restarted.draft['disk'], restarted.draft['screen']), ('', 'disk'), replacement)
            # Searching again doesn't choose it either: the person does.
            ready(restarted, replacement)
            self.assertEqual(restarted.draft['disk'], '')
            restarted.change_draft({'disk': '/dev/sda'})
            ready(restarted, replacement)
            self.assertEqual(restarted.draft['disk'], '/dev/sda')
            restarted.pending_push.cancel()

    async def test_a_worker_that_wrote_and_died_while_the_service_started_is_not_missed(self):
        await self.setup_phase()
        with daemon.INSTALLER_LOCK.open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            service = daemon.Daemon([], network_helper='')
            self.assertFalse(service.state['diskTouched'])
        # Between the first look and the start: it began to write, and was killed.
        daemon.WRITTEN.write_text(json.dumps({'disk': '/dev/vda', 'outcome': 'writing'}))
        with patch.object(service, 'start_worker', new_callable=AsyncMock) as started:
            await service.begin()
            started.assert_not_awaited()
        state = service.snapshot()
        self.assertEqual((state['phase'], state['diskTouched'], state['restartRequired']), ('error', True, True))
        # What is on record is read only while nobody can be writing it.
        with daemon.INSTALLER_LOCK.open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            daemon.WRITTEN.unlink()
            service = daemon.Daemon([], network_helper='')
            with patch.object(service, 'start_worker', new_callable=AsyncMock) as started:
                await service.begin()
                started.assert_not_awaited()
            self.assertEqual(service.state['failure']['code'], 'other-installer')
        service.pending_push.cancel()

    async def test_starting_over_notices_what_another_installer_did_meanwhile(self):
        await self.setup_phase()
        service = self.service
        self.service.handle_event({'event': 'error', 'message': 'Stopped.'})
        service.worker.kill()
        await service.worker.wait()
        # The text installer ran on another console, wrote to a disk and was killed.
        daemon.WRITTEN.write_text(json.dumps({'disk': '/dev/vda', 'outcome': 'writing'}))
        worker = service.worker
        await self.send(action='start-over')
        state = await self.until(lambda m: m['type'] == 'state' and m['restartRequired'])
        self.assertIs(service.worker, worker)
        self.assertEqual((state['phase'], state['diskTouched']), ('error', True))

    async def test_every_installation_that_wrote_is_told_once_and_none_is_missed(self):
        await self.setup_phase()
        service = self.service
        await self.fail_installing(code='download', message='Stopped.')
        await service.worker.wait()
        own = {'id': 'own', 'disk': '/dev/vda', 'outcome': 'failed', 'code': 'download', 'message': 'Stopped.'}
        # Then the text installer on another console: it wrote as well, and was killed.
        for other, restart in (({'id': 'other', 'disk': '/dev/vda', 'outcome': 'writing'}, True), ('damaged', True),
                               ({'id': 'later', 'disk': '/dev/vdb', 'outcome': 'failed', 'code': 'build', 'message': 'Later.'}, False)):
            for action in ('start-over', 'try-again'):
                with self.subTest(other=other, action=action):
                    service.password, service.state['restartRequired'] = PASSWORD, False
                    service.state['failure'] = {'code': 'download', 'retry': True, 'stage': 4, 'elapsed': 9}
                    service.shown_record = 'own'
                    daemon.WRITTEN.write_text(other if isinstance(other, str) else json.dumps(other))
                    worker = service.worker
                    await service.handle_request(self.writer, {'action': action})
                    self.assertIs(service.worker, worker, 'a new worker started over what nobody was told')
                    state = service.snapshot()
                    self.assertEqual((state['phase'], state['restartRequired'], state['failure']['retry'], service.password),
                                     ('error', restart, False, ''))
        # Told once, the person can go on. So with its own.
        for record in (json.loads(daemon.WRITTEN.read_text()), own):
            daemon.WRITTEN.write_text(json.dumps(record))
            if record is own:
                service.shown_record = 'own'
            self.assertTrue(service.look_for_installer())

    async def test_a_screen_that_cannot_be_written_to_is_gone_like_any_other(self):
        for install in (False, True):
            with self.subTest(installing=install):
                service = self.service
                if not install:
                    await self.reviewed()
                service.password, screen = PASSWORD, Mock()
                if install:
                    service.state['phase'] = 'installing'
                screen.write.side_effect = RuntimeError('closed')
                service.clients.add(screen); service.screens.add(screen)
                looking = Mock()
                service.clients.add(looking)
                service.push()
                await asyncio.sleep(0.05)
                self.assertEqual((service.password, len(service.screens)), ('', 0))
                self.assertNotIn(screen, service.clients)
                screen.close.assert_called()
                last = json.loads(looking.write.call_args.args[0])
                self.assertEqual((last['phase'], last['reviewId'], last['screens']), ('installing' if install else 'setup', '', 0),
                                 'the others keep a snapshot from before')
                service.clients.discard(looking)
                before = service.snapshot()
                service.client_left(screen)  # Its connection ends too, a moment later.
                self.assertEqual(service.snapshot(), before)

    async def test_a_screen_that_is_gone_gets_nothing_more_done(self):
        """It can't be written to any more, but a review it had sent is still in the pipe."""
        await self.setup_phase()
        service = self.service
        reader, screen = asyncio.StreamReader(), Mock()
        screen.drain = AsyncMock()
        serving = asyncio.create_task(service.client(reader, screen))
        reader.feed_data(json.dumps({'action': 'hello', 'client': 'screen'}).encode() + b'\n')
        for _ in range(100):
            if screen in service.screens:
                break
            await asyncio.sleep(0.01)
        self.assertIn(screen, service.screens)
        screen.write.side_effect = BrokenPipeError('closed')
        service.push()
        reader.feed_data(json.dumps({'action': 'review', 'password': PASSWORD, 'confirm': PASSWORD}).encode() + b'\n')
        await asyncio.wait_for(serving, 5)
        await asyncio.sleep(0.05)
        self.assertEqual((service.password, service.token, service.reviewed, len(service.screens)), ('', '', None, 0))

    async def test_the_services_own_refusals_reassure_no_more_than_the_workers(self):
        await self.setup_phase()
        service = self.service
        await self.send(action='draft', values={'username': 'ada', 'screen': 'software'})
        refusal = daemon.Failure('Use the automatically recommended driver. No disk has been erased.')
        for touched, said in ((False, 'Use the automatically recommended driver. No disk has been erased.'),
                              (True, 'Use the automatically recommended driver.')):
            with patch.object(daemon, 'validate_hardware', side_effect=refusal):
                service.state['diskTouched'] = touched
                await service.handle_request(self.writer, {'action': 'review', 'password': PASSWORD, 'confirm': PASSWORD})
            self.assertEqual(service.snapshot()['error'], said)
        # Whatever the way it got there.
        service.update(error='Stopped. Nothing has been erased.')
        self.assertEqual(service.snapshot()['error'], 'Stopped.')

    async def test_a_lost_screen_leaves_nothing_that_can_be_installed(self):
        await self.send(action='hello', client='screen')
        await self.reviewed()
        service = self.service
        # Automation that looks on is no screen.
        reader, writer = await asyncio.open_unix_connection(str(self.root / 'run/control.sock'), limit=daemon.MAX_LINE)
        await reader.readline()
        writer.close()
        await writer.wait_closed()
        await asyncio.sleep(0.05)
        self.assertEqual((service.state['phase'], bool(service.password)), ('review', True))
        self.writer.close()
        await self.writer.wait_closed()
        for _ in range(100):
            if not service.screens:
                break
            await asyncio.sleep(0.02)
        self.assertEqual((service.state['phase'], service.password, service.token, service.reviewed), ('setup', '', '', None))
        self.assertEqual(service.snapshot().get('reviewId'), '')

    async def test_a_lost_screen_does_not_disturb_an_installation(self):
        await self.send(action='hello', client='screen')
        await self.reviewed()
        service = self.service
        with patch.object(service, 'worker_send'):
            await self.confirm()
            await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'installing')
        self.writer.close()
        await self.writer.wait_closed()
        for _ in range(100):
            if not service.screens:
                break
            await asyncio.sleep(0.02)
        self.assertEqual((service.state['phase'], service.password), ('installing', ''))
        # The installation goes on. When it fails, whoever sits there now did not type that password.
        for event in ({'event': 'started'}, {'event': 'disk-writing', 'id': 'own'},
                      {'event': 'error', 'code': 'download', 'message': 'One download kept failing.'}):
            service.handle_event(event)
        state = service.snapshot()
        self.assertEqual((state['phase'], state['failure']['code'], state['failure']['retry']), ('error', 'download', False))
        with patch.object(service, 'start_worker', new_callable=AsyncMock) as started:
            await service.handle_request(Mock(), {'action': 'try-again'})
            started.assert_not_awaited()

    async def test_a_worker_that_dies_with_the_request_leaves_no_password(self):
        await self.reviewed()
        (self.root / 'failure.json.early').touch()
        await self.confirm()
        state = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'error')
        self.assertEqual((state['failure']['retry'], self.service.password), (False, ''), 'nothing had begun that could be repeated')
        self.assertFalse(state['diskTouched'])

    async def test_an_unclear_submission_tells_the_screen_to_drop_its_password_too(self):
        before = (await self.reviewed()).get('passwordReset')
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
        state = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'setup')
        self.assertGreater(state['passwordReset'], before)
        self.assertEqual((state['draft']['screen'], state['error']), ('account', 'Type your password again to continue.'))

    async def test_without_its_disk_a_review_goes_back_to_the_disk_step(self):
        await self.setup_phase()
        service = self.service
        service.change_draft({'username': 'ada', 'screen': 'system'})
        service.state['disks'], service.draft['disk'] = [], ''
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
        state = await self.until(lambda m: m['type'] == 'state' and 'Choose' in m['error'])
        self.assertEqual((state['phase'], state['draft']['screen']), ('setup', 'disk'))

    async def test_nothing_reassures_once_this_boot_wrote_to_a_disk(self):
        await self.setup_phase()
        service = self.service
        for text in ('DNS could not resolve cache.nixos.org. No disk has been erased.', 'The medium is damaged. Nothing has been erased.'):
            for touched in (False, True):
                service.state['diskTouched'] = touched
                for kind in ('preflight-error', 'error'):
                    service.state['phase'] = 'loading'
                    service.handle_event({'event': kind, 'kind': 'network', 'message': text})
                    self.assertIs('has been erased' in service.state['error'], not touched, (kind, touched))
                    self.assertTrue(service.state['error'].startswith(text[:12]))

    async def test_try_again_is_offered_only_when_it_can_work(self):
        await self.setup_phase()
        service = self.service
        for value, code in (({'code': 'arch-hold'}, 'arch-hold'), ({'code': 'space'}, 'space'), ({'code': 'nonsense'}, 'unknown'),
                            ({}, 'unknown'), ({'code': 'build'}, 'build')):
            with self.subTest(value=value):
                service.password, service.reviewed = PASSWORD, {'disk': '/dev/vda', 'serial': 'QA-DISK'}
                service.update(phase='installing')
                service.handle_event({'event': 'started'})
                service.handle_event({'event': 'error', 'message': 'Stopped.', **value})
                retry = code not in ('arch-hold', 'space')
                self.assertEqual({key: service.snapshot()['failure'][key] for key in ('code', 'retry')}, {'code': code, 'retry': retry})
                self.assertEqual(bool(service.password), retry, 'a password no second try needs is dropped')
        # Another keyboard and a power action drop the password, and with it the second try.
        service.set_keyboard('de')
        self.assertFalse(service.snapshot()['failure']['retry'])
        service.password = PASSWORD
        for refused in (True, False):
            with patch.object(daemon, 'request_power', new_callable=AsyncMock,
                              side_effect=daemon.Failure('refused') if refused else None):
                await service.handle_request(self.writer, {'action': 'power', 'kind': 'reboot'})
            self.assertEqual((bool(service.password), service.snapshot()['failure']['retry']), (refused, refused))
        service.state['power']['busy'] = False
        # A password dropped while the new worker starts is asked for again: no review it could not install.
        service.resume = {'disk': '/dev/vda', 'serial': 'QA-DISK'}
        with patch.object(service, 'worker_send') as sent:
            service.resume_review()
            sent.assert_not_called()
        self.assertEqual((service.state['phase'], service.state['error']), ('setup', 'Type your password again to continue.'))
        service.state['phase'] = 'error'
        with patch.object(service, 'start_worker', new_callable=AsyncMock) as started:
            await service.handle_request(self.writer, {'action': 'try-again'})
            started.assert_not_called()
        # Before an installation began there is nothing to repeat.
        service.password = PASSWORD
        service.update(phase='loading')
        service.handle_event({'event': 'error', 'code': 'unknown', 'message': 'Secure Boot is on.'})
        self.assertEqual((service.snapshot()['failure']['retry'], service.password), (False, ''))

    async def test_arch_availability_is_asked_in_the_background_and_when_chosen(self):
        state = await self.setup_phase()
        self.assertEqual(state['arch'], {'state': 'unknown', 'reason': ''})
        service, answer = self.service, self.root / 'arch.json'
        service.state['network']['connected'] = False
        service.refresh_arch()
        self.assertIsNone(service.arch_task, 'nothing is asked without a network')
        service.state['network']['connected'] = True
        held = {'state': 'hold', 'reason': 'Arch canary safety check record has expired.'}
        answer.write_text(json.dumps(held))
        service.refresh_arch()
        await self.until(lambda m: m['type'] == 'state' and m['arch']['state'] == 'checking')
        await self.until(lambda m: m['type'] == 'state' and m['arch'] == held)
        first = service.arch_task
        service.refresh_arch()
        self.assertIs(service.arch_task, first, 'the answer stands for a while')
        # Choosing Arch asks again; the earlier answer stands meanwhile.
        answer.write_text('{"state": "ok", "reason": ""}')
        await self.send(action='draft', values={'base': 'arch'})
        await self.until(lambda m: m['type'] == 'state' and m['draft']['base'] == 'arch' and m['arch'] == held)
        await self.until(lambda m: m['type'] == 'state' and m['arch'] == {'state': 'ok', 'reason': ''})
        service.arch_checked -= daemon.ARCH_INTERVAL
        for broken in ('not json', '{"state": "maybe"}'):
            answer.write_text(broken)
            service.refresh_arch()
            await service.arch_task
            self.assertEqual(service.state['arch']['state'], 'unreachable')
            service.arch_checked -= daemon.ARCH_RETRY
        service.update(phase='installing')
        done = service.arch_task
        service.refresh_arch()
        self.assertIs(service.arch_task, done, 'an installation is left alone')

    async def test_started_event_does_not_claim_erasure_before_disk_writing(self):
        await self.setup_phase()
        self.service.handle_event({'event': 'started'})
        self.assertFalse(self.service.state['diskTouched'])
        self.service.handle_event({'event': 'error', 'message': 'Network unavailable. No disk has been erased.'})
        self.assertFalse(self.service.state['diskTouched'])
        self.service.handle_event({'event': 'disk-writing'})
        self.assertTrue(self.service.state['diskTouched'])

    async def test_progress_keeps_streaming_without_rewriting_an_unchanged_draft(self):
        await self.setup_phase()
        if self.service.network_task:
            await self.service.network_task
        await asyncio.sleep(0)
        with patch.object(daemon.os, 'replace', wraps=os.replace) as replace:
            self.service.update(message='Downloading the system…')
            await self.until(lambda m: m['type'] == 'state' and m['message'] == 'Downloading the system…')
            replace.assert_not_called()
            await self.send(action='draft', values={'features': {'tailscale': False}, 'profiles': ['development', 'graphics'],
                                                    'appsOff': ['gimp']})
            await self.until(lambda m: m['type'] == 'state' and m['draft']['features'].get('tailscale') is False)
            replace.assert_called_once()
        saved = json.loads((self.root / 'run/draft.json').read_text())
        self.assertIs(saved['draft']['features']['tailscale'], False)
        restarted = daemon.Daemon([], network_helper='')
        for key in ('features', 'profiles', 'appsOff'):
            self.assertEqual(restarted.draft[key], saved['draft'][key])

    async def test_a_failed_draft_write_is_retried_on_the_next_state(self):
        await self.setup_phase()
        with patch.object(daemon.os, 'replace', side_effect=OSError('write failed')):
            await self.send(action='draft', values={'username': 'retry-save'})
            await self.until(lambda m: m['type'] == 'state' and m['draft']['username'] == 'retry-save')
        self.service.update(message='Retrying draft persistence')
        await self.until(lambda m: m['type'] == 'state' and m['message'] == 'Retrying draft persistence')
        saved = json.loads((self.root / 'run/draft.json').read_text())
        self.assertEqual(saved['draft']['username'], 'retry-save')

    async def test_driver_recommendation_and_explicit_choice_survive_rescan_and_restart(self):
        await self.setup_phase()
        ready = {'event': 'ready', 'hardware': {'nvidia': True, 'nvidiaOpen': False,
                  'nvidiaSelection': {'open': False, 'closed': True}}}
        self.service.handle_event(ready)
        self.assertIs(self.service.draft['nvidiaOpen'], False)
        # Preserve a manually requested branch, but reject an incompatible plan.
        self.service.change_draft({'nvidiaOpen': True})
        self.service.handle_event(ready)
        self.assertIs(self.service.draft['nvidiaOpen'], True)
        with self.assertRaisesRegex(daemon.Failure, 'selected NVIDIA driver'):
            self.service.plan()
        self.service.flush()
        restarted = daemon.Daemon([], network_helper='')
        restarted.handle_event(ready)
        self.assertTrue(restarted.nvidia_edited)
        self.assertIs(restarted.draft['nvidiaOpen'], True)
        if restarted.pending_push:
            restarted.pending_push.cancel()
        if restarted.region_task:
            restarted.region_task.cancel()

    async def test_support_identity_and_limits_reach_the_gui_without_a_feature_pass(self):
        await self.setup_phase()
        support = {'profileId': 'fixture-laptop', 'profileName': 'Fixture laptop', 'status': 'experimental',
                   'summary': 'Physical tests have not run.', 'limitations': ['Built-in camera unavailable.'],
                   'sources': [{'url': 'https://example.org/profile'}]}
        self.service.handle_event({'event': 'ready', 'hardware': {'nvidia': False, 'support': support}})
        self.service.update(message='Support fixture ready')
        state = await self.until(lambda m: m['type'] == 'state' and m['message'] == 'Support fixture ready')
        self.assertEqual(state['hardware']['support'], support)
        self.assertNotIn('qualified', state['hardware']['support']['status'])

    async def test_broadcast_encodes_once_and_a_failed_client_does_not_block_others(self):
        await self.setup_phase()
        good, failed = Mock(), Mock()
        failed.write.side_effect = OSError('disconnected')
        clients = {good, failed}
        with patch.object(self.service, 'clients', clients), patch.object(self.service, 'encode', wraps=self.service.encode) as encode:
            message = {'type': 'state', 'message': 'Checking this medium…'}
            self.service.send_all(message)
            encode.assert_called_once_with(message)
            self.assertEqual(clients, {good})
        self.assertEqual(json.loads(good.write.call_args.args[0]), message)
        self.assertIs(good.write.call_args.args[0], failed.write.call_args.args[0])

    async def test_disconnect_cancels_inflight_diagnostics(self):
        await self.setup_phase()
        entered, cancelled = asyncio.Event(), asyncio.Event()

        async def details():
            entered.set()
            try:
                await asyncio.Event().wait()
            finally:
                cancelled.set()

        with patch.object(self.service, 'details', side_effect=details):
            await self.send(action='details')
            await asyncio.wait_for(entered.wait(), 1)
            self.writer.close()
            await self.writer.wait_closed()
            await asyncio.wait_for(cancelled.wait(), 1)
            self.assertFalse(self.service.queries)

    async def test_review_rereview_and_token_bound_install(self):
        state = await self.setup_phase()
        self.assertEqual(state['draft']['disk'], '/dev/vda', 'the only available disk is preselected')
        self.assertEqual(state['draft']['tzSource'], 'detected')
        await self.send(action='draft', values={'username': 'ada', 'fullName': 'Ada Lovelace', 'screen': 'account', 'layout': 'gb'})
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
        review = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review')
        plan = self.requests()[-1]['plan']
        self.assertEqual(plan['username'], 'ada')
        self.assertEqual(plan['fullName'], 'Ada Lovelace')
        self.assertEqual(plan['hostname'], 'ada-cybexos')
        self.assertEqual((plan['keyboard'], plan['desktopKeyboard']), ('uk', 'gb'))
        self.assertEqual(plan['timezone'], 'Europe/Amsterdam')
        # Unlocking an encrypted disk signs the owner in.
        self.assertTrue(plan['autoLogin'])
        self.assertTrue(plan['encrypted'])
        self.assertIs(plan['keepNetwork'], True)
        self.assertEqual(set(plan['features']), set(daemon.FEATURES))
        # The recommended profile: Development's tools, containers and apps.
        self.assertEqual(plan['software'], {'packages': ['bruno', 'dbeaver-bin', 'meld', 'zed-editor']})
        self.assertEqual(review['review']['software'], plan['software'])
        self.assertEqual(review['review']['serial'], 'QA-DISK')
        self.assertIs(review['review']['autoLogin'], True)

        # Customizing on the review page re-reviews with the held password.
        await self.send(action='draft', values={'timezone': 'Europe/Kiev'})
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and m['draft']['timezone'] == 'Europe/Kyiv' and not m['reviewPending'])
        reviews = [r for r in self.requests() if r['action'] == 'review']
        self.assertEqual(len(reviews), 2)
        self.assertEqual(reviews[-1]['plan']['timezone'], 'Europe/Kyiv')
        # A plain disk keeps password login; encrypting it again restores autologin.
        for encrypted in (False, True):
            await self.send(action='draft', values={'encrypted': encrypted})
            await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review'
                             and m['draft']['encrypted'] is encrypted and not m['reviewPending'])
            self.assertIs(self.requests()[-1]['plan']['autoLogin'], encrypted)

        await self.confirm()
        done = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'complete')
        self.assertEqual(done['result'], {'username': 'ada', 'hostname': 'ada-cybexos', 'encrypted': True})
        self.assertTrue(done['diskTouched'])
        install = self.requests()[-1]
        self.assertEqual(install, {'action': 'install', 'token': 'token-4', 'confirmed': True, 'secrets': {'password': PASSWORD}})
        # The password reaches only the worker: never a snapshot or the saved draft.
        self.assertFalse(any(PASSWORD in line for line in self.received))
        self.assertNotIn(PASSWORD, (self.root / 'run/draft.json').read_text())

    async def test_only_the_answer_to_the_last_review_request_counts(self):
        await self.setup_phase()
        await self.send(action='draft', values={'username': 'ada', 'screen': 'software'})
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and not m['reviewPending'])
        service = self.service
        # Hold the worker's answers, then deliver them late.
        with patch.object(service, 'worker_send'):
            # Two quick changes on the review page: the first answer is stale.
            service.change_draft({'timezone': 'Europe/Kyiv'})
            first = service.plan()
            service.change_draft({'encrypted': False})
            second = service.plan()
            service.handle_event({'event': 'review', 'plan': first, 'token': 'stale'})
            self.assertTrue(service.review_pending, 'Install stays disabled until the last answer')
            self.assertEqual(service.token, '')
            service.handle_event({'event': 'review', 'plan': second, 'token': 'latest'})
            self.assertFalse(service.review_pending)
            self.assertEqual((service.token, service.reviewed), ('latest', second))

            # Back while a review is pending: its late answer must not bring the
            # review back without the password that Back released.
            service.change_draft({'encrypted': True})
            service.back()
            service.handle_event({'event': 'review', 'plan': service.plan(), 'token': 'after-back'})
            self.assertEqual(service.state['phase'], 'setup')
            self.assertEqual(service.token, '')
            # A late validation error after Back is ignored as well.
            service.password = PASSWORD
            service.request_review()
            service.back()
            service.handle_event({'event': 'validation-error', 'message': 'late'})
            self.assertEqual(service.state['error'], '')

            # Continue again before the earlier answer arrives: only the new one counts.
            service.password = PASSWORD
            service.request_review()
            service.back()
            service.password = PASSWORD
            service.request_review()
            service.handle_event({'event': 'review', 'plan': first, 'token': 'old'})
            self.assertTrue(service.review_pending)
            service.handle_event({'event': 'review', 'plan': service.plan(), 'token': 'new'})
            self.assertEqual((service.state['phase'], service.token), ('review', 'new'))

    async def test_software_step_follows_the_account_and_review_returns_to_it(self):
        await self.setup_phase()
        await self.send(action='draft', values={'username': 'ada', 'screen': 'software'})
        state = await self.until(lambda m: m['type'] == 'state' and m['draft']['screen'] == 'software')
        self.assertEqual(state['phase'], 'setup')
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review')
        await self.send(action='back')
        state = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'setup')
        self.assertEqual(state['draft']['screen'], 'software', 'Back from review returns to the Software step')
        await self.send(action='draft', values={'screen': 'nowhere'})
        await self.send(action='hello')
        self.assertEqual((await self.until(lambda m: m['type'] == 'state'))['draft']['screen'], 'software')

    async def test_profiles_choose_apps_and_their_system_features(self):
        await self.setup_phase()
        service = self.service
        service.state['network']['connected'] = True
        draft = service.draft
        # The catalogue's default profile, with the features it brings.
        self.assertEqual(draft['profiles'], ['development'])
        self.assertEqual(draft['appsOff'], [])
        self.assertEqual(draft['features'], {key: True for key, _, _ in daemon.SYSTEM_FEATURES})
        chosen = service.software()
        self.assertEqual(chosen['packages'], ['bruno', 'dbeaver-bin', 'meld', 'zed-editor'])
        self.assertEqual(chosen['features'], {key: key != 'steam' for key in daemon.FEATURES})
        self.assertEqual(chosen['summary']['downloadBytes'], 0, 'Development is on the medium')

        service.change_draft({'profiles': ['development', 'graphics', 'gaming']})
        chosen = service.software()
        self.assertEqual(chosen['packages'], ['blender', 'bruno', 'darktable', 'dbeaver-bin', 'gimp', 'heroic', 'inkscape',
                                              'krita', 'meld', 'prismlauncher', 'scribus', 'zed-editor'])
        self.assertTrue(chosen['features']['steam'])
        graphics = next(p for p in service.catalogue['profiles'] if p['id'] == 'graphics')
        gaming = next(p for p in service.catalogue['profiles'] if p['id'] == 'gaming')
        self.assertEqual(chosen['summary']['downloadBytes'], graphics['downloadBytes'] + gaming['downloadBytes'])
        self.assertEqual(chosen['summary']['vendor'], 1, 'Steam comes from its vendor')

        # Turning an app off removes it and scales its profile's estimate.
        service.change_draft({'appsOff': ['blender']})
        chosen = service.software()
        self.assertNotIn('blender', chosen['packages'])
        self.assertEqual(chosen['summary']['appsOff'], 1)
        self.assertLess(chosen['summary']['downloadBytes'], graphics['downloadBytes'] + gaming['downloadBytes'])
        self.assertGreater(chosen['summary']['downloadBytes'], gaming['downloadBytes'])

        # Development's system features follow it out and back in; a switch
        # flipped meanwhile is the user's and stays.
        service.change_draft({'profiles': ['graphics', 'gaming']})
        self.assertEqual((draft['features']['docker'], draft['features']['podman']), (False, False))
        self.assertFalse(service.software()['features']['developer'])
        service.change_draft({'features': {'podman': True}})
        service.change_draft({'profiles': ['graphics']})
        self.assertTrue(draft['features']['podman'])
        service.change_draft({'profiles': ['graphics', 'development']})
        self.assertEqual((draft['features']['docker'], draft['features']['podman']), (True, True))
        service.change_draft({'features': {'docker': False}})
        service.change_draft({'profiles': ['graphics', 'development', 'office']})
        self.assertFalse(draft['features']['docker'])
        self.assertEqual(draft['profiles'], ['development', 'office', 'graphics'], 'catalogue order')

    async def test_without_proprietary_applications_unfree_apps_and_steam_stay_out(self):
        await self.setup_phase()
        service = self.service
        service.state['network']['connected'] = True
        service.change_draft({'profiles': ['chat', 'gaming']})
        chosen = service.software()
        self.assertEqual(chosen['packages'], ['discord', 'heroic', 'prismlauncher', 'signal-desktop', 'slack',
                                              'telegram-desktop', 'zoom-us'])
        self.assertEqual(chosen['summary']['vendor'], 4)
        service.change_draft({'features': {'proprietary': False}, 'appsOff': ['slack']})
        chosen = service.software()
        self.assertEqual(chosen['packages'], ['heroic', 'prismlauncher', 'signal-desktop', 'telegram-desktop'])
        self.assertEqual((chosen['features']['proprietary'], chosen['features']['steam']), (False, False))
        self.assertTrue(chosen['features']['assistant'], 'Codex comes with the assistant, free or not')
        self.assertEqual((chosen['summary']['withheld'], chosen['summary']['appsOff'], chosen['summary']['vendor']), (2, 1, 0))

    async def test_offline_keeps_the_chosen_profiles(self):
        await self.setup_phase()
        service = self.service
        service.change_draft({'profiles': ['development', 'graphics']})
        service.state['network']['connected'] = False
        chosen = service.software()
        self.assertEqual(chosen['summary']['profiles'], ['development', 'graphics'])
        self.assertIn('gimp', chosen['packages'])
        self.assertFalse(chosen['summary']['online'])

    async def test_offline_review_and_install_wait_for_the_connection(self):
        await self.setup_phase()
        helper = self.root / 'network.py'
        online = self.root / 'online'
        helper.write_text('import json, pathlib\n'
                          f'up = pathlib.Path({str(online)!r}).exists()\n'
                          'print(json.dumps({"success": True, "wifi": {}, "devices": [{"type": "ethernet", "interface": "enp1",'
                          ' "connected": up, "stateCode": 100 if up else 20}]}))\n')
        self.service.network_helper = str(helper)
        if self.service.network_task:
            await self.service.network_task
        await self.service.run_network('snapshot', None)
        self.assertFalse(self.service.state['network']['connected'])
        await self.send(action='draft', values={'username': 'ada', 'screen': 'software', 'profiles': ['development', 'graphics']})
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'setup' and 'Connect to the internet' in m['error'])
        self.assertFalse([r for r in self.requests() if r['action'] == 'review'])
        online.touch()
        await self.service.run_network('snapshot', None)
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and not m['reviewPending'])
        self.assertIn('gimp', self.requests()[-1]['plan']['software']['packages'])
        # A dropped connection keeps the reviewed plan and holds the install.
        online.unlink()
        await self.service.run_network('snapshot', None)
        await self.confirm()
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and 'Connect to the internet' in m['error'])
        self.assertEqual(len([r for r in self.requests() if r['action'] == 'review']), 1)
        self.assertFalse([r for r in self.requests() if r['action'] == 'install'])

    async def test_the_base_system_defaults_to_nixos_and_an_arch_plan_names_app_ids(self):
        static = await self.until(lambda m: m['type'] == 'static')
        self.assertEqual([entry[0] for entry in static['bases']], ['nixos', 'arch'])
        self.assertEqual(static['bases'][1][2],
                         'Get newer software and drivers sooner. Frequent changes can mean occasional issues after an update.')
        state = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'setup')
        self.assertEqual(state['draft']['base'], 'nixos')
        self.service.state['network']['connected'] = True
        service = self.service
        for value in ('debian', 'Arch', '', None, 1, 'a' * 17):
            with self.subTest(value=value):
                service.change_draft({'base': value})
                self.assertEqual(service.draft['base'], 'nixos')
        service.change_draft({'profiles': ['development', 'graphics']})
        nixos = service.software()
        self.assertGreater(nixos['summary']['downloadBytes'], 0)
        self.assertEqual(nixos['summary']['base'], 'nixos')
        self.assertTrue(nixos['features']['proprietary'])

        # Arch downloads everything while it installs: no medium estimates, ids instead of attributes.
        await self.send(action='draft', values={'screen': 'system', 'base': 'arch'})
        await self.until(lambda m: m['type'] == 'state' and m['draft']['screen'] == 'system' and m['draft']['base'] == 'arch')
        restarted = daemon.Daemon([], network_helper='')
        self.assertEqual((restarted.draft['screen'], restarted.draft['base']), ('system', 'arch'))
        arch = service.software()
        self.assertEqual(arch['summary']['downloadBytes'], 0)
        self.assertEqual(arch['summary']['base'], 'arch')
        self.assertEqual(arch['features'], nixos['features'], 'the same features on either base')
        self.assertEqual(arch['apps'], ['blender', 'bruno', 'darktable', 'dbeaver', 'gimp', 'inkscape', 'krita', 'meld',
                                        'scribus', 'zed'])

        await self.send(action='draft', values={'username': 'ada', 'screen': 'software'})
        await self.until(lambda m: m['type'] == 'state' and m['draft']['username'] == 'ada')
        self.assertEqual(json.loads((self.root / 'run/draft.json').read_text())['draft']['base'], 'arch',
                         'a daemon restart keeps the chosen base')
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
        review = await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and not m['reviewPending'])
        plan = self.requests()[-1]['plan']
        self.assertEqual(plan['base'], 'arch')
        self.assertEqual(plan['software'], {'apps': arch['apps']})
        self.assertEqual((review['review']['base'], review['review']['software']), ('arch', {'apps': arch['apps']}))
        # Switching back on the review page re-reviews a NixOS plan with attributes.
        await self.send(action='draft', values={'base': 'nixos'})
        await self.until(lambda m: m['type'] == 'state' and m['phase'] == 'review' and m['draft']['base'] == 'nixos'
                         and not m['reviewPending'])
        plan = self.requests()[-1]['plan']
        self.assertEqual(plan['base'], 'nixos')
        self.assertIn('zed-editor', plan['software']['packages'])
        self.assertNotIn('apps', plan['software'])

    async def test_invalid_software_draft_values_are_ignored(self):
        await self.setup_phase()
        service = self.service
        before = json.loads(json.dumps(service.draft))
        for values in ({'profiles': ['development', 'nonexistent']}, {'profiles': 'graphics'}, {'profiles': [1]},
                       {'appsOff': ['gimp', 'not-an-app']}, {'appsOff': [None]}, {'appsOff': 'gimp'},
                       {'features': {'docker': 'no', 'unknown': False, 'developer': False, 'steam': True}},
                       {'features': ['docker']}, {'apps': {'docker': False}}):
            with self.subTest(values=values):
                service.change_draft(values)
                self.assertEqual(service.draft, before)

    def test_catalogue_entries_the_installer_cannot_offer_are_left_out(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'icons').mkdir()
            (root / 'icons/good.png').write_bytes(b'png')
            (root / 'icons/tool.png').write_bytes(b'png')
            (root / 'catalogue.json').write_text(json.dumps({'schema': 1, 'apps': [
                {'id': 'good', 'attribute': 'kdePackages.good', 'name': 'Good', 'free': True, 'downloadBytes': 10},
                {'id': 'vendor', 'attribute': 'vendor-bin', 'name': 'Vendor', 'free': False, 'downloadBytes': None},
                {'id': 'evil', 'attribute': 'pkgs.${x}', 'name': 'Evil', 'free': True},
                {'id': '../escape', 'attribute': 'escape', 'name': 'Escape', 'free': True}],
                'profiles': [
                    {'id': 'mine', 'name': 'Mine', 'short': 'Mine', 'icon': 'code', 'default': True,
                     'includes': [{'id': 'tool', 'name': 'Tool'}, {'id': 'gone', 'name': 'Gone'}, {'name': 'Plain'},
                                  {'id': '../icons/tool', 'name': 'Escape'}, 'Old', {'id': 'tool'}],
                     'features': {'developer': True, 'steam': True, 'unknown': True, 'docker': 'yes'},
                     'apps': ['good', 'vendor', 'evil', 'missing', 'good'], 'downloadBytes': 99},
                    {'id': 'Bad Id', 'apps': ['good']}, 'not a profile']}))
            catalogue = daemon.software_catalogue(root)
        self.assertEqual(sorted(catalogue['apps']), ['good', 'vendor'])
        self.assertEqual(catalogue['apps']['good']['icon'], str(root / 'icons/good.png'))
        self.assertEqual(catalogue['apps']['vendor']['icon'], '')
        self.assertEqual(catalogue['apps']['vendor']['downloadBytes'], 0)
        [profile] = catalogue['profiles']
        self.assertEqual(profile['apps'], ['good', 'vendor'])
        self.assertEqual(profile['features'], ['developer', 'steam'])
        self.assertEqual(profile['includes'], [{'name': 'Tool', 'icon': str(root / 'icons/tool.png')},
                                               {'name': 'Gone', 'icon': ''}, {'name': 'Plain', 'icon': ''},
                                               {'name': 'Escape', 'icon': ''}])
        self.assertTrue(profile['onMedium'])
        self.assertEqual(profile['vendor'], 2, 'the vendor app and Steam')
        with tempfile.TemporaryDirectory() as directory, self.assertRaisesRegex(daemon.Failure, 'software catalogue'):
            daemon.software_catalogue(directory)

    async def test_no_plan_is_made_from_a_catalogue_the_installer_cannot_trust(self):
        await self.setup_phase()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            # A malformed entry: the rest is shown, but nothing is planned.
            (root / 'catalogue.json').write_text(json.dumps({'apps': [
                {'id': 'good', 'attribute': 'good'}, {'id': 'evil', 'attribute': 'pkgs.${x}'}],
                'profiles': [{'id': 'mine', 'apps': ['good', 'evil']}]}))
            with patch.object(daemon, 'SOFTWARE', root):
                partial = daemon.Daemon([], network_helper='')
            self.assertEqual(sorted(partial.catalogue['apps']), ['good'])
            self.assertEqual([p['id'] for p in partial.catalogue['profiles']], ['mine'])
            # Missing: the service still runs and says why it cannot install.
            (root / 'catalogue.json').unlink()
            with patch.object(daemon, 'SOFTWARE', root):
                missing = daemon.Daemon([], network_helper='')
            self.assertEqual(missing.catalogue, {'profiles': [], 'apps': {}})
        for service in (partial, missing):
            with self.subTest(service=service), self.assertRaisesRegex(daemon.Failure, 'software catalogue'):
                service.plan()
            service.handle_event({'event': 'ready', 'disks': [], 'hardware': {'nvidia': False}})
            self.assertIn('software catalogue', service.state['error'])
        self.assertEqual(self.service.catalogue_problem, '', 'the release catalogue is well formed')

    async def test_password_confirmation_and_reserved_names_stop_before_review(self):
        await self.setup_phase()
        await self.send(action='draft', values={'username': 'ada'})
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD + '!')
        state = await self.until(lambda m: m['type'] == 'state' and 'do not match' in m['error'])
        self.assertEqual(state['phase'], 'setup')
        await self.send(action='review', password='short', confirm='short')
        await self.until(lambda m: m['type'] == 'state' and '8' in m['error'])
        await self.send(action='draft', values={'username': 'messagebus'})
        await self.send(action='review', password=PASSWORD, confirm=PASSWORD)
        await self.until(lambda m: m['type'] == 'state' and 'reserved' in m['error'])
        # Invalid draft values are ignored rather than stored.
        await self.send(action='draft', values={'username': 'Ada', 'timezone': 'Mars/Olympus', 'layout': 'xx'})
        await self.send(action='hello')
        state = await self.until(lambda m: m['type'] == 'state')
        self.assertEqual((state['draft']['username'], state['draft']['timezone'], state['draft']['layout']),
                         ('messagebus', 'Europe/Amsterdam', 'us'))
        self.assertFalse([r for r in self.requests() if r['action'] == 'review'])

    async def test_keyboard_change_restarts_the_screen_with_the_new_layout(self):
        await self.setup_phase()
        await self.send(action='keyboard', layout='de')
        await self.until(lambda m: m['type'] == 'restart')
        self.assertEqual((self.root / 'run/keyboard.env').read_text(), 'XKB_DEFAULT_LAYOUT=de\nXKB_DEFAULT_VARIANT=\n')
        await asyncio.sleep(0.05)
        self.assertIn(['loadkeys', 'de-latin1'], self.commands)
        # A variant reaches the plan apart from its layout; the screen's draft keeps the key it chose.
        self.service.change_draft({'username': 'ada'})
        for layout, environment, console, desktop in (
                ('us:intl', 'XKB_DEFAULT_LAYOUT=us\nXKB_DEFAULT_VARIANT=intl\n', 'us-acentos', ('us', 'intl')),
                # Greek has no Latin letters: the installer types with the layout that unlocks the disk.
                ('gr', 'XKB_DEFAULT_LAYOUT=us\nXKB_DEFAULT_VARIANT=\n', 'us', ('gr', None))):
            self.service.set_keyboard(layout)
            self.assertEqual((self.root / 'run/keyboard.env').read_text(), environment)
            plan = self.service.plan()
            self.assertEqual((plan['keyboard'], plan['desktopKeyboard'], plan.get('desktopKeyboardVariant')), (console, *desktop))
            self.assertEqual(self.service.draft['layout'], layout)
        self.service.set_keyboard('de')
        await self.send(action='keyboard', layout='not-a-layout')
        await self.send(action='hello')
        state = await self.until(lambda m: m['type'] == 'state')
        self.assertEqual(state['draft']['layout'], 'de')

    async def test_service_stops_promptly_with_a_connected_screen(self):
        await self.setup_phase()
        # SIGTERM's handler: the screen's open connection must not hold the exit.
        os.kill(os.getpid(), signal.SIGTERM)
        await asyncio.wait_for(self.task, 15)
        # Buffered snapshots may still arrive, then the connection ends.
        await asyncio.wait_for(self.reader.read(), 5)
        self.assertTrue(self.reader.at_eof())
        self.assertFalse((self.root / 'run/control.sock').exists())

    async def test_shutdown_cancels_an_idle_worker(self):
        await self.setup_phase()
        worker = self.service.worker
        await self.service.shutdown(self.stop)
        self.assertIsNotNone(worker.returncode)
        self.assertEqual(self.requests()[-1], {'action': 'cancel'})


class PowerCommandTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='cybex-power-')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        helper = self.root / 'systemctl'
        helper.write_text(f'#!{sys.executable}\n' + '''
import json, os, sys, time
from pathlib import Path
root = Path(os.environ['CYBEX_POWER_TEST'])
(root / 'args.json').write_text(json.dumps(sys.argv[1:]))
(root / 'pid').write_text(str(os.getpid()))
if (root / 'hang').exists():
    time.sleep(60)
if (root / 'fail').exists():
    print('Reboot to firmware setup is not supported.', file=sys.stderr)
    sys.exit(1)
''')
        helper.chmod(0o700)
        environment = patch.dict(os.environ, {
            'PATH': str(self.root) + os.pathsep + os.environ.get('PATH', ''),
            'CYBEX_POWER_TEST': str(self.root)})
        environment.start()
        self.addCleanup(environment.stop)

    async def test_power_commands_queue_normal_shutdown_without_interactive_inhibitors(self):
        for kind, arguments in (('reboot', ['reboot']), ('poweroff', ['poweroff']),
                                ('firmware', ['reboot', '--firmware-setup'])):
            await daemon.request_power(kind)
            self.assertEqual(json.loads((self.root / 'args.json').read_text()),
                ['--no-block', '--no-ask-password', '--check-inhibitors=no', *arguments])

    async def test_timed_out_command_is_killed_and_reaped(self):
        (self.root / 'hang').touch()
        with self.assertRaisesRegex(daemon.Failure, 'timed out'):
            await daemon.request_power('reboot', timeout=0.5)
        pid = int((self.root / 'pid').read_text())
        with self.assertRaises(ProcessLookupError):
            os.kill(pid, 0)

    async def test_missing_command_has_a_visible_error(self):
        (self.root / 'systemctl').unlink()
        with patch.dict(os.environ, {'PATH': str(self.root)}):
            with self.assertRaisesRegex(daemon.Failure, 'could not start'):
                await daemon.request_power('reboot')


if __name__ == '__main__':
    unittest.main()
