"""Prepare Recordings/extras (mouse clicks, scroll ticks and the typewriter ding) from the CC0
recordings linked in Creditos.txt."""

import argparse
import importlib.util
from pathlib import Path
import sys


def _load(module, file):
    spec = importlib.util.spec_from_file_location(module, Path(__file__).with_name(file))
    loaded = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(loaded)
    return loaded


record_pack = _load("record_pack", "record-pack.py")
prepare = record_pack.prepare

SOURCES_SHA256 = {
    # khenshom, "Computer mouse clicks and mouse wheel" (freesound 565202), HQ preview.
    "clicks": "ee0cba6f8ba354597001755cd6d2bf971b00be7d1bae019af635e58c9ff739dd",
    # _stubb, "typewriter-ding-near-mono" (freesound 406243), copy on Wikimedia Commons.
    "ding": "7e86d269c13cff5d8651718b39da728e612f22e58187780d6b098f9329d713eb",
}
# The clicks recording is free play, not a layout, so the takes are listed by hand: milliseconds
# of each press, its release and the next sound (where the release clip has to stop), as found
# by record-pack's onset detection. The source does not say which button is which. It has two
# kinds of click: a softer one (about -27 dBFS, used in double clicks) and a louder, brighter one
# (about -20 dBFS). The first is the primary button and the second the secondary one.
CLICKS = {
    "click-primary": [
        (350, 415, 1356), (1356, 1457, 3059), (16067, 16131, 16990),
        (18931, 19021, 20276), (32829, 32920, 34054), (37817, 37903, 38166),
    ],
    "click-secondary": [
        (3964, 4185, 5323), (5323, 5557, 6712), (9377, 9467, 10421), (28699, 28768, 29576),
    ],
}
# Single wheel steps: start of the tick and of the next sound. In the scrolling part (22–28 s)
# the ticks are the sounds of about -26 dBFS centred at 3.5–4 kHz, with 60 ms or more to the
# next one; the clicks in between are louder (-10 to -18 dBFS) and brighter (about 7 kHz).
SCROLL = [(22969, 23136), (23530, 23613), (24449, 24515), (24749, 24967), (25081, 25651), (25947, 26108)]
# A click or a tick is over in a few tens of ms: longer clips would catch the next mouse noise.
CLICK_MS = 100
TICK_MS = 120
PREROLL_MS = record_pack.PREROLL_MS
DESTINATION = prepare.DESTINATION / "extras"


def segment(samples, start_ms, end_ms):
    return prepare.segment(samples, start_ms - PREROLL_MS, end_ms - PREROLL_MS)


def cut_mouse(samples):
    clips = {}
    for extra, takes in CLICKS.items():
        for take, (press, release, following) in enumerate(takes):
            clips[f"{extra}-down-{take}"] = prepare.trim(segment(samples, press, min(release, press + CLICK_MS)))
            clips[f"{extra}-up-{take}"] = prepare.trim(segment(samples, release, min(following, release + CLICK_MS)))
    for take, (tick, following) in enumerate(SCROLL):
        clips[f"scroll-{take}"] = prepare.trim(segment(samples, tick, min(following, tick + TICK_MS)))
    return clips


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--clicks", type=Path, required=True, help="565202_6652872-hq.ogg (freesound)")
    parser.add_argument("--ding", type=Path, required=True, help="406243_stubb_typewriter-ding-near-mono.wav")
    arguments = parser.parse_args()
    prepare.verify_source(arguments.clicks, SOURCES_SHA256["clicks"])
    prepare.verify_source(arguments.ding, SOURCES_SHA256["ding"])
    clips = cut_mouse(prepare.decode(arguments.clicks.read_bytes()))
    # The ding is a single strike: record-pack finds it like any other one-take layout.
    clips.update(record_pack.cut_clips(prepare.decode(arguments.ding.read_bytes()), ["ding"], takes=1))
    record_pack.write_output(DESTINATION, clips, {})
    print(f"extras: {len(clips)} clips")
    size = prepare.folder_size(prepare.DESTINATION)
    print(f"Recordings: {size / 1_000_000:.1f} MB")
    if size > prepare.SIZE_LIMIT:
        sys.exit(f"Recordings exceed {prepare.SIZE_LIMIT / 1_000_000:.0f} MB")


if __name__ == "__main__":
    main()
