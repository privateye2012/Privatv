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
# And one for a TV's browser, that has to be converted for it: a beep each second, in AC-3.
ffmpeg -v error -f lavfi -i "testsrc2=s=1280x720:r=24000/1001:d=60" -f lavfi -i "aevalsrc='if(lt(mod(t,1),0.04),0.8*sin(2*PI*1000*t),0)':s=48000:d=60" \
    -c:v libx264 -preset veryfast -pix_fmt yuv420p -g 240 -bf 3 -b:v 2500k -c:a ac3 -ac 6 -b:a 448k "$OUT/cast.mkv"
# And one with speech, whose subtitles (an add-on's) are 3.4 s early.
python3 android/test/speech.py "$OUT/speech.wav" "$OUT/late.srt" 150
ffmpeg -v error -i "$OUT/film.mp4" -i "$OUT/speech.wav" -map 0:v -map 1:a -t 150 -c:v copy -c:a aac -ar 48000 -ac 2 -movflags +faststart "$OUT/plain.mp4"
python3 android/test/server.py 8099 "$OUT/film.mp4" "$OUT/cast.mkv" "$OUT/plain.mp4" "$OUT/late.srt" > "$OUT/server.log" 2>&1 &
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
mem() { echo "MEMORY $1: $(adb shell dumpsys meminfo $P | tr -d '\r' | grep -E "TOTAL( PSS)?:" | head -1 | grep -oE "[0-9]+" | head -1) kB"; }
pid() { adb shell pidof $P | tr -d '\r'; }
front() { adb shell dumpsys activity activities | grep -E "ResumedActivity" | grep -q "$P/"; }      # is it on the screen?
ticks() { adb shell cat /proc/"$(adb shell pidof $P | tr -d '\r')"/stat | awk '{print $14+$15}'; }     # processor time, in hundredths

adb install -r jimmy-test.apk || exit 1
# (The emulator's own "Pixel Launcher isn't responding" would cover everything.)
adb shell settings put global hide_error_dialogs 1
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

# (With the screen at the film's rate, that only a TV has: see "filme a".)
adb shell "run-as $P sed -i 's/^.General./&\\nmatchRate=true/' $D/device.ini; run-as $P grep -c matchRate $D/device.ini"

adb shell am start -W -n $P/.JimmyActivity -a android.intent.action.VIEW -d jimmytv://ver/series/tt9000001 -e extraenvvars "$ENVS"
sleep 18; shot detail; mem "the series"
echo "$(t) s: OK (play)"; key KEYCODE_DPAD_CENTER
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do sleep 2; shot "p$i"; done
sleep 8; shot film1; sleep 3; shot film2; mem "in the film"
# Out to the home screen in the middle of the film, and back.
key KEYCODE_HOME; sleep 4; adb shell am start -n $P/.JimmyActivity > /dev/null; sleep 3
shot return             # (paused, on a TV: the picture is there all the same)
case "$NAME" in tv*) key KEYCODE_MEDIA_PLAY_PAUSE;; esac
sleep 4; shot again1; sleep 3; shot again2
# The player's "Imagem": the film made to fill the screen.
key KEYCODE_DPAD_DOWN; for i in 1 2 3 4; do key KEYCODE_DPAD_RIGHT; done; key KEYCODE_DPAD_CENTER; sleep 2; shot picture
key KEYCODE_DPAD_RIGHT; key KEYCODE_DPAD_CENTER; sleep 1; key KEYCODE_BACK; sleep 5; shot fill
echo "$(t) s: pausa"; key KEYCODE_MEDIA_PLAY_PAUSE; sleep 3; shot pause
key KEYCODE_BACK; sleep 1; key KEYCODE_BACK; sleep 4; shot back; mem "out of the film"
key KEYCODE_HOME; sleep 9; mem "hidden"; A=$(ticks); sleep 6; echo "HIDDEN: $(( $(ticks) - A )) hundredths of a second of processor in 6 s"
adb shell am start -n $P/.JimmyActivity > /dev/null; sleep 3; shot woken
adb shell dumpsys SurfaceFlinger --list | grep -i "$P" || true
adb shell dumpsys SurfaceFlinger | grep -iE "^GLES|vendor|renderer" | head -3

