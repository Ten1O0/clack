"""Prepare the bundled keyboard samples from the archives linked in the audio credits."""

from array import array
import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import sys
import tarfile
import wave
import zipfile


SAMPLE_RATE = 48_000
KBSIM_COMMIT = "ba103f3b0afa9dab80447aa2e7e2ed80b6bd80e4"
KBSIM_PACKS = ("cream", "blackink", "holypanda", "boxnavy", "topre", "mxbrown", "buckling")
SPECIAL_KEYS = {"space": "SPACE", "enter": "ENTER", "delete": "BACKSPACE"}
MECHVIBES_COMMIT = "ff1a4b3077f937fa5fc0fc4bd64f6e7637767660"
# `eg-oreo-classic` is left out: it uses the same recording as `eg-oreo`.
MECHVIBES_PACKS = {
    "cherrymx-black-pbt": "mxblack",
    "cherrymx-blue-pbt": "mxblue",
    "cherrymx-brown-pbt": "mxbrownpbt",
    "cherrymx-red-abs": "mxred",
    "eg-crystal-purple": "crystalpurple",
    "eg-oreo": "oreo",
    "topre-purple-hybrid-pbt": "toprepurple",
}
# Some packs (Oreo above all) mark each press 15–20 ms after its attack.
PRESS_PREROLL_MS = 25
HOME_ROW = ("KeyA", "KeyS", "KeyD", "KeyF", "KeyG", "KeyH", "KeyJ", "KeyK", "KeyL", "Semicolon", "Quote")
RELEASE_PERCENT = 70
SIZE_LIMIT = 40_000_000
ROOT = Path(__file__).resolve().parents[1]
DESTINATION = ROOT / "Sources/Tacto/Recordings"
# Only keys with a Mac keycode in KeyLayout.swift: other samples would never play, and the
# names come from an untrusted config that also becomes file names.
LAYOUT_CODES = frozenset(re.findall(r'\b(?:main|side)\("(\w+)"', (ROOT / "Sources/Tacto/KeyLayout.swift").read_text()))
SOURCES_SHA256 = {
    "kbsim": "294360f89b52c271ab93b029141e177c13ee4668f793d4d79c066ee9301cc920",
    "silent_pink": "ad8cec0ebd7e8ee18f3199261a6de33815db6f90d5fc0a46ebc136e1c670941f",
    "mechvibes": "5f5a7667c6741041e997ecdf98e8de44dd0fed00c9bd98d49d3219424ef76ae1",
}

PACKS = {
    "cream": ("Clack", "NovelKeys Cream · lineal brillante", "CB7A41", "KBSim · MIT", 0),
    "blackink": ("Thock", "Gateron Black Ink · lineal grave", "4C80B4", "KBSim · MIT", 1),
    "holypanda": ("Pop táctil", "Holy Panda · golpe firme y redondo", "C56C78", "KBSim · MIT", 2),
    "boxnavy": ("Clic de barra", "Kailh BOX Navy · clic nítido", "8A70B9", "KBSim · MIT", 3),
    "topre": ("Domo suave", "Topre · domo electrocapacitivo", "778E54", "KBSim · MIT", 4),
    "silentpink": ("Amortiguado", "UHK60 v2 · Silent Pink", "4C9E92", "Button Sounds (Josh W. Comeau) · MIT", 5),
    "mxbrown": ("Táctil ligero", "Cherry MX Brown · golpe contenido", "A8824D", "KBSim · MIT", 6),
    "buckling": ("Resorte clásico", "Buckling Spring · resonancia metálica", "748695", "KBSim · MIT", 7),
    "oreo": ("Oreo", "Everglide Oreo · táctil redondo", "6B5248", "Mechvibes · MIT", 8),
    "toprepurple": ("Topre Purple", "Topre Purple Hybrid · domo táctil, PBT", "6A4FA3", "Mechvibes · MIT", 9),
    "mxblack": ("Cherry MX Black", "Cherry MX Black · lineal grave, PBT · sin sonido al soltar", "5B6170", "Mechvibes · MIT", 10),
    "mxblue": ("Cherry MX Blue", "Cherry MX Blue · clic agudo, PBT · sin sonido al soltar", "3A9AD1", "Mechvibes · MIT", 11),
    "mxbrownpbt": ("Cherry MX Brown PBT", "Cherry MX Brown · táctil suave, PBT · sin sonido al soltar", "8C6239", "Mechvibes · MIT", 12),
    "mxred": ("Cherry MX Red", "Cherry MX Red · lineal ligero, ABS · sin sonido al soltar", "C9483F", "Mechvibes · MIT", 13),
    "crystalpurple": ("Crystal Purple", "Everglide Crystal Purple · táctil marcado · sin sonido al soltar", "B05FBF", "Mechvibes · MIT", 14),
}


