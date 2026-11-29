#!/usr/bin/env python3
"""Makes the test files T1-T8 of the product spec (section 10). Not part of the app.

    python3 tests/make_test_audio.py build/test-audio
"""
import math
import os
import random
import subprocess
import sys
import wave


def encode(width, channels):
    """Equal-length lists of floats as interleaved little-endian signed PCM."""
    full_scale = 2 ** (8 * width - 1) - 1
    frames = bytearray()
    for frame in zip(*channels):
        for sample in frame:
            value = int(round(max(-1.0, min(1.0, sample)) * full_scale))
            frames += value.to_bytes(width, "little", signed=True)
    return bytes(frames)


def write_wav(path, rate, width, channels, repeat=1):
    """Writes the channels as a WAV file, `repeat` times over."""
    frames = encode(width, channels) * repeat
    with wave.open(path, "wb") as out:
        out.setnchannels(len(channels))
        out.setsampwidth(width)
        out.setframerate(rate)
        out.writeframes(frames)


def sine(hz, t):
    return math.sin(2 * math.pi * hz * t)


def write_sine_steps(path, rate, width, steps):
    """Stereo 1 kHz sine, both channels the same, in steps of (dBFS peak, whole seconds)."""
    frames = b""
    for level, seconds in steps:
        amplitude = 10 ** (level / 20)
        second = [amplitude * sine(1000, i / rate) for i in range(rate)]
        frames += encode(width, [second, second]) * seconds
    with wave.open(path, "wb") as out:
        out.setnchannels(2)
        out.setsampwidth(width)
        out.setframerate(rate)
        out.writeframes(frames)


def sweep(f0, f1, length, t):
    """A sine rising evenly in pitch from f0 to f1 over `length` seconds."""
    k = math.log(f1 / f0)
    return math.sin(2 * math.pi * f0 * length / k * (math.exp(k * t / length) - 1))


def noise(rate, seconds, seed):
    generator = random.Random(seed)
    return [generator.uniform(-0.3, 0.3) for _ in range(rate * seconds)]


def t1_sample(t):
    if t < 2:
        tone = sine(1000, t)
    elif t < 4:
        tone = sine(100, t - 2)
    else:
        tone = sweep(100, 10000, 4, t - 4)
    return (0.15 + 0.35 * t / 8) * tone


def t6_left(t):
    """A quiet 1 kHz sine, driven past full scale for 0.1 s so that `encode` hard-clips it."""
    return (1.5 if 0.95 <= t < 1.05 else 0.25) * sine(1000, t)


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: make_test_audio.py <folder>")
    folder = sys.argv[1]
    os.makedirs(folder, exist_ok=True)

    def path(name):
        return os.path.join(folder, name)

    t1 = [t1_sample(i / 44100) for i in range(44100 * 8)]
    write_wav(path("T1.wav"), 44100, 2, [t1, t1])

    # T1 thirty times over (4:00): long enough to time the read and to try scrolling.
    write_wav(path("T5.wav"), 44100, 2, [t1, t1], repeat=30)

    write_wav(path("T2_src.wav"), 44100, 2, [noise(44100, 4, 2)])
    subprocess.run(["/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16@48000",
                    path("T2_src.wav"), path("T2.wav")], check=True)

    write_wav(path("T3.wav"), 48000, 2, [noise(48000, 4, 3)])

    faint = 10 ** (-95 / 20)
    times = [i / 48000 for i in range(48000 * 6)]
    left = [0.5 * sine(1000, t) + faint * sine(21000, t) for t in times]
    right = [0.1 * sweep(100, 10000, 6, t) for t in times]
    write_wav(path("T4.wav"), 48000, 3, [left, right])

    times = [i / 48000 for i in range(48000 * 4)]
    write_wav(path("T6.wav"), 48000, 2, [[t6_left(t) for t in times], [0.25 * sine(1000, t) for t in times]])

    # EBU Tech 3341 case 1, and EBU Tech 3342 case 1 (at 44.1 kHz, to try the filters off 48 kHz).
    write_sine_steps(path("T7.wav"), 48000, 3, [(-23, 20)])
    write_sine_steps(path("T8.wav"), 44100, 3, [(-20, 20), (-30, 20)])

    print("Wrote T1.wav, T2.wav, T3.wav, T4.wav, T5.wav, T6.wav, T7.wav and T8.wav to " + folder)


if __name__ == "__main__":
    main()
