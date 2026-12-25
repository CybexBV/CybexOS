"""Build the native QML import once per shell-checks run, or privately when run alone."""
import os
from pathlib import Path
import subprocess
import sys

SOURCE = Path(__file__).resolve().parents[1] / 'desktop/notification-images'


def build(directory, testing, jobs=2):
    # Qt automoc needs physical paths for its relative includes.
    directory = directory.resolve()
    subprocess.run(['cmake', '-S', SOURCE, '-B', directory, '-DCMAKE_BUILD_TYPE=Release',
                    '-DBUILD_TESTING=' + ('ON' if testing else 'OFF')], check=True)
    subprocess.run(['cmake', '--build', directory, '--parallel', str(jobs)], check=True)
    return directory / 'qml'


def imports(base):
    shared = os.environ.get('CYBEXOS_TEST_NATIVE_BUILD')
    if shared:
        return Path(shared).resolve() / 'qml'
    return build(base / 'native', testing=False)


if __name__ == '__main__':
    build(Path(sys.argv[1]), testing=True, jobs=int(sys.argv[2]) if len(sys.argv) > 2 else 2)
