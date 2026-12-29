"""Use the same image and audio encoders as the island, in a private home."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile

from PIL import Image, PngImagePlugin

HELPER = Path(__file__).resolve().parents[2] / "desktop/quickshell/scripts/shelf-actions.py"


class ShelfActions(unittest.TestCase):
    def setUp(self):
        private = tempfile.TemporaryDirectory()
        self.addCleanup(private.cleanup)
        self.home = Path(private.name)
        self.downloads = self.home / "My Downloads"
        self.downloads.mkdir()
        (self.home / "user-dirs.dirs").write_text('XDG_DOWNLOAD_DIR="$HOME/My Downloads"\n')

    def act(self, action, *paths, error=None):
        env = dict(os.environ, HOME=str(self.home), XDG_CONFIG_HOME=str(self.home))
        result = subprocess.run([sys.executable, "-B", HELPER, action, *paths], env=env,
                                capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 1 if error else 0, result.stderr + result.stdout)
        self.assertFalse(list(self.downloads.glob(".shelf-*")))
        if error:
            self.assertEqual(json.loads(result.stdout), {"error": error})
            return None
        path = Path(json.loads(result.stdout)["path"])
        self.assertEqual(path.parent, self.downloads)
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        return path

    def test_strip_and_convert_leave_the_original_and_other_copies_alone(self):
        source = self.home / "a #? % ' 名.png"
        image = Image.new("RGBA", (32, 16), (0, 0, 0, 0))
        meta = PngImagePlugin.PngInfo()
        meta.add_text("Author", "Private")
        image.save(source, pnginfo=meta)
        before = source.read_bytes()
        stripped = self.act("strip", source)
        with Image.open(stripped) as clean:
            self.assertNotIn("Author", clean.info)
            self.assertEqual(clean.getpixel((0, 0)), (0, 0, 0, 0))
        jpg = self.act("jpg", source)
        with Image.open(jpg) as flat:
            self.assertEqual(flat.getpixel((0, 0)), (255, 255, 255))
        prior = self.downloads / (source.stem + ".webp")
        prior.write_bytes(b"keep")
        self.assertEqual(self.act("webp", source).name, source.stem + " (2).webp")
        self.assertEqual(prior.read_bytes(), b"keep")
        self.assertEqual(source.read_bytes(), before)

    def test_orientation_is_applied_before_metadata_is_removed(self):
        source = self.home / "camera.jpeg"
        exif = Image.Exif()
        exif[274] = 6
        exif[315] = "Private"
        Image.new("RGB", (20, 10)).save(source, exif=exif)
        with Image.open(self.act("strip", source)) as clean:
            self.assertEqual(clean.size, (10, 20))
            self.assertFalse(clean.getexif())

    def test_compression_only_publishes_a_smaller_picture(self):
        photo = self.home / "photo.bmp"
        Image.new("RGB", (100, 100), "green").save(photo)
        result = self.act("smaller", photo)
        self.assertLess(result.stat().st_size, photo.stat().st_size)
        self.act("smaller", result, error="size")
        self.assertEqual(list(self.downloads.iterdir()), [result])

    def test_no_partial_output_for_bad_input_or_unintended_frame_loss(self):
        photo = self.home / "bad.png"
        photo.write_text("not a picture")
        self.act("png", photo, error="file")
        self.act("strip", photo, photo, error="selection")
        self.act("unknown", photo, error="selection")
        gif = self.home / "moving.gif"
        Image.new("RGB", (8, 8)).save(gif, save_all=True, append_images=[Image.new("RGB", (8, 8), "red")])
        self.act("png", gif, error="animated")
        self.assertFalse(list(self.downloads.iterdir()))

    def test_zip_preserves_folders_and_deduplicates_names(self):
        folder = self.home / "Notes"
        (folder / "Empty").mkdir(parents=True)
        note = folder / "draft.txt"
        note.write_text("First")
        other = self.home / note.name
        other.write_text("Other")
        with zipfile.ZipFile(self.act("zip", folder, note, other)) as bundle:
            self.assertCountEqual(bundle.namelist(), ["Notes/", "Notes/Empty/", "Notes/draft.txt",
                                                     "draft.txt", "draft (2).txt"])
            self.assertEqual(bundle.read("draft.txt"), b"First")
            self.assertEqual(bundle.read("draft (2).txt"), b"Other")
        with zipfile.ZipFile(self.act("zip", self.downloads)) as bundle:
            self.assertCountEqual(bundle.namelist(), ["My Downloads/", "My Downloads/Archive.zip"])

    def test_zip_never_follows_links_or_opens_special_files(self):
        folder = self.home / "folder"
        folder.mkdir()
        link = folder / "loop"
        link.symlink_to(folder)
        self.act("zip", folder, error="special")
        self.act("zip", link, error="special")
        link.unlink()
        os.mkfifo(link)
        self.act("zip", folder, error="special")
        self.assertFalse(list(self.downloads.iterdir()))

    def test_audio_and_video(self):
        video = self.home / "video.mkv"
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=128x96",
                        "-f", "lavfi", "-i", "sine", "-t", "0.5", "-c:v", "ffv1", "-c:a", "pcm_s16le",
                        video], check=True, timeout=15)
        for action, expected in (("mp3", ["audio"]), ("mp4", ["video", "audio"]),
                                 ("smaller", ["video", "audio"])):
            result = self.act(action, video)
            kinds = subprocess.check_output(["ffprobe", "-v", "error", "-show_entries",
                                             "stream=codec_type", "-of", "csv=p=0", result], text=True)
            self.assertCountEqual(kinds.split(), expected)
        silent = self.home / "silent.mp4"
        subprocess.run(["ffmpeg", "-v", "error", "-i", video, "-an", silent], check=True, timeout=15)
        self.act("mp3", silent, error="audio")


if __name__ == "__main__":
    unittest.main()
