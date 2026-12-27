"""Exercise the optional fixture fetch with synthetic bytes, without network access."""
import hashlib
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from make_model_pack import BASE, REVISION, download


class ModelFetchTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.file = Path(folder.name) / "tokenizer.model"
        self.partial = self.file.with_suffix(".partial")
        self.partial.write_bytes(b"existing")

    def fetch(self, *responses):
        payload = b"fixture"
        replies = iter(responses)
        urls = []

        def respond(command, **options):
            urls.append(next(arg for arg in command if arg.startswith("https://")))
            status, data = next(replies)
            Path(command[command.index("-o") + 1]).write_bytes(data)
            return subprocess.CompletedProcess(command, 0 if status == 200 else 22, stdout=str(status))

        with patch("make_model_pack.subprocess.run", side_effect=respond):
            download(self.file, len(payload), hashlib.sha256(payload).hexdigest())
        return urls

    def test_missing_revision_fetches_only_the_pinned_bytes(self):
        urls = self.fetch((404, b""), (200, b"fixture"))
        self.assertEqual(urls, [f"{BASE}{ref}/{self.file.name}" for ref in (REVISION, "main")])
        self.assertEqual(self.file.read_bytes(), b"fixture")
        self.assertEqual(self.partial.read_bytes(), b"existing")

    def test_wrong_digest_or_http_failure_cannot_publish(self):
        with self.assertRaises(SystemExit):
            self.fetch((404, b""), (200, b"changed"))
        with self.assertRaises(subprocess.CalledProcessError):
            self.fetch((403, b""))
        self.assertEqual(list(self.file.parent.iterdir()), [self.partial])
        self.assertEqual(self.partial.read_bytes(), b"existing")

    def test_concurrent_writer_keeps_its_file(self):
        self.file.write_bytes(b"other")
        with self.assertRaises(FileExistsError):
            self.fetch((200, b"fixture"))
        self.assertEqual(self.file.read_bytes(), b"other")


if __name__ == "__main__":
    unittest.main()
