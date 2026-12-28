#!/bin/bash
# How privatv.service opens JIMMY on the box. Installed by install.sh in
# /usr/local/lib/privatv/run.sh.
#
# The app talks to the internet, to add-ons and to video files from anywhere:
# it runs as a user of its own ("privatv"), who can reach the screen, the
# sound, the remote and nothing else of the box. This starts as root only to
# hand it those, and then becomes the app.
#
# If the app does not stay open that way (a box with devices set up in some
# other manner), it opens as root, as it used to, by itself: a TV that shows
# nothing is worse. With the next version, or the next time the box is
# switched on, the right way is tried again.
#   run.sh            open it
#   run.sh --ended    (ExecStopPost) how did it end?
set -u

BIN="${PRIVATV_BIN:-/usr/local/bin/privatv}"
LIB=/var/lib/privatv
USER_NAME=privatv
HOME_DIR=$LIB/home
STATE=$LIB/run-state
SOURCE=$LIB/source
QUICK_SECS=60
NO_PICTURE=70       # the app closed itself: nothing was drawn (src/main.cpp)

now() { cut -d. -f1 /proc/uptime; }

# What happened with this version of the app (only names and numbers).
BUILD="" MODE=user QUICK=0 PROVED=0 BOOT="" START=0
load() {
    local k v
    [ -f "$STATE" ] && while IFS='=' read -r k v; do
        case "$k" in
            BUILD) BUILD="$v" ;; BOOT) BOOT="$v" ;;
            MODE) [ "$v" = root ] && MODE=root ;;
            QUICK|PROVED|START) [[ "$v" =~ ^[0-9]+$ ]] && printf -v "$k" '%s' "$v" ;;
        esac
    done < "$STATE"
}
save() {
    printf 'BUILD=%s\nMODE=%s\nQUICK=%s\nPROVED=%s\nBOOT=%s\nSTART=%s\n' \
        "$BUILD" "$MODE" "$QUICK" "$PROVED" "$BOOT" "$START" > "$STATE.new" && mv -f "$STATE.new" "$STATE"
}

# Is there a TV to draw on? (Switched off with the cable in, some say no.)
screen() {
    local s any=1
    for s in /sys/class/drm/card*-*/status; do
        [ -e "$s" ] || continue
        [ "$(cat "$s")" = connected ] && return 0
        any=0
    done
    [ "$any" -eq 1 ]
}

mkdir -p "$LIB"
load

if [ "${1:-}" = --ended ]; then
    if [ "${SERVICE_RESULT:-success}" != success ] \
            && { [ $(($(now) - START)) -lt "$QUICK_SECS" ] || [ "${EXIT_STATUS:-}" = "$NO_PICTURE" ]; }; then
        screen || exit 0
        QUICK=$((QUICK + 1))
        if [ "$QUICK" -ge 2 ]; then     # as root neither: then that was not it
            if [ "$MODE" = user ]; then MODE=root; else MODE=user; fi
            QUICK=0
            echo "a app não ficou aberta; a seguir tenta como: $MODE"
        fi
    else
        QUICK=0
        [ "$MODE" = root ] && PROVED=$((PROVED + 1))
    fi
    save
    exit 0
fi

# ------------------------------------------------------------------ open it

NOW_BUILD="$(stat -c '%s-%Y' "$BIN" 2>/dev/null)"
NOW_BOOT="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
if [ "$BUILD" != "$NOW_BUILD" ]; then
    BUILD="$NOW_BUILD" MODE=user QUICK=0 PROVED=0
elif [ "$BOOT" != "$NOW_BOOT" ]; then
    QUICK=0
    [ "$PROVED" -lt 3 ] && MODE=user
fi
BOOT="$NOW_BOOT" START="$(now)"
save

