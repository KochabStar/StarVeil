# StarVeil

基于 Flutter 与 libmpv 的跨平台影视与番剧播放器（支持 Windows 与 Android）。无需登录即可使用本地视频、片库管理与 Bangumi 公开资料，默认不内置任何视频站点或演示片目。

## 核心特性

- **多源规则与一键订阅**：兼容 StarVeil JSON v1、XPath、CSS 与 JSON API 规则，支持规则仓库订阅与一键导入。
- **桌面与移动双端播放器**：基于 `media_kit`（libmpv），支持在线缓冲与断线重连、进度条悬停时间预览、Windows 窗口置顶、防误触锁屏、跨集记忆倍速/音量及丰富快捷键。
- **多引擎 GPU 超分辨率**：内置 MIT 协议着色器，涵盖 **Anime4K**（动漫）、**ArtCNN**（动漫高精度）、**AMD FSR / CAS**（真人影视与通用锐化）。
- **片库与追更管理**：收藏分类（在看 / 想看 / 看过）、追更提醒、观看历史检索、本地视频导入与离线缓存。
- **弹幕与同步备份**：支持规则弹幕、本地 JSON/XML、弹弹play 匹配，以及 Bangumi 进度同步、WebDAV 备份恢复与无痕模式。
- **现代 Material 3 界面**：自适应桌面侧栏 / 移动底栏、Windows 无边框标题栏、多套主题配色与 OLED 纯黑模式。

## 下载与使用

前往 [Releases](https://github.com/KochabStar/StarVeil/releases) 下载对应平台安装包：

- **Windows (x64)**：下载 `StarVeil-v*-windows-x64.zip`，解压后运行 `starveil.exe`（加 `--portable` 参数可启用便携数据目录）。
- **Android**：现代手机推荐下载 `arm64-v8a.apk`，不确定设备架构可下载 `universal.apk`。

### 添加播放来源

1. 打开「我的 → 规则设置」。
2. 选择「导入规则文件」导入本地 JSON，或选择「添加订阅或仓库」填入公开规则索引地址后一键导入。
3. 也可以直接点击首页「打开文件」播放本地视频。

## 常用播放快捷键

| 快捷键 | 功能 | 快捷键 | 功能 |
| --- | --- | --- | --- |
| `空格` | 播放 / 暂停 | `← / →` | 快退 / 快进 |
| `↑ / ↓` | 音量加 / 减 | `M` | 静音 / 取消静音 |
| `[ / ]` | 减速 / 加速 | `\` / `Backspace` | 恢复 1.0× 倍速 |
| `P / N` | 上一集 / 下一集 | `C` | 切换画面比例 |
| `D` | 显示 / 隐藏弹幕 | `S` | 视频截图 |
| `L` | 锁定 / 解锁屏幕 | `F` / `F11` | 切换全屏 |

## 从源码构建

环境要求：Flutter 3.50+（Dart 3.14+）；Windows 构建需 Visual Studio（C++ 桌面开发）与网络访问（首次构建自动下载 WebView2 SDK），Android 构建需 JDK 21 与 Android SDK。

```bash
flutter pub get
flutter run -d windows
flutter build windows --release
flutter build apk --release --target-platform android-arm64
```

运行静态检查与测试：

```bash
flutter analyze --no-pub
flutter test --no-pub
```

## 更多文档

- [规则编写与订阅指南](docs/rules.md)
- [产品与架构说明](docs/architecture.md) · [界面规范](docs/ux.md)

> 本项目仅提供播放器与规则解析引擎，不提供或托管任何受版权保护的媒体内容。
