"""The Cybex OS agent skill names only commands and paths that exist.

Coding agents follow agent-skills/cybexos/**/*.md literally, so a renamed
command or a moved file turns into a failing step on someone's computer. This
reads the skill's code (inline `code` and fenced blocks) and checks:

- every `cybex COMMAND [SUBCOMMAND]` exists in lifecycle/cybexos/cli.py's
  parser, or in the helper a passthrough command hands over to, and is a
  public one: hidden plumbing (no entry in --help) is an error unless
  ALLOWED_HIDDEN says why the skill may use it;
- every /run/current-system/sw/share/cybexos/... path is one the desktop or
  updater package installs (read from their installPhase).
"""
import argparse
import ast
from pathlib import Path
import re
import shlex
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
SKILL = ROOT / 'agent-skills/cybexos'
sys.path.insert(0, str(ROOT / 'lifecycle'))

from cybexos import cli  # noqa: E402

SHARE = '/run/current-system/sw/share/cybexos'
PACKAGES = ('nix/packages/desktop.nix', 'nix/packages/updater.nix')
# Hidden commands the skill may still name, each with the reason it needs
# that one rather than a public command.
ALLOWED_HIDDEN = {
    ('plugin', 'move-widget'): 'the only command that puts a widget at an exact place in a bar section',
}


def python_commands(path):
    """{name: public} for the add_parser calls in a Python helper; public = it has a help= entry."""
    tree = ast.parse((ROOT / path).read_text())
    loops = {}
    for node in ast.walk(tree):
        # for verb in ("show", "hide"): commands.add_parser(verb, help=...)
        if isinstance(node, ast.For) and isinstance(node.target, ast.Name) and isinstance(node.iter, (ast.Tuple, ast.List)):
            names = [item.value for item in node.iter.elts if isinstance(item, ast.Constant)]
            for inner in ast.walk(node):
                loops[id(inner)] = (node.target.id, names)
    commands = {}
    for node in ast.walk(tree):
        if not (isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute)
                and node.func.attr == 'add_parser' and node.args):
            continue
        public = any(keyword.arg == 'help' and not (isinstance(keyword.value, ast.Attribute)
                                                     and keyword.value.attr == 'SUPPRESS')
                     for keyword in node.keywords)
        first = node.args[0]
        if isinstance(first, ast.Constant) and isinstance(first.value, str):
            names = [first.value]
        elif isinstance(first, ast.Name) and loops.get(id(node), ('',))[0] == first.id:
            names = loops[id(node)][1]
        else:
            continue
        for name in names:
            commands[name] = commands.get(name, False) or public
    return commands


def usage_commands(path, prefix):
    """{name: True} for the words after PREFIX in a helper's usage text (a|b|c allowed)."""
    found = {}
    for alternatives in re.findall(re.escape(prefix) + r' +([a-z][a-z|-]*)', (ROOT / path).read_text()):
        found.update(dict.fromkeys(alternatives.split('|'), True))
    return found


def passthrough_commands():
    """Where each passthrough command's subcommands live; None: it takes none."""
    runtime = 'assets/scripts/cybexos-runtime'
    plugins = python_commands('desktop/quickshell/scripts/user-plugins.py')
    # cybexos-runtime answers reload and restart itself (its usage lists them).
    plugins.update({name: True for name in usage_commands(runtime, 'cybexos-runtime plugin')
                    if name not in plugins})
    return {
        'plugin': plugins,
        'shell': usage_commands(runtime, 'cybexos-runtime shell'),
        'theme': usage_commands('assets/scripts/cybexos-theme', 'cybex theme'),
        'agent': usage_commands('assets/scripts/cybexos-agent', 'cybex agent'),
        'backup': python_commands('assets/scripts/cybexos-backup'),
        'assistant': python_commands('desktop/assistant/cybexos_assistant/cli.py'),
        'doctor': None, 'report': None,
    }


def subparsers(parser):
    for action in parser._actions:
        if isinstance(action, argparse._SubParsersAction):
            return action
    return None


def cli_commands():
    """{command: (public, {subcommand: public} or None)} from cli.py's own parser."""
    top = subparsers(cli._build_parser())
    helpers = passthrough_commands()
    missing = set(cli.PASSTHROUGH) - set(helpers)
    assert not missing, ('tests/nixos/test_skill_drift.py does not know where these passthrough commands '
                         'define their subcommands; add them to passthrough_commands(): ' + ', '.join(sorted(missing)))
    commands = {}
    for name, parser in top.choices.items():
        public = name not in cli.PLUMBING
        if name in cli.PASSTHROUGH:
            commands[name] = (public, helpers[name])
            continue
        action = subparsers(parser)
        if action is None:
            commands[name] = (public, None)
        else:
            shown = {choice.dest for choice in action._choices_actions}
            commands[name] = (public, {sub: sub in shown for sub in action.choices})
    return commands


