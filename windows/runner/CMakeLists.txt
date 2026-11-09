cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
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
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "shell32.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "crypt32.lib")
target_link_options(${BINARY_NAME} PRIVATE "$<$<CONFIG:Release>:/MANIFESTUAC:level='requireAdministrator'>")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

add_executable(relink_awg_worker "awg_worker.cpp" "windows_sessions.cpp" "routing_host.cpp")
target_compile_features(relink_awg_worker PRIVATE cxx_std_20)
target_link_libraries(relink_awg_worker PRIVATE "iphlpapi.lib" "advapi32.lib" "ws2_32.lib" "ole32.lib")
add_dependencies(${BINARY_NAME} relink_awg_worker)

add_executable(relink_setup_maintenance
  "../setup/maintenance.cpp"
  "../setup/owned_files.cpp"
  "../setup/runtime_cleanup.cpp"
  "../setup/update_install.cpp"
)
target_compile_features(relink_setup_maintenance PRIVATE cxx_std_20)
target_compile_definitions(relink_setup_maintenance PRIVATE
  UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_compile_options(relink_setup_maintenance PRIVATE /W4 /EHsc /utf-8)
set_property(TARGET relink_setup_maintenance PROPERTY MSVC_RUNTIME_LIBRARY
  "MultiThreaded$<$<CONFIG:Debug>:Debug>")
target_link_libraries(relink_setup_maintenance PRIVATE
  advapi32 bcrypt cfgmgr32 iphlpapi ole32 setupapi shell32 user32 uuid)
add_dependencies(${BINARY_NAME} relink_setup_maintenance)
