#!/usr/bin/env python3
"""Generate a dated, microphone-only room fixture and the existing two-voice control."""
import array
import json
from pathlib import Path
import random
import subprocess
import sys
import wave

RATE = 16000
VOICES = ("Thomas", "Amélie", "Jacques", "Flo (Français (France))", "Grandpa (Français (France))")
ROOM_LINES = (
    "Bonjour tout le monde. Commençons par revoir les éléments de la dernière réunion.",
    "Je vais préparer les exemples pour vendredi. Il reste deux points à vérifier.",
    "Le prototype est prêt. Nous pouvons le présenter au reste de cette équipe.",
    "Je propose de noter les décisions et de prévoir un nouveau rendez-vous.",
    "Merci pour vos réponses. Nous pourrons examiner la suite dès la semaine prochaine.",
)
CONTROL_LINES = (
    "Bonjour tout le monde. Nous allons parler du prototype. Je propose de commencer par la capture audio et de vérifier que les deux pistes sont bien enregistrées. Ensuite nous pourrons tester la séparation des voix et préparer la prochaine démonstration.",
    "Merci pour cette présentation. Je vais préparer les exemples pour vendredi. Il faut également vérifier la qualité des notes et garder les décisions importantes. Nous pourrons ensuite organiser une nouvelle réunion avec toute notre équipe.",
)


def speak(folder, name, voice, line):
    aiff = folder / f"{name}.aiff"
    wav = folder / f"{name}.wav"
    subprocess.run(["say", "-v", voice, "-o", aiff, line], check=True)
    subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiff, wav], check=True)
    with wave.open(str(wav), "rb") as audio:
        return array.array("h", audio.readframes(audio.getnframes()))


def distant(samples, loss, rng):
    # Sparse, signed reflections approximate a 428 ms decaying room impulse response.
    taps = [(0, 1.0)]
    for count in range(1, 21):
        delay = count * 320 + rng.randrange(1, 449)
        taps.append((delay, rng.choice((-1, 1)) * 0.62 * 0.80 ** (count - 1)))
    output = [0.0] * (len(samples) + max(delay for delay, _ in taps))
    for delay, coefficient in taps:
        for index, value in enumerate(samples, delay):
            output[index] += coefficient * value
    scale = 10 ** (-loss / 20) * (sum(x*x for x in samples) / sum(x*x for x in output)) ** 0.5
    return array.array("h", (round(value * scale) for value in output))


def write_case(folder, name, utterances, order):
    signal = array.array("h")
    truth = []
    for voice, take in order:
        samples = utterances[voice, take]
        start = len(signal) / RATE
        signal.extend(samples)
        truth.append(dict(voice=voice + 1, start=start, end=len(signal) / RATE))
        signal.extend([0] * RATE)
    with wave.open(str(folder / f"{name}.wav"), "wb") as audio:
        audio.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        audio.writeframes(signal.tobytes())
    (folder / f"{name}.json").write_text(json.dumps(truth, indent=2) + "\n")


def main():
    folder = Path(sys.argv[1])
    folder.mkdir(parents=True, exist_ok=True)
    rng = random.Random(80)
    room = {}
    for voice, name in enumerate(VOICES):
        for take in range(5):
            samples = speak(folder, f"room-{voice}-{take}", name, ROOM_LINES[(voice + take) % 5])
            if voice:
                # The same room response for every take from a given position.
                samples = distant(samples, [15, 17, 18, 20][voice - 1], random.Random(80 + voice))
            assert 3 <= len(samples) / RATE <= 10, (name, len(samples) / RATE)
            room[voice, take] = samples
    order = []
    for take in range(5):
        voices = list(range(5))
        rng.shuffle(voices)
        order.extend((voice, take) for voice in voices)
    write_case(folder, "room", room, order)
    control = {(voice, 0): speak(folder, f"control-{voice}", VOICES[voice], line)
               for voice, line in enumerate(CONTROL_LINES)}
    write_case(folder, "control", control, [(0, 0), (1, 0)] * 2)


if __name__ == "__main__":
    main()
