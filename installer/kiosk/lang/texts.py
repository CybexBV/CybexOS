"""Every text the installer shows, read from its own source, for the catalogue in this folder.

python3 lang/texts.py            texts without a Dutch translation, and translations nothing uses
python3 lang/texts.py --write    the same, and adds the missing ones, empty, to the catalogue
"""
import ast
from pathlib import Path
import re
import sys

KIOSK = Path(__file__).resolve().parents[1]
CATALOGUE = KIOSK / 'lang/nl/LC_MESSAGES/cybexos-installer.po'
STRING = r'"((?:[^"\\]|\\.)*)"'
# What the service and the worker say, which the screen looks up as it is.
SERVICE_FILES = ('installer/cybexos-installerd', 'installer/cybexos-install', 'desktop/quickshell/scripts/network-tool.py',
                 'lifecycle/cybexos/installer_network.py', 'lifecycle/cybexos/credentials.py', 'lifecycle/cybexos/install_features.py',
                 'desktop/software/catalogue.json')


def unquote(text):
    return ast.literal_eval(f'"{text}"')


def texts():
    found = {}
    for path in sorted(KIOSK.glob('ui/**/*.slint')):
        for match in re.finditer(r'@tr\(\s*' + STRING, path.read_text()):
            found.setdefault(unquote(match[1]), path.name)
    for path in sorted(KIOSK.glob('src/**/*.rs')):
        source = path.read_text().split('#[cfg(test)]')[0]
        for match in re.finditer(r'(?:\bt|\btf|\btext!|\blang_t)\(\s*' + STRING, source):
            found.setdefault(unquote(match[1]), path.name)
    return found


def country(text):
    """A country's name by its code, for the time zone picker (src/zones.rs)."""
    return bool(re.fullmatch(r'country-[A-Z]{2}', text))


def service():
    """Their source, with the parts of a text over several lines joined."""
    source = '\n'.join((KIOSK.parents[1] / path).read_text() for path in SERVICE_FILES)
    source = re.sub(r"""(['"])\s*\n\s*(?:f|r)?\1""", '', source)
    # The smallest disk is the shared module contract's (nix/modules).
    return source.replace('{minimum}', '64')


def catalogue():
    messages, key = {}, None
    for line in CATALOGUE.read_text().splitlines():
        if match := re.fullmatch(r'(msgid|msgstr) ' + STRING, line):
            if match[1] == 'msgid':
                key = unquote(match[2])
            elif key:
                messages[key] = unquote(match[2])
    return messages


def quote(text):
    return '"' + text.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n') + '"'


def main():
    used, known = texts(), catalogue()
    missing = [text for text in used if not known.get(text)]
    said = service()
    stale = [text for text in known if text not in used and text not in said and not country(text)]
    for text in missing:
        print(f'missing ({used[text]}): {text!r}')
    for text in stale:
        print(f'unused: {text!r}')
    if '--write' in sys.argv:
        with CATALOGUE.open('a') as out:
            for text in missing:
                if text not in known:
                    out.write(f'\n#: {used[text]}\nmsgid {quote(text)}\nmsgstr ""\n')
    return bool(missing or stale)


if __name__ == '__main__':
    sys.exit(main())