def decode(data):
    pcm = subprocess.check_output([
        "ffmpeg", "-v", "error", "-i", "pipe:0", "-ac", "1", "-ar", str(SAMPLE_RATE),
        "-af", "highpass=f=55", "-f", "f32le", "pipe:1",
    ], input=data)
    samples = array("f", pcm)
    if sys.byteorder != "little":
        samples.byteswap()
    return samples


def trim(samples):
    peak = max(map(abs, samples))
    if not math.isfinite(peak) or peak <= 0:
        raise ValueError("A recording contains no usable transient")
    window = SAMPLE_RATE // 1_000
    energies = [sum(value * value for value in samples[i:i + window]) for i in range(0, len(samples), window)]
    threshold = 0.0225 * max(energies)
    onset = next(i for i, energy in enumerate(energies) if energy >= threshold)
    start = max(onset * window - window, 0)
    end_limit = min(start + round(0.19 * SAMPLE_RATE), len(samples))
    last_sound = next(i for i in range(end_limit - 1, start - 1, -1) if abs(samples[i]) >= 0.012 * peak)
    end = min(end_limit, max(last_sound + 144, start + 1_200))
    clip = samples[start:end]
    for i in range(len(clip)):
        clip[i] *= min(1, i / 16, (len(clip) - 1 - i) / 144)
    return clip


def rms_windows(samples):
    """RMS of each 1 ms window."""
    window = SAMPLE_RATE // 1_000
    return [
        math.sqrt(sum(value * value for value in samples[i:i + window]) / len(samples[i:i + window]))
        for i in range(0, len(samples), window)
    ]


def release_has_transient(press, release):
    """Whether `release` starts a new sound instead of carrying on the decay of `press`."""
    press_energy = rms_windows(press)
    release_energy = rms_windows(release)
    if not press_energy or not release_energy:
        return False
    tail = statistics.fmean(press_energy[-5:])
    peak = max(release_energy[:40])
    return peak >= 4 * tail and peak >= 0.02 * max(press_energy)


def select_releases(valid):
    """Whether a pack keeps its releases, and the keys for `up-standard-0…4`.

    `valid` maps every key of the pack, in pack order, to whether its release passed
    `release_has_transient`. Releases stay when at least 70 % of the keys pass; the generic
    release comes from the home row first and then from the other valid keys.
    """
    passed = [code for code, ok in valid.items() if ok]
    if not valid or 100 * len(passed) < RELEASE_PERCENT * len(valid):
        return False, []
    base = [code for code in HOME_ROW if valid.get(code)]
    base += [code for code in passed if code not in HOME_ROW]
    return True, base[:5]


def verify_source(path, expected):
    digest = hashlib.sha256()
    with open(path, "rb") as source:
        for block in iter(lambda: source.read(1 << 20), b""):
            digest.update(block)
    if digest.hexdigest() != expected:
        sys.exit(f"{path}: SHA-256 {digest.hexdigest()} does not match the expected {expected} (see Creditos.txt)")


def archive_root(names, commit):
    """Top folder of a GitHub tarball (its name differs between codeload and the API)."""
    roots = {name.split("/", 1)[0] for name in names}
    if len(roots) != 1:
        raise ValueError("The archive does not have a single top folder")
    root = roots.pop()
    if commit[:7] not in root:
        raise ValueError(f"The archive is not from commit {commit}")
    return root


