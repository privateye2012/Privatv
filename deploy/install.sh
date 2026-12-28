#!/bin/bash
# JIMMY installer for Armbian / Debian / Ubuntu (arm64 TV boxes and PCs).
#
#   sudo ./deploy/install.sh            install and start on boot
#   sudo ./deploy/install.sh --no-service   only install the app
# The app comes ready made from GitHub where there is one for the system,
# and is compiled here otherwise (deploy/app.sh).
#
# Run it from the project folder. It can be run again to update.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
    echo "Corre com sudo: sudo ./deploy/install.sh" >&2
    exit 1
fi

SRC="$(cd "$(dirname "$0")/.." && pwd)"
WITH_SERVICE=1
[ "${1:-}" = "--no-service" ] && WITH_SERVICE=0

echo "==> A instalar dependências"
export DEBIAN_FRONTEND=noninteractive
PACKAGES=(
    build-essential cmake pkg-config git ca-certificates curl unzip python3
    qt6-base-dev qt6-declarative-dev libqt6opengl6-dev qt6-qpa-plugins
    qml6-module-qtquick qml6-module-qtquick-controls qml6-module-qtquick-layouts
    qml6-module-qtquick-window qml6-module-qtquick-templates qml6-module-qtqml-workerscript
    qt6-image-formats-plugins
    libmpv-dev libasound2-dev zlib1g-dev libtorrent-rasterbar-dev ffmpeg bluez
    libgl1-mesa-dri libegl1 libgles2 libgbm1
    polkitd alsa-utils fonts-dejavu-core fonts-noto-core fonts-noto-color-emoji
)
# Only what is missing: asking for all of it again would also bring newer
# versions of half the system, in the middle of an update of the app.
MISSING=()
for p in "${PACKAGES[@]}"; do
    dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "ok installed" || MISSING+=("$p")
done
if [ "${#MISSING[@]}" -gt 0 ]; then
    dpkg --configure -a || true         # one cut short by the power
    apt-get update
    apt-get install -y --no-install-recommends "${MISSING[@]}"
fi

# yt-dlp and Deno play the trailers (YouTube): now, and kept up to date.
bash "$SRC/deploy/ytdlp.sh" || true
if [ "$WITH_SERVICE" -eq 1 ]; then
    install -D -m 755 "$SRC/deploy/ytdlp.sh" /usr/local/lib/privatv/ytdlp.sh
    cat > /etc/systemd/system/jimmy-ytdlp.service <<EOF
[Unit]
Description=JIMMY: newest yt-dlp for the trailers
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
Nice=19
ExecStart=/usr/local/lib/privatv/ytdlp.sh
EOF
    cat > /etc/systemd/system/jimmy-ytdlp.timer <<EOF
[Unit]
Description=JIMMY: newest yt-dlp for the trailers, once a day

[Timer]
OnCalendar=daily
RandomizedDelaySec=2h
Persistent=true

[Install]
WantedBy=timers.target
EOF
    systemctl daemon-reload
    systemctl enable --now jimmy-ytdlp.timer || true
fi

bash "$SRC/deploy/app.sh"
mkdir -p /usr/local/lib/privatv
install -m 755 "$SRC/deploy/app.sh" "$SRC/deploy/run.sh" /usr/local/lib/privatv/
# The commit that runs now (the in-app updater compares with it).
mkdir -p /var/lib/privatv
git -c safe.directory="$SRC" -C "$SRC" rev-parse HEAD > /var/lib/privatv/installed-commit 2>/dev/null || true
# Run by hand: an in-app update left half way is over now.
[ -z "${PRIVATV_NO_RESTART:-}" ] && rm -f /var/tmp/jimmy-update.{state,step} /var/lib/privatv/update.{state,step}

if [ "$WITH_SERVICE" -eq 0 ]; then
    echo "Instalado em /usr/local/bin/privatv"
    exit 0
fi

echo "==> A configurar o arranque automático"
# Find the DRM card that drives the HDMI output (on the H6 the GPU, Panfrost,
# is a separate card without outputs).
CARD=""
OUTPUT="HDMI1"
for conn in /sys/class/drm/card*-HDMI-*; do
    [ -e "$conn" ] || continue
    name="$(basename "$conn")"            # e.g. card1-HDMI-A-1
    CARD="/dev/dri/${name%%-*}"
    OUTPUT="HDMI${name##*-}"              # Qt calls it HDMI1
    break
done
[ -z "$CARD" ] && CARD="/dev/dri/card0"
# Always 1080p at 60 Hz: the TV's preferred mode can be 4K (too heavy for
# the GPU) or interlaced (1080i shakes whenever the picture changes).
MODE="${PRIVATV_MODE:-1920x1080@60}"
echo "    ecrã: $CARD $OUTPUT $MODE"

mkdir -p /etc/privatv
cat > /etc/privatv/kms.json <<EOF
{
  "device": "$CARD",
  "hwcursor": false,
  "pbuffers": true,
  "outputs": [ { "name": "$OUTPUT", "mode": "$MODE" } ]
}
EOF

