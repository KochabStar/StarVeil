#include "site_player.h"

#include <WebView2.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <wrl.h>

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <cstring>
#include <cwctype>
#include <string>
#include <utility>
#include <vector>

namespace {
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Reply = std::unique_ptr<flutter::MethodResult<EncodableValue>>;

template <class T>
const T* Arg(const EncodableMap& args, const char* key) {
  auto it = args.find(EncodableValue(key));
  return it == args.end() ? nullptr : std::get_if<T>(&it->second);
}

std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty()) return {};
  const int size = MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, input.data(),
      static_cast<int>(input.size()), nullptr, 0);
  if (size <= 0) return {};
  std::wstring out(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input.data(),
                      static_cast<int>(input.size()), out.data(), size);
  return out;
}

bool Bounds(const EncodableMap& args, RECT* rect) {
  auto x = Arg<int32_t>(args, "x"), y = Arg<int32_t>(args, "y");
  auto w = Arg<int32_t>(args, "width"), h = Arg<int32_t>(args, "height");
  if (!x || !y || !w || !h || *x < 0 || *y < 0 || *w < 1 || *h < 1 ||
      *x > 65535 || *y > 65535 || *w > 65535 || *h > 65535)
    return false;
  *rect = {*x, *y, *x + *w, *y + *h};
  return true;
}

std::wstring Origin(const std::wstring& url) {
  size_t end = url.find_first_of(L"/?#", 8);
#ifdef _DEBUG
  // Only the integration test server can use a plain loopback origin.
  if (url.rfind(L"http://127.0.0.1:", 0) == 0) {
    const auto port = url.substr(17, end - 17);
    if (!port.empty() &&
        port.find_first_not_of(L"0123456789") == std::wstring::npos)
      return url.substr(0, end);
  }
#endif
  if (url.rfind(L"https://", 0) != 0 ||
      url.find_first_of(L" \r\n\t\\\"") != std::wstring::npos)
    return {};
  auto authority = url.substr(8, end - 8);
  if (authority.empty() || authority.find(L'@') != std::wstring::npos)
    return {};
  return url.substr(0, end);
}

