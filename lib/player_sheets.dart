import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'catalog.dart' show clock;
import 'dlna.dart';
import 'playback_options.dart';
import 'player_mpv.dart';
import 'player_system.dart';
import 'subtitle_online.dart';
import 'syncplay.dart';

/// 仅随播放页存活，不参与设备设置或备份。
class ViewingSettings {
  SubtitleStyle subtitle = const SubtitleStyle();
  VideoColor color = const VideoColor();
  double delay = 0;
  AudioEnhanceMode mode = AudioEnhanceMode.off;
  String apiKey = '';

  Future<bool> restore(Player player) async {
    // 新媒体的字幕 ID 可能指向另一条轨道。
    if (subtitle.secondarySid != 'no') {
      subtitle = subtitle.copyWith(secondarySid: 'no');
    }
    final applied = await Future.wait([
      if (subtitle != const SubtitleStyle())
        applySubtitleStyle(player, subtitle),
      if (color != const VideoColor()) applyVideoColor(player, color),
      if (delay != 0) setAudioDelay(player, delay),
      if (mode != AudioEnhanceMode.off) _restoreAudio(player),
    ]);
    return applied.every((ok) => ok);
  }

  Future<bool> _restoreAudio(Player player) async {
    final requested = mode;
    final ok = await setAudioEnhance(player, requested);
    if (!ok && mode == requested) mode = AudioEnhanceMode.off;
    return ok;
  }
}

class ViewingPanel extends StatefulWidget {
  const ViewingPanel({
    super.key,
    required this.player,
    required this.settings,
    required this.volume,
    required this.volumeMax,
    required this.onVolume,
    required this.onSubtitle,
    required this.query,
  });
  final Player player;
  final ViewingSettings settings;
  final double volume, volumeMax;
  final ValueChanged<double> onVolume;
  final Future<bool> Function(SubtitleTrack) onSubtitle;
  final String query;

  @override
  State<ViewingPanel> createState() => _ViewingPanelState();
}

class _ViewingPanelState extends State<ViewingPanel> {
  ViewingSettings get settings => widget.settings;
  Player get player => widget.player;
  late double volume = widget.volume;
  String? message;
  bool applying = false;
  String primary = '';

  @override
  void initState() {
    super.initState();
    _readPrimary();
  }

  Future<void> _readPrimary() async {
    final id = await readMpvProperty(player, 'sid');
    if (!mounted) return;
    setState(() {
      primary = id == null || id.isEmpty ? player.state.track.subtitle.id : id;
    });
  }

  Future<void> _apply(Future<bool> result) async {
    setState(() => message = null);
    if (!await result && mounted) setState(() => message = '当前设备不支持此设置');
  }

  void _subtitle(SubtitleStyle style) {
    settings.subtitle = style;
    _apply(applySubtitleStyle(player, style));
  }

  void _color(VideoColor color) {
    settings.color = color;
    _apply(applyVideoColor(player, color));
  }

  Future<void> _audio(AudioEnhanceMode mode) async {
    setState(() => applying = true);
    final ok = await setAudioEnhance(player, mode);
    if (!mounted) return;
    setState(() {
      applying = false;
      settings.mode = ok ? mode : AudioEnhanceMode.off;
      message = ok ? null : '音频滤镜不可用，已保留原声播放';
    });
  }