# (Only a phone sends films to another TV: an Android TV has just the remote.)
case "$NAME" in tv*)
    adb forward tcp:18080 tcp:8080; curl -sm 15 http://127.0.0.1:18080/tv > "$OUT/tv.html"
    if cmp -s "$OUT/tv.html" web/remote.html; then echo "NO SENDING FROM HERE: OK"; else echo "NOT OK: a TV gives the page for other TVs"; fi | tee "$OUT/cast.log";;
esac

# From the phone to a TV without the app: a pretend TV (cast.py) opens the
# address in "its browser", the phone sends it an episode, and what arrives is
# compared with the original; then again with the app closed to the home
# screen, the screen off and Android saving battery.
case "$NAME" in phone*)
    adb shell am force-stop $P; curl -s http://127.0.0.1:8099/cast > /dev/null
    adb shell am start -W -n $P/.JimmyActivity -a android.intent.action.VIEW -d jimmytv://ver/series/tt9000001 -e extraenvvars "$ENVS" > /dev/null
    adb forward tcp:18080 tcp:8080
    python3 android/test/cast.py "$OUT/cast.mkv" "$OUT" > "$OUT/cast.log" 2>&1 &
    CAST=$!
    sleep 16; adb shell input tap 240 1218; sleep 3; shot tv1       # "Enviar para a TV"
    key KEYCODE_DPAD_CENTER; sleep 9; shot tv2                      # the only TV there is
    adb shell dumpsys activity services $P | grep -E "ServiceRecord|isForeground" | head -4
    key KEYCODE_HOME; sleep 2; key KEYCODE_SLEEP; sleep 1; adb shell dumpsys battery unplug > /dev/null
    adb shell dumpsys deviceidle force-idle; sleep 7; touch "$OUT/away"
    wait $CAST
    adb shell dumpsys deviceidle unforce > /dev/null; adb shell dumpsys battery reset
    key KEYCODE_WAKEUP; key KEYCODE_MENU; sleep 1; adb shell am start -n $P/.JimmyActivity > /dev/null; sleep 3; shot tv3
    grep -a "som para" "$OUT/logcat.txt" | tail -1
    cat "$OUT/cast.log"; for f in tv1 tv2 tv3; do keep "$OUT/$f.jpg"; done

    # The same to a TV's own player (dlna.py): its bar, the phone locked with
    # the app open and Android saving battery, then pause and play.
    adb shell am force-stop $P
    sed 's/"meta","stream"/"meta","stream","subtitles"/' "$OUT/addons.json" > "$OUT/addons2.json"
    adb push "$OUT/addons2.json" /data/local/tmp/addons2.json; adb shell chmod 644 /data/local/tmp/addons2.json
    adb shell "run-as $P cp /data/local/tmp/addons2.json $D/profiles/local/addons.json"
    python3 android/test/dlna.py 9999 adb "reads=$OUT/cast.mkv" > "$OUT/dlna.log" 2>&1 &
    DLNA=$!
    ENVS=$(printf 'PRIVATV_MPV_DEBUG=1\tPRIVATV_WIKI_TEST=http://10.0.2.2:8099\tPRIVATV_DLNA=http://10.0.2.2:9999/d.xml' | base64 -w0)
    adb shell am start -W -n $P/.JimmyActivity -a android.intent.action.VIEW -d jimmytv://ver/series/tt9000001 -e extraenvvars "$ENVS" > /dev/null
    sleep 16; adb shell input tap 240 1218; sleep 3; shot dlna1
    key KEYCODE_DPAD_CENTER
    for i in $(seq 30); do grep -q "Play ->" "$OUT/dlna.log" && break; sleep 1; done
    sleep 8; adb shell input swipe 170 1595 335 1595 600; sleep 5; shot dlna2
    N=$(grep -c "Seek to" "$OUT/dlna.log")
    echo "TV: the phone is locked now" >> "$OUT/dlna.log"
    key KEYCODE_SLEEP; sleep 1; adb shell dumpsys battery unplug > /dev/null; adb shell dumpsys deviceidle force-idle
    sleep 20
    adb shell dumpsys power | grep -m1 mWakefulness=; adb shell dumpsys deviceidle unforce > /dev/null; adb shell dumpsys battery reset
    echo "TV: the phone is open again" >> "$OUT/dlna.log"
    key KEYCODE_WAKEUP; key KEYCODE_MENU; sleep 3; shot dlna3
    adb shell input tap 541 1800; sleep 4; shot dlna4; adb shell input tap 541 1800; sleep 4; shot dlna5
    curl -s http://127.0.0.1:9999/check
    # Out of the app with Back (the page, the series, and twice at the
    # start): it only hides, for the film to go on.
    WAS=$(pid); for i in 1 2 3 4; do key KEYCODE_BACK; sleep 0.8; done; sleep 1; shot dlna6
    if [ "$(pid)" = "$WAS" ] && ! front; then echo "HIDDEN WHILE SENDING: OK"; else echo "NOT OK: closed (or still there) while sending"; fi >> "$OUT/dlna.log"
    [ "$N" -ge 1 ] || echo "NOT OK: the bar did nothing" >> "$OUT/dlna.log"
    [ "$(grep -c "PERMISSION" "$OUT/dlna.log")" = 1 ] || echo "NOT OK: permission asked again" >> "$OUT/dlna.log"
    grep -q "ALL OK" "$OUT/dlna.log" || echo "NOT OK: no film" >> "$OUT/dlna.log"
    kill $DLNA
    grep -a "TV: " "$OUT/logcat.txt" | sed 's/.*TV: /WAY TV: /' | tail -5      # what the phone found in it
    cat "$OUT/dlna.log"; for f in dlna1 dlna2 dlna3 dlna4 dlna5 dlna6; do keep "$OUT/$f.jpg"; done;;
