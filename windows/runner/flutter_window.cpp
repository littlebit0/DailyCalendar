#include "flutter_window.h"

#include <commctrl.h>
#include <optional>
#include <variant>

#include "flutter/generated_plugin_registrant.h"
#include <flutter/standard_method_codec.h>
#include "app_identity.h"
#include "resource.h"
#include "windows_widget_bridge.h"

namespace {

constexpr UINT kTrayIconId = 1;
constexpr UINT kTrayIconMessage = WM_APP + 1;
constexpr UINT kTrayOpenCommand = 40001;
constexpr UINT kTrayExitCommand = 40002;
constexpr UINT kTrayMiniCalendarCommand = 40003;
// Distinctive id: other code may also set timers on this window.
constexpr UINT_PTR kTrayRetryTimerId = 0x7D01;
constexpr UINT kTrayRetryIntervalMs = 2000;
constexpr int kTrayRetryMaxAttempts = 10;

using TaskDialogIndirectFn = HRESULT(WINAPI*)(
    const TASKDIALOGCONFIG*, int*, int*, BOOL*);

// Wording in the app language, sent by Dart under "labels".
std::wstring MapLabel(const flutter::EncodableMap& arguments,
                      const char* key,
                      const wchar_t* fallback) {
  const auto labels = arguments.find(flutter::EncodableValue("labels"));
  if (labels == arguments.end() ||
      !std::holds_alternative<flutter::EncodableMap>(labels->second)) {
    return fallback;
  }
  const auto& map = std::get<flutter::EncodableMap>(labels->second);
  const auto label = map.find(flutter::EncodableValue(key));
  if (label == map.end() ||
      !std::holds_alternative<std::string>(label->second)) {
    return fallback;
  }
  const auto& text = std::get<std::string>(label->second);
  const int length = MultiByteToWideChar(
      CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  if (length <= 0) {
    return fallback;
  }
  std::wstring wide(static_cast<std::size_t>(length), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                      wide.data(), length);
  return wide;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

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
  RegisterMapLauncherChannel();
  RegisterAppExitChannel();
  windows_widget_bridge_ = std::make_unique<WindowsWidgetBridge>(
      flutter_controller_->engine()->messenger(), GetHandle(),
      [this]() { RestoreFromTray(); });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  // Sent by a second launch of the same edition (see wWinMain).
  show_window_message_ =
      RegisterWindowMessageW(daily::app_identity::kShowWindowMessageName);
  if (show_window_message_ != 0) {
    // An elevated first instance would not receive the broadcast otherwise.
    ChangeWindowMessageFilterEx(GetHandle(), show_window_message_,
                                MSGFLT_ALLOW, nullptr);
  }

  taskbar_created_message_ = RegisterWindowMessageW(L"TaskbarCreated");
  if (taskbar_created_message_ != 0) {
    // An elevated instance is below Explorer's integrity level otherwise, and
    // UIPI would drop this broadcast. If the filter cannot be set, the tray is
    // still re-checked whenever the window is closed (EnsureTrayIcon).
    ChangeWindowMessageFilterEx(GetHandle(), taskbar_created_message_,
                                MSGFLT_ALLOW, nullptr);
  }
  AddTrayIcon();

  return true;
}

void FlutterWindow::RegisterMapLauncherChannel() {
  map_launcher_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "daily/map_launcher",
          &flutter::StandardMethodCodec::GetInstance());
  map_launcher_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() != "openLocation") {
          result->NotImplemented();
          return;
        }
        OpenMapChooser(call, std::move(result));
      });
}

void FlutterWindow::RegisterAppExitChannel() {
  app_exit_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "daily/app_exit",
          &flutter::StandardMethodCodec::GetInstance());
  app_exit_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() != "exit") {
          result->NotImplemented();
          return;
        }
        // The same exit as the tray menu. Posted, because it destroys the
        // engine that is still running this handler.
        if (!PostMessage(GetHandle(), WM_COMMAND, kTrayExitCommand, 0)) {
          result->Error("exit_failed", "The exit request was not delivered.");
          return;
        }
        result->Success();
      });
}

