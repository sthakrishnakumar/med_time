"""Generate the shared, offline alarm sound. Run with python3 tool/alarm_tone.py."""
import math
import wave
from array import array
from pathlib import Path
import sys

# A soft attack and release on each note prevent clicks between repetitions.
# Six four-second phrases also fit the iOS notification sound duration limit.
rate = 22050
samples = array('h')
for i in range(24 * rate):
    t = (i / rate) % 4
    y = 0.0
    for onset, pitch in [(0, 659.25), (.32, 830.61), (.64, 987.77),
                         (1.5, 659.25), (1.82, 830.61), (2.14, 987.77)]:
        age = t - onset
        if 0 <= age < 1.3:
            angle = 2 * math.pi * age * pitch
            envelope = min(1, age * 65, (1.3 - age) * 15) * math.exp(-3.2 * age)
            y += envelope * (math.sin(angle) + .17 * math.sin(2 * angle))
    samples.append(int(17800 * y))
if sys.byteorder == 'big':
    samples.byteswap()
dest = Path(__file__).resolve().parents[1] / 'sounds/raw/medtime_alarm.wav'
dest.parent.mkdir(parents=True, exist_ok=True)
with wave.open(str(dest), 'wb') as audio:
    audio.setparams((1, 2, rate, 0, 'NONE', 'not compressed'))
    audio.writeframes(samples.tobytes())