// The site owns its player and cookies. No page-to-host bridge, credential
// export, download, permission prompts or external protocol activation.
bool Configure(ICoreWebView2* site, const std::wstring& origin,
               const std::wstring& episode) {
  ComPtr<ICoreWebView2_18> browser;
  ComPtr<ICoreWebView2Settings> settings;
  ComPtr<ICoreWebView2Settings4> modern;
  if (FAILED(site->QueryInterface(IID_PPV_ARGS(&browser))) ||
      FAILED(site->get_Settings(&settings)) || FAILED(settings.As(&modern)) ||
      FAILED(modern->put_IsPasswordAutosaveEnabled(FALSE)) ||
      FAILED(modern->put_IsGeneralAutofillEnabled(FALSE)) ||
      FAILED(modern->put_AreBrowserAcceleratorKeysEnabled(FALSE)) ||
      FAILED(modern->put_AreDefaultScriptDialogsEnabled(FALSE)) ||
      FAILED(modern->put_AreDevToolsEnabled(FALSE)) ||
      FAILED(modern->put_AreDefaultContextMenusEnabled(FALSE)) ||
      FAILED(modern->put_AreHostObjectsAllowed(FALSE)) ||
      FAILED(modern->put_IsWebMessageEnabled(FALSE)) ||
      FAILED(modern->put_IsStatusBarEnabled(FALSE)))
    return false;

  EventRegistrationToken token{};
  return SUCCEEDED(browser->add_NavigationStarting(
             Callback<ICoreWebView2NavigationStartingEventHandler>(
                 [origin, episode](ICoreWebView2*,
                          ICoreWebView2NavigationStartingEventArgs* args) {
                   LPWSTR uri = nullptr;
                   bool allowed = SUCCEEDED(args->get_Uri(&uri)) && uri &&
                                  Origin(uri) == origin &&
                                  (episode.empty() || episode == uri);
                   CoTaskMemFree(uri);
                   return args->put_Cancel(!allowed);
                 })
                 .Get(),
             &token)) &&
         SUCCEEDED(browser->add_NewWindowRequested(
             Callback<ICoreWebView2NewWindowRequestedEventHandler>(
                 [](ICoreWebView2*,
                    ICoreWebView2NewWindowRequestedEventArgs* args) {
                   return args->put_Handled(TRUE);
                 })
                 .Get(),
             &token)) &&
         SUCCEEDED(browser->add_LaunchingExternalUriScheme(
             Callback<ICoreWebView2LaunchingExternalUriSchemeEventHandler>(
                 [](ICoreWebView2*,
                    ICoreWebView2LaunchingExternalUriSchemeEventArgs* args) {
                   return args->put_Cancel(TRUE);
                 })
                 .Get(),
             &token)) &&
         SUCCEEDED(browser->add_PermissionRequested(
             Callback<ICoreWebView2PermissionRequestedEventHandler>(
                 [](ICoreWebView2*,
                    ICoreWebView2PermissionRequestedEventArgs* args) {
                   return args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
                 })
                 .Get(),
             &token)) &&
         SUCCEEDED(browser->add_BasicAuthenticationRequested(
             Callback<ICoreWebView2BasicAuthenticationRequestedEventHandler>(
                 [](ICoreWebView2*,
                    ICoreWebView2BasicAuthenticationRequestedEventArgs* args) {
                   return args->put_Cancel(TRUE);
                 })
                 .Get(),
             &token)) &&
         SUCCEEDED(browser->add_DownloadStarting(
             Callback<ICoreWebView2DownloadStartingEventHandler>(
                 [](ICoreWebView2*,
                    ICoreWebView2DownloadStartingEventArgs* args) {
                   return args->put_Cancel(TRUE);
                 })
                 .Get(),
             &token));
}

std::string AsciiHeader(ICoreWebView2HttpRequestHeaders* headers,
                        const wchar_t* name, size_t limit) {
  if (!headers) return {};
  LPWSTR raw = nullptr;
  if (FAILED(headers->GetHeader(name, &raw)) || !raw) return {};
  std::wstring wide(raw);
  CoTaskMemFree(raw);
  if (wide.empty() || wide.size() > limit) return {};
  std::string out;
  out.reserve(wide.size());
  for (wchar_t c : wide) {
    if (c < 32 || c > 126) return {};
    out.push_back(static_cast<char>(c));
  }
  return out;
}

bool EndsWithNoCase(const std::wstring& text, const wchar_t* suffix) {
  const size_t n = wcslen(suffix);
  return text.size() >= n &&
         _wcsicmp(text.c_str() + text.size() - n, suffix) == 0;
}

bool ContainsNoCase(const std::wstring& text, const wchar_t* needle) {
  std::wstring lower;
  lower.reserve(text.size());
  for (wchar_t c : text) lower.push_back(static_cast<wchar_t>(towlower(c)));
  return lower.find(needle) != std::wstring::npos;
}

bool IsAdMedia(const std::wstring& address) {
  return ContainsNoCase(address, L"googleads") ||
         ContainsNoCase(address, L"googlesyndication") ||
         ContainsNoCase(address, L"adtrafficquality") ||
         ContainsNoCase(address, L"doubleclick");
}

bool HasM3uPrefix(const char* data, size_t size) {
  size_t i = 0;
  if (size >= 3 && static_cast<unsigned char>(data[0]) == 0xEF &&
      static_cast<unsigned char>(data[1]) == 0xBB &&
      static_cast<unsigned char>(data[2]) == 0xBF) {
    i = 3;
  }
  while (i < size && (data[i] == ' ' || data[i] == '\t' || data[i] == '\r' ||
                      data[i] == '\n')) {
    i++;
  }
  constexpr char kHeader[] = "#EXTM3U";
  constexpr size_t kLen = sizeof(kHeader) - 1;
  return size >= i + kLen && std::memcmp(data + i, kHeader, kLen) == 0;
}

