# StarVeil M1 整体验收记录

2026-12-16 · 0.1.0+1 · Windows x64 / Android ARM64

**结论为有条件通过，适合 Windows 内部试用。跨平台发布验收尚未完成。** Windows 上的片库、规则、下载、同步和播放核心路径已通过本轮测试。Android 已完成调试包检查，尚缺设备运行结果。真实服务兼容性、系统读屏与权限交互仍需单独验收。

## 产物和运行条件

| 产物 | 本轮检查 | 使用限制 |
|---|---|---|
| [Windows x64 验收目录](../build/m1-acceptance/windows-x64/) | 最新 Dart 代码已编译为 Release AOT。两次启动检查均创建 1280 × 720 Flutter 主窗口，窗口响应正常且正常退出 | 运行目录中的 `starveil.exe`，保留同目录 DLL 和 `data`。默认片库目录在本轮受限环境中只读，正常读写使用独立片库验证 |
| [Android ARM64 调试包](../build/m1-acceptance/android/starveil-arm64-debug.apk) | 应用 ID 为 `app.starveil.starveil`，最低 SDK 24，目标 SDK 36。v2、v3 签名验证通过，`zipalign -c -P 16 4` 通过 | 调试签名，仅供 ARM64 测试。没有应用安装、启动、解码或真机续播结果 |

本机 Flutter 3.50.3、Dart 3.14.3、Windows 10.0.26300、Android Build Tools 36.0.0。Flutter SDK 的缓存锁文件不可写，标准 `flutter build` 未能完成。两端均直接用已安装 SDK 编译当前 Dart 代码，复用项目现有原生宿主及插件。Windows 使用 `gen_snapshot` 生成 `data/app.so`。Android 复用已有调试 APK 中的原生组件、DEX 与 Android 资源，更新 Flutter 内核和资源后重新对齐、签名。两个验收产物均放在独立目录，旧版常规构建目录未更新。正式发布前应在可写 SDK 环境重新完整构建并复验。

已核对 APK 中的 Dart 内核、平台原生资产清单、6 个 ARM64 动态库和两端共享的资源清单、完整图标字体、Anime4K 着色器及许可证。Windows Release 启动检查与下述 Debug 原生播放测试分别执行。

| 文件 | SHA-256 |
|---|---|
| `windows-x64/data/app.so` | `1bc90b6abde9a5752073812389ee9ee6a52c3e5c57ba7c169ddfc4859814d1ee` |
| `android/starveil-arm64-debug.apk` | `c870c93a866e53e3a753de6989682b657b7e7adbc86116c6526f45148b2e4f3c` |

## 验证范围

共 **105 项测试通过**。静态分析覆盖 `lib`、`test`、`integration_test`，没有问题。变更的 Dart 文件通过格式检查。使用 SDK 前端编译器与 `flutter_tester` 执行 `test` 目录全部 13 个测试文件，回环网络测试在独立进程运行，避免界面测试的 HTTP 模拟干扰。另在 Windows 原生调试宿主中运行两个集成测试文件。

| 分组 | 数量 | 结果 |
|---|---:|---|
| 业务、界面和启动 | 87 | 通过。涵盖 360 与 1280 宽度、规则调试、资料、追更、备份、同步和隐私 |
| 离线下载与 WebDAV | 11 | 通过。使用本机回环服务，排除测试收尾回调 |
| Windows 播放 | 7 | 通过。包括原有 2 项与新增 5 项，使用实际播放器、SQLite 和本机样片 |

### M1 交付项

| 范围 | 证据与边界 |
|---|---|
| 时间表与追更 | 模拟日历、缓存到期、未首播过滤、缺集补齐、重启与提醒开关均通过。仅应用内提醒 |
| 规则与订阅 | 固定 HTML、JSON、混合模式、字段命中、停用、更新回退、超时和迟到响应通过。媒体 HEAD 响应不等于解码成功 |
| WebDAV 备份 | 回环上传下载、校验失败、恢复差异、事务中断、撤销保护和恢复后原集定位通过。未连接真实 WebDAV 账号 |
| Bangumi 追踪 | 模拟账号验证、分集分页、双向确认、过期预览、无痕隔离及冲突保护通过。未写入真实账号 |
| 本地视频与离线下载 | 目录扫描、按路径去重、暂停续传及 HLS 边界恢复通过。实际下载 MP4 后关闭本机媒体服务，重开片库只剩离线线路，无痕播放后原 08:30 进度保持不变 |

### 对照产品验收脚本

以下为 Windows 及平台无关测试的证据。Android T01 至 T10 均待设备验证。

