"""Whether a release archive was signed by its project's own release workflow.

OpenAI signs each Codex archive with Sigstore: GitHub vouches for the workflow
that runs, Sigstore's Fulcio gives that run a certificate valid for ten
minutes, and Sigstore's public log (Rekor) signs that it saw the signature in
those minutes. The `.sigstore` file beside the archive holds all of it, so it
is checked here without asking anybody, with the openssl the updater has:

1. the log's own key signed the entry and its time;
2. the entry is about this archive's SHA-256, this signature and this
   certificate;
3. the certificate comes from Fulcio's authority and was valid at that time;
4. it names exactly the expected workflow, repository and tag, vouched for by
   GitHub;
5. its key signed the archive's SHA-256.

Someone who can replace a file of a GitHub release can't make such a file for
it. Not checked: the certificate's entry in the separate certificate log.
A change of Sigstore's keys or of the file's form stops the updates that need
it until a Cybex OS release knows them; nothing is then installed unchecked.
"""
import base64
import binascii
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import time

from .common import Failure, parse

GITHUB = 'https://token.actions.githubusercontent.com'
# Sigstore's public trust roots, read on 2026-12-24 from trusted_root.json in
# its TUF repository (tuf-repo-cdn.sigstore.dev, root version 16), the same
# file as in github.com/sigstore/root-signing. The certificates end on
# 5 October 2031.
REKOR = b'''-----BEGIN PUBLIC KEY-----
MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE2G2Y+2tabdTV5BcGiBIx0a9fAFwr
kBbmLSGtks4L3qX6yYY0zufBnhC8Ur/iy55GhWP/9A/bY2LhC30M9+RYtw==
-----END PUBLIC KEY-----
'''
INTERMEDIATE = b'''-----BEGIN CERTIFICATE-----
MIICGjCCAaGgAwIBAgIUALnViVfnU0brJasmRkHrn/UnfaQwCgYIKoZIzj0EAwMw
KjEVMBMGA1UEChMMc2lnc3RvcmUuZGV2MREwDwYDVQQDEwhzaWdzdG9yZTAeFw0y
MjA0MTMyMDA2MTVaFw0zMTEwMDUxMzU2NThaMDcxFTATBgNVBAoTDHNpZ3N0b3Jl
LmRldjEeMBwGA1UEAxMVc2lnc3RvcmUtaW50ZXJtZWRpYXRlMHYwEAYHKoZIzj0C
AQYFK4EEACIDYgAE8RVS/ysH+NOvuDZyPIZtilgUF9NlarYpAd9HP1vBBH1U5CV7
7LSS7s0ZiH4nE7Hv7ptS6LvvR/STk798LVgMzLlJ4HeIfF3tHSaexLcYpSASr1kS
0N/RgBJz/9jWCiXno3sweTAOBgNVHQ8BAf8EBAMCAQYwEwYDVR0lBAwwCgYIKwYB
BQUHAwMwEgYDVR0TAQH/BAgwBgEB/wIBADAdBgNVHQ4EFgQU39Ppz1YkEZb5qNjp
KFWixi4YZD8wHwYDVR0jBBgwFoAUWMAeX5FFpWapesyQoZMi0CrFxfowCgYIKoZI
zj0EAwMDZwAwZAIwPCsQK4DYiZYDPIaDi5HFKnfxXx6ASSVmERfsynYBiX2X6SJR
nZU84/9DZdnFvvxmAjBOt6QpBlc4J/0DxvkTCqpclvziL6BCCPnjdlIB3Pu3BxsP
mygUY7Ii2zbdCdliiow=
-----END CERTIFICATE-----
'''
ROOT = b'''-----BEGIN CERTIFICATE-----
MIIB9zCCAXygAwIBAgIUALZNAPFdxHPwjeDloDwyYChAO/4wCgYIKoZIzj0EAwMw
KjEVMBMGA1UEChMMc2lnc3RvcmUuZGV2MREwDwYDVQQDEwhzaWdzdG9yZTAeFw0y
MTEwMDcxMzU2NTlaFw0zMTEwMDUxMzU2NThaMCoxFTATBgNVBAoTDHNpZ3N0b3Jl
LmRldjERMA8GA1UEAxMIc2lnc3RvcmUwdjAQBgcqhkjOPQIBBgUrgQQAIgNiAAT7
XeFT4rb3PQGwS4IajtLk3/OlnpgangaBclYpsYBr5i+4ynB07ceb3LP0OIOZdxex
X69c5iVuyJRQ+Hz05yi+UF3uBWAlHpiS5sh0+H2GHE7SXrk1EC5m1Tr19L9gg92j
YzBhMA4GA1UdDwEB/wQEAwIBBjAPBgNVHRMBAf8EBTADAQH/MB0GA1UdDgQWBBRY
wB5fkUWlZql6zJChkyLQKsXF+jAfBgNVHSMEGDAWgBRYwB5fkUWlZql6zJChkyLQ
KsXF+jAKBggqhkjOPQQDAwNpADBmAjEAj1nHeXZp+13NWBNa+EDsDP8G1WWg1tCM
WP/WHPqpaVo0jhsweNFZgSs0eE7wYI4qAjEA2WB9ot98sIkoF3vZYdd3/VtWB5b9
TNMea7Ix/stJ5TfcLLeABLE4BNJOsQ4vnBHJ
-----END CERTIFICATE-----
'''
# Fulcio's extension 1.3.6.1.4.1.57264.1.8: who vouched for the identity.
ISSUER = bytes.fromhex('060a2b0601040183bf300108')


