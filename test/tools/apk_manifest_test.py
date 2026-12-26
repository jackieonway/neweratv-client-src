import hashlib
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

from tool.apk_manifest import ABIS, PACKAGE, verify


class ApkManifestTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        for abi in ABIS:
            with ZipFile(self.root / f'app-{abi}-release.apk', 'w') as apk:
                apk.writestr(f'lib/{abi}/libapp.so', b'fixture')

    def command(self, argv, *, text):
        if argv[0].name == 'aapt':
            return f"package: name='{PACKAGE}' versionCode='1001' versionName='1.0.0'\n"
        return f"Signer #1 certificate SHA-256 digest: {'a' * 64}\n"

    def test_records_apk_metadata_and_digest(self):
        with patch('subprocess.check_output', side_effect=self.command) as command:
            result = verify(self.root, self.root)
        self.assertEqual([row['abi'] for row in result], list(ABIS))
        self.assertEqual(command.call_count, 6)
        for row in result:
            raw = (self.root / row['file']).read_bytes()
            self.assertEqual(row['bytes'], len(raw))
            self.assertEqual(row['sha256'], hashlib.sha256(raw).hexdigest())

    def test_rejects_mixed_abi(self):
        with ZipFile(self.root / 'app-x86_64-release.apk', 'a') as apk:
            apk.writestr('lib/arm64-v8a/libapp.so', b'extra')
        with patch('subprocess.check_output', side_effect=self.command):
            with self.assertRaisesRegex(ValueError, 'ABI 不匹配'):
                verify(self.root, self.root)

    def test_rejects_inconsistent_signer(self):
        def mismatched(argv, *, text):
            if argv[0].name == 'apksigner' and argv[-1].name.startswith('app-x86'):
                return f"Signer #1 certificate SHA-256 digest: {'b' * 64}\n"
            return self.command(argv, text=text)

        with patch('subprocess.check_output', side_effect=mismatched):
            with self.assertRaisesRegex(ValueError, 'signer_sha256'):
                verify(self.root, self.root)
