#include "flutter_window.h"

#include <dwmapi.h>
#include <dpapi.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <optional>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kShowWindow = 1;
constexpr UINT kExit = 2;
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             FlutterWindow* owner, bool start_in_tray)
    : owner_(owner), start_in_tray_(start_in_tray), project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter::MethodChannel<flutter::EncodableValue> storage_channel(
      flutter_controller_->engine()->messenger(),
      "dev.skyonet.sky_relink/profile_storage",
      &flutter::StandardMethodCodec::GetInstance());
  storage_channel.SetMethodCallHandler([](const auto& call, auto result) {
    const bool encrypt = call.method_name() == "protect";
    if (!encrypt && call.method_name() != "unprotect") {
      result->NotImplemented();
      return;
    }
    const auto* bytes = call.arguments()
                            ? std::get_if<std::vector<uint8_t>>(call.arguments())
                            : nullptr;
    if (!bytes || bytes->empty() || bytes->size() > 16 * 1024 * 1024) {
      result->Error("invalid_data");
      return;
    }
    DATA_BLOB input{static_cast<DWORD>(bytes->size()),
                    const_cast<BYTE*>(bytes->data())};
    DATA_BLOB output{};
    const BOOL ok = encrypt
        ? CryptProtectData(&input, L"Sky Relink profiles", nullptr, nullptr,
                           nullptr, CRYPTPROTECT_UI_FORBIDDEN, &output)
        : CryptUnprotectData(&input, nullptr, nullptr, nullptr, nullptr,
                             CRYPTPROTECT_UI_FORBIDDEN, &output);
    if (!ok) {
      result->Error("profile_storage_failed");
      return;
    }
    result->Success(flutter::EncodableValue(
        std::vector<uint8_t>(output.pbData, output.pbData + output.cbData)));
    SecureZeroMemory(output.pbData, output.cbData);
    LocalFree(output.pbData);
  });

  const HWND window = GetHandle();
  const BOOL dark = TRUE;
  DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark,
                        sizeof(dark));
  const COLORREF border_color = DWMWA_COLOR_NONE;
  DwmSetWindowAttribute(window, DWMWA_BORDER_COLOR, &border_color,
                        sizeof(border_color));
  flutter::MethodChannel<flutter::EncodableValue> window_channel(
      flutter_controller_->engine()->messenger(),
      "dev.skyonet.sky_relink/window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel.SetMethodCallHandler([this, window](const auto& call, auto result) {
    if (call.method_name() == "version") {
      result->Success(flutter::EncodableValue(std::string(FLUTTER_VERSION)));
      return;
    } else if (call.method_name() == "setLanguage") {
      const auto* language = call.arguments()
          ? std::get_if<std::string>(call.arguments()) : nullptr;
      if (!language || (*language != "en" && *language != "ru")) {
        result->Error("invalid_language");
        return;
      }
      auto* primary = owner_ ? owner_ : this;
      primary->english_ = *language == "en";
      if (primary->advanced_ && primary->advanced_->GetHandle()) {
        SetWindowTextW(primary->advanced_->GetHandle(),
                       primary->english_ ? L"Sky Relink - Advanced"
                           : L"Sky Relink - \u0414\u043e\u043f\u043e\u043b\u043d\u0438\u0442\u0435\u043b\u044c\u043d\u043e");
      }
      if (owner_) {
        owner_->NotifyLanguage(*language);
      } else if (advanced_) {
        advanced_->NotifyLanguage(*language);
      }
    } else if (call.method_name() == "prepareAdvanced" && !owner_) {
      if (!ShowAdvanced(false)) {
        result->Error("advanced_window_failed");
        return;
      }
    } else if (call.method_name() == "advancedVisible" && owner_) {
      result->Success(flutter::EncodableValue(owner_->advanced_requested_));
      return;
    } else if (call.method_name() == "advanced" && !owner_) {
      if (!ShowAdvanced()) {
        result->Error("advanced_window_failed");
        return;
      }
    } else if (call.method_name() == "setAdvancedState" && !owner_) {
      if (call.arguments()) advanced_snapshot_ = *call.arguments();
    } else if (call.method_name() == "advancedState" && owner_) {
      result->Success(owner_->advanced_snapshot_);
      return;
    } else if (owner_ && (call.method_name() == "refreshAdvancedLogs" ||
                          call.method_name() == "refreshAdvancedSessions")) {
      owner_->RefreshAdvanced(call.method_name().c_str());
    } else if (call.method_name() == "close") {
      PostMessageW(window, WM_CLOSE, 0, 0);
    } else if (call.method_name() == "exit") {
      PostMessageW(window, WM_APP + 2, 0, 0);
    } else if (call.method_name() == "drag") {
      POINT cursor{};
      GetCursorPos(&cursor);
      ReleaseCapture();
      PostMessageW(window, WM_NCLBUTTONDOWN, HTCAPTION,
                   MAKELPARAM(cursor.x, cursor.y));
    } else {
      result->NotImplemented();
      return;
    }
    result->Success();
  });
  if (!owner_) {
    taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
    activate_message_ = RegisterWindowMessageW(kRelinkActivateMessage);
    tray_ready_ = AddTrayIcon(window);
  }

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    if (owner_) {
      if (owner_->advanced_requested_) {
        ShowWindow(GetHandle(), SW_SHOWNORMAL);
        SetForegroundWindow(GetHandle());
      }
    } else if (!start_in_tray_ || !tray_ready_) {
      ShowFromTray(GetHandle());
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

bool FlutterWindow::ShowAdvanced(bool show) {
  if (show) advanced_requested_ = true;
  if (advanced_ && advanced_->GetHandle()) {
    if (show) {
      ShowWindow(advanced_->GetHandle(), SW_RESTORE);
      SetForegroundWindow(advanced_->GetHandle());
      advanced_->NotifyAdvancedVisibility(true);
    }
    return true;
  }
  MONITORINFO monitor{};
  monitor.cbSize = sizeof(monitor);
  if (!GetMonitorInfoW(MonitorFromWindow(GetHandle(), MONITOR_DEFAULTTONEAREST),
                       &monitor)) return false;
  const auto& work = monitor.rcWork;
  const int width = (work.right - work.left) * 3 / 5;
  const int height = (work.bottom - work.top) * 3 / 5;
  auto project = project_;
  project.set_dart_entrypoint_arguments({"--advanced"});
  advanced_ = std::make_unique<FlutterWindow>(project, this);
  const auto* title = english_ ? L"Sky Relink - Advanced"
      : L"Sky Relink - \u0414\u043e\u043f\u043e\u043b\u043d\u0438\u0442\u0435\u043b\u044c\u043d\u043e";
  if (!advanced_->Create(title, {10, 10}, {640, 480})) {
    advanced_->Destroy();
    advanced_.reset();
    return false;
  }
  SetWindowPos(advanced_->GetHandle(), nullptr,
               work.left + (work.right - work.left - width) / 2,
               work.top + (work.bottom - work.top - height) / 2,
               width, height, SWP_NOZORDER | SWP_NOACTIVATE);
  return true;
}

void FlutterWindow::NotifyAdvancedVisibility(bool visible) {
  if (!flutter_controller_) return;
  flutter::MethodChannel<flutter::EncodableValue> channel(
      flutter_controller_->engine()->messenger(),
      "dev.skyonet.sky_relink/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel.InvokeMethod("advancedVisibility",
      std::make_unique<flutter::EncodableValue>(visible));
}

void FlutterWindow::NotifyLanguage(const std::string& language) {
  if (!flutter_controller_) return;
  flutter::MethodChannel<flutter::EncodableValue> channel(
      flutter_controller_->engine()->messenger(),
      "dev.skyonet.sky_relink/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel.InvokeMethod("languageChanged",
      std::make_unique<flutter::EncodableValue>(language));
}

void FlutterWindow::RefreshAdvanced(const char* method) {
  if (!flutter_controller_) return;
  flutter::MethodChannel<flutter::EncodableValue> channel(
      flutter_controller_->engine()->messenger(),
      "dev.skyonet.sky_relink/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel.InvokeMethod(method, nullptr);
}

void FlutterWindow::OnDestroy() {
  if (advanced_) {
    advanced_->Destroy();
    advanced_.reset();
  }
  if (tray_ready_) {
    Shell_NotifyIconW(NIM_DELETE, &tray_icon_);
    tray_ready_ = false;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

bool FlutterWindow::AddTrayIcon(HWND window) {
  tray_icon_.cbSize = sizeof(tray_icon_);
  tray_icon_.hWnd = window;
  tray_icon_.uID = 1;
  tray_icon_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  tray_icon_.uCallbackMessage = kTrayMessage;
  tray_icon_.hIcon = LoadIconW(GetModuleHandleW(nullptr),
                              MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(tray_icon_.szTip, L"Sky Relink");
  if (!Shell_NotifyIconW(NIM_ADD, &tray_icon_)) {
    return false;
  }
  tray_icon_.uVersion = NOTIFYICON_VERSION_4;
  Shell_NotifyIconW(NIM_SETVERSION, &tray_icon_);
  return true;
}

void FlutterWindow::ShowFromTray(HWND window) {
  if (!IsWindowVisible(window)) {
    RECT frame{};
    POINT cursor{};
    GetWindowRect(window, &frame);
    GetCursorPos(&cursor);
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    if (GetMonitorInfoW(MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST),
                        &monitor)) {
      const int width = frame.right - frame.left;
      const int height = frame.bottom - frame.top;
      const RECT& work = monitor.rcWork;
      SetWindowPos(window, nullptr,
                   std::max(work.left, work.right - width - 12),
                   std::max(work.top, work.bottom - height - 12), 0, 0,
                   SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    }
  }
  ShowWindow(window, SW_RESTORE);
  SetForegroundWindow(window);
}

void FlutterWindow::ShowTrayMenu(HWND window) {
  const HMENU menu = CreatePopupMenu();
  if (!menu) {
    return;
  }
  AppendMenuW(menu, MF_STRING, kShowWindow,
              english_ ? L"Open" : L"\u041e\u0442\u043a\u0440\u044b\u0442\u044c");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kExit, english_ ? L"Exit" : L"\u0412\u044b\u0439\u0442\u0438");
  POINT cursor{};
  GetCursorPos(&cursor);
  SetForegroundWindow(window);
  const UINT selection = TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, cursor.x,
      cursor.y, 0, window, nullptr);
  DestroyMenu(menu);
  PostMessageW(window, WM_NULL, 0, 0);
  if (selection == kShowWindow) {
    ShowFromTray(window);
  } else if (selection == kExit) {
    ShowFromTray(window);
    RequestQuit();
  }
}

void FlutterWindow::RequestQuit() {
  if (!flutter_controller_) return;
  flutter::MethodChannel<flutter::EncodableValue> channel(
      flutter_controller_->engine()->messenger(),
      "dev.skyonet.sky_relink/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel.InvokeMethod("quitRequested", nullptr);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_APP + 2) {
    DestroyWindow(hwnd);
    return 0;
  }
  if (!owner_ && message == kRelinkShutdownMessage) {
    RequestQuit();
    return 0;
  }
  if (message == WM_NCACTIVATE) {
    // Keep native activation bookkeeping without repainting the custom frame.
    return DefWindowProcW(hwnd, message, wparam, -1);
  }
  if (message == WM_NCCALCSIZE) {
    // Let the caption paint up to the top edge; keep the other resize borders.
    RECT& client = wparam
                       ? reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0]
                       : *reinterpret_cast<RECT*>(lparam);
    const LONG top = client.top;
    DefWindowProcW(hwnd, message, wparam, lparam);
    client.top = top;
    return 0;
  }
  if (activate_message_ != 0 && message == activate_message_) {
    ShowFromTray(hwnd);
    return 0;
  }
  if (taskbar_created_ != 0 && message == taskbar_created_) {
    tray_ready_ = AddTrayIcon(hwnd);
    if (!tray_ready_) {
      ShowFromTray(hwnd);
    }
    return 0;
  }
  if (message == kTrayMessage) {
    switch (LOWORD(lparam)) {
      case NIN_SELECT:
      case NIN_KEYSELECT:
      case WM_LBUTTONUP:
        ShowFromTray(hwnd);
        break;
      case WM_CONTEXTMENU:
      case WM_RBUTTONUP:
        ShowTrayMenu(hwnd);
        break;
    }
    return 0;
  }
  if (message == WM_CLOSE && (tray_ready_ || owner_)) {
    ShowWindow(hwnd, SW_HIDE);
    if (owner_) {
      owner_->advanced_requested_ = false;
      NotifyAdvancedVisibility(false);
    }
    return 0;
  }
  if (message == WM_GETMINMAXINFO) {
    auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
    const UINT dpi = GetDpiForWindow(hwnd);
    limits->ptMinTrackSize.x = MulDiv(owner_ ? 640 : 360, dpi, 96);
    limits->ptMinTrackSize.y = MulDiv(owner_ ? 420 : 590, dpi, 96);
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_) flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
