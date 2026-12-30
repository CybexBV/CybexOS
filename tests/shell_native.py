"""Build the native QML import once per shell-checks run, or privately when run alone."""
import fcntl
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys

SOURCE = Path(__file__).resolve().parents[1] / 'desktop/notification-images'
CACHE_VERSION = 'v1'
TOOLCHAIN_BINS = ('cmake', 'ninja', 'c++', 'g++', 'clang++', 'qtpaths6', 'qtpaths', 'pkg-config')
TOOLCHAIN_ENVS = (
    'CXX',
    'CXXFLAGS',
    'LDFLAGS',
    'CMAKE_PREFIX_PATH',
    'CYBEXOS_QML_IMPORT_PATH',
    'CYBEXOS_QT_PLUGIN_PATH',
    'QT_PLUGIN_PATH',
    'NIX_CFLAGS_COMPILE',
    'NIX_LDFLAGS',
    'PKG_CONFIG_PATH',
)


def _default_jobs():
    value = os.environ.get('FAST_TEST_CPUS', '')
    if value.isdigit() and int(value) > 0:
        return int(value)
    return os.cpu_count() or 4


def _cache_root():
    xdg = os.environ.get('XDG_CACHE_HOME')
    if xdg:
        base = Path(xdg)
    else:
        home = os.environ.get('HOME')
        base = Path(home) / '.cache' if home else Path('/tmp')
    return base / 'cybexos-test-native'


def _cache_key(testing, generator):
    digest = hashlib.sha256()
    digest.update(f'{CACHE_VERSION}\0testing={int(bool(testing))}\0gen={generator}\0'.encode())
    for tool in TOOLCHAIN_BINS:
        resolved = shutil.which(tool)
        real = os.path.realpath(resolved) if resolved else ''
        digest.update(f'bin:{tool}={real}\0'.encode())
    for var in TOOLCHAIN_ENVS:
        digest.update(f'env:{var}={os.environ.get(var, "")}\0'.encode())
    for path in sorted(p for p in SOURCE.rglob('*') if p.is_file()):
        rel = path.relative_to(SOURCE).as_posix()
        data = path.read_bytes()
        digest.update(f'file:{rel}:{len(data)}\0'.encode())
        digest.update(data)
        digest.update(b'\0')
    return digest.hexdigest()


def _cmake_build(directory, testing, jobs, generator):
    # Qt automoc needs physical paths for its relative includes.
    directory = directory.resolve()
    configure = ['cmake', '-S', str(SOURCE), '-B', str(directory)]
    if generator:
        configure.extend(['-G', generator])
    configure.extend(['-DCMAKE_BUILD_TYPE=Release',
                      '-DBUILD_TESTING=' + ('ON' if testing else 'OFF')])
    subprocess.run(configure, check=True)
    subprocess.run(['cmake', '--build', str(directory), '--parallel', str(jobs)], check=True)


def _link_or_copy(src, dst):
    if dst.exists() or dst.is_symlink():
        dst.unlink()
    try:
        os.link(src, dst)
    except OSError:
        shutil.copy2(src, dst)


def _materialize(cache_dir, directory, testing):
    directory.mkdir(parents=True, exist_ok=True)
    src_qml = cache_dir / 'qml'
    dst_qml = directory / 'qml'
    if dst_qml.exists():
        shutil.rmtree(dst_qml)
    for root, _dirs, files in os.walk(src_qml):
        rel = Path(root).relative_to(src_qml)
        target_dir = dst_qml / rel
        target_dir.mkdir(parents=True, exist_ok=True)
        for name in files:
            _link_or_copy(Path(root) / name, target_dir / name)
    if testing:
        for name in ('CTestTestfile.cmake', 'DartConfiguration.tcl',
                     'notification-image-fingerprint-test'):
            src = cache_dir / name
            if src.is_file():
                _link_or_copy(src, directory / name)


def build(directory, testing, jobs=None):
    directory = Path(directory).resolve()
    jobs = _default_jobs() if jobs is None else int(jobs)
    generator = 'Ninja' if shutil.which('ninja') else None
    try:
        cache_root = _cache_root()
        cache_root.mkdir(parents=True, exist_ok=True)
        key = _cache_key(testing, generator or 'default')
        lock_file = (cache_root / f'{key}.lock').open('a+')
    except OSError:
        _cmake_build(directory, testing=testing, jobs=jobs, generator=generator)
        return directory / 'qml'

    cache_dir = (cache_root / key).resolve()
    sentinel = cache_dir / '.complete'
    try:
        fcntl.flock(lock_file.fileno(), fcntl.LOCK_SH)
        if not sentinel.is_file():
            fcntl.flock(lock_file.fileno(), fcntl.LOCK_UN)
            fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX)
            if not sentinel.is_file():
                shutil.rmtree(cache_dir, ignore_errors=True)
                cache_dir.mkdir(parents=True, exist_ok=True)
                try:
                    _cmake_build(cache_dir, testing=testing, jobs=jobs, generator=generator)
                    pending = cache_dir / f'.complete.{os.getpid()}'
                    pending.write_text('ok\n', encoding='utf-8')
                    os.replace(pending, sentinel)
                except BaseException:
                    shutil.rmtree(cache_dir, ignore_errors=True)
                    raise
        _materialize(cache_dir, directory, testing=testing)
    finally:
        fcntl.flock(lock_file.fileno(), fcntl.LOCK_UN)
        lock_file.close()
    return directory / 'qml'


def imports(base):
    shared = os.environ.get('CYBEXOS_TEST_NATIVE_BUILD')
    if shared:
        return Path(shared).resolve() / 'qml'
    return build(base / 'native', testing=False)


if __name__ == '__main__':
    build(Path(sys.argv[1]), testing=True,
          jobs=int(sys.argv[2]) if len(sys.argv) > 2 else _default_jobs())
