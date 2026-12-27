#!/usr/bin/python3 -I
"""Rebuild paired GigaAM fixtures on macOS, using only local speech synthesis.

Run gigaam/make_wavs.py. The first 15 clips are clean. The second 15 have
deterministic white noise at 15 dB SNR, measured over the rendered clip
before adding the quiet lead and tail. The manifest is filename TAB text.
These are synthetic ASR inputs, never commands for a live machine.
"""

from array import array
import math
import sys
from pathlib import Path
import random
import subprocess
from tempfile import TemporaryDirectory
import wave


OUT = Path(__file__).resolve().parents[1] / "build" / "gigaam-wavs"
RATE = 16_000
COMMANDS = (
    "Открой калькулятор",
    "Открой сафари",
    "Прокрути вниз",
    "Прокрути вверх",
    "Следующая вкладка",
    "Предыдущая вкладка",
    "Нажми сохранить",
    "Напечатай доброе утро",
    "Открой заметки",
    "Закрой окно",
    "Не отправляй письмо",
    "Не удаляй файл",
    "Да",
    "Нет",
    "Стоп",
)


def synthesize(command, temp):
    aiff, wav = temp / "speech.aiff", temp / "speech.wav"
    subprocess.run(["/usr/bin/say", "-v", "Milena", "-r", "165", "-o", aiff, command], check=True)
    subprocess.run(["/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1",
                    aiff, wav], check=True)
    with wave.open(str(wav), "rb") as sound:
        if sound.getparams()[:3] != (1, 2, RATE):
            raise RuntimeError("Expected 16 kHz, mono, signed PCM16")
        samples = array("h", sound.readframes(sound.getnframes()))
    if not any(samples):
        raise RuntimeError("Empty speech from say. Check that Milena is available to this process.")
    return samples


def render(path, samples, seed):
    audio = array("h", [0]) * (RATE // 2) + samples + array("h", [0]) * RATE
    if seed is not None:
        rms = math.sqrt(sum(x * x for x in samples) / len(samples))
        sigma = rms / 10 ** (15 / 20)
        rng = random.Random(seed)
        for i, x in enumerate(audio):
            audio[i] = min(32767, max(-32768, round(x + rng.gauss(0, sigma))))
    with wave.open(str(path), "wb") as sound:
        sound.setparams((1, 2, RATE, 0, "NONE", ""))
        sound.writeframes(audio.tobytes())


def main():
    if sys.argv[1:] == ["--calculator"]:
        out = OUT.parent / "calculator-wavs"
        out.mkdir(parents=True, exist_ok=True)
        commands = ("Открой калькулятор", "Нажми пять", "Нажми плюс", "Нажми два",
                    "Нажми равно", "Не открывай калькулятор", "Открой сафари", "Стоп")
        for i, command in enumerate(commands, 1):
            with TemporaryDirectory(dir=out) as work:
                render(out / f"{i:02d}.wav", synthesize(command, Path(work)), None)
        print(f"{len(commands)} calculator test clips in {out}")
        return
    if sys.argv[1:]:
        raise SystemExit("usage: make_wavs.py [--calculator]")
    OUT.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=OUT) as work:
        temp = Path(work)
        entries = {}
        for index, command in enumerate(COMMANDS, 1):
            samples = synthesize(command, temp)
            for number, seed in ((index, None), (index + len(COMMANDS), index)):
                name = f"{number:02d}.wav"
                render(temp / name, samples, seed)
                entries[name] = command
        rows = [f"{name}\t{entries[name]}\n" for name in sorted(entries)]
        (temp / "manifest.tsv").write_text("".join(rows), encoding="utf-8")
        for name in [*entries, "manifest.tsv"]:
            (temp / name).replace(OUT / name)
        print(f"{len(entries)} synthetic WAV clips in {OUT}")


if __name__ == "__main__":
    main()
