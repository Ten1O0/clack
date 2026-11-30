"""Cut a long recording of key presses, mouse clicks or other hits into a Clack pack.

Each line of the layout names a key (`KeyPosition.code`) or an extra (`layouts/extras.txt`),
in the order they were played. Every name is played `--takes` times, at least 400 ms apart.
"""

from array import array
import argparse
import importlib.util
import json
import math
from pathlib import Path
import re
import shutil
import statistics
import sys
import wave


_spec = importlib.util.spec_from_file_location(
    "prepare_recordings", Path(__file__).with_name("prepare-recordings.py")
)
prepare = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(prepare)

SAMPLE_RATE = prepare.SAMPLE_RATE
WINDOW = SAMPLE_RATE // 1_000
QUIET_SHARE = 0.20          # The noise floor is the median of the quietest 20 % of 1 ms windows.
ONSET_FACTOR = 8            # A hit starts when a window has 8 times the noise floor...
REARM_MS = 10               # ...after at least 10 ms below it,
RISE_FACTOR = 8             # or when the energy jumps 8 times over the previous 10 ms (a release
                            # that starts before the press has died out).
MIN_GAP_MS = 40             # Onsets closer than this to the previous one belong to the same hit.
MIN_PEAK = 1e-4             # Hits 40 dB below the loudest one are background noise.
RELEASE_MS = (40, 400)      # A release is the next onset 40–400 ms after a press.
PREROLL_MS = 5
KEY_TARGET_RMS = 0.065      # Same level as the KBSim and Mechvibes packs (see prepare-recordings.py).

EXTRAS = ("click-primary", "click-secondary", "scroll", "ding")
ONE_SHOTS = {"scroll", "ding"}      # No release: `<name>-<n>.wav`.
RING_SECONDS = 1.5                  # The ding keeps its ring instead of the 190 ms of `trim`.
# Extras are calibrated by the RMS of their loudest 10 ms, in dBFS. A press of `cream` measures
# about -18 dBFS: clicks sit just below it, scroll ticks 12 dB lower, and the ding, which the
# app plays at -6 dB, starts at a key's level and then rings.
EXTRA_LEVELS = {"click-primary": -20.0, "click-secondary": -20.0, "scroll": -30.0, "ding": -18.0}
PEAK_LIMIT = 0.70
NAME = re.compile(r"[A-Za-z0-9]+(?:-[A-Za-z0-9]+)*\Z")


def window_energies(samples):
    return [sum(value * value for value in samples[i:i + WINDOW]) for i in range(0, len(samples), WINDOW)]


def noise_floor(energies):
    quiet = sorted(energies)[:max(1, int(len(energies) * QUIET_SHARE))]
    # Digital silence would make every non-zero window an onset.
    return max(statistics.median(quiet), max(energies) * 1e-9, 1e-12)


def onsets(energies):
    """Window index of every hit start (press or release)."""
    threshold = ONSET_FACTOR * noise_floor(energies)
    loudest = max(energies)
    found = []
    quiet = REARM_MS
    for i, energy in enumerate(energies):
        if energy <= threshold:
            quiet += 1
            continue
        recent = energies[max(0, i - 10):i]
        rises = bool(recent) and energy > RISE_FACTOR * statistics.fmean(recent)
        if (quiet >= REARM_MS or rises) and (not found or i - found[-1] >= MIN_GAP_MS):
            if max(energies[i:i + 5]) >= MIN_PEAK * loudest:
                found.append(i)
        quiet = 0
    return found


def detect_hits(samples):
    """(press, release) frame pairs; `release` is None when no onset follows within 40–400 ms."""
    starts = onsets(window_energies(samples))
    hits = []
    i = 0
    while i < len(starts):
        press = starts[i]
        release = None
        if i + 1 < len(starts) and RELEASE_MS[0] <= starts[i + 1] - press <= RELEASE_MS[1]:
            release = starts[i + 1]
            i += 1
        hits.append((press * WINDOW, None if release is None else release * WINDOW))
        i += 1
    return hits


