#!/usr/bin/env python3
"""Proves that check_security.py and check_privacy_manifest.py can fail.

Each case copies the project, breaks one thing and expects an error that names it. The untouched copy must pass.
"""

import os
import plistlib
import shutil
import sys
import tempfile
import unittest

SCRIPTS = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(SCRIPTS)
sys.path.insert(0, SCRIPTS)
sys.dont_write_bytecode = True

import check_privacy_manifest  # noqa: E402
import check_security  # noqa: E402

COPIED = ["Config", "ShowMyMeet", "DownloadShared", "ModelDownloader", "ShowMyMeetTests", "ShowMyMeet.xcodeproj"]
ENTITLEMENTS = "Config/ShowMyMeet.entitlements"
SOURCE = "ShowMyMeet/Capture/Added.swift"


class CheckTests(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.root)
        for name in COPIED:
            shutil.copytree(os.path.join(ROOT, name), os.path.join(self.root, name))

    def errors(self):
        return check_security.run_checks(self.root, use_xcodebuild=False)

    def replace(self, path, old, new):
        path = os.path.join(self.root, path)
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
        self.assertIn(old, text)
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(text.replace(old, new))

    def add_source(self, code, path=SOURCE):
        with open(os.path.join(self.root, path), "w", encoding="utf-8") as handle:
            handle.write(code)

    def set_entitlement(self, key, value):
        path = os.path.join(self.root, ENTITLEMENTS)
        with open(path, "rb") as handle:
            entitlements = plistlib.load(handle)
        entitlements[key] = value
        with open(path, "wb") as handle:
            plistlib.dump(entitlements, handle)

    def assertError(self, text):
        errors = self.errors()
        self.assertTrue(any(text in error for error in errors), "no error about %r in %r" % (text, errors))

    def test_the_project_passes(self):
        self.assertEqual(self.errors(), [])

    def test_network_entitlement(self):
        self.set_entitlement("com.apple.security.network.client", True)
        self.assertError("com.apple.security.network.client")

    def test_other_entitlements(self):
        for key in ("com.apple.security.files.downloads.read-write",
                    "com.apple.security.cs.disable-library-validation", "com.apple.security.get-task-allow"):
            with self.subTest(key):
                self.set_entitlement(key, True)
                self.assertError(key)

    def test_sandbox_and_network_settings(self):
        for old, new in (("ENABLE_APP_SANDBOX = YES", "ENABLE_APP_SANDBOX = NO"),
                         ("ENABLE_HARDENED_RUNTIME = YES", "ENABLE_HARDENED_RUNTIME = NO"),
                         ("ENABLE_OUTGOING_NETWORK_CONNECTIONS = NO", "ENABLE_OUTGOING_NETWORK_CONNECTIONS = YES"),
                         ("ENABLE_INCOMING_NETWORK_CONNECTIONS = NO", "ENABLE_INCOMING_NETWORK_CONNECTIONS = YES")):
            with self.subTest(new):
                self.replace("Config/Shared.xcconfig", old, new)
                self.assertError(new.split(" ")[0])
                self.replace("Config/Shared.xcconfig", new, old)

    def test_only_the_network_process_has_the_network(self):
        service = "Config/ModelDownloader.entitlements"
        project = "ShowMyMeet.xcodeproj/project.pbxproj"
        for key in ("com.apple.security.network.server", "com.apple.security.files.user-selected.read-write",
                    "com.apple.security.device.audio-input"):
            with self.subTest(key):
                added = "<dict><key>%s</key><true/>" % key
                self.replace(service, "<dict>", added)
                self.assertError(key)
                self.replace(service, added, "<dict>")
        self.assertEqual(self.errors(), [])
        self.replace(project, "ENABLE_OUTGOING_NETWORK_CONNECTIONS = YES;", "ENABLE_OUTGOING_NETWORK_CONNECTIONS = NO;")
        self.assertError("ENABLE_OUTGOING_NETWORK_CONNECTIONS must be YES")
        self.replace(project, "ENABLE_OUTGOING_NETWORK_CONNECTIONS = NO;", "")
        self.replace(project, "CODE_SIGN_ENTITLEMENTS = Config/ShowMyMeet.entitlements",
                     "CODE_SIGN_ENTITLEMENTS = %s" % service)
        self.assertError("target ShowMyMeet (Release) CODE_SIGN_ENTITLEMENTS: entitlement com.apple.security.network")

    def test_the_network_process_does_only_its_work(self):
        connection = "ShowMyMeet/Download/DownloadConnection.swift"
        for path, code in (("ModelDownloader/Added.swift", "let task = URLSession.shared"),
                           ("DownloadShared/Added.swift", "let request = URLRequest(url: url)"),
                           ("ModelDownloader/Download.swift", "let socket = CFSocket()"),
                           (connection, "let task = URLSession.shared"),
                           (connection, "let other = NSXPCConnection(machServiceName: name)")):
            with self.subTest(code):
                self.add_source(code + "\n", path)
                self.assertError(path)

    def test_ways_out_of_the_app(self):
        for code in ("let task = URLSession.shared", "import Network", "let link = NSXPCConnection(serviceName: name)",
                     "NSWorkspace.shared.open(url)", "let other = NSWorkspace()", "let data = try Data(contentsOf: url)",
                     "let process = Process()", "let type = NSClassFromString(name)", "NSWorkspace\n    .shared\n    .open(url)"):
            with self.subTest(code):
                self.add_source(code + "\n")
                self.assertError(SOURCE)

    def test_words_in_comments_and_strings_pass(self):
        self.add_source('// URLSession and NSWorkspace.shared.open\nlet text = "URLSession"\n')
        self.assertEqual(self.errors(), [])

    def test_symbols_of_the_signed_code(self):
        for symbol in ("_fork", "_vfork", "_execlp", "_execve", "_posix_spawn", "_posix_spawnp", "_system", "_popen",
                       "_dlopen"):
            self.assertTrue(check_security.FORBIDDEN_PROCESS_SYMBOLS.search(symbol), symbol)
        for symbol in ("_dlsym", "_forkpty_like", "_ggml_system", "_executor"):
            self.assertFalse(check_security.FORBIDDEN_PROCESS_SYMBOLS.search(symbol), symbol)
        for symbol in ("_socket", "_connect", "_OBJC_CLASS_$_NSURLSession"):
            self.assertTrue(check_security.FORBIDDEN_SYMBOLS.search(symbol), symbol)

    def test_privacy_manifest(self):
        self.assertEqual(check_privacy_manifest.run_checks(self.root), [])
        self.add_source("let key = URLResourceKey.contentModificationDateKey\n")
        self.assertTrue(any("FileTimestamp" in error for error in check_privacy_manifest.run_checks(self.root)))

    def test_only_the_model_folder_is_copied_as_it_is(self):
        self.replace("ShowMyMeet.xcodeproj/project.pbxproj", "path = SpeechModel;", "path = Other;")
        self.assertTrue(any("synchronized folders" in error for error in check_privacy_manifest.run_checks(self.root)))


if __name__ == "__main__":
    unittest.main()