uint64_t ParseTotalSize(ICoreWebView2HttpResponseHeaders* headers) {
  LPWSTR raw = nullptr;
  if (SUCCEEDED(headers->GetHeader(L"Content-Range", &raw)) && raw) {
    std::wstring range(raw);
    CoTaskMemFree(raw);
    const size_t slash = range.rfind(L'/');
    if (slash != std::wstring::npos && slash + 1 < range.size()) {
      return wcstoull(range.c_str() + slash + 1, nullptr, 10);
    }
  }
  raw = nullptr;
  if (SUCCEEDED(headers->GetHeader(L"Content-Length", &raw)) && raw) {
    uint64_t value = wcstoull(raw, nullptr, 10);
    CoTaskMemFree(raw);
    return value;
  }
  return 0;
}

struct Site : std::enable_shared_from_this<Site> {
  int32_t id = 0;
  RECT bounds{};
  HWND parent = nullptr;
  HWND host = nullptr;
  std::wstring profile;
  std::wstring url;
  bool playback = false;
  bool resolving = false;
  std::string resource;
  std::string resource_format;
  std::string resource_referer;
  std::string resource_ua;

  void Accept(const std::string& value, const char* format,
              const std::string& referer, const std::string& ua) {
    if (!resource.empty() || value.empty()) return;
    resource = value;
    resource_format = format;
    resource_referer = referer;
    resource_ua = ua;
  }