esac

# The subtitles' menu, over the film, and their automatic timing.
adb shell am force-stop $P; curl -s http://127.0.0.1:8099/plain > /dev/null
python3 - "$OUT" <<'J'
import json, sys
a = json.load(open(sys.argv[1] + "/addons.json"))
a.append({"manifest": {"catalogs": [], "id": "t.s", "idPrefixes": ["tt"], "name": "Legendas", "resources": ["subtitles"], "types": ["movie", "series"],
                       "version": "1.0.0"}, "transportUrl": "http://10.0.2.2:8099/s/manifest.json"})
json.dump(a, open(sys.argv[1] + "/addons3.json", "w"))
J
adb push "$OUT/addons3.json" /data/local/tmp/addons3.json; adb shell chmod 644 /data/local/tmp/addons3.json
adb shell "run-as $P cp /data/local/tmp/addons3.json $D/profiles/local/addons.json"
adb shell am start -W -n $P/.JimmyActivity -a android.intent.action.VIEW -d jimmytv://ver/series/tt9000001 -e extraenvvars "$ENVS" > /dev/null
sleep 17; key KEYCODE_DPAD_DOWN; key KEYCODE_DPAD_UP; key KEYCODE_DPAD_CENTER; sleep 22; shot subs1
key KEYCODE_MENU; sleep 2; shot subs2
for i in 1 2 3; do key KEYCODE_DPAD_UP; done; for i in 1 2 3; do key KEYCODE_DPAD_RIGHT; done; sleep 1; shot subs3
key KEYCODE_DPAD_CENTER; sleep 10; shot subs4
{ grep -a "legenda" "$OUT/logcat.txt" | sed 's/.*legenda/SUBTITLE legenda/'
  grep -aqE "legenda acertada: \+3\.[345]" "$OUT/logcat.txt" && echo "SUBTITLE TIMING: OK" || echo "NOT OK: the subtitles were not put right"; } | tee "$OUT/subs.log"
