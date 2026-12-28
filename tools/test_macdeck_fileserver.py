import importlib.util
import os
import shutil
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SERVER_PATH = os.path.join(ROOT, "tools", "macdeck_fileserver.py")

spec = importlib.util.spec_from_file_location("macdeck_fileserver", SERVER_PATH)
srv = importlib.util.module_from_spec(spec)
spec.loader.exec_module(srv)


class TestSafeResolve(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.root = os.path.join(self.tmp, "share")
        os.makedirs(self.root)
        self.root_real = os.path.realpath(self.root)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_normal_path(self):
        out = srv.safe_resolve(self.root_real, "a/b.txt")
        self.assertEqual(out, os.path.join(self.root_real, "a", "b.txt"))

    def test_leading_slash_is_stripped(self):
        out = srv.safe_resolve(self.root_real, "/a/b.txt")
        self.assertEqual(out, os.path.join(self.root_real, "a", "b.txt"))

    def test_traversal_blocked(self):
        self.assertIsNone(srv.safe_resolve(self.root_real, "../etc/passwd"))
        self.assertIsNone(srv.safe_resolve(self.root_real, "a/../../etc/passwd"))

    def test_symlink_escape_blocked(self):
        outside = os.path.join(self.tmp, "outside.txt")
        with open(outside, "w", encoding="utf-8") as f:
            f.write("x")
        link = os.path.join(self.root_real, "link.txt")
        os.symlink(outside, link)
        self.assertIsNone(srv.safe_resolve(self.root_real, "link.txt"))


class TestLanIp(unittest.TestCase):
    def test_private_ranges(self):
        self.assertTrue(srv.is_lan_ip("192.168.1.10"))
        self.assertTrue(srv.is_lan_ip("10.0.0.5"))
        self.assertTrue(srv.is_lan_ip("172.16.0.1"))
        self.assertTrue(srv.is_lan_ip("172.31.255.254"))
        self.assertTrue(srv.is_lan_ip("127.0.0.1"))

    def test_public_and_invalid_rejected(self):
        self.assertFalse(srv.is_lan_ip("8.8.8.8"))
        self.assertFalse(srv.is_lan_ip("172.32.0.1"))
        self.assertFalse(srv.is_lan_ip("not-an-ip"))


class TestInbox(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self._orig_inbox = srv.INBOX_JSON_PATH
        self._orig_app_dir = srv.APP_DIR
        srv.APP_DIR = self.tmp
        srv.INBOX_JSON_PATH = os.path.join(self.tmp, "inbox.json")

    def tearDown(self):
        srv.INBOX_JSON_PATH = self._orig_inbox
        srv.APP_DIR = self._orig_app_dir
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_roundtrip(self):
        items = [{"id": "1", "name": "a.txt", "relPath": "a.txt", "size": 3}]
        srv.write_inbox(items)
        self.assertEqual(srv.read_inbox(), items)

    def test_missing_file_returns_empty(self):
        self.assertEqual(srv.read_inbox(), [])


@unittest.skipUnless(shutil.which("openssl"), "openssl not installed")
class TestCertFingerprint(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self._orig = (srv.APP_DIR, srv.CERT_PATH, srv.KEY_PATH)
        srv.APP_DIR = self.tmp
        srv.CERT_PATH = os.path.join(self.tmp, "cert.pem")
        srv.KEY_PATH = os.path.join(self.tmp, "key.pem")

    def tearDown(self):
        srv.APP_DIR, srv.CERT_PATH, srv.KEY_PATH = self._orig
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_fingerprint_format(self):
        srv.ensure_tls_cert(force_regen=True)
        fp = srv.get_cert_fingerprint()
        self.assertEqual(len(fp.split(":")), 32)
        self.assertEqual(fp, fp.upper(), "fingerprint should be uppercase hex")
        for part in fp.split(":"):
            self.assertEqual(len(part), 2)
            int(part, 16)

    def test_missing_cert_returns_empty(self):
        self.assertEqual(srv.get_cert_fingerprint(), "")


if __name__ == "__main__":
    unittest.main()
