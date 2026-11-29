"""The Cybex OS agent skill: one installed copy, its links, and stale personal copies.

The updater package installs agent-skills/cybexos once, at share/cybexos/skill,
stamped with the release's VERSION. cybexos-personal-init links each coding
agent's skill slot to it at every login (cybexos-agent-skills.service), and
cybex doctor says when a person's own copy in a slot is older than it.
"""
import contextlib
import importlib.machinery
import importlib.util
import io
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
LINK = '/run/current-system/sw/share/cybexos/skill'
SLOTS = ('.agents/skills/cybexos', '.claude/skills/cybexos', '.codex/skills/cybexos')


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(ROOT / path))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


personal = load('skill_personal_init', 'lifecycle/bin/cybexos-personal-init')
doctor = load('skill_doctor', 'assets/scripts/cybexos-doctor')
parity = load('skill_image_parity', 'scripts/check-image-parity')


class Temporary(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='cybexos-skill-install-')
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.home = self.root / 'home'
        self.home.mkdir()


class SkillLinks(Temporary):
    def test_links_every_agent_and_keeps_a_personal_copy(self):
        own = self.home / '.codex/skills/cybexos'
        own.mkdir(parents=True)
        (own / 'SKILL.md').write_text('my own\n')
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            personal.link_skills(self.home, Path('/vendor-share'))
        for slot in ('.agents/skills/cybexos', '.claude/skills/cybexos'):
            self.assertEqual(os.readlink(self.home / slot), LINK, slot)
        self.assertEqual((own / 'SKILL.md').read_text(), 'my own\n')
        self.assertIn(f'Preserved personal skill at {own}', output.getvalue())

    def test_skills_mode_adds_only_the_links(self):
        # What cybexos-agent-skills.service runs at an SSH or console login:
        # no desktop configuration, folders or Flathub remote.
        result = subprocess.run([sys.executable, '-B', str(ROOT / 'lifecycle/bin/cybexos-personal-init'), '--skills'],
                                env={'HOME': str(self.home), 'PATH': os.environ['PATH'],
                                     'CYBEXOS_UPDATER_SHARE': '/vendor-share'},
                                capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        created = sorted(str(path.relative_to(self.home)) for path in self.home.rglob('*'))
        self.assertEqual(created, sorted(['.agents', '.agents/skills', '.claude', '.claude/skills', '.codex',
                                          '.codex/skills', *SLOTS]))
        for slot in SLOTS:
            self.assertEqual(os.readlink(self.home / slot), LINK)

    def test_a_link_made_meanwhile_is_kept(self):
        # cybexos-agent-skills and cybexos-personal-init both link at a graphical login.
        real = Path.symlink_to
        def raced(path, target):
            real(path, target)
            raise FileExistsError(path)
        with patch.object(Path, 'symlink_to', raced), contextlib.redirect_stdout(io.StringIO()):
            personal.link_skills(self.home, Path('/vendor-share'))
        for slot in SLOTS:
            self.assertEqual(os.readlink(self.home / slot), LINK)

    def test_unknown_arguments_are_refused(self):
        result = subprocess.run([sys.executable, '-B', str(ROOT / 'lifecycle/bin/cybexos-personal-init'), '--skill'],
                                env={'HOME': str(self.home), 'PATH': os.environ['PATH'],
                                     'CYBEXOS_UPDATER_SHARE': '/vendor-share'},
                                capture_output=True, text=True, timeout=30)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(list(self.home.iterdir()), [], 'a mistyped option must not seed the home folder')


class OutdatedCopies(Temporary):
    def setUp(self):
        super().setUp()
        self.run_root = self.root / 'run'
        self.installed = self.run_root / 'current-system/sw/share/cybexos/skill'
        self.installed.mkdir(parents=True)
        (self.installed / 'SKILL.md').write_text('installed\n')
        (self.installed / 'VERSION').write_text('1.0.42\n')
        patcher = patch.object(doctor, 'RUN', self.run_root)
        patcher.start()
        self.addCleanup(patcher.stop)

    def copy(self, slot, version):
        path = self.home / slot
        path.mkdir(parents=True)
        (path / 'SKILL.md').write_text('personal\n')
        if version is not None:
            (path / 'VERSION').write_text(version + '\n')
        return path

    def test_links_and_current_copies_are_fine(self):
        for slot in ('.agents/skills/cybexos', '.claude/skills/cybexos'):
            (self.home / slot).parent.mkdir(parents=True)
            (self.home / slot).symlink_to(LINK)
        self.copy('.codex/skills/cybexos', '1.0.42')
        self.assertEqual(doctor.outdated_skills(self.home), ('1.0.42', []))

    def test_older_and_unstamped_copies_are_outdated(self):
        older = self.copy('.claude/skills/cybexos', '1.0.9')
        self.copy('.agents/skills/cybexos', None)
        self.copy('.codex/skills/cybexos', '1.0.100')
        before = {path: path.read_bytes() for path in self.home.rglob('*') if path.is_file()}
        self.assertEqual(doctor.outdated_skills(self.home),
                         ('1.0.42', ['~/.claude/skills/cybexos', '~/.agents/skills/cybexos']))
        self.assertEqual({path: path.read_bytes() for path in self.home.rglob('*') if path.is_file()}, before,
                         'the doctor only reads personal copies')
        self.assertTrue((older / 'VERSION').exists())

    def test_a_link_to_an_old_generation_is_a_personal_copy(self):
        old = self.root / 'store/old-skill'
        old.mkdir(parents=True)
        (old / 'VERSION').write_text('1.0.40\n')
        slot = self.home / '.claude/skills/cybexos'
        slot.parent.mkdir(parents=True)
        slot.symlink_to(old)
        self.assertEqual(doctor.outdated_skills(self.home)[1], ['~/.claude/skills/cybexos'])

    def test_no_stamp_installed_means_nothing_to_compare(self):
        (self.installed / 'VERSION').unlink()
        self.copy('.claude/skills/cybexos', '1.0.1')
        self.assertEqual(doctor.outdated_skills(self.home), (None, []))

    def desktop(self, session):
        """check_desktop with Hyprland and the shell answering, or outside a session."""
        def run(argv, timeout=None, env=None):
            if argv[0] == 'hyprctl':
                return 0, '[""]', ''
            return 0, '{"safe": false}', ''
        with patch.dict(os.environ, {'HOME': str(self.home)}), \
             patch.object(doctor, 'run', side_effect=run), \
             patch.object(doctor, 'hyprland_signature', return_value='signature' if session else ''):
            return doctor.check_desktop(doctor.Scrubber())

    def test_desktop_check_suggests_without_failing(self):
        self.assertEqual(self.desktop(True)['state'], 'ok')
        self.copy('.claude/skills/cybexos', '1.0.41')
        check = self.desktop(True)
        self.assertEqual(check['state'], 'suggestion')
        self.assertEqual(check['facts']['agentSkill'], {'installed': '1.0.42', 'outdated': ['~/.claude/skills/cybexos']})
        self.assertIn('~/.claude/skills/cybexos is older than the installed one (1.0.42)', check['summary'])
        self.assertIn(LINK, check['detail'])
        self.assertNotIn(str(self.home), check['summary'] + check['detail'])
        # Over SSH there is no Hyprland session; the outdated copy still shows.
        check = self.desktop(False)
        self.assertEqual(check['state'], 'suggestion')
        self.assertIn('not a Hyprland session', check['summary'])


class InstalledOnce(unittest.TestCase):
    def test_only_the_updater_installs_the_skill_with_a_version_stamp(self):
        updater = (ROOT / 'nix/packages/updater.nix').read_text()
        self.assertIn('cp -r agent-skills/cybexos $out/share/cybexos/skill\n', updater)
        self.assertRegex(updater, r'builtins\.readFile \(source \+ /VERSION\).*> \$out/share/cybexos/skill/VERSION')
        self.assertNotIn('agent-skills', (ROOT / 'nix/packages/desktop.nix').read_text(),
                         'share/cybexos/skill is the one installed copy')

    def test_parity_compares_the_skill_and_its_stamp(self):
        with tempfile.TemporaryDirectory(prefix='cybexos-skill-parity-') as directory:
            source, installed = Path(directory) / 'source', Path(directory) / 'skill'
            (source / 'agent-skills/cybexos/references').mkdir(parents=True)
            (source / 'agent-skills/cybexos/SKILL.md').write_text('skill\n')
            (source / 'agent-skills/cybexos/references/commands.md').write_text('commands\n')
            (source / 'VERSION').write_text('1.0.42\n')
            subprocess.run(['cp', '-r', source / 'agent-skills/cybexos', installed], check=True)
            with self.assertRaisesRegex(parity.ParityFailure, 'VERSION stamp'):
                parity.compare_skill(source, installed)
            (installed / 'VERSION').write_text('1.0.41\n')
            with self.assertRaisesRegex(parity.ParityFailure, 'VERSION stamp'):
                parity.compare_skill(source, installed)
            (installed / 'VERSION').write_text('1.0.42\n')
            result = parity.compare_skill(source, installed)
            self.assertEqual(result['files'], 3)
            self.assertRegex(result['sha256'], '^[0-9a-f]{64}$')
            (installed / 'SKILL.md').write_text('changed\n')
            with self.assertRaisesRegex(parity.ParityFailure, 'updaterSkill differs: SKILL.md'):
                parity.compare_skill(source, installed)


class Units(unittest.TestCase):
    def unit(self, name):
        text = (ROOT / 'nix/modules/desktop.nix').read_text()
        match = re.search(r'systemd\.user\.services\.' + re.escape(name) + r' = [^{]*\{\n(.*?)\n    \};\n', text, re.S)
        self.assertIsNotNone(match, name)
        return match.group(1)

    def test_links_at_every_login_but_not_for_system_users(self):
        unit = self.unit('cybexos-agent-skills')
        self.assertIn('wantedBy = [ "default.target" ];', unit)
        self.assertIn('unitConfig.ConditionUser = "!@system";', unit)
        self.assertIn('ExecStart = "${cfg.updaterPackage}/bin/cybexos-personal-init --skills";', unit)
        self.assertIn('Type = "oneshot";', unit)
        self.assertIn('after = [ "cybexos-agent-skills.service" ];', self.unit('cybexos-personal-init'),
                      'the two units make the same links, one after the other')

    def test_the_assistant_waits_for_the_links_without_requiring_them(self):
        unit = self.unit('cybexos-assistant')
        self.assertIn('after = [ "cybexos-agent-skills.service" ];', unit)
        self.assertIn('wants = [ "cybexos-agent-skills.service" ];', unit)
        self.assertNotIn('requires', unit)


if __name__ == '__main__':
    unittest.main()
