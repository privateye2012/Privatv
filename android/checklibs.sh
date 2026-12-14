#!/bin/bash
# Checks that every C++ library symbol the APK's native libraries need is in
# one of them: a missing one makes Android refuse to load the app (it closes
# at once). android/checklibs.sh <apk> <abi>
set -euo pipefail
APK=$1; ABI=$2
D=$(mktemp -d)
unzip -q -o "$APK" "lib/$ABI/*" -d "$D"
cd "$D/lib/$ABI"
RE=$(ls "${ANDROID_NDK_ROOT:-/none}"/toolchains/llvm/prebuilt/*/bin/llvm-readelf 2>/dev/null | head -1 || true)
RE=${RE:-readelf}
for f in *.so; do "$RE" --dyn-syms -W "$f" | awk '$7!="UND" && $5!="LOCAL" {print $8}'; done | sed 's/@.*//' | sort -u > "$D/defined"
MISSING=$(for f in *.so; do
    "$RE" --dyn-syms -W "$f" | awk '$7=="UND" && $5=="GLOBAL" {print $8}' | sed 's/@.*//' | sort -u \
        | comm -23 - "$D/defined" | grep -E '^_ZN?S?t?.*__ndk1' | sed "s/^/$f: /" || true
done)
if [ -n "$MISSING" ]; then
    echo "Missing C++ symbols ($ABI):"; echo "$MISSING"; exit 1
fi
echo "C++ symbols OK ($ABI)"
