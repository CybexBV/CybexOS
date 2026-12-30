"""Prepare and test one report-only Qt package in a clean, disposable checkout."""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / 'lifecycle'), str(ROOT / 'release')]
from cybexos import app_pins  # noqa: E402
from maintenance import upstream_change  # noqa: E402

APPS = ('folio', 'omawrite')
SPLIT = ('plugins', 'media', 'fileops')
SUITES = (*SPLIT, 'ui', 'places_disks', 'theme_chooser', 'i18n')
WORKFLOW_PATH = '.github/workflows/vendor-updates.yml'
SKIP_WINDOW = datetime.timedelta(days=7)
MIN_REUSE_TTL = datetime.timedelta(hours=24)


def once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f'Expected exactly one occurrence of {old!r}. Review the recipe.')
    return text.replace(old, new)


def source_text(tree, path):
    file = tree / path
    if file.resolve() != file or not file.is_file() or file.stat().st_size > 2 << 20:
        raise ValueError(f'Unexpected upstream file {path}')
    return file.read_text()


def folio_split(revision):
    def split(files):
        return (files.get('tests/folio_tests.cpp', {}).get('status') == 'removed' and
                all(files.get(f'tests/test_{name}.cpp', {}).get('status') == 'added' for name in SUITES))

    return upstream_change('omacom/folio', revision, 'tests/folio_tests.cpp', split)


def adapt_folio(recipe, tree):
    """Recognise Folio's split into CTest executables. Never drop a patch or test."""
    old = 'tests/folio_tests.cpp'
    if old not in recipe or (tree / old).exists():
        return recipe, []
    cmake = source_text(tree, 'CMakeLists.txt')
    for name in SUITES:
        path = f'tests/test_{name}.cpp'
        if cmake.count(f'folio_add_test(NAME test_{name} SOURCES {path})') != 1:
            raise ValueError(f'Unrecognised Folio test layout for {path}')
    anchors = {
        'plugins': [r'{{"localsend", "#!/bin/sh\n"}}', 'QStringList({"localsend", "--headless", "send"})'],
        'media': ['/bin/cp', '/bin/true', '/bin/false'],
        'fileops': ['i < 20000; ++i)\n            write(big.filePath'],
    }
    if recipe.count(old) != len(anchors):
        raise ValueError('Unexpected Folio patch count')
    notes = []
    for name, patterns in anchors.items():
        path = f'tests/test_{name}.cpp'
        text = source_text(tree, path)
        for pattern in patterns:
            if pattern not in text or (name != 'media' and text.count(pattern) != 1):
                raise ValueError(f'Upstream changed the patch target in {path} for {pattern!r}')
        recipe = recipe.replace(old, path, 1)
        notes.append(f'Matched the patch from `{old}` in `{path}`.')
    # The plugin suite needs two real, trusted absolute executables. On a
    # multi-user Nix store /nix/store is writable by the build group. Keep
    # every permission check and supply the same binaries under the private
    # build directory. This only changes PATH while running the tests.
    commands = '''# Folio checks every ancestor of absolute commands. The Nix store
    # can be group writable. Give the plugin tests private copies.
    install -Dm755 -t "$TMPDIR/commands" ${coreutils}/bin/{env,true}
    export PATH="$TMPDIR/commands:$PATH"
    ctest --output-on-failure --no-tests=error'''
    recipe = once(recipe, './folio_tests', commands)
    notes.append('Run all registered tests with private copies of coreutils env and true for the plugin checks.')
    recipe = once(recipe, 'Run the suite directly: ctest hides its output.', 'Run every registered CTest suite.')
    return recipe, notes


def output(*args, timeout=300):
    return subprocess.check_output(args, text=True, timeout=timeout).removesuffix('\n')