def code(text):
    """(offset, snippet) for the inline code spans and fenced block lines, newlines as spaces."""
    snippets = []
    def fence(match):
        offset = match.start()
        for line in match.group(0).split('\n'):
            snippets.append((offset, line))
            offset += len(line) + 1
        return re.sub(r'[^\n]', ' ', match.group(0))
    rest = re.sub(r'^[ \t]*```.*?^[ \t]*```', fence, text, flags=re.M | re.S)
    snippets += [(match.start(1), match.group(1)) for match in re.finditer(r'`([^`]+)`', rest)]
    return [(offset, snippet.replace('\n', ' ')) for offset, snippet in snippets]


def words(snippet):
    try:
        return shlex.split(snippet)
    except ValueError:
        return snippet.split()


def alternatives(token):
    """The names a token offers (`list|search`, `[status|preview]`), or [] for a placeholder."""
    names = token.strip('[](){}.,;:').split('|')
    return names if all(re.fullmatch(r'[a-z][a-z0-9-]*', name) for name in names) else []


def skill_texts():
    return [(path, path.read_text()) for path in sorted(SKILL.rglob('*.md'))]


def where(path, text, offset):
    return f'{path.relative_to(ROOT)}:{text.count(chr(10), 0, offset) + 1}'


def command_problems(commands, texts):
    problems = []
    for path, text in texts:
        for offset, snippet in code(text):
            for match in re.finditer(r'(?<![\w/.-])cybex(?=\s)', snippet):
                tokens = words(snippet[match.end():])
                if not tokens or not re.fullmatch(r'[a-z][a-z-]*', tokens[0]):
                    continue
                at = where(path, text, offset + match.start())
                name = tokens[0]
                if name not in commands:
                    problems.append(f'{at}: `cybex {name}` is not a command in lifecycle/cybexos/cli.py.')
                    continue
                public, subs = commands[name]
                if not public:
                    problems.append(f'{at}: `cybex {name}` is hidden plumbing for the desktop apps '
                                    f'(cli.PLUMBING), not a command for people or agents; name the public one.')
                    continue
                if subs is None or len(tokens) < 2:
                    continue
                for sub in alternatives(tokens[1]):
                    if sub not in subs:
                        problems.append(f'{at}: `cybex {name} {sub}` does not exist; '
                                        f'`cybex {name}` offers: {", ".join(sorted(n for n, p in subs.items() if p))}.')
                    elif not subs[sub] and (name, sub) not in ALLOWED_HIDDEN:
                        problems.append(f'{at}: `cybex {name} {sub}` is hidden (no --help entry). Name a public '
                                        f'command, or add it to ALLOWED_HIDDEN in {Path(__file__).relative_to(ROOT)} '
                                        f'with the reason the skill needs it.')
    return problems


def installed_paths():
    """{path under share/cybexos: source path in the repository, or None when built}."""
    installed = {}
    for package in PACKAGES:
        phase = re.search(r"installPhase = ''\n(.*?)\n  '';", (ROOT / package).read_text(), re.S).group(1)
        directories = set()
        for line in phase.splitlines():
            line = line.strip()
            if line.startswith('#'):
                continue
            tokens = line.split()
            targets = [token.removeprefix('$out/share/cybexos').strip('/') for token in tokens
                       if token == '$out/share/cybexos' or token.startswith('$out/share/cybexos/')]
            if tokens[:2] == ['mkdir', '-p']:
                directories.update(targets)
            if tokens and tokens[0] == 'cp' and len(targets) == 1 and tokens[-1].startswith('$out/share/cybexos'):
                sources = [token for token in tokens[1:-1] if not token.startswith('-')]
                destination = targets[0]
                into = tokens[-1].endswith('/') or len(sources) > 1 or destination in directories or not destination
                for source in sources:
                    matched = sorted(ROOT.glob(source)) if '*' in source else [ROOT / source]
                    for item in matched:
                        target = f'{destination}/{item.name}'.strip('/') if into else destination
                        installed[target] = None if source.startswith('${') else str(item.relative_to(ROOT))
                        directories.add(target)
                continue
            if tokens[:3] == ['ln', '-s', '${installedSource}'] and targets:
                installed[targets[0]] = '.'
                continue
            # Everything else the phase writes there: built files and folders.
            for target in targets:
                installed.setdefault(target.split('$', 1)[0].rstrip('/'), None)
        for directory in directories:
            installed.setdefault(directory, None)
    return installed


def path_problems(installed, texts):
    problems = []
    for path, text in texts:
        for match in re.finditer(re.escape(SHARE) + r'(?:/[\w.@+-]+)*', text):
            relative = match.group(0).removeprefix(SHARE).strip('/').rstrip('.')
            if not relative or relative in installed:
                continue
            parent = max((key for key in installed if key and relative.startswith(key + '/')), key=len, default=None)
            if parent is not None and installed[parent] is not None:
                if (ROOT / installed[parent] / relative[len(parent) + 1:]).exists():
                    continue
            elif parent is not None or any(key.startswith(relative + '/') for key in installed):
                # Inside a built folder, or a folder holding installed files.
                continue
            problems.append(f'{where(path, text, match.start())}: {match.group(0)} is not installed by '
                            f'{" or ".join(PACKAGES)}.')
    return problems


