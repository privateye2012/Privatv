#!/bin/bash
# Hardware video decoding for Allwinner boxes (H6, H616, H3...) and others
# whose decoder is a "stateless" V4L2 one (Cedrus, Hantro, rkvdec).
#
# Ubuntu/Debian's ffmpeg only knows v4l2m2m, so mpv decodes everything on
# the CPU. This builds the same ffmpeg version (6.1.1, same library
# versions) with the v4l2-request patches LibreELEC uses, installs it in
# /opt/jimmy-ffmpeg and makes ONLY the JIMMY service use it. The rest of the
# system keeps the normal ffmpeg.
#
#   sudo ./deploy/hwdec.sh            build and install (30–60 min on the box)
#   sudo ./deploy/hwdec.sh --remove   go back to the normal ffmpeg
set -euo pipefail

PREFIX=/opt/jimmy-ffmpeg
BRANCH=v4l2-request-n6.1.1
REPO=https://github.com/Kwiboo/FFmpeg
ENVFILE=/etc/privatv/env

if [ "$(id -u)" -ne 0 ]; then
    echo "Corre com sudo: sudo ./deploy/hwdec.sh" >&2
    exit 1
fi

drop_env() {
    [ -f "$ENVFILE" ] && sed -i '/^# JIMMY-HWDEC/d;/^LD_LIBRARY_PATH=\/opt\/jimmy-ffmpeg/d;/^PRIVATV_V4L2REQUEST=/d' "$ENVFILE"
    return 0
}

if [ "${1:-}" = "--remove" ]; then
    drop_env
    rm -rf "$PREFIX"
    systemctl restart privatv 2>/dev/null || true
    echo "Voltou ao ffmpeg normal (descodificação pelo processador)."
    exit 0
fi

if ! ls /dev/video* >/dev/null 2>&1 || ! ls /dev/media* >/dev/null 2>&1; then
    echo "Aviso: não encontrei /dev/video* e /dev/media*; o descodificador da box pode não estar ativo no kernel." >&2
fi

echo "==> A instalar o necessário para compilar"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
    build-essential pkg-config git ca-certificates nasm \
    libdrm-dev libudev-dev libdav1d-dev libgnutls28-dev libxml2-dev \
    zlib1g-dev libbz2-dev liblzma-dev

WORK="$(mktemp -d /var/tmp/jimmy-ffmpeg.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

echo "==> A descarregar o ffmpeg com suporte v4l2-request ($BRANCH)"
git clone --depth 1 -b "$BRANCH" "$REPO" "$WORK/src"
cd "$WORK/src"

echo "==> A configurar"
# Only libraries (mpv uses them); the ffmpeg command stays the system one.
./configure \
    --prefix="$PREFIX" \
    --enable-shared --disable-static \
    --disable-programs --disable-doc --disable-debug \
    --enable-gpl --enable-version3 \
    --enable-v4l2-request --enable-libdrm --enable-libudev \
    --enable-libdav1d --enable-gnutls --enable-libxml2 \
    --enable-zlib --enable-bzlib --enable-lzma \
    --disable-vaapi --disable-vdpau --disable-cuda-llvm --disable-ffnvcodec \
    --extra-cflags="-O2"

grep -q "define CONFIG_V4L2_REQUEST 1" config.h || { echo "Erro: o v4l2-request não ficou ativo." >&2; exit 1; }

echo "==> A compilar (demora; a box vai aquecer, é normal)"
# Lower priority so the box (and JIMMY) keep responding meanwhile.
nice -n 10 make -j"$(nproc)"

echo "==> A instalar em $PREFIX"
rm -rf "$PREFIX"
make install >/dev/null

mkdir -p /etc/privatv
touch "$ENVFILE"
drop_env
cat >> "$ENVFILE" <<EOF
# JIMMY-HWDEC: ffmpeg com descodificação por hardware (deploy/hwdec.sh)
LD_LIBRARY_PATH=$PREFIX/lib
PRIVATV_V4L2REQUEST=1
EOF

systemctl restart privatv 2>/dev/null || true
echo
echo "Feito. A JIMMY passa a descodificar o vídeo pelo chip (H.264, HEVC, VP9, MPEG-2)."
echo "Ao ver um vídeo, em baixo aparece \"HW · drm\" ou \"HW · drm-copy\"."
echo "Para voltar atrás: sudo ./deploy/hwdec.sh --remove"
