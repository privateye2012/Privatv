#!/usr/bin/env python3
# A pretend TV's own player (DLNA), as hard as the real ones: it never says
# how long the film is, asks for permission whenever its player is opened, and
# does not hear a jump in the first seconds of a film. It reads the film as a
# TV does and says what it was told, and which subtitle it finds.
# dlna.py <port> [mode...] ; modes: raw (refuses films with subtitles inside),
# deaf (never jumps), busy (refuses a film while another plays), same (says
# yes and goes on with the old one), rewind (paused, it goes on from the
# beginning), silent=<what> (what it does not know - inside, dts, mkv, mp4... -
# it opens, shows an error on its screen, says nothing here and closes),
# mute=<what> (the same, and it is left "opening" for ever), sleepy (paused 6 s, it closes the film), adb (the phone is an
# emulator), reads=<film> (reads at the film's own pace, and says when it
# stops coming; GET /check then compares it all with that film)
import html, re, subprocess, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.request import ProxyHandler, Request, build_opener

PORT, MODES = int(sys.argv[1]), sys.argv[2:]
HATES = [m[7:] for m in MODES if m.startswith("silent=")]
MUTE = [m[5:] for m in MODES if m.startswith("mute=")]
FILM = next((m[6:] for m in MODES if m.startswith("reads=")), "")
ways = {}
T0 = time.time()
net = build_opener(ProxyHandler({}))
tv = dict(state="NO_MEDIA_PRESENT", uri="", at=0.0, since=0.0, opened=0.0, ready=0.0, status="OK", length=1.0, polls=0)
asked = 0


def say(*a):
    print("TV %5.1f" % (time.time() - T0), *a, flush=True)


def here(url):
    m = re.match(r"http://([^/:]+):(\d+)", url)
    if "adb" not in MODES or not m:
        return url
    if m[2] not in ways:
        ways[m[2]] = str(18082 + len(ways))
        subprocess.run(["adb", "forward", "tcp:" + ways[m[2]], "tcp:" + m[2]], check=True, stdout=subprocess.DEVNULL)
    return "http://127.0.0.1:" + ways[m[2]] + url[m.end():]


# As a TV does: ten seconds ahead of what it shows, and no more.
class Reader(threading.Thread):
    now = None

    def __init__(self, url, at):
        super().__init__(daemon=True)
        self.url, self.at, self.off = here(url), at, False
        if Reader.now:
            Reader.now.off = True
        Reader.now = self
        self.start()

    def run(self):
        start = got = said = 0
        try:
            size = int(net.open(Request(self.url, method="HEAD"), timeout=20).headers["Content-Length"])
            start = int(size * self.at / tv["length"])
            r = net.open(Request(self.url, headers={"Range": "bytes=%d-" % start}), timeout=12)
            while not self.off and start + got < size:
                if (start + got) / size * tv["length"] > pos() + 10:
                    time.sleep(0.2)
                    continue
                b = r.read(65536)
                if not b:
                    raise OSError("cut")
                got += len(b)
                if time.time() - said > 5:
                    said = time.time()
                    say("  reading: %.1f MB, up to %.0f s; it shows %.0f s" % (got / 1e6, (start + got) / size * tv["length"], pos()))
        except OSError as e:
            if not self.off:
                say("NOT OK: the film stopped coming after %.1f MB: %s" % (got / 1e6, e))


def frames(f):
    o = subprocess.run(["ffmpeg", "-v", "error", "-i", f, "-map", "0:v", "-c", "copy", "-f", "framemd5", "-"], capture_output=True, text=True).stdout
    return [l.split(",")[-1].strip() for l in o.splitlines() if l and l[0] != "#"]


def check():
    whole = FILM + ".tv.mkv"
    with net.open(here(tv["uri"]), timeout=60) as r, open(whole, "wb") as o:
        o.write(r.read())
    a, b = frames(FILM), frames(whole)
    n = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "s:m:title:JIMMY", "-show_entries", "packet=pts_time", "-of", "csv=p=0", whole],
                       capture_output=True, text=True).stdout.split()
    say("%s: %d pictures, %s; %d subtitles inside; at %.0f s, %s" % (
        "ALL OK" if a and a == b and n else "NOT OK", len(b), "the same" if a == b else "NOT THE SAME", len(n), pos(), state()))