  // Observe successful media responses in the temporary InPrivate resolver.
  // Never read cookies or authorization headers; playlist checks read at most
  // the first 64 bytes to detect #EXTM3U.
  void Observe(ICoreWebView2WebResourceResponseReceivedEventArgs* args) {
    if (!resource.empty()) return;
    ComPtr<ICoreWebView2WebResourceRequest> request;
    ComPtr<ICoreWebView2WebResourceResponseView> response;
    ComPtr<ICoreWebView2HttpResponseHeaders> headers;
    int status = 0;
    if (FAILED(args->get_Response(&response)) || !response ||
        FAILED(response->get_StatusCode(&status)) ||
        (status != 200 && status != 206) ||
        FAILED(response->get_Headers(&headers)) || !headers)
      return;
    if (FAILED(args->get_Request(&request)) || !request) return;
    LPWSTR raw = nullptr;
    if (FAILED(request->get_Uri(&raw)) || !raw) return;
    std::wstring address(raw);
    CoTaskMemFree(raw);
    if (address.size() > 4096 || address.find(L'#') != std::wstring::npos ||
        Origin(address).empty() || IsAdMedia(address))
      return;
    std::string value;
    value.reserve(address.size());
    for (wchar_t c : address) {
      if (c < 33 || c > 126) return;
      value.push_back(static_cast<char>(c));
    }

    raw = nullptr;
    std::wstring type;
    if (SUCCEEDED(headers->GetHeader(L"Content-Type", &raw)) && raw) {
      type.assign(raw);
      CoTaskMemFree(raw);
      type = type.substr(0, type.find(L';'));
      while (!type.empty() && (type.back() == L' ' || type.back() == L'\t'))
        type.pop_back();
    }

    ComPtr<ICoreWebView2HttpRequestHeaders> req_headers;
    std::string referer;
    std::string ua;
    if (SUCCEEDED(request->get_Headers(&req_headers)) && req_headers) {
      const auto ref = AsciiHeader(req_headers.Get(), L"Referer", 2048);
      if (!ref.empty() &&
          !Origin(std::wstring(ref.begin(), ref.end())).empty()) {
        referer = ref;
      }
      ua = AsciiHeader(req_headers.Get(), L"User-Agent", 512);
    }

    const size_t qpos = address.find(L'?');
    const std::wstring base =
        qpos == std::wstring::npos ? address : address.substr(0, qpos);

    const bool is_hls_ct =
        !type.empty() &&
        (!_wcsicmp(type.c_str(), L"application/vnd.apple.mpegurl") ||
         !_wcsicmp(type.c_str(), L"application/x-mpegurl") ||
         !_wcsicmp(type.c_str(), L"application/mpegurl") ||
         !_wcsicmp(type.c_str(), L"audio/mpegurl") ||
         !_wcsicmp(type.c_str(), L"audio/x-mpegurl"));
    const bool is_video_ct =
        !type.empty() &&
        (!_wcsicmp(type.c_str(), L"video/mp4") ||
         !_wcsicmp(type.c_str(), L"video/webm") ||
         !_wcsicmp(type.c_str(), L"video/x-matroska") ||
         !_wcsicmp(type.c_str(), L"video/x-flv"));
    const bool is_octet =
        !type.empty() && !_wcsicmp(type.c_str(), L"application/octet-stream");
    const bool is_m3u8_ext = EndsWithNoCase(base, L".m3u8");
    const bool is_video_ext = EndsWithNoCase(base, L".mp4") ||
                              EndsWithNoCase(base, L".webm") ||
                              EndsWithNoCase(base, L".m4v");
    const bool is_non_media_ct =
        !type.empty() &&
        (!_wcsicmp(type.c_str(), L"text/html") ||
         !_wcsicmp(type.c_str(), L"text/css") ||
         !_wcsicmp(type.c_str(), L"application/javascript") ||
         !_wcsicmp(type.c_str(), L"text/javascript") ||
         _wcsnicmp(type.c_str(), L"image/", 6) == 0 ||
         _wcsnicmp(type.c_str(), L"font/", 5) == 0);

    if (is_hls_ct || (is_m3u8_ext && !is_non_media_ct)) {
      Accept(value, "hls", referer, ua);
      return;
    }
    const uint64_t total_size = ParseTotalSize(headers.Get());
    if (is_video_ct || (is_video_ext && (type.empty() || is_octet))) {
      if (status == 206 || total_size == 0 || total_size >= 65536) {
        Accept(value, "video", referer, ua);
        return;
      }
    }
    const bool is_static_asset =
        EndsWithNoCase(base, L".js") || EndsWithNoCase(base, L".css") ||
        EndsWithNoCase(base, L".html") || EndsWithNoCase(base, L".htm") ||
        EndsWithNoCase(base, L".png") || EndsWithNoCase(base, L".jpg") ||
        EndsWithNoCase(base, L".jpeg") || EndsWithNoCase(base, L".gif") ||
        EndsWithNoCase(base, L".svg") || EndsWithNoCase(base, L".webp") ||
        EndsWithNoCase(base, L".ico") || EndsWithNoCase(base, L".woff") ||
        EndsWithNoCase(base, L".woff2") || EndsWithNoCase(base, L".wasm") ||
        EndsWithNoCase(base, L".ts");
    if (status == 206 && is_octet && total_size >= 1000000 &&
        !is_static_asset) {
      Accept(value, "video", referer, ua);
      return;
    }

    const bool is_non_playlist_asset =
        EndsWithNoCase(base, L".js") || EndsWithNoCase(base, L".css") ||
        EndsWithNoCase(base, L".html") || EndsWithNoCase(base, L".htm") ||
        EndsWithNoCase(base, L".woff") || EndsWithNoCase(base, L".woff2") ||
        EndsWithNoCase(base, L".wasm") || EndsWithNoCase(base, L".ts") ||
        EndsWithNoCase(base, L".mp4") || EndsWithNoCase(base, L".webm");
    // Check disguised #EXTM3U playlists (GET only, <= 2 MiB, prefix-only read).
    LPWSTR method_raw = nullptr;
    const bool is_get = SUCCEEDED(request->get_Method(&method_raw)) &&
                        method_raw && _wcsicmp(method_raw, L"GET") == 0;
    CoTaskMemFree(method_raw);
    const bool maybe_playlist_ct =
        type.empty() || is_octet || !_wcsicmp(type.c_str(), L"text/plain") ||
        !_wcsicmp(type.c_str(), L"application/json");
    if (status == 200 && is_get && maybe_playlist_ct &&
        !is_non_playlist_asset &&
        (total_size == 0 || total_size <= 2 * 1024 * 1024)) {
      response->GetContent(
          Callback<ICoreWebView2WebResourceResponseViewGetContentCompletedHandler>(
              [weak = weak_from_this(), value, referer, ua](
                  HRESULT hr, IStream* content) -> HRESULT {
                auto site = weak.lock();
                if (!site || !site->resource.empty() || FAILED(hr) || !content)
                  return S_OK;
                char buf[64]{};
                ULONG read = 0;
                if (SUCCEEDED(content->Read(buf, sizeof(buf), &read)) &&
                    read >= 7 && HasM3uPrefix(buf, read)) {
                  site->Accept(value, "hls", referer, ua);
                }
                return S_OK;
              })
              .Get());
    }
  }

