#!/bin/bash
# Puts the app of the folder's commit in /usr/local/bin/privatv. Used by
# install.sh and update.sh.
#   app.sh                     install it
#   app.sh --check <commit>    is it ready to download?
#
# GitHub builds it for the usual TV-box systems (.github/workflows/box.yml),
# and the box only downloads it (5 MB) with the app still running. Compiling
# it here takes an hour or more, needs the app closed (2 GB of memory) and
# looked like a frozen box: that is only for other systems, or changes made
# in the folder.
#   PRIVATV_COMPILE=1   compile it here anyway
#   PRIVATV_NO_RESTART=1  (set by update.sh) wait for it, rather than compile
#
# Exit: 0 done / ready; 2 none is made for this system; 3 not there (yet);
# 1 failed.
set -uo pipefail

SRC="$(cd "$(dirname "$0")/.." && pwd)"
URL="${PRIVATV_APP_URL:-https://github.com/privateye2012/Privatv/releases/download/box}"
BIN=/usr/local/bin/privatv
BEFORE=/usr/local/lib/privatv/privatv.before    # to go back to (update.sh)

SYSTEM="$(. /etc/os-release 2>/dev/null; echo "${VERSION_CODENAME:-}")-$(dpkg --print-architecture 2>/dev/null)"
case "$SYSTEM" in       # those of box.yml
    noble-arm64|resolute-arm64|bookworm-arm64|trixie-arm64) MADE=1 ;;
    *) MADE=0 ;;
esac

address() { echo "$URL/jimmy-$1-$SYSTEM.gz"; }

# (Without following GitHub's redirect: that there is one is the answer.)
ready() {
    case "$(curl -s -o /dev/null --connect-timeout 15 --max-time 30 -w '%{http_code}' "$(address "$1")")" in
        200|302) return 0 ;;
        *) return 1 ;;
    esac
}

if [ "${1:-}" = --check ]; then
    [ "$MADE" -eq 1 ] || exit 2
    ready "${2:-}" && exit 0
    exit 3
fi

git_src() { git --no-optional-locks -c core.fileMode=false -c safe.directory="$SRC" -C "$SRC" "$@"; }

# Never half a file in its place, whenever the power goes.
put() {
    mkdir -p "$(dirname "$BEFORE")"
    if [ -x "$BIN" ]; then cp -p "$BIN" "$BEFORE.new" && mv -f "$BEFORE.new" "$BEFORE"; fi
    install -m 755 "$1" "$BIN.new" && sync "$BIN.new" && mv -f "$BIN.new" "$BIN" || { rm -f "$BIN.new"; return 1; }
}

download() {
    local commit tmp needs code=1
    commit="$(git_src rev-parse HEAD)" || return 2
    if ! git_src diff --quiet HEAD -- CMakeLists.txt src qml web i18n assets config third_party; then
        echo "    há alterações feitas nesta pasta"
        return 2
    fi
    # Just published: GitHub may still be at it (some ten minutes).
    local tries=1 i
    [ -n "${PRIVATV_NO_RESTART:-}" ] && tries=80
    for ((i = 1; i <= tries; i++)); do
        ready "$commit" && break
        [ "$i" -eq "$tries" ] && return 3
        [ $((i % 4)) -eq 1 ] && echo "    a versão para a box ainda está a ser preparada; à espera"
        sleep "${PRIVATV_APP_WAIT:-30}"
    done
    tmp="$(mktemp -d)" || return 1
    if ! curl -fsSL --retry 3 --connect-timeout 20 --speed-limit 500 --speed-time 60 -o "$tmp/app.gz" "$(address "$commit")"; then
        echo "    não foi possível descarregar"
        code=3
    elif ! gzip -dc "$tmp/app.gz" > "$tmp/privatv"; then
        echo "    o ficheiro chegou estragado"
        code=3
    elif chmod 755 "$tmp/privatv"; ! needs="$(ldd "$tmp/privatv" 2>&1)" || grep "not found" <<< "$needs"; then
        echo "    não serve neste sistema"
        code=2
    elif put "$tmp/privatv"; then
        code=0
    fi
    rm -rf "$tmp"
    return $code
}

# On the TV while the app is closed: a black screen looks like a frozen box.
STOPPED=0
screen() {
    [ "$STOPPED" -eq 1 ] && [ -w /dev/tty1 ] || return 0
    printf '\033[2J\033[8;10HJIMMY\033[10;10HA instalar a versão nova: %s\033[12;10HNão desligues a box. Pode demorar mais de uma hora.\033[13;10HA app abre sozinha no fim.\n' "$1" > /dev/tty1 2>/dev/null || true
}

compile() {
    # The app (with mpv and the trailers) uses a lot of the box's RAM and
    # CPU: closed while compiling, or the box freezes. It starts again at the
    # end; if it fails, in the version from before.
    if systemctl is-active --quiet privatv.service 2>/dev/null; then
        echo "    a parar a app enquanto compila"
        systemctl stop privatv.service || true
        STOPPED=1
        trap 'systemctl start privatv.service 2>/dev/null || true' EXIT
        trap 'exit 1' TERM INT HUP
        screen "a preparar"
    fi
    cmake -S "$SRC" -B "$SRC/build" -DCMAKE_BUILD_TYPE=Release || return 1
    # The biggest files need ~600 MB each to compile. Two at a time only when
    # there is room for them, otherwise one (slower, but it never freezes).
    local jobs=2 free line last=""
    free=$(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 0)
    [ "${free:-0}" -lt 1500 ] && jobs=1
    [ "${free:-0}" -gt 6000 ] && jobs=$(nproc)
    echo "    memória livre: ${free} MB, $jobs de cada vez"
    # Drop empty .o files left by a power cut mid-build (make would think
    # they are up to date).
    find "$SRC/build" -name "*.o" -size 0 -delete 2>/dev/null || true
    nice -n 10 cmake --build "$SRC/build" -j"$jobs" 2>&1 | while IFS= read -r line; do
        echo "$line"
        if [[ "$line" =~ ^\[\ *([0-9]+%)\] ]] && [ "${BASH_REMATCH[1]}" != "$last" ]; then
            last="${BASH_REMATCH[1]}"
            screen "$last"
        fi
    done || return 1
    put "$SRC/build/privatv"
}

if [ "$MADE" -eq 1 ] && [ -z "${PRIVATV_COMPILE:-}" ]; then
    echo "==> A descarregar a app para esta box"
    download
    case $? in
        0) echo "    pronta"; exit 0 ;;
        3)  if [ -n "${PRIVATV_NO_RESTART:-}" ]; then
                echo "A versão nova ainda não está pronta para descarregar, ou não há internet. Tenta outra vez mais tarde."
                exit 3
            fi ;;
        1) echo "não foi possível instalar (sem espaço?)"; exit 1 ;;
    esac
fi
echo "==> A compilar (na box pode demorar mais de uma hora)"
compile || { echo "a compilação falhou"; exit 1; }
