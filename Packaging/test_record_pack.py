"""Tests for the hit detection and pack writing of Packaging/record-pack.py."""

from array import array
import importlib.util
import json
import math
from pathlib import Path
import random
import tempfile
import unittest
import wave


_spec = importlib.util.spec_from_file_location("record_pack", Path(__file__).with_name("record-pack.py"))
record_pack = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(record_pack)

SAMPLE_RATE = 48_000
LAYOUTS = Path(__file__).with_name("layouts")


def burst(peak, decay_ms, length_ms=None, frequency=2_000):
    """Tone with an exponential decay, starting at `peak`."""
    length_ms = length_ms or 6 * decay_ms
    frames = SAMPLE_RATE * length_ms // 1_000
    decay = SAMPLE_RATE * decay_ms / 1_000
    return array("f", (
        peak * math.exp(-i / decay) * math.sin(2 * math.pi * frequency * i / SAMPLE_RATE)
        for i in range(frames)
    ))


def recording(hits, release_ms=120, spacing_ms=600, noise=0.0005):
    """Low noise with `hits` presses, each followed by a quieter release after `release_ms`."""
    generator = random.Random(7)
    frames = SAMPLE_RATE * (300 + hits * spacing_ms) // 1_000
    samples = array("f", (generator.uniform(-noise, noise) for _ in range(frames)))

    def add(clip, at_ms):
        start = SAMPLE_RATE * at_ms // 1_000
        for i, value in enumerate(clip):
            samples[start + i] += value

    for hit in range(hits):
        press = 200 + hit * spacing_ms
        add(burst(peak=0.6, decay_ms=6), press)
        if release_ms is not None:
            add(burst(peak=0.2, decay_ms=4, frequency=3_000), press + release_ms)
    return samples


class HitDetectionTests(unittest.TestCase):
    def test_detects_press_and_release_pairs(self):
        hits = record_pack.detect_hits(recording(6))
        self.assertEqual(len(hits), 6)
        for index, (press, release) in enumerate(hits):
            self.assertAlmostEqual(press / SAMPLE_RATE * 1_000, 200 + index * 600, delta=2)
            self.assertIsNotNone(release)
            self.assertAlmostEqual((release - press) / SAMPLE_RATE * 1_000, 120, delta=2)

    def test_count_mismatch_is_an_error(self):
        with self.assertRaises(SystemExit) as error:
            record_pack.cut_clips(recording(5), ["KeyA", "KeyB"], takes=3)
        self.assertIn("esperaba 6, encontré 5", str(error.exception))

    def test_press_without_release(self):
        hits = record_pack.detect_hits(recording(3, release_ms=None))
        self.assertEqual([release for _, release in hits], [None, None, None])

    def test_sound_after_400_ms_is_the_next_press(self):
        hits = record_pack.detect_hits(recording(2, release_ms=450, spacing_ms=1_000))
        self.assertEqual(len(hits), 4)
        self.assertTrue(all(release is None for _, release in hits))

    def test_digital_silence_does_not_break_the_noise_floor(self):
        hits = record_pack.detect_hits(recording(2, noise=0))
        self.assertEqual(len(hits), 2)


class ClipTests(unittest.TestCase):
    def test_takes_are_numbered_per_name_in_layout_order(self):
        clips = record_pack.cut_clips(recording(4), ["KeyA", "KeyB"], takes=2)
        self.assertEqual(sorted(clips), sorted([
            "down-KeyA-0", "down-KeyA-1", "down-KeyB-0", "down-KeyB-1",
            "up-KeyA-0", "up-KeyA-1", "up-KeyB-0", "up-KeyB-1",
        ]))
        # The press clip stops before its release starts.
        self.assertLess(len(clips["down-KeyA-0"]), SAMPLE_RATE * 120 // 1_000)

    def test_extras_use_their_own_names_and_one_shots_have_no_release(self):
        clips = record_pack.cut_clips(recording(3), ["click-primary", "scroll", "ding"], takes=1)
        self.assertEqual(sorted(clips), ["click-primary-down-0", "click-primary-up-0", "ding-0", "scroll-0"])

    def test_ding_keeps_its_ring(self):
        samples = recording(0) + burst(peak=0.5, decay_ms=300, length_ms=1_500) + recording(0)
        clips = record_pack.cut_clips(samples, ["ding"], takes=1)
        self.assertGreater(len(clips["ding-0"]), SAMPLE_RATE)


class LayoutTests(unittest.TestCase):
    def test_unknown_names_are_rejected(self):
        with tempfile.TemporaryDirectory() as folder:
            layout = Path(folder) / "layout.txt"
            layout.write_text("KeyA\n../KeyB\n")
            with self.assertRaises(SystemExit):
                record_pack.read_layout(layout)

    def test_comments_and_blank_lines_are_skipped(self):
        with tempfile.TemporaryDirectory() as folder:
            layout = Path(folder) / "layout.txt"
            layout.write_text("# fila base\nKeyA\n\n  KeyS  \n")
            self.assertEqual(record_pack.read_layout(layout), ["KeyA", "KeyS"])

    def test_bundled_layouts_only_name_known_keys_and_extras(self):
        ansi = record_pack.read_layout(LAYOUTS / "teclado-ansi.txt")
        self.assertEqual(len(ansi), len(set(ansi)))
        self.assertTrue({"Escape", "KeyA", "Space", "Enter", "ArrowUp", "Numpad0", "NumpadEnter"} <= set(ansi))
        self.assertEqual(record_pack.read_layout(LAYOUTS / "extras.txt"),
                         ["click-primary", "click-secondary", "scroll", "ding"])


class WriteTests(unittest.TestCase):
    def test_writes_calibrated_wavs_and_pack_json(self):
        with tempfile.TemporaryDirectory() as folder:
            target = Path(folder) / "mipack"
            clips = record_pack.cut_clips(recording(4), ["KeyA", "KeyS"], takes=2)
            record_pack.write_output(target, clips, {"id": "mipack", "title": "Mi pack", "detail": "", "color": "808080"})
            info = json.loads((target / "pack.json").read_text())
            self.assertEqual((info["id"], info["title"], info["releases"]), ("mipack", "Mi pack", True))
            with wave.open(str(target / "down-KeyA-0.wav")) as sample:
                self.assertEqual(sample.getparams()[:3], (1, 2, SAMPLE_RATE))
            # Home-row keys also provide the generic fallback.
            self.assertTrue((target / "down-standard-0.wav").exists())

    def test_extras_only_output_has_no_pack_json(self):
        with tempfile.TemporaryDirectory() as folder:
            target = Path(folder) / "extras"
            clips = record_pack.cut_clips(recording(2), ["click-primary", "scroll"], takes=1)
            record_pack.write_output(target, clips, {})
            self.assertFalse((target / "pack.json").exists())
            self.assertEqual(sorted(path.name for path in target.iterdir()),
                             ["click-primary-down-0.wav", "click-primary-up-0.wav", "scroll-0.wav"])

    def test_pack_id_must_match_the_folder(self):
        with tempfile.TemporaryDirectory() as folder:
            clips = record_pack.cut_clips(recording(1), ["KeyA"], takes=1)
            with self.assertRaises(SystemExit):
                record_pack.write_output(Path(folder) / "mipack", clips, {"id": "otro"})


if __name__ == "__main__":
    unittest.main()