  bool WatchMedia() {
    ComPtr<ICoreWebView2_8> media;
    EventRegistrationToken token{};
    return SUCCEEDED(view.As(&media)) && SUCCEEDED(media->put_IsMuted(TRUE)) &&
           SUCCEEDED(media->add_WebResourceResponseReceived(
               Callback<ICoreWebView2WebResourceResponseReceivedEventHandler>(
                   [weak = weak_from_this()](
                       ICoreWebView2*,
                       ICoreWebView2WebResourceResponseReceivedEventArgs* args) {
                     if (auto site = weak.lock()) site->Observe(args);
                     return S_OK;
                   })
                   .Get(),
               &token));
  }
#ifdef _DEBUG
  bool test_private = false;
  // The opt-in live test only observes playback state, never frame URLs or
  // data.
  std::vector<ComPtr<ICoreWebView2Frame2>> frames;
  int frame_status = 0;

  void SampleFrames() {
    constexpr auto probe =
        LR"JS((()=>{
      const videos=[...document.querySelectorAll('video')].filter(
        v=>v.getBoundingClientRect().width>=240 && v.getBoundingClientRect().height>=120);
      for (const v of videos) {
        if(v.paused && (v.currentSrc||v.src||v.querySelector('source')) && !v.ended && !v._svTried) {
          v._svTried=true; v.muted=true; v.play().catch(()=>{});
        }
        if(!v.paused && v.videoWidth && v.currentTime>0 && v.readyState>=2) {
          const q=v.getVideoPlaybackQuality();
          const n=q.totalVideoFrames-q.droppedVideoFrames;
          if(n<=1) continue;
          if(!v._svFirst) v._svFirst=[performance.now(),v.currentTime,n];
          const [start,time,frames]=v._svFirst;
          if(Number.isFinite(v.duration) && v.duration>=600 &&
             performance.now()-start>=5000 && v.currentTime-time>=5 && n-frames>=50) return 4;
          return 3;
        }
      }
      return videos.some(v=>v.videoWidth && v.readyState>=2)?2:videos.length?1:0;
    })())JS";
    for (const auto& frame : frames) {
      BOOL gone = TRUE;
      if (FAILED(frame->IsDestroyed(&gone)) || gone) continue;
      frame->ExecuteScript(
          probe,
          Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
              [weak = weak_from_this()](HRESULT hr, PCWSTR json) -> HRESULT {
                if (auto site = weak.lock();
                    site && SUCCEEDED(hr) && json && wcslen(json) == 1 &&
                    json[0] >= L'1' && json[0] <= L'4') {
                  const int state = json[0] - L'0';
                  if (state > site->frame_status) site->frame_status = state;
                }
                return S_OK;
              })
              .Get());
    }
  }
