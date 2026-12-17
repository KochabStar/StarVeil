#ifndef RUNNER_VIDEO_PAGE_H_
#define RUNNER_VIDEO_PAGE_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <memory>

class VideoPageHost;
std::shared_ptr<VideoPageHost> RegisterVideoPage(
    HWND window, flutter::BinaryMessenger* messenger);

#endif  // RUNNER_VIDEO_PAGE_H_
