#!/bin/bash
# Runs inside android-test.yml, with the emulator already on.
set -uo pipefail
cd "$(dirname "$0")/../.."
P=pt.jimmy.tv
OUT=$(mktemp -d)
T0=$(date +%s)
t() { echo $(( $(date +%s) - T0 )); }

# A film nobody can mistake for a menu: bright moving bars.
printf '1\n00:00:01,000 --> 00:03:50,000\nEsta é uma legenda de exemplo,\nem duas linhas.\n' > "$OUT/a.srt"
ffmpeg -v error -f lavfi -i "testsrc2=s=1280x720:r=24:d=240" -f lavfi -i "sine=f=300:d=240" -i "$OUT/a.srt" \
    -map 0 -map 1 -map 2 -c:s mov_text -metadata:s:s:0 language=por -c:v libx264 -preset veryfast -profile:v high -pix_fmt yuv420p -g 48 -b:v 2500k -c:a aac -ac 2 -movflags +faststart "$OUT/film.mp4"
python3 android/test/server.py 8099 "$OUT/film.mp4" > "$OUT/server.log" 2>&1 &
SERVER=$!

shot() {
    adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null
    convert "$OUT/$1.png" -resize 960x960 -quality 82 "$OUT/$1.jpg"
}
keep() {        # as a git blob: seen only by who has its number
    python3 - "$1" <<'P' | gh api -X POST "repos/$GITHUB_REPOSITORY/git/blobs" --input - --jq .sha | sed "s#^#BLOB $NAME $(basename "$1") #"
import base64, json, sys
print(json.dumps({"encoding": "base64", "content": base64.b64encode(open(sys.argv[1], "rb").read()).decode()}))
P
}
key() { adb shell input keyevent "$1"; }

adb install -r jimmy-test.apk || exit 1
adb logcat -c; adb logcat -G 8M
adb logcat -v time > "$OUT/logcat.txt" &

# (Whatever the app would ask of others, it asks of the pretend server.)
ENVS=$(printf 'PRIVATV_MPV_DEBUG=1\tPRIVATV_WIKI_TEST=http://10.0.2.2:8099' | base64 -w0)

# The first time: makes its folders. Then the pretend add-on goes in.
adb shell am start -W -n $P/.JimmyActivity -e extraenvvars "$ENVS"
sleep 20; shot first
adb shell am force-stop $P
# (Not every image lets adb be root: as the app itself, which a debug build allows.)
D=/data/user/0/$P/files
adb shell run-as $P ls -R files | head -40
cat > "$OUT/addons.json" <<J
[{"manifest":{"catalogs":[],"id":"t.x","idPrefixes":["tt"],"name":"Exemplo","resources":["meta","stream"],"types":["movie","series"],"version":"1.0.0"},"transportUrl":"http://10.0.2.2:8099/manifest.json"}]
J
adb push "$OUT/addons.json" /data/local/tmp/addons.json
adb shell chmod 644 /data/local/tmp/addons.json
adb shell "run-as $P cp /data/local/tmp/addons.json $D/profiles/local/addons.json && run-as $P head -c 60 $D/profiles/local/addons.json" || exit 1

adb shell am start -W -n $P/.JimmyActivity -a android.intent.action.VIEW -d jimmytv://ver/series/tt9000001 -e extraenvvars "$ENVS"
sleep 18; shot detail
echo "$(t) s: OK (play)"; key KEYCODE_DPAD_CENTER
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do sleep 2; shot "p$i"; done
sleep 8; shot film1; sleep 3; shot film2
# Out to the home screen in the middle of the film, and back.
key KEYCODE_HOME; sleep 4; adb shell am start -n $P/.JimmyActivity > /dev/null; sleep 3
shot return             # (paused, on a TV: the picture is there all the same)
case "$NAME" in tv*) key KEYCODE_MEDIA_PLAY_PAUSE;; esac
sleep 4; shot again1; sleep 3; shot again2
echo "$(t) s: pausa"; key KEYCODE_MEDIA_PLAY_PAUSE; sleep 3; shot pause
key KEYCODE_BACK; sleep 1; key KEYCODE_BACK; sleep 4; shot back
adb shell dumpsys SurfaceFlinger --list | grep -i "$P" || true
adb shell dumpsys SurfaceFlinger | grep -iE "^GLES|vendor|renderer" | head -3

python3 - "$OUT" <<'P'
import sys
from PIL import Image, ImageChops
o = sys.argv[1]
for what, one, two in (("FILM", "film1", "film2"), ("BACK FROM HOME", "return", ""), ("AFTER HOME", "again1", "again2")):
    a, b = (Image.open(f"{o}/{i}.png").convert("RGB").resize((192, 108)) for i in (one, two or one))
    diff = sum(sum(p) for p in ImageChops.difference(a, b).getdata()) / (192 * 108 * 3)
    # (The top left, away from what the controls darken.)
    loud = sum(1 for r, g, v in a.crop((0, 25, 192, 60)).getdata() if max(r, g, v) - min(r, g, v) > 100) / (192 * 35)
    print("%s %s: moves %.1f, colours %.2f" % (what, "OK" if (diff > 2 or not two) and loud > 0.2 else "NOT ON SCREEN", diff, loud))
P
kill $SERVER
grep -a "vídeo: " "$OUT/logcat.txt" | sed 's/.*vídeo: /WAY /'     # how the film was shown
adb shell run-as $P cat cache/freeze.log 2>/dev/null
echo "== server"; tail -40 "$OUT/server.log"
echo "== app"; grep -iE "privatv|libmpv|mpv\[|MediaCodec|AndroidRuntime|DEBUG  |ANR|EGL|qt\." "$OUT/logcat.txt" | grep -v "chatty" | cut -c1-260 | tail -400
convert "$OUT"/p*.jpg -resize 640x640 miff:- | montage - -tile 3x -geometry +4+4 -quality 80 "$OUT/sheet.jpg"
for f in first detail film1 film2 return again1 again2 pause back sheet; do keep "$OUT/$f.jpg"; done
gzip -9 "$OUT/logcat.txt"; keep "$OUT/logcat.txt.gz"