class SkillDrift(unittest.TestCase):
    def test_named_cybex_commands_exist_and_are_public(self):
        problems = command_problems(cli_commands(), skill_texts())
        self.assertFalse(problems, '\nThe Cybex OS skill names commands that do not work as written:\n'
                         + '\n'.join(problems))

    def test_named_installed_paths_exist(self):
        problems = path_problems(installed_paths(), skill_texts())
        self.assertFalse(problems, '\nThe Cybex OS skill names installed paths that no package installs:\n'
                         + '\n'.join(problems))


class Guard(unittest.TestCase):
    """The guard itself: what it reads from the parsers and the packages."""
    def test_reads_public_and_hidden_commands(self):
        commands = cli_commands()
        self.assertEqual(commands['software'][0], False)
        self.assertEqual(commands['update'][1]['stage'], True)
        self.assertEqual(commands['update'][1]['request'], False)
        self.assertEqual(commands['plugin'][1]['move-widget'], False)
        self.assertEqual((commands['plugin'][1]['list'], commands['plugin'][1]['reload']), (True, True))
        self.assertEqual(commands['assistant'][1]['show'], True)
        self.assertEqual(set(commands['shell'][1]), {'status', 'safe', 'recover'})
        self.assertIn('apply', commands['theme'][1])
        self.assertIsNone(commands['ask'][1])

    def test_flags_what_does_not_exist(self):
        text = ('Fine: `cybex update stage\nlocal`, `cybex apps list|search`, `cybex ask "<question>"`,\n'
                '`cybex plugin move-widget ID left 0`, `cybex doctor --json`, `cybex <command> --help`.\n'
                '```\ncybex update apply TRANSACTION TOKEN\ncybex nope\n```\n'
                '`cybex software flathub search Q`, `cybex update frobnicate`,\n'
                '`cybex plugin merge ID V`, `cybex cleanup [status|vanish]`\n'
                f'`{SHARE}/skills/cybexos` `{SHARE}/lib/missing-helper` `{SHARE}/lib/quickshell-live`\n'
                f'{SHARE}/source/docs/architecture/user-widgets.md. `{SHARE}/skill/VERSION`\n')
        texts = [(SKILL / 'fixture.md', text)]
        commands = command_problems(cli_commands(), texts)
        self.assertEqual(commands, [
            'agent-skills/cybexos/fixture.md:6: `cybex nope` is not a command in lifecycle/cybexos/cli.py.',
            'agent-skills/cybexos/fixture.md:8: `cybex software` is hidden plumbing for the desktop apps '
            '(cli.PLUMBING), not a command for people or agents; name the public one.',
            commands[2], commands[3], commands[4]])
        self.assertTrue(commands[2].startswith('agent-skills/cybexos/fixture.md:8: `cybex update frobnicate` does '
                                               'not exist; `cybex update` offers: apply, automatic,'), commands[2])
        self.assertTrue(commands[3].startswith('agent-skills/cybexos/fixture.md:9: `cybex plugin merge` is hidden'))
        self.assertTrue(commands[4].startswith('agent-skills/cybexos/fixture.md:9: `cybex cleanup vanish` does not'))
        self.assertEqual(path_problems(installed_paths(), texts), [
            f'agent-skills/cybexos/fixture.md:10: {SHARE}/skills/cybexos is not installed by {" or ".join(PACKAGES)}.',
            f'agent-skills/cybexos/fixture.md:10: {SHARE}/lib/missing-helper is not installed by '
            f'{" or ".join(PACKAGES)}.'])

    def test_reads_the_packages_install_steps(self):
        installed = installed_paths()
        self.assertEqual(installed['skill'], 'agent-skills/cybexos')
        self.assertEqual(installed['lib'], 'tests/lib')
        self.assertEqual(installed['source'], '.')
        # A machine carries the whole source, docs included; only the flake's
        # checks leave parts out (checkModule in flake.nix).
        self.assertIn('installedSource ? source,', (ROOT / 'nix/packages/updater.nix').read_text())
        self.assertNotIn('installedSource', (ROOT / 'nix/modules/default.nix').read_text())
        self.assertEqual(installed['runtime/quickshell'], 'desktop/quickshell')
        self.assertEqual(installed['defaults/prompt.json'], 'assets/EDM115-newline2.omp.json')
        # Folders the phase only makes (mkdir -p) count as installed too.
        self.assertIsNone(installed['fastfetch'])
        self.assertIsNone(installed['skill/VERSION'])

if __name__ == '__main__':
    unittest.main()