#endif
  Reply pending;
  Reply reading;
  ComPtr<ICoreWebView2Controller> controller;
  ComPtr<ICoreWebView2> view;

  ~Site() {
    if (controller) controller->Close();
    if (host) DestroyWindow(host);
    if (pending) pending->Error("cancelled");
    if (reading) reading->Success();
  }

  bool OnEpisode() const {
    LPWSTR current = nullptr;
    bool match = false;
    if (playback && view && SUCCEEDED(view->get_Source(&current)) && current) {
      match = resolving ? Origin(current) == Origin(url) : url == current;
    }
    CoTaskMemFree(current);
    return match;
  }

  void Video(const std::string& script, Reply result) {
    if (reading || !OnEpisode()) return result->Success();
    reading = std::move(result);
    const std::wstring code(script.begin(), script.end());
    auto done = Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
        [weak = weak_from_this()](HRESULT hr, PCWSTR json) -> HRESULT {
          if (auto site = weak.lock()) {
            auto reply = std::move(site->reading);
            if (!reply) return S_OK;
            if (SUCCEEDED(hr) && site->OnEpisode() && json &&
                wcslen(json) < 8192) {
              const int length = static_cast<int>(wcslen(json));
              const int size =
                  WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, json,
                                      length, nullptr, 0, nullptr, nullptr);
              std::string text(size, '\0');
              if (size > 0)
                WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, json, length,
                                    text.data(), size, nullptr, nullptr);
              reply->Success(EncodableValue(text));
            } else {
              reply->Success();
            }
          }
          return S_OK;
        });
    if (FAILED(view->ExecuteScript(code.c_str(), done.Get()))) {
      auto reply = std::move(reading);
      if (reply) reply->Success();
    }
  }

  void Finish(bool success) {
    auto result = std::move(pending);
    if (!result) return;
    if (success)
      result->Success();
    else
      result->Error("unavailable");
  }

  void Clear() {
    ComPtr<ICoreWebView2_13> browser;
    ComPtr<ICoreWebView2Profile> storage;
    ComPtr<ICoreWebView2Profile2> data;
    auto done = Callback<ICoreWebView2ClearBrowsingDataCompletedHandler>(
        [weak = weak_from_this()](HRESULT hr) -> HRESULT {
          if (auto page = weak.lock()) {
            page->controller->Close();
            page->controller.Reset();
            page->view.Reset();
            page->Finish(SUCCEEDED(hr));
          }
          return S_OK;
        });
    if (FAILED(view.As(&browser)) || FAILED(browser->get_Profile(&storage)) ||
        FAILED(storage.As(&data)) ||
        FAILED(data->ClearBrowsingDataAll(done.Get())))
      Finish(false);
  }

  void Ready(ICoreWebView2Controller* control) {
    controller = control;
    if (FAILED(control->put_IsVisible(FALSE)) ||
        FAILED(control->get_CoreWebView2(&view)) || !view)
      return Finish(false);
    if (url.empty()) return Clear();
#ifdef _DEBUG
    if (test_private) {
      ComPtr<ICoreWebView2_8> media;
      if (FAILED(view.As(&media)) || FAILED(media->put_IsMuted(TRUE)))
        return Finish(false);
      EventRegistrationToken token{};
      media->add_FrameCreated(
          Callback<ICoreWebView2FrameCreatedEventHandler>(
              [weak = weak_from_this()](
                  ICoreWebView2*, ICoreWebView2FrameCreatedEventArgs* args) {
                auto site = weak.lock();
                ComPtr<ICoreWebView2Frame> frame;
                ComPtr<ICoreWebView2Frame2> probe;
                if (site && site->frames.size() < 12 &&
                    SUCCEEDED(args->get_Frame(&frame)) && frame &&
                    SUCCEEDED(frame.As(&probe)))
                  site->frames.push_back(probe);
                return S_OK;
              })
              .Get(),
          &token);
    }
#endif
    if (!Configure(view.Get(), Origin(url), L"") ||
        (resolving && !WatchMedia()) ||
        FAILED(controller->put_Bounds(bounds)) ||
        FAILED(view->Navigate(url.c_str())) ||
        FAILED(controller->put_IsVisible(TRUE)))
      return Finish(false);
    Finish(true);
  }

  void Start() {
    if (resolving) {
      // Invisible click-through tool window so Chromium renders active iframes
      // without showing UI or stealing focus.
      host = CreateWindowExW(
          WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED |
              WS_EX_TRANSPARENT,
          L"STATIC", L"", WS_POPUP, 0, 0, bounds.right - bounds.left,
          bounds.bottom - bounds.top, parent, nullptr, GetModuleHandleW(nullptr),
          nullptr);
      if (!host) return Finish(false);
      SetLayeredWindowAttributes(host, 0, 0, LWA_ALPHA);
      ShowWindow(host, SW_SHOWNOACTIVATE);
    }
    PWSTR folder = nullptr;
    if (FAILED(
            SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &folder)))
      return Finish(false);
    std::wstring path = std::wstring(folder) + L"\\StarVeil\\SitePlayer";
    CoTaskMemFree(folder);
    auto created =
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [weak = weak_from_this()](
                HRESULT hr, ICoreWebView2Environment* env) -> HRESULT {
              auto page = weak.lock();
              if (!page) return S_OK;
              ComPtr<ICoreWebView2Environment10> modern;
              ComPtr<ICoreWebView2ControllerOptions> options;
              auto ready = Callback<
                  ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                  [weak, keep = ComPtr<ICoreWebView2Environment>(env)](
                      HRESULT status,
                      ICoreWebView2Controller* control) -> HRESULT {
                    auto active = weak.lock();
                    if (!active) {
                      if (control) control->Close();
                    } else if (FAILED(status) || !control) {
                      active->Finish(false);
                    } else {
                      active->Ready(control);
                    }
                    return S_OK;
                  });
              if (FAILED(hr) || !env ||
                  FAILED(env->QueryInterface(IID_PPV_ARGS(&modern))) ||
                  FAILED(
                      modern->CreateCoreWebView2ControllerOptions(&options)) ||
                  FAILED(options->put_ProfileName(page->profile.c_str())) ||
                  (page->resolving &&
                   FAILED(options->put_IsInPrivateModeEnabled(TRUE))) ||
#ifdef _DEBUG
                  (page->test_private &&
                   FAILED(options->put_IsInPrivateModeEnabled(TRUE))) ||
#endif
                  FAILED(modern->CreateCoreWebView2ControllerWithOptions(
                      page->host ? page->host : page->parent, options.Get(),
                      ready.Get())))
                page->Finish(false);
              return S_OK;
            });
    if (FAILED(CreateCoreWebView2EnvironmentWithOptions(
            nullptr, path.c_str(), nullptr, created.Get())))
      Finish(false);
  }
};
}  // namespace