adb shell am force-stop $P; adb shell "run-as $P cp /data/local/tmp/addons.json $D/profiles/local/addons.json"
for f in subs1 subs2 subs3 subs4; do keep "$OUT/$f.jpg"; done

# Back twice on the first screen closes the app: once does not, and it opens
# again as always.
adb shell am force-stop $P; adb shell am start -W -n $P/.JimmyActivity -e extraenvvars "$ENVS" > /dev/null; sleep 14
WAS=$(pid); key KEYCODE_BACK; sleep 1; shot leave1; ONCE=$(pid); front || ONCE=gone
sleep 4; key KEYCODE_BACK; sleep 1; key KEYCODE_BACK; sleep 4; shot leave2; TWICE=$(pid)
adb logcat -d -b crash | grep -A12 "Process: $P\|>>> $P" | head -30 | tee "$OUT/fell"
{ [ -n "$WAS" ] && [ "$ONCE" = "$WAS" ] && echo "BACK ONCE STAYS: OK" || echo "NOT OK: Back once closed it ($WAS, $ONCE)"
  [ -z "$TWICE" ] && ! front && echo "BACK TWICE CLOSES: OK" || echo "NOT OK: Back twice did not close it ($WAS, $TWICE)"
  [ -s "$OUT/fell" ] && echo "NOT OK: it fell while closing"
  adb shell am start -W -n $P/.JimmyActivity -e extraenvvars "$ENVS" > /dev/null; sleep 9
  front && echo "OPENS AGAIN: OK" || echo "NOT OK: does not open again"; } | tee "$OUT/leave.log"
shot leave3

python3 - "$OUT" <<'P' | tee "$OUT/verdict"
import sys
from PIL import Image, ImageChops
o = sys.argv[1]
for what, one, two in (("FILM", "film1", "film2"), ("BACK FROM HOME", "return", ""), ("AFTER HOME", "again1", "again2"), ("FILLED", "fill", "")):
    a, b = (Image.open(f"{o}/{i}.png").convert("RGB").resize((192, 108)) for i in (one, two or one))
    diff = sum(sum(p) for p in ImageChops.difference(a, b).getdata()) / (192 * 108 * 3)
    # (The top left, away from what the controls darken.)
    loud = sum(1 for r, g, v in a.crop((0, 25, 192, 60)).getdata() if max(r, g, v) - min(r, g, v) > 100) / (192 * 35)
    print("%s %s: moves %.1f, colours %.2f" % (what, "OK" if (diff > 2 or not two) and loud > 0.2 else "NOT ON SCREEN", diff, loud))
P
kill $SERVER
grep -a "filme a " "$OUT/logcat.txt" | sed 's/.*filme a /RATE /'
grep -a "vídeo: " "$OUT/logcat.txt" | sed 's/.*vídeo: /WAY /'     # how the film was shown
adb shell run-as $P cat cache/freeze.log 2>/dev/null
echo "== server"; tail -40 "$OUT/server.log"
echo "== app"; grep -iE "privatv|som para|libmpv|mpv\[|MediaCodec|AndroidRuntime|DEBUG  |ANR|EGL|qt\." "$OUT/logcat.txt" | grep -v "chatty" | cut -c1-260 | tail -400
convert "$OUT"/p*.jpg -resize 640x640 miff:- | montage - -tile 3x -geometry +4+4 -quality 80 "$OUT/sheet.jpg"
for f in first detail film1 film2 return again1 again2 picture fill pause back woken leave1 leave2 leave3 sheet; do keep "$OUT/$f.jpg"; done
gzip -9 "$OUT/logcat.txt"; keep "$OUT/logcat.txt.gz"
# (The job says it too, not only its log. A TV has not all these files.)
if cat "$OUT"/{verdict,cast.log,dlna.log,leave.log,subs.log} 2>/dev/null | grep -E "NOT ON SCREEN|NOT OK"; then exit 1; fi
exit 0
