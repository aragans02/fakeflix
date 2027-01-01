#!/usr/bin/env python3
"""Makes the sound of Fakeflix's opening animation: a ribbon's swish, then two notes, "tu-dum".

Everything here is synthesised, so the sound is Fakeflix's own. The two notes land on RibbonIntro.Beat.first and
.second; change them together. Needs numpy. Writes RibbonIntro.wav into SerafinFeatures' resources.
"""
import pathlib
import wave

import numpy as np

RATE = 44_100
FIRST, SECOND, LENGTH = 0.44, 0.66, 2.3
OUT = pathlib.Path(__file__).resolve().parent.parent / (
    "Packages/SerafinKit/Sources/SerafinFeatures/Resources/RibbonIntro.wav")

time = np.arange(int(LENGTH * RATE)) / RATE
noise = np.random.default_rng(7).normal(size=time.size)


def band(signal, low, high):
    """`signal` with only the frequencies between `low` and `high`, with soft edges."""
    spectrum = np.fft.rfft(signal)
    pitch = np.fft.rfftfreq(signal.size, 1 / RATE) + 1e-9
    return np.fft.irfft(spectrum / (1 + (low / pitch) ** 4) / (1 + (pitch / high) ** 4), signal.size)


def note(start, pitch, drop, decay, body):
    """A skin-and-wood thump: a tone falling to `pitch`, its overtones for small speakers, and a knock."""
    t = np.clip(time - start, 0, None)
    on = time >= start
    swept = 2 * np.pi * (pitch * t + pitch * drop * 0.035 * (1 - np.exp(-t / 0.035)))
    attack = 1 - np.exp(-t / 0.0015)
    sound = np.sin(swept) * np.exp(-t / decay)
    for multiple, level, length in ((2, 0.55, 0.6), (3.01, 0.34, 0.42), (4.98, 0.16, 0.25), (7.1, 0.07, 0.15)):
        sound += body * level * np.sin(multiple * swept) * np.exp(-t / (decay * length))
    knock = band(noise * on * np.exp(-t / 0.012), 500, 2600) * 1.6
    return on * attack * (np.tanh(1.5 * sound) + knock)


# The swish of the ribbon coming in, rising until the first note cuts it off.
rise = np.clip(time / FIRST, 0, 1) ** 2.2 * np.where(time < FIRST, 1, np.exp(-(time - FIRST) / 0.03))
swish = band(noise, 900, 5200) * rise * (0.75 + 0.25 * np.sin(2 * np.pi * 17 / (2 * np.pi) * time))

# A low fifth that blooms out of the second note and dies away while the F stays still.
t = np.clip(time - SECOND, 0, None)
bloom = sum(
    level * np.sin(2 * np.pi * pitch * t + phase)
    for pitch, level, phase in ((98, 1, 0), (146.8, 0.6, 1), (196.4, 0.5, 2), (293.9, 0.22, 3), (392.9, 0.12, 4)))
bloom *= (1 - np.exp(-t / 0.05)) * np.exp(-t / 0.42)

mix = 0.16 * swish + 0.62 * note(FIRST, 98, 1.1, 0.11, 1) + 0.95 * note(SECOND, 65.4, 1.3, 0.3, 1.1) + 0.2 * bloom

# A small room, so the notes don't sound pasted on.
room = np.zeros_like(mix)
for delay, level in ((0.019, 0.22), (0.031, 0.18), (0.047, 0.14), (0.071, 0.1), (0.103, 0.07), (0.149, 0.045)):
    shift = int(delay * RATE)
    room[shift:] += level * mix[:-shift]
mix += band(room, 90, 3500)

mix *= np.clip((LENGTH - time) / 0.4, 0, 1)
mix *= 0.89 / np.abs(mix).max()
with wave.open(str(OUT), "wb") as file:
    file.setnchannels(1)
    file.setsampwidth(2)
    file.setframerate(RATE)
    file.writeframes((mix * 32767).astype("<i2").tobytes())