  Future<void> _online() async {
    final result = await showDialog<_Downloaded>(
      context: context,
      builder: (_) => _OnlineDialog(settings: settings, query: widget.query),
    );
    if (!mounted || result == null) return;
    final sub = result.subtitle;
    final file = File(result.path).uri.toString();
    bool ok;
    if (result.secondary) {
      final id = await addSecondarySubtitle(player, file, sub.language);
      if (!mounted) return;
      ok = id != null;
      if (id != null) {
        settings.subtitle = settings.subtitle.copyWith(secondarySid: id);
      }
    } else {
      ok = await widget.onSubtitle(
        SubtitleTrack.uri(file, title: sub.name, language: sub.language),
      );
    }
    if (!mounted) return;
    setState(
      () => message = ok ? '已加载${result.secondary ? '副' : '主'}字幕' : '字幕加载失败',
    );
    await _readPrimary();
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    int steps,
    ValueChanged<double> change,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label),
      Slider(
        value: value,
        min: min,
        max: max,
        divisions: steps,
        onChanged: change,
      ),
    ],
  );

  Widget _page(List<Widget> children) =>
      ListView(padding: const EdgeInsets.all(18), children: children);

  Widget _subtitles() {
    final s = settings.subtitle;
    return _page([
      OutlinedButton.icon(
        onPressed: _online,
        icon: const Icon(Icons.cloud_download_outlined),
        label: const Text('在线字幕 · OpenSubtitles'),
      ),
      const SizedBox(height: 12),
      _slider(
        '字幕延迟 · ${s.delaySec.toStringAsFixed(1)} 秒',
        s.delaySec,
        -10,
        10,
        40,
        (v) => _subtitle(s.copyWith(delaySec: (v * 2).round() / 2)),
      ),
      _slider(
        '字号 · ${(s.scale * 100).round()}%',
        s.scale,
        .6,
        2,
        14,
        (v) => _subtitle(s.copyWith(scale: v)),
      ),
      _slider(
        '垂直位置 · ${s.pos.round()}%',
        s.pos,
        0,
        100,
        100,
        (v) => _subtitle(s.copyWith(pos: v)),
      ),
      _slider(
        '描边 · ${s.borderSize.toStringAsFixed(1)}',
        s.borderSize,
        0,
        6,
        12,
        (v) => _subtitle(s.copyWith(borderSize: v)),
      ),
      const Text('字幕颜色'),
      Wrap(
        spacing: 8,
        children: [
          for (final hex in const [
            '#FFFFFF',
            '#FFE680',
            '#A1F5DA',
            '#9FD5FF',
            '#FFB7D6',
          ])
            ChoiceChip(
              label: Icon(
                Icons.circle,
                color: Color(int.parse('FF${hex.substring(1)}', radix: 16)),
              ),
              tooltip: hex,
              selected: s.color == hex,
              onSelected: (_) => _subtitle(s.copyWith(color: hex)),
            ),
        ],
      ),
      const SizedBox(height: 12),
      const Text('副字幕轨'),
      Wrap(
        spacing: 6,
        children: [
          ChoiceChip(
            label: const Text('关闭'),
            selected: s.secondarySid == 'no',
            onSelected: (_) => _subtitle(s.copyWith(secondarySid: 'no')),
          ),
          for (final t in player.state.tracks.subtitle)
            if (t.id != primary && int.tryParse(t.id) != null)
              ChoiceChip(
                label: Text(
                  '${t.id} · ${t.title ?? t.language ?? '字幕'}',
                  overflow: TextOverflow.ellipsis,
                ),
                selected: s.secondarySid == t.id,
                onSelected: (_) => _subtitle(s.copyWith(secondarySid: t.id)),
              ),
        ],
      ),
      TextButton(
        onPressed: () => _subtitle(const SubtitleStyle()),
        child: const Text('重置字幕样式'),
      ),
    ]);
  }

  Widget _audioPage() => _page([
    _slider(
      '音量 · ${volume.round()}%',
      volume,
      0,
      widget.volumeMax,
      widget.volumeMax.round(),
      (v) {
        setState(() => volume = v.roundToDouble());
        widget.onVolume(volume);
      },
    ),
    Text(widget.volumeMax > 100 ? '超过 100% 会使用软件增益，可能产生失真。' : '当前设备不支持软件增益。'),
    const SizedBox(height: 16),
    _slider(
      '音频延迟 · ${settings.delay.toStringAsFixed(2)} 秒',
      settings.delay,
      -2,
      2,
      80,
      (v) {
        settings.delay = (v * 20).round() / 20;
        _apply(setAudioDelay(player, settings.delay));
      },
    ),
    const Text('音频增强'),
    Wrap(
      spacing: 6,
      children: [
        for (final mode in AudioEnhanceMode.values)
          ChoiceChip(
            label: Text(mode.label),
            selected: settings.mode == mode,
            onSelected: applying ? null : (_) => _audio(mode),
          ),
      ],
    ),
  ]);

  Widget _colors() {
    final c = settings.color;
    Widget adjust(String title, int current, VideoColor Function(int) change) =>
        _slider(
          '$title · $current',
          current.toDouble(),
          -50,
          50,
          100,
          (v) => _color(change(v.round())),
        );
    return _page([
      Wrap(
        spacing: 8,
        children: [
          for (final preset in VideoColorPreset.values)
            ChoiceChip(
              label: Text(preset.label),
              selected: c == preset.color,
              onSelected: (_) => _color(preset.color),
            ),
        ],
      ),
      const SizedBox(height: 12),
      adjust('亮度', c.brightness, (v) => c.copyWith(brightness: v)),
      adjust('对比度', c.contrast, (v) => c.copyWith(contrast: v)),
      adjust('饱和度', c.saturation, (v) => c.copyWith(saturation: v)),
      adjust('伽马', c.gamma, (v) => c.copyWith(gamma: v)),
      TextButton(
        onPressed: () => _color(const VideoColor()),
        child: const Text('重置色彩'),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(16),
    child: SizedBox(
      width: 460,
      height: 580,
      child: DefaultTabController(
        length: 3,
        child: Column(
          children: [
            Row(
              children: [
                const Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(left: 20),
                    child: Text('视听增强', style: TextStyle(fontSize: 18)),
                  ),
                ),
                CloseButton(onPressed: () => Navigator.pop(context)),
              ],
            ),
            const TabBar(
              tabs: [
                Tab(text: '字幕'),
                Tab(text: '音频'),
                Tab(text: '色彩'),
              ],
            ),
            if (message != null) Text(message!),
            Expanded(
              child: TabBarView(
                children: [_subtitles(), _audioPage(), _colors()],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

typedef _Downloaded = ({String path, OnlineSubtitle subtitle, bool secondary});

class _OnlineDialog extends StatefulWidget {
  const _OnlineDialog({required this.settings, required this.query});
  final ViewingSettings settings;
  final String query;
  @override
  State<_OnlineDialog> createState() => _OnlineDialogState();
}

class _OnlineDialogState extends State<_OnlineDialog> {
  late final keyField = TextEditingController(text: widget.settings.apiKey);
  late final query = TextEditingController(text: widget.query);
  List<OnlineSubtitle> results = const [];
  String? message;
  bool busy = false;

  @override
  void dispose() {
    keyField.dispose();
    query.dispose();
    super.dispose();
  }

  Future<void> _request({
    OnlineSubtitle? subtitle,
    bool secondary = false,
  }) async {
    if (busy) return;
    if (keyField.text.trim().isEmpty ||
        subtitle == null && query.text.trim().isEmpty) {
      setState(() => message = '请输入 API Key 和搜索关键词');
      return;
    }
    widget.settings.apiKey = keyField.text.trim();
    final client = OpenSubtitlesClient(widget.settings.apiKey);
    setState(() {
      busy = true;
      message = null;
      if (subtitle == null) results = const [];
    });
    try {
      if (subtitle == null) {
        results = await client.search(query.text);
        if (results.isEmpty) message = '没有找到字幕，请尝试其他关键词';
      } else {
        final path = await client.download(subtitle);
        if (mounted) {
          Navigator.pop(context, (
            path: path,
            subtitle: subtitle,
            secondary: secondary,
          ));
        }
      }
    } on FormatException {
      message = '字幕格式、大小或下载地址无效';
    } catch (_) {
      message = '请求失败，请检查网络、API Key 或下载配额';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('在线字幕'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('密钥只在当前播放页内存中保留。点击搜索或下载才会请求 OpenSubtitles。字幕文件保存在临时目录。'),
          const SizedBox(height: 12),
          TextField(
            controller: keyField,
            obscureText: true,
            enabled: !busy,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'OpenSubtitles API Key',
              suffixIcon: IconButton(
                tooltip: '清除密钥',
                onPressed: busy
                    ? null
                    : () {
                        keyField.clear();
                        widget.settings.apiKey = '';
                      },
                icon: const Icon(Icons.clear),
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: query,
            enabled: !busy,
            decoration: const InputDecoration(labelText: '搜索关键词'),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: busy ? null : () => _request(),
            icon: const Icon(Icons.search),
            label: const Text('搜索'),
          ),
          if (busy) const LinearProgressIndicator(),
          if (message != null) Text(message!),
          for (final result in results) ...[
            const Divider(),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${result.language} · ${result.name}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Wrap(
              children: [
                TextButton(
                  onPressed: busy ? null : () => _request(subtitle: result),
                  child: const Text('下载为主字幕'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => _request(subtitle: result, secondary: true),
                  child: const Text('下载为副字幕'),
                ),
              ],
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  );
}

String sleepLabel(SleepTimer timer) => switch (timer.mode) {
  SleepTimerMode.off => '关闭',
  SleepTimerMode.afterEpisode => '本集结束',
  SleepTimerMode.minutes => clock(
    timer.remaining(DateTime.now()) + const Duration(milliseconds: 999),
  ),
};

Future<SleepTimer?> chooseSleepTimer(BuildContext context, SleepTimer timer) {
  int? custom;
  return showDialog<SleepTimer>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (_, update) => AlertDialog(
        scrollable: true,
        title: Text('睡眠定时 · ${sleepLabel(timer)}'),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('关闭定时'),
                onTap: () => Navigator.pop(c, const SleepTimer.off()),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('播完本集停止'),
                onTap: () => Navigator.pop(c, const SleepTimer.afterEpisode()),
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final minutes in [15, 30, 45, 60, 90])
                    ActionChip(
                      label: Text('$minutes 分钟'),
                      onPressed: () =>
                          Navigator.pop(c, SleepTimer.minutes(minutes)),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: '自定义分钟（1–1440）'),
                onChanged: (s) => update(() => custom = int.tryParse(s)),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: custom != null && custom! > 0 && custom! <= 1440
                ? () => Navigator.pop(c, SleepTimer.minutes(custom!))
                : null,
            child: const Text('开始定时'),
          ),
        ],
      ),
    ),
  );
}

/// 投屏由播放页持有，关闭对话框后仍能继续播放。切换媒体时结束分享。
class DlnaSession extends ChangeNotifier {
  DlnaSession({
    required this.media,
    required this.title,
    required this.duration,
    required this.readPosition,
    required this.onStarted,
    this.hasHeaders = false,
  });
  final Uri media;
  final String title;
  final Duration Function() readPosition;
  final VoidCallback onStarted;
  final bool hasHeaders;
  Duration position = Duration.zero, duration;
  DlnaController? _controller;
  LocalMediaServer? _server;
  DlnaDevice? get device => _controller?.device;
  bool paused = false, busy = false, _reading = false, _disposed = false;
  String? message;

  Future<void> start(DlnaDevice device) async {
    if (busy || _disposed || _controller != null) return;
    final controller = _controller = DlnaController(device);
    busy = true;
    message = null;
    position = Duration.zero;
    notifyListeners();
    try {
      var uri = media;
      if (media.scheme == 'file') {
        final server = await LocalMediaServer.start(
          File.fromUri(media),
          receiver: InternetAddress.tryParse(device.controlUrl.host),
        );
        if (_controller != controller) {
          await server.close();
          return;
        }
        _server = server;
        uri = server.uri;
      }
      await controller.setMediaUri(uri, title: title);
      if (_controller != controller) return;
      await controller.play();
      if (_controller != controller) return;
      paused = false;
      final from = readPosition();
      onStarted();
      if (from.inSeconds > 0) {
        try {
          await controller.seek(from);
          if (_controller == controller) position = from;
        } on DlnaException {
          if (_controller == controller) message = '已投屏，接收端未能跳至当前进度';
        }
        if (_controller != controller) return;
      }
    } catch (error) {
      if (_controller != controller) return;
      message = error is DlnaException ? error.message : '无法投屏，请检查媒体文件和局域网连接';
      await _release();
    }
    if (_disposed) return;
    busy = false;
    notifyListeners();
  }

  Future<void> refresh() async {
    final controller = _controller;
    if (controller == null || _reading || busy) return;
    _reading = true;
    final previous = position;
    try {
      final info = await controller.getPositionInfo();
      if (_controller != controller || busy || previous != position) return;
      position = info.position;
      if (info.duration > Duration.zero) duration = info.duration;
      notifyListeners();
    } on DlnaException catch (error) {
      if (_controller == controller && message == null) {
        message = error.message;
        notifyListeners();
      }
    } finally {
      _reading = false;
    }
  }

  Future<void> control({Duration? target}) async {
    final controller = _controller;
    if (controller == null || busy) return;
    busy = true;
    message = null;
    notifyListeners();
    try {
      if (target != null) {
        await controller.seek(target);
        if (_controller == controller) position = target;
      } else {
        await (paused ? controller.play() : controller.pause());
        if (_controller == controller) paused = !paused;
      }
    } on DlnaException catch (error) {
      if (_controller == controller) message = error.message;
    } finally {
      if (_controller == controller) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> _release() async {
    final server = _server;
    _server = null;
    _controller?.close();
    _controller = null;
    await server?.close();
  }

  Future<void> stop() async {
    final receiver = device;
    if (receiver == null) return;
    busy = true;
    message = null;
    // 先撤销单文件访问，再通知接收端，防止网络超时延长共享。
    final released = _release();
    if (!_disposed) notifyListeners();
    final stop = DlnaController(receiver);
    try {
      await released;
      await stop.stop();
    } on DlnaException catch (error) {
      message = '已结束共享，${error.message}';
    } finally {
      stop.close();
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (device != null) unawaited(stop());
    super.dispose();
  }
}

class DlnaPanel extends StatefulWidget {
  const DlnaPanel({super.key, required this.session, this.discovery});
  final DlnaSession session;
  final DlnaDiscovery? discovery;
  @override
  State<DlnaPanel> createState() => _DlnaPanelState();
}

class _DlnaPanelState extends State<DlnaPanel> {
  late final discovery = widget.discovery ?? DlnaDiscovery();
  DlnaSession get cast => widget.session;
  List<DlnaDevice> devices = [];
  String? status;
  bool scanning = false;
  double? dragging;
  Timer? poll;

  @override
  void initState() {
    super.initState();
    cast.addListener(_changed);
    _poll();
  }

  void _poll() {
    if (cast.device == null) {
      poll?.cancel();
      poll = null;
    } else {
      poll ??= Timer.periodic(
        const Duration(seconds: 2),
        (_) => cast.refresh(),
      );
    }
  }

  void _changed() {
    _poll();
    setState(() {});
  }

  @override
  void dispose() {
    cast.removeListener(_changed);
    poll?.cancel();
    discovery.close();
    super.dispose();
  }

  Future<void> _scan() async {
    setState(() {
      scanning = true;
      devices = [];
      status = null;
    });
    try {
      devices = await discovery.scan();
      if (devices.isEmpty) status = '未发现设备，请检查是否在同一局域网';
    } catch (_) {
      status = '扫描失败，请检查局域网连接和权限';
    } finally {
      if (mounted) setState(() => scanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final max = cast.duration.inMilliseconds.toDouble();
    final current = dragging ?? cast.position.inMilliseconds.toDouble();
    return _SharingDialog('DLNA 投屏', [
      Text(cast.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      const SizedBox(height: 12),
      if (cast.media.scheme == 'file')
        const Text('仅在投屏期间通过局域网分享当前文件，停止投屏或离开播放页即关闭共享。')
      else if (cast.hasHeaders)
        const Text('部分 DLNA 接收端无法附带自定义 HTTP Header，可能无法播放。'),
      if (cast.message != null) Text(cast.message!),
      if (cast.device case final device?) ...[
        Text(
          '投屏至 ${device.friendlyName} · ${cast.busy
              ? '操作中'
              : cast.paused
              ? '已暂停'
              : '播放中'}',
        ),
        Slider(
          value: current.clamp(0.0, max),
          max: max,
          onChanged: cast.busy || max <= 0
              ? null
              : (v) => setState(() => dragging = v),
          onChangeEnd: (v) {
            setState(() => dragging = null);
            cast.control(target: Duration(milliseconds: v.round()));
          },
        ),
        Text(
          '${clock(Duration(milliseconds: current.round()))} / ${clock(cast.duration)}',
        ),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: cast.busy ? null : () => cast.control(),
              child: Text(cast.paused ? '播放' : '暂停'),
            ),
            OutlinedButton(onPressed: cast.stop, child: const Text('停止投屏')),
          ],
        ),
      ] else ...[
        const Text('扫描同一局域网的电视或投影仪，点击设备旁的「投屏」开始播放。'),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: scanning || cast.busy ? null : _scan,
            icon: const Icon(Icons.cast),
            label: Text(scanning ? '扫描中…' : '扫描'),
          ),
        ),
        if (status != null) Text(status!),
        for (final device in devices)
          Row(
            children: [
              Expanded(
                child: Text(
                  device.friendlyName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: cast.busy ? null : () => cast.start(device),
                child: const Text('投屏'),
              ),
            ],
          ),
      ],
    ]);
  }
}

class SyncPlayPanel extends StatefulWidget {
  const SyncPlayPanel({super.key, required this.client});
  final SyncPlayClient client;
  @override
  State<SyncPlayPanel> createState() => _SyncPlayPanelState();
}

class _SyncPlayPanelState extends State<SyncPlayPanel> {
  SyncPlayClient get client => widget.client;
  late final server = TextEditingController(text: client.server);
  late final room = TextEditingController(text: client.room);
  late final nickname = TextEditingController(text: client.username);
  final password = TextEditingController();
  final chat = TextEditingController();

  @override
  void dispose() {
    for (final field in [server, room, nickname, password, chat]) {
      field.dispose();
    }
    super.dispose();
  }

  void _connect() {
    FocusScope.of(context).unfocus();
    client.connect(
      server: server.text,
      room: room.text,
      username: nickname.text,
      password: password.text,
    );
    password.clear();
  }

  void _send() {
    client.sendChat(chat.text);
    chat.clear();
  }

  Widget _field(
    String label,
    TextEditingController field, {
    bool secret = false,
  }) => TextField(
    controller: field,
    enabled: !client.connecting,
    obscureText: secret,
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(labelText: label),
    onSubmitted: secret ? (_) => _connect() : null,
  );

  @override
  Widget build(BuildContext context) => StreamBuilder<void>(
    stream: client.changes,
    builder: (_, _) => _SharingDialog('SyncPlay 一起看', [
      if (!client.connected) ...[
        const Text(
          '连接后向服务器分享昵称、房间、文件名与时长。密码仅在内存中用于握手，发送 MD5 摘要。TCP 未加密，请使用可信服务器。',
        ),
        _field('服务器（host:port）', server),
        _field('房间名', room),
        _field('昵称', nickname),
        _field('密码（可选）', password, secret: true),
        if (client.error != null)
          Text(
            client.error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 12),
        if (client.connecting)
          OutlinedButton(
            onPressed: client.disconnect,
            child: const Text('连接中 · 取消'),
          )
        else
          FilledButton(onPressed: _connect, child: const Text('连接')),
      ] else ...[
        Text(
          '${client.room} · ${client.username}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(client.server),
        OutlinedButton(onPressed: client.disconnect, child: const Text('断开连接')),
        const SizedBox(height: 8),
        Text(
          '房间成员（${client.members.length}）',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (final entry in client.members.entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              '${entry.key} · ${switch (entry.value.ready) {
                true => '已准备',
                false => '未准备',
                null => '状态未知',
              }}'
              '\n${entry.value.file ?? '未打开文件'} ${entry.value.duration == null ? '' : clock(entry.value.duration!)}',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        const Divider(),
        Row(
          children: [
            const Expanded(child: Text('聊天显示为播放提示')),
            Switch(
              value: client.showChat,
              onChanged: (value) => setState(() => client.showChat = value),
            ),
          ],
        ),
        SizedBox(
          height: 148,
          child: client.messages.isEmpty
              ? const Center(child: Text('暂无聊天消息'))
              : ListView.builder(
                  reverse: true,
                  primary: false,
                  itemCount: client.messages.length,
                  itemBuilder: (_, index) {
                    final message =
                        client.messages[client.messages.length - 1 - index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Text('${message.username}：${message.message}'),
                    );
                  },
                ),
        ),
        TextField(
          controller: chat,
          maxLength: 150,
          textInputAction: TextInputAction.send,
          onSubmitted: (_) => _send(),
          decoration: InputDecoration(
            labelText: '发送消息',
            suffixIcon: IconButton(
              tooltip: '发送',
              icon: const Icon(Icons.send),
              onPressed: _send,
            ),
          ),
        ),
      ],
    ]),
  );
}

class _SharingDialog extends StatelessWidget {
  const _SharingDialog(this.title, this.children);
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(12),
    child: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                CloseButton(onPressed: () => Navigator.pop(context)),
              ],
            ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    ),
  );
}

enum CommentAction { copy, block }

Future<CommentAction?> commentMenu(BuildContext context, String text) =>
    showDialog<CommentAction>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis),
        children: [
          ListTile(
            leading: const Icon(Icons.copy),
            title: const Text('复制文本'),
            onTap: () => Navigator.pop(c, CommentAction.copy),
          ),
          ListTile(
            leading: const Icon(Icons.block),
            title: const Text('屏蔽此弹幕'),
            subtitle: const Text('将文本加入屏蔽词'),
            onTap: () => Navigator.pop(c, CommentAction.block),
          ),
        ],
      ),
    );

class StatsOverlay extends StatefulWidget {
  const StatsOverlay({super.key, required this.player, required this.shader});
  final Player player;
  final String shader;
  @override
  State<StatsOverlay> createState() => _StatsOverlayState();
}

class _StatsOverlayState extends State<StatsOverlay> {
  Timer? timer;
  PlayerStats stats = const PlayerStats();
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final current = await readPlayerStats(widget.player);
    if (!mounted) return;
    setState(() => stats = current);
    timer = Timer(const Duration(seconds: 1), _refresh);
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bitrate = stats.videoBitrate, speed = stats.cacheSpeed;
    final lines = [
      '视频  ${stats.videoCodec ?? '—'}  ·  ${bitrate == null ? '—' : '${(bitrate / 1e6).toStringAsFixed(2)} Mbps'}',
      '帧率  ${stats.fps?.toStringAsFixed(2) ?? '—'} FPS  ·  丢帧 ${stats.droppedFrames ?? '—'}',
      '硬解  ${stats.hwdec ?? '—'}  ·  网速 ${speed == null ? '—' : formatCacheSpeed(speed)}',
      '音频  ${stats.audioCodec ?? '—'}  ·  ${stats.channels ?? '—'} 声道',
      '着色器  ${widget.shader}',
    ];
    return IgnorePointer(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.topLeft,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.black87,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            lines.join('\n'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              height: 1.5,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
