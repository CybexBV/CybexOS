"""Files the theme targets keep in the person's own config folder.

GTK reads ~/.config/gtk-3.0/gtk.css and gtk-4.0/gtk.css, and qt5ct and qt6ct
read ~/.config/qt5ct/qt5ct.conf and qt6ct/qt6ct.conf, with no include of
their own that could pull in a vendor file. So these targets write there,
but only into a file that is still theirs to write:

- an absent file is created (and never over one that appears meanwhile);
- a file whose first line is still Cybex OS's marker is rewritten;
- anything else (the person's own file, one another tool wrote, or a link,
  as Home Manager makes) is left exactly as it is.

Deleting the marker line, or saving from qt6ct, which drops comments, makes
the file the person's. The marker says so in the file itself.
"""
import os
import tempfile

MARKER = 'Cybex OS keeps this file in step with the desktop while this line is here.'
# Larger than any file these targets write; a bigger one is not theirs.
MAX_SIZE = 65536


def config_home():
    return os.environ.get('XDG_CONFIG_HOME') or os.path.join(os.path.expanduser('~'), '.config')


def _current(path):
    """The file's bytes, None when absent, or False when it must be left alone."""
    if os.path.islink(path):
        return False
    try:
        with open(path, 'rb') as handle:
            data = handle.read(MAX_SIZE + 1)
    except (FileNotFoundError, NotADirectoryError):
        # Absent; a file where its folder should be makes writing it fail,
        # which the target reports.
        return None
    except OSError:
        return False  # a folder, or one we may not read: not ours to replace
    return False if len(data) > MAX_SIZE else data


def owns(data, marker_line):
    return data.split(b'\n', 1)[0].rstrip(b'\r').decode('utf-8', 'replace') == marker_line


def place(path, content, marker_line):
    """Writes content to path when it is absent or still ours.

    Returns 'written', 'unchanged' or 'kept' (someone else's file).
    `content` must start with marker_line.
    """
    current = _current(path)
    if current is False or (current is not None and not owns(current, marker_line)):
        return 'kept'
    encoded = content.encode('utf-8')
    if current == encoded:
        return 'unchanged'
    directory = os.path.dirname(path)
    os.makedirs(directory, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(dir=directory, prefix='.cybexos-')
    try:
        with os.fdopen(descriptor, 'wb') as handle:
            handle.write(encoded)
        os.chmod(temporary, 0o644)
        if current is None:
            # A hard link fails rather than replace a file that appeared
            # since it was found absent.
            try:
                os.link(temporary, path)
            except FileExistsError:
                return 'kept'
            except OSError:
                # A file system without hard links: an exclusive create.
                try:
                    with open(path, 'xb') as handle:
                        handle.write(encoded)
                    os.chmod(path, 0o644)
                except FileExistsError:
                    return 'kept'
        else:
            os.replace(temporary, path)
            temporary = None
    finally:
        if temporary is not None:
            try:
                os.unlink(temporary)
            except FileNotFoundError:
                pass
    return 'written'