class Unsigned(Failure):
    """The file does not prove what it must."""


def _openssl(*arguments):
    try:
        return subprocess.run(['openssl', *map(str, arguments)], stdin=subprocess.DEVNULL, capture_output=True, timeout=30)
    except (OSError, subprocess.SubprocessError) as error:
        raise Failure('openssl is required to verify signed releases') from error


def _field(value, name, kind):
    found = value.get(name) if isinstance(value, dict) else None
    if type(found) is not kind:
        raise Unsigned('The signature file is not in the known form')
    return found


def _decoded(text):
    try:
        return base64.b64decode(text, validate=True)
    except (binascii.Error, ValueError) as error:
        raise Unsigned('The signature file is not in the known form') from error


def verify(bundle, sha256, identity, *, issuer=GITHUB, now=None):
    """Raise Unsigned unless `bundle` proves that `identity` signed this SHA-256."""
    bundle = parse(bundle)
    signature, certificate = _field(bundle, 'base64Signature', str), _decoded(_field(bundle, 'cert', str))
    rekor = _field(bundle, 'rekorBundle', dict)
    entry = _field(rekor, 'Payload', dict)
    body, logged = _field(entry, 'body', str), _field(entry, 'integratedTime', int)
    seen = {'body': body, 'integratedTime': logged, 'logID': _field(entry, 'logID', str), 'logIndex': _field(entry, 'logIndex', int)}
    if entry.keys() != seen.keys() or certificate.count(b'-----BEGIN CERTIFICATE-----') != 1:
        raise Unsigned('The signature file is not in the known form')
    if logged > (time.time() if now is None else now) + 24 * 3600:
        raise Unsigned('The signature is dated in the future')
    # What the log says it holds must be this very signature.
    record = parse(_decoded(body))
    spec = _field(record, 'spec', dict)
    known, held = _field(_field(spec, 'data', dict), 'hash', dict), _field(spec, 'signature', dict)
    if ((record.get('kind'), record.get('apiVersion')) != ('hashedrekord', '0.0.1')
            or known != {'algorithm': 'sha256', 'value': sha256} or held.get('content') != signature
            or held.get('publicKey') != {'content': bundle['cert']}):
        raise Unsigned('The signature belongs to another file')
    with tempfile.TemporaryDirectory(prefix='cybexos-sigstore.') as folder:
        def put(name, data):
            path = Path(folder, name)
            path.write_bytes(data)
            return path

        key = put('rekor.pem', REKOR)
        der = _openssl('pkey', '-pubin', '-in', key, '-outform', 'der').stdout
        # The log signs its answer as compact JSON with sorted keys.
        answer = put('entry', json.dumps(seen, sort_keys=True, separators=(',', ':')).encode())
        stamp = put('entry.sig', _decoded(_field(rekor, 'SignedEntryTimestamp', str)))
        if (seen['logID'] != hashlib.sha256(der).hexdigest()
                or _openssl('dgst', '-sha256', '-verify', key, '-signature', stamp, answer).returncode):
            raise Unsigned("The signature is not in Sigstore's public log")
        leaf = put('leaf.pem', certificate)
        if _openssl('verify', '-no-CApath', '-no-CAstore', '-CAfile', put('root.pem', ROOT),
                    '-untrusted', put('intermediate.pem', INTERMEDIATE), '-attime', logged, leaf).returncode:
            raise Unsigned("The signer's certificate is not from Sigstore, or was not valid at that time")
        names = _openssl('x509', '-in', leaf, '-noout', '-ext', 'subjectAltName').stdout.decode(errors='replace').split('\n')
        encoded = issuer.encode()
        vouched = ISSUER + bytes([4, len(encoded) + 2, 12, len(encoded)]) + encoded
        if ([line.strip() for line in names[1:] if line.strip()] != ['URI:' + identity]
                or vouched not in _openssl('x509', '-in', leaf, '-outform', 'der').stdout):
            raise Unsigned('The archive was signed by somebody else')
        public = put('leaf.pub', _openssl('x509', '-in', leaf, '-noout', '-pubkey').stdout)
        if _openssl('pkeyutl', '-verify', '-pubin', '-inkey', public, '-pkeyopt', 'digest:sha256',
                    '-sigfile', put('file.sig', _decoded(signature)), '-in', put('digest', bytes.fromhex(sha256))).returncode:
            raise Unsigned('The signature is not of this file')
