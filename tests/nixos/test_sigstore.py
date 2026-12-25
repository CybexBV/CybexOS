"""Sigstore signatures of release archives, offline: a real one, and forgeries by a test authority."""
import base64
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest
from unittest.mock import patch

import test_lifecycle  # noqa: F401  (puts the updater on sys.path)
from cybexos import sigstore
from cybexos.common import Failure

FIXTURES = Path(__file__).with_name('fixtures')
CODEX = 'https://github.com/openai/codex/.github/workflows/rust-release.yml@refs/tags/rust-v{}'
ARCHIVE = '2cb8bcc392ab7d5a18e767bbd7350fbd88d499ada25d6ba7baaf33dc10b70cb2'


class Authority:
    """Fulcio and Rekor of the test's own: every part of a bundle can be made wrong."""

    def __init__(self, case):
        folder = tempfile.TemporaryDirectory(prefix='sigstore-')
        case.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        (self.folder / 'req.cnf').write_text('[req]\ndistinguished_name=dn\n[dn]\n[ca]\nbasicConstraints=critical,CA:TRUE\n'
                                             'subjectKeyIdentifier=hash\n')
        for name in ('root', 'intermediate', 'rekor', 'leaf'):
            self.openssl('ecparam', '-genkey', '-noout', '-name', 'prime256v1', '-out', f'{name}.key')
        self.openssl('req', '-x509', '-new', '-config', 'req.cnf', '-extensions', 'ca', '-key', 'root.key', '-subj', '/CN=root',
                     '-days', '30', '-out', 'root.pem')
        self.certify('intermediate', 'root', '[x]\nbasicConstraints=critical,CA:TRUE\n')
        self.rekor = self.openssl('pkey', '-in', 'rekor.key', '-pubout')
        for name, value in {'ROOT': self.read('root.pem'), 'INTERMEDIATE': self.read('intermediate.pem'), 'REKOR': self.rekor}.items():
            case.enterContext(patch.object(sigstore, name, value))

    def openssl(self, *arguments, data=None):
        return subprocess.run(['openssl', *arguments], cwd=self.folder, input=data, capture_output=True, check=True).stdout

    def read(self, name):
        return (self.folder / name).read_bytes()

    def certify(self, name, by, extensions):
        (self.folder / 'x.cnf').write_text(extensions)
        self.openssl('req', '-new', '-config', 'req.cnf', '-key', f'{name}.key', '-subj', f'/CN={name}', '-out', 'x.csr')
        self.openssl('x509', '-req', '-in', 'x.csr', '-CA', f'{by}.pem', '-CAkey', f'{by}.key', '-set_serial', '7', '-days', '1',
                     '-extfile', 'x.cnf', '-extensions', 'x', '-out', f'{name}.pem')

    def bundle(self, sha256, identity, *, issuer=sigstore.GITHUB, by='intermediate', logged=None, logger='rekor', signs=None,
               entry=None, **changes):
        self.certify('leaf', by, f'[x]\nsubjectAltName=critical,URI:{identity}\n'
                                 f'1.3.6.1.4.1.57264.1.8=ASN1:UTF8String:{issuer}\n')
        digest = bytes.fromhex(signs or sha256)
        (self.folder / 'digest').write_bytes(digest)
        signature = base64.b64encode(self.openssl('pkeyutl', '-sign', '-inkey', 'leaf.key', '-pkeyopt', 'digest:sha256',
                                                  '-in', 'digest')).decode()
        certificate = base64.b64encode(self.read('leaf.pem')).decode()
        body = {'apiVersion': '0.0.1', 'kind': 'hashedrekord', 'spec': {
            'data': {'hash': {'algorithm': 'sha256', 'value': sha256}},
            'signature': {'content': signature, 'publicKey': {'content': certificate}}}} | (entry or {})
        der = self.openssl('pkey', '-pubin', '-outform', 'der', data=self.rekor)
        payload = {'body': base64.b64encode(json.dumps(body).encode()).decode(), 'logIndex': 5,
                   'integratedTime': int(time.time()) if logged is None else logged, 'logID': hashlib.sha256(der).hexdigest()}
        stamp = self.openssl('dgst', '-sha256', '-sign', f'{logger}.key',
                             data=json.dumps(payload, sort_keys=True, separators=(',', ':')).encode())
        return json.dumps({'base64Signature': signature, 'cert': certificate, 'rekorBundle': {
            'SignedEntryTimestamp': base64.b64encode(stamp).decode(), 'Payload': payload}} | changes).encode()


@unittest.skipUnless(shutil.which('openssl'), 'openssl is not installed')
class SigstoreTests(unittest.TestCase):
    def test_openais_own_signature_of_codex_0_180_0(self):
        bundle = (FIXTURES / 'codex-0.180.0.sigstore').read_bytes()
        sigstore.verify(bundle, ARCHIVE, CODEX.format('0.180.0'))
        for sha256, identity, reason in ((ARCHIVE, CODEX.format('0.179.0'), 'somebody else'),
                                         ('ab' * 32, CODEX.format('0.180.0'), 'another file')):
            with self.assertRaisesRegex(sigstore.Unsigned, reason):
                sigstore.verify(bundle, sha256, identity)
        with self.assertRaisesRegex(sigstore.Unsigned, 'public log'):
            sigstore.verify(bundle.replace(b'1797988570', b'1797988571'), ARCHIVE, CODEX.format('0.180.0'))

    def test_every_forged_part_is_refused(self):
        made, me = Authority(self), CODEX.format('1.0.0')
        sigstore.verify(made.bundle(ARCHIVE, me), ARCHIVE, me)
        now = int(time.time())
        cases = {
            'somebody else': [{'identity': me.replace('openai', 'evil')}, {'identity': me + ',URI:https://evil.example/'},
                              {'issuer': 'https://issuer.example'}],
            'public log': [{'logger': 'leaf'}, {'logger': 'root'}],
            'not from Sigstore': [{'by': 'leaf'}, {'logged': now - 3 * 24 * 3600}],
            'dated in the future': [{'logged': now + 3 * 24 * 3600}],
            'not of this file': [{'signs': 'cd' * 32}],
            'another file': [{'entry': {'kind': 'intoto'}}, {'entry': {'apiVersion': '0.0.2'}}, {'cert': base64.b64encode(
                b'x -----BEGIN CERTIFICATE-----').decode()}, {'base64Signature': 'AAAA'}],
            'known form': [{'rekorBundle': []}, {'cert': '***'}, {'cert': 5}, {'base64Signature': None}],
        }
        for reason, variants in cases.items():
            for change in variants:
                with self.subTest(reason=reason, change=str(change)[:60]), self.assertRaisesRegex(sigstore.Unsigned, reason):
                    options = dict(change)
                    sigstore.verify(made.bundle(ARCHIVE, options.pop('identity', me), **options), ARCHIVE, me)
        for body in (b'', b'[]', b'{}', b'\xff\xfe', b'{"cert": "AAAA", "cert": "BBBB"}'):
            with self.subTest(body=body), self.assertRaises(Failure):
                sigstore.verify(body, ARCHIVE, me)


if __name__ == '__main__':
    unittest.main()
