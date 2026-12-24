#!/bin/bash
# The libraries JIMMY needs on Android, for one processor type (ABI):
#   mpv + ffmpeg   ready-made, from the libmpv AAR on Maven Central
#   OpenSSL 3      ready-made, from KDAB's android_openssl (also what Qt uses)
#   libtorrent     built here with the NDK (static), on Boost's headers
#
#   android/deps.sh <abi> <ndk-dir> <out-dir>
# Used by .github/workflows/android.yml; the CMake build takes PRIVATV_DEPS=<out-dir>.
set -euo pipefail

ABI=$1
NDK=$2
OUT=$(mkdir -p "$3" && cd "$3" && pwd)
WORK=$(mktemp -d)
MPV_AAR=1.1.0          # dev.jdtech.mpv:libmpv (mpv 0.42)
MPV_TAG=v0.42.0        # headers of the same mpv
FFMPEG_TAG=n9.0.2      # and of the ffmpeg inside it (checked below)
BOOST=1.84.0
LIBTORRENT=2.0.10      # the same as on the Linux box
API=24

echo "== mpv ($ABI)"
mkdir -p "$OUT/mpv/lib/$ABI" "$OUT/mpv/include/mpv" "$OUT/mpv/stl/$ABI"
curl -fsSL -o "$WORK/mpv.aar" "https://repo1.maven.org/maven2/dev/jdtech/mpv/libmpv/$MPV_AAR/libmpv-$MPV_AAR.aar"
unzip -q -o "$WORK/mpv.aar" "jni/$ABI/*" -d "$WORK/aar"
for so in "$WORK/aar/jni/$ABI"/*.so; do
    case "$(basename "$so")" in
        # mpv was built with a newer NDK than Qt: its C++ library replaces the
        # NDK's in the APK (the workflow swaps it in), or libmpv cannot load.
        libc++_shared.so) cp "$so" "$OUT/mpv/stl/$ABI/" ;;
        libplayer.so) ;;                       # Java glue for the AAR's own player
        *) cp "$so" "$OUT/mpv/lib/$ABI/" ;;
    esac
done
for h in client.h render.h render_gl.h stream_cb.h; do
    curl -fsSL -o "$OUT/mpv/include/mpv/$h" "https://raw.githubusercontent.com/mpv-player/mpv/$MPV_TAG/include/mpv/$h"
done

echo "== ffmpeg headers"
# (Its structures change between versions: they must be of the very same one.)
grep -aq "FFmpeg version $FFMPEG_TAG" "$OUT/mpv/lib/$ABI/libavutil.so" \
    || { echo "libmpv brings another ffmpeg than $FFMPEG_TAG: change FFMPEG_TAG"; exit 1; }
if [ ! -f "$OUT/mpv/include/libavformat/avformat.h" ]; then
    curl -fsSL -o "$WORK/ffmpeg.tar.gz" "https://github.com/FFmpeg/FFmpeg/archive/refs/tags/$FFMPEG_TAG.tar.gz"
    mkdir -p "$WORK/ffmpeg"
    tar xzf "$WORK/ffmpeg.tar.gz" -C "$WORK/ffmpeg" --strip-components=1 --wildcards \
        '*/libavformat/*.h' '*/libavcodec/*.h' '*/libavutil/*.h' '*/libswresample/*.h'
    printf '#define AV_HAVE_BIGENDIAN 0\n#define AV_HAVE_FAST_UNALIGNED 1\n' > "$WORK/ffmpeg/libavutil/avconfig.h"
    cp -r "$WORK"/ffmpeg/lib* "$OUT/mpv/include/"
fi

echo "== OpenSSL ($ABI)"
git clone -q --depth 1 https://github.com/KDAB/android_openssl "$WORK/openssl"
mkdir -p "$OUT/openssl/$ABI"
rm -rf "$OUT/openssl/include"
cp -rL "$WORK/openssl/ssl_3/$ABI/include" "$OUT/openssl/include"     # per processor (configuration.h differs)
cp "$WORK/openssl/ssl_3/$ABI/libssl_3.so" "$WORK/openssl/ssl_3/$ABI/libcrypto_3.so" "$OUT/openssl/$ABI/"

echo "== Boost headers"
if [ ! -f "$OUT/boost/boost/version.hpp" ]; then
    B=boost_${BOOST//./_}
    curl -fsSL -o "$WORK/boost.tar.gz" "https://archives.boost.io/release/$BOOST/source/$B.tar.gz"
    mkdir -p "$OUT/boost"
    tar xzf "$WORK/boost.tar.gz" -C "$WORK" "$B/boost"
    mv "$WORK/$B/boost" "$OUT/boost/boost"
fi

echo "== libtorrent $LIBTORRENT ($ABI)"
curl -fsSL -o "$WORK/lt.tar.gz" \
    "https://github.com/arvidn/libtorrent/releases/download/v$LIBTORRENT/libtorrent-rasterbar-$LIBTORRENT.tar.gz"
tar xzf "$WORK/lt.tar.gz" -C "$WORK"
rm -rf "$OUT/libtorrent"
cmake -S "$WORK/libtorrent-rasterbar-$LIBTORRENT" -B "$WORK/lt-build" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
    -DANDROID_ABI="$ABI" -DANDROID_PLATFORM="android-$API" -DANDROID_STL=c++_shared \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_STANDARD=17 -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DBUILD_SHARED_LIBS=OFF -Dbuild_tests=OFF -Dbuild_examples=OFF -Dbuild_tools=OFF \
    -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH \
    -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH \
    -DBOOST_ROOT="$OUT/boost" -DBoost_INCLUDE_DIR="$OUT/boost" -DBoost_NO_SYSTEM_PATHS=ON \
    -DOPENSSL_ROOT_DIR="$OUT/openssl" -DOPENSSL_INCLUDE_DIR="$OUT/openssl/include" \
    -DOPENSSL_SSL_LIBRARY="$OUT/openssl/$ABI/libssl_3.so" \
    -DOPENSSL_CRYPTO_LIBRARY="$OUT/openssl/$ABI/libcrypto_3.so" \
    -DCMAKE_INSTALL_PREFIX="$OUT/libtorrent"
cmake --build "$WORK/lt-build" -j"$(nproc)"
cmake --install "$WORK/lt-build"

rm -rf "$WORK"
echo "== ready in $OUT"
