#!/bin/bash
# The libraries JIMMY needs on Android, for one processor type (ABI):
#   mpv + ffmpeg   ready-made, from the libmpv AAR on Maven Central
#   OpenSSL        built here with the NDK (also what Qt uses)
#   libtorrent     built here with the NDK (static), on Boost's headers
# Each download is checked against the sum of the one that was looked at: one
# changed on the way, or at its site, stops the build. (To move to a newer
# one: change the version, and its sum after comparing it with the author's.)
#
#   android/deps.sh <abi> <ndk-dir> <out-dir>
# Used by .github/workflows/android.yml; the CMake build takes PRIVATV_DEPS=<out-dir>.
set -euo pipefail

ABI=$1
NDK=$2
OUT=$(mkdir -p "$3" && cd "$3" && pwd)
WORK=$(mktemp -d)
MPV_AAR=1.1.0          # dev.jdtech.mpv:libmpv (mpv 0.42)
MPV_AT=b0841e8c4d156b8403dc1876c4cbd9011eb583f3        # headers of the same mpv (v0.42.0)
FFMPEG_TAG=n9.0.2      # and of the ffmpeg inside it (checked below)
FFMPEG_AT=946fcce07b6dcd0331c8cc609192aeff5e1924f8
OPENSSL=3.5.10         # (long support: until 2030)
BOOST=1.84.0
LIBTORRENT=2.0.16
API=24

# fetch <address> <sha256> <file>
fetch() {
    curl -fsSL --retry 3 -o "$3" "$1"
    echo "$2  $3" | sha256sum -c --quiet || { echo "NOT the file expected: $1 ($(sha256sum < "$3"))"; exit 1; }
}
# at <repository on GitHub> <commit> <folder> [paths...]: only those files
at() {
    local repo=$1 commit=$2 dir=$3; shift 3
    git init -q "$dir"
    git -C "$dir" fetch -q --depth 1 --filter=blob:none "https://github.com/$repo" "$commit"
    git -C "$dir" remote add origin "https://github.com/$repo"
    git -C "$dir" config remote.origin.promisor true
    git -C "$dir" checkout -q FETCH_HEAD -- "$@"
}

echo "== mpv ($ABI)"
mkdir -p "$OUT/mpv/lib/$ABI" "$OUT/mpv/include/mpv" "$OUT/mpv/stl/$ABI"
fetch "https://repo1.maven.org/maven2/dev/jdtech/mpv/libmpv/$MPV_AAR/libmpv-$MPV_AAR.aar" \
    20fd972e70d8e73bf8900d911f3ae0eeae354606baeb0fe58caa1a6380e196aa "$WORK/mpv.aar"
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
at mpv-player/mpv "$MPV_AT" "$WORK/mpv" include/mpv
cp "$WORK"/mpv/include/mpv/*.h "$OUT/mpv/include/mpv/"

echo "== ffmpeg headers"
# (Its structures change between versions: they must be of the very same one.)
grep -aq "FFmpeg version $FFMPEG_TAG" "$OUT/mpv/lib/$ABI/libavutil.so" \
    || { echo "libmpv brings another ffmpeg than $FFMPEG_TAG: change FFMPEG_TAG"; exit 1; }
if [ ! -f "$OUT/mpv/include/libavformat/avformat.h" ]; then
    at FFmpeg/FFmpeg "$FFMPEG_AT" "$WORK/ffmpeg" 'libavformat/*.h' 'libavcodec/*.h' 'libavutil/*.h' 'libswresample/*.h'
    printf '#define AV_HAVE_BIGENDIAN 0\n#define AV_HAVE_FAST_UNALIGNED 1\n' > "$WORK/ffmpeg/libavutil/avconfig.h"
    cp -r "$WORK"/ffmpeg/lib* "$OUT/mpv/include/"
fi

echo "== OpenSSL $OPENSSL ($ABI)"
fetch "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL/openssl-$OPENSSL.tar.gz" \
    809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03 "$WORK/openssl.tar.gz"
tar xzf "$WORK/openssl.tar.gz" -C "$WORK"
case $ABI in
    arm64-v8a) SSL_FOR=android-arm64 ;; armeabi-v7a) SSL_FOR=android-arm ;;
    x86_64) SSL_FOR=android-x86_64 ;; x86) SSL_FOR=android-x86 ;;
esac
(
    cd "$WORK/openssl-$OPENSSL"
    # Qt looks for libssl_3.so and libcrypto_3.so (Android has an older pair of
    # its own), with the usual names for what is inside.
    sed -i '/^    "android" => {/,/^    },/ s/shared_extension => ".so",/shared_extension => ".so", shlib_variant => "_3",/' Configurations/15-android.conf
    sed -i 's/OPENSSL${SO_VARIANT}_/OPENSSL_/g' util/mkdef.pl
    grep -q 'shlib_variant => "_3"' Configurations/15-android.conf
    export ANDROID_NDK_ROOT="$NDK" PATH="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin:$PATH"
    ./Configure "$SSL_FOR" shared no-tests no-apps no-docs no-module -U__ANDROID_API__ "-D__ANDROID_API__=$API" \
        -Wl,-z,max-page-size=16384 > "$WORK/openssl.log" 2>&1 || { tail -30 "$WORK/openssl.log"; exit 1; }
    make -j"$(nproc)" SHLIB_VERSION_NUMBER= build_libs >> "$WORK/openssl.log" 2>&1 || { tail -30 "$WORK/openssl.log"; exit 1; }
    llvm-strip --strip-all libssl_3.so libcrypto_3.so
)
mkdir -p "$OUT/openssl/$ABI"
rm -rf "$OUT/openssl/include"
cp -r "$WORK/openssl-$OPENSSL/include" "$OUT/openssl/include"       # per processor (configuration.h differs)
cp "$WORK/openssl-$OPENSSL/libssl_3.so" "$WORK/openssl-$OPENSSL/libcrypto_3.so" "$OUT/openssl/$ABI/"

echo "== Boost headers"
if [ ! -f "$OUT/boost/boost/version.hpp" ]; then
    B=boost_${BOOST//./_}
    fetch "https://archives.boost.io/release/$BOOST/source/$B.tar.gz" \
        a5800f405508f5df8114558ca9855d2640a2de8f0445f051fa1c7c3383045724 "$WORK/boost.tar.gz"
    mkdir -p "$OUT/boost"
    tar xzf "$WORK/boost.tar.gz" -C "$WORK" "$B/boost"
    mv "$WORK/$B/boost" "$OUT/boost/boost"
fi

echo "== libtorrent $LIBTORRENT ($ABI)"
fetch "https://github.com/arvidn/libtorrent/releases/download/v$LIBTORRENT/libtorrent-rasterbar-$LIBTORRENT.tar.gz" \
    8463b8d786141c3923dbf54ab34e5c3312af9913b591239cb0e30f66ead34b9b "$WORK/lt.tar.gz"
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
