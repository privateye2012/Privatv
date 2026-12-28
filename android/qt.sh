#!/bin/bash
# Qt for Android, for one processor type (ABI), from its source. The ready-made
# one for old Android TVs (Android 7 to 8) stopped at 6.5.3; the source of the
# same series goes on with years of security fixes, in Qt itself and in what it
# brings (libpng, libjpeg, zlib, FreeType, HarfBuzz, PCRE...).
#
#   android/qt.sh host <out-dir>
#   android/qt.sh <abi> <out-dir> <ndk-dir> <sdk-dir> <openssl-dir>
# Leaves <out-dir>/host and <out-dir>/<abi>. (About 15 and 20 minutes: the
# workflows keep them, see .github/workflows/android.yml.)
set -euo pipefail

WHAT=$1
OUT=$(mkdir -p "$2" && cd "$2" && pwd)
WORK=${QT_WORK:-$(mktemp -d)}
API=24
mkdir -p "$WORK"

# v6.5.11-lts-lgpl of each. (By commit: what comes is what was looked at.)
declare -A AT=(
    [qtbase]=7665dfdb34a61b137dd369ac8eb090e51542ee4a
    [qtshadertools]=bb07c3db1ed6c1e6241c530ab054b05d8d55ac9c
    [qtdeclarative]=5c5846979da3636a78f7dc802be1796203b79301
    [qtimageformats]=49a00c2c850bb6c24a53a8401a39aae95ab0f360
)
get() {
    [ -d "$WORK/$1" ] && return
    git init -q "$WORK/$1"
    git -C "$WORK/$1" fetch -q --depth 1 "https://github.com/qt/$1" "${AT[$1]}"
    git -C "$WORK/$1" checkout -q FETCH_HEAD
}
# build <module> <where to> [cmake options...]
build() {
    local m=$1 to=$2; shift 2
    get "$m"
    echo "== $m → $to"
    cmake -S "$WORK/$m" -B "$WORK/b-$m" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$to" \
        -DQT_BUILD_TESTS=OFF -DQT_BUILD_EXAMPLES=OFF -DQT_GENERATE_SBOM=OFF -Wno-dev "$@" > "$WORK/$m.log" 2>&1 \
        || { tail -60 "$WORK/$m.log"; exit 1; }
    cmake --build "$WORK/b-$m" >> "$WORK/$m.log" 2>&1 || { grep -m 20 -A6 -E "error:|FAILED" "$WORK/$m.log"; tail -20 "$WORK/$m.log"; exit 1; }
    cmake --install "$WORK/b-$m" --strip > /dev/null
    rm -rf "$WORK/b-$m"
}

if [ "$WHAT" = host ]; then
    # Only the tools that the other builds use. (Without the shader tool at
    # hand, qtdeclarative leaves Qt Quick itself out: not needed here.)
    build qtbase "$OUT/host" \
        -DFEATURE_widgets=OFF -DFEATURE_sql=OFF -DFEATURE_dbus=OFF -DFEATURE_testlib=OFF -DFEATURE_glib=OFF \
        -DFEATURE_icu=OFF -DFEATURE_xcb=OFF -DFEATURE_egl=OFF -DFEATURE_vulkan=OFF -DFEATURE_linuxfb=OFF -DFEATURE_evdev=OFF \
        -DINPUT_opengl=no -DINPUT_openssl=no
    build qtdeclarative "$OUT/host" -DCMAKE_PREFIX_PATH="$OUT/host" -DFEATURE_qml_debug=ON
    build qtshadertools "$OUT/host" -DCMAKE_PREFIX_PATH="$OUT/host"
    exit 0
fi

ABI=$WHAT NDK=$3 SDK=$4 SSL=$5
TO="$OUT/$ABI"
android=(
    -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake"
    -DANDROID_ABI="$ABI" -DANDROID_PLATFORM="android-$API" -DANDROID_STL=c++_shared
    -DANDROID_SDK_ROOT="$SDK" -DANDROID_NDK_ROOT="$NDK" -DQT_HOST_PATH="$OUT/host"
)
build qtbase "$TO" "${android[@]}" \
    -DINPUT_openssl=runtime -DOPENSSL_ROOT_DIR="$SSL" -DOPENSSL_INCLUDE_DIR="$SSL/include" \
    -DOPENSSL_SSL_LIBRARY="$SSL/$ABI/libssl_3.so" -DOPENSSL_CRYPTO_LIBRARY="$SSL/$ABI/libcrypto_3.so" \
    -DFEATURE_widgets=OFF -DFEATURE_sql=OFF -DFEATURE_testlib=OFF -DFEATURE_dbus=OFF
for m in qtdeclarative qtimageformats; do
    build "$m" "$TO" -DCMAKE_TOOLCHAIN_FILE="$TO/lib/cmake/Qt6/qt.toolchain.cmake" \
        -DANDROID_SDK_ROOT="$SDK" -DANDROID_NDK_ROOT="$NDK" -DQT_HOST_PATH="$OUT/host" \
        -DFEATURE_quick_particles=OFF -DFEATURE_quickcontrols2_fusion=OFF -DFEATURE_quickcontrols2_imagine=OFF \
        -DFEATURE_quickcontrols2_material=OFF -DFEATURE_quickcontrols2_universal=OFF
done
echo "== ready in $TO"
