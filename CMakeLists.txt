cmake_minimum_required(VERSION 3.16)
project(PrivaTV VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release)
endif()

find_package(Qt6 6.4 REQUIRED COMPONENTS Core Gui Network Qml Quick OpenGL)
find_package(ZLIB REQUIRED)
if(ANDROID)
    # Android (phones and Android TV): the same app. The libraries come
    # ready from android/deps.sh (run by .github/workflows/android.yml):
    #   PRIVATV_DEPS/mpv/include, PRIVATV_DEPS/mpv/lib/<abi>/*.so   (libmpv + ffmpeg)
    #   PRIVATV_DEPS/openssl/include, .../openssl/<abi>/lib*_3.so
    #   PRIVATV_DEPS/libtorrent  (static, built for the abi)
    set(PRIVATV_DEPS "" CACHE PATH "Android libraries prepared by android/deps.sh")
    set(_mpvlib ${PRIVATV_DEPS}/mpv/lib/${ANDROID_ABI})
    add_library(android_mpv SHARED IMPORTED)
    set_target_properties(android_mpv PROPERTIES IMPORTED_LOCATION ${_mpvlib}/libmpv.so
        INTERFACE_INCLUDE_DIRECTORIES ${PRIVATV_DEPS}/mpv/include)
    # av_jni_set_java_vm: ffmpeg's hardware decoder (MediaCodec) needs Java.
    add_library(android_avcodec SHARED IMPORTED)
    set_target_properties(android_avcodec PROPERTIES IMPORTED_LOCATION ${_mpvlib}/libavcodec.so)
    # Sending films to a TV's browser (src/tvstream.cpp): the same ffmpeg.
    set(_ffmpeglibs android_avcodec)
    foreach(_l avformat avutil swresample)
        add_library(android_${_l} SHARED IMPORTED)
        set_target_properties(android_${_l} PROPERTIES IMPORTED_LOCATION ${_mpvlib}/lib${_l}.so)
        list(APPEND _ffmpeglibs android_${_l})
    endforeach()
    set(OPENSSL_ROOT_DIR ${PRIVATV_DEPS}/openssl)
    set(OPENSSL_INCLUDE_DIR ${PRIVATV_DEPS}/openssl/include)
    set(OPENSSL_SSL_LIBRARY ${PRIVATV_DEPS}/openssl/${ANDROID_ABI}/libssl_3.so)
    set(OPENSSL_CRYPTO_LIBRARY ${PRIVATV_DEPS}/openssl/${ANDROID_ABI}/libcrypto_3.so)
    set(BOOST_ROOT ${PRIVATV_DEPS}/boost)
    set(Boost_NO_SYSTEM_PATHS ON)
    list(APPEND CMAKE_FIND_ROOT_PATH ${PRIVATV_DEPS})
    find_package(LibtorrentRasterbar REQUIRED CONFIG PATHS ${PRIVATV_DEPS}/libtorrent NO_DEFAULT_PATH)
else()
    find_package(PkgConfig REQUIRED)
    pkg_check_modules(MPV REQUIRED IMPORTED_TARGET mpv)
    pkg_check_modules(TORRENT REQUIRED IMPORTED_TARGET libtorrent-rasterbar)
    # Menu sounds (optional: without it the app is simply silent in the menus).
    pkg_check_modules(ALSA IMPORTED_TARGET alsa)
    # Films to a TV's browser: the box uses the ffmpeg command. This tries
    # Android's way (src/tvstream.cpp) on a PC.
    option(PRIVATV_TVSTREAM "Convert films for TV browsers inside the app, as on Android" OFF)
    if(PRIVATV_TVSTREAM)
        pkg_check_modules(AV REQUIRED IMPORTED_TARGET libavformat libavcodec libswresample libavutil)
    endif()
endif()

qt_standard_project_setup()

