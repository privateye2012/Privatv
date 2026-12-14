cmake_minimum_required(VERSION 3.16)
project(PrivaTV VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release)
endif()

find_package(Qt6 6.4 REQUIRED COMPONENTS Core Gui Network Qml Quick OpenGL)
find_package(PkgConfig REQUIRED)
pkg_check_modules(MPV REQUIRED IMPORTED_TARGET mpv)
pkg_check_modules(TORRENT REQUIRED IMPORTED_TARGET libtorrent-rasterbar)
# Menu sounds (optional: without it the app is simply silent in the menus).
pkg_check_modules(ALSA IMPORTED_TARGET alsa)
find_package(ZLIB REQUIRED)

qt_standard_project_setup()

qt_add_executable(privatv
    src/main.cpp
    src/paths.h
    src/settings.h src/settings.cpp
    src/i18n.h src/i18n.cpp
    src/mpvobject.h src/mpvobject.cpp
    src/tmdb.h src/tmdb.cpp
    src/addonmanager.h src/addonmanager.cpp
    src/iptv.h src/iptv.cpp
    src/library.h src/library.cpp
    src/alerts.h src/alerts.cpp
    src/arcade.h src/arcade.cpp
    src/accounts.h src/accounts.cpp
    src/remoteserver.h src/remoteserver.cpp
    src/torrentengine.h src/torrentengine.cpp
    src/lan.h
    src/dlna.h src/dlna.cpp
    src/systemcontrol.h src/systemcontrol.cpp
    src/updater.h src/updater.cpp
    src/aiassistant.h src/aiassistant.cpp
    src/subsync.h src/subsync.cpp
    src/addonshare.h src/addonshare.cpp
    src/navsound.h src/navsound.cpp
    src/playback.h
    third_party/qrcodegen/qrcodegen.hpp third_party/qrcodegen/qrcodegen.cpp
    src/netfactory.h
)

set_source_files_properties(qml/Theme.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)

qt_add_qml_module(privatv
    URI PrivaTV
    VERSION 1.0
    QML_FILES
        qml/Main.qml
        qml/Theme.qml
        qml/components/PosterCard.qml
        qml/components/SourceRow.qml
        qml/components/CatalogRow.qml
        qml/components/SideBar.qml
        qml/components/TvButton.qml
        qml/components/OptionRow.qml
        qml/components/TextRow.qml
        qml/components/Toast.qml
        qml/components/AlertCard.qml
        qml/components/UpdateDialog.qml
        qml/components/AccountDialog.qml
        qml/components/ShareDialog.qml
        qml/components/NoticeDialog.qml
        qml/components/LoadingGame.qml
        qml/components/JimmyDog.qml
        qml/components/PlayAction.qml
        qml/components/Sources.js
        qml/components/OfferDialog.qml
        qml/games/Games.js
        qml/games/GameView.qml
        qml/games/Bone.qml
        qml/games/Slipper.qml
        qml/games/VoaScene.qml
        qml/games/CorreScene.qml
        qml/games/ChuvaScene.qml
        qml/games/NeveScene.qml
        qml/pages/HomePage.qml
        qml/pages/DetailPage.qml
        qml/pages/StreamsPage.qml
        qml/pages/PlayerPage.qml
        qml/pages/TvPage.qml
        qml/pages/SearchPage.qml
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
        assets/jimmy-logo.svg
        config/cloud.json
        assets/jimmy-logo.png
        assets/jimmy-run.png
)

target_link_libraries(privatv PRIVATE
    Qt6::Core Qt6::Gui Qt6::Network Qt6::Qml Qt6::Quick Qt6::OpenGL
    PkgConfig::MPV PkgConfig::TORRENT ZLIB::ZLIB)

target_compile_definitions(privatv PRIVATE PRIVATV_VERSION="${PROJECT_VERSION}")
if(ALSA_FOUND)
    target_link_libraries(privatv PRIVATE PkgConfig::ALSA)
    target_compile_definitions(privatv PRIVATE PRIVATV_HAVE_ALSA)
endif()

install(TARGETS privatv RUNTIME DESTINATION bin)