| 用例 | 已验证 | 尚未覆盖 |
|---|---|---|
| T01 冷启动 | 本地 MP4 实际解码，错误规则不安装，片库打开失败可重试 | 真实文件选择器取消、完全断网冷启动的整条路径 |
| T02 搜索竞争 | 两个来源、连续查询、迟到结果、单源重试、同名不同年份与人工解绑 | 第三方目录实站兼容性 |
| T03 集序 | 乙线缺第 2 集时，甲线失败停在第 2 集，未误跳第 3 集。特别篇隔离另有业务测试 | — |
| T04 换源重启 | 第 3 集从 510000 ms 续播，手选乙线，释放并重新打开同一磁盘片库，首页继续观看保持乙线 | 播放测试在同一进程内重开数据库，未对带进度的应用做冷进程重启 |
| T05 版本保护 | 24 分钟版切到 27 分钟版需确认，试播从头开始，返回原版保留原进度。全部线路失败另测 | 试播返回后立即全线失败的连续组合 |
| T06 历史隔离 | 取消收藏后撤销、离线无痕播放不改原进度、已看条目从头重看、换集后历史分离 | 强制结束进程时的迟到事件 |
| T07 辅助功能 | 全屏、弹幕快捷键、无效字幕下方向键定位与暂停、文件失效时显示重选入口 | 系统读屏、真实权限撤销与重新授权、键盘焦点全流程 |
| T08 纠错与检索 | 待核对关联及撤销、按片名和集号筛选、清空后恢复顺序且未联网 | — |
| T09 同类切集 | 第 3 集选乙线后切第 4 集，在甲乙均可用时沿用乙线，末集无下一集。缺集与跨组另有业务测试 | 从片尾自然完播触发的整条路径 |
| T10 原位恢复 | 全部候选不可用时保留当前集与 08:30，恢复媒体后原位重试成功。同版 HLS 在首条线路 404 后接续 | 播放中途网络长时间中断和过期地址重解析 |

### 样片与观测

样片由 FFmpeg 生成。短片为 H.264、320 × 180、24 fps、12 秒，HLS 由相同内容生成 6 个两秒分片。长片为 H.264、160 × 90、12 fps、24 分钟，每秒一个关键帧。异版为 160 × 90、10 fps、27 分钟。换线用相同长片的两个独立绑定，HLS 故障回退用本机 HTTP 服务。

最后一轮点击「继续观看」到可见暂停按钮约 607 ms。首轮定位、手动换线、重开片库后相对各自目标的暂停位置分别前进 500、333、417 ms。测试在首帧就绪后等待约 350 ms 再暂停，以上包含正常播放时间，均在 2 秒容差内。这是一次调试构建的观测，不能作为首帧 P50、P95 或精确定位偏差。

## 本轮修复与后续验收

- 默认目录不可写时，旧版初始化 SQLite 失败，无法进入应用。本轮增加打开失败提示、重试和启动时写事务检查，不展示本机路径或数据库异常原文。正常启动仍使用原片库。
- Windows 可显式执行 `.\starveil.exe --portable`，使用可执行文件旁的 `portable` 独立目录。适合在可写的验收目录测试。它不会迁移或合并原有数据，后续使用同一片库需继续带此参数。
- 本机 ADB 服务创建配置目录时被拒绝，Windows 已连接设备列表未发现 Android 调试设备，当前 Android SDK 也没有模拟器及系统镜像。Android 包仍需在 ARM64 设备上安装并逐项执行 T01 至 T10。
- 真实账号、来源、公开发布许可、设备读屏、分平台冷启动和热启动性能分位数尚未验证。后续复验按[产品发布判断](prd.md)记录设备、复现步骤和失败截图。

## 复现 Windows 扩展测试

在可正常运行 Flutter 命令的工程根目录中执行。原有两个播放用例按 [README](../README.md#Windows-播放集成测试) 的样片步骤运行。以下脚本只使用新建测试目录及自制视频。

```powershell
$run = New-Item -ItemType Directory -Path "build/acceptance-$([guid]::NewGuid().ToString('N'))"
$sample = Join-Path $run.FullName "seek-24min.mp4"
$other = Join-Path $run.FullName "alternate-27min.mp4"
ffmpeg -nostdin -v error -f lavfi -i "testsrc2=size=160x90:rate=12:duration=1440" -c:v libx264 -crf 36 -g 12 -keyint_min 12 -sc_threshold 0 -pix_fmt yuv420p -movflags +faststart "$sample"
ffmpeg -nostdin -v error -f lavfi -i "color=c=navy:size=160x90:rate=10:duration=1620" -c:v libx264 -preset ultrafast -crf 40 -g 10 -pix_fmt yuv420p -movflags +faststart "$other"
flutter test --no-pub -d windows "--dart-define=M1_SAMPLE=$sample" "--dart-define=M1_ALTERNATE=$other" -r expanded "integration_test/m1_playback_test.dart"
```
