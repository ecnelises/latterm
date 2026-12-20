"""Exercise the bundled terminal transfer tools locally with Python's standard library."""

import base64
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


UTILITIES = Path(__file__).resolve().parents[1] / "OtherResources" / "Utilities"


class TerminalTransferTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="latterm-transfer-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.scratch = self.root / "scratch"
        self.scratch.mkdir()
        self.folder = self.root / "test folder"
        self.folder.mkdir()
        self.payload = self.folder / "data 文件.bin"
        self.payload.write_bytes(bytes(range(256)) * 257 + b"\x00")
        (self.folder / "empty").touch()

    def run_tool(self, name, path, *, term="xterm", data=b""):
        result = subprocess.run(
            ["bash", UTILITIES / name, path], cwd=self.root, input=data, capture_output=True,
            env={**os.environ, "TERM": term, "TMPDIR": str(self.scratch), "COPYFILE_DISABLE": "1"},
        )
        self.assertEqual(list(self.scratch.iterdir()), [])
        return result

    def download(self, path, term):
        result = self.run_tool("it2dl", path, term=term)
        self.assertEqual(result.returncode, 0, result.stderr)
        wire = result.stdout
        if term == "xterm":
            self.assertTrue(wire.startswith(b"\x1b]1337;File="))
            self.assertTrue(wire.endswith(b"\x07"))
            header, body = wire[len(b"\x1b]1337;File="):-1].split(b":", 1)
            body = body.translate(None, b"\r\n")
        else:
            prefix, suffix = b"\x1bPtmux;\x1b\x1b]1337;", b"\x07\x1b\\"
            self.assertTrue(wire.startswith(prefix))
            self.assertTrue(wire.endswith(suffix))
            frames = wire[len(prefix):-len(suffix)].split(suffix + prefix)
            self.assertTrue(frames[0].startswith(b"MultipartFile="))
            self.assertEqual(frames[-1], b"FileEnd")
            header = frames[0][len(b"MultipartFile="):]
            parts = []
            for frame in frames[1:-1]:
                self.assertTrue(frame.startswith(b"FilePart="))
                part = frame[len(b"FilePart="):]
                self.assertTrue(0 < len(part) <= 200)
                parts.append(part)
            body = b"".join(parts)

        decoded = base64.b64decode(body, validate=True)
        filename = path.name + (".tar.gz" if path.is_dir() else "")
        self.assertEqual(header, b"name=%s;size=%d" % (base64.b64encode(filename.encode()), len(decoded)))
        return decoded

    def test_download_binary_and_empty_files(self):
        for term in ("xterm", "tmux-256color"):
            for path in self.folder.iterdir():
                with self.subTest(term=term, name=path.name):
                    self.assertEqual(self.download(path, term), path.read_bytes())

    def test_directory_download_round_trips_through_upload(self):
        for term in ("xterm", "tmux-256color"):
            with self.subTest(term=term):
                archive = self.download(self.folder, term)
                destination = self.root / term
                destination.mkdir()
                # Match the terminal's 76-column encoding after CR-to-LF translation.
                stanza = b"ok\n" + base64.encodebytes(archive) + b"\n"
                result = self.run_tool("it2ul", destination, data=stanza)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertTrue(result.stdout.startswith(b"\x1b]1337;RequestUpload=format=tgz;version="))
                self.assertTrue(result.stdout.endswith(b"\x07"))
                recovered = destination / self.folder.name
                self.assertEqual({p.name: p.read_bytes() for p in recovered.iterdir()},
                                 {p.name: p.read_bytes() for p in self.folder.iterdir()})

    def test_missing_final_blank_line_does_not_replace_existing_files(self):
        archive = self.download(self.folder, "xterm")
        self.payload.write_bytes(b"preserve me")
        # Even a fully decodable archive is incomplete until the empty line arrives.
        result = self.run_tool("it2ul", self.root, data=b"ok\n" + base64.encodebytes(archive))
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.payload.read_bytes(), b"preserve me")


if __name__ == "__main__":
    unittest.main()