qt_add_executable(privatv
    src/main.cpp
    src/swipeback.h src/swipeback.cpp
    src/paths.h src/jscopy.h
    src/settings.h src/settings.cpp
    src/i18n.h src/i18n.cpp
    src/mpvobject.h src/mpvobject.cpp
    src/videolayer.h src/videolayer.cpp
    src/tmdb.h src/tmdb.cpp
    src/translator.h src/translator.cpp
    src/addonmanager.h src/addonmanager.cpp
    src/iptv.h src/iptv.cpp
    src/library.h src/library.cpp
    src/alerts.h src/alerts.cpp
    src/arcade.h src/arcade.cpp
    src/social.h src/social.cpp
    src/accounts.h src/accounts.cpp
    src/remoteserver.h src/remoteserver.cpp
    src/torrentengine.h src/torrentengine.cpp
    src/lan.h src/netguard.h src/layoutaudit.h
    src/dlna.h src/dlna.cpp
    src/systemcontrol.h src/systemcontrol.cpp
    src/updater.h src/updater.cpp
    src/webtrailer.h src/webtrailer.cpp
    src/trailerfinder.h src/trailerfinder.cpp
    src/ink.h src/ink.cpp
    src/tvhome.h src/tvhome.cpp
    src/castfacts.cpp
    src/sourcestats.h src/sourcestats.cpp
    src/localjimmy.h src/localjimmy.cpp
    src/aiassistant.h src/aiassistant.cpp
    src/subclean.h
    src/subsync.h src/subsync.cpp
    src/addonshare.h src/addonshare.cpp
    src/gameart.h src/gameart.cpp
    src/navsound.h src/navsound.cpp
    src/playback.h
    src/memory.h src/memory.cpp src/background.h src/background.cpp
    src/tvstream.h src/tvstream.cpp
    src/tvfile.h src/tvfile.cpp
    src/platform.h
    third_party/qrcodegen/qrcodegen.hpp third_party/qrcodegen/qrcodegen.cpp
    src/netfactory.h src/net.h
    src/diagnostics.h src/diagnostics.cpp src/stallwatch.cpp src/stallwatch.h src/listen.cpp src/listen.h
)

set_source_files_properties(qml/Theme.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)

qt_add_qml_module(privatv
    URI PrivaTV
    VERSION 1.0
    QML_FILES
        qml/Main.qml
        qml/Theme.qml
        qml/components/PosterCard.qml
        qml/components/PlatformBadge.qml
        qml/components/SourceRow.qml
        qml/components/TorrentDialog.qml
        qml/components/CatalogRow.qml
        qml/components/SideBar.qml
        qml/components/TvButton.qml
        qml/components/TvHomeFeed.qml
        qml/components/TvSender.qml
        qml/components/TvDialog.qml
        qml/components/CastBar.qml
        qml/components/CastFacts.qml
        qml/components/OptionRow.qml
        qml/components/TextRow.qml
        qml/components/Toast.qml
        qml/components/AlertCard.qml
        qml/components/UpdateDialog.qml
        qml/components/AccountDialog.qml
        qml/components/ShareDialog.qml
        qml/components/NoticeDialog.qml
        qml/components/DiagDialog.qml
        qml/components/PhoneTabs.qml
        qml/components/RoundCorners.qml
        qml/components/LineIcon.qml
        qml/components/LoadingGame.qml
        qml/components/JimmyDog.qml
        qml/components/PlayAction.qml
        qml/components/BackTrailer.qml
        qml/components/FilmSubtitle.qml
        qml/components/TouchPad.qml
        qml/components/Sources.js
        qml/components/OfferDialog.qml
        qml/games/Games.js
        qml/games/GameView.qml
        qml/games/ArtPiece.qml
        qml/games/Bone.qml
        qml/games/Slipper.qml
        qml/games/VoaScene.qml
        qml/games/CorreScene.qml
        qml/games/ChuvaScene.qml
        qml/games/NeveScene.qml
        qml/pages/HomePage.qml
        qml/pages/DetailPage.qml
        qml/pages/FriendsPage.qml
        qml/pages/ChatPage.qml
        qml/components/FriendShareDialog.qml
        qml/components/FriendRequestNotice.qml
        qml/components/FriendMessageCard.qml
        qml/components/ReceiveShareDialog.qml
        qml/pages/CatalogPage.qml
        qml/pages/CastPage.qml
        qml/pages/StreamsPage.qml
        qml/pages/PlayerPage.qml
        qml/pages/TvPage.qml
        qml/pages/TrailerPage.qml
        qml/pages/SearchPage.qml
        qml/pages/CalendarPage.qml
        qml/pages/AddonsPage.qml
        qml/pages/ProfilePage.qml
        qml/pages/SettingsPage.qml
        qml/pages/ArcadePage.qml
        qml/pages/GamePage.qml
        qml/pages/DevicesPage.qml
    RESOURCES
        i18n/pt-PT.json
        i18n/en.json
        i18n/es.json
        i18n/fr.json
        web/remote.html
        web/tv.html
        web/share.html
        LICENSE
        licenses/AVISOS.txt
        licenses/LGPL-3.0.txt
        licenses/LGPL-2.1.txt
        licenses/Apache-2.0.txt
        assets/jimmy-logo.svg
        config/cloud.json
        config/support.json
        assets/jimmy-logo.png
        assets/jimmy-logo-small.png
        assets/jimmy-run.png
)

