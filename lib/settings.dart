import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:material_ui/material_ui.dart';

import 'backup_ui.dart';
import 'bangumi_sync_ui.dart';
import 'comment_panel.dart';
import 'danmaku.dart';
import 'enhancement.dart';
import 'library.dart';
import 'placeholder_card.dart';
import 'playback_options.dart';
import 'subscriptions.dart';
import 'theme.dart';
import 'window_frame.dart';

enum SettingsSection {
  player('播放设置', '解码、超分辨率与播放行为', Icons.display_settings_rounded),
  comments('弹幕设置', '显示效果与屏蔽词', Icons.subtitles_rounded),
  controls('操作设置', '触控手势、快进时长与播放快捷键', Icons.keyboard_rounded),
  sources('规则管理', '导入、编辑和检测影视与番剧来源', Icons.extension_rounded),
  downloads('下载设置', '离线任务与弹幕缓存', Icons.downloading_rounded),
  display('外观设置', '主题、启动页面与海报大小', Icons.palette_rounded),
  storage('存储管理', '图片缓存与离线内容', Icons.cleaning_services_rounded),
  sync('同步设置', 'Bangumi 与 WebDAV', Icons.cloud_rounded),
  about('关于', '版本与开源信息', Icons.info_outline_rounded);

  const SettingsSection(this.label, this.description, this.icon);
  final String label, description;
  final IconData icon;
}

const _groups = {
  '播放': [
    SettingsSection.player,
    SettingsSection.comments,
    SettingsSection.controls,
  ],
  '资源': [SettingsSection.sources, SettingsSection.downloads],
  '应用': [SettingsSection.display, SettingsSection.sync],
  '其他': [SettingsSection.storage, SettingsSection.about],
};

class SettingsPage extends StatefulWidget {
  const SettingsPage(
    this.lib, {
    super.key,
    required this.onImport,
    required this.onDownloads,
    this.initial,
  });
  final Library lib;
  final ValueChanged<BuildContext> onImport, onDownloads;
  final SettingsSection? initial;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Library get lib => widget.lib;
  late SettingsSection? selected = widget.initial;
  bool upscale = false;

  void select(SettingsSection? category) => setState(() {
    selected = category;
    upscale = false;
  });