class SitePlayerHost {
 public:
  SitePlayerHost(HWND parent, flutter::BinaryMessenger* messenger)
      : parent_(parent),
        channel_(messenger, "app.starveil/site_player",
                 &flutter::StandardMethodCodec::GetInstance()) {
    channel_.SetMethodCallHandler([this](const auto& call, Reply reply) {
      auto args = call.arguments() ? std::get_if<EncodableMap>(call.arguments())
                                   : nullptr;
      if (!args) return reply->Error("invalid");
      const auto& method = call.method_name();
      const auto id = Arg<int32_t>(*args, "id");
      bool clear = method == "clear";
      if (!clear && (!id || *id <= 0)) return reply->Error("invalid");
      if (method == "close") {
        if (page_ && page_->id == *id) page_.reset();
        return reply->Success();
      }
      if (clear || method == "open" || method == "resolve") {
        if (page_ && (clear || page_->id == 0) && (page_->id || page_->pending))
          return reply->Error("busy");
        auto profile = Arg<std::string>(*args, "profile");
        if (!profile || profile->size() != 66 || profile->rfind("sv", 0) != 0 ||
            profile->find_first_not_of("0123456789abcdef", 2) !=
                std::string::npos)
          return reply->Error("invalid");
        auto site = std::make_shared<Site>();
        site->parent = parent_;
        // The channel prefix is not part of WebView2's 64-character profile
        // name.
        site->profile.assign(profile->begin() + 2, profile->end());
        if (!clear) {
          const auto url = Arg<std::string>(*args, "url");
          if (!url || url->size() > 8192 ||
              url->find('\0') != std::string::npos ||
              (method == "open" && !Bounds(*args, &site->bounds)))
            return reply->Error("invalid");
          site->url = Utf8ToWide(*url);
          if (Origin(site->url).empty()) return reply->Error("invalid");
          site->id = *id;
          site->resolving = method == "resolve";
          if (site->resolving) site->bounds = {0, 0, 1024, 576};
          const bool* playback = Arg<bool>(*args, "playback");
          site->playback = site->resolving || (playback && *playback);
#ifdef _DEBUG
          const bool* test_private = Arg<bool>(*args, "testPrivate");
          site->test_private = test_private && *test_private;
#endif
        }
        site->pending = std::move(reply);
        page_ = site;
        site->Start();
        return;
      }
      if (!page_ || page_->id != *id) return reply->Error("cancelled");
      if (page_->resolving) {
        if (method != "resource") return reply->Error("invalid");
        if (!page_->OnEpisode() || page_->resource.empty())
          return reply->Success();
        EncodableMap data;
        data[EncodableValue("url")] = EncodableValue(page_->resource);
        data[EncodableValue("format")] = EncodableValue(page_->resource_format);
        if (!page_->resource_referer.empty()) {
          data[EncodableValue("referer")] =
              EncodableValue(page_->resource_referer);
        }
        if (!page_->resource_ua.empty()) {
          data[EncodableValue("userAgent")] =
              EncodableValue(page_->resource_ua);
        }
        return reply->Success(EncodableValue(data));
      }
      if (method == "bounds") {
        if (!Bounds(*args, &page_->bounds)) return reply->Error("invalid");
        if (page_->controller &&
            FAILED(page_->controller->put_Bounds(page_->bounds)))
          return reply->Error("unavailable");
        return reply->Success();
      }
      auto view = page_->view;
      if (!view) return reply->Error("unavailable");
#ifdef _DEBUG
      if (method == "frameStatus" && page_->test_private &&
          page_->OnEpisode()) {
        page_->SampleFrames();
        return reply->Success(EncodableValue(page_->frame_status));
      }
#endif
      if (method == "video") {
        const auto script = Arg<std::string>(*args, "script");
        if (!script || script->size() > 8192) return reply->Error("invalid");
        return page_->Video(*script, std::move(reply));
      }
      if (method == "reload")
        return reply->Success(EncodableValue(SUCCEEDED(view->Reload())));
      if (method == "back") {
        BOOL can = FALSE;
        return reply->Success(
            EncodableValue(SUCCEEDED(view->get_CanGoBack(&can)) && can &&
                           SUCCEEDED(view->GoBack())));
      }
      reply->NotImplemented();
    });
  }

  ~SitePlayerHost() { channel_.SetMethodCallHandler(nullptr); }

 private:
  HWND parent_;
  flutter::MethodChannel<EncodableValue> channel_;
  std::shared_ptr<Site> page_;
};

std::shared_ptr<SitePlayerHost> RegisterSitePlayer(
    HWND window, flutter::BinaryMessenger* messenger) {
  return std::make_shared<SitePlayerHost>(window, messenger);
}
