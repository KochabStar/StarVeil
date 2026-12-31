#include "window_chrome.h"

#include <commctrl.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <windowsx.h>
#include <string>

namespace {
using flutter::EncodableValue;

std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty()) return L"";
  const int size = MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, input.data(),
      static_cast<int>(input.size()), nullptr, 0);
  if (size <= 0) return L"";
  std::wstring out(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input.data(),
                      static_cast<int>(input.size()), out.data(), size);
  return out;
}

bool Windowed(HWND window) {
  return (GetWindowLongPtr(window, GWL_STYLE) & WS_THICKFRAME) != 0;
}

int Pixels(HWND window, int logical) {
  auto monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
  return MulDiv(logical,
                static_cast<int>(FlutterDesktopGetDpiForMonitor(monitor)), 96);
}

LRESULT Border(HWND window, LPARAM point) {
  if (!Windowed(window) || IsZoomed(window)) return HTCLIENT;
  RECT rect{};
  GetWindowRect(window, &rect);
  int x = GET_X_LPARAM(point), y = GET_Y_LPARAM(point);
  const int edge = Pixels(window, 5);
  const bool left = x < rect.left + edge, right = x >= rect.right - edge;
  if (y < rect.top + edge) return left ? HTTOPLEFT : right ? HTTOPRIGHT : HTTOP;
  if (y >= rect.bottom - edge)
    return left ? HTBOTTOMLEFT : right ? HTBOTTOMRIGHT : HTBOTTOM;
  return left ? HTLEFT : right ? HTRIGHT : HTCLIENT;
}

// Flutter's child HWND covers the entire client area. Hand only the resize
// perimeter back to the parent and leave all other hit testing to Flutter.
LRESULT CALLBACK ChildProc(HWND child, UINT msg, WPARAM wp, LPARAM lp,
                           UINT_PTR id, DWORD_PTR data) {
  if (msg == WM_NCHITTEST) {
    const HWND window = GetParent(child);
    if (Border(window, lp) != HTCLIENT) return HTTRANSPARENT;
  }
  if (msg == WM_NCDESTROY) RemoveWindowSubclass(child, ChildProc, id);
  return DefSubclassProc(child, msg, wp, lp);
}
}  // namespace