  void back() => select(upscale ? SettingsSection.player : null);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth > 600;
      final category = selected ?? (wide ? SettingsSection.player : null);
      final nested =
          upscale || (!wide && selected != null && selected != widget.initial);
      final title = upscale ? '超分辨率' : category?.label ?? '设置';
      return PopScope(
        canPop: !nested,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) back();
        },
        child: Scaffold(
          appBar: windowBar(
            title: Text(wide ? '设置' : title),
            leading: wide
                ? BackButton(onPressed: () => Navigator.pop(context))
                : nested
                ? BackButton(onPressed: back)
                : null,
          ),
          body: SafeArea(
            top: false,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (wide) SizedBox(width: 280, child: menu(category)),
                Expanded(
                  key: const ValueKey('settings-content'),
                  child: category == null
                      ? menu(null)
                      : Column(
                          children: [
                            if (wide)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  4,
                                  20,
                                  4,
                                ),
                                child: Row(
                                  children: [
                                    if (upscale)
                                      BackButton(onPressed: back)
                                    else
                                      const SizedBox(width: 16),
                                    Expanded(
                                      child: Text(
                                        title,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            Expanded(
                              child: ListenableBuilder(
                                listenable: lib,
                                builder: (context, _) => SingleChildScrollView(
                                  key: PageStorageKey(
                                    upscale ? 'upscale' : category.name,
                                  ),
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    0,
                                    16,
                                    32,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: detail(context, category),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget menu(SettingsSection? current) {
    final wide = current != null;
    return SingleChildScrollView(
      key: PageStorageKey(wide ? 'settings-rail' : 'settings-index'),
      primary: !wide,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final group in _groups.entries)
            _Group(group.key, [
              for (final item in group.value)
                ListTile(
                  shape: wide ? const StadiumBorder() : null,
                  selected: item == current,
                  selectedTileColor: context.softMint,
                  selectedColor: Theme.of(context)
                      .colorScheme
                      .onSecondaryContainer,
                  leading: wide
                      ? Icon(item.icon)
                      : CircleAvatar(
                          radius: 18,
                          backgroundColor: context.softMint,
                          child: Icon(
                            item.icon,
                            size: 19,
                            color: Theme.of(context)
                                .colorScheme
                                .onSecondaryContainer,
                          ),
                        ),
                  title: Text(item.label),
                  subtitle: wide ? null : Text(item.description),
                  trailing: wide
                      ? null
                      : const Icon(Icons.chevron_right_rounded),
                  onTap: () => select(item),
                ),
            ], rail: wide),
        ],
      ),
    );
  }

  List<Widget> detail(BuildContext context, SettingsSection category) {
    if (upscale) {
      return [
        _Group('超分辨率档位', [
          UpscaleChoices(
            lib.upscale,
            lib.setUpscale,
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
        ]),
        _Note('选择后自动保存，下次打开视频时生效。${UpscaleChoices.hint}'),
      ];
    }
    final options = lib.defaults;
    return switch (category) {
      SettingsSection.player => [
        _Group('解码与渲染', [
          SwitchListTile(
            secondary: const Icon(Icons.memory_rounded),
            title: const Text('硬件解码'),
            subtitle: Text(lib.hardwareDecode ? '自动选择可用的解码器' : '使用软件解码，可能增加耗电'),
            value: lib.hardwareDecode,
            onChanged: lib.setHardwareDecode,
          ),
          _Link(
            Icons.auto_awesome_rounded,
            '超分辨率',
            lib.upscale.displayTitle,
            () => setState(() {
              selected = SettingsSection.player;
              upscale = true;
            }),
          ),
        ]),
        _Group('播放行为', [
          SwitchListTile(
            secondary: const Icon(Icons.headphones_rounded),
            title: const Text('后台听音'),
            subtitle: const Text('切到后台后继续播放声音'),
            value: lib.backgroundAudio,
            onChanged: lib.setBackgroundAudio,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.headset_off_rounded),
            title: const Text('耳机断开自动暂停'),
            subtitle: const Text('Android 拔出耳机或断开蓝牙音频时暂停播放'),
            value: lib.pauseOnHeadphoneDisconnect,
            onChanged: lib.setPauseOnHeadphoneDisconnect,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.playlist_play_rounded),
            title: const Text('自动连播'),
            subtitle: const Text('播完后播放同组下一集'),
            value: options.autoplay,
            onChanged: (v) =>
                lib.setDefaults(options.withBehavior(autoplay: v)),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.downloading_rounded),
            title: const Text('预加载下一集'),
            subtitle: const Text('片尾前 30 秒开始准备，可能消耗流量'),
            value: options.preload,
            onChanged: (v) => lib.setDefaults(options.withBehavior(preload: v)),
          ),
          _Link(
            Icons.skip_next_rounded,
            '跳过片头片尾',
            '片头 ${options.intro} 秒 · 片尾 ${options.outro} 秒',
            () async {
              final next = await editPlayback(context, options, defaults: true);
              if (mounted && next != null) lib.setDefaults(next);
            },
          ),
          if (defaultTargetPlatform == TargetPlatform.windows)
            ListTile(
              leading: const Icon(Icons.open_in_new_rounded),
              title: const Text('外部播放器程序'),
              subtitle: Text(
                lib.externalPlayerPath.isEmpty
                    ? '默认使用系统关联程序，可指定 mpv / PotPlayer'
                    : lib.externalPlayerPath,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: lib.externalPlayerPath.isNotEmpty
                  ? IconButton(
                      tooltip: '清除外部播放器路径',
                      onPressed: () => lib.setExternalPlayerPath(''),
                      icon: const Icon(Icons.close_rounded),
                    )
                  : const Icon(Icons.chevron_right_rounded),
              onTap: pickExternalPlayer,
            ),
        ]),
        const _Note('已单独设置的季度沿用原设置。'),
        _Group('隐私', [
          SwitchListTile(
            secondary: const Icon(Icons.visibility_off_rounded),
            title: const Text('无痕观看'),
            subtitle: const Text('断开 Bangumi，不记录进度和线路。主动收藏和追更仍会保存。'),
            value: lib.private,
            onChanged: lib.privacy,
          ),
        ]),
        _Group('重置', [
          ListTile(
            leading: const Icon(Icons.restore_rounded),
            title: const Text('恢复默认播放设置'),
            onTap: resetPlayback,
          ),
        ]),
      ],
      SettingsSection.comments => [
        if (lib.private)
          const _Note('无痕观看期间不保存弹幕偏好。')
        else
          _CommentDefaults(lib),
        const _Note('在播放器的「弹幕设置」中为当前集添加来源或调整时间偏移。'),
      ],
      SettingsSection.controls => [
        _Group('方向键与双击快进、快退', [
          RadioGroup<int>(
            groupValue: lib.seekSeconds,
            onChanged: (v) {
              if (v != null) lib.setSeekSeconds(v);
            },
            child: Column(
              children: [
                for (final seconds in Library.seekChoices)
                  RadioListTile<int>(value: seconds, title: Text('$seconds 秒')),
              ],
            ),
          ),
        ]),
        _Group('播放手势', [
          ListTile(
            title: const Text('长按倍速'),
            subtitle: const Text('当前倍速达到所选档位时，长按使用 3.0×'),
            trailing: DropdownButton<double>(
              value: lib.longPressRate,
              items: [
                for (final rate in longPressRates)
                  DropdownMenuItem(
                    value: rate,
                    child: Text(formatPlaybackRate(rate)),
                  ),
              ],
              onChanged: (rate) {
                if (rate != null) lib.setLongPressRate(rate);
              },
            ),
          ),
          SwitchListTile(
            title: const Text('长按与切档振动反馈'),
            value: lib.longPressHaptic,
            onChanged: lib.setLongPressHaptic,
          ),
          RadioGroup<DoubleTapMode>(
            groupValue: lib.doubleTapMode,
            onChanged: (mode) {
              if (mode != null) lib.setDoubleTapMode(mode);
            },
            child: const Column(
              children: [
                RadioListTile(
                  value: DoubleTapMode.playPauseAndSeek,
                  title: Text('分区双击'),
                  subtitle: Text('左侧快退 · 中间播放或暂停 · 右侧快进'),
                ),
                RadioListTile(
                  value: DoubleTapMode.fullscreen,
                  title: Text('双击切换全屏'),
                ),
              ],
            ),
          ),
        ]),
        if (lib.private) const _Note('无痕观看期间，播放手势的更改仅在本次运行中生效。'),
        const _Group('触控手势说明', [
          ListTile(title: Text('左右滑动画面'), subtitle: Text('拖动进度，上滑取消，滑回继续')),
          ListTile(title: Text('左侧上下滑动'), trailing: Text('调节屏幕亮度')),
          ListTile(title: Text('右侧上下滑动'), trailing: Text('调节播放音量')),
          ListTile(
            title: Text('长按画面临时倍速'),
            subtitle: Text('左右滑切档，下滑锁定，点击顶部倍速提示恢复'),
          ),
          ListTile(title: Text('双指捏合或拖动'), subtitle: Text('缩放或平移，点击「还原画面」复位')),
          ListTile(
            title: Text('分区双击时连续快进或快退'),
            subtitle: Text('1 秒内同向连击累加跳转时长'),
          ),
          ListTile(title: Text('单击弹幕'), trailing: Text('复制 / 屏蔽')),
        ]),
        if (defaultTargetPlatform != TargetPlatform.android)
          const _Group('播放快捷键', [
            ListTile(title: Text('播放或暂停'), trailing: Text('空格')),
            ListTile(title: Text('快退 / 快进'), trailing: Text('← / →')),
            ListTile(title: Text('临时倍速'), trailing: Text('长按 →')),
            ListTile(title: Text('调节音量'), trailing: Text('↑ / ↓')),
            ListTile(title: Text('静音 / 取消静音'), trailing: Text('M')),
            ListTile(title: Text('减慢 / 加快倍速'), trailing: Text('[ / ]')),
            ListTile(
              title: Text('恢复 1.0× 倍速'),
              trailing: Text('\\ / Backspace'),
            ),
            ListTile(title: Text('上一集 / 下一集'), trailing: Text('P / N')),
            ListTile(title: Text('切换画面比例'), trailing: Text('C')),
            ListTile(title: Text('顺时针旋转 90°'), trailing: Text('R')),
            ListTile(title: Text('水平镜像'), trailing: Text('H')),
            ListTile(title: Text('上一帧 / 下一帧'), trailing: Text(', / .')),
            ListTile(title: Text('设置循环起点 / 终点'), trailing: Text('A / B')),
            ListTile(title: Text('清除 A-B 循环'), trailing: Text('X')),
            ListTile(title: Text('锁定 / 解锁屏幕'), trailing: Text('L')),
            ListTile(title: Text('视频截图'), trailing: Text('S')),
            ListTile(title: Text('切换全屏'), trailing: Text('F / F11')),
            ListTile(title: Text('显示或隐藏弹幕'), trailing: Text('D')),
            ListTile(title: Text('显示或隐藏极客统计'), trailing: Text('Tab')),
          ]),
      ],
      SettingsSection.sources => [
        _Group('影视与番剧来源', [
          _Link(
            Icons.file_open_outlined,
            '导入规则文件',
            '选择本机 JSON 文件',
            () => widget.onImport(context),
          ),
          SourceManager(lib),
        ]),
      ],
      SettingsSection.downloads => [
        _Group('离线缓存', [
          SwitchListTile(
            secondary: const Icon(Icons.subtitles_rounded),
            title: const Text('缓存规则弹幕'),
            subtitle: const Text('仅影响新建任务，保留已下载的弹幕'),
            value: lib.cacheComments,
            onChanged: lib.setCacheComments,
          ),
          if (lib.downloads.available)
            _Link(
              Icons.download_done_rounded,
              '离线下载',
              '查看、暂停或继续下载任务',
              () => widget.onDownloads(context),
            ),
        ]),
      ],
      SettingsSection.storage => [
        _Group('本机空间', [
          ListTile(
            leading: const Icon(Icons.image_outlined),
            title: const Text('图片内存缓存'),
            subtitle: Text(
              '${(PaintingBinding.instance.imageCache.currentSizeBytes / 1048576).toStringAsFixed(1)} MB',
            ),
            trailing: TextButton(
              onPressed: () =>
                  setState(() => PaintingBinding.instance.imageCache.clear()),
              child: const Text('释放'),
            ),
          ),
          if (lib.downloads.available)
            ListenableBuilder(
              listenable: lib.downloads,
              builder: (context, _) => _Link(
                Icons.download_rounded,
                '离线下载',
                '已下载 ${(lib.downloads.tasks.values.fold<int>(0, (sum, t) => sum + t.received) / 1048576).toStringAsFixed(1)} MB · 管理离线内容',
                () => widget.onDownloads(context),
              ),
            ),
        ]),
        const _Note('释放图片缓存不影响正在显示的封面、观看历史或离线文件。'),
      ],
      SettingsSection.display => [
        _Group('主题', [
          ValueListenableBuilder<bool>(
            valueListenable: lib.dark,
            builder: (context, value, _) => SwitchListTile(
              secondary: const Icon(Icons.dark_mode_rounded),
              title: const Text('深色模式'),
              subtitle: const Text('关闭后使用浅色主题'),
              value: value,
              onChanged: lib.setDark,
            ),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: lib.dark,
            builder: (context, isDark, _) => SwitchListTile(
              secondary: const Icon(Icons.contrast_rounded),
              title: const Text('OLED 纯黑模式'),
              subtitle: const Text('深色模式下将背景与侧栏设为纯黑'),
              value: lib.oledDark,
              onChanged: isDark ? lib.setOledDark : null,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '主题配色',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final accent in ThemeAccent.values)
                      ChoiceChip(
                        avatar: Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: accent.seed,
                            shape: BoxShape.circle,
                          ),
                        ),
                        label: Text(accent.label),
                        selected: lib.themeAccent == accent,
                        onSelected: (_) => lib.setThemeAccent(accent),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ]),
        _Group('启动页面', [
          RadioGroup<int>(
            groupValue: lib.startTab,
            onChanged: (v) {
              if (v != null) lib.setStartTab(v);
            },
            child: Column(
              children: [
                for (final (i, label) in Library.tabLabels.indexed)
                  RadioListTile<int>(value: i, title: Text(label)),
              ],
            ),
          ),
        ]),
        _Group('展示', [
          SwitchListTile(
            secondary: const Icon(Icons.grid_view_rounded),
            title: const Text('大海报'),
            subtitle: const Text('首页、搜索与片库减少每行显示的作品数'),
            value: lib.largePosters,
            onChanged: lib.setLargePosters,
          ),
          if (defaultTargetPlatform == TargetPlatform.windows)
            SwitchListTile(
              secondary: const Icon(Icons.web_asset_rounded),
              title: const Text('显示最小化与最大化按钮'),
              subtitle: const Text('关闭时仅保留右上角关闭按钮，双击顶部栏可切换最大化'),
              value: lib.showWindowControls,
              onChanged: lib.setShowWindowControls,
            ),
        ]),
        _Group('封面占位与加载卡片', [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '无封面或图片加载期间显示的卡片样式，切换后立即生效。',
                  style: TextStyle(fontSize: 13, color: context.muted),
                ),
                const SizedBox(height: 12),
                _PlaceholderStylePicker(
                  selected: lib.placeholderStyle,
                  customImagePath: lib.customPlaceholderPath,
                  onSelect: (style) async {
                    if (style == PosterPlaceholderStyle.custom &&
                        lib.customPlaceholderPath.isEmpty) {
                      await pickCustomPlaceholder();
                      return;
                    }
                    lib.setPlaceholderStyle(style);
                  },
                ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.image_outlined),
            title: const Text('选择自定义占位图片'),
            subtitle: Text(
              lib.customPlaceholderPath.isEmpty
                  ? '支持 PNG / JPG / WebP 本地图片'
                  : lib.customPlaceholderPath,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: lib.customPlaceholderPath.isNotEmpty
                ? IconButton(
                    tooltip: '清除自定义图片',
                    onPressed: () {
                      lib.setCustomPlaceholderPath('');
                      if (lib.placeholderStyle ==
                          PosterPlaceholderStyle.custom) {
                        lib.setPlaceholderStyle(
                          PosterPlaceholderStyle.skeleton,
                        );
                      }
                    },
                    icon: const Icon(Icons.close_rounded),
                  )
                : const Icon(Icons.chevron_right_rounded),
            onTap: pickCustomPlaceholder,
          ),
        ]),
      ],
      SettingsSection.sync => [
        _Group('追番与进度', [
          _Link(
            Icons.account_circle_outlined,
            'Bangumi 账号与同步',
            lib.private
                ? '无痕观看期间暂停同步'
                : lib.account == null
                ? '同步收藏和已看集'
                : '已连接 @${lib.account!.username}',
            () => open(BangumiSyncPage(lib)),
          ),
          _Link(
            Icons.cloud_outlined,
            'WebDAV 备份与恢复',
            '手动上传、预览恢复或撤销上次恢复',
            () => open(BackupPage(lib)),
          ),
        ]),
      ],
      SettingsSection.about => [
        _Group('应用信息', [
          ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.asset(
                'assets/icon/app_icon.png',
                width: 36,
                height: 36,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.auto_awesome_rounded),
              ),
            ),
            title: const Text('StarVeil'),
            subtitle: const Text(
              '${String.fromEnvironment('APP_VERSION', defaultValue: '0.0.3+3')} · 影视与番剧播放器',
            ),
          ),
          _Link(
            Icons.description_outlined,
            '开源许可',
            'Flutter、Anime4K、ArtCNN、AMD FSR 与第三方组件',
            () => showLicensePage(
              context: context,
              applicationName: 'StarVeil',
              applicationVersion: const String.fromEnvironment(
                'APP_VERSION',
                defaultValue: '0.0.3+3',
              ),
            ),
          ),
        ]),
      ],
    };
  }

  void open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> pickExternalPlayer() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '可执行程序', extensions: ['exe']),
      ],
    );
    if (!mounted || file == null || file.path.isEmpty) return;
    lib.setExternalPlayerPath(file.path);
  }

  Future<void> pickCustomPlaceholder() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '图片文件', extensions: ['png', 'jpg', 'jpeg', 'webp']),
      ],
    );
    if (!mounted || file == null || file.path.isEmpty) return;
    lib.setCustomPlaceholderPath(file.path);
    lib.setPlaceholderStyle(PosterPlaceholderStyle.custom);
  }

  Future<void> resetPlayback() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('恢复默认播放设置？'),
        content: const Text(
          '恢复自动硬件解码和耳机断开自动暂停，关闭后台听音、超分、跳过片头片尾、连播和预加载。'
          '保留单季设置、无痕状态与观看记录。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    lib.setHardwareDecode(true);
    lib.setBackgroundAudio(false);
    lib.setPauseOnHeadphoneDisconnect(true);
    lib.setUpscale(UpscaleMode.off);
    lib.setDefaults(const PlaybackOptions());
  }
}