void FlutterWindow::OpenMapChooser(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* arguments = std::get_if<flutter::EncodableMap>(call.arguments());
  if (arguments == nullptr) {
    result->Error("bad_arguments", "A location is required.");
    return;
  }
  const auto iterator = arguments->find(flutter::EncodableValue("location"));
  if (iterator == arguments->end() ||
      !std::holds_alternative<std::string>(iterator->second)) {
    result->Error("bad_arguments", "A location is required.");
    return;
  }
  const auto& location = std::get<std::string>(iterator->second);
  if (location.empty()) {
    result->Error("bad_arguments", "A location is required.");
    return;
  }

  const std::wstring title = MapLabel(*arguments, "title", L"Open in Maps");
  const std::wstring description = MapLabel(*arguments, "description", L"");
  const std::wstring kakao = MapLabel(*arguments, "kakao", L"KakaoMap");
  const std::wstring naver = MapLabel(*arguments, "naver", L"NAVER Map");
  const std::wstring cancel = MapLabel(*arguments, "cancel", L"Cancel");
  TASKDIALOG_BUTTON buttons[] = {
      {1001, kakao.c_str()},
      {1002, naver.c_str()},
      {IDCANCEL, cancel.c_str()},
  };
  TASKDIALOGCONFIG config = {};
  config.cbSize = sizeof(config);
  config.hwndParent = GetHandle();
  config.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION;
  config.pszWindowTitle = daily::app_identity::kDisplayName;
  config.pszMainInstruction = title.c_str();
  config.pszContent = description.c_str();
  config.cButtons = ARRAYSIZE(buttons);
  config.pButtons = buttons;
  config.nDefaultButton = IDCANCEL;

  int selected = IDCANCEL;
  // TaskDialogIndirect is only exported by Common Controls v6. Resolve it at
  // runtime so an installation with the legacy control library can still open
  // the application and use the map chooser fallback.
  HMODULE common_controls = LoadLibraryW(L"comctl32.dll");
  const auto task_dialog = common_controls == nullptr
      ? nullptr
      : reinterpret_cast<TaskDialogIndirectFn>(
            GetProcAddress(common_controls, "TaskDialogIndirect"));
  if (task_dialog != nullptr) {
    task_dialog(&config, &selected, nullptr, nullptr);
  } else {
    // The system names Yes, No and Cancel in the Windows language.
    const std::wstring choices = title + L"\nYes: " + kakao + L"\nNo: " +
                                 naver + L"\nCancel: " + cancel;
    const int fallback = MessageBoxW(
        GetHandle(),
        choices.c_str(),
        daily::app_identity::kDisplayName,
        MB_YESNOCANCEL | MB_ICONQUESTION);
    selected = fallback == IDYES ? 1001 : fallback == IDNO ? 1002 : IDCANCEL;
  }
  if (common_controls != nullptr) {
    FreeLibrary(common_controls);
  }
  switch (selected) {
    case 1001:
      result->Success(flutter::EncodableValue("kakao"));
      break;
    case 1002:
      result->Success(flutter::EncodableValue("naver"));
      break;
    default:
      result->Success(flutter::EncodableValue("handled"));
      break;
  }
}

void FlutterWindow::OnDestroy() {
  if (GetHandle()) {
    KillTimer(GetHandle(), kTrayRetryTimerId);
  }
  RemoveTrayIcon();
  windows_widget_bridge_.reset();

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (show_window_message_ != 0 && message == show_window_message_) {
    RestoreFromTray();
    return 0;
  }
  if (taskbar_created_message_ != 0 && message == taskbar_created_message_) {
    // Explorer restarted (or the DPI changed): confirm the icon is still there,
    // add it when it is not, and never create a duplicate.
    if (!EnsureTrayIcon()) {
      BeginTrayRecovery();
    }
    return 0;
  }
  switch (message) {
    case WM_TIMER:
      if (wparam == kTrayRetryTimerId) {
        ++tray_retry_attempts_;
        if (EnsureTrayIcon() || tray_retry_attempts_ >= kTrayRetryMaxAttempts) {
          KillTimer(hwnd, kTrayRetryTimerId);
          tray_retry_attempts_ = 0;
        }
        return 0;
      }
      break;
    case WM_CLOSE:
      if (!exit_requested_) {
        if (EnsureTrayIcon()) {
          ShowWindow(hwnd, SW_HIDE);
        } else {
          // Nothing in the tray to restore from: keep a taskbar button instead
          // of hiding the only way back to the window.
          ShowWindow(hwnd, SW_MINIMIZE);
        }
        return 0;
      }
      break;
    // The installer's Restart Manager (CloseApplications=yes) and sign-out
    // ask through these; WM_CLOSE alone only hides the window to the tray.
    case WM_QUERYENDSESSION:
      return TRUE;
    case WM_ENDSESSION:
      if (wparam) {
        ExitFromTray();
      }
      return 0;
    case WM_COMMAND:
      switch (LOWORD(wparam)) {
        case kTrayOpenCommand:
          RestoreFromTray();
          return 0;
        case kTrayMiniCalendarCommand:
          ShowMiniCalendar();
          return 0;
        case kTrayExitCommand:
          ExitFromTray();
          return 0;
      }
      break;
    case kTrayIconMessage:
      switch (LOWORD(lparam)) {
        case WM_LBUTTONUP:
        case WM_LBUTTONDBLCLK:
        case NIN_SELECT:
        case NIN_KEYSELECT:
          RestoreFromTray();
          return 0;
        case WM_RBUTTONUP:
        case WM_CONTEXTMENU:
          ShowTrayMenu();
          return 0;
      }
      break;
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
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

void FlutterWindow::AddTrayIcon() {
  if (tray_icon_added_) {
    return;
  }
  EnsureTrayIcon();
}

bool FlutterWindow::EnsureTrayIcon() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return false;
  }
  FillTrayIconData();
  // Believed present: confirm. NIM_MODIFY only succeeds for an existing icon.
  if (tray_icon_added_ && Shell_NotifyIcon(NIM_MODIFY, &notify_icon_data_)) {
    return true;
  }
  if (Shell_NotifyIcon(NIM_ADD, &notify_icon_data_) == TRUE) {
    tray_icon_added_ = true;
    notify_icon_data_.uVersion = NOTIFYICON_VERSION_4;
    Shell_NotifyIcon(NIM_SETVERSION, &notify_icon_data_);
    return true;
  }
  // The add failed: an icon that is already there (for example after a
  // TaskbarCreated sent for a DPI change) answers to NIM_MODIFY.
  tray_icon_added_ = Shell_NotifyIcon(NIM_MODIFY, &notify_icon_data_) == TRUE;
  return tray_icon_added_;
}

