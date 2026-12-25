#!/usr/bin/env python3
# A sound with "speech" here and there, and its subtitles 3.4 s too early:
# what the automatic subtitle timing has to find out. speech.py <wav> <srt> <seconds>
import math, random, struct, sys, wave

random.seed(4)
R, L = 16000, int(sys.argv[3])
cues, t = [], 6.0
while t < L - 6:
    d = random.uniform(0.8, 4.2)
    cues.append((t, t + d))
    t += d + random.choice([0.2, 0.5, 1.2, 3, 7]) * random.uniform(0.6, 1.6)
out, c = bytearray(), 0
for n in range(R * L):
    x = n / R
    while c < len(cues) and cues[c][1] < x:
        c += 1
    v = 300 * math.sin(377 * x)
    if c < len(cues) and cues[c][0] <= x:
        v += 4800 * (0.55 + 0.45 * math.sin(27 * x)) * math.sin(2 * math.pi * (700 + 300 * math.sin(10.7 * x)) * x)
    out += struct.pack("<h", int(v))
w = wave.open(sys.argv[1], "wb")
w.setnchannels(1), w.setsampwidth(2), w.setframerate(R), w.writeframes(bytes(out)), w.close()


def clock(s):
    ms = round(s * 1000)
    return "%02d:%02d:%02d,%03d" % (ms // 3600000, ms // 60000 % 60, ms // 1000 % 60, ms % 1000)


open(sys.argv[2], "w").write("\n".join("%d\n%s --> %s\nFala %d\n" % (i + 1, clock(a - 3.4), clock(b - 3.4), i) for i, (a, b) in enumerate(cues)))