class _CommentDefaults extends StatefulWidget {
  const _CommentDefaults(this.lib);
  final Library lib;
  @override
  State<_CommentDefaults> createState() => _CommentDefaultsState();
}

class _CommentDefaultsState extends State<_CommentDefaults> {
  late final draft = CommentStyle.fromJson(widget.lib.commentStyle.data);
  @override
  Widget build(BuildContext context) => _Group('样式与过滤', [
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          CommentStyleEditor(draft),
          FilledButton(
            onPressed: () {
              widget.lib.saveCommentStyle(CommentStyle.fromJson(draft.data));
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('弹幕设置已保存')));
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  ]);
}

class _Link extends StatelessWidget {
  const _Link(this.icon, this.title, this.subtitle, this.onTap);
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(subtitle),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: onTap,
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: context.muted),
    ),
  );
}

class _Group extends StatelessWidget {
  const _Group(this.title, this.children, {this.rail = false});
  final String title;
  final List<Widget> children;
  final bool rail;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Semantics(
          header: true,
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(color: context.mint, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      for (final (i, child) in children.indexed) ...[
        if (i > 0) const SizedBox(height: 2),
        Material(
          color: rail ? Colors.transparent : context.panel,
          borderRadius: rail
              ? BorderRadius.circular(28)
              : BorderRadius.vertical(
                  top: Radius.circular(i == 0 ? 20 : 5),
                  bottom: Radius.circular(i == children.length - 1 ? 20 : 5),
                ),
          clipBehavior: Clip.antiAlias,
          child: ListTileTheme(
            iconColor: rail ? context.muted : context.mint,
            child: child,
          ),
        ),
      ],
    ],
  );
}

