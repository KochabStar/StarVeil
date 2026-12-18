#include "video_page.h"

#include <WebView2.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <shellapi.h>
#include <wrl.h>

#include <string>
#include <utility>

namespace {
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Reply = std::unique_ptr<flutter::MethodResult<EncodableValue>>;

std::wstring Wide(const std::string& text) {
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                       text.c_str(), -1, nullptr, 0);
  if (size <= 1) return {};
  std::wstring output(size, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.c_str(), -1,
                      output.data(), size);
  output.pop_back();
  return output;
}

std::string Utf8(PCWSTR text) {
  const int size =
      WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (size <= 1 || size > 65536) return {};
  std::string output(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, text, -1, output.data(), size, nullptr,
                      nullptr);
  output.pop_back();
  return output;
}

// Only the in-memory document is allowed. There is no host object or page
// bridge.
bool Isolate(ICoreWebView2* view, ICoreWebView2Environment* env) {
  ComPtr<ICoreWebView2Settings> settings;
  ComPtr<ICoreWebView2_4> v4;
  if (FAILED(view->get_Settings(&settings)) || !settings ||
      FAILED(settings->put_AreDevToolsEnabled(FALSE)) ||
      FAILED(settings->put_AreHostObjectsAllowed(FALSE)) ||
      FAILED(settings->put_IsWebMessageEnabled(FALSE)) ||
      FAILED(settings->put_AreDefaultScriptDialogsEnabled(FALSE)) ||
      FAILED(view->QueryInterface(IID_PPV_ARGS(&v4))))
    return false;
  EventRegistrationToken token{};
  ComPtr<ICoreWebView2Environment> environment(env);
  return SUCCEEDED(view->add_NavigationStarting(
             Callback<ICoreWebView2NavigationStartingEventHandler>(
                 [first = true](
                     ICoreWebView2*,
                     ICoreWebView2NavigationStartingEventArgs* args) mutable {
                   // NavigateToString may expose a data: URL during the initial
                   // navigation.
                   LPWSTR uri = nullptr;
                   const bool local =
                       first && SUCCEEDED(args->get_Uri(&uri)) && uri &&
                       (wcscmp(uri, L"about:blank") == 0 ||
                        wcsncmp(uri, L"data:text/html", 14) == 0);
                   first = false;
                   CoTaskMemFree(uri);
                   return args->put_Cancel(!local);
                 })
                 .Get(),
             &token)) &&
         SUCCEEDED(view->add_NewWindowRequested(
             Callback<ICoreWebView2NewWindowRequestedEventHandler>(
                 [](ICoreWebView2*,
                    ICoreWebView2NewWindowRequestedEventArgs* args) {
                   return args->put_Handled(TRUE);
                 })
                 .Get(),
             &token)) &&
         SUCCEEDED(view->add_PermissionRequested(
             Callback<ICoreWebView2PermissionRequestedEventHandler>(
                 [](ICoreWebView2*,
                    ICoreWebView2PermissionRequestedEventArgs* args) {
                   return args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
                 })
                 .Get(),
             &token)) &&
         SUCCEEDED(v4->add_DownloadStarting(
             Callback<ICoreWebView2DownloadStartingEventHandler>(
                 [](ICoreWebView2*,
                    ICoreWebView2DownloadStartingEventArgs* args) {
                   return args->put_Cancel(TRUE);
                 })
                 .Get(),
             &token)) &&
         SUCCEEDED(view->AddWebResourceRequestedFilter(
             L"http://*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL)) &&
         SUCCEEDED(view->AddWebResourceRequestedFilter(
             L"https://*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL)) &&
         SUCCEEDED(view->add_WebResourceRequested(
             Callback<ICoreWebView2WebResourceRequestedEventHandler>(
                 [environment](
                     ICoreWebView2*,
                     ICoreWebView2WebResourceRequestedEventArgs* args) {
                   ComPtr<ICoreWebView2WebResourceResponse> denied;
                   HRESULT hr = environment->CreateWebResourceResponse(
                       nullptr, 403, L"Blocked", L"", &denied);
                   return FAILED(hr) ? hr : args->put_Response(denied.Get());
                 })
                 .Get(),
             &token));
}

// Each request owns a separate private controller. Async callbacks may outlive
// a cancelled request, so only weak references cross WebView2 callbacks.
struct Page : std::enable_shared_from_this<Page> {
  int32_t id;
  HWND window;
  ComPtr<ICoreWebView2Controller> controller;
  ComPtr<ICoreWebView2> view;
  Reply pending;

  ~Page() {
    if (pending) pending->Error("cancelled");
    if (controller) controller->Close();
  }

  void Fail() {
    if (pending) pending->Error("unavailable");
    pending.reset();
  }

  void Open(const std::wstring& html) {
    PWSTR folder = nullptr;
    if (FAILED(
            SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &folder))) {
      return Fail();
    }
    std::wstring path = std::wstring(folder) + L"\\StarVeil\\WebView2";
    CoTaskMemFree(folder);
    auto weak = weak_from_this();
    auto created =
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [weak, html](HRESULT hr, ICoreWebView2Environment* env) -> HRESULT {
              auto page = weak.lock();
              if (!page) return S_OK;
              ComPtr<ICoreWebView2Environment10> modern;
              ComPtr<ICoreWebView2ControllerOptions> options;
              if (FAILED(hr) || !env ||
                  FAILED(env->QueryInterface(IID_PPV_ARGS(&modern))) ||
                  FAILED(
                      modern->CreateCoreWebView2ControllerOptions(&options)) ||
                  FAILED(options->put_IsInPrivateModeEnabled(TRUE))) {
                page->Fail();
                return S_OK;
              }
              auto ready = Callback<
                  ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                  [weak, modern, html](
                      HRESULT status,
                      ICoreWebView2Controller* control) -> HRESULT {
                    auto active = weak.lock();
                    if (!active) {
                      if (control) control->Close();
                      return S_OK;
                    }
                    active->controller = control;
                    if (FAILED(status) || !control ||
                        FAILED(control->put_IsVisible(FALSE)) ||
                        FAILED(control->get_CoreWebView2(&active->view)) ||
                        !Isolate(active->view.Get(), modern.Get()) ||
                        FAILED(active->view->NavigateToString(html.c_str()))) {
                      active->Fail();
                    } else {
                      auto result = std::move(active->pending);
                      result->Success();
                    }
                    return S_OK;
                  });
              if (FAILED(modern->CreateCoreWebView2ControllerWithOptions(
                      page->window, options.Get(), ready.Get())))
                page->Fail();
              return S_OK;
            });
    if (FAILED(CreateCoreWebView2EnvironmentWithOptions(
            nullptr, path.c_str(), nullptr, created.Get())))
      Fail();
  }

  void Read() {
    auto complete = Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
        [weak = weak_from_this()](HRESULT hr, PCWSTR json) -> HRESULT {
          if (auto page = weak.lock()) {
            auto result = std::move(page->pending);
            if (FAILED(hr) || !json) {
              result->Error("read");
            } else {
              result->Success(EncodableValue(Utf8(json)));
            }
          }
          return S_OK;
        });
    if (FAILED(view->ExecuteScript(
            LR"JS((()=>{const f=document.querySelector('meta[name="starveil-frame"]')?.content;if(f){const n=document.querySelector(f);if(n?.tagName!=='IFRAME')return null;const u=n.getAttribute('src');return (u&&u!=='about:blank'?u:n.getAttribute('data-src'))||null;}for(const n of document.querySelectorAll('video,video source')){const s=n.getAttribute('src')||n.getAttribute('data-src');if(s&&s.length<=8192)return s;}return null;})())JS",
            complete.Get())))
      Fail();
  }
};
}  // namespace

