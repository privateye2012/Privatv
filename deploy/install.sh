#!/bin/bash
# JIMMY installer for Armbian / Debian / Ubuntu (arm64 TV boxes and PCs).
#
#   sudo ./deploy/install.sh            build, install and start on boot
#   sudo ./deploy/install.sh --no-service   only build and install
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
apt-get update
apt-get install -y --no-install-recommends \
    build-essential cmake pkg-config git ca-certificates curl unzip python3 \
    qt6-base-dev qt6-declarative-dev libqt6opengl6-dev qt6-qpa-plugins \
    qml6-module-qtquick qml6-module-qtquick-controls qml6-module-qtquick-layouts \
    qml6-module-qtquick-window qml6-module-qtquick-templates qml6-module-qtqml-workerscript \
    qt6-image-formats-plugins \
    libmpv-dev libasound2-dev zlib1g-dev libtorrent-rasterbar-dev ffmpeg bluez \
    libgl1-mesa-dri libegl1 libgles2 libgbm1 \
    alsa-utils fonts-dejavu-core fonts-noto-core fonts-noto-color-emoji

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

echo "==> A compilar (pode demorar alguns minutos na box)"
# The app (with mpv and the trailers) uses a lot of the box's RAM and CPU:
# stop it while compiling, or the build slows to a crawl and looks stuck.
# It starts again at the end.
if systemctl is-active --quiet privatv.service 2>/dev/null; then
    echo "    a parar a app enquanto compila"
    systemctl stop privatv.service || true
    # If the build fails, the old version comes back.
    trap 'systemctl start privatv.service 2>/dev/null || true' EXIT
fi
cmake -S "$SRC" -B "$SRC/build" -DCMAKE_BUILD_TYPE=Release
# The biggest files need ~450 MB each to compile. Two at a time only when
# there is room for them, otherwise one (slower, but it never freezes).
JOBS=2
AVAIL_MB=$(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 0)
[ "${AVAIL_MB:-0}" -lt 1200 ] && JOBS=1
echo "    memória livre: ${AVAIL_MB} MB, $JOBS de cada vez"
# Drop empty .o files left by a power cut mid-build (make would think they
# are up to date).
find "$SRC/build" -name "*.o" -size 0 -delete 2>/dev/null || true
cmake --build "$SRC/build" -j"$JOBS"
install -m 755 "$SRC/build/privatv" /usr/local/bin/privatv
# The commit that runs now (the in-app updater compares with it).
mkdir -p /var/lib/privatv
git -c safe.directory="$SRC" -C "$SRC" rev-parse HEAD > /var/lib/privatv/installed-commit 2>/dev/null || true
# Run by hand: an in-app update left half way is over now.
[ -z "${PRIVATV_NO_RESTART:-}" ] && rm -f /var/tmp/jimmy-update.state /var/tmp/jimmy-update.step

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
Environment=HOME=/root
# Where the app was installed from (for "Atualizar" inside the app).
Environment=PRIVATV_SRC=__SRC__
EnvironmentFile=-/etc/privatv/env
RuntimeDirectory=privatv
# Hide the text console cursor and stop it blanking or echoing keys under the app.
ExecStartPre=-/bin/sh -c 'setterm --cursor off --blank 0 --powersave off > /dev/tty1 < /dev/tty1; stty -echo < /dev/tty1'
ExecStart=/usr/local/bin/privatv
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
# The in-app update restarts it itself once everything is in place.
[ -z "${PRIVATV_NO_RESTART:-}" ] && systemctl restart privatv.service

IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
echo
echo "JIMMY instalado e a correr."
echo "  Comando no telemóvel: http://${IP:-IP-da-box}:8080  (o PIN aparece na TV)"
echo "  TVs sem app (Hisense, Samsung, LG...): abrir no browser da TV http://${IP:-IP-da-box}:8080/tv"
echo "  Ver registos:         journalctl -u privatv -f"
echo "  Parar / arrancar:     systemctl stop privatv / systemctl start privatv"
