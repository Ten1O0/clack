"""Tests for the release audit of Packaging/prepare-recordings.py."""

from array import array
import importlib.util
import math
from pathlib import Path
import unittest


_spec = importlib.util.spec_from_file_location(
    "prepare_recordings", Path(__file__).with_name("prepare-recordings.py")
)
prepare_recordings = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(prepare_recordings)
release_has_transient = prepare_recordings.release_has_transient
select_releases = prepare_recordings.select_releases

SAMPLE_RATE = 48_000


def burst(peak, decay_ms, length_ms=None):
    """1 kHz tone with an exponential decay, starting at `peak`."""
    length_ms = length_ms or 6 * decay_ms
    frames = SAMPLE_RATE * length_ms // 1_000
    decay = SAMPLE_RATE * decay_ms / 1_000
    return array("f", (
        peak * math.exp(-i / decay) * math.sin(2 * math.pi * 1_000 * i / SAMPLE_RATE)
        for i in range(frames)
    ))


def silence(ms):
    return array("f", bytes(4 * (SAMPLE_RATE * ms // 1_000)))


class ReleaseAuditTests(unittest.TestCase):
    def test_new_transient_counts_as_release(self):
        press = burst(peak=0.6, decay_ms=8) + silence(ms=30)
        release = silence(ms=5) + burst(peak=0.15, decay_ms=5)
        self.assertTrue(release_has_transient(press, release))

    def test_decaying_tail_is_not_a_release(self):
        clip = burst(peak=0.6, decay_ms=40)
        press, release = clip[:len(clip)//2], clip[len(clip)//2:]
        self.assertFalse(release_has_transient(press, release))

    def test_transient_too_quiet_against_the_press_is_not_a_release(self):
        press = burst(peak=0.6, decay_ms=8) + silence(ms=30)
        release = silence(ms=5) + burst(peak=0.005, decay_ms=5)
        self.assertFalse(release_has_transient(press, release))


def audit(passing, failing):
    """Audit results in pack order: `passing` keys pass, `failing` keys do not."""
    return {**{code: True for code in passing}, **{code: False for code in failing}}


class ReleaseSelectionTests(unittest.TestCase):
    def test_exactly_seventy_percent_keeps_releases(self):
        keep, _ = select_releases(audit([f"Digit{i}" for i in range(7)], ["KeyQ", "KeyW", "KeyE"]))
        self.assertTrue(keep)

    def test_just_below_seventy_percent_drops_releases(self):
        valid = audit([f"Key{i}" for i in range(69)], [f"Other{i}" for i in range(31)])
        self.assertEqual(select_releases(valid), (False, []))

    def test_generic_release_prefers_the_home_row_in_its_order(self):
        valid = audit(["KeyQ", "KeyL", "KeyW", "KeyD", "KeyA", "KeyF", "KeyS", "KeyG", "KeyH"], ["KeyJ"])
        self.assertEqual(select_releases(valid), (True, ["KeyA", "KeyS", "KeyD", "KeyF", "KeyG"]))

    def test_generic_release_falls_back_to_other_valid_keys(self):
        valid = audit(["KeyQ", "KeyA", "KeyW", "KeyE", "KeyS", "KeyR", "KeyT"], ["KeyD", "KeyF", "KeyG"])
        self.assertEqual(select_releases(valid), (True, ["KeyA", "KeyS", "KeyQ", "KeyW", "KeyE"]))


class LayoutCodesTests(unittest.TestCase):
    def test_only_keys_with_a_mac_keycode_are_imported(self):
        codes = prepare_recordings.LAYOUT_CODES
        self.assertTrue({"KeyA", "Space", "Backspace", "Delete", "ShiftLeft", "ArrowUp", "Numpad0"} <= codes)
        self.assertFalse({"PrintScreen", "ScrollLock", "Pause", "../KeyA"} & codes)


if __name__ == "__main__":
    unittest.main()