# Older versions kept everything in root's folder. What the app knows is
# copied (that one stays as it was), what it only keeps at hand is moved.
HERE="$HOME_DIR"
if [ ! -e "$LIB/migrated" ]; then
    mkdir -p "$HOME_DIR/.local/share" "$HOME_DIR/.cache"
    OLD="${PRIVATV_OLD_HOME:-/root}"
    if [ -d "$OLD/.local/share/PrivaTV" ] && [ ! -e "$HOME_DIR/.local/share/PrivaTV" ]; then
        rm -rf "$HOME_DIR/.local/share/new"
        if cp -a "$OLD/.local/share/PrivaTV" "$HOME_DIR/.local/share/new" \
                && mv "$HOME_DIR/.local/share/new" "$HOME_DIR/.local/share/PrivaTV"; then
            touch "$LIB/migrated"
        else
            echo "aviso: sem espaço para mudar a pasta da app; fica na de antes"
            rm -rf "$HOME_DIR/.local/share/new"
            HERE="$OLD"         # (as root this time, and tried again the next)
        fi
    else
        touch "$LIB/migrated"
    fi
    if [ -e "$LIB/migrated" ] && [ -d "$OLD/.cache/PrivaTV" ] && [ ! -e "$HOME_DIR/.cache/PrivaTV" ]; then
        rm -rf "$OLD/.cache/PrivaTV/torrents"
        mv "$OLD/.cache/PrivaTV" "$HOME_DIR/.cache/PrivaTV" || true
    fi
fi
export HOME="$HERE"

# For the app to ask GitHub if there is a newer version: it cannot read the
# folder it was installed from (often root's). No password that may be in the
# address goes along.
note_source() {
    local src="${PRIVATV_SRC:-}" owner url up
    [ -n "$src" ] && [ -e "$src/.git" ] || return 0
    owner="$(stat -c %U "$src")"
    g() { if [ "$owner" = root ]; then git -C "$src" "$@"; else runuser -u "$owner" -- git -C "$src" "$@"; fi; }
    up="$(g rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || echo origin/HEAD)"
    url="$(g remote get-url "${up%%/*}" 2>/dev/null)" || return 0
    url="$(sed -E 's#^git@([^:/]+):#https://\1/#; s#^ssh://([^@/]*@)?#https://#; s#^(https?://)[^@/]*@#\1#' <<< "$url")"
    up="${up#*/}"; [ "$up" = HEAD ] || up="refs/heads/$up"
    { echo "url=$url"; echo "ref=$up"; echo "commits=$(g log -100 --format=%H HEAD 2>/dev/null | tr '\n' ' ')"; } > "$SOURCE.new" \
        && chmod 644 "$SOURCE.new" && mv -f "$SOURCE.new" "$SOURCE"
}
( note_source > /dev/null 2>&1 & )

# (An older version of the app, put back by a failed update, only knows how
# to update itself as root.)
if [ "$MODE" = user ] && [ "$HERE" = "$HOME_DIR" ] && id "$USER_NAME" > /dev/null 2>&1 && grep -qam1 "JIMMY-OWN-USER" "$BIN"; then
    # The groups of the devices it uses, whatever this system calls them.
    GROUPS_OF="$(id -g "$USER_NAME")"
    for g in video render input audio tty bluetooth netdev; do
        g="$(getent group "$g" | cut -d: -f3)" && [ -n "$g" ] && GROUPS_OF+=",$g"
    done
    for d in /dev/dri/card* /dev/dri/renderD* /dev/input/event* /dev/snd/* /dev/video* /dev/media*; do
        [ -c "$d" ] || continue
        g="$(stat -c %g "$d")"
        [ "$g" -ne 0 ] && [[ ",$GROUPS_OF," != *",$g,"* ]] && GROUPS_OF+=",$g"
    done
    find "$HOME_DIR" -xdev ! -user "$USER_NAME" \( -type d -o -links 1 \) -exec chown -h "$USER_NAME:$USER_NAME" {} +
    chmod 700 "$HOME_DIR"
    [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ] && chown "$USER_NAME:$USER_NAME" "$XDG_RUNTIME_DIR" && chmod 700 "$XDG_RUNTIME_DIR"
    [ -c /dev/tty1 ] && chown "$USER_NAME" /dev/tty1
    # None of root's powers, nor a way to get them back (sudo and the like).
    export USER="$USER_NAME" LOGNAME="$USER_NAME" SHELL=/bin/sh PRIVATV_OWN_USER=1
    cd "$HOME_DIR" || cd /
    exec setpriv --reuid="$USER_NAME" --regid="$USER_NAME" --groups="$GROUPS_OF" \
        --no-new-privs --inh-caps=-all --bounding-set=-all "$BIN"
fi
[ "$MODE" = root ] && echo "aviso: a correr como root (como utilizador próprio não ficou aberta)"
exec "$BIN"