def ring_clip(samples):
    """Like `trim`, but keeps up to RING_SECONDS so that a bell can die out."""
    peak = max(map(abs, samples))
    if not math.isfinite(peak) or peak <= 0:
        raise ValueError("A recording contains no usable transient")
    energies = window_energies(samples)
    threshold = 0.0225 * max(energies)
    onset = next(i for i, energy in enumerate(energies) if energy >= threshold)
    start = max(onset * WINDOW - WINDOW, 0)
    end_limit = min(start + round(RING_SECONDS * SAMPLE_RATE), len(samples))
    last_sound = next(i for i in range(end_limit - 1, start - 1, -1) if abs(samples[i]) >= 0.003 * peak)
    end = min(end_limit, last_sound + 144)
    clip = samples[start:end]
    fade = min(len(clip) // 4, SAMPLE_RATE // 5)
    for i in range(len(clip)):
        clip[i] *= min(1, i / 16, (len(clip) - 1 - i) / fade)
    return clip


def clip_name(name, stroke, take):
    if name not in EXTRAS:
        return f"{stroke}-{name}-{take}"
    if name in ONE_SHOTS:
        return f"{name}-{take}"
    return f"{name}-{stroke}-{take}"


def cut_clips(samples, names, takes):
    """Trimmed clips keyed by file name (without `.wav`), in layout order."""
    hits = detect_hits(samples)
    expected = len(names) * takes
    if len(hits) != expected:
        sys.exit(f"{len(names)} líneas × {takes} tomas: esperaba {expected}, encontré {len(hits)} golpes. "
                 "Revisa que cada pulsación esté separada al menos 400 ms de la anterior.")
    preroll = PREROLL_MS * WINDOW
    clips = {}
    for index, (press, release) in enumerate(hits):
        name, take = names[index // takes], index % takes
        following = hits[index + 1][0] if index + 1 < len(hits) else len(samples) + preroll
        press_end = (release if release is not None else following) - preroll
        segment = samples[max(press - preroll, 0):press_end]
        clips[clip_name(name, "down", take)] = ring_clip(segment) if name == "ding" else prepare.trim(segment)
        if release is not None and name not in ONE_SHOTS:
            clips[clip_name(name, "up", take)] = prepare.trim(samples[release - preroll:following - preroll])
    return clips


def read_layout(path):
    names = []
    for number, line in enumerate(Path(path).read_text(encoding="utf-8").splitlines(), start=1):
        name = line.strip()
        if not name or name.startswith("#"):
            continue
        # Names become file names: only known keys and extras.
        if not NAME.match(name) or (name not in prepare.LAYOUT_CODES and name not in EXTRAS):
            sys.exit(f"{path}:{number}: «{name}» no es un código de KeyLayout.swift ni un extra ({', '.join(EXTRAS)})")
        names.append(name)
    if not names:
        sys.exit(f"{path}: el layout está vacío")
    return names


def loudest_10ms(clip):
    span = 10 * WINDOW
    return max(
        math.sqrt(sum(value * value for value in clip[i:i + span]) / len(clip[i:i + span]))
        for i in range(0, max(len(clip) - span, 0) + 1, WINDOW)
    )


def write_wav(path, clip, gain):
    gain = min(gain, PEAK_LIMIT / max(map(abs, clip)))
    pcm = array("h", (round(value * gain * 32767) for value in clip))
    if sys.byteorder != "little":
        pcm.byteswap()
    with wave.open(str(path), "wb") as output:
        output.setparams((1, 2, SAMPLE_RATE, 0, "NONE", "not compressed"))
        output.writeframes(pcm.tobytes())


def write_extras(folder, clips):
    """Each extra gets one gain, from its presses, so a click keeps its press/release balance."""
    for extra in EXTRAS:
        own = {key: clip for key, clip in clips.items() if key.startswith(f"{extra}-")}
        if not own:
            continue
        reference = [clip for key, clip in own.items() if extra in ONE_SHOTS or f"{extra}-down-" in key]
        gain = 10 ** (EXTRA_LEVELS[extra] / 20) / statistics.median(map(loudest_10ms, reference))
        for key, clip in own.items():
            write_wav(folder / f"{key}.wav", clip, gain)


def with_standard(clips):
    """Home-row presses and releases also become `standard`, the fallback for keys not recorded."""
    clips = dict(clips)
    home = [code for code in prepare.HOME_ROW if f"down-{code}-0" in clips][:5]
    for index, code in enumerate(home):
        clips[f"down-standard-{index}"] = clips[f"down-{code}-0"]
        if f"up-{code}-0" in clips:
            clips[f"up-standard-{index}"] = clips[f"up-{code}-0"]
    return clips


def write_output(folder, clips, info):
    """Writes the pack (with `pack.json`) for keys and the extras next to it.

    An output with only extras gets no `pack.json`, so the app does not list it as a pack.
    """
    folder = Path(folder)
    keys = {key: clip for key, clip in clips.items() if key.startswith(("down-", "up-"))}
    extras = {key: clip for key, clip in clips.items() if key not in keys}
    if keys:
        pack_id = info.get("id") or folder.name
        if pack_id != folder.name:
            sys.exit(f"El id «{pack_id}» tiene que coincidir con el nombre de la carpeta «{folder.name}»")
        entry = (info.get("title") or pack_id, info.get("detail", ""), info.get("color") or "808080",
                 info.get("credit") or "Grabación propia", info.get("order", 100))
        # prepare-recordings.py writes into its DESTINATION with the metadata of PACKS.
        saved = prepare.DESTINATION
        prepare.DESTINATION = folder.parent
        prepare.PACKS[folder.name] = entry
        try:
            prepare.write_pack(folder.name, with_standard(keys), target_rms=KEY_TARGET_RMS,
                               reference="down-", releases=any(key.startswith("up-") for key in keys))
        finally:
            prepare.DESTINATION = saved
            del prepare.PACKS[folder.name]
        write_extras(folder, extras)
        return
    # Only extras: build next to the old folder and swap them, like write_pack.
    building = folder.with_name(f".{folder.name}.tmp")
    shutil.rmtree(building, ignore_errors=True)
    building.mkdir(parents=True)
    write_extras(building, extras)
    retired = folder.with_name(f".{folder.name}.old")
    shutil.rmtree(retired, ignore_errors=True)
    if folder.exists():
        folder.rename(retired)
    building.rename(folder)
    shutil.rmtree(retired, ignore_errors=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("recording", type=Path, help="grabación (cualquier formato que lea FFmpeg)")
    parser.add_argument("layout", type=Path, help="un nombre por línea, en el orden en que se pulsa")
    parser.add_argument("output", type=Path, help="carpeta del pack (su nombre es el id)")
    parser.add_argument("--takes", type=int, default=3, help="veces que se pulsa cada nombre (3)")
    parser.add_argument("--id", help="id del pack; tiene que coincidir con el nombre de la carpeta")
    parser.add_argument("--title", help="nombre visible del pack")
    parser.add_argument("--detail", default="", help="descripción corta")
    parser.add_argument("--color", default="808080", help="color RRGGBB")
    parser.add_argument("--credit", default="Grabación propia", help="autor y licencia")
    arguments = parser.parse_args()
    if arguments.takes < 1:
        parser.error("--takes tiene que ser 1 o más")
    if not re.fullmatch(r"[0-9A-Fa-f]{6}", arguments.color):
        parser.error("--color tiene que ser RRGGBB")
    names = read_layout(arguments.layout)
    samples = prepare.decode(arguments.recording.read_bytes())
    clips = cut_clips(samples, names, arguments.takes)
    write_output(arguments.output, clips, {
        "id": arguments.id, "title": arguments.title, "detail": arguments.detail,
        "color": arguments.color.upper(), "credit": arguments.credit,
    })
    print(f"{arguments.output}: {len(clips)} clips de {len(names)} nombres × {arguments.takes} tomas")


if __name__ == "__main__":
    main()
