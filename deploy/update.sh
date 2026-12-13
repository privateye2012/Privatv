#!/bin/bash
# Fetch the latest version, rebuild and restart JIMMY.
#   sudo ./deploy/update.sh
# The app also runs it by itself when you choose "Atualizar agora"
# (as its own systemd unit, so it survives the app being restarted).
# Progress for the app: /var/tmp/jimmy-update.{state,step,log}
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

    echo running > "$STATE"
    : > "$LOG"
    exec > >(tee -a "$LOG") 2>&1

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
    OLD="$HEAD_NOW"

    if ! git_src diff --quiet "$HEAD_NOW" HEAD -- deploy/install.sh CMakeLists.txt; then
        # New packages or build settings: the full installer.
        step "A instalar o que a versão nova precisa"
        PRIVATV_NO_RESTART=1 "$SRC/deploy/install.sh" || fail "o instalador falhou"
    else
        step "A compilar"
        find "$SRC/build" -name "*.o" -size 0 -delete 2>/dev/null || true
        cmake --build "$SRC/build" -j2 || fail "a compilação falhou"
        install -m 755 "$SRC/build/privatv" /usr/local/bin/privatv || fail "não foi possível instalar"
    fi

    step "A reiniciar"
    echo done > "$STATE"
    echo "JIMMY atualizado."
    systemctl restart privatv.service
}
main "$@"
exit
