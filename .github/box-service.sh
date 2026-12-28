#!/bin/bash
# The app as a service, on a machine with systemd (box.yml): a box with the
# version from before its own user (cf4f2b5) updates as it would at home, and
# then what could go wrong goes wrong. Only for a machine to throw away.
#   box-service.sh <the app, .gz>
set -uo pipefail
[ -n "${CI:-}" ] && [ "$(id -u)" -eq 0 ] || { echo "só no CI"; exit 1; }
APP="$(realpath "$1")"; REPO="$(cd "$(dirname "$0")/.." && pwd)"; BAD=0; W=/srv/jimmy
export HOME=/root DEBIAN_FRONTEND=noninteractive
ok() { if eval "$2"; then echo "ok     $1"; else echo "FALHA  $1"; BAD=1; fi; }
who() { ps -o user= -p "$(pgrep -x privatv)" 2>/dev/null; }
H=/var/lib/privatv/home; D=$H/.local/share/PrivaTV

echo "== GitHub a fingir, com a versão de antes"
mkdir -p $W/rel $W/try /etc/NetworkManager/conf.d /etc/privatv
printf '[keyfile]\nunmanaged-devices=*\n' > /etc/NetworkManager/conf.d/00-test.conf
apt-get update -qq; apt-get install -y -qq --no-install-recommends network-manager polkitd gcc > /dev/null
git config --system --add safe.directory '*'
git -c advice.detachedHead=false clone -q --bare "$REPO" $W/git
git -C $W/git branch -f box cf4f2b5; git -C $W/git symbolic-ref HEAD refs/heads/box
publish() { gzip -1c "$2" > "$W/rel/jimmy-$1-noble-arm64.gz"; }
gzip -dc "$APP" > $W/new; chmod 755 $W/new
SHA="$(git -C "$REPO" rev-parse HEAD)"; OLD="$(git -C $W/git rev-parse cf4f2b5)"
publish "$OLD" $W/new; publish "$SHA" $W/new
systemd-run -q --unit=rel -p WorkingDirectory=$W/rel /usr/bin/python3 -m http.server 8111 --bind 127.0.0.1
mkdir -p /etc/systemd/system.conf.d
printf '[Manager]\nDefaultEnvironment=PRIVATV_APP_URL=http://127.0.0.1:8111 PRIVATV_WATCH=20\n' > /etc/systemd/system.conf.d/test.conf
systemctl daemon-reexec
printf 'QT_QPA_PLATFORM=offscreen\nPRIVATV_MPV_AO=null\n' > /etc/privatv/env
git clone -q -b box $W/git /root/Privatv
PRIVATV_APP_URL=http://127.0.0.1:8111 bash /root/Privatv/deploy/install.sh > $W/old.log 2>&1 || tail -20 $W/old.log
sleep 6
ok "a de antes corre como root" '[ "$(who)" = root ]'
echo marca > /root/.local/share/PrivaTV/profiles/local/marca
PIN="$(grep -h -o 'remotePin=.*' /root/.local/share/PrivaTV/device.ini)"

