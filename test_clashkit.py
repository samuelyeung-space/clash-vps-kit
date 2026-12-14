"""Offline tests. Run with python3 -m unittest -v in this directory."""
import contextlib
import io
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import unittest
from unittest import mock

import clashkit as ck


class KitTests(unittest.TestCase):
    def setUp(self):
        self.one = ("192.0.2.1", 443, "example-one")
        self.two = ("198.51.100.2", 443, "example-two")

    def test_remote_compiles(self):
        compile(ck.REMOTE, "remote", "exec")

    def test_bad_target(self):
        for item in ("-R@1.1.1.1", "u@x", "me@127.0.0.1", "me@10.0.0.1",
                     "me@192.0.2.1", "x@1.1.1.1;date", "me@224.0.0.1", "me@169.254.169.254"):
            with self.assertRaises(ck.Problem):
                ck.target(item)

    def test_invalid_ports(self):
        for p in ("-1", "4;ls", 0, 65536, "0x80"):
            with self.assertRaises(ck.Problem):
                ck.number(p)

    def test_ssh_options(self):
        # Only argv construction, never opens a connection.
        a = ck.ssh_args("debian@1.1.1.1", "my key", 2202, 443, "install")
        self.assertIn("my key", a)
        self.assertIn("StrictHostKeyChecking=ask", a)
        self.assertEqual(a[-7:], ["sudo", "-n", "/usr/bin/python3", "-I", "-", "install", "443"])
        b = ck.ssh_args("root@1.1.1.1", None, 22, 443, "remove")
        self.assertNotIn("sudo", b)

    def test_single(self):
        cfg = ck.profile([self.one])
        self.assertFalse(cfg["allow-lan"])
        self.assertFalse(cfg["tun"]["enable"])
        self.assertFalse(cfg["proxies"][0]["udp"])
        self.assertEqual(cfg["proxy-groups"][0]["proxies"], ["Primary"])
        self.assertEqual(cfg["rules"][-1], "MATCH,Internet")
        self.assertNotIn("GEOIP", ck.yaml_text(cfg))

    def test_fallback_and_split(self):
        cfg = ck.profile([self.one, self.two], 8118, True)
        fallback, select = cfg["proxy-groups"]
        self.assertEqual(fallback["proxies"], ["Primary", "Backup"])
        self.assertEqual(select["proxies"][0], "Failover")
        self.assertNotIn("DIRECT", select["proxies"])
        self.assertIn("GEOIP,CN,DIRECT", cfg["rules"])
        self.assertEqual(cfg["mixed-port"], 8118)

    def test_writes_private_unique_files(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "private"
            cfg = ck.profile([self.one])
            first = ck.save(cfg, root)
            second = ck.save(cfg, root)
            self.assertNotEqual(first, second)
            self.assertEqual(first.read_text(), second.read_text())
            if os.name == "posix":
                self.assertEqual(stat.S_IMODE(first.stat().st_mode), 0o600)
                self.assertEqual(stat.S_IMODE(root.stat().st_mode), 0o700)
                root.chmod(0o755)
                with self.assertRaises(ck.Problem):
                    ck.save(cfg, root)

    @mock.patch("subprocess.run")
    def test_no_secret_in_argv(self, sub):
        token = "X" * 43
        sub.return_value = subprocess.CompletedProcess([], 0, json.dumps({"secret": token}).encode())
        out = ck.remote("debian@1.1.1.1", None, 22, 443, "install")
        self.assertEqual(out, token)
        self.assertNotIn(token, repr(sub.call_args))
        self.assertEqual(sub.call_args.kwargs["input"], ck.REMOTE.encode())

    @mock.patch("subprocess.run")
    def test_no_secret_in_error(self, sub):
        sub.return_value = subprocess.CompletedProcess([], 0, b"BANNER\\nsecret-should-stay-hidden")
        with self.assertRaises(ck.Problem) as ctx:
            ck.remote("root@1.1.1.1", None, 22, 443, "install")
        self.assertNotIn("secret-should-stay-hidden", str(ctx.exception))

    @mock.patch("clashkit.remote")
    @mock.patch("shutil.which", return_value="ssh")
    @mock.patch("builtins.input", return_value="NO")
    def test_cancel(self, answer, which, remote):
        with mock.patch("sys.argv", ["clashkit.py", "install", "root@1.1.1.1"]), self.assertRaises(ck.Problem):
            with contextlib.redirect_stdout(io.StringIO()):
                ck.main()
        remote.assert_not_called()

    @mock.patch("clashkit.remote")
    def test_demo_offline(self, remote):
        with mock.patch("sys.argv", ["clashkit.py", "demo"]), contextlib.redirect_stdout(io.StringIO()) as out:
            ck.main()
        remote.assert_not_called()
        self.assertIn("EXAMPLE-ONLY", out.getvalue())

    @mock.patch("clashkit.port_test", return_value="5 ms")
    @mock.patch("shutil.which", return_value="curl")
    @mock.patch("subprocess.run")
    def test_download_size_matters(self, sub, which, port):
        sub.side_effect = [subprocess.CompletedProcess([], 0, r) for r in
                           ["204 0 0.8", "200 5000000 1", "200 5000000 2", "200 550 1"]]
        with contextlib.redirect_stdout(io.StringIO()) as out:
            ck.doctor(7897, True)
        self.assertIn("2/3", out.getvalue())
        self.assertIn("30.0 Mbps", out.getvalue())


if __name__ == "__main__":
    unittest.main()
