# ThinOS.Power: what the QML shell can't do by itself (shell/Shell.qml imports it). Built in the image's build
# container (build/build.sh) against the same Alpine Qt, and installed under the system's QML import path.
#   IdleMonitor   seconds since the last input (keyboard, mouse, touch), including input going to app windows
#   ScreenPower   switch the display off and on (DPMS through Qt's KMS backend: monitors go to standby)
cmake_minimum_required(VERSION 3.21)
project(thinospower LANGUAGES CXX)
# GuiPrivate: named here as well since Qt 6.10
find_package(Qt6 6.5 REQUIRED COMPONENTS Gui GuiPrivate Qml)
qt_standard_project_setup(REQUIRES 6.5)

qt_add_library(thinospower SHARED)
qt_add_qml_module(thinospower
    URI ThinOS.Power
    VERSION 1.0
    PLUGIN_TARGET thinospower
    OUTPUT_DIRECTORY ThinOS/Power
    SOURCES power.h power.cpp
)
# QPlatformScreen (the screen's power state) is in Qt's private Gui API
target_link_libraries(thinospower PRIVATE Qt6::Gui Qt6::GuiPrivate Qt6::Qml)
