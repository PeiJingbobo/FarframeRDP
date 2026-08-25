cmake_minimum_required(VERSION 3.25)
project(FarframeToolsTouchpadClient LANGUAGES CXX RC)

set(FARFRAME_TOOLS_ASSETS "${CMAKE_CURRENT_SOURCE_DIR}/../../assets")
add_executable(farframe-tools-touchpad-client WIN32
  src/main.cpp
  "${FARFRAME_TOOLS_ASSETS}/farframe-tools.rc")
target_include_directories(farframe-tools-touchpad-client PRIVATE
  "${FARFRAME_TOOLS_ASSETS}")
target_compile_features(farframe-tools-touchpad-client PRIVATE cxx_std_20)
target_compile_definitions(farframe-tools-touchpad-client PRIVATE
  NOMINMAX WIN32_LEAN_AND_MEAN UNICODE _UNICODE)
if(MSVC)
  target_compile_options(farframe-tools-touchpad-client PRIVATE /W4 /WX /permissive-)
endif()
