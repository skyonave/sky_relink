#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>

#include <memory>
#include <string>
#include <shellapi.h>

#include "win32_window.h"

inline constexpr wchar_t kRelinkActivateMessage[] = L"SkyRelink.ActivateWindow";
inline constexpr UINT kRelinkShutdownMessage = WM_APP + 3;

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project,
                         FlutterWindow* owner = nullptr,
                         bool start_in_tray = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  bool AddTrayIcon(HWND window);
  bool ShowAdvanced(bool show = true);
  void NotifyAdvancedVisibility(bool visible);
  void NotifyLanguage(const std::string& language);
  bool advanced_requested_ = false;
  void RefreshAdvanced(const char* method);
  FlutterWindow* const owner_;
  const bool start_in_tray_;
  std::unique_ptr<FlutterWindow> advanced_;
  flutter::EncodableValue advanced_snapshot_;
  void ShowFromTray(HWND window);
  void ShowTrayMenu(HWND window);
  void RequestQuit();

  NOTIFYICONDATAW tray_icon_{};
  UINT taskbar_created_ = 0;
  UINT activate_message_ = 0;
  bool tray_ready_ = false;
  bool english_ = false;

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
