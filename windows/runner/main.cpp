#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <memory>

#include "flutter_window.h"
#include "utils.h"

namespace {
constexpr wchar_t kInstanceMutex[] = L"Local\\SkyRelink.SingleInstance";

int RequestInstalledShutdown() {
  const HWND window = FindWindowW(kRelinkWindowClass, L"Sky Relink");
  if (!window) return EXIT_SUCCESS;
  DWORD owner = 0;
  GetWindowThreadProcessId(window, &owner);
  const std::unique_ptr<void, decltype(&CloseHandle)> process(
      OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, owner), &CloseHandle);
  wchar_t current[32768], running[32768];
  const DWORD current_length = GetModuleFileNameW(nullptr, current, ARRAYSIZE(current));
  DWORD running_length = ARRAYSIZE(running);
  if (!process || !current_length || current_length >= ARRAYSIZE(current) ||
      !QueryFullProcessImageNameW(process.get(), 0, running, &running_length) ||
      CompareStringOrdinal(current, current_length, running, running_length, TRUE) != CSTR_EQUAL) {
    return EXIT_FAILURE;
  }
  return PostMessageW(window, kRelinkShutdownMessage, 0, 0)
             ? EXIT_SUCCESS
             : EXIT_FAILURE;
}

int RunRelink(const std::vector<std::string>& arguments, bool start_in_tray) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(arguments);

  FlutterWindow window(project, nullptr, start_in_tray);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(422, 640);
  if (!window.Create(L"Sky Relink", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  const auto arguments = GetCommandLineArguments();
  if (arguments.size() == 1 && arguments.front() == "--shutdown") {
    return RequestInstalledShutdown();
  }
  const bool startup =
      std::find(arguments.begin(), arguments.end(), "--startup") != arguments.end();
  const bool start_in_tray = startup &&
      std::find(arguments.begin(), arguments.end(), "--startup-tray") != arguments.end();
  const std::unique_ptr<void, decltype(&CloseHandle)> mutex(
      CreateMutexW(nullptr, FALSE, kInstanceMutex), &CloseHandle);
  const UINT activate = RegisterWindowMessageW(kRelinkActivateMessage);
  if (!mutex || activate == 0) {
    return EXIT_FAILURE;
  }

  // The first process may still be creating its window.
  for (int attempt = 0; attempt < 100; ++attempt) {
    const DWORD state = WaitForSingleObject(mutex.get(), 40);
    if (state == WAIT_OBJECT_0 || state == WAIT_ABANDONED) {
      const int result = RunRelink(arguments, start_in_tray);
      ReleaseMutex(mutex.get());
      return result;
    }
    if (state != WAIT_TIMEOUT) {
      return EXIT_FAILURE;
    }
    if (startup) return EXIT_SUCCESS;
    if (const HWND existing = FindWindowW(kRelinkWindowClass, L"Sky Relink")) {
      DWORD process_id = 0;
      GetWindowThreadProcessId(existing, &process_id);
      if (process_id != 0) {
        AllowSetForegroundWindow(process_id);
        if (PostMessageW(existing, activate, 0, 0)) {
          return EXIT_SUCCESS;
        }
      }
    }
  }
  return EXIT_FAILURE;
}
