cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "video_page.cpp"
  "site_player.cpp"
  "window_chrome.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib" "comctl32.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Pin the WebView2 SDK. Only its loader is linked into the runner.
set(WEBVIEW_SDK "${CMAKE_CURRENT_SOURCE_DIR}/../../build/webview2-sdk")
set(WEBVIEW_PACKAGE "${WEBVIEW_SDK}/package.zip")
set(WEBVIEW_VERSION "1.0.2903.40")
set(WEBVIEW_SHA "ef128016dd1e51c59178c827ed5b8aa3322c57afa8675d930f8109505542ad74")
file(MAKE_DIRECTORY "${WEBVIEW_SDK}")
file(DOWNLOAD
  "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/${WEBVIEW_VERSION}/microsoft.web.webview2.${WEBVIEW_VERSION}.nupkg"
  "${WEBVIEW_PACKAGE}" EXPECTED_HASH "SHA256=${WEBVIEW_SHA}" TLS_VERIFY ON)
set(WEBVIEW_ROOT "${WEBVIEW_SDK}/${WEBVIEW_VERSION}")
if(NOT EXISTS "${WEBVIEW_ROOT}/build/native/include/WebView2.h")
  file(MAKE_DIRECTORY "${WEBVIEW_ROOT}")
  execute_process(COMMAND "${CMAKE_COMMAND}" -E tar xf "${WEBVIEW_PACKAGE}"
    WORKING_DIRECTORY "${WEBVIEW_ROOT}" RESULT_VARIABLE WEBVIEW_EXTRACT_RESULT)
  if(NOT WEBVIEW_EXTRACT_RESULT EQUAL 0)
    message(FATAL_ERROR "Failed to unpack WebView2 SDK")
  endif()
endif()
string(TOLOWER "${CMAKE_VS_PLATFORM_NAME}" WEBVIEW_ARCH)
target_include_directories(${BINARY_NAME} SYSTEM PRIVATE "${WEBVIEW_ROOT}/build/native/include")
target_link_libraries(${BINARY_NAME} PRIVATE
  "${WEBVIEW_ROOT}/build/native/${WEBVIEW_ARCH}/WebView2LoaderStatic.lib"
  "version.lib" "shlwapi.lib")
install(FILES "${WEBVIEW_ROOT}/LICENSE.txt" "${WEBVIEW_ROOT}/NOTICE.txt"
  DESTINATION "$<TARGET_FILE_DIR:${BINARY_NAME}>/data/webview2" COMPONENT Runtime)

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
