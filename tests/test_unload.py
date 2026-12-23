"""Runs the built app's importer (Unload --watch) against fake cards in a temporary folder.

    make test        (builds the app first)
"""
import json
import os
import subprocess
import tempfile
import unittest

APP = os.environ.get("UNLOAD_TEST_APP") or os.path.join(
    os.path.dirname(__file__), "..", "build", "Unload.app", "Contents", "MacOS", "Unload")


class UnloadTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = self.tmp.name
        self.volumes = os.path.join(root, "Volumes")
        self.dest = os.path.join(root, "Projects")
        self.support = os.path.join(root, "Support")
        os.makedirs(self.volumes)
        os.makedirs(self.support)
        self.config({})

    def tearDown(self):
        self.tmp.cleanup()

    def config(self, extra):
        c = {"destination": self.dest, "subfolders": ["Footage", "Audio"], "video_folder": "Footage",
             "audio_folder": "Audio", "date_format": "YYYY-MM-DD"}
        c.update(extra)
        with open(os.path.join(self.support, "config.json"), "w") as f:
            json.dump(c, f)

    def file(self, card, path, data, day="2026-12-18"):
        p = os.path.join(self.volumes, card, path)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "wb") as f:
            f.write(data)
        import datetime
        t = datetime.datetime.fromisoformat(day + "T12:00:00").timestamp()
        os.utime(p, (t, t))
        return p

    def run_import(self, answer="Test Shoot"):
        env = dict(os.environ, UNLOAD_VOLUMES=self.volumes, UNLOAD_ANSWER=answer,
                   UNLOAD_SUPPORT=self.support)
        r = subprocess.run([APP, "--watch"], env=env, capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout

    def read(self, *parts):
        with open(os.path.join(self.dest, *parts), "rb") as f:
            return f.read()

    def test_sony_card(self):
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"mp4 one")
        self.file("A001", "A001ABCD_CINE/Clip/A001C001/A001C001_x.mxf", b"xocn one")
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001M01.XML", b"sidecar")
        out = self.run_import()
        project = "2026-12-18_Test-Shoot"
        self.assertEqual(self.read(project, "Footage", "C0001.MP4"), b"mp4 one")
        self.assertEqual(self.read(project, "Footage", "A001C001_x.mxf"), b"xocn one")
        self.assertEqual(self.read(project, "Footage", "C0001M01.XML"), b"sidecar")     # metadata is on by default
        self.assertTrue(any(f.startswith("Import Log") for f in os.listdir(os.path.join(self.dest, project))))
        self.assertIn("A001 is safe to format", out)
        self.assertIn("No New Clips", self.run_import())     # second time: nothing new

    def test_action_cam_names_repeat(self):
        self.file("GOPRO", "DCIM/100GOPRO/GX010001.MP4", b"first card")
        self.run_import()
        os.remove(os.path.join(self.volumes, "GOPRO", "DCIM/100GOPRO/GX010001.MP4"))
        self.file("GOPRO", "DCIM/100GOPRO/GX010001.MP4", b"second card!")
        self.run_import()
        folder = os.path.join("2026-12-18_Test-Shoot", "Footage")
        self.assertEqual(self.read(folder, "GX010001.MP4"), b"first card")
        self.assertEqual(self.read(folder, "GX010001_2.MP4"), b"second card!")
        self.assertIn("No New Clips", self.run_import())

    def test_cameras_can_be_turned_off(self):
        self.file("CARD", "DCIM/100MEDIA/DJI_0001.MP4", b"drone")
        self.config({"cameras": ["sony"]})
        self.assertNotIn("RESULT", self.run_import())
        self.assertFalse(os.path.exists(self.dest))

    def test_audio_and_day_folders_and_date_style(self):
        self.config({"cameras": ["audio", "dcim"], "day_folders": True, "date_format": "DD-MM-YYYY"})
        self.file("ZOOM", "FOLDER01/ZOOM0001.WAV", b"audio", day="2026-12-17")
        self.file("ZOOM", "DCIM/100MEDIA/clip.mov", b"video", day="2026-12-18")
        self.run_import()
        project = "17-12-2026_Test-Shoot"
        self.assertEqual(self.read(project, "Audio", "17-12-2026", "ZOOM0001.WAV"), b"audio")
        self.assertEqual(self.read(project, "Footage", "18-12-2026", "clip.mov"), b"video")

    def test_custom_camera(self):
        self.config({"cameras": [], "custom_cameras": [
            {"name": "My recorder", "rules": [{"folders": ["RECORDINGS"], "ext": ["MKV"]}]}]})
        self.file("REC", "RECORDINGS/take1.mkv", b"mkv")
        self.run_import("no date")
        self.assertEqual(self.read("2026-12-18_No-Date", "Footage", "take1.mkv"), b"mkv")

    def test_skip_and_ignored_drives(self):
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"x")
        self.assertIn("skipped by user", self.run_import("SKIP"))
        self.config({"ignore_drives": ["A001"]})
        self.assertNotIn("A001", self.run_import())

    def test_no_destination_chosen(self):
        self.config({"destination": ""})
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"x")
        self.assertIn("Choose Where Clips Go", self.run_import())

    def test_destination_drive_is_never_a_card(self):
        self.dest = os.path.join(self.volumes, "SSD", "Projects")
        self.config({})
        self.file("SSD", "Projects/old/Footage/C0001.MP4", b"x")
        self.file("SSD", "PRIVATE/M4ROOT/CLIP/C0002.MP4", b"y")
        self.assertNotIn("RESULT", self.run_import())

    def test_bad_settings_fall_back_safely(self):
        self.config({"video_folder": "../../escaped", "subfolders": ["Footage", "/abs"], "date_format": "%Y/%m",
                     "auto_import_seconds": "soon", "ignore_drives": "A001",
                     "custom_cameras": [{"name": "broken"}, {"rules": [{"folders": ["X"], "ext": []}]}]})
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"mp4")
        out = self.run_import()
        self.assertIn("isn't valid", out)
        self.assertEqual(self.read("2026-12-18_Test-Shoot", "Video", "C0001.MP4"), b"mp4")   # the default folder
        self.assertFalse(os.path.exists(os.path.join(self.tmp.name, "escaped")))

    def test_log_cells_cannot_be_formulas(self):
        self.file("A001", "PRIVATE/M4ROOT/CLIP/=HYPERLINK(1).MP4", b"x")
        self.run_import()
        project = os.path.join(self.dest, "2026-12-18_Test-Shoot")
        log = next(f for f in os.listdir(project) if f.startswith("Import Log"))
        with open(os.path.join(project, log)) as f:
            text = f.read()
        self.assertIn("'=HYPERLINK(1).MP4", text)
        self.assertNotIn(",=HYPERLINK", text)
        self.assertFalse(text.split("\n")[1].startswith("="))

    def test_big_clip_copied_exactly_with_its_date(self):
        data = os.urandom(20 * 1024 * 1024 + 123)        # several copy chunks, not a round size
        src = self.file("A001", "PRIVATE/M4ROOT/CLIP/C0009.MP4", data)
        self.run_import()
        out = os.path.join(self.dest, "2026-12-18_Test-Shoot", "Footage", "C0009.MP4")
        self.assertEqual(self.read(out), data)
        self.assertEqual(os.stat(out).st_mtime, os.stat(src).st_mtime)

    def test_half_finished_copies_are_cleaned_up(self):
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"mp4")
        stale = os.path.join(self.dest, "old", "Footage", ".C0001.MP4.importing")
        os.makedirs(os.path.dirname(stale))
        open(stale, "wb").close()
        self.run_import()
        self.assertFalse(os.path.exists(stale))
        self.assertEqual(self.read("2026-12-18_Test-Shoot", "Footage", "C0001.MP4"), b"mp4")

    def test_same_clip_already_filed_elsewhere_is_skipped(self):
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"one")
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0002.MP4", b"two")
        os.makedirs(os.path.join(self.dest, "Earlier", "Footage"))
        with open(os.path.join(self.dest, "Earlier", "Footage", "C0001.MP4"), "wb") as f:
            f.write(b"one")
        out = self.run_import()
        self.assertIn("1 clip already there matches the card too", out)
        self.assertFalse(os.path.exists(os.path.join(self.dest, "2026-12-18_Test-Shoot", "Footage", "C0001.MP4")))
        self.assertEqual(self.read("2026-12-18_Test-Shoot", "Footage", "C0002.MP4"), b"two")

    def backdate(self, root):
        """Makes every folder under root look untouched for a while, so a saved scan keeps it."""
        for d, _, _ in os.walk(root):
            os.utime(d, (1767225600, 1767225600))

    def test_saved_scan_still_checks_each_clip(self):
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"one")
        self.run_import()
        self.backdate(self.dest)
        self.assertIn("No New Clips", self.run_import())        # saves the scan
        self.assertTrue(os.listdir(os.path.join(self.support, "scans")))
        # the copy changes in place: its folder looks the same, but the clip isn't really there any more
        clip = os.path.join(self.dest, "2026-12-18_Test-Shoot", "Footage", "C0001.MP4")
        with open(clip, "r+b") as f:
            f.truncate(1)
        self.backdate(self.dest)
        self.assertNotIn("No New Clips", self.run_import())
        self.assertEqual(self.read("2026-12-18_Test-Shoot", "Footage", "C0001_2.MP4"), b"one")

    def test_clip_moved_after_saved_scan_is_still_found(self):
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"one")
        self.run_import()
        self.backdate(self.dest)
        self.run_import()                                       # saves the scan
        os.makedirs(os.path.join(self.dest, "Archive", "Old"))
        os.rename(os.path.join(self.dest, "2026-12-18_Test-Shoot", "Footage", "C0001.MP4"),
                  os.path.join(self.dest, "Archive", "Old", "C0001.MP4"))
        self.assertIn("No New Clips", self.run_import())
        # and a clip removed since the last scan is copied again
        os.remove(os.path.join(self.dest, "Archive", "Old", "C0001.MP4"))
        self.backdate(self.dest)
        self.assertNotIn("No New Clips", self.run_import())
        self.assertEqual(self.read("2026-12-18_Test-Shoot", "Footage", "C0001.MP4"), b"one")

    def test_broken_saved_scan_is_ignored(self):
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"one")
        self.run_import()
        self.backdate(self.dest)
        self.run_import()
        scans = os.path.join(self.support, "scans")
        for name in os.listdir(scans):
            with open(os.path.join(scans, name), "w") as f:
                f.write("{not json")
        self.assertIn("No New Clips", self.run_import())

    def test_same_name_and_size_but_different_is_copied_after_all(self):
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"one")
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0002.MP4", b"two")
        os.makedirs(os.path.join(self.dest, "Earlier"))
        with open(os.path.join(self.dest, "Earlier", "C0001.MP4"), "wb") as f:
            f.write(b"0ne")                                     # the same name and size, but damaged
        out = self.run_import()
        self.assertIn("2 clips were copied", out)
        self.assertNotIn("matches the card", out)
        self.assertIn("safe to format", out)
        self.assertEqual(self.read("2026-12-18_Test-Shoot", "Footage", "C0001.MP4"), b"one")
        with open(os.path.join(self.dest, "Earlier", "C0001.MP4"), "rb") as f:
            self.assertEqual(f.read(), b"0ne")                  # never touched

    def test_any_matching_copy_is_enough(self):
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"one")
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0002.MP4", b"two")
        for folder, data in (("A", b"0ne"), ("B", b"one"), ("C", b"1ne")):
            os.makedirs(os.path.join(self.dest, folder))
            with open(os.path.join(self.dest, folder, "C0001.MP4"), "wb") as f:
                f.write(data)
        self.assertIn("1 clip already there matches the card too", self.run_import())

    def test_clip_that_cannot_be_compared_is_not_called_safe(self):
        clip = self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"one")
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0002.MP4", b"two")
        os.makedirs(os.path.join(self.dest, "Earlier"))
        with open(os.path.join(self.dest, "Earlier", "C0001.MP4"), "wb") as f:
            f.write(b"one")
        os.chmod(clip, 0)
        out = self.run_import()
        self.assertIn("Don’t format A001 yet", out)
        self.assertIn("1 file already there wasn’t compared", out)
        self.assertNotIn("safe to format", out)

    # ---------- the window ----------

    def test_stop_then_try_again(self):
        """A stand-in window presses Stop, then Try Again; the second try goes to the same project and finishes."""
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"one")
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0002.MP4", b"two")
        window, seen = os.path.join(self.tmp.name, "window.py"), os.path.join(self.tmp.name, "seen.jsonl")
        with open(window, "w") as f:
            f.write(f"""#!/usr/bin/env python3
import json, shutil, sys
def say(action, value=""): print(json.dumps({{"action": action, "value": value}}), flush=True)
for line in sys.stdin:
    m = json.loads(line)
    if m["type"] == "progress": continue
    open({seen!r}, "a").write(json.dumps(m) + "\\n")
    if m["type"] == "ask": say("stop"); say("new", "Test Shoot")
    elif not m["ok"]: say("retry", m["eject"])
    else: shutil.rmtree({os.path.join(self.volumes, "A001")!r}); break
""")
        os.chmod(window, 0o755)
        env = dict(os.environ, UNLOAD_VOLUMES=self.volumes, UNLOAD_SUPPORT=self.support, UNLOAD_WINDOW=window)
        env.pop("UNLOAD_ANSWER", None)
        r = subprocess.run([APP, "--watch"], env=env, capture_output=True, text=True, timeout=40)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(seen) as f:
            messages = [json.loads(line) for line in f]
        self.assertEqual([m["type"] for m in messages], ["ask", "finish", "finish"], r.stdout)     # asked only once
        self.assertEqual(messages[1]["title"], "Don’t format A001 yet")
        self.assertIn("Try Again", messages[1]["next"])
        self.assertEqual(messages[2]["title"], "A001 is safe to format")
        self.assertEqual(self.read("2026-12-18_Test-Shoot", "Footage", "C0002.MP4"), b"two")

    # ---------- several things at once ----------

    def leftovers(self, *roots):
        return [f for root in roots for _, _, files in os.walk(root) for f in files if f.endswith(".importing")]

    def while_copying(self, folder, name, act):
        """Runs an import, and calls act(path) once 16 MB of a clip have been written to folder."""
        import threading, time
        done = []
        def watch():
            path = os.path.join(folder, "2026-12-18_Test-Shoot", "Footage", "." + name + ".importing")
            end = time.time() + 30
            while time.time() < end and not done:
                try:
                    if os.path.getsize(path) >= 16 << 20:
                        act(path)
                        done.append(True)
                except OSError: pass
        t = threading.Thread(target=watch)
        t.start()
        out = self.run_import()
        acted = bool(done)
        done.append(False)
        t.join()
        self.assertTrue(acted, "the copy finished before the test could interfere")
        return out

    def test_photos_with_the_same_name_copied_side_by_side(self):
        backup = os.path.join(self.tmp.name, "Backup")
        os.makedirs(backup)
        self.config({"backup_destination": backup, "copy_extras": True})
        want = []
        for n in range(1, 41):
            for folder in ("100MSDCF", "101MSDCF"):             # the camera started counting again
                data = os.urandom(50_000 + n)
                self.file("A001", f"DCIM/{folder}/DSC{n:05}.JPG", data)
                want.append(data)
            raw = os.urandom(90_000 + n)
            self.file("A001", f"DCIM/100MSDCF/DSC{n:05}.ARW", raw)
            want.append(raw)
            self.file("A001", f"DCIM/100MSDCF/DSC{n:05}.XMP", b"<xmp %d/>" % n)       # shared by the RAW and the JPEG
        out = self.run_import()
        self.assertIn("120 photos were copied", out)
        self.assertIn("safe to format", out)
        for root in (self.dest, backup):
            folder = os.path.join(root, "2026-12-18_Test-Shoot", "Photos")
            files = {}
            for name in os.listdir(folder):
                with open(os.path.join(folder, name), "rb") as f:
                    files[name] = f.read()
            self.assertEqual(sorted(d for f, d in files.items() if not f.endswith(".XMP")), sorted(want))
            self.assertEqual(sorted(f for f in files if f.endswith(".XMP")), [f"DSC{n:05}.XMP" for n in range(1, 41)])
        self.assertEqual(self.leftovers(self.dest, backup), [])

    def test_damaged_copy_on_either_drive_is_caught(self):
        """The second drive's copy is changed after it was written: the read-back must notice."""
        backup = os.path.join(self.tmp.name, "Backup")
        os.makedirs(backup)
        self.config({"backup_destination": backup})
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", os.urandom(1 << 20) * 400)
        for folder in (backup, self.dest):
            def damage(path):
                with open(path, "r+b") as f:
                    f.seek(12345)
                    byte = f.read(1)
                    f.seek(12345)
                    f.write(bytes([byte[0] ^ 1]))
            out = self.while_copying(folder, "C0001.MP4", damage)
            self.assertIn("didn’t match the card", out)
            self.assertIn("Don’t format A001 yet", out)
            self.assertNotIn("safe to format", out)
            self.assertEqual(self.leftovers(self.dest, backup), [])
        self.assertIn("safe to format", self.run_import())      # and nothing is in the way of trying again

    def test_card_pulled_while_copying(self):
        for n in (1, 2, 3):
            self.file("A001", f"PRIVATE/M4ROOT/CLIP/C000{n}.MP4", os.urandom(1 << 20) * 300)
        for n in range(20):
            self.file("A001", f"DCIM/100MSDCF/DSC{n:05}.JPG", b"jpeg %d" % n)
        out = self.while_copying(self.dest, "C0001.MP4",
                                 lambda _: os.rename(os.path.join(self.volumes, "A001"), os.path.join(self.tmp.name, "gone")))
        self.assertIn("The card was disconnected", out)
        self.assertIn("Don’t format A001 yet", out)
        self.assertNotIn("safe to format", out)
        self.assertEqual(self.leftovers(self.dest), [])

    # ---------- backup drive ----------

    def test_backup_gets_every_clip_too(self):
        backup = os.path.join(self.tmp.name, "Backup")
        os.makedirs(backup)
        self.config({"backup_destination": backup})
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"mp4 one")
        out = self.run_import()
        for root in (self.dest, backup):
            with open(os.path.join(root, "2026-12-18_Test-Shoot", "Footage", "C0001.MP4"), "rb") as f:
                self.assertEqual(f.read(), b"mp4 one")
        self.assertIn("copied to", out)
        self.assertIn("safe to format", out)

    def test_missing_backup_is_caught_up_later(self):
        backup = os.path.join(self.volumes, "BACKUP", "Projects")      # on a drive that isn't connected
        self.config({"backup_destination": backup})
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"x")
        out = self.run_import()
        self.assertIn("Don’t format A001 yet", out)
        self.assertIn("backup drive", out)
        self.assertNotIn("safe to format", out)
        # now the backup is connected (an existing folder): only the backup copy is made
        os.makedirs(backup)
        out = self.run_import()
        self.assertIn("1 new (with backup)", out)
        with open(os.path.join(backup, "2026-12-18_Test-Shoot", "Footage", "C0001.MP4"), "rb") as f:
            self.assertEqual(f.read(), b"x")
        self.assertIn("No New Clips", self.run_import())

    def test_backup_drive_is_never_a_card(self):
        self.config({"backup_destination": os.path.join(self.volumes, "BACKUP", "Projects")})
        self.file("BACKUP", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"y")
        self.assertNotIn("RESULT", self.run_import())

    # ---------- metadata and proxies ----------

    def test_sony_metadata_and_proxy(self):
        self.config({"copy_extras": True})
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"clip")
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001M01.XML", b"<xml/>")
        self.file("A001", "PRIVATE/M4ROOT/SUB/C0001S03.MP4", b"proxy")
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0002M01.XML", b"other clip's")
        self.run_import()
        footage = os.path.join("2026-12-18_Test-Shoot", "Footage")
        self.assertEqual(self.read(footage, "C0001M01.XML"), b"<xml/>")
        self.assertEqual(self.read(footage, "Proxy", "C0001.MP4"), b"proxy")
        self.assertFalse(os.path.exists(os.path.join(self.dest, footage, "C0002M01.XML")))

    def test_dji_and_gopro_extras(self):
        self.config({"copy_extras": True})
        self.file("DRONE", "DCIM/100MEDIA/DJI_0001.MP4", b"dji")
        self.file("DRONE", "DCIM/100MEDIA/DJI_0001.SRT", b"gps")
        self.file("DRONE", "DCIM/100MEDIA/DJI_0001.LRF", b"dji proxy")
        self.file("GOPRO", "DCIM/100GOPRO/GX010001.MP4", b"gopro")
        self.file("GOPRO", "DCIM/100GOPRO/GL010001.LRV", b"gopro proxy")
        self.file("GOPRO", "DCIM/100GOPRO/GX010001.THM", b"thumb")
        self.run_import()
        footage = os.path.join("2026-12-18_Test-Shoot", "Footage")
        self.assertEqual(self.read(footage, "DJI_0001.SRT"), b"gps")
        self.assertEqual(self.read(footage, "Proxy", "DJI_0001.mp4"), b"dji proxy")
        self.assertEqual(self.read(footage, "Proxy", "GX010001.mp4"), b"gopro proxy")
        self.assertEqual(self.read(footage, "GX010001.THM"), b"thumb")

    def test_extras_on_by_default_and_can_be_turned_off(self):
        self.file("DRONE", "DCIM/100MEDIA/DJI_0001.MP4", b"dji")
        self.file("DRONE", "DCIM/100MEDIA/DJI_0001.SRT", b"gps")
        self.run_import()
        self.assertTrue(os.path.exists(os.path.join(self.dest, "2026-12-18_Test-Shoot", "Footage", "DJI_0001.SRT")))
        self.config({"copy_extras": False})
        self.file("DRONE2", "DCIM/100MEDIA/DJI_0002.MP4", b"dji2")
        self.file("DRONE2", "DCIM/100MEDIA/DJI_0002.SRT", b"gps2")
        self.run_import()
        found = [f for _, _, files in os.walk(self.dest) for f in files]
        self.assertIn("DJI_0002.MP4", found)
        self.assertNotIn("DJI_0002.SRT", found)

    # ---------- DaVinci Resolve ----------

    def test_resolve_gets_clips_in_bins_with_proxies(self):
        self.config({"resolve_project": True, "copy_extras": True, "day_folders": True, "cameras": ["dcim", "audio"]})
        self.file("DRONE", "DCIM/100MEDIA/DJI_0001.MP4", b"dji")
        self.file("DRONE", "DCIM/100MEDIA/DJI_0001.LRF", b"dji proxy")
        self.file("DRONE", "ZOOM0001.WAV", b"audio")
        out = self.run_import()
        self.assertIn("RESOLVE: 2026-12-18_Test-Shoot", out)
        self.assertIn("Footage/2026-12-18/DJI_0001.MP4 +proxy", out)
        self.assertIn("Audio/2026-12-18/ZOOM0001.WAV", out)
        self.assertIn("DaVinci Resolve project", out)

    def test_resolve_is_off_unless_turned_on(self):
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"x")
        self.assertNotIn("RESOLVE", self.run_import())

    # ---------- the current shoot ----------

    def test_next_card_offers_the_current_shoot(self):
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"a cam")
        self.run_import("Coffee Shop")
        os.rename(os.path.join(self.volumes, "A001"), os.path.join(self.tmp.name, "A001-ejected"))
        self.file("B001", "PRIVATE/M4ROOT/CLIP/C0002.MP4", b"b cam")
        out = self.run_import("CURRENT")
        self.assertIn("current shoot: 2026-12-18_Coffee-Shop", out)
        self.assertEqual(self.read("2026-12-18_Coffee-Shop", "Footage", "C0002.MP4"), b"b cam")
        with open(os.path.join(self.support, "last_import.json")) as f:
            self.assertEqual(json.load(f)["cards"], 2)

    def test_current_shoot_can_be_turned_off(self):
        self.config({"shoot_hours": 0})
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"a cam")
        self.run_import("Coffee Shop")
        os.rename(os.path.join(self.volumes, "A001"), os.path.join(self.tmp.name, "A001-ejected"))
        self.file("B001", "PRIVATE/M4ROOT/CLIP/C0002.MP4", b"b cam")
        self.assertIn("current shoot: none", self.run_import("CURRENT"))
        self.assertEqual(self.read("2026-12-18_Untitled-B001", "Footage", "C0002.MP4"), b"b cam")

    # ---------- photos ----------

    def test_raw_and_jpeg_photos_go_in_photos(self):
        self.file("A001", "DCIM/100MSDCF/DSC00001.ARW", b"raw")
        self.file("A001", "DCIM/100MSDCF/DSC00001.JPG", b"jpeg")
        self.file("A001", "DCIM/100CANON/IMG_0002.CR3", b"canon raw")
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"video")
        out = self.run_import()
        project = "2026-12-18_Test-Shoot"
        self.assertEqual(self.read(project, "Photos", "DSC00001.ARW"), b"raw")
        self.assertEqual(self.read(project, "Photos", "DSC00001.JPG"), b"jpeg")
        self.assertEqual(self.read(project, "Photos", "IMG_0002.CR3"), b"canon raw")
        self.assertEqual(self.read(project, "Footage", "C0001.MP4"), b"video")
        self.assertIn("1 clip and 3 photos were copied", out)

    def test_photos_can_be_turned_off(self):
        self.config({"cameras": ["sony"]})
        self.file("A001", "DCIM/100MSDCF/DSC00001.JPG", b"jpeg")
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"video")
        self.run_import()
        self.assertFalse(os.path.exists(os.path.join(self.dest, "2026-12-18_Test-Shoot", "Photos")))

    def test_photo_xmp_sidecar_and_day_folders(self):
        self.config({"copy_extras": True, "day_folders": True})
        self.file("A001", "DCIM/100NIKON/DSC_0001.NEF", b"nef")
        self.file("A001", "DCIM/100NIKON/DSC_0001.XMP", b"<xmp/>")
        self.run_import()
        folder = os.path.join("2026-12-18_Test-Shoot", "Photos", "2026-12-18")
        self.assertEqual(self.read(folder, "DSC_0001.NEF"), b"nef")
        self.assertEqual(self.read(folder, "DSC_0001.XMP"), b"<xmp/>")

    def test_lightroom_gets_photos_and_resolve_gets_clips(self):
        self.config({"lightroom": True, "resolve_project": True})
        self.file("A001", "DCIM/100MSDCF/DSC00001.ARW", b"raw")
        self.file("A001", "DCIM/100MSDCF/DSC00001.JPG", b"jpeg")
        self.file("A001", "PRIVATE/M4ROOT/CLIP/C0001.MP4", b"video")
        out = self.run_import()
        self.assertIn("LIGHTROOM: 2 photos", out)
        resolve = next(line for line in out.splitlines() if "RESOLVE:" in line)
        self.assertIn("C0001.MP4", resolve)
        self.assertNotIn("DSC00001", resolve)


if __name__ == "__main__":
    unittest.main()
