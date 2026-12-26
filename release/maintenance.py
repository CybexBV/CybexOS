"""Recognise package failures without copying arbitrary build output into reports."""
import re
import subprocess
import sys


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

    def report(self):
        lines = list(self.findings)
        if self.drm:
            driver = next((name for name in self.failed if name.startswith('nvidia-kernel-modules-')), 'nvidia-kernel-modules')
            lines.append(f'`{driver}` failed compiling against the DRM API near `{self.drm}`. '
                         'Check driver compatibility with the stock kernel. Keep NVIDIA machines on the previous snapshot.')
        if self.failed:
            name = self.failed[0]
            lines.append(f'First failed build was `{name}`.')
            if name in self.downloads:
                lines.append(f'The download for it returned HTTP {self.downloads[name]}. Retry the same pin.')
        return lines or ['No recognised package error. Inspect the failed step before changing any pins.']


def checked_build(command, notes):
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
        notes.extend(evidence.report())
        if attempt or not evidence.transient():
            raise subprocess.CalledProcessError(process.returncode, command)
        print('Retrying the same build after a download error.', flush=True)


if __name__ == '__main__':
    evidence = Evidence()
    for line in sys.stdin:
        evidence.observe(line)
    for finding in evidence.report():
        print('- ' + finding)