def prepare(name, version, recipe):
    app = app_pins.APPS[name]
    if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version):
        raise ValueError('Unexpected release version')
    before, = re.findall(r'\bversion = "([0-9.]+)";', recipe)
    if app_pins.version_key(version) <= app_pins.version_key(before):
        raise ValueError('Expected a newer release')
    revision = app_pins.resolve_git_tag(app.repository, 'v' + version, output)
    url = f'https://codeload.github.com/{app.repository}/tar.gz/{revision}'
    unpack = ['--unpack'] if name == 'folio' else []
    fetched = json.loads(output('nix', 'store', 'prefetch-file', '--json', *unpack, url))
    digest = fetched['hash']
    if not app_pins.SRI.fullmatch(digest):
        raise ValueError('Invalid source hash')
    old_hash, = re.findall(r'hash = "(sha256-[^"]+)";', recipe)
    recipe = once(recipe, f'version = "{before}";', f'version = "{version}";')
    recipe = once(recipe, old_hash, digest)
    notes = []
    if name == 'folio':
        old_ref, = re.findall(r'(?:tag = "v\$\{default.version\}";|rev = "[a-f0-9]{40}";)', recipe)
        recipe = once(recipe, old_ref, f'rev = "{revision}";')
        recipe, notes = adapt_folio(recipe, Path(fetched['storePath']))
        if notes and (link := folio_split(revision)):
            notes.insert(0, f'[This commit split the original Folio test file into seven suites]({link}).')
    else:
        previous, = re.findall(r'https://codeload.github.com/omacom/omawrite/tar.gz/[0-9a-f]{40}', recipe)
        recipe = once(recipe, previous, url)
    return recipe, [
        f'[{name} {before} → {version}](https://github.com/{app.repository}/compare/v{before}...{revision})',
        f'Upstream commit `{revision}`, locally computed hash `{digest}`.', *notes,
    ]


def run_desktop_test(driver, work):
    """Run the Hyprland desktop VM test, retrying once on a transient failure."""
    for attempt in (1, 2):
        with tempfile.TemporaryDirectory(dir=work, prefix='vr.') as short:
            try:
                subprocess.run([driver + '/bin/nixos-test-driver', '-o', short], cwd=short, check=True,
                               stdin=subprocess.DEVNULL, env=dict(os.environ, TMPDIR=short, XDG_RUNTIME_DIR=short),
                               timeout=900)
                return
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                if attempt == 2:
                    raise
                print(f'Hyprland desktop VM test failed (attempt {attempt}); retrying once.', flush=True)


def verify(name, work):
    subprocess.run([sys.executable, '-B', 'scripts/check-prebuilt'], check=True)
    subprocess.run(['nix', 'build', '--no-link', '-L', f'.#packages.x86_64-linux.{name}',
                    f'.#checks.x86_64-linux.{name}'], check=True)
    driver = output('nix', 'build', '-L', '--no-link', '--print-out-paths',
                    '.#checks.x86_64-linux.hyprland-pointer.driver', timeout=5400)
    run_desktop_test(driver, work)


def parse_timestamp(value):
    if not isinstance(value, str) or not value:
        return None
    try:
        return datetime.datetime.strptime(value, '%Y-%m-%dT%H:%M:%SZ').replace(tzinfo=datetime.UTC)
    except ValueError:
        return None


def recipe_hash(name, root=ROOT):
    """Short fingerprint of the files that affect a review build."""
    digest = hashlib.sha256()
    for rel in (f'nix/packages/{name}.nix', 'release/vendor_review.py', 'flake.lock'):
        digest.update(rel.encode() + b'\0')
        digest.update((root / rel).read_bytes() + b'\0')
    return digest.hexdigest()[:12]


def review_tag(version, digest):
    safe = version if re.fullmatch(r'[0-9A-Za-z._-]+', version) else hashlib.sha256(version.encode()).hexdigest()[:12]
    return f'{safe}-{digest}'


def artifact_pattern(name, tag):
    return re.compile(rf'^review-{re.escape(name)}-{re.escape(tag)}-[0-9]+$')


def job_label(name, tag):
    return f'review ({name} {tag})'


def trusted_run(run):
    """True when a GitHub workflow run is a non-fork main run of vendor-updates.yml."""
    if not isinstance(run, dict) or type(run.get('id')) is not int:
        return False
    if run.get('head_branch') != 'main' or run.get('path') != WORKFLOW_PATH:
        return False
    repo_id = (run.get('repository') or {}).get('id')
    head_repo_id = (run.get('head_repository') or {}).get('id')
    return not (repo_id is not None and head_repo_id is not None and repo_id != head_repo_id)