void FlutterWindow::BeginTrayRecovery() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }
  // With no tray icon a hidden window has no way back: show it as a taskbar
  // button, then keep trying to restore the icon for a short while.
  if (!IsWindowVisible(hwnd)) {
    ShowWindow(hwnd, SW_SHOWMINNOACTIVE);
  }
  tray_retry_attempts_ = 0;
  SetTimer(hwnd, kTrayRetryTimerId, kTrayRetryIntervalMs, nullptr);
}

void FlutterWindow::FillTrayIconData() {
  HWND hwnd = GetHandle();
  notify_icon_data_ = {};
  notify_icon_data_.cbSize = sizeof(NOTIFYICONDATA);
  notify_icon_data_.hWnd = hwnd;
  notify_icon_data_.uID = kTrayIconId;
  notify_icon_data_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  notify_icon_data_.uCallbackMessage = kTrayIconMessage;
  notify_icon_data_.hIcon =
      LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  wcscpy_s(notify_icon_data_.szTip, daily::app_identity::kDisplayName);
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_icon_added_) {
    return;
  }

  Shell_NotifyIcon(NIM_DELETE, &notify_icon_data_);
  tray_icon_added_ = false;
}

void FlutterWindow::RestoreFromTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }

  ShowWindow(hwnd, SW_SHOW);
  ShowWindow(hwnd, SW_RESTORE);
  SetForegroundWindow(hwnd);
}

void FlutterWindow::ShowTrayMenu() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }

  HMENU menu = CreatePopupMenu();
  if (!menu) {
    return;
  }

  const WindowsWidgetBridge::TrayLabels labels =
      windows_widget_bridge_
          ? windows_widget_bridge_->TrayMenuLabels(
                daily::app_identity::kDisplayName)
          : WindowsWidgetBridge::TrayLabels{
                daily::app_identity::kOpenTrayLabel, L"Mini Calendar", L"Exit"};
  AppendMenu(menu, MF_STRING, kTrayOpenCommand, labels.open.c_str());
  AppendMenu(menu, MF_STRING, kTrayMiniCalendarCommand,
             labels.mini_calendar.c_str());
  AppendMenu(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenu(menu, MF_STRING, kTrayExitCommand, labels.exit.c_str());

  POINT cursor_position;
  GetCursorPos(&cursor_position);
  SetForegroundWindow(hwnd);
  TrackPopupMenu(menu, TPM_LEFTALIGN | TPM_BOTTOMALIGN | TPM_RIGHTBUTTON,
                 cursor_position.x, cursor_position.y, 0, hwnd, nullptr);
  DestroyMenu(menu);
}

void FlutterWindow::ExitFromTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    PostQuitMessage(0);
    return;
  }

  exit_requested_ = true;
  RemoveTrayIcon();
  DestroyWindow(hwnd);
}

void FlutterWindow::ShowMiniCalendar() {
  if (windows_widget_bridge_) {
    windows_widget_bridge_->ShowMiniCalendar();
  }
}