class VideoPageHost {
 public:
  VideoPageHost(HWND window, flutter::BinaryMessenger* messenger)
      : window_(window),
        channel_(messenger, "app.starveil/video_page",
                 &flutter::StandardMethodCodec::GetInstance()) {
    channel_.SetMethodCallHandler([this](const auto& call, Reply reply) {
      if (!call.arguments()) return reply->Error("invalid");
      const auto* args = std::get_if<EncodableMap>(call.arguments());
      if (!args) return reply->Error("invalid");
      if (call.method_name() == "openBrowser") {
        auto it = args->find(EncodableValue("url"));
        if (it == args->end()) return reply->Error("invalid");
        const auto* raw = std::get_if<std::string>(&it->second);
        if (!raw || raw->size() > 8192 || raw->rfind("https://", 0) != 0 ||
            raw->find_first_of(" \r\n\t\\\"") != std::string::npos ||
            raw->find('\0') != std::string::npos)
          return reply->Error("invalid");
        auto host = raw->substr(8, raw->find_first_of("/?#", 8) - 8);
        if (host.empty() || host.find('@') != std::string::npos)
          return reply->Error("invalid");
        const auto url = Wide(*raw);
        if (url.empty() || reinterpret_cast<INT_PTR>(ShellExecuteW(
              window_, L"open", url.c_str(), nullptr, nullptr, SW_SHOWNORMAL)) <= 32)
          return reply->Error("unavailable");
        return reply->Success();
      }
      auto key = args->find(EncodableValue("id"));
      if (key == args->end()) return reply->Error("invalid");
      const auto* id = std::get_if<int32_t>(&key->second);
      if (!id) return reply->Error("invalid");
      if (call.method_name() == "open") {
        auto entry = args->find(EncodableValue("html"));
        if (entry == args->end()) return reply->Error("invalid");
        const auto* html = std::get_if<std::string>(&entry->second);
        if (!html || html->empty() || html->size() > 1024 * 1024)
          return reply->Error("invalid");
        page_ = std::make_shared<Page>();
        page_->id = *id;
        page_->window = window_;
        page_->pending = std::move(reply);
        page_->Open(Wide(*html));
      } else if (call.method_name() == "close") {
        if (page_ && page_->id == *id) page_.reset();
        reply->Success();
      } else if (call.method_name() == "read") {
        if (!page_ || page_->id != *id || !page_->view || page_->pending) {
          return reply->Error("cancelled");
        }
        page_->pending = std::move(reply);
        page_->Read();
      } else {
        reply->NotImplemented();
      }
    });
  }
  ~VideoPageHost() { channel_.SetMethodCallHandler(nullptr); }

 private:
  HWND window_;
  flutter::MethodChannel<EncodableValue> channel_;
  std::shared_ptr<Page> page_;
};

std::shared_ptr<VideoPageHost> RegisterVideoPage(
    HWND window, flutter::BinaryMessenger* messenger) {
  return std::make_shared<VideoPageHost>(window, messenger);
}