echo "== Atualiza-se de dentro da app, como até aqui"
git -C $W/git update-ref refs/heads/box "$SHA"
systemd-run --unit=jimmy-update --collect --quiet /bin/bash /root/Privatv/deploy/update.sh
for _ in $(seq 100); do grep -q "^JIMMY atualizado" /var/tmp/jimmy-update.log 2>/dev/null && break; sleep 1; done
tail -4 /var/tmp/jimmy-update.log; sleep 8
P="$(pgrep -x privatv)"
ok "corre com o utilizador próprio" '[ "$(who)" = privatv ]'
ok "sem nenhum poder de root" 'grep -q "CapEff:.0000000000000000" /proc/$P/status && grep -q "CapBnd:.0000000000000000" /proc/$P/status && grep -q "NoNewPrivs:.1" /proc/$P/status'
ok "os dados vieram" '[ "$(stat -c %U $D/profiles/local/marca)" = privatv ] && [ "$(grep -h -o "remotePin=.*" $D/device.ini)" = "$PIN" ]'
ok "e os de antes ficaram" '[ -f /root/.local/share/PrivaTV/profiles/local/marca ]'
ok "o comando no telemóvel responde" 'curl -fs -o /dev/null http://127.0.0.1:8080/'
A="setpriv --reuid=privatv --regid=privatv --init-groups --no-new-privs env HOME=$H"
ok "não lê o que é de root" '! $A cat /etc/shadow 2>/dev/null && ! $A ls /root 2>/dev/null'
ok "não muda a app nem o que corre como root" '! $A test -w /usr/local/bin/privatv && ! $A test -w /usr/local/lib/privatv/run.sh && ! $A test -w /var/lib/privatv'
ok "liga e desliga o Wi-Fi" '$A nmcli radio wifi off && $A nmcli radio wifi on'
ok "guarda e esquece uma rede" '$A nmcli connection add type wifi ifname "*" con-name t ssid t wifi-sec.key-mgmt wpa-psk wifi-sec.psk 12345678 > /dev/null && $A nmcli connection delete id t > /dev/null'
ok "não manda no resto do sistema" '! $A systemctl stop rel.service 2>/dev/null && ! $A nmcli networking off 2>/dev/null; systemctl is-active -q rel'

echo "== Reiniciar depressa não é falhar"
for _ in 1 2 3; do systemctl restart privatv; sleep 1.5; done; systemctl reset-failed privatv
ok "continua com o utilizador próprio" '[ "$(who)" = privatv ]'

cat > $W/bad.c <<'C'
#include <unistd.h>
#include <stdio.h>
int main(void) { if (ROOT && getuid() == 0) execl("/srv/jimmy/new", "privatv", (char *)0);
                 usleep(200000); puts("JIMMY-OWN-USER"); return 1; }
C
gcc -DROOT=0 -o $W/never $W/bad.c; gcc -DROOT=1 -o $W/onlyroot $W/bad.c

echo "== Sai uma versão que não abre"
sleep 22       # (the update from before is still watching)
git clone -q -b box $W/git $W/try/r; date > $W/try/r/versao; git -C $W/try/r add -A
git -C $W/try/r -c user.name=t -c user.email=t@example.com commit -qm teste; git -C $W/try/r push -q origin box
publish "$(git -C $W/try/r rev-parse HEAD)" $W/never
$A touch /run/privatv/update-now        # (as "Atualizar agora" does)
for _ in $(seq 70); do [ "$(cat /var/lib/privatv/update.state 2>/dev/null)" = failed ] && break; sleep 1; done; sleep 6
tail -3 /var/lib/privatv/update.log
ok "volta à de antes" '[ "$(cat /var/lib/privatv/installed-commit)" = "$SHA" ] && [ "$(who)" = privatv ]'

echo "== A box não deixa o utilizador próprio abrir o ecrã"
systemctl stop privatv; cp $W/onlyroot /usr/local/bin/privatv; systemctl reset-failed privatv; systemctl start privatv; sleep 14
ok "abre como root, sozinha" 'ps -eo user,args | grep -q "^root .* \?privatv$" && systemctl is-active -q privatv'
sed -i 's/^BOOT=.*/BOOT=outro/' /var/lib/privatv/run-state; systemctl restart privatv; sleep 1
ok "ao ligar a box, tenta de novo" 'grep -q "^MODE=user" /var/lib/privatv/run-state'
systemctl stop privatv; cp $W/new /usr/local/bin/privatv; systemctl reset-failed privatv; systemctl start privatv; sleep 5
ok "e com uma que abre fica bem" '[ "$(who)" = privatv ] && [ -z "$(find $H ! -user privatv)" ]'
[ "$BAD" -eq 0 ] || { cat /var/lib/privatv/run-state; journalctl -u privatv -u jimmy-updater -o cat --no-pager | tail -40; }
exit $BAD