def gh_api(path):
    return json.loads(output('gh', 'api', path, timeout=60))


def plan_candidates(rows, *, api=None, repo=None, current_run_id=None, dedupe=True, now=None, root=ROOT):
    """Decide which report-only review candidates need a fresh run."""
    plan = []
    for row in rows:
        if row['name'] in APPS and row.get('behind'):
            version = str(row['latest'])
            tag = review_tag(version, recipe_hash(row['name'], root))
            plan.append({'name': row['name'], 'version': version, 'tag': tag, 'action': 'run'})
    if not plan or not dedupe or not api or not repo:
        return plan
    now = now or datetime.datetime.now(datetime.UTC)
    cutoff = now - SKIP_WINDOW
    try:
        listed = api(f'repos/{repo}/actions/workflows/vendor-updates.yml/runs?branch=main&per_page=15')
    except Exception as error:
        print(f'::warning::Could not inspect prior review runs: {error}', file=sys.stderr)
        return plan
    runs = []
    for run in listed.get('workflow_runs') or ():
        created = parse_timestamp(run.get('created_at'))
        if trusted_run(run) and run['id'] != current_run_id and created is not None and created >= cutoff:
            runs.append((created, run))
    runs.sort(key=lambda item: item[0], reverse=True)
    decided = set()
    for _, run in runs[:10]:
        remaining = [item for item in plan if item['name'] not in decided]
        if not remaining:
            break
        run_id = run['id']
        try:
            artifacts = api(f'repos/{repo}/actions/runs/{run_id}/artifacts?per_page=100').get('artifacts') or []
        except Exception as error:
            print(f'::warning::Could not inspect artifacts for run {run_id}: {error}', file=sys.stderr)
            continue
        for item in remaining:
            pattern = artifact_pattern(item['name'], item['tag'])
            for artifact in artifacts:
                expires = parse_timestamp(artifact.get('expires_at'))
                if (not artifact.get('expired') and type(artifact.get('id')) is int
                        and pattern.fullmatch(artifact.get('name') or '')
                        and expires is not None and expires >= now + MIN_REUSE_TTL):
                    item['action'] = 'reuse'
                    item['run_id'] = run_id
                    decided.add(item['name'])
                    break
        remaining = [item for item in plan if item['name'] not in decided]
        if not remaining:
            break
        try:
            jobs = api(f'repos/{repo}/actions/runs/{run_id}/jobs?per_page=100').get('jobs') or []
        except Exception as error:
            print(f'::warning::Could not inspect jobs for run {run_id}: {error}', file=sys.stderr)
            continue
        for item in remaining:
            label = job_label(item['name'], item['tag'])
            for job in jobs:
                if job.get('name') != label or job.get('status') != 'completed':
                    continue
                conclusion = job.get('conclusion')
                if conclusion == 'failure':
                    item['action'] = 'skip_failed'
                    decided.add(item['name'])
                elif conclusion == 'success':
                    # Most recent completed review succeeded, but its artifact is expiring
                    # or gone: refresh it rather than falling back to an older failure.
                    decided.add(item['name'])
                break
    return plan


def resolve_links(plan, *, server, repo, run_id, attempt, current_artifacts, api=None):
    """Return verified markdown links for passing, unexpired review artifacts."""
    links = []
    for item in plan:
        name = item.get('name')
        tag = item.get('tag')
        action = item.get('action')
        if name not in APPS or not isinstance(tag, str) or not tag:
            continue
        if action == 'run':
            expected = f'review-{name}-{tag}-{attempt}'
            for artifact in current_artifacts:
                if (artifact.get('name') == expected and not artifact.get('expired')
                        and type(artifact.get('id')) is int):
                    links.append(f'- [{name.title()} patch and test results]'
                                 f'({server}/{repo}/actions/runs/{run_id}/artifacts/{artifact["id"]})')
                    break
        elif action == 'reuse':
            prior_run_id = item.get('run_id')
            if type(prior_run_id) is not int or api is None:
                continue
            try:
                prior_run = api(f'repos/{repo}/actions/runs/{prior_run_id}')
                if not trusted_run(prior_run):
                    continue
                prior_artifacts = api(
                    f'repos/{repo}/actions/runs/{prior_run_id}/artifacts?per_page=100'
                ).get('artifacts') or []
            except Exception as error:
                print(f'::warning::Could not verify reused review artifact from run {prior_run_id}: {error}',
                      file=sys.stderr)
                continue
            pattern = artifact_pattern(name, tag)
            for artifact in prior_artifacts:
                if (not artifact.get('expired') and type(artifact.get('id')) is int
                        and pattern.fullmatch(artifact.get('name') or '')):
                    links.append(f'- [{name.title()} patch and test results]'
                                 f'({server}/{repo}/actions/runs/{prior_run_id}/artifacts/{artifact["id"]})')
                    break
    return links