class WindowChrome {
 public:
  WindowChrome(HWND window, HWND content, flutter::BinaryMessenger* messenger)
      : content_(content),
        channel_(messenger, "app.starveil/window",
                 &flutter::StandardMethodCodec::GetInstance()) {
    SetWindowSubclass(content_, ChildProc, 1, 0);
    channel_.SetMethodCallHandler([window](const auto& call, auto reply) {
      const auto& method = call.method_name();
      if (method == "setKeepScreenOn") {
        const auto* enabled = std::get_if<bool>(call.arguments());
        SetThreadExecutionState(
            enabled && *enabled ? ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED
                                : ES_CONTINUOUS);
        return reply->Success(EncodableValue(true));
      }
      if (method == "getBatteryStatus") {
        SYSTEM_POWER_STATUS power{};
        const bool present = GetSystemPowerStatus(&power) &&
                             power.BatteryFlag != 128 && power.BatteryFlag != 255 &&
                             power.BatteryLifePercent != 255;
        const int level = present ? power.BatteryLifePercent : 0;
        const bool charging = present && (power.BatteryFlag & 8) != 0;
        return reply->Success(EncodableValue(flutter::EncodableMap{
            {EncodableValue("hasBattery"), EncodableValue(present)},
            {EncodableValue("level"), EncodableValue(level)},
            {EncodableValue("charging"), EncodableValue(charging)},
        }));
      }
      if (method == "isMaximized")
        return reply->Success(EncodableValue(IsZoomed(window) != FALSE));
      if (method == "isAlwaysOnTop") {
        const auto ex_style = GetWindowLongPtr(window, GWL_EXSTYLE);
        return reply->Success(EncodableValue((ex_style & WS_EX_TOPMOST) != 0));
      }
      if (method == "setAlwaysOnTop") {
        const auto* enabled = std::get_if<bool>(call.arguments());
        const bool top = enabled != nullptr && *enabled;
        SetWindowPos(window, top ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        return reply->Success();
      }
      if (method == "openExternalTarget") {
        const auto* target = std::get_if<std::string>(call.arguments());
        if (target == nullptr || target->empty()) {
          return reply->Success(EncodableValue(false));
        }
        const auto wide = Utf8ToWide(*target);
        if (wide.empty()) {
          return reply->Success(EncodableValue(false));
        }
        const auto res = reinterpret_cast<INT_PTR>(
            ShellExecuteW(nullptr, L"open", wide.c_str(), nullptr, nullptr,
                          SW_SHOWNORMAL));
        return reply->Success(EncodableValue(res > 32));
      }
#ifdef _DEBUG
      if (method == "frameGeometry") {
        RECT rect{}, client{};
        GetWindowRect(window, &rect);
        GetClientRect(window, &client);
        POINT top{};
        ClientToScreen(window, &top);
        MONITORINFO info{};
        info.cbSize = sizeof(info);
        GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                       &info);
        return reply->Success(EncodableValue(flutter::EncodableList{
            EncodableValue(static_cast<int>(top.y - rect.top)),
            EncodableValue(static_cast<int>(client.right)),
            EncodableValue(static_cast<int>(client.bottom)),
            EncodableValue(
                static_cast<int>(info.rcWork.right - info.rcWork.left)),
            EncodableValue(
                static_cast<int>(info.rcWork.bottom - info.rcWork.top)),
            EncodableValue(
                Border(window, MAKELPARAM(rect.left + 1, rect.top + 1)) ==
                HTTOPLEFT),
            EncodableValue(
                Border(window, MAKELPARAM(rect.right - 1, rect.bottom - 1)) ==
                HTBOTTOMRIGHT),
        }));
      }
#endif
      if (method == "drag") {
        ReleaseCapture();
        PostMessage(window, WM_NCLBUTTONDOWN, HTCAPTION, GetMessagePos());
      } else if (method == "maximize") {
        PostMessage(window, WM_SYSCOMMAND,
                    IsZoomed(window) ? SC_RESTORE : SC_MAXIMIZE, 0);
      } else if (method == "minimize") {
        PostMessage(window, WM_SYSCOMMAND, SC_MINIMIZE, 0);
      } else if (method == "close") {
        PostMessage(window, WM_CLOSE, 0, 0);
      } else if (method == "menu") {
        POINT pt{};
        GetCursorPos(&pt);
        PostMessage(window, WM_SYSCOMMAND, SC_MOUSEMENU | HTCAPTION,
                    MAKELPARAM(pt.x, pt.y));
      } else {
        return reply->NotImplemented();
      }
      reply->Success();
    });
  }

  ~WindowChrome() {
    SetThreadExecutionState(ES_CONTINUOUS);
    RemoveWindowSubclass(content_, ChildProc, 1);
    channel_.SetMethodCallHandler(nullptr);
  }

  void Update(bool maximized) {
    if (maximized_ == maximized) return;
    maximized_ = maximized;
    channel_.InvokeMethod("maximized",
                          std::make_unique<EncodableValue>(maximized));
  }

 private:
  HWND content_;
  bool maximized_ = false;
  flutter::MethodChannel<EncodableValue> channel_;
};

std::shared_ptr<WindowChrome> RegisterWindowChrome(
    HWND window, HWND content, flutter::BinaryMessenger* messenger) {
  return std::make_shared<WindowChrome>(window, content, messenger);
}

std::optional<LRESULT> HandleChromeMessage(WindowChrome* chrome, HWND window,
                                           UINT message, WPARAM wparam,
                                           LPARAM lparam) {
  switch (message) {
    case WM_NCCALCSIZE: {
      // Keep the standard window styles for snapping and native fullscreen,
      // but let the app use the caption area. Respect the taskbar on maximize.
      if (Windowed(window) && IsZoomed(window)) {
        auto rect = reinterpret_cast<RECT*>(lparam);
        MONITORINFO info{};
        info.cbSize = sizeof(info);
        if (GetMonitorInfo(MonitorFromRect(rect, MONITOR_DEFAULTTONEAREST),
                           &info))
          *rect = info.rcWork;
      }
      return 0;
    }
    case WM_NCHITTEST:
      return Border(window, lparam);
    case WM_GETMINMAXINFO: {
      auto size = reinterpret_cast<MINMAXINFO*>(lparam);
      size->ptMinTrackSize = {Pixels(window, 520), Pixels(window, 340)};
      return 0;
    }
    case WM_SIZE:
      if (chrome && wparam != SIZE_MINIMIZED)
        chrome->Update(IsZoomed(window) != FALSE);
      break;
  }
  return std::nullopt;
}
