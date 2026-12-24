#!/usr/bin/env python3
# A pretend TV for the emulator test: what web/tv.html does in a TV's browser,
# with what the phone sends kept and compared with the original.
# cast.py <the film> <folder>; the app's port 8080 is this computer's 18080.
import array, json, os, subprocess, sys, threading, time
from urllib.parse import quote
from urllib.request import Request, urlopen

FILM, OUT = sys.argv[1], sys.argv[2]
APP = os.environ.get("APP", "http://127.0.0.1:18080")
AGENT = {"User-Agent": "Mozilla/5.0 (Linux; Hisense) Chrome/88.0 VIDAA/6.0"}
T0 = time.time()
now = {"id": "tv-teste", "state": "STOPPED", "position": 0, "duration": 0, "go": 0}


def say(*a):
    print("CAST %5.1f" % (time.time() - T0), *a, flush=True)


def get(url, timeout=60):
    return urlopen(Request(url, headers=AGENT), timeout=timeout)


def tell(**what):
    now.update(what)
    urlopen(Request(APP + "/api/receiver/status", json.dumps(now).encode(), AGENT), timeout=10).read()


def wait_for(action):
    end = time.time() + 90
    while time.time() < end:
        try:
            c = json.load(get(APP + "/api/receiver/wait?id=tv-teste&name=TV%20Teste", 35))
        except OSError:
            time.sleep(1)       # (the app is not open yet)
            continue
        if c.get("action") == action:
            return c
    say("NOT OK: nothing was sent")
    sys.exit(1)


def decoded(f, *how):
    return subprocess.run(["ffmpeg", "-v", "error", "-i", f, *how, "-"], capture_output=True).stdout


def begins(f, which):
    return float(subprocess.run(["ffprobe", "-v", "error", "-select_streams", which, "-show_entries", "stream=start_time",
                                 "-of", "csv=p=0", f], capture_output=True).stdout.split(b"\n")[0])


def pictures(f):
    lines = decoded(f, "-map", "0:v", "-fps_mode" if new else "-vsync", "passthrough", "-f", "framemd5").decode().splitlines()
    return [l.split(",")[-1].strip() for l in lines if l and l[0] != "#"]


def beeps(f):
    s = array.array("h", decoded(f, "-map", "0:a", "-ac", "1", "-ar", "48000", "-f", "s16le"))
    at, i = [], 0
    while i < len(s):
        if abs(s[i]) > 2500:
            at.append(i / 48000)
            i += 24000
        else:
            i += 1
    return at


def check(what, base, token, src, at):
    start = json.load(get("%s/seek?t=%s&src=%s&ss=%s" % (base, token, src, at)))["start"] if at else 0.0
    f, t = "%s/got-%d.mp4" % (OUT, at), time.time()
    with get("%s/remux?t=%s&src=%s&ss=%s&audio=0" % (base, token, src, at)) as r, open(f, "wb") as o:
        first = r.read(1000)
        said = time.time() - t
        o.write(first)
        while True:
            b = r.read(1 << 16)
            if not b:
                break
            o.write(b)
    took = time.time() - t
    have, want = pictures(f), whole
    begin = want.index(have[0]) if have and have[0] in want else -1
    same = begin >= 0 and have == want[begin:begin + len(have)] and begin + len(have) >= len(want) - 1
    # When the TV shows it, less when it is in the film: the picture, and the sound.
    away = start + (begins(f, "v:0") if have else 0) - begin / (24000 / 1001)
    late = begins(f, "a:0") + start
    heard = [b + late for b in beeps(f)]
    off = [b - round(b) - away for b in heard] or [9]
    off = max(off, key=abs)
    # (Where the film was made with the sound ahead in the file, its first half second is not there after a jump.)
    ok = same and abs(away) < 0.1 and abs(off) < 0.035 and len(heard) >= len(have) / 24 - 2 and late - start < 0.8
    say("%s %s: %d pictures (%s), start %.2f (off by %.3f), %d beeps (after the picture by %.3f), first byte %.2f s, %.1f s in all" % (
        what, "OK" if ok else "NOT OK", len(have), "the same" if same else "NOT THE SAME", start, away, len(heard), off, said, took))
    return ok


new = b"fps_mode" in subprocess.run(["ffmpeg", "-hide_banner", "-h", "full"], capture_output=True).stdout
whole = pictures(FILM)
c = wait_for("play")
url = c["stream"]["url"]
say("the phone sent", url, "from", c.get("position"))
media = json.load(get(APP + "/api/media"))
port = media["base"].rsplit(":", 1)[1]
if "18080" in APP:
    subprocess.run(["adb", "forward", "tcp:18081", "tcp:" + port], check=True, stdout=subprocess.DEVNULL)
    port = "18081"
base, src = "http://127.0.0.1:" + port, quote(url, safe="")
say("the phone's address:", media["base"])
tell(state="LOADING", go=c.get("go", 0))
p = json.load(get("%s/probe?t=%s&src=%s" % (base, media["token"], src)))
say("probe:", [s["codec_name"] for s in p["streams"]], p["format"]["duration"])
tell(state="PLAYING", duration=float(p["format"]["duration"]))
threading.Thread(target=lambda: [wait_for("stop") for _ in range(9)], daemon=True).start()
good = check("ON SCREEN", base, media["token"], src, 0)
for i in range(60):
    if os.path.exists(OUT + "/away"):
        break
    time.sleep(1)
    tell(position=min(50, i))
good = check("PHONE ASLEEP", base, media["token"], src, 25) and good
say("ALL OK" if good else "NOT OK")
