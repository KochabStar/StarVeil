import 'dart:async';
import 'dart:io' show Directory, File, Platform;
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'comment_panel.dart';
import 'danmaku.dart';
import 'danmaku_heatmap.dart';
import 'danmaku_overlay.dart';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'catalog.dart';
import 'download_ui.dart';
import 'enhancement.dart';
import 'external_player.dart';
import 'playback_options.dart';
import 'player_gestures.dart';
import 'player_mpv.dart';
import 'player_sheets.dart';
import 'player_status_bar.dart';
import 'player_surface.dart';
import 'player_system.dart';
import 'player_tools.dart';
import 'library.dart';
import 'site_browser.dart';
import 'site_player.dart';
import 'subtitle_online.dart';
import 'syncplay.dart';
import 'theme.dart';
import 'video_page.dart';
import 'window_frame.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage(
    this.lib,
    this.episode, {
    super.key,
    this.fromSite,
    this.resolvedSite,
    this.system,
  });
  final Library lib;
  final PlayerSystem? system;
  final Episode episode;
  final ({Binding line, Uri media})? fromSite;
  final ({Binding line, ResolvedMedia media})? resolvedSite;
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  Library get lib => widget.lib;
  late Episode episode = widget.episode;
  late List<Episode> episodes;
  Player? player;
  VideoController? controller;
  Binding? line;
  Binding? original;
  Duration position = Duration.zero,
      total = Duration.zero,
      buffered = Duration.zero,
      originalPosition = Duration.zero;
  Duration? dragging;
  Duration? dragOrigin;
  bool dragCancelled = false;
  VideoView view = const VideoView();
  AbLoop loop = const AbLoop();
  SeekBurst jumps = SeekBurst();
  final _elapsed = Stopwatch()..start();
  late final _rightArrow = RightArrowHold(() => startBoost(fromKey: true));
  bool ready = false, done = false, failed = false, manual = false;
  String? ruleFailure;
  Source? site;
  NativeMediaResolver? resolving;
  ({UnresolvedVideoPage page, Binding line})? webPage;
  int session = 0;
  final attempted = <String>{};
  final subscriptions = <StreamSubscription>[];
  Timer? timer, timeout;
  bool get trial => original != null;
  Episode? get prev => adjacent(episode, episodes, offset: -1);
  Episode? get next => adjacent(episode, episodes);
  late PlaybackOptions options;
  final _viewing = ViewingSettings();
  final _comments = DanmakuOverlayController();
  TimedComment? _pressedComment;
  List<SubtitleTrack> _localSubtitles = const [];
  bool _showStats = false, _sleepPaused = false, _manualSubtitle = false;
  double _volumeMax = 100;
  SleepTimer _sleep = const SleepTimer.off();
  Timer? _sleepTicker;
  final _sleepLabel = ValueNotifier<String>('');
  bool get _resumeAllowed => !_sleepPaused && !done && _canPlay;
  PreparedVideo? prepared;
  late UpscaleMode preferredMode = lib.upscale;
  UpscaleMode loadedMode = UpscaleMode.off;
  Size? outputSize;
  Size? lastSourceSize;
  Timer? resizeTimer;
  bool triedPreload = false,
      applyingShader = false,
      skipCredits = true,
      foreground = true,
      sidePanelOpen = false,
      hoveringControls = false,
      speedBoosting = false,
      boostLocked = false,
      _keyboardBoost = false,
      muted = false,
      locked = false,
      alwaysOnTop = false,
      gridView = true;
  double preferredRate = 1.0,
      _initialBoost = 2.0,
      boostRate = 2.0,
      beforeMuteVolume = 100.0;
  double get preferredVolume => _playback.preferredVolume;
  BoxFit videoFit = BoxFit.contain;
  int panelTab = 0;
  String? selectedGroup;
  String? toast;
  Timer? toastTimer;
  final episodeScroll = ScrollController();
  Timer? autoTimer;
  int autoCountdown = 0;
  Episode? autoNextEpisode;
  double brightness = 1.0;
  bool brightnessAdjusted = false;
  bool capturingScreenshot = false;
  bool _androidImmersive = false;
  Timer? _stallTimer;
  late final _system = widget.system ?? PlayerSystem.shared;
  late final _playback = PlaybackSession(
    _system,
    pause: (message) {
      _syncInterrupted = true;
      cancelBoost();
      player?.pause();
      notice(message);
    },
    setVolume: (volume) => player?.setVolume(volume),
  );
  late final StreamSubscription<bool> _pipEvents;
  late final StreamSubscription<AudioInterruption> _audioEvents;
  OrientationMode _orientation = OrientationMode.auto;
  bool get _canPlay => _system.canPlay(
    foreground: foreground,
    backgroundAudio: lib.backgroundAudio,
    alwaysOnTop: alwaysOnTop,
  );
  String? activeMediaTarget;
  Map<String, String> activeMediaHeaders = const {};
  DlnaSession? _cast;
  bool _syncInterrupted = false;
  late final _sync = SyncPlayClient(
    readLocal: () =>
        (position: position, paused: player?.state.playing != true),
    onRemote: _applyRemote,
    onChat: _showChat,
    onError: notice,
  );
  ({IconData icon, String label, double value})? adjustHud;
  Timer? hudTimer;
  final _playbackNotifier = ValueNotifier<int>(0);
  final _bufferingNotifier = ValueNotifier<bool>(false);
  final _hoverProgress = ValueNotifier<({double fraction, Duration time})?>(
    null,
  );
  ThemeAccent? _cachedAccent;
  bool? _cachedOled;
  ThemeData? _cachedTheme;

  ThemeData get _playerTheme {
    if (_cachedTheme == null ||
        _cachedAccent != lib.themeAccent ||
        _cachedOled != lib.oledDark) {
      _cachedAccent = lib.themeAccent;
      _cachedOled = lib.oledDark;
      _cachedTheme = appTheme(
        dark: true,
        accent: lib.themeAccent,
        oled: lib.oledDark,
      );
    }
    return _cachedTheme!;
  }

  Color get _accent => _playerTheme.colorScheme.primary;
  Color get _onAccent => _playerTheme.colorScheme.onPrimary;
  Color get _accentContainer => _playerTheme.colorScheme.primaryContainer;
  Color get _onAccentContainer => _playerTheme.colorScheme.onPrimaryContainer;
  Color get _panelSurface => _playerTheme.colorScheme.surfaceContainerLow;
  Color get _panelCard => _playerTheme.colorScheme.surfaceContainer;
  Color get _panelHigh => _playerTheme.colorScheme.surfaceContainerHigh;
  Color get _hudBg =>
      _playerTheme.colorScheme.surfaceContainerLowest.withValues(alpha: 0.86);

  void _notifyPlayback() {
    if (mounted) _playbackNotifier.value++;
  }

  void cancelAutoNext({bool notify = false}) {
    autoTimer?.cancel();
    autoTimer = null;
    autoCountdown = 0;
    autoNextEpisode = null;
    if (notify && mounted) setState(() {});
  }

  void showAdjustHud(IconData icon, String label, double value) {
    if (!mounted) return;
    hudTimer?.cancel();
    setState(
      () => adjustHud = (icon: icon, label: label, value: value.clamp(0, 1)),
    );
    hudTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => adjustHud = null);
    });
  }

  void adjustBrightness(double delta) {
    if (!ready) return;
    brightnessAdjusted = true;
    brightness = (brightness + delta).clamp(0.1, 1.0);
    unawaited(_system.setScreenBrightness(brightness));
    final pct = ((brightness - 0.1) / 0.9 * 100).round().clamp(0, 100);
    showAdjustHud(
      pct < 35
          ? Icons.brightness_low_rounded
          : pct < 75
          ? Icons.brightness_medium_rounded
          : Icons.brightness_high_rounded,
      '亮度 $pct%',
      pct / 100,
    );
  }

  void _syncAndroidImmersive(bool immersive) {
    if (!_system.isAndroid || _androidImmersive == immersive) return;
    _androidImmersive = immersive;
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      ),
    );
  }

  Future<void> captureScreenshot() async {
    final p = player;
    if (!ready || p == null || capturingScreenshot) return;
    capturingScreenshot = true;
    try {
      final bytes = await p.screenshot(format: 'image/png');
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        notice('当前帧无法截图');
        return;
      }
      final stamp = clock(position).replaceAll(':', '-');
      final safeTitle = episode.info.title
          .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
          .replaceAll(RegExp(r'_+'), '_');
      final fileName = 'StarVeil_${safeTitle}_$stamp.png';
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('视频截图'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 320),
                    child: Image.memory(bytes, fit: BoxFit.contain),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '${episode.info.title} · ${episode.info.label} · ${clock(position)}',
                  style: TextStyle(fontSize: 12.5, color: context.muted),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('关闭'),
            ),
            FilledButton.icon(
              onPressed: () async {
                Navigator.pop(c);
                await _saveScreenshotBytes(bytes, fileName);
              },
              icon: const Icon(Icons.save_alt_rounded, size: 18),
              label: const Text('保存图片'),
            ),
          ],
        ),
      );
    } catch (_) {
      notice('截图失败');
    } finally {
      capturingScreenshot = false;
    }
  }

  Future<void> _saveScreenshotBytes(Uint8List bytes, String fileName) async {
    try {
      String? targetPath;
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        final location = await getSaveLocation(
          suggestedName: fileName,
          acceptedTypeGroups: const [
            XTypeGroup(label: 'PNG 图片', extensions: ['png']),
          ],
        );
        targetPath = location?.path;
        if (targetPath == null) return;
      } else {
        final docs = await getApplicationDocumentsDirectory();
        final dir = Directory('${docs.path}/screenshots')
          ..createSync(recursive: true);
        targetPath = '${dir.path}/$fileName';
      }
      await File(targetPath).writeAsBytes(bytes, flush: true);
      notice('已保存截图：$fileName');
    } catch (_) {
      notice('保存截图失败');
    }
  }

  void discardPrepared() {
    final item = prepared;
    prepared = null;
    if (item != null) unawaited(item.dispose());
  }

  Future<void> prefetch() async {
    final ep = next;
    if (ep == null ||
        triedPreload ||
        lib.private ||
        trial ||
        !options.preload ||
        _sleepPaused ||
        _sleep.mode == SleepTimerMode.afterEpisode ||
        _system.pipActive ||
        !foreground) {
      return;
    }
    triedPreload = true;
    final b = candidates(
      ep,
      lib.history[ep.id]?.line,
      lib.preferred[ep.info.group],
    ).firstOrNull;
    if (b == null || b.offline || b.local) return;
    final pending = PreparedVideo(b, hardwareDecode: lib.hardwareDecode);
    prepared = pending;
    try {
      await pending.prepare(lib.address).timeout(const Duration(seconds: 18));
    } catch (_) {
      if (prepared == pending) discardPrepared();
    }
  }

  Future<void> _chooseSleep() async {
    final token = session;
    final result = await chooseSleepTimer(context, _sleep);
    if (!mounted || token != session || result == null) return;
    _sleepTicker?.cancel();
    setState(() => _sleep = result);
    _sleepLabel.value = sleepLabel(result);
    if (_sleep.mode == SleepTimerMode.minutes) {
      _sleepTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!_checkSleep()) _sleepLabel.value = sleepLabel(_sleep);
      });
    } else if (_sleep.mode == SleepTimerMode.afterEpisode) {
      discardPrepared();
      triedPreload = false;
      _checkSleep(finished: done);
    }
    reveal();
  }

  bool _checkSleep({bool finished = false}) {
    if (!_sleep.shouldStop(DateTime.now(), finished: finished)) return false;
    final episodeEnd = _sleep.mode == SleepTimerMode.afterEpisode;
    _sleepTicker?.cancel();
    _sleep = const SleepTimer.off();
    _sleepLabel.value = sleepLabel(_sleep);
    _sleepPaused = true;
    cancelAutoNext();
    discardPrepared();
    triedPreload = false;
    cancelBoost();
    player?.pause();
    _playback.setPlaying(false);
    notice(episodeEnd ? '睡眠定时已生效，已停止连播' : '睡眠定时已生效，已暂停播放');
    return true;
  }

  void finish({bool credits = false}) {
    if (!ready || done || trial && credits) return;
    if (credits) player?.pause();
    _playback.setPlaying(false);
    setState(() {
      done = true;
      position = total;
    });
    _bufferingNotifier.value = false;
    _notifyPlayback();
    save();
    if (_checkSleep(finished: true) || _sleepPaused) return;
    final following = next, token = session;
    if (!options.autoplay ||
        trial ||
        following == null ||
        _system.pipActive ||
        !foreground ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    cancelAutoNext();
    autoCountdown = 3;
    autoNextEpisode = following;
    autoTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted ||
          session != token ||
          !done ||
          _system.pipActive ||
          !foreground ||
          ModalRoute.of(context)?.isCurrent != true) {
        cancelAutoNext();
        return;
      }
      if (_checkSleep()) return;
      if (autoCountdown <= 1) {
        cancelAutoNext();
        start(following);
      } else {
        setState(() => autoCountdown--);
      }
    });
    setState(() {});
  }

  Future<void> configurePlayback() async {
    final token = session;
    final playing = player?.state.playing ?? false;
    autoTimer?.cancel();
    await player?.pause();
    if (!mounted || token != session) return;
    final result = await editPlayback(
      context,
      options,
      currentPosition: position,
      totalDuration: total,
    );
    if (!mounted || token != session) return;
    if (result != null) {
      setState(() {
        _remember(result);
        skipCredits = true;
      });
      if (!result.preload) {
        discardPrepared();
        triedPreload = false;
      }
    }
    if (playing && _resumeAllowed) player?.play();
    reveal();
  }

  Future<void> configureUpscale() async {
    final token = session;
    final playing = player?.state.playing ?? false;
    autoTimer?.cancel();
    await player?.pause();
    if (!mounted || session != token) return;
    final mode = await chooseUpscale(
      context,
      loadedMode,
      source: sourceSize,
      output: controller!.rect,
    );
    if (!mounted || session != token) return;
    if (mode != null) {
      preferredMode = mode;
      if (mode != loadedMode) await applyUpscale(mode);
    }
    if (!mounted || session != token) return;
    if (playing && _resumeAllowed && foreground) player?.play();
    reveal();
  }

  Future<void> applyUpscale(UpscaleMode mode, {bool automatic = false}) async {
    final token = session;
    setState(() => applyingShader = true);
    try {
      await Anime4K.set(player!, mode, directory: lib.shaderDirectory);
      if (!mounted || token != session) return;
      loadedMode = mode;
      if (!automatic) {
        notice(
          mode == UpscaleMode.off ? '已关闭超分辨率' : '已加载超分 · ${mode.displayTitle}',
        );
      }
    } catch (_) {
      if (!mounted || token != session) return;
      preferredMode = loadedMode;
      notice('着色器加载失败，保留原设置 · ${loadedMode.label}');
    } finally {
      if (mounted && token == session) setState(() => applyingShader = false);
    }
  }

  Size get sourceSize {
    final params = player!.state.videoParams;
    final rotated = params.rotate == 90 || params.rotate == 270;
    return Size(
      ((rotated ? params.dh : params.dw) ?? 0).toDouble(),
      ((rotated ? params.dw : params.dh) ?? 0).toDouble(),
    );
  }

  void sizeOutput(Size viewport) {
    if (!Platform.isWindows || !ready || controller == null) return;
    final currentSource = sourceSize;
    if (currentSource != lastSourceSize) {
      lastSourceSize = currentSource;
      outputSize = null;
    }
    final target = loadedMode == UpscaleMode.off
        ? null
        : Anime4K.output(currentSource, viewport, mode: loadedMode);
    if (target == outputSize) return;
    outputSize = target;
    final token = session;
    resizeTimer?.cancel();
    resizeTimer = Timer(const Duration(milliseconds: 150), () async {
      if (!mounted || session != token || !ready) return;
      try {
        await controller!.setSize(
          width: target?.width.toInt(),
          height: target?.height.toInt(),
        );
      } catch (_) {
        if (mounted && token == session) notice('无法调整输出尺寸，保留当前播放画面');
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pipEvents = _system.pipStream.listen(_pipChanged);
    _audioEvents = _system.audioInterruptionStream.listen((event) {
      _playback.interrupt(
        event,
        pauseOnDisconnect: lib.pauseOnHeadphoneDisconnect,
      );
    });
    keyboard.addListener(_focusChanged);
    episodes = lib.episodes(episode.info);
    timer = Timer.periodic(const Duration(seconds: 10), (_) => save());
    start(
      episode,
      fromSite: widget.fromSite,
      resolvedSite: widget.resolvedSite,
    );
  }

  void start(
    Episode ep, {
    ({Binding line, Uri media})? fromSite,
    ({Binding line, ResolvedMedia media})? resolvedSite,
  }) {
    episode = ep;
    selectedGroup = ep.info.group;
    episodes = lib.episodes(ep.info);
    options = lib.optionsFor(ep.info.group);
    preferredRate = options.rate ?? 1;
    _sleepPaused = false;
    triedPreload = false;
    webPage = null;
    ruleFailure = null;
    resetComments();
    original = null;
    beforeTrial = null;
    attempted.clear();
    manual = false;
    final previous = lib.history[ep.id];
    position = previous == null || previous.done
        ? Duration.zero
        : previous.position;
    total = previous?.duration ?? Duration.zero;
    line = previous?.line;
    done = false;
    if (resolvedSite != null &&
        ep.lines.contains(resolvedSite.line) &&
        (line == null || resolvedSite.line.sameCut(line!))) {
      load(resolvedSite.line, position, resolved: resolvedSite.media);
      return;
    }
    if (fromSite != null &&
        ep.lines.contains(fromSite.line) &&
        (line == null || fromSite.line.sameCut(line!))) {
      load(fromSite.line, position, webAddress: fromSite.media.toString());
      return;
    }
    tryNext();
  }

  void tryNext() {
    final options = candidates(
      episode,
      line,
      lib.preferred[episode.info.group],
    );
    final option = options.where((b) => !attempted.contains(b.key)).firstOrNull;
    if (option == null) {
      if (webPage case final fallback?) {
        line = fallback.line;
        ruleFailure = fallback.page.needsFrame ? '播放页包含内嵌播放器' : '播放页可能需要运行脚本';
        final current = lib.sources[fallback.line.source];
        site = current?.rule == fallback.page.rule ? current : null;
      }
      failed = true;
      ready = false;
      release();
      if (mounted) setState(() {});
      return;
    }
    load(option, position);
  }

  void release() {
    session++;
    _syncInterrupted = false;
    _closeCast();
    cancelBoost(restore: false);
    resetDrag();
    view = const VideoView();
    jumps = SeekBurst();
    toastTimer?.cancel();
    toast = null;
    hudTimer?.cancel();
    adjustHud = null;
    cancelResolution();
    resizeTimer?.cancel();
    outputSize = null;
    activeMediaTarget = null;
    activeMediaHeaders = const {};
    cancelAutoNext();
    _stallTimer?.cancel();
    _stallTimer = null;
    timeout?.cancel();
    for (final sub in subscriptions) {
      sub.cancel();
    }
    subscriptions.clear();
    final old = player;
    player = null;
    _playback.setPlaying(false);
    controller = null;
    if (old != null) {
      if (loop.empty) {
        unawaited(old.dispose());
      } else {
        unawaited(clearAbLoop(old).whenComplete(old.dispose));
      }
    }
    loop = const AbLoop();
  }

  void cancelResolution() {
    final active = resolving;
    resolving = null;
    if (active != null) unawaited(active.close());
  }

  Future<ResolvedMedia> nativeMedia(Binding b, int token) async {
    final source = site;
    try {
      final address = await lib.address(b);
      final parsed = Uri.tryParse(address);
      if (parsed != null &&
          const {'http', 'https', 'file'}.contains(parsed.scheme)) {
        return ResolvedMedia(parsed);
      }
      return ResolvedMedia(Uri.file(address));
    } on FormatException catch (error) {
      if (error is RuleAccessException ||
          source == null ||
          source.rule?.dynamicMedia != true ||
          !(Platform.isWindows || Platform.isAndroid) ||
          !mounted ||
          token != session ||
          !foreground ||
          lib.private ||
          !lib.current(source)) {
        rethrow;
      }
      final page = siteDestination(source, line: b);
      if (page == null) rethrow;
      final request = NativeMediaResolver();
      setState(() => resolving = request);
      void watch() {
        if (lib.private || !lib.current(source)) unawaited(request.close());
      }

      lib.addListener(watch);
      try {
        final media = await request.resolve(source, page);
        if (!mounted ||
            token != session ||
            resolving != request ||
            !foreground ||
            lib.private ||
            !lib.current(source) ||
            media == null) {
          rethrow;
        }
        return media;
      } finally {
        lib.removeListener(watch);
        if (mounted && resolving == request) setState(() => resolving = null);
      }
    }
  }

  void save() {
    if (!ready || trial || line == null || position == Duration.zero && !done) {
      return;
    }
    lib.record(
      Watch(episode.id, line!, position, total, done),
      remember: manual,
    );
    manual = false;
  }

  void failure(int token) {
    if (!mounted || token != session || done) return;
    save();
    manual = false;
    tryNext();
  }

  Future<void> renderWebPage() async {
    final fallback = webPage, token = session;
    if (fallback == null) return;
    final page = fallback.page, selected = fallback.line;
    final source = lib.sources[selected.source];
    if (source == null || !lib.current(source) || source.rule != page.rule) {
      notice('来源已更改，请重新选择线路');
      return;
    }
    final address = await showVideoPage(context, lib, source, page);
    if (!mounted ||
        token != session ||
        address == null ||
        !foreground ||
        !lib.current(source)) {
      return;
    }
    await load(selected, position, webAddress: address);
  }

  Future<void> openSitePlayer() async {
    final selected = line, source = site, token = session;
    if (selected == null || source == null || !lib.current(source)) return;
    final address = await showSourceSite(context, lib, source, line: selected);
    if (!mounted ||
        token != session ||
        address == null ||
        lib.private ||
        !foreground ||
        !lib.current(source)) {
      return;
    }
    await load(selected, position, webAddress: address.toString());
  }

  Future<void> load(
    Binding b,
    Duration from, {
    String? webAddress,
    ResolvedMedia? resolved,
  }) async {
    release();
    final token = session;
    ruleFailure = null;
    if (attempted.isEmpty || webAddress != null || resolved != null) {
      webPage = null;
    }
    attempted.add(b.key);
    line = b;
    site = lib.sources[b.source];
    embedded = b.comments
        .map(TimedComment.parse)
        .whereType<TimedComment>()
        .toList();
    combine();
    visible = true;
    position = from;
    buffered = Duration.zero;
    dragging = null;
    _bufferingNotifier.value = false;
    _hoverProgress.value = null;
    ready = false;
    failed = false;
    done = false;
    _notifyPlayback();
    final warmed = prepared;
    final reuse =
        warmed != null &&
        warmed.loaded &&
        warmed.binding.key == b.key &&
        warmed.binding.item == episode.id;
    if (reuse) {
      prepared = null;
    } else {
      discardPrepared();
    }
    loadedMode = UpscaleMode.off;
    applyingShader = false;
    skipCredits = true;
    _manualSubtitle = false;
    _pressedComment = null;
    _localSubtitles = const [];
    final p = reuse
        ? warmed.player
        : Player(configuration: const PlayerConfiguration(libass: true));
    player = p;
    final video = reuse
        ? warmed.video
        : videoController(p, hardwareDecode: lib.hardwareDecode);
    controller = video;
    setState(() {});
    subscriptions.add(
      p.stream.error.listen((_) {
        // 就绪后外挂字幕和可选滤镜也可能发出错误，不能因此切换线路。
        if (!ready) failure(token);
      }),
    );
    subscriptions.add(
      p.stream.position.listen((pos) {
        if (token != session || !ready || done || pos <= Duration.zero) return;
        _stallTimer?.cancel();
        position = pos;
        total = p.state.duration;
        _notifyPlayback();
        if (!trial &&
            !_sleepPaused &&
            !loop.active &&
            dragging == null &&
            foreground &&
            p.state.playing) {
          if (options.nearEnd(pos, total) && !triedPreload && options.preload) {
            unawaited(prefetch());
          }
          if (skipCredits &&
              _sleep.mode != SleepTimerMode.afterEpisode &&
              options.shouldSkipCredits(pos, total)) {
            finish(credits: true);
          }
        }
      }),
    );
    subscriptions.add(
      p.stream.buffer.listen((buf) {
        if (mounted && token == session) {
          buffered = buf;
          _notifyPlayback();
        }
      }),
    );
    subscriptions.add(
      p.stream.buffering.listen((buffering) {
        if (mounted && ready && session == token) {
          _bufferingNotifier.value = buffering;
          _stallTimer?.cancel();
          if (buffering && p.state.playing && !done) {
            _stallTimer = Timer(const Duration(seconds: 25), () {
              if (mounted &&
                  session == token &&
                  ready &&
                  _bufferingNotifier.value &&
                  p.state.playing &&
                  !done) {
                notice('当前线路缓冲较慢，可切换其他线路重试');
              }
            });
          }
        }
      }),
    );
    subscriptions.add(
      p.stream.playing.listen((playing) {
        if (token != session) return;
        if (playing && (!_canPlay || _sleepPaused)) {
          p.pause();
          return;
        }
        _playback.setPlaying(playing && !done);
        if (!ready) return;
        if (!playing) save();
        setState(() {});
      }),
    );
    if (_system.isAndroid) {
      subscriptions.add(
        p.stream.videoParams.listen((_) {
          if (token == session &&
              ready &&
              full &&
              _orientation == OrientationMode.auto) {
            _syncOrientation();
          }
        }),
      );
    }
    subscriptions.add(
      p.stream.completed.listen((value) {
        if (token != session || !ready || !value || done) return;
        finish();
      }),
    );
    try {
      if (!reuse) {
        final media =
            resolved ??
            (webAddress != null
                ? ResolvedMedia(Uri.parse(webAddress))
                : await nativeMedia(b, token));
        if (!mounted || session != token) return;
        timeout = Timer(const Duration(seconds: 20), () => failure(token));
        await configurePlayerCache(
          p,
          isOnline: !b.local && !b.offline,
          isHls: media.isHls,
        );
        if (!mounted || session != token) return;
        activeMediaTarget = media.uri.toString();
        activeMediaHeaders = media.headers;
        if (b.local || b.offline) await writeMpvProperty(p, 'sub-auto', 'no');
        if (!mounted || session != token) return;
        await p.open(
          Media(
            media.uri.toString(),
            httpHeaders: media.headers.isEmpty ? null : media.headers,
          ),
          play: false,
        );
      } else {
        activeMediaTarget = warmed.mediaUrl;
        timeout = Timer(const Duration(seconds: 20), () => failure(token));
      }
      if (!mounted || session != token) return;
      if (p.state.duration == Duration.zero) {
        await p.stream.duration
            .firstWhere((d) => d > Duration.zero)
            .timeout(const Duration(seconds: 12));
      }
      if (!mounted || session != token) return;
      total = p.state.duration;
      final safeFrom = from >= total && from > Duration.zero
          ? Duration.zero
          : from;
      final target = trial ? safeFrom : options.opening(safeFrom, total);
      if (target > Duration.zero) {
        await p.seek(target);
        position = target;
      }
      if (!trial &&
          safeFrom > Duration.zero &&
          options.atCredits(safeFrom, total)) {
        skipCredits = false;
      }
      if (!mounted || session != token) return;
      await p.setRate(preferredRate);
      final boost = await enableVolumeBoost(p);
      if (!mounted || session != token) return;
      _volumeMax = boost ? 200 : 100;
      _playback.preferredVolume = min(preferredVolume, _volumeMax);
      await p.setVolume(_playback.outputVolume);
      if (!mounted || session != token) return;
      if (_resumeAllowed) await p.play();
      await video.waitUntilFirstFrameRendered.timeout(
        const Duration(seconds: 15),
      );
      if (!mounted || session != token) return;
      timeout?.cancel();
      _notifyPlayback();
      setState(() {
        ready = true;
        webPage = null;
      });
      _shareFile();
      if (full && _orientation == OrientationMode.auto) _syncOrientation();
      if (preferredMode != UpscaleMode.off) {
        unawaited(applyUpscale(preferredMode, automatic: true));
      }
      reveal();
      if (attempted.length > 1) {
        notice('已切换到 ${b.routeName} · ${clock(target)}');
      }
      if (target > safeFrom) notice('已跳过片头 · ${clock(target)}');
      unawaited(_restoreTracks(p, b));
      if (!await _viewing.restore(p) && mounted && token == session) {
        notice('部分视听设置不可用，已继续播放');
      }
    } on FormatException catch (e) {
      if (mounted && token == session) {
        ruleFailure = e.message;
        if (e is UnresolvedVideoPage &&
            (Platform.isWindows || Platform.isAndroid)) {
          // 先尝试同版其他线路，全部失败后再提供手动解析。
          webPage ??= (page: e, line: b);
        }
      }
      failure(token);
    } catch (_) {
      failure(token);
    }
  }

  void notice(String text, {Duration duration = const Duration(seconds: 3)}) {
    if (!mounted) return;
    toastTimer?.cancel();
    setState(() => toast = text);
    toastTimer = Timer(duration, () {
      if (mounted && toast == text) setState(() => toast = null);
    });
  }

  void _syncOrientation() {
    if (!_system.isAndroid || _system.pipActive) return;
    final size = player == null ? Size.zero : sourceSize;
    unawaited(
      _system.setOrientationMode(
        full ? _orientation : OrientationMode.system,
        aspectRatio: size.isEmpty ? null : size.aspectRatio,
      ),
    );
  }

  Future<void> _enterPip() async {
    if (!ready || _system.pipActive) return;
    final size = view.turns.isOdd ? sourceSize.flipped : sourceSize;
    cancelBoost();
    resetDrag();
    final request = _system.enterPictureInPicture(
      width: size.width.round(),
      height: size.height.round(),
    );
    setState(() => sidePanelOpen = false);
    final entered = await request;
    if (!mounted || entered) return;
    _pipChanged(false);
    notice('当前设备无法进入画中画');
  }

  void _pipChanged(bool active) {
    if (!mounted) return;
    setState(() => sidePanelOpen = false);
    if (!active) {
      if (!_canPlay) player?.pause();
      _syncOrientation();
      reveal();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkSleep();
    if (state != AppLifecycleState.resumed) cancelBoost();
    // 仅在真正进入后台时暂停，避免 Windows 窗口置顶失焦或 Android 下拉通知栏误停播放。
    final inForeground =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (foreground != inForeground) setState(() => foreground = inForeground);
    if (!foreground) {
      if (resolving != null) {
        release();
        setState(() {
          failed = true;
          ruleFailure = '已暂停解析，请重试';
        });
      }
      cancelAutoNext();
      discardPrepared();
      triedPreload = false;
      save();
      if (!_canPlay) player?.pause();
    }
  }

  @override
  void dispose() {
    _sync.dispose();
    _pipEvents.cancel();
    _audioEvents.cancel();
    hideTimer?.cancel();
    toastTimer?.cancel();
    hudTimer?.cancel();
    cancelAutoNext();
    discardPrepared();
    episodeScroll.dispose();
    keyboard.dispose();
    _playbackNotifier.dispose();
    _bufferingNotifier.dispose();
    _hoverProgress.dispose();
    _sleepTicker?.cancel();
    _sleepLabel.dispose();
    _stallTimer?.cancel();
    if (brightnessAdjusted) unawaited(_system.setScreenBrightness(-1.0));
    if (_androidImmersive) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    if (alwaysOnTop) unawaited(setWindowAlwaysOnTop(false));
    if (_system.isAndroid) {
      unawaited(_system.setOrientationMode(OrientationMode.system));
    } else if (full) {
      unawaited(defaultExitNativeFullscreen());
    }
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    release();
    super.dispose();
  }

  Future<void> seek(Duration target, {bool remote = false}) async {
    final token = session;
    cancelAutoNext();
    skipCredits = !options.atCredits(target, total);
    await player?.seek(target);
    if (!mounted || session != token) return;
    setState(() {
      position = target;
      dragging = null;
      done = false;
    });
    _notifyPlayback();
    if (!remote && _sync.connected) {
      _sync.updateLocalState(
        position: target,
        paused: player?.state.playing != true,
        doSeek: true,
      );
    }
    save();
  }

  Future<void> chooseLine() async {
    final token = session;
    final wasPlaying = player?.state.playing ?? false;
    player?.pause();
    save();
    final choice = await showDialog<Binding>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('选择线路 · ${clock(position)}'),
        children: [
          for (final b in episode.lines)
            ListTile(
              title: Text(b.routeName),
              subtitle: Text(b.cut.isEmpty ? '版本未知' : b.cut),
              trailing: b.key == line?.key
                  ? Icon(Icons.check, color: context.mint)
                  : null,
              onTap: () => Navigator.pop(c, b),
            ),
        ],
      ),
    );
    if (!mounted || token != session) return;
    if (choice == null) {
      if (wasPlaying && _resumeAllowed) player?.play();
      return;
    }
    final different = line != null && !choice.sameCut(line!);
    if (different) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('版本不同或尚未确认'),
          content: Text('从头试播，原版 ${clock(position)} 的进度会保留。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('从头试播'),
            ),
          ],
        ),
      );
      if (!mounted || token != session) return;
      if (ok != true) {
        if (wasPlaying && _resumeAllowed) player?.play();
        return;
      }
      original = line;
      originalPosition = position;
      beforeTrial = selection;
      selection = CommentSelection(CommentStyle.fromJson(selection.style.data));
    }
    attempted.clear();
    manual = true;
    load(choice, different ? Duration.zero : position);
  }

  Future<void> reselectFile() async {
    final token = session;
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: '视频',
            extensions: [
              'mp4',
              'mkv',
              'webm',
              'avi',
              'mov',
              'm4v',
              'ts',
              'flv',
            ],
            mimeTypes: ['video/*'],
          ),
        ],
      );
      if (!mounted || token != session || file == null) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('确认是同一版本？'),
          content: Text('${file.name}\n确认后从 ${clock(position)} 继续播放。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('确认'),
            ),
          ],
        ),
      );
      if (!mounted || token != session || ok != true) return;
      final b = Binding({...episode.info.data, 'url': file.path});
      episode = Episode(b, [b]);
      attempted.clear();
      load(b, position);
    } catch (_) {
      notice('无法读取文件');
    }
  }

  void restore() {
    final old = original!;
    original = null;
    preferredRate = options.rate ?? 1;
    if (beforeTrial != null) selection = beforeTrial!;
    beforeTrial = null;
    attempted.clear();
    manual = false;
    if (episode.lines.any((b) => b.key == old.key)) {
      load(episode.lines.firstWhere((b) => b.key == old.key), originalPosition);
    } else {
      line = old;
      position = originalPosition;
      tryNext();
    }
  }

  void _remember(PlaybackOptions value) {
    if (trial) return;
    options = value;
    if (!lib.private) lib.setPlaybackOptions(episode.info.group, value);
  }

  Future<void> _restoreTracks(Player p, Binding binding) async {
    final audio = preferredTrack(
      p.state.tracks.audio,
      options.audioLang,
      (t) => t.language,
    );
    if (audio != null) {
      try {
        await p.setAudioTrack(audio);
      } catch (_) {
        // 恢复音轨失败不影响字幕和视频播放。
      }
    }
    if (!mounted || p != player) return;
    final paths = binding.local || binding.offline
        ? await findLocalSubtitles(binding.url)
        : const <String>[];
    if (!mounted || p != player) return;
    final offline = binding.data['localSubtitle'];
    _localSubtitles = [
      if (binding.offline && offline is String && offline.isNotEmpty)
        SubtitleTrack.uri(File(offline).uri.toString(), title: '离线字幕'),
      for (final path in paths)
        SubtitleTrack.uri(
          File(path).uri.toString(),
          title: File(path).uri.pathSegments.last,
          language: subtitleLanguage(path),
        ),
    ];
    if (_manualSubtitle) return;
    final subtitle =
        preferredTrack(
          [..._localSubtitles, ...p.state.tracks.subtitle],
          options.subtitleLang,
          (t) => t.language,
        ) ??
        _localSubtitles.firstOrNull;
    if (subtitle != null) await _selectSubtitle(p, subtitle, automatic: true);
  }

  Future<void> _selectAudio(Player p, AudioTrack track) async {
    if (!mounted || p != player) return;
    try {
      await p.setAudioTrack(track);
    } catch (_) {
      if (mounted && p == player) notice('音轨切换失败');
      return;
    }
    if (mounted && p == player) {
      _remember(options.withBehavior(audioLang: track.language ?? ''));
    }
  }

  Future<bool> _selectSubtitle(
    Player p,
    SubtitleTrack track, {
    bool automatic = false,
  }) async {
    if (!mounted || p != player) return false;
    if (!automatic) _manualSubtitle = true;
    try {
      if (track.id != 'no' && track.id == _viewing.subtitle.secondarySid) {
        await writeMpvProperty(p, 'secondary-sid', 'no');
        if (!mounted || p != player) return false;
        _viewing.subtitle = _viewing.subtitle.copyWith(secondarySid: 'no');
      }
      await p.setSubtitleTrack(track);
    } catch (_) {
      if (mounted && p == player) notice('字幕加载失败');
      return false;
    }
    if (!mounted || p != player) return false;
    if (!automatic) {
      _remember(options.withBehavior(subtitleLang: track.language ?? ''));
    }
    return true;
  }

  void _closeCast() {
    _cast?.dispose();
    _cast = null;
  }

  String get _mediaTitle => '${episode.info.title} · ${episode.info.label}';

  Future<void> _dlnaPanel() async {
    final target = activeMediaTarget;
    final p = player;
    if (target == null || p == null || !ready) return;
    final cast = _cast ??= DlnaSession(
      media: Uri.parse(target),
      title: _mediaTitle,
      hasHeaders: activeMediaHeaders.isNotEmpty,
      duration: total,
      readPosition: () => position,
      onStarted: () {
        if (mounted && player == p) {
          cancelAutoNext();
          unawaited(p.pause());
          notice('已开始投屏，可在「更多选项」中控制播放');
        }
      },
    );
    await showDialog<void>(
      context: context,
      builder: (_) => DlnaPanel(session: cast),
    );
    if (mounted && player == p) reveal();
  }

  void _shareFile() {
    final uri = Uri.tryParse(activeMediaTarget ?? '');
    final local = uri?.scheme == 'file';
    _sync.updateFile(
      name: local ? uri!.pathSegments.last : _mediaTitle,
      duration: total,
    );
  }

  void _showChat(SyncChat chat) {
    if (_sync.showChat && chat.username != _sync.username) {
      notice('${chat.username}：${chat.message}');
    }
  }

  Future<void> _applyRemote(SyncCommand command) async {
    final p = player;
    // 房间心跳不能越过耳机断开、音频焦点丢失、睡眠定时或投屏导致的本机暂停。
    bool canApply() =>
        mounted &&
        ready &&
        player == p &&
        _sync.connected &&
        !_syncInterrupted &&
        !_sleepPaused &&
        _canPlay &&
        _cast?.device == null;
    if (p == null || !canApply()) return;
    if (command.seekTo case final target?) {
      await seek(bound(target.inMilliseconds), remote: true);
    }
    if (!canApply()) return;
    if (command.paused) {
      if (p.state.playing) await p.pause();
    } else if (!p.state.playing && _resumeAllowed) {
      await p.play();
    }
  }

  Future<void> _syncPanel() async {
    if (!ready) return;
    await showDialog<void>(
      context: context,
      builder: (_) => SyncPlayPanel(client: _sync),
    );
    if (mounted) reveal();
  }

  Future<void> _viewingPanel() async {
    final p = player;
    if (p == null || !ready) return;
    await showDialog<void>(
      context: context,
      builder: (_) => ViewingPanel(
        player: p,
        settings: _viewing,
        volume: preferredVolume,
        volumeMax: _volumeMax,
        onVolume: (v) {
          if (player == p) setVolumeLevel(v, hud: false);
        },
        onSubtitle: (track) => _selectSubtitle(p, track),
        query: episode.info.title,
      ),
    );
    if (mounted && p == player) reveal();
  }

  String _trackLabel(String kind, String id, String? title, String? language) {
    if (id == 'no') return '关闭$kind';
    if (id == 'auto') return '自动选择$kind';
    final parts = [
      if (title != null && title.trim().isNotEmpty) title.trim(),
      if (language != null && language.trim().isNotEmpty) language.trim(),
    ];
    return parts.isEmpty ? '$kind $id' : parts.join(' · ');
  }

  Future<void> tracks() async {
    final p = player;
    if (p == null || !ready) return;
    final currentAudio = p.state.track.audio.id;
    final selected = p.state.track.subtitle;
    // media_kit 为外挂保存 URI，mpv 轨道列表则以数字标识同一字幕。
    final currentSubtitle = selected.uri
        ? await readMpvProperty(p, 'sid') ?? selected.id
        : selected.id;
    if (!mounted || player != p) return;
    await showDialog<void>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('音轨与字幕'),
        children: [
          for (final t in p.state.tracks.audio)
            ListTile(
              leading: const Icon(Icons.audiotrack),
              title: Text(_trackLabel('音轨', t.id, t.title, t.language)),
              trailing: t.id == currentAudio
                  ? Icon(Icons.check_rounded, color: _accent)
                  : null,
              onTap: () {
                Navigator.pop(c);
                unawaited(_selectAudio(p, t));
              },
            ),
          for (final t in [
            ...p.state.tracks.subtitle,
            for (final local in _localSubtitles)
              if (!p.state.tracks.subtitle.any((t) => t.title == local.title))
                local,
            // 规则中的在线字幕也只在主动选择时加载。
            if (line?.data['subtitleUrl'] case final String url
                when url.isNotEmpty &&
                    !line!.offline &&
                    !p.state.tracks.subtitle.any(
                      (t) => t.title == '规则外挂字幕（在线）',
                    ))
              SubtitleTrack.uri(url, title: '规则外挂字幕（在线）'),
          ])
            ListTile(
              leading: const Icon(Icons.subtitles_outlined),
              title: Text(_trackLabel('字幕', t.id, t.title, t.language)),
              trailing: t.id == currentSubtitle
                  ? Icon(Icons.check_rounded, color: _accent)
                  : null,
              onTap: () {
                Navigator.pop(c);
                unawaited(_selectSubtitle(p, t));
              },
            ),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('打开外挂字幕'),
            onTap: () async {
              Navigator.pop(c);
              try {
                final file = await openFile(
                  acceptedTypeGroups: const [
                    XTypeGroup(
                      label: '字幕',
                      extensions: ['srt', 'ass', 'ssa', 'vtt'],
                    ),
                  ],
                );
                if (file != null && mounted && p == player) {
                  await _selectSubtitle(
                    p,
                    SubtitleTrack.uri(
                      Uri.file(file.path).toString(),
                      title: file.name,
                      language: subtitleLanguage(file.path),
                    ),
                  );
                }
              } catch (_) {
                notice('字幕加载失败');
              }
            },
          ),
        ],
      ),
    );
  }

  bool full = false, visible = true;
  Timer? hideTimer;
  final keyboard = FocusNode();
  late CommentSelection selection;
  CommentSelection? beforeTrial;
  List<TimedComment> embedded = const [], merged = const [];

  void resetComments() {
    selection = CommentSelection(
      CommentStyle.fromJson(lib.commentStyle.data),
      match: lib.private ? null : lib.commentMatches[episode.id],
    );
  }

  void combine() {
    merged = [...embedded, ...selection.extra]
      ..sort((a, b) => a.ms.compareTo(b.ms));
  }

  void toggleComments() {
    setState(() => selection.style.enabled = !selection.style.enabled);
    if (!trial) lib.saveCommentStyle(selection.style);
  }

  Future<void> _commentActions(TimedComment comment) async {
    final token = session;
    final text = comment.mergedText ?? comment.text;
    final action = await commentMenu(context, text);
    if (!mounted || token != session || action == null) return;
    if (action == CommentAction.copy) {
      try {
        await Clipboard.setData(ClipboardData(text: text));
        if (mounted && token == session) notice('已复制弹幕');
      } on PlatformException {
        if (mounted && token == session) notice('无法写入剪贴板');
      }
    } else {
      final style = CommentStyle.fromJson(selection.style.data);
      if (!style.block(comment)) {
        notice('屏蔽词已达长度上限');
        return;
      }
      setState(() => selection.style = style);
      if (!trial) lib.saveCommentStyle(style);
      notice('已屏蔽此弹幕');
    }
  }

  Future<void> editComments() async {
    final token = session;
    final wasPlaying = player?.state.playing ?? false;
    await player?.pause();
    if (!mounted || token != session) return;
    final picked = await showDialog<CommentSelection>(
      context: context,
      builder: (_) =>
          CommentPanel(lib, episode, selection, embedded: embedded.length),
    );
    if (!mounted || token != session) return;
    if (picked != null) {
      setState(() {
        selection = picked;
        combine();
      });
      if (!trial) {
        lib.saveCommentStyle(selection.style);
        lib.matchComments(episode.id, selection.match);
      }
    }
    if (wasPlaying && _resumeAllowed) player?.play();
    reveal();
  }

  void reveal() {
    hideTimer?.cancel();
    if (!visible) setState(() => visible = true);
    hideTimer = Timer(Duration(seconds: full ? 4 : 8), () {
      if (mounted &&
          ready &&
          !trial &&
          !hoveringControls &&
          !sidePanelOpen &&
          dragging == null &&
          player?.state.playing == true) {
        setState(() => visible = false);
      }
    });
  }

  void changeFullscreen() {
    setState(() {
      full = !full;
      sidePanelOpen = false;
    });
    if (_system.isAndroid) {
      _syncOrientation();
    } else if (full) {
      unawaited(defaultEnterNativeFullscreen());
    } else {
      unawaited(defaultExitNativeFullscreen());
    }
    keyboard.requestFocus();
    reveal();
  }

  void _focusChanged() {
    if (!keyboard.hasPrimaryFocus) cancelBoost();
  }

  void startBoost({bool fromKey = false}) {
    final p = player;
    if (!mounted ||
        !foreground ||
        !ready ||
        locked ||
        p == null ||
        !p.state.playing ||
        speedBoosting ||
        (fromKey && !keyboard.hasPrimaryFocus)) {
      return;
    }
    if (!fromKey) _rightArrow.cancel();
    _keyboardBoost = fromKey;
    boostRate = _initialBoost = initialBoostRate(
      preferredRate,
      lib.longPressRate,
    );
    setState(() => speedBoosting = true);
    if (lib.longPressHaptic) unawaited(HapticFeedback.mediumImpact());
    unawaited(p.setRate(boostRate));
  }

  void moveBoost(Offset delta) {
    if (!speedBoosting || _keyboardBoost || boostLocked) return;
    final rate = slideBoostRate(_initialBoost, delta.dx);
    if (rate != boostRate) {
      setState(() => boostRate = rate);
      if (lib.longPressHaptic) unawaited(HapticFeedback.lightImpact());
      unawaited(player?.setRate(rate));
    }
    if (locksBoost(delta.dy)) setState(() => boostLocked = true);
  }

  void endTouchBoost() {
    if (speedBoosting && !_keyboardBoost && !boostLocked) cancelBoost();
  }

  void cancelBoost({bool restore = true}) {
    _rightArrow.cancel();
    if (!speedBoosting) return;
    speedBoosting = boostLocked = _keyboardBoost = false;
    if (restore) {
      unawaited(player?.setRate(preferredRate));
      if (mounted) setState(() {});
    }
  }

  Future<void> setPlaybackRate(double rate, {bool showNotice = false}) async {
    cancelBoost(restore: false);
    preferredRate = rate;
    final p = player;
    if (ready && p != null) {
      await p.setRate(rate);
      if (!mounted || p != player || preferredRate != rate) return;
      _remember(options.withBehavior(rate: rate));
    }
    if (!mounted) return;
    setState(() {});
    if (showNotice) {
      showAdjustHud(
        Icons.speed_rounded,
        '倍速 ${formatPlaybackRate(rate)}',
        ((rate - 0.5) / 2.5).clamp(0.0, 1.0),
      );
    }
  }

  void stepRate(int direction) {
    if (!ready) return;
    final target = stepPlaybackRate(
      speedBoosting ? boostRate : preferredRate,
      direction,
    );
    unawaited(setPlaybackRate(target, showNotice: true));
  }

  void cycleVideoFit() {
    final nextFit = switch (videoFit) {
      BoxFit.contain => BoxFit.cover,
      BoxFit.cover => BoxFit.fill,
      _ => BoxFit.contain,
    };
    setState(() => videoFit = nextFit);
    notice('画面比例 · $_fitLabel');
  }

  void toggleLock() {
    if (!ready) return;
    cancelBoost();
    resetDrag();
    setState(() {
      locked = !locked;
      if (locked) sidePanelOpen = false;
    });
    notice(locked ? '已锁定屏幕（按 L 或点击锁图标解锁）' : '已解锁屏幕');
    reveal();
  }

  Future<void> toggleAlwaysOnTop() async {
    final nextTop = !alwaysOnTop;
    setState(() => alwaysOnTop = nextTop);
    await setWindowAlwaysOnTop(nextTop);
    if (mounted) notice(nextTop ? '已置顶播放窗口' : '已取消窗口置顶');
  }

  Future<void> showVideoDetails() async {
    final p = player;
    final params = p?.state.videoParams;
    final w = params?.dw ?? 0, h = params?.dh ?? 0;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('视频详情'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('作品：${episode.info.title}'),
            Text('分集：${episode.info.label}'),
            if (line != null) Text('线路：${line!.routeName}'),
            if (w > 0 && h > 0) Text('分辨率：$w × $h'),
            Text('解码方式：${lib.hardwareDecode ? '硬件解码' : '软件解码'}'),
            Text('播放倍速：${formatPlaybackRate(preferredRate)}'),
            Text('进度：${clock(position)} / ${clock(total)}'),
            Text('超分辨率：${loadedMode.displayTitle}'),
            Text('弹幕数：${merged.length}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  void togglePlayback() {
    if (!ready) return;
    _syncInterrupted = false;
    _sleepPaused = false;
    if (done) {
      attempted.clear();
      load(line!, Duration.zero);
      if (_sync.connected) {
        _sync.updateLocalState(
          position: Duration.zero,
          paused: false,
          doSeek: true,
        );
      }
    } else {
      final pause = player?.state.playing == true;
      player?.playOrPause();
      if (_sync.connected) {
        _sync.updateLocalState(position: position, paused: pause);
      }
    }
    reveal();
  }

  Duration bound(int ms) =>
      Duration(milliseconds: ms.clamp(0, total.inMilliseconds));

  void resetDrag() {
    dragging = dragOrigin = null;
    dragCancelled = false;
  }

  void previewDrag(Offset delta) {
    hideTimer?.cancel();
    dragOrigin ??= position;
    dragging = bound(dragOrigin!.inMilliseconds + (delta.dx * 250).round());
    dragCancelled = cancelsSeek(delta.dy);
    _notifyPlayback();
  }

  void endDrag(bool commit) {
    final target = dragging;
    final jump = commit && !dragCancelled && dragOrigin != null;
    resetDrag();
    _notifyPlayback();
    if (jump && target != null) unawaited(seek(target));
    reveal();
  }

  void doubleTap(TapZone zone) {
    keyboard.requestFocus();
    if (lib.doubleTapMode == DoubleTapMode.fullscreen) {
      changeFullscreen();
    } else if (zone == TapZone.playPause) {
      jumps = SeekBurst();
      togglePlayback();
    } else {
      final delta = zone == TapZone.forward
          ? lib.seekSeconds
          : -lib.seekSeconds;
      final sum = jumps.add(delta, _elapsed.elapsed);
      skip(delta);
      notice(
        sum > 0 ? '快进 +$sum 秒  »' : '«  快退 $sum 秒',
        duration: const Duration(seconds: 1),
      );
    }
  }

  void skip(int seconds) {
    if (!ready) return;
    seek(bound(position.inMilliseconds + seconds * 1000));
    reveal();
  }

  void setVolumeLevel(double target, {bool hud = true}) {
    if (!ready) return;
    final next = target.clamp(0.0, _volumeMax).toDouble();
    _playback.preferredVolume = next;
    muted = next <= 0.01;
    if (!muted) beforeMuteVolume = next;
    player?.setVolume(_playback.outputVolume);
    if (mounted) setState(() {});
    if (hud) {
      final pct = next.round();
      showAdjustHud(
        pct == 0
            ? Icons.volume_off_rounded
            : pct < 50
            ? Icons.volume_down_rounded
            : Icons.volume_up_rounded,
        pct == 0 ? '已静音' : '音量 $pct%',
        next / _volumeMax,
      );
    }
  }

  void volume(double delta) {
    if (!ready) return;
    final current = muted ? 0.0 : preferredVolume;
    setVolumeLevel(current + delta, hud: true);
  }

  void toggleMute() {
    if (!ready) return;
    if (muted) {
      setVolumeLevel(beforeMuteVolume > 1 ? beforeMuteVolume : 50.0, hud: true);
    } else {
      beforeMuteVolume = preferredVolume > 1 ? preferredVolume : 100.0;
      setVolumeLevel(0.0, hud: true);
    }
  }

  Future<void> useTool(PlayerTool tool) async {
    final p = player;
    if (p == null || !ready || locked) return;
    keyboard.requestFocus();
    switch (tool) {
      case PlayerTool.rotate:
        setState(() => view = view.rotate());
        notice('画面旋转 · ${view.turns * 90}°');
      case PlayerTool.mirror:
        setState(() => view = view.mirror());
        notice(view.mirrored ? '已开启水平镜像' : '已关闭水平镜像');
      case PlayerTool.previousFrame:
      case PlayerTool.nextFrame:
        cancelAutoNext();
        final ok = await stepFrame(p, forward: tool == PlayerTool.nextFrame);
        if (!mounted || player != p) return;
        notice(
          ok ? tool.title : '当前播放器不支持逐帧播放',
          duration: const Duration(seconds: 1),
        );
      case PlayerTool.markA:
      case PlayerTool.markB:
      case PlayerTool.clear:
        final next = tool == PlayerTool.clear
            ? const AbLoop()
            : loop.mark(position, start: tool == PlayerTool.markA);
        if (next == null) {
          notice('A 点与 B 点不能重合');
          return;
        }
        setState(() => loop = next);
        final ok = await (next.empty ? clearAbLoop(p) : next.apply(p));
        if (!mounted || player != p || loop != next) return;
        if (!ok) {
          setState(() => loop = const AbLoop());
          unawaited(clearAbLoop(p));
          notice('当前播放器无法设置 A-B 循环');
        } else if (next.empty) {
          notice('已清除 A-B 循环');
        } else if (next.active) {
          notice('A-B 循环 · ${clock(next.a!)} – ${clock(next.b!)}');
          if (position >= next.b! || position < next.a!) {
            unawaited(seek(next.a!));
          }
        } else {
          notice(tool.label(view, next));
        }
    }
    reveal();
  }

  void _toggleStats() => setState(() => _showStats = !_showStats);

  KeyEventResult onKey(FocusNode node, KeyEvent event) {
    if (_system.pipActive) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final current = ModalRoute.of(context)?.isCurrent == true;
    if (key == LogicalKeyboardKey.arrowRight && event is KeyUpEvent) {
      final short = _rightArrow.up();
      if (_keyboardBoost) cancelBoost();
      if (short && current && !locked && ready && keyboard.hasPrimaryFocus) {
        skip(lib.seekSeconds);
      }
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent || !current) {
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (full) {
        changeFullscreen();
        return KeyEventResult.handled;
      }
      if (locked) {
        toggleLock();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.f11) {
      if (event is KeyDownEvent) changeFullscreen();
      return KeyEventResult.handled;
    }
    if (!ready) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.keyL) {
      if (event is KeyDownEvent) toggleLock();
      return KeyEventResult.handled;
    }
    if (locked) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.tab) {
      if (event is KeyDownEvent) _toggleStats();
      return KeyEventResult.handled;
    }
    for (final tool in PlayerTool.values) {
      if (tool.key == key) {
        if (event is KeyDownEvent) unawaited(useTool(tool));
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.keyD) {
      if (event is KeyDownEvent) toggleComments();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyS) {
      if (event is KeyDownEvent) unawaited(captureScreenshot());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      if (event is KeyDownEvent) toggleMute();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyC) {
      if (event is KeyDownEvent) cycleVideoFit();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.bracketLeft) {
      if (event is KeyDownEvent) stepRate(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.bracketRight) {
      if (event is KeyDownEvent) stepRate(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backslash ||
        key == LogicalKeyboardKey.backspace) {
      if (event is KeyDownEvent) {
        unawaited(setPlaybackRate(1.0, showNotice: true));
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyN && !trial && next != null) {
      if (event is KeyDownEvent) {
        save();
        start(next!);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyP && !trial && prev != null) {
      if (event is KeyDownEvent) {
        save();
        start(prev!);
      }
      return KeyEventResult.handled;
    }
    if (!keyboard.hasPrimaryFocus) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) togglePlayback();
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      skip(-lib.seekSeconds);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      if (event is KeyDownEvent) _rightArrow.down();
      if (event is KeyRepeatEvent) _rightArrow.repeat();
    } else if (key == LogicalKeyboardKey.arrowUp) {
      volume(5);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      volume(-5);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget videoArea({required bool fillsWindow}) => LayoutBuilder(
    builder: (context, box) {
      final size = box.biggest;
      sizeOutput(
        (view.turns.isOdd ? size.flipped : size) *
            MediaQuery.devicePixelRatioOf(context),
      );
      return videoSurface(fillsWindow: fillsWindow, size: size);
    },
  );

  String get _fitLabel => switch (videoFit) {
    BoxFit.cover => '裁剪填充',
    BoxFit.fill => '拉伸铺满',
    _ => '自适应',
  };

  Widget _overlayTopBar({required bool fillsWindow, required String title}) {
    final showWindowButtons = fillsWindow && !full;
    final narrow = _system.isAndroid && MediaQuery.sizeOf(context).width < 520;
    final p = player;
    final online = line != null && !line!.local && !line!.offline;
    return MouseRegion(
      onEnter: (_) {
        hoveringControls = true;
        hideTimer?.cancel();
      },
      onExit: (_) {
        hoveringControls = false;
        reveal();
      },
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xc8000000), Color(0x55000000), Colors.transparent],
          ),
        ),
        padding: EdgeInsets.fromLTRB(
          8,
          fillsWindow ? 6 : 2,
          showWindowButtons ? 2 : 8,
          14,
        ),
        child: SafeArea(
          top: Platform.isAndroid && fillsWindow,
          bottom: false,
          left: Platform.isAndroid && fillsWindow,
          right: Platform.isAndroid && fillsWindow,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (full && foreground)
                ValueListenableBuilder<bool>(
                  valueListenable: _bufferingNotifier,
                  builder: (_, buffering, _) => PlayerStatusBar(
                    key: ValueKey(session),
                    system: _system,
                    readSpeed: p != null && (buffering || online)
                        ? () => readMpvProperty(p, 'cache-speed')
                        : null,
                  ),
                ),
              Row(
                children: [
                  IconButton(
                    color: Colors.white,
                    tooltip: full ? '返回窗口' : '返回',
                    onPressed: full
                        ? changeFullscreen
                        : () => Navigator.maybePop(context),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  Expanded(
                    child: WindowDragArea(
                      height: 40,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                  if (lib.private)
                    Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: _accent.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '无痕',
                        style: TextStyle(color: _accent, fontSize: 12),
                      ),
                    ),
                  if (Platform.isWindows && !full)
                    IconButton(
                      color: alwaysOnTop ? _accent : Colors.white,
                      tooltip: alwaysOnTop ? '取消置顶' : '窗口置顶',
                      icon: Icon(
                        alwaysOnTop
                            ? Icons.push_pin_rounded
                            : Icons.push_pin_outlined,
                        size: 20,
                      ),
                      onPressed: toggleAlwaysOnTop,
                    ),
                  if (_system.isAndroid && full)
                    OrientationButton(
                      mode: _orientation,
                      onSelected: (mode) {
                        setState(() => _orientation = mode);
                        _syncOrientation();
                        reveal();
                      },
                    ),
                  if (_system.isAndroid && ready)
                    IconButton(
                      color: Colors.white,
                      tooltip: '画中画',
                      icon: const Icon(Icons.picture_in_picture_alt_rounded),
                      onPressed: _enterPip,
                    ),
                  if (ready && !narrow)
                    IconButton(
                      color: Colors.white,
                      tooltip: '视频截图',
                      icon: const Icon(Icons.camera_alt_outlined),
                      onPressed: captureScreenshot,
                    ),
                  if (ready && !narrow)
                    IconButton(
                      color: Colors.white,
                      tooltip: '快进 80 秒',
                      icon: const Icon(Icons.fast_forward_rounded),
                      onPressed: _fastForward,
                    ),
                  PopupMenuButton<Object>(
                    tooltip: '更多选项',
                    icon: const Icon(
                      Icons.more_vert_rounded,
                      color: Colors.white,
                    ),
                    onSelected: (value) async {
                      switch (value) {
                        case final PlayerTool tool:
                          await useTool(tool);
                        case 'screenshot':
                          captureScreenshot();
                        case 'forward':
                          _fastForward();
                        case 'upscale':
                          if (!applyingShader) configureUpscale();
                        case 'fit':
                          cycleVideoFit();
                        case 'tracks':
                          tracks();
                        case 'viewing':
                          await _viewingPanel();
                        case 'dlna':
                          await _dlnaPanel();
                        case 'syncplay':
                          await _syncPanel();
                        case 'stats':
                          _toggleStats();
                        case 'sleep':
                          await _chooseSleep();
                        case 'options':
                          configurePlayback();
                        case 'external':
                          final target = activeMediaTarget;
                          if (target == null) return;
                          await player?.pause();
                          final ok = await openInExternalPlayer(
                            target,
                            customExe: lib.externalPlayerPath,
                            headers: activeMediaHeaders,
                          );
                          if (mounted) {
                            notice(ok ? '已调用外部播放器打开' : '未找到可用的外部播放器');
                          }
                        case 'site':
                          openSitePlayer();
                        case 'info':
                          showVideoDetails();
                      }
                    },
                    itemBuilder: (_) => [
                      if (ready && narrow) ...[
                        const PopupMenuItem(
                          value: 'screenshot',
                          child: Text('视频截图'),
                        ),
                        const PopupMenuItem(
                          value: 'forward',
                          child: Text('快进 80 秒'),
                        ),
                      ],
                      if (ready && !fillsWindow)
                        PopupMenuItem(
                          value: 'upscale',
                          child: Text('超分辨率 · ${loadedMode.label}'),
                        ),
                      if (ready && !fillsWindow)
                        PopupMenuItem(
                          value: 'fit',
                          child: Text('画面比例 · $_fitLabel'),
                        ),
                      if (ready) ...[
                        if (activeMediaTarget != null)
                          const PopupMenuItem(
                            value: 'dlna',
                            child: Text('DLNA 投屏'),
                          ),
                        const PopupMenuItem(
                          value: 'syncplay',
                          child: Text('SyncPlay 一起看'),
                        ),
                        const PopupMenuItem(
                          value: 'viewing',
                          child: Text('视听增强'),
                        ),
                        PopupMenuItem(
                          value: 'stats',
                          child: Text('${_showStats ? '隐藏' : '显示'}极客统计 · Tab'),
                        ),
                        PopupMenuItem(value: 'sleep', child: _sleepTitle()),
                        ...playerTools(view, loop),
                      ],
                      if (ready)
                        const PopupMenuItem(
                          value: 'tracks',
                          child: Text('音轨与字幕'),
                        ),
                      if (ready && !trial)
                        const PopupMenuItem(
                          value: 'options',
                          child: Text('跳过与连播'),
                        ),
                      if (activeMediaTarget != null)
                        const PopupMenuItem(
                          value: 'external',
                          child: Text('用外部播放器打开'),
                        ),
                      if (site != null &&
                          line != null &&
                          lib.current(site!) &&
                          siteDestination(site!, line: line) != null)
                        const PopupMenuItem(value: 'site', child: Text('原站播放')),
                      const PopupMenuItem(value: 'info', child: Text('视频详情')),
                    ],
                  ),
                  if (showWindowButtons)
                    const WindowControlButtons(foregroundColor: Colors.white),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _fastForward() {
    skip(80);
    notice('快进 80 秒');
  }

  Widget _sleepTitle() => ValueListenableBuilder<String>(
    valueListenable: _sleepLabel,
    builder: (_, label, _) =>
        Text(_sleep.mode == SleepTimerMode.off ? '睡眠定时' : '睡眠定时 · $label'),
  );

  Widget _progressBar() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final barWidth = constraints.maxWidth;
        return MouseRegion(
          onHover: ready && total > Duration.zero
              ? (event) {
                  final trackWidth = max(1.0, barWidth - 20.0);
                  final frac = ((event.localPosition.dx - 10.0) / trackWidth)
                      .clamp(0.0, 1.0);
                  final ms = (frac * total.inMilliseconds).round();
                  _hoverProgress.value = (
                    fraction: frac,
                    time: Duration(milliseconds: ms),
                  );
                }
              : null,
          onExit: (_) => _hoverProgress.value = null,
          child: ValueListenableBuilder<({double fraction, Duration time})?>(
            valueListenable: _hoverProgress,
            builder: (context, hover, _) => ValueListenableBuilder<int>(
              valueListenable: _playbackNotifier,
              builder: (context, _, _) {
                final time = dragging ?? position;
                final maxMs = max(1, total.inMilliseconds).toDouble();
                final bufFraction = (buffered.inMilliseconds / maxMs).clamp(
                  0.0,
                  1.0,
                );
                final isHovering = hover != null && ready;
                final trackHeight = isHovering ? 4.0 : 3.0;
                const pillWidth = 64.0;
                final hoverLeft = hover == null
                    ? 0.0
                    : (10.0 +
                              hover.fraction * max(1.0, barWidth - 20.0) -
                              pillWidth / 2)
                          .clamp(4.0, max(4.0, barWidth - pillWidth - 4.0))
                          .toDouble();
                return SizedBox(
                  height: 24,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      if (selection.style.showHeatmap &&
                          merged.isNotEmpty &&
                          total > Duration.zero)
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom: 14,
                          height: 16,
                          child: DanmakuHeatmap(
                            comments: merged,
                            total: total,
                            color: _accent,
                            offset: selection.offset,
                          ),
                        ),
                      if (hover != null && dragging == null && ready)
                        Positioned(
                          left: hoverLeft,
                          top: -30,
                          child: IgnorePointer(
                            child: Container(
                              width: pillWidth,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: _hudBg,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: _accent.withValues(alpha: 0.35),
                                ),
                              ),
                              child: Text(
                                clock(hover.time),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: bufFraction,
                            minHeight: trackHeight,
                            backgroundColor: Colors.white24,
                            valueColor: const AlwaysStoppedAnimation(
                              Colors.white38,
                            ),
                          ),
                        ),
                      ),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: trackHeight,
                          thumbShape: RoundSliderThumbShape(
                            enabledThumbRadius: isHovering ? 7 : 6,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 12,
                          ),
                          activeTrackColor: _accent,
                          inactiveTrackColor: Colors.transparent,
                          thumbColor: _accent,
                        ),
                        child: Slider(
                          value: time.inMilliseconds
                              .clamp(0, maxMs.round())
                              .toDouble(),
                          max: maxMs,
                          onChanged: ready
                              ? (v) {
                                  hideTimer?.cancel();
                                  dragging = Duration(milliseconds: v.round());
                                  _notifyPlayback();
                                }
                              : null,
                          onChangeEnd: ready
                              ? (v) {
                                  seek(Duration(milliseconds: v.round()));
                                  reveal();
                                }
                              : null,
                        ),
                      ),
                      if (!loop.empty && total > Duration.zero)
                        Positioned.fill(
                          child: AbLoopTrack(loop: loop, total: total),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _overlayBottomBar({
    required bool fillsWindow,
    required bool showSidebarControls,
  }) {
    final p = player;
    final compact = !fillsWindow;
    final narrow = MediaQuery.sizeOf(context).width < 520;
    final volumeValue = muted ? 0.0 : preferredVolume;
    final time = ValueListenableBuilder<int>(
      valueListenable: _playbackNotifier,
      builder: (_, _, _) => Text(
        '${clock(dragging ?? position)} / ${clock(total)}',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
    return MouseRegion(
      onEnter: (_) {
        hoveringControls = true;
        hideTimer?.cancel();
      },
      onExit: (_) {
        hoveringControls = false;
        reveal();
      },
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Color(0x88000000), Color(0xdc000000)],
          ),
        ),
        padding: EdgeInsets.fromLTRB(10, 16, 10, fillsWindow ? 8 : 4),
        child: SafeArea(
          top: false,
          bottom: Platform.isAndroid && fillsWindow,
          left: Platform.isAndroid && fillsWindow,
          right: Platform.isAndroid && fillsWindow,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (trial)
                Padding(
                  padding: const EdgeInsets.only(left: 6, bottom: 4),
                  child: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '试播中 · 保留 ${clock(originalPosition)}',
                        style: const TextStyle(color: Colors.white),
                      ),
                      TextButton(onPressed: restore, child: const Text('返回原版')),
                      TextButton(
                        onPressed: ready
                            ? () {
                                setState(() {
                                  original = null;
                                  beforeTrial = null;
                                });
                                lib.matchComments(episode.id, selection.match);
                                manual = true;
                                save();
                              }
                            : null,
                        child: const Text('使用此版本'),
                      ),
                    ],
                  ),
                ),
              if (failed)
                Padding(
                  padding: const EdgeInsets.only(left: 6, bottom: 6),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilledButton(
                        onPressed: () {
                          attempted.clear();
                          tryNext();
                        },
                        child: const Text('重试'),
                      ),
                      if (webPage != null)
                        OutlinedButton.icon(
                          onPressed: renderWebPage,
                          icon: const Icon(Icons.web_rounded),
                          label: const Text('网页解析'),
                        ),
                      if (site != null &&
                          line != null &&
                          lib.current(site!) &&
                          siteDestination(site!, line: line) != null)
                        OutlinedButton.icon(
                          onPressed: openSitePlayer,
                          icon: const Icon(Icons.open_in_browser),
                          label: const Text('原站播放'),
                        ),
                      if (episode.info.local)
                        OutlinedButton(
                          onPressed: reselectFile,
                          child: const Text('重新选择文件'),
                        ),
                    ],
                  ),
                ),
              if (narrow) Center(child: time),
              _progressBar(),
              const SizedBox(height: 2),
              Row(
                children: [
                  if (!trial && prev != null)
                    IconButton(
                      color: Colors.white,
                      tooltip: '上一集 (P)',
                      onPressed: () {
                        save();
                        start(prev!);
                      },
                      icon: const Icon(Icons.skip_previous_rounded, size: 24),
                    ),
                  if (ready)
                    IconButton(
                      color: Colors.white,
                      tooltip: done
                          ? '重新观看'
                          : p!.state.playing
                          ? '暂停'
                          : '播放',
                      onPressed: togglePlayback,
                      icon: Icon(
                        done
                            ? Icons.replay_rounded
                            : p!.state.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 26,
                      ),
                    ),
                  if (!trial && next != null)
                    IconButton(
                      color: Colors.white,
                      tooltip: '下一集 (N)',
                      onPressed: () {
                        save();
                        start(next!);
                      },
                      icon: const Icon(Icons.skip_next_rounded, size: 24),
                    ),
                  if (ready) ...[
                    IconButton(
                      color: muted ? Colors.white60 : Colors.white,
                      tooltip: muted ? '取消静音 (M)' : '静音 (M)',
                      onPressed: toggleMute,
                      icon: Icon(
                        volumeValue <= 0.01
                            ? Icons.volume_off_rounded
                            : volumeValue < 50
                            ? Icons.volume_down_rounded
                            : Icons.volume_up_rounded,
                        size: 20,
                      ),
                    ),
                    if (!compact && !narrow)
                      SizedBox(
                        width: 72,
                        height: 24,
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 2.5,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 5,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 10,
                            ),
                            activeTrackColor: _accent,
                            inactiveTrackColor: Colors.white24,
                            thumbColor: Colors.white,
                          ),
                          child: Slider(
                            value: volumeValue,
                            min: 0,
                            max: _volumeMax,
                            onChanged: (v) => setVolumeLevel(v, hud: false),
                          ),
                        ),
                      ),
                  ],
                  if (!narrow)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: time,
                    ),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      reverse: true,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (showSidebarControls &&
                              !trial &&
                              !episode.info.local)
                            TextButton(
                              onPressed: chooseLine,
                              child: Text(
                                '线路 · ${line?.routeName ?? '选择'}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          if (ready) ...[
                            IconButton(
                              tooltip: selection.style.enabled
                                  ? '关闭弹幕'
                                  : '开启弹幕',
                              onPressed: toggleComments,
                              icon: Icon(
                                Icons.subtitles_outlined,
                                color: selection.style.enabled
                                    ? _accent
                                    : Colors.white60,
                              ),
                            ),
                            TextButton(
                              onPressed: editComments,
                              child: Text(
                                '弹幕设置 · ${merged.length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            if (!compact) ...[
                              TextButton(
                                onPressed: applyingShader
                                    ? null
                                    : configureUpscale,
                                child: Text(
                                  applyingShader
                                      ? '加载超分中…'
                                      : '超分 · ${loadedMode.label}',
                                  style: TextStyle(
                                    color: loadedMode != UpscaleMode.off
                                        ? _accent
                                        : Colors.white,
                                    fontSize: 13,
                                    fontWeight: loadedMode != UpscaleMode.off
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                  ),
                                ),
                              ),
                              PopupMenuButton<double>(
                                tooltip: '倍速 ([ / ])',
                                onSelected: (v) =>
                                    unawaited(setPlaybackRate(v)),
                                itemBuilder: (_) => [
                                  for (final rate in playbackRates)
                                    PopupMenuItem(
                                      value: rate,
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(formatPlaybackRate(rate)),
                                          if ((preferredRate - rate).abs() <
                                              0.01)
                                            Icon(
                                              Icons.check_rounded,
                                              size: 16,
                                              color: _accent,
                                            ),
                                        ],
                                      ),
                                    ),
                                ],
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  child: Text(
                                    (preferredRate - 1.0).abs() < 0.01
                                        ? '倍速'
                                        : formatPlaybackRate(preferredRate),
                                    style: TextStyle(
                                      color: (preferredRate - 1.0).abs() < 0.01
                                          ? Colors.white
                                          : _accent,
                                      fontSize: 13,
                                      fontWeight:
                                          (preferredRate - 1.0).abs() < 0.01
                                          ? FontWeight.normal
                                          : FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                              PopupMenuButton<BoxFit>(
                                tooltip: '视频比例（$_fitLabel）',
                                icon: Icon(
                                  Icons.aspect_ratio_rounded,
                                  color: videoFit == BoxFit.contain
                                      ? Colors.white
                                      : _accent,
                                  size: 20,
                                ),
                                onSelected: (fit) {
                                  setState(() => videoFit = fit);
                                  notice('画面比例 · $_fitLabel');
                                },
                                itemBuilder: (_) => [
                                  for (final option in const [
                                    (BoxFit.contain, '自适应'),
                                    (BoxFit.cover, '裁剪填充'),
                                    (BoxFit.fill, '拉伸铺满'),
                                  ])
                                    PopupMenuItem(
                                      value: option.$1,
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(option.$2),
                                          if (videoFit == option.$1)
                                            Icon(
                                              Icons.check_rounded,
                                              size: 16,
                                              color: _accent,
                                            ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                          if (ready)
                            PopupMenuButton<PlayerTool>(
                              tooltip: '画面、逐帧与 A-B 循环',
                              icon: Icon(
                                Icons.tune_rounded,
                                color: view.changed || !loop.empty
                                    ? _accent
                                    : Colors.white,
                              ),
                              onSelected: useTool,
                              itemBuilder: (_) => playerTools(view, loop),
                            ),
                          if (fillsWindow)
                            IconButton(
                              color: Colors.white,
                              tooltip: sidePanelOpen ? '关闭面板' : '选集面板',
                              icon: const Icon(Icons.menu_open_rounded),
                              onPressed: () {
                                setState(() => sidePanelOpen = !sidePanelOpen);
                                if (!sidePanelOpen) reveal();
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    color: Colors.white,
                    tooltip: full ? '退出全屏' : '全屏',
                    onPressed: changeFullscreen,
                    icon: Icon(
                      full
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget videoSurface({required bool fillsWindow, required Size size}) {
    final p = player;
    final pip = _system.pipActive;
    final showChrome =
        !pip && !locked && (visible || failed || trial || done || !ready);
    final showLockButton = !pip && ready && (locked ? visible : showChrome);
    final title = '${episode.info.title} · ${episode.info.label}';
    return MouseRegion(
      cursor: full && !showChrome && !sidePanelOpen && !(locked && visible)
          ? SystemMouseCursors.none
          : SystemMouseCursors.basic,
      onHover: (_) => reveal(),
      child: Listener(
        // 落指时命中，等原手势层确认单击后再打开菜单，避免移动中的弹幕错位。
        onPointerDown: (event) {
          _pressedComment = !locked && !pip && ready && selection.style.enabled
              ? _comments.hitTestComment(event.localPosition)
              : null;
        },
        onPointerSignal: (event) {
          if (event is PointerScrollEvent &&
              !pip &&
              ready &&
              !locked &&
              !sidePanelOpen) {
            volume(event.scrollDelta.dy < 0 ? 5 : -5);
          }
        },
        child: ColoredBox(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (controller != null)
                TransformedVideo(
                  size: size,
                  view: view,
                  child: Video(
                    key: ValueKey(session),
                    controller: controller!,
                    fit: videoFit,
                    pauseUponEnteringBackgroundMode: false,
                    wakelock: !_system.managesScreen,
                    controls: NoVideoControls,
                  ),
                ),
              if (!_system.isAndroid && brightness < 0.999)
                IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(
                      alpha: (1 - brightness).clamp(0.0, 0.8),
                    ),
                  ),
                ),
              if (ready &&
                  selection.style.enabled &&
                  merged.isNotEmpty &&
                  !done)
                ListenableBuilder(
                  listenable: Listenable.merge([
                    _playbackNotifier,
                    _bufferingNotifier,
                  ]),
                  builder: (_, _) => DanmakuOverlay(
                    controller: _comments,
                    comments: merged,
                    style: selection.style,
                    time:
                        (dragging ?? position).inMilliseconds -
                        selection.offset,
                    playing:
                        dragging == null &&
                        p!.state.playing &&
                        !_bufferingNotifier.value,
                    rate: p!.state.rate,
                  ),
                ),
              if (!pip && !ready)
                Center(
                  child: failed
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Text(
                            '${ruleFailure ?? '当前版本无法播放'}\n已保留 ${clock(position)}，请重试或选择其他线路',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white),
                          ),
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 34,
                              height: 34,
                              child: CircularProgressIndicator(
                                strokeWidth: 3,
                                color: _accent,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              resolving == null ? '正在加载视频…' : '视频资源解析中',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.78),
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                ),
              if (!pip && ready)
                PlayerGestureSurface(
                  key: ValueKey((session, locked)),
                  locked: locked,
                  view: view,
                  size: size,
                  onView: (value) => setState(() => view = value),
                  onTap: () {
                    keyboard.requestFocus();
                    final comment = _pressedComment;
                    _pressedComment = null;
                    if (locked) {
                      if (visible) {
                        setState(() => visible = false);
                      } else {
                        reveal();
                      }
                      return;
                    }
                    if (comment != null) {
                      unawaited(_commentActions(comment));
                      return;
                    }
                    if (visible) {
                      if (p!.state.playing) {
                        setState(() => visible = false);
                      } else {
                        togglePlayback();
                      }
                    } else {
                      reveal();
                    }
                  },
                  onDoubleTap: doubleTap,
                  onHold: startBoost,
                  onHoldMove: moveBoost,
                  onHoldEnd: endTouchBoost,
                  onSeekPreview: previewDrag,
                  onSeekEnd: endDrag,
                  onBrightness: adjustBrightness,
                  onVolume: volume,
                  child: Center(
                    child: ListenableBuilder(
                      listenable: Listenable.merge([
                        _playbackNotifier,
                        _bufferingNotifier,
                      ]),
                      builder: (_, _) => PlayerHud(
                        dragging: dragging,
                        dragOrigin: dragOrigin,
                        dragCancelled: dragCancelled,
                        total: total,
                        adjustHud: adjustHud,
                        buffering: _bufferingNotifier.value && !done && !failed,
                        paused: !p!.state.playing && !done && !locked,
                        background: _hudBg,
                        accent: _accent,
                      ),
                    ),
                  ),
                ),
              if (!pip && ready && foreground && _showStats)
                Positioned(
                  left: 12,
                  top: showChrome ? (full ? 98 : 58) : 12,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: size.width * .75,
                      maxHeight: size.height * .4,
                    ),
                    child: StatsOverlay(
                      key: ValueKey(session),
                      player: p!,
                      shader: loadedMode.displayTitle,
                    ),
                  ),
                ),
              if (!pip && ready && !trial && !done && !locked && !loop.active)
                Positioned(
                  right: 14,
                  bottom: showChrome ? min(size.height * .5, 120.0) : 24,
                  child: ValueListenableBuilder<int>(
                    valueListenable: _playbackNotifier,
                    builder: (_, _, _) {
                      final intro = options.offerIntro(position, total);
                      if (dragging != null ||
                          !intro && !options.atCredits(position, total)) {
                        return const SizedBox.shrink();
                      }
                      return PlayerPill(
                        intro ? '跳过片头' : '跳过片尾',
                        background: _hudBg,
                        accent: _accent,
                        onTap: () {
                          if (intro) {
                            unawaited(seek(Duration(seconds: options.intro)));
                          } else {
                            finish(credits: true);
                          }
                        },
                      );
                    },
                  ),
                ),
              if (!pip && ready && !locked && view.changed)
                Positioned(
                  right: 14,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: PlayerPill(
                      '还原画面',
                      background: _hudBg,
                      accent: _accent,
                      onTap: () => setState(() => view = const VideoView()),
                    ),
                  ),
                ),
              if (showLockButton)
                Positioned(
                  left: 14,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: Tooltip(
                      message: locked ? '解锁屏幕 (L)' : '锁定屏幕 (L)',
                      child: Material(
                        color: locked
                            ? _accent.withValues(alpha: 0.24)
                            : Colors.black45,
                        shape: CircleBorder(
                          side: BorderSide(
                            color: locked
                                ? _accent.withValues(alpha: 0.65)
                                : Colors.white24,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: toggleLock,
                          child: SizedBox(
                            width: 40,
                            height: 40,
                            child: Icon(
                              locked
                                  ? Icons.lock_rounded
                                  : Icons.lock_open_rounded,
                              size: 20,
                              color: locked ? _accent : Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (!pip && speedBoosting)
                Positioned(
                  top: 64,
                  left: 8,
                  right: 8,
                  child: Center(
                    child: PlayerPill(
                      '${formatPlaybackRate(boostRate)}  ${boostLocked
                          ? '倍速已锁定 · 点击恢复'
                          : _keyboardBoost
                          ? '松开 → 恢复'
                          : '左右滑切档 · 下滑锁定'}',
                      background: _hudBg,
                      accent: _accent,
                      onTap: boostLocked ? cancelBoost : null,
                    ),
                  ),
                ),
              if (!pip && toast != null)
                Positioned(
                  top: speedBoosting ? 104 : 64,
                  left: 16,
                  right: 16,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: _hudBg,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: _accent.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Text(
                          toast!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (showChrome)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: _overlayTopBar(fillsWindow: fillsWindow, title: title),
                ),
              if (!pip &&
                  autoTimer?.isActive == true &&
                  autoNextEpisode != null)
                Positioned(
                  right: 18,
                  bottom: showChrome ? 94 : 24,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 320),
                    padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                    decoration: BoxDecoration(
                      color: _hudBg,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: _accent.withValues(alpha: 0.4)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '即将播放下一集（${autoCountdown}s）',
                          style: TextStyle(
                            color: _accent,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          autoNextEpisode!.info.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: (autoCountdown / 3).clamp(0.0, 1.0),
                            minHeight: 3.5,
                            backgroundColor: Colors.white24,
                            valueColor: AlwaysStoppedAnimation(_accent),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                              ),
                              onPressed: () {
                                final ep = autoNextEpisode!;
                                cancelAutoNext();
                                start(ep);
                              },
                              child: const Text('立即播放'),
                            ),
                            const SizedBox(width: 8),
                            TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.white70,
                                minimumSize: const Size(0, 34),
                              ),
                              onPressed: () => cancelAutoNext(notify: true),
                              child: const Text('取消连播'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              if (showChrome)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: _overlayBottomBar(
                    fillsWindow: fillsWindow,
                    showSidebarControls: fillsWindow ? !sidePanelOpen : false,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _shortEpisodeLabel(Episode ep) => switch (ep.info.kind) {
    'regular' => '第${ep.info.number.toString().padLeft(2, '0')}集',
    'special' => 'SP${ep.info.number}',
    _ => ep.info.label,
  };

  String _groupLabel(String group) {
    final sample = episodes.where((e) => e.info.group == group).firstOrNull;
    if (sample == null) return '正片';
    return sample.info.label
        .split(' · ')
        .first
        .replaceFirst(RegExp(r'特别篇 \d+'), '特别篇');
  }

  void _scrollToCurrent(List<Episode> list) {
    if (!episodeScroll.hasClients) return;
    final idx = list.indexWhere((e) => e.id == episode.id);
    if (idx < 0) return;
    final target = gridView ? (idx ~/ 4) * 48.0 : idx * 54.0;
    episodeScroll.animateTo(
      target.clamp(0.0, episodeScroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  Widget _roundAction({
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
  }) => Tooltip(
    message: tooltip,
    child: Material(
      color: _panelHigh,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox(
          width: 34,
          height: 34,
          child: Icon(
            icon,
            size: 17,
            color: onPressed == null ? Colors.white30 : Colors.white70,
          ),
        ),
      ),
    ),
  );

  Widget sidePanel({
    required bool closable,
    bool overlay = false,
    VoidCallback? onClose,
  }) {
    final groups = episodes.map((e) => e.info.group).toSet().toList();
    final activeGroup = groups.contains(selectedGroup)
        ? selectedGroup!
        : (groups.isEmpty ? episode.info.group : groups.first);
    final list = episodes.isEmpty
        ? [episode]
        : episodes.where((e) => e.info.group == activeGroup).toList();
    final canDownload =
        !trial &&
        lib.downloads.available &&
        episode.lines.any((b) => !b.local && !b.offline && !b.pending);
    final canSite =
        site != null &&
        line != null &&
        lib.current(site!) &&
        siteDestination(site!, line: line) != null;
    final p = player;
    return Material(
      color: _panelSurface,
      borderRadius: overlay
          ? const BorderRadiusDirectional.only(
              topStart: Radius.circular(28),
              bottomStart: Radius.circular(28),
            )
          : const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: _panelCard,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      children: [
                        for (final item in const [(0, '选集'), (1, '控制')])
                          Expanded(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(18),
                              onTap: () => setState(() => panelTab = item.$1),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: panelTab == item.$1
                                      ? _accent
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Text(
                                  item.$2,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: panelTab == item.$1
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: panelTab == item.$1
                                        ? _onAccent
                                        : Colors.white70,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (closable) ...[
                  const SizedBox(width: 10),
                  _roundAction(
                    tooltip: '关闭面板',
                    icon: Icons.close_rounded,
                    onPressed: onClose,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 14),
            Text(
              episode.info.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 12),
            if (panelTab == 0) ...[
              Material(
                color: _panelCard,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: !trial && !episode.info.local ? chooseLine : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: _accentContainer,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            episode.info.local
                                ? Icons.movie_outlined
                                : Icons.alt_route_rounded,
                            size: 19,
                            color: _onAccentContainer,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                !trial && !episode.info.local
                                    ? '线路 · ${line?.routeName ?? '选择'}'
                                    : episode.info.local
                                    ? '本地视频'
                                    : '试播中 · ${line?.routeName ?? ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                episode.info.local
                                    ? episode.info.label
                                    : '播放线路 · 共 ${episode.lines.length} 条',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.white54,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!trial && !episode.info.local)
                          const Icon(
                            Icons.unfold_more_rounded,
                            size: 18,
                            color: Colors.white60,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (groups.length > 1) ...[
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final g in groups)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(_groupLabel(g)),
                            selected: g == activeGroup,
                            onSelected: (_) =>
                                setState(() => selectedGroup = g),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  Text(
                    '共 ${list.length} 集',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Colors.white70,
                    ),
                  ),
                  const Spacer(),
                  _roundAction(
                    tooltip: '定位当前集',
                    icon: Icons.my_location_rounded,
                    onPressed: () => _scrollToCurrent(list),
                  ),
                  const SizedBox(width: 8),
                  _roundAction(
                    tooltip: gridView ? '列表视图' : '网格视图',
                    icon: gridView
                        ? Icons.view_list_rounded
                        : Icons.grid_view_rounded,
                    onPressed: () => setState(() => gridView = !gridView),
                  ),
                  if (canDownload) ...[
                    const SizedBox(width: 4),
                    DownloadButton(lib.downloads, episode),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: gridView
                    ? GridView.builder(
                        controller: episodeScroll,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 4,
                              mainAxisSpacing: 8,
                              crossAxisSpacing: 8,
                              childAspectRatio: 1.85,
                            ),
                        itemCount: list.length,
                        itemBuilder: (context, i) {
                          final ep = list[i];
                          final current = ep.id == episode.id;
                          final available = ep.lines.isNotEmpty;
                          final watched = lib.history[ep.id];
                          return Material(
                            color: current ? _accent : _panelHigh,
                            borderRadius: BorderRadius.circular(12),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: !trial && available && !current
                                  ? () {
                                      save();
                                      start(ep);
                                    }
                                  : null,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    child: Text(
                                      _shortEpisodeLabel(ep),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: current
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: current
                                            ? _onAccent
                                            : available
                                            ? Colors.white
                                            : Colors.white30,
                                      ),
                                    ),
                                  ),
                                  if (!current && watched != null)
                                    Positioned(
                                      top: 5,
                                      right: 5,
                                      child: Container(
                                        width: 5,
                                        height: 5,
                                        decoration: BoxDecoration(
                                          color: watched.done
                                              ? _accent
                                              : const Color(0xffffbf72),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      )
                    : ListView.separated(
                        controller: episodeScroll,
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, i) {
                          final ep = list[i];
                          final current = ep.id == episode.id;
                          final available = ep.lines.isNotEmpty;
                          final watched = lib.history[ep.id];
                          return Material(
                            color: current ? _accentContainer : _panelCard,
                            borderRadius: BorderRadius.circular(12),
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              dense: true,
                              title: Text(
                                ep.info.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: current
                                      ? _onAccentContainer
                                      : available
                                      ? Colors.white
                                      : Colors.white38,
                                  fontWeight: current
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                ),
                              ),
                              subtitle: Text(
                                available
                                    ? [
                                        '${ep.lines.length} 条线路',
                                        if (watched != null)
                                          watched.done
                                              ? '已看'
                                              : clock(watched.position),
                                      ].join(' · ')
                                    : '暂无可用来源',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.white54,
                                ),
                              ),
                              onTap: !trial && available && !current
                                  ? () {
                                      save();
                                      start(ep);
                                    }
                                  : null,
                            ),
                          );
                        },
                      ),
              ),
            ] else ...[
              Expanded(
                child: ListView(
                  children: [
                    const Text(
                      '播放倍速',
                      style: TextStyle(fontSize: 13, color: Colors.white70),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final rate in playbackRates)
                          ChoiceChip(
                            label: Text(formatPlaybackRate(rate)),
                            selected: (preferredRate - rate).abs() < 0.01,
                            onSelected: ready && p != null
                                ? (_) => unawaited(setPlaybackRate(rate))
                                : null,
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '画面比例',
                      style: TextStyle(fontSize: 13, color: Colors.white70),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final option in const [
                          (BoxFit.contain, '自适应'),
                          (BoxFit.cover, '裁剪填充'),
                          (BoxFit.fill, '拉伸铺满'),
                        ])
                          ChoiceChip(
                            label: Text(option.$2),
                            selected: videoFit == option.$1,
                            onSelected: ready
                                ? (_) {
                                    setState(() => videoFit = option.$1);
                                    notice('画面比例 · ${option.$2}');
                                  }
                                : null,
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('显示弹幕'),
                      subtitle: Text('当前已加载 ${merged.length} 条'),
                      value: selection.style.enabled,
                      onChanged: ready ? (_) => toggleComments() : null,
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.tune_rounded),
                      title: const Text('弹幕样式与来源'),
                      onTap: ready ? editComments : null,
                    ),
                    Text('本集弹幕偏移 · ${selection.offset / 1000} 秒'),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final delta in [-500, 0, 500])
                          ActionChip(
                            label: Text(
                              delta == 0
                                  ? '0'
                                  : delta < 0
                                  ? '-0.5s'
                                  : '+0.5s',
                            ),
                            onPressed: ready
                                ? () => setState(() {
                                    selection.offset = delta == 0
                                        ? 0
                                        : selection.offset + delta;
                                  })
                                : null,
                          ),
                      ],
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.equalizer_rounded),
                      title: const Text('视听增强'),
                      onTap: ready ? _viewingPanel : null,
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.bedtime_outlined),
                      title: _sleepTitle(),
                      onTap: ready ? _chooseSleep : null,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('极客统计'),
                      value: _showStats,
                      onChanged: ready ? (_) => _toggleStats() : null,
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.auto_fix_high_outlined),
                      title: const Text('超分辨率'),
                      subtitle: Text(loadedMode.displayTitle),
                      onTap: ready && !applyingShader ? configureUpscale : null,
                    ),
                    if (!trial)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.skip_next_rounded),
                        title: const Text('跳过片头片尾与连播'),
                        onTap: ready ? configurePlayback : null,
                      ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.subtitles_outlined),
                      title: const Text('音轨与外挂字幕'),
                      onTap: ready ? tracks : null,
                    ),
                    if (canSite)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.language_rounded),
                        title: const Text('原站网页播放'),
                        subtitle: Text(Uri.parse(line!.url).authority),
                        onTap: openSitePlayer,
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      canPop: !full && !sidePanelOpen && !locked,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (locked) {
            toggleLock();
          } else if (sidePanelOpen) {
            setState(() => sidePanelOpen = false);
            reveal();
          } else if (full) {
            changeFullscreen();
          }
          return;
        }
        save();
        ready = false;
        _closeCast();
        unawaited(_sync.disconnect());
        timer?.cancel();
        autoTimer?.cancel();
        discardPrepared();
        timeout?.cancel();
        cancelResolution();
        session++;
        _playback.setPlaying(false);
        player?.pause();
      },
      child: Focus(
        focusNode: keyboard,
        autofocus: true,
        onKeyEvent: onKey,
        child: Theme(
          data: _playerTheme,
          child: Scaffold(
            backgroundColor: Colors.black,
            body: LayoutBuilder(
              builder: (context, box) {
                final pip = _system.pipActive;
                final fillsWindow = pip || full || box.maxWidth > box.maxHeight;
                if (!pip) {
                  _syncAndroidImmersive(fillsWindow);
                }
                if (fillsWindow) {
                  final panelWidth = min(
                    box.maxWidth * 0.9,
                    (box.maxWidth / 3).clamp(320.0, 420.0),
                  );
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      videoArea(fillsWindow: true),
                      if (!pip && sidePanelOpen) ...[
                        Positioned.fill(
                          child: GestureDetector(
                            onTap: () {
                              setState(() => sidePanelOpen = false);
                              reveal();
                            },
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [
                                    Colors.black.withValues(alpha: 0.5),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 0,
                          bottom: 0,
                          right: 0,
                          width: panelWidth,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: 1, end: 0),
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            builder: (context, value, child) =>
                                FractionalTranslation(
                                  translation: Offset(value, 0),
                                  child: child,
                                ),
                            child: sidePanel(
                              closable: true,
                              overlay: true,
                              onClose: () {
                                setState(() => sidePanelOpen = false);
                                reveal();
                              },
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                }
                return SafeArea(
                  child: Column(
                    children: [
                      AspectRatio(
                        aspectRatio: 16 / 9,
                        child: videoArea(fillsWindow: false),
                      ),
                      Expanded(child: sidePanel(closable: false)),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