def review(name, version, work, destination):
    if name not in APPS or output('git', 'status', '--porcelain'):
        raise ValueError('Review needs a clean checkout')
    path = Path(f'nix/packages/{name}.nix')
    original = path.read_text()
    recipe, notes = prepare(name, version, original)
    notes.append('Cybex OS base commit `' + output('git', 'rev-parse', 'HEAD') + '`.')
    print('\n\n'.join(notes), flush=True)
    try:
        path.write_text(recipe)
        patch = output('git', 'diff', '--binary', '--', str(path))
        verify(name, work)
        if not patch or output('git', 'diff', '--binary') != patch or output('git', 'diff', '--cached'):
            raise ValueError('The verified changes differ from the planned patch')
        notes.append('Prebuilt check, package, upstream tests and the Hyprland desktop VM passed. '
                     'Review this patch on its base commit before landing. The normal release checks still apply.')
        destination.mkdir()
        (destination / 'review.md').write_text('\n\n'.join(notes) + '\n')
        (destination / f'{name}.patch').write_text(patch + '\n')
    finally:
        path.write_text(original)


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    if argv[:1] == ['plan']:
        parser = argparse.ArgumentParser(prog='vendor_review.py plan')
        parser.add_argument('--status', type=Path, required=True)
        parser.add_argument('--out', type=Path, required=True)
        parser.add_argument('--dedupe', action='store_true')
        options = parser.parse_args(argv[1:])
        rows = json.loads(options.status.read_text())
        run_id_raw = os.environ.get('GITHUB_RUN_ID') or ''
        current_run_id = int(run_id_raw) if run_id_raw.isdigit() else None
        plan = plan_candidates(
            rows,
            api=gh_api if options.dedupe else None,
            repo=os.environ.get('GITHUB_REPOSITORY'),
            current_run_id=current_run_id,
            dedupe=options.dedupe,
        )
        for item in plan:
            if item['action'] == 'reuse':
                print(f"Skipping {item['name']} review ({item['tag']}): reusing passing artifact from run {item['run_id']}",
                      file=sys.stderr)
            elif item['action'] == 'skip_failed':
                print(f"Skipping {item['name']} review ({item['tag']}): already failed within the last 7 days",
                      file=sys.stderr)
        options.out.write_text(json.dumps(plan, indent=2) + '\n')
        return
    if argv[:1] == ['links']:
        parser = argparse.ArgumentParser(prog='vendor_review.py links')
        parser.add_argument('--plan', type=Path, required=True)
        parser.add_argument('--artifacts', type=Path, required=True)
        parser.add_argument('--server', required=True)
        parser.add_argument('--repo', required=True)
        parser.add_argument('--run-id', required=True)
        parser.add_argument('--attempt', required=True)
        options = parser.parse_args(argv[1:])
        plan = json.loads(options.plan.read_text())
        artifacts = json.loads(options.artifacts.read_text()).get('artifacts') or []
        for line in resolve_links(
            plan,
            server=options.server,
            repo=options.repo,
            run_id=options.run_id,
            attempt=options.attempt,
            current_artifacts=artifacts,
            api=gh_api,
        ):
            print(line)
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', choices=APPS)
    parser.add_argument('version')
    parser.add_argument('--work', type=Path, required=True)
    parser.add_argument('--destination', type=Path, required=True)
    options = parser.parse_args(argv)
    review(options.app, options.version, options.work, options.destination)


if __name__ == '__main__':
    main()
