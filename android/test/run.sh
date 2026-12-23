#!/bin/bash
# Runs inside android-test.yml, with the emulator already on.
set -uo pipefail
cd "$(dirname "$0")/../.."
P=pt.jimmy.tv
OUT=$(mktemp -d)
T0=$(date +%s)
t() { echo $(( $(date +%s) - T0 )); }

# A film nobody can mistake for a menu: bright moving bars.
ffmpeg -v error -f lavfi -i "testsrc2=s=1280x720:r=24:d=240" -f lavfi -i "sine=f=300:d=240" \
    -c:v libx264 -preset veryfast -profile:v high -pix_fmt yuv420p -g 48 -b:v 2500k -c:a aac -ac 2 -movflags +faststart "$OUT/film.mp4"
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

adb root; adb wait-for-device; sleep 2
adb install -r jimmy-test.apk || exit 1
adb logcat -c; adb logcat -G 8M
adb logcat -v time > "$OUT/logcat.txt" &

# The first time: makes its folders. Then the pretend add-on goes in.
adb shell am start -W -n $P/.JimmyActivity
sleep 20; shot first
adb shell am force-stop $P
U=$(adb shell stat -c %U /data/data/$P | tr -d '\r')
D=/data/data/$P/files
adb shell "ls -R $D | head -40"
cat > "$OUT/addons.json" <<J
[{"manifest":{"catalogs":[],"id":"t.x","idPrefixes":["tt"],"name":"Exemplo","resources":["meta","stream"],"types":["movie","series"],"version":"1.0.0"},"transportUrl":"http://10.0.2.2:8099/manifest.json"}]
J
adb push "$OUT/addons.json" $D/profiles/local/addons.json
adb shell "chown -R $U:$U $D; restorecon -R $D"

ENVS=$(printf 'PRIVATV_MPV_DEBUG=1' | base64 -w0)
adb shell am start -W -n $P/.JimmyActivity -a android.intent.action.VIEW -d jimmytv://ver/series/tt9000001 -e extraenvvars "$ENVS"
sleep 18; shot detail
echo "$(t) s: OK (play)"; key KEYCODE_DPAD_CENTER
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do sleep 2; shot "p$i"; done
sleep 8; shot film1; sleep 3; shot film2
echo "$(t) s: pausa"; key KEYCODE_DPAD_CENTER; sleep 3; shot pause
key KEYCODE_BACK; sleep 1; key KEYCODE_BACK; sleep 4; shot back
adb shell dumpsys SurfaceFlinger --list | grep -i "$P" || true
adb shell dumpsys SurfaceFlinger | grep -iE "^GLES|vendor|renderer" | head -3

python3 - "$OUT" <<'P'
import sys
from PIL import Image, ImageChops
o = sys.argv[1]
a, b = (Image.open(f"{o}/film{i}.png").convert("RGB").resize((192, 108)) for i in (1, 2))
diff = sum(sum(p) for p in ImageChops.difference(a, b).getdata()) / (192 * 108 * 3)
loud = sum(1 for r, g, v in a.getdata() if max(r, g, v) - min(r, g, v) > 150) / (192 * 108)
print("FILM %s: moves %.1f, colours %.2f" % ("OK" if diff > 2 and loud > 0.2 else "NOT ON SCREEN", diff, loud))
P
kill $SERVER
adb shell "cat /data/data/$P/cache/freeze.log" 2>/dev/null
echo "== server"; tail -40 "$OUT/server.log"
echo "== app"; grep -iE "privatv|libmpv|mpv\[|MediaCodec|AndroidRuntime|DEBUG  |ANR|EGL|qt\." "$OUT/logcat.txt" | grep -v "chatty" | cut -c1-260 | tail -400
convert "$OUT"/p*.jpg -resize 640x640 miff:- | montage - -tile 3x -geometry +4+4 -quality 80 "$OUT/sheet.jpg"
for f in first detail film1 film2 pause back sheet; do keep "$OUT/$f.jpg"; done
gzip -9 "$OUT/logcat.txt"; keep "$OUT/logcat.txt.gz"
