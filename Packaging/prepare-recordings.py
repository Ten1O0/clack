"""Prepare the bundled keyboard samples from the archives linked in the audio credits."""

from array import array
import json
import math
from pathlib import Path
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
DESTINATION = Path(__file__).resolve().parents[1] / "Sources/Tacto/Recordings"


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


def write_pack(name, clips, target_rms):
    # Match the first 40 ms of the generic presses with a single gain for the whole pack.
    # This preserves the natural level differences between keys and release sounds.
    attacks = [clip[:1_920] for key, clip in clips.items() if key.startswith("down-standard-")]
    level = statistics.median(math.sqrt(sum(value * value for value in take) / 1_920) for take in attacks)
    gain = target_rms / level
    folder = DESTINATION / name
    folder.mkdir(parents=True, exist_ok=True)
    unique_by_key = {}
    written = 0
    for key, clip in clips.items():
        clip_gain = min(gain, 0.70 / max(map(abs, clip)))
        pcm = array("h", (round(value * clip_gain * 32767) for value in clip))
        if sys.byteorder != "little":
            pcm.byteswap()
        frames = pcm.tobytes()
        group = key.rsplit("-", 1)[0]
        seen = unique_by_key.setdefault(group, set())
        path = folder / f"{key}.wav"
        if frames in seen:
            path.unlink(missing_ok=True)
            continue
        seen.add(frames)
        with wave.open(str(path), "wb") as output:
            output.setparams((1, 2, SAMPLE_RATE, 0, "NONE", "not compressed"))
            output.writeframes(frames)
        written += 1
    print(f"{name}: {written} clips, gain {20 * math.log10(gain):+.1f} dB")


def import_kbsim(path):
    with tarfile.open(path) as archive:
        root = f"kbsim-{KBSIM_COMMIT}"
        (DESTINATION / "LICENSE-KBSim.txt").write_bytes(archive.extractfile(f"{root}/LICENSE.md").read())
        for pack in KBSIM_PACKS:
            clips = {}
            for stroke, source in (("down", "press"), ("up", "release")):
                generic = [f"GENERIC_R{i}" for i in range(5)] if source == "press" else ["GENERIC"]
                filenames = {"standard": generic, **{key: [file] for key, file in SPECIAL_KEYS.items()}}
                for key, files in filenames.items():
                    for index, file in enumerate(files):
                        item = archive.extractfile(f"{root}/src/assets/audio/{pack}/{source}/{file}.mp3")
                        clips[f"{stroke}-{key}-{index}"] = trim(decode(item.read()))
            write_pack(pack, clips, target_rms=0.065)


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
        frames_per_ms = SAMPLE_RATE / 1_000
        for group, keys in groups.items():
            for index, key in enumerate(keys):
                for stroke, (start, end) in zip(("down", "up"), definitions[key]["timing"], strict=True):
                    clips[f"{stroke}-{group}-{index}"] = trim(
                        samples[round(start * frames_per_ms):round(end * frames_per_ms)]
                    )
        write_pack("silentpink", clips, target_rms=0.035)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Usage: python3 Packaging/prepare-recordings.py <kbsim.tar.gz> <silent-pink.zip>")
    DESTINATION.mkdir(parents=True, exist_ok=True)
    import_kbsim(sys.argv[1])
    import_silent_pink(sys.argv[2])
