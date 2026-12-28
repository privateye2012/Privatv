#!/bin/bash
# Fetch the latest version, install it and restart JIMMY.
#   sudo ./deploy/update.sh
# The app also runs it by itself when you choose "Atualizar agora"
# (as its own systemd unit, so it survives the app being restarted).
# Progress for the app: /var/lib/privatv/update.{state,step,log} (an app from
# before it had its own user reads /var/tmp/jimmy-update.*)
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
    HELPERS=/usr/local/lib/privatv
    mkdir -p /var/lib/privatv
    NOTES=/var/lib/privatv/update
    [ -x "$HELPERS/run.sh" ] || NOTES=/var/tmp/jimmy-update
    STATE=$NOTES.state
    STEP=$NOTES.step
    LOG=$NOTES.log

    INSTALLED_FILE=/var/lib/privatv/installed-commit

    echo running > "$STATE"
    : > "$LOG"
    exec > >(tee -a "$LOG") 2>&1
    # Stopped from outside (systemctl stop, the app's watchdog): never leave
    # "running" behind, or the app would wait for it forever.
    WATCHING=""
    trap '[ -n "$WATCHING" ] && kill "$WATCHING" 2>/dev/null; grep -qx running "$STATE" 2>/dev/null && echo failed > "$STATE"' EXIT
    trap 'echo failed > "$STATE"; echo "ERRO: a atualização foi interrompida"; exit 1' TERM INT HUP

    # Nothing new for a long time: it is stuck, and nobody else may stop it.
    (
        while sleep 60; do
            [ $(($(date +%s) - $(stat -c %Y "$LOG"))) -gt 2400 ] && kill -TERM 0
        done
    ) > /dev/null 2>&1 &
    WATCHING=$!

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

    export PRIVATV_NO_RESTART=1
    if ! git_src diff --quiet "$BASE" HEAD -- deploy/install.sh deploy/run.sh; then
        # New packages or a new service: the full installer.
        step "A instalar o que a versão nova precisa"
        "$SRC/deploy/install.sh" || fail "o instalador falhou"
    else
        step "A descarregar a app"
        bash "$SRC/deploy/app.sh" || fail "a versão nova não foi instalada"
        [ -x "$HELPERS/run.sh" ] && install -m 755 "$SRC/deploy/app.sh" "$HELPERS/app.sh"
    fi
    mkdir -p "$(dirname "$INSTALLED_FILE")"
    git_src rev-parse HEAD > "$INSTALLED_FILE"

    step "A reiniciar"
    echo done > "$STATE"
    echo "JIMMY atualizado."
    systemctl restart privatv.service

    # It does not stay open? Then the one from before comes back.
    sleep "${PRIVATV_WATCH:-45}"
    if [ "$(systemctl show -p NRestarts --value privatv.service 2>/dev/null || echo 0)" -ge 3 ] \
            && [ -x /usr/local/lib/privatv/privatv.before ]; then
        install -m 755 /usr/local/lib/privatv/privatv.before /usr/local/bin/privatv.new \
            && mv -f /usr/local/bin/privatv.new /usr/local/bin/privatv
        echo "$BASE" > "$INSTALLED_FILE"
        systemctl stop privatv.service
        echo "ERRO: a versão nova não abria; voltou a de antes"
        git_src reset -q --hard "$BASE" 2>/dev/null
        echo failed > "$STATE"
        systemctl start privatv.service
    fi
}
main "$@"
exit
