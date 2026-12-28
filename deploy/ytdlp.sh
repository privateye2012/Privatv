#!/bin/bash
# What the trailers need: the newest yt-dlp and Deno. Run by install.sh,
# and once a day by itself (jimmy-ytdlp.timer): YouTube changes often and
# an old yt-dlp stops finding the videos.
set -uo pipefail

# whole <file> <address of its list of sums> <name in it>: did it arrive as
# its authors published it?
whole() {
    local sum
    sum="$(curl -fsSL "$2" | awk -v n="$3" '$2 == n || $2 == "*" n {print $1; exit}')"
    [ -n "$sum" ] && echo "$sum  $1" | sha256sum -c --quiet 2>/dev/null
}

# yt-dlp plays the trailers (YouTube). The distribution package goes out of
# date quickly, so use the official release.
echo "==> A instalar yt-dlp (trailers)"
if curl -fsSL -o /usr/local/bin/yt-dlp.new https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp \
        && whole /usr/local/bin/yt-dlp.new https://github.com/yt-dlp/yt-dlp/releases/latest/download/SHA2-256SUMS yt-dlp; then
    chmod 755 /usr/local/bin/yt-dlp.new
    mv /usr/local/bin/yt-dlp.new /usr/local/bin/yt-dlp
else
    rm -f /usr/local/bin/yt-dlp.new
    echo "Aviso: não foi possível descarregar o yt-dlp; os trailers não vão funcionar." >&2
fi

# YouTube now needs a JavaScript engine for yt-dlp to find the video (without
# one, most trailers do not start). Deno is the one yt-dlp uses by itself.
# Updated at most once a week (it is ~40 MB to download).
DENO=/usr/local/bin/deno
case "$(uname -m)" in
    aarch64|arm64) DENO_ARCH=aarch64-unknown-linux-gnu ;;
    x86_64|amd64)  DENO_ARCH=x86_64-unknown-linux-gnu ;;
    *)             DENO_ARCH="" ;;
esac
if [ -n "$DENO_ARCH" ] && { [ ! -x "$DENO" ] || [ -n "$(find "$DENO" -mtime +7 2>/dev/null)" ]; }; then
    echo "==> A instalar Deno (para o yt-dlp ler o YouTube)"
    TMPD=$(mktemp -d)
    if curl -fsSL -o "$TMPD/deno.zip" "https://github.com/denoland/deno/releases/latest/download/deno-$DENO_ARCH.zip" \
        && whole "$TMPD/deno.zip" "https://github.com/denoland/deno/releases/latest/download/deno-$DENO_ARCH.zip.sha256sum" "deno-$DENO_ARCH.zip" \
        && unzip -q -o "$TMPD/deno.zip" -d "$TMPD" && "$TMPD/deno" --version >/dev/null 2>&1; then
        install -m 755 "$TMPD/deno" "$DENO"
    else
        echo "Aviso: não foi possível instalar o Deno; os trailers podem não arrancar." >&2
    fi
    rm -rf "$TMPD"
fi
