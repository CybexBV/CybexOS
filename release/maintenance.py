"""Recognise package failures without copying arbitrary build output into reports."""
import http.client
import json
import re
import subprocess
import sys
import urllib.request

SHA = re.compile(r'[a-f0-9]{40}')
KERNELS = 'pkgs/os-specific/linux/kernel/kernels-org.json'
HISTORY_ERRORS = (OSError, http.client.HTTPException, ValueError, TypeError, KeyError, AttributeError, RecursionError)


def public_json(url):
    # Optional evidence needs no runner credentials. A missing or truncated
    # history must never change a build result or which snapshot is selected.
    with urllib.request.urlopen(url, timeout=5) as response:
        return json.loads(response.read(4 << 20))


def upstream_change(repo, revision, path, matches, limit=1):
    """Look at actual changed files at the candidate revision, never just commit titles."""
    if not SHA.fullmatch(revision):
        return None
    url = f'https://api.github.com/repos/{repo}/commits'
    try:
        recent = public_json(f'{url}?sha={revision}&path={path}&per_page={limit}')
        for item in recent[:limit]:
            sha = item['sha']
            if not SHA.fullmatch(sha):
                continue
            commit = public_json(f'{url}/{sha}')
            files = {f['filename']: f for f in commit['files']}
            if commit['sha'] == sha and matches(files):
                return f'https://github.com/{repo}/commit/{sha}'
    except HISTORY_ERRORS:
        pass
    return None


def kernel_change(previous, revision, driver):
    """Point to the exact Nixpkgs change introducing a newly failing kernel version."""
    match = re.fullmatch(r'nvidia-kernel-modules-[0-9.]+-(\d+\.\d+(?:\.\d+)?)', driver)
    if not match or not SHA.fullmatch(previous) or not SHA.fullmatch(revision) or previous == revision:
        return None
    version = match[1]
    try:
        old = public_json(f'https://raw.githubusercontent.com/NixOS/nixpkgs/{previous}/{KERNELS}')
        if not old or any(row['version'] == version for row in old.values()):
            return None
    except HISTORY_ERRORS:
        return None

    def added(files):
        pattern = r'^\+\s*"version":\s*"' + re.escape(version) + r'",?\s*$'
        return re.search(pattern, files.get(KERNELS, {}).get('patch', ''), re.MULTILINE)

    link = upstream_change('NixOS/nixpkgs', revision, KERNELS, added, limit=6)
    if link:
        return f'[Nixpkgs introduced kernel {version} here]({link}). Test this change with the failing driver.'
    return None


class Evidence:
    def __init__(self):
        self.downloads = {}
        self.failed = []
        self.drm = None
        self.findings = []

    def observe(self, line):
        line = re.sub(r'\x1b\[[0-9;]*m', '', line)
        # Match the failing derivation too. A successful fetch may have retried.
        if match := re.search(r'([\w.+-]{1,120})> curl: \(22\).*error: (5\d\d|429)\b', line):
            if len(self.downloads) < 32:
                self.downloads[match[1]] = match[2]
        if match := re.search(r"Cannot build '/nix/store/[a-z0-9]{32}-([\w.+-]{1,150})\.drv'", line):
            if len(self.failed) < 32:
                self.failed.append(match[1])
        if match := re.search(r"nvidia-kernel-modules> .*error: .*?\b(drm_atomic_helper_\w{1,60}|drm_\w{1,40}_funcs)\b", line):
            self.drm = self.drm or match[1]
        for marker, message in (
            ('hash mismatch', 'Content hash mismatch. Check the exact release and its provenance before changing a pin.'),
            ('checksums disagree', 'Vendor and asset checksums disagree. Keep the current pin.'),
            ('pattern did not match', 'Check the upstream file against the recipe’s substitution.'),
        ):
            if marker in line and message not in self.findings:
                self.findings.append(message)

    def transient(self):
        return bool(self.failed and self.failed[0] in self.downloads and not self.drm and not self.findings)

    def report(self, previous='', revision=''):
        lines = list(self.findings)
        if self.drm:
            driver = next((name for name in self.failed if name.startswith('nvidia-kernel-modules-')), 'nvidia-kernel-modules')
            lines.append(f'`{driver}` failed compiling against the DRM API near `{self.drm}`. '
                         'Check driver compatibility with the stock kernel. Keep NVIDIA machines on the previous snapshot.')
            if change := kernel_change(previous, revision, driver):
                lines.append(change)
        if self.failed:
            name = self.failed[0]
            lines.append(f'First failed build was `{name}`.')
            if name in self.downloads:
                lines.append(f'The download for it returned HTTP {self.downloads[name]}. Retry the same pin.')
        return lines or ['No recognised package error. Inspect the failed step before changing any pins.']


def checked_build(command, notes, *, previous='', revision=''):
    """Retry a failed download once with the identical inputs. Keep the last failure."""
    for attempt in range(2):
        evidence = Evidence()
        with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              text=True, errors='replace') as process:
            for line in process.stdout:
                print(line, end='', flush=True)
                evidence.observe(line)
        if process.returncode == 0:
            return
        notes.extend(evidence.report(previous, revision))
        if attempt or not evidence.transient():
            raise subprocess.CalledProcessError(process.returncode, command)
        print('Retrying the same build after a download error.', flush=True)


if __name__ == '__main__':
    evidence = Evidence()
    for line in sys.stdin:
        evidence.observe(line)
    for finding in evidence.report():
        print('- ' + finding)
