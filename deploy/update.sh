#!/bin/bash
# Fetch the latest version, rebuild and restart JIMMY.
#   sudo ./deploy/update.sh
# The app also runs it by itself when you choose "Atualizar agora"
# (as its own systemd unit, so it survives the app being restarted).
# Progress for the app: /var/tmp/jimmy-update.{state,step,log}
# The commit that is really installed: /var/lib/privatv/installed-commit
# (the folder can be ahead of it when an update stopped half way).
set -uo pipefail

# Everything is inside main(): bash reads all of it before running, so the
# "git pull" below can safely replace this very file.
main() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "Corre com sudo: sudo ./deploy/update.sh" >&2
        exit 1
    fi

    SRC="$(cd "$(dirname "$0")/.." && pwd)"
    STATE=/var/tmp/jimmy-update.state
    STEP=/var/tmp/jimmy-update.step
    LOG=/var/tmp/jimmy-update.log

    INSTALLED_FILE=/var/lib/privatv/installed-commit

    echo running > "$STATE"
    : > "$LOG"
    exec > >(tee -a "$LOG") 2>&1
    # Stopped from outside (systemctl stop, the app's watchdog): never leave
    # "running" behind, or the app would wait for it forever.
    trap 'grep -qx running "$STATE" 2>/dev/null && echo failed > "$STATE"' EXIT
    trap 'echo "ERRO: a atualização foi interrompida"; exit 1' TERM INT HUP

    step() { echo "$1" > "$STEP"; echo "==> $1"; }
    OLD=""
    fail() {
        echo "ERRO: $1"
        # Back to the version that is installed, so the folder matches it.
        [ -n "$OLD" ] && git_src reset -q --hard "$OLD" 2>/dev/null
        echo failed > "$STATE"
        exit 1
    }

    # The folder usually belongs to the user who cloned it: run git as that
    # user, so later "git pull" by hand keeps working.
    OWNER="$(stat -c %U "$SRC")"
    git_src() {
        if [ "$OWNER" != root ]; then
            runuser -u "$OWNER" -- git -C "$SRC" "$@"
        else
            git -c safe.directory="$SRC" -C "$SRC" "$@"
        fi
    }

    step "A descarregar a versão nova"
    HEAD_NOW="$(git_src rev-parse HEAD)" || fail "a pasta $SRC não é um repositório git"
    export GIT_TERMINAL_PROMPT=0
    git_src pull --ff-only || fail "não foi possível descarregar (internet? alterações feitas à mão na pasta?)"
    # What runs now: the folder may already be ahead of it (an update that
    # stopped half way), and then that part must be built too.
    BASE="$HEAD_NOW"
    INSTALLED="$(cat "$INSTALLED_FILE" 2>/dev/null || true)"
    if [ -n "$INSTALLED" ] && git_src cat-file -e "$INSTALLED^{commit}" 2>/dev/null; then
        BASE="$INSTALLED"
    fi
    OLD="$BASE"

    if ! git_src diff --quiet "$BASE" HEAD -- deploy/install.sh CMakeLists.txt; then
        # New packages or build settings: the full installer.
        step "A instalar o que a versão nova precisa"
        PRIVATV_NO_RESTART=1 "$SRC/deploy/install.sh" || fail "o instalador falhou"
    else
        step "A compilar"
        find "$SRC/build" -name "*.o" -size 0 -delete 2>/dev/null || true
        # The app keeps running meanwhile (mpv, trailers): with 2 GB two
        # compilers at once fill the memory and the box freezes (it stayed
        # at 86% for good). Two only when there is room, and at low priority
        # so the film does not stutter.
        JOBS=2
        AVAIL_MB=$(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 0)
        [ "${AVAIL_MB:-0}" -lt 1200 ] && JOBS=1
        echo "    memória livre: ${AVAIL_MB} MB, $JOBS de cada vez"
        nice -n 19 ionice -c 3 cmake --build "$SRC/build" -j"$JOBS" || fail "a compilação falhou"
        install -m 755 "$SRC/build/privatv" /usr/local/bin/privatv || fail "não foi possível instalar"
    fi
    mkdir -p "$(dirname "$INSTALLED_FILE")"
    git_src rev-parse HEAD > "$INSTALLED_FILE"

    step "A reiniciar"
    echo done > "$STATE"
    echo "JIMMY atualizado."
    systemctl restart privatv.service
}
main "$@"
exit