def knows(url, what):
    if "inside" in what and url.endswith(".mkv"):
        out = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "s:m:title:JIMMY", "-show_entries", "stream=index", "-of", "csv=p=0", here(url)],
                             capture_output=True, text=True).stdout
        if out.strip():
            return "inside"
    if any(w not in ("inside", "mkv", "mp4") for w in what):
        out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=codec_name:stream_disposition=default", "-of", "csv=p=0", here(url)],
                             capture_output=True, text=True).stdout.split()
        for w in what:
            if any(o.split(",")[0] == w and o.split(",")[1] == "1" for o in out):
                return w
    return next((w for w in what if url.split("?")[0].endswith("." + w)), "")


def pos():
    if "sleepy" in MODES and tv["state"] == "PAUSED_PLAYBACK" and time.time() - tv["since"] > 6:
        say("closes the film by itself")
        tv.update(state="STOPPED", at=0.0)
    if tv["state"] == "PLAYING" and time.time() < tv["ready"]:
        return tv["at"]
    return tv["at"] + (time.time() - max(tv["since"], tv["ready"]) if tv["state"] == "PLAYING" else 0)


def state():
    return "TRANSITIONING" if tv["state"] == "PLAYING" and time.time() < tv["ready"] else tv["state"]


def hms(t):
    return "%02d:%02d:%02d" % (t // 3600, t // 60 % 60, t % 60)


def look(url):
    try:
        h = net.open(Request(here(url), method="HEAD"), timeout=20)
        r = net.open(Request(here(url), headers={"Range": "bytes=0-65535"}), timeout=20)
        return "%s, %s bytes, %s" % (r.status, h.headers["Content-Length"], h.headers["Content-Type"]), r.read(4)
    except OSError as e:
        return "NOT OK: " + str(e), b""


def subtitle(url, at):
    out = subprocess.run(["ffmpeg", "-v", "error", "-copyts"] + (["-ss", "%.2f" % at] if at > 10 else []) + ["-i", here(url), "-to", "%.2f" % (at + 4),
                          "-map", "0:s:m:title:JIMMY", "-f", "srt", "-"], capture_output=True, text=True).stdout
    found = [m for m in re.findall(r"(\d+):(\d+):(\d+),\d+ --> .*\n(.*)", out) if int(m[1]) * 60 + int(m[2]) >= int(at)]
    say("  subtitle from %.0f s:" % at, "%s at %d s" % (found[0][3], int(found[0][1]) * 60 + int(found[0][2])) if found else "none")


class Tv(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def out(self, d, status=200):
        d = d.encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/xml")
        self.send_header("Content-Length", str(len(d)))
        self.end_headers()
        self.wfile.write(d)

    def refuse(self, code, why):
        say("  refused:", code, why)
        self.out('<s:Envelope xmlns:s="x"><s:Body><s:Fault><detail><UPnPError><errorCode>%d</errorCode><errorDescription>%s'
                 '</errorDescription></UPnPError></detail></s:Fault></s:Body></s:Envelope>' % (code, why), 500)

    def do_GET(self):
        if self.path == "/check":
            check()
            return self.out("")
        self.out('<?xml version="1.0"?><root xmlns="urn:schemas-upnp-org:device-1-0"><device><friendlyName>Hisense Sala</friendlyName>'
                 '<modelName>55A7</modelName><serviceList><service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>'
                 '<controlURL>/avt</controlURL></service><service><serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType>'
                 '<controlURL>/cm</controlURL></service></serviceList></device></root>')

    def do_POST(self):
        global asked
        b = self.rfile.read(int(self.headers["Content-Length"])).decode()
        a = self.headers["SOAPAction"].split("#")[1].strip('"')
        r = ""
        if a == "GetProtocolInfo":
            return self.out('<s:Envelope xmlns:s="x"><s:Body><u:GetProtocolInfoResponse xmlns:u="y"><Source></Source><Sink>http-get:*:video/mp4:*,'
                            'http-get:*:video/x-mkv:*,http-get:*:audio/mpeg:*</Sink></u:GetProtocolInfoResponse></s:Body></s:Envelope>')
        if a == "SetAVTransportURI":
            u = html.unescape(re.search("<CurrentURI>(.*?)</CurrentURI>", b)[1])
            m = html.unescape(re.search("<CurrentURIMetaData>(.*?)</CurrentURIMetaData>", b)[1])
            long = re.search('<res duration="(.*?)"', m)
            on = tv["state"] in ("PLAYING", "PAUSED_PLAYBACK")
            tv["length"] = sum(float(x) * k for x, k in zip(long[1].split(":"), (3600, 60, 1))) if long else 1.0
            inside = knows(u, ["inside"])
            beside = re.search('pv:subtitleFileUri="(.*?)"', m)
            say("FILM", "with subtitles inside" if inside else "as it is", "| length", long[1] if long else "unknown", "|", u.split("/")[-1][:20],
                re.search(r'http-get:\*:(.*?):', m)[1], look(u)[0], "| beside: " + (look(html.unescape(beside[1]))[0] if beside else "none"))
            if on and "busy" in MODES:
                return self.refuse(705, "Transport is locked")
            if not on:
                asked += 1
                say("  PERMISSION asked, time number", asked)
                time.sleep(2.5)
            if not (on and "same" in MODES):
                bad = "raw" in MODES and inside
                tv.update(uri=u, at=0.0, since=time.time(), ready=time.time() + 1.5, opened=time.time(), status="OK",
                          state="STOPPED" if not on or bad else "PLAYING")
                if bad:
                    tv["status"] = "ERROR_OCCURRED"
        elif a == "Play" and tv["status"] == "OK":
            if tv["state"] == "STOPPED":
                tv.update(at=0.0, ready=time.time() + 1.5, opened=time.time())
            if tv["state"] == "PAUSED_PLAYBACK" and "rewind" in MODES:
                say("goes on from the beginning")
                tv.update(at=0.0)
            if tv["state"] != "PLAYING":
                tv.update(at=pos(), since=time.time(), state="PLAYING")
                no = knows(tv["uri"], HATES + MUTE)
                if no:
                    say('  "FILE NOT SUPPORTED":', no, "(and says nothing)")
                    tv.update(ready=time.time() + 9999, at=0.0)
                    if no in HATES:
                        threading.Timer(3.5, lambda u=tv["uri"]: tv["uri"] == u and tv.update(state="STOPPED", at=0.0)).start()
                    return self.out("<ok/>")
                if FILM:
                    Reader(tv["uri"], tv["at"])
            threading.Timer(1.6, lambda: subtitle(tv["uri"], pos())).start()
        elif a == "Pause":
            tv.update(at=pos(), state="PAUSED_PLAYBACK", since=time.time())
        elif a == "Stop":
            tv.update(at=0.0, state="STOPPED", status="OK")
        elif a == "Seek":
            h, m, s = re.search("<Target>(.*?)</Target>", b)[1].split(":")
            to = int(h) * 3600 + int(m) * 60 + int(s)
            heard = "deaf" not in MODES and time.time() - tv["opened"] > 4.5
            say("Seek to", to, "" if heard else "(not heard)")
            if heard:
                tv.update(at=float(to), since=time.time(), ready=time.time() + 0.8)
                threading.Thread(target=subtitle, args=(tv["uri"], to)).start()
                if FILM:
                    Reader(tv["uri"], to)
        if a == "GetPositionInfo":
            tv["polls"] += 1
            r = "<TrackDuration>00:00:00</TrackDuration><TrackURI>%s</TrackURI><RelTime>%s</RelTime>" % (html.escape(tv["uri"]), hms(pos()))
        elif a == "GetTransportInfo":
            r = "<CurrentTransportState>%s</CurrentTransportState><CurrentTransportStatus>%s</CurrentTransportStatus>" % (state(), tv["status"])
        elif a != "SetAVTransportURI" and a != "Seek":
            say(a, "->", state(), "at %.0f" % pos(), "| asked where it was %d times" % tv["polls"])
        self.out('<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><u:%sResponse '
                 'xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">%s</u:%sResponse></s:Body></s:Envelope>' % (a, r, a))


ThreadingHTTPServer(("0.0.0.0", PORT), Tv).serve_forever()
