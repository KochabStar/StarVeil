#pragma once

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <memory>
#include <optional>

class WindowChrome;
std::shared_ptr<WindowChrome> RegisterWindowChrome(
    HWND window, HWND content, flutter::BinaryMessenger* messenger);
std::optional<LRESULT> HandleChromeMessage(WindowChrome* chrome, HWND window,
                                           UINT message, WPARAM wparam,
                                           LPARAM lparam);
