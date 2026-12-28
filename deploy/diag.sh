#!/bin/bash
# Collects what is needed to diagnose screen problems. Run:
#   sudo ./deploy/diag.sh
# and send the file it writes (privatv-diag.txt). It holds no passwords.
OUT="${1:-$PWD/privatv-diag.txt}"
{
echo "== sistema"; uname -a; cat /etc/armbian-release 2>/dev/null | grep -E "VERSION|BOARD"
echo; echo "== placas DRM"; ls -l /dev/dri/ 2>&1
for c in /sys/class/drm/card*-*; do
    [ -e "$c/status" ] || continue
    echo "-- $(basename "$c"): $(cat "$c/status") $(cat "$c/enabled" 2>/dev/null)"
    echo "   modos: $(tr '\n' ' ' < "$c/modes")"
done
echo; echo "== modo atual (kernel)"
cat /sys/kernel/debug/dri/*/state 2>/dev/null | grep -E "crtc|mode|plane\[|fb=|active|enable" | head -40
echo; echo "== configuração"; cat /etc/privatv/kms.json /etc/privatv/env 2>&1
echo; echo "== serviço"; systemctl show privatv -p NRestarts -p ActiveState -p ExecMainStartTimestamp
echo "a correr como: $(ps -o user= -p "$(pgrep -x privatv | head -1)" 2>/dev/null)"; cat /var/lib/privatv/run-state 2>/dev/null
echo; echo "== outros programas a usar o ecrã"; fuser -v /dev/dri/* 2>&1
echo; echo "== kernel (drm/hdmi/gpu)"; dmesg 2>/dev/null | grep -iE "drm|hdmi|panfrost|sun4i|sun8i|mali|edid" | tail -40
echo; echo "== registos da app"; journalctl -u privatv -n 60 --no-pager
echo; echo "== arranque de teste com detalhes do ecrã (10 s)"
systemctl stop privatv
set -a; . /etc/privatv/env 2>/dev/null; set +a
RUN=/usr/local/lib/privatv/run.sh; [ -x "$RUN" ] || RUN=/usr/local/bin/privatv
QT_QPA_PLATFORM=eglfs QT_QPA_EGLFS_INTEGRATION=eglfs_kms \
QT_QPA_EGLFS_KMS_CONFIG=/etc/privatv/kms.json QT_QPA_EGLFS_DEBUG=1 \
QT_LOGGING_RULES="qt.qpa.*=true;qt.scenegraph.general=true" QT_QUICK_CONTROLS_STYLE=Basic \
    timeout 10 "$RUN" 2>&1 | grep -vE "qt.qpa.input" | head -120
systemctl start privatv
} > "$OUT" 2>&1
echo "Feito: $OUT"