class _PlaceholderStylePicker extends StatelessWidget {
  const _PlaceholderStylePicker({
    required this.selected,
    required this.customImagePath,
    required this.onSelect,
  });

  final PosterPlaceholderStyle selected;
  final String customImagePath;
  final ValueChanged<PosterPlaceholderStyle> onSelect;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 12,
    children: [
      for (final style in PosterPlaceholderStyle.values)
        _PlaceholderPreviewTile(
          style: style,
          selected: style == selected,
          customImagePath: customImagePath,
          onTap: () => onSelect(style),
        ),
    ],
  );
}

class _PlaceholderPreviewTile extends StatelessWidget {
  const _PlaceholderPreviewTile({
    required this.style,
    required this.selected,
    required this.customImagePath,
    required this.onTap,
  });

  final PosterPlaceholderStyle style;
  final bool selected;
  final String customImagePath;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 96,
    child: Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: selected
                        ? context.mint
                        : context.palette.outlineVariant.withValues(alpha: .35),
                    width: selected ? 2.2 : 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: AspectRatio(
                  aspectRatio: .72,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      PosterPlaceholder(
                        variant: style.index + 2,
                        portrait: true,
                        title: '星幕',
                        style: style,
                        customImagePath: customImagePath,
                      ),
                      if (selected)
                        Positioned(
                          top: 6,
                          right: 6,
                          child: Container(
                            width: 20,
                            height: 20,
                            decoration: BoxDecoration(
                              color: context.mint,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.check_rounded,
                              size: 14,
                              color: context.palette.onPrimary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                style.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? context.mint : null,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