def dedup_group(key):
    # Rows of the same stroke share a group, so a row identical to an earlier one is dropped
    # and the key falls back to the nearest row, as KBSim does with its repeated files.
    stroke, name, _ = key.split("-")
    return stroke, "row" if name.startswith("row") else name


def write_pack(name, clips, target_rms, reference, releases=True):
    # Match the first 40 ms of the reference presses with a single gain for the whole pack.
    # This preserves the natural level differences between keys and release sounds.
    attacks = [clip[:1_920] for key, clip in clips.items() if key.startswith(reference)]
    level = statistics.median(math.sqrt(sum(value * value for value in take) / 1_920) for take in attacks)
    gain = target_rms / level
    # Build the pack next to the old one and swap them once it is complete.
    folder = DESTINATION / name
    building = DESTINATION / f".{name}.tmp"
    shutil.rmtree(building, ignore_errors=True)
    building.mkdir(parents=True)
    unique_by_group = {}
    written = 0
    for key, clip in clips.items():
        clip_gain = min(gain, 0.70 / max(map(abs, clip)))
        pcm = array("h", (round(value * clip_gain * 32767) for value in clip))
        if sys.byteorder != "little":
            pcm.byteswap()
        frames = pcm.tobytes()
        seen = unique_by_group.setdefault(dedup_group(key), set())
        if frames in seen:
            continue
        seen.add(frames)
        with wave.open(str(building / f"{key}.wav"), "wb") as output:
            output.setparams((1, 2, SAMPLE_RATE, 0, "NONE", "not compressed"))
            output.writeframes(frames)
        written += 1
    title, detail, color, credit, order = PACKS[name]
    info = {
        "id": name, "title": title, "detail": detail, "color": color,
        "credit": credit, "order": order, "releases": releases,
    }
    (building / "pack.json").write_text(json.dumps(info, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    retired = DESTINATION / f".{name}.old"
    shutil.rmtree(retired, ignore_errors=True)
    if folder.exists():
        folder.rename(retired)
    building.rename(folder)
    shutil.rmtree(retired, ignore_errors=True)
    print(f"{name}: {written} clips, gain {20 * math.log10(gain):+.1f} dB")


def import_kbsim(path):
    with tarfile.open(path) as archive:
        root = archive_root(archive.getnames(), KBSIM_COMMIT)
        (DESTINATION / "LICENSE-KBSim.txt").write_bytes(archive.extractfile(f"{root}/LICENSE.md").read())
        for pack in KBSIM_PACKS:
            clips = {}
            # GENERIC_R0…R4 are the presses of the physical rows 0…4.
            for row in range(5):
                item = archive.extractfile(f"{root}/src/assets/audio/{pack}/press/GENERIC_R{row}.mp3")
                clips[f"down-row{row}-0"] = trim(decode(item.read()))
            for key, file in SPECIAL_KEYS.items():
                item = archive.extractfile(f"{root}/src/assets/audio/{pack}/press/{file}.mp3")
                clips[f"down-{key}-0"] = trim(decode(item.read()))
            for key, file in {"standard": "GENERIC", **SPECIAL_KEYS}.items():
                item = archive.extractfile(f"{root}/src/assets/audio/{pack}/release/{file}.mp3")
                clips[f"up-{key}-0"] = trim(decode(item.read()))
            write_pack(pack, clips, target_rms=0.065, reference="down-row")


def import_silent_pink(path):
    with zipfile.ZipFile(path) as archive:
        (DESTINATION / "LICENSE-Button-Sounds.txt").write_bytes(archive.read("LICENSE.txt"))
        definitions = json.loads(archive.read("config.json"))["definitions"]
        samples = decode(archive.read("sound.ogg"))
        groups = {
            "standard": ("KeyA", "KeyB", "KeyC", "KeyE", "KeyF", "KeyH"),
            "space": ("Space",), "enter": ("Enter",), "delete": ("Backspace",),
            "modifier": ("ShiftLeft", "ShiftRight", "AltLeft"),
        }
        clips = {}
        for group, keys in groups.items():
            for index, key in enumerate(keys):
                for stroke, (start, end) in zip(("down", "up"), definitions[key]["timing"], strict=True):
                    clips[f"{stroke}-{group}-{index}"] = trim(segment(samples, start, end))
        write_pack("silentpink", clips, target_rms=0.035, reference="down-standard-")


def segment(samples, start_ms, end_ms):
    frames_per_ms = SAMPLE_RATE / 1_000
    return samples[round(start_ms * frames_per_ms):round(end_ms * frames_per_ms)]


def import_mechvibes(repo_tarball):
    """Per-key presses of the Mechvibes keyboard packs, plus releases when they pass the audit."""
    with tarfile.open(repo_tarball) as archive:
        root = archive_root(archive.getnames(), MECHVIBES_COMMIT)
        (DESTINATION / "LICENSE-Mechvibes.txt").write_bytes(archive.extractfile(f"{root}/LICENSE").read())
        for source, pack in MECHVIBES_PACKS.items():
            folder = f"{root}/soundpacks/keyboard/{source}"
            config = json.loads(archive.extractfile(f"{folder}/config.json").read())
            if config.get("config_version") != "2" or config.get("definition_method") != "single":
                raise ValueError(f"{source}: unsupported Mechvibes config")
            samples = decode(archive.extractfile(f"{folder}/{config['audio_file']}").read())
            presses, releases, valid = {}, {}, {}
            for code, definition in config["definitions"].items():
                if code not in LAYOUT_CODES:
                    continue
                # timing[0] is the press and timing[1] the release. The audit uses the exact
                # halves; the press clip starts earlier so that trim() finds the real attack.
                (press_start, press_end), release = definition["timing"]
                exact = segment(samples, press_start, press_end)
                releases[code] = segment(samples, *release)
                valid[code] = release_has_transient(exact, releases[code])
                presses[code] = segment(samples, max(press_start - PRESS_PREROLL_MS, 0), press_end)
            if not presses:
                raise ValueError(f"{source}: no key matches KeyLayout.swift")
            has_releases, standard = select_releases(valid)
            passed = sum(valid.values())

            clips = {}
            # Keys the pack lacks (Fn, F13…) fall back to `standard`: five home-row presses.
            for index, code in enumerate([code for code in HOME_ROW if code in presses][:5]):
                clips[f"down-standard-{index}"] = trim(presses[code])
            for code, press in presses.items():
                clips[f"down-{code}-0"] = trim(press)
            if has_releases:
                for code, ok in valid.items():
                    if ok:
                        clips[f"up-{code}-0"] = trim(releases[code])
                for index, code in enumerate(standard):
                    clips[f"up-standard-{index}"] = trim(releases[code])
            print(f"{pack}: {passed}/{len(valid)} valid releases ({100 * passed / len(valid):.0f} %), "
                  f"releases {'true' if has_releases else 'false'}")
            write_pack(pack, clips, target_rms=0.065, reference="down-standard-", releases=has_releases)


def folder_size(folder):
    return sum(path.stat().st_size for path in folder.rglob("*") if path.is_file())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--kbsim", type=Path, required=True, help="KBSim tarball")
    parser.add_argument("--silent-pink", type=Path, required=True, help="Silent Pink pack zip")
    parser.add_argument("--mechvibes", type=Path, required=True, help="Mechvibes tarball")
    arguments = parser.parse_args()
    verify_source(arguments.kbsim, SOURCES_SHA256["kbsim"])
    verify_source(arguments.silent_pink, SOURCES_SHA256["silent_pink"])
    verify_source(arguments.mechvibes, SOURCES_SHA256["mechvibes"])
    DESTINATION.mkdir(parents=True, exist_ok=True)
    import_kbsim(arguments.kbsim)
    import_silent_pink(arguments.silent_pink)
    import_mechvibes(arguments.mechvibes)
    size = folder_size(DESTINATION)
    print(f"Recordings: {size / 1_000_000:.1f} MB")
    if size > SIZE_LIMIT:
        sys.exit(f"Recordings exceed {SIZE_LIMIT / 1_000_000:.0f} MB")
