#pragma once

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <memory>

class SitePlayerHost;
std::shared_ptr<SitePlayerHost> RegisterSitePlayer(
    HWND window, flutter::BinaryMessenger* messenger);