# Local overrides for the screen (one VAR=value per line).
if [ ! -f /etc/privatv/env ]; then
cat > /etc/privatv/env <<'ENVEOF'
# JIMMY: opções do ecrã. Depois de mudar: sudo systemctl restart privatv
# Desenha tudo numa só thread (evita tremer/piscar em GPUs Mali fracas):
QSG_RENDER_LOOP=basic
# Se ainda tremer, experimenta tirar o # da linha seguinte:
#QT_QPA_EGLFS_KMS_ATOMIC=1
ENVEOF
fi

chmod -R a+rX /etc/privatv

# The app's own user (deploy/run.sh), who cannot log in.
id privatv > /dev/null 2>&1 || useradd --system --user-group --no-create-home \
    --home-dir /var/lib/privatv/home --shell /usr/sbin/nologin privatv
mkdir -p /var/lib/privatv/home
chown privatv:privatv /var/lib/privatv/home
chmod 700 /var/lib/privatv/home

# What that user may ask of the system: the Wi-Fi, from the Definições
# (Bluetooth's own rules let anyone in the group), ...
mkdir -p /etc/polkit-1/rules.d
cat > /etc/polkit-1/rules.d/49-jimmy.rules <<'EOF'
// JIMMY: o Wi-Fi nas Definições da app.
polkit.addRule(function(action, subject) {
    var allowed = ["network-control", "enable-disable-wifi", "wifi.scan", "settings.modify.own", "settings.modify.system"];
    if (subject.user == "privatv" && allowed.indexOf(action.id.replace("org.freedesktop.NetworkManager.", "")) >= 0)
        return polkit.Result.YES;
});
EOF
chmod 755 /etc/polkit-1/rules.d
chmod 644 /etc/polkit-1/rules.d/49-jimmy.rules

# ... and "Atualizar agora": it leaves a note, and this runs the update. (That
# one only: nothing of what the note says is read.)
cat > /etc/systemd/system/jimmy-updater.path <<'EOF'
[Unit]
Description=JIMMY: "Atualizar agora" foi escolhido na app

[Path]
PathExists=/run/privatv/update-now

[Install]
WantedBy=multi-user.target
EOF
cat > /etc/systemd/system/jimmy-updater.service <<EOF
[Unit]
Description=JIMMY: atualização da app

[Service]
Type=oneshot
ExecStartPre=-/bin/rm -rf /run/privatv/update-now
ExecStart=/bin/bash "$SRC/deploy/update.sh"
EOF

cat > /etc/systemd/system/privatv.service <<'EOF'
[Unit]
Description=JIMMY (filmes, séries e TV)
After=network-online.target sound.target systemd-user-sessions.service
Wants=network-online.target
Conflicts=getty@tty1.service

[Service]
Type=simple
# Draw straight on the screen (no desktop needed): lightest option.
Environment=QT_QPA_PLATFORM=eglfs
Environment=QT_QPA_EGLFS_INTEGRATION=eglfs_kms
Environment=QT_QPA_EGLFS_KMS_CONFIG=/etc/privatv/kms.json
Environment=QT_QPA_EGLFS_ALWAYS_SET_MODE=1
Environment=QT_QUICK_CONTROLS_STYLE=Basic
Environment=XDG_RUNTIME_DIR=/run/privatv
Environment=HOME=/var/lib/privatv/home
# Where the app was installed from (for "Atualizar" inside the app).
Environment=PRIVATV_SRC=__SRC__
EnvironmentFile=-/etc/privatv/env
RuntimeDirectory=privatv
# Hide the text console cursor and stop it blanking or echoing keys under the app.
ExecStartPre=-/bin/sh -c 'setterm --cursor off --blank 0 --powersave off > /dev/tty1 < /dev/tty1; stty -echo < /dev/tty1'
# (run.sh becomes the app, as its own user.)
ExecStart=/usr/local/lib/privatv/run.sh
ExecStopPost=-/usr/local/lib/privatv/run.sh --ended
Restart=always
RestartSec=3
TTYPath=/dev/tty1
StandardInput=tty-force
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

sed -i "s#__SRC__#$SRC#" /etc/systemd/system/privatv.service

systemctl daemon-reload
systemctl disable --now getty@tty1.service 2>/dev/null || true
systemctl enable privatv.service
systemctl enable --now jimmy-updater.path
systemctl reload polkit.service 2>/dev/null || true
# The in-app update restarts it itself once everything is in place.
[ -z "${PRIVATV_NO_RESTART:-}" ] && systemctl restart privatv.service

IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
echo
echo "JIMMY instalado e a correr."
echo "  Comando no telemóvel: http://${IP:-IP-da-box}:8080  (o PIN aparece na TV)"
echo "  Ver registos:         journalctl -u privatv -f"
echo "  Parar / arrancar:     systemctl stop privatv / systemctl start privatv"
