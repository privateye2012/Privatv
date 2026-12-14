#!/bin/bash
# Once, on the box: makes the key that signs the Android app and gives it
# to GitHub (as the repository's two secrets), so every build is signed
# with the same key and the app can update itself on Android.
#
#   ./android/make-key.sh            (asks for a GitHub token if needed)
#
# The key stays in ~/.jimmy-android (keep a copy somewhere safe: without it
# the app cannot be updated any more, only installed again). It is never
# shown on the screen nor put in the repository.
set -euo pipefail

REPO=privateye2012/Privatv
BRANCH=claude/zealous-meitner-0g8ohq
DIR="$HOME/.jimmy-android"
KS="$DIR/jimmy.keystore"
PW="$DIR/password"

command -v keytool >/dev/null || sudo apt-get install -y openjdk-17-jre-headless
python3 -c 'import nacl' 2>/dev/null || sudo apt-get install -y python3-nacl

mkdir -p "$DIR"; chmod 700 "$DIR"
if [ -f "$KS" ]; then
    echo "== Já existe uma chave em $KS: vou usar essa."
else
    echo "== A criar a chave de assinatura..."
    umask 077
    head -c 48 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 32 > "$PW"
    keytool -genkeypair -keystore "$KS" -alias jimmy -keyalg RSA -keysize 2048 -validity 10000 \
        -dname "CN=JIMMY" -storepass:file "$PW" -keypass:file "$PW" >/dev/null
fi

# The token: GH_TOKEN, the one in this repository's address, or asked for.
TOKEN="${GH_TOKEN:-}"
if [ -z "$TOKEN" ]; then
    URL=$(git -C "$(dirname "$0")/.." config --get remote.origin.url 2>/dev/null || true)
    case "$URL" in https://*@github.com/*) TOKEN=$(echo "$URL" | sed -E 's#https://([^:@]*:)?([^@]*)@github.com/.*#\2#') ;; esac
fi
if [ -z "$TOKEN" ]; then
    read -rsp "Token do GitHub (não aparece no ecrã): " TOKEN; echo
fi

echo "== A guardar a chave nos segredos do GitHub..."
export TOKEN REPO BRANCH
export KS_B64=$(base64 -w0 "$KS")
export KS_PASS=$(cat "$PW")
python3 - <<'EOF'
import base64, json, os, sys, urllib.request
from nacl.public import PublicKey, SealedBox

repo, token = os.environ["REPO"], os.environ["TOKEN"]
def api(method, path, body=None):
    req = urllib.request.Request("https://api.github.com/repos/" + repo + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Authorization": "Bearer " + token, "Accept": "application/vnd.github+json",
                                          "User-Agent": "jimmy-make-key"})
    try:
        with urllib.request.urlopen(req) as r:
            data = r.read()
            return json.loads(data) if data else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"GitHub respondeu {e.code} em {path}: o token precisa de acesso a este repositório (permissão 'repo' ou 'Secrets: write').")

key = api("GET", "/actions/secrets/public-key")
box = SealedBox(PublicKey(base64.b64decode(key["key"])))
for name, env in (("ANDROID_KEYSTORE_BASE64", "KS_B64"), ("ANDROID_KEYSTORE_PASSWORD", "KS_PASS")):
    sealed = base64.b64encode(box.encrypt(os.environ[env].encode())).decode()
    api("PUT", "/actions/secrets/" + name, {"encrypted_value": sealed, "key_id": key["key_id"]})
    print("   ok:", name)
# A new build, now signed with this key.
api("POST", "/actions/workflows/android.yml/dispatches", {"ref": os.environ["BRANCH"]})
print("== Pronto. O GitHub está a compilar uma versão assinada (uns 20 minutos).")
EOF
echo "   Guarda uma cópia de $DIR (por exemplo numa pen): sem ela não dá para atualizar mais."
