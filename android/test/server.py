#!/usr/bin/env python3
# A pretend add-on for the emulator test: one series, whose episodes are the
# video given, and nothing else.
# server.py <port> <video> <video for a TV> <video without subtitles> <its subtitles>
# (GET /cast: from then on, the second one. GET /plain: the third.)
import io, json, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qsl, unquote, urlparse
from PIL import Image, ImageDraw

PORT, FILMS = int(sys.argv[1]), [open(f, "rb").read() for f in sys.argv[2:5]]
NOW = [0]
HERE = "http://10.0.2.2:%d" % PORT          # this computer, seen from the emulator
T0 = time.time()
ASKED = set()


class H(BaseHTTPRequestHandler):
    def log_message(s, *a):
        print("%6.1f" % (time.time() - T0), unquote(s.path)[:160], s.headers.get("Range") or "", flush=True)

    def out(s, b, t="application/json"):
        s.send_response(200)
        s.send_header("Content-Type", t)
        s.send_header("Content-Length", str(len(b)))
        s.end_headers()
        s.wfile.write(b)

    def do_GET(s):
        u = urlparse(s.path)
        q = dict(parse_qsl(u.query))
        if u.path == "/cast":
            NOW[0] = 1
            s.out(b"{}")
        elif u.path == "/plain":
            NOW[0] = 2
            s.out(b"{}")
        elif u.path.startswith(("/film/", "/other/", "/plain/")):
            FILM = FILMS[["film", "other", "plain"].index(u.path.split("/")[1])]
            r = s.headers.get("Range") or ""
            if u.path not in ASKED and u.path.startswith("/film"):
                ASKED.add(u.path)
                time.sleep(6)       # time enough for the game to come up
            f = int(r[6:].split("-")[0] or 0) if r.startswith("bytes=") else 0
            s.send_response(206 if r else 200)
            s.send_header("Content-Type", "video/x-matroska" if u.path.startswith("/other") else "video/mp4")
            s.send_header("Accept-Ranges", "bytes")
            s.send_header("Content-Length", str(len(FILM) - f))
            if r:
                s.send_header("Content-Range", "bytes %d-%d/%d" % (f, len(FILM) - 1, len(FILM)))
            s.end_headers()
            try:
                s.wfile.write(FILM[f:])
            except OSError:
                pass
        elif u.path.startswith("/stream/"):
            # (First two that are better by their names and have no film: the
            # app has to go on to the good one by itself.)
            good = {"name": "720p", "title": "Exemplo 720p WEB 1.2 GB", "url": HERE + ("/film/%s", "/other/%s.mkv", "/plain/%s")[NOW[0]] % u.path[-12:-5]}
            dead = [{"name": "1080p", "title": "Exemplo.1080p.BluRay.x264 2.1 GB", "url": HERE + "/gone/a.mkv"},
                    {"name": "1080p", "title": "Exemplo.1080p.WEB-DL.x264 1.9 GB", "url": HERE + "/page/b.mkv"}]
            s.out(json.dumps({"streams": [good] + ([] if NOW[0] else dead)}).encode())
        elif u.path.startswith("/page/"):
            s.out(b"<html><body>limite atingido</body></html>", "text/html")
        elif u.path.startswith("/subtitles/"):
            s.out(json.dumps({"subtitles": [{"id": "1", "lang": "por", "url": HERE + "/a.srt"}]}).encode())
        elif u.path.startswith("/s/subtitles/"):
            s.out(json.dumps({"subtitles": [{"id": "1", "lang": "por", "url": HERE + "/late.srt"}]}).encode())
        elif u.path == "/late.srt":
            s.out(open(sys.argv[5], "rb").read(), "text/plain")
        elif u.path == "/a.srt":
            s.out("".join("%d\n00:00:%02d,000 --> 00:00:%02d,900\nSegundo %d\n\n" % (i + 1, i, i, i) for i in range(60)).encode(), "text/plain")
        elif u.path.startswith("/meta/"):
            s.out(json.dumps({"meta": {
                "id": "tt9000001", "type": "series", "name": "Série de Exemplo",
                "poster": HERE + "/bg.png?w=600&h=900", "background": HERE + "/bg.png?w=1920&h=1080",
                "description": "Two families clash in a war that threatens to topple empires and lives.", "cast": ["Nome Um", "Nome Dois"],
                "videos": [{"id": "tt9000001:1:%d" % e, "season": 1, "episode": e, "title": "Parte %d" % e,
                            "overview": "Harry is sent to calm things down after a deal goes wrong between the two families.",
                            "thumbnail": HERE + "/bg.png?w=640&h=360&e=%d" % e,
                            "released": "2020-01-01T00:00:00.000Z"} for e in range(1, 7)]}}).encode())
        elif u.path == "/mymemory/get":     # the translator (Translator): nobody outside is asked
            s.out(json.dumps({"responseStatus": 200, "responseData": {"translatedText":
                              "Texto em português: duas famílias entram em guerra e o Harry tenta acalmar tudo."}}).encode())
        elif u.path == "/bg.png":
            w, h = int(q.get("w", 400)), int(q.get("h", 560))
            m = Image.new("RGB", (w, h))
            d = ImageDraw.Draw(m)
            for y in range(h):
                d.line((0, y, w, y), fill=(60, 60 + y * 60 // h, 90 + y * 90 // h))
            b = io.BytesIO()
            m.save(b, "PNG")
            s.out(b.getvalue(), "image/png")
        else:
            s.send_error(404)


ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