target_link_libraries(privatv PRIVATE
    Qt6::Core Qt6::Gui Qt6::Network Qt6::Qml Qt6::Quick Qt6::OpenGL ZLIB::ZLIB)

target_compile_definitions(privatv PRIVATE PRIVATV_VERSION="${PROJECT_VERSION}")
# Where the Android app looks for new versions (GitHub releases of this repo)
# and the number of this build (android-<n>).
set(PRIVATV_REPO "privateye2012/Privatv" CACHE STRING "GitHub repo with the Android releases")
set(PRIVATV_BUILD "0" CACHE STRING "Build number (Android releases)")
target_compile_definitions(privatv PRIVATE PRIVATV_REPO="${PRIVATV_REPO}" PRIVATV_BUILD=${PRIVATV_BUILD})

if(ANDROID)
    target_link_libraries(privatv PRIVATE android_mpv ${_ffmpeglibs} mediandk LibtorrentRasterbar::torrent-rasterbar)
    target_compile_definitions(privatv PRIVATE PRIVATV_TVSTREAM)
    target_sources(privatv PRIVATE src/platform_android.cpp)
    file(GLOB _ffmpeg ${_mpvlib}/libav*.so ${_mpvlib}/libsw*.so)
    set_target_properties(privatv PROPERTIES
        QT_ANDROID_PACKAGE_SOURCE_DIR ${CMAKE_CURRENT_SOURCE_DIR}/android
        QT_ANDROID_MIN_SDK_VERSION 24
        QT_ANDROID_TARGET_SDK_VERSION 34
        QT_ANDROID_VERSION_CODE ${PRIVATV_BUILD}
        QT_ANDROID_VERSION_NAME "${PROJECT_VERSION}.${PRIVATV_BUILD}"
        QT_ANDROID_EXTRA_LIBS "${_mpvlib}/libmpv.so;${_ffmpeg};${OPENSSL_SSL_LIBRARY};${OPENSSL_CRYPTO_LIBRARY}")
else()
    target_link_libraries(privatv PRIVATE PkgConfig::MPV PkgConfig::TORRENT)
    if(PRIVATV_TVSTREAM)
        target_link_libraries(privatv PRIVATE PkgConfig::AV)
        target_compile_definitions(privatv PRIVATE PRIVATV_TVSTREAM)
    endif()
endif()
if(ALSA_FOUND)
    target_link_libraries(privatv PRIVATE PkgConfig::ALSA)
    target_compile_definitions(privatv PRIVATE PRIVATV_HAVE_ALSA)
endif()

if(NOT ANDROID)
    install(TARGETS privatv RUNTIME DESTINATION bin)
endif()
